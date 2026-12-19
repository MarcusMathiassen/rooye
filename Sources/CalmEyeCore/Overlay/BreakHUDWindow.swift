import AppKit
import SwiftUI

/// Observable view model driving the floating 20-20-20 break HUD pill.
@MainActor
public final class BreakHUDModel: ObservableObject {
    @Published public var remainingSeconds: Int = 20
    @Published public var totalSeconds: Int = 20

    public var progress: Double {
        guard totalSeconds > 0 else { return 0 }
        return Double(max(remainingSeconds, 0)) / Double(totalSeconds)
    }
}

/// Serene, non-activating floating pill shown during a 20-20-20 accommodative eye break.
/// Never steals keyboard focus, sits cleanly above the break veil, and offers one-click Snooze / Skip.
@MainActor
public final class BreakHUDWindow: NSPanel {
    private let model = BreakHUDModel()
    private var isVisibleTarget = false

    public init(onSnooze: @escaping @MainActor () -> Void, onSkip: @escaping @MainActor () -> Void) {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 356, height: 84),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )

        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isFloatingPanel = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        isExcludedFromWindowsMenu = true
        // Sit 1 level above ScreenOverlayWindow so the pill stays crisp during the soft break blur
        level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.screenSaverWindow)) + 1)
        collectionBehavior = [
            .canJoinAllSpaces,
            .fullScreenAuxiliary,
            .stationary,
            .ignoresCycle,
            .transient
        ]

        let rootView = BreakHUDCardView(model: model, onSnooze: onSnooze, onSkip: onSkip)
        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = NSRect(x: 0, y: 0, width: 356, height: 84)
        contentView = hosting
    }

    public override var canBecomeKey: Bool { false }
    public override var canBecomeMain: Bool { false }

    public func show(remainingSeconds: Int, totalSeconds: Int, hideFromScreenshots: Bool) {
        model.remainingSeconds = remainingSeconds
        model.totalSeconds = totalSeconds
        sharingType = hideFromScreenshots ? .none : .readOnly
        positionOnActiveScreen()

        if !isVisibleTarget {
            isVisibleTarget = true
            alphaValue = 0.0
            orderFrontRegardless()
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.35
                ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                self.animator().alphaValue = 1.0
            }
        } else {
            orderFrontRegardless()
        }
    }

    public func hide() {
        guard isVisibleTarget || isVisible else { return }
        isVisibleTarget = false
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.28
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            self.animator().alphaValue = 0.0
        }, completionHandler: { [weak self] in
            Task { @MainActor [weak self] in
                guard let self, !self.isVisibleTarget else { return }
                self.orderOut(nil)
            }
        })
    }

    private func positionOnActiveScreen() {
        let mouse = NSEvent.mouseLocation
        let targetScreen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) ?? NSScreen.main ?? NSScreen.screens.first
        guard let screen = targetScreen else { return }

        let visible = screen.visibleFrame
        let size = frame.size
        let x = visible.midX - size.width * 0.5
        let y = visible.maxY - size.height - 36.0
        setFrameOrigin(NSPoint(x: x, y: y))
    }
}

private struct BreakHUDCardView: View {
    @ObservedObject var model: BreakHUDModel
    let onSnooze: @MainActor () -> Void
    let onSkip: @MainActor () -> Void

    private let warmAmber = Color(red: 0.94, green: 0.65, blue: 0.30)

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .stroke(Color.white.opacity(0.14), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: model.progress)
                    .stroke(warmAmber, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(.linear(duration: 0.95), value: model.progress)

                Text("\(model.remainingSeconds)")
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white)
            }
            .frame(width: 40, height: 40)

            VStack(alignment: .leading, spacing: 3) {
                Text("Rest Your Eyes")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                Text("Look 20 ft away · blink slowly")
                    .font(.system(size: 11.5))
                    .foregroundStyle(.white.opacity(0.76))
            }

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                Button("5m") {
                    onSnooze()
                }
                .hudGlassButton(prominent: false)
                .help("Snooze 5 minutes")

                Button("Skip") {
                    onSkip()
                }
                .hudGlassButton(prominent: true)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(width: 356, height: 84)
        .hudLiquidGlassSurface(accent: warmAmber)
        .preferredColorScheme(.dark)
    }
}

private extension View {
    @ViewBuilder
    func hudLiquidGlassSurface(accent: Color) -> some View {
        if #available(macOS 26.0, *) {
            self
                .glassEffect(.regular.tint(Color(red: 0.14, green: 0.10, blue: 0.06).opacity(0.45)), in: .capsule)
        } else {
            self
                .background(
                    Capsule()
                        .fill(Color(red: 0.11, green: 0.09, blue: 0.07).opacity(0.88))
                )
                .overlay(
                    Capsule()
                        .stroke(accent.opacity(0.32), lineWidth: 1)
                )
        }
    }

    @ViewBuilder
    func hudGlassButton(prominent: Bool) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                self.buttonStyle(.glassProminent).controlSize(.small)
            } else {
                self.buttonStyle(.glass).controlSize(.small)
            }
        } else {
            self.buttonStyle(HUDActionPillStyle(emphasized: prominent))
        }
    }
}

private struct HUDActionPillStyle: ButtonStyle {
    let emphasized: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11.5, weight: .medium))
            .foregroundStyle(emphasized ? .white : .white.opacity(0.82))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule()
                    .fill(
                        emphasized
                            ? Color.white.opacity(configuration.isPressed ? 0.28 : 0.18)
                            : Color.white.opacity(configuration.isPressed ? 0.18 : 0.09)
                    )
            )
    }
}
