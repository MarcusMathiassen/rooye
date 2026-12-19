import AppKit
import SwiftUI
import CalmEyeCore

struct MenuBarContentView: View {
    @ObservedObject var settings: EyeComfortSettings
    @ObservedObject var overlayManager: OverlayManager
    @ObservedObject var launchAtLogin: LaunchAtLoginManager

    private let warmAccent = Color(red: 0.96, green: 0.63, blue: 0.24)

    private var activeConfig: ComfortConfiguration {
        settings.configuration
    }

    private var liveWarmthColor: Color {
        let mult = ColorTemperature.channelMultipliers(
            blueLightReduction: activeConfig.blueLightReduction,
            glareSoftening: activeConfig.glareSoftening * 0.4,
            melanopicWeight: activeConfig.melanopicWeight
        )
        return Color(red: Double(mult.r), green: Double(mult.g), blue: Double(mult.b))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerSection

            if settings.isPaused {
                pausedBanner
            }

            softDivider

            profilesSection

            softDivider

            opticsSection
                .opacity(settings.isEffectivelyActive ? 1.0 : 0.42)

            softDivider

            eyeHealthSection

            softDivider

            footerBar
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
        .frame(width: 328)
        .tint(warmAccent)
        .animation(.snappy(duration: 0.22), value: settings.isEffectivelyActive)
        .animation(.snappy(duration: 0.22), value: settings.circadianAutoSchedule)
        .animation(.snappy(duration: 0.22), value: settings.isPaused)
    }

    private var softDivider: some View {
        Divider()
            .opacity(0.45)
    }

    // MARK: - Header

    private var headerSection: some View {
        HStack(spacing: 11) {
            ZStack {
                Circle()
                    .fill(
                        settings.isEffectivelyActive
                            ? LinearGradient(
                                colors: [Color(red: 0.98, green: 0.68, blue: 0.30), Color(red: 0.84, green: 0.44, blue: 0.14)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            : LinearGradient(
                                colors: [Color.secondary.opacity(0.24), Color.secondary.opacity(0.14)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                    )
                    .frame(width: 34, height: 34)

                Image(systemName: settings.isEffectivelyActive ? "eye.fill" : "eye.slash.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(settings.isEffectivelyActive ? .white : .secondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .glassEffect(.regular.interactive(), in: .circle)

            VStack(alignment: .leading, spacing: 2) {
                Text("CalmEye")
                    .font(.system(size: 14.5, weight: .semibold, design: .rounded))

                HStack(spacing: 5) {
                    if settings.isEffectivelyActive {
                        Circle()
                            .fill(liveWarmthColor)
                            .frame(width: 6.5, height: 6.5)
                            .overlay(Circle().stroke(Color.primary.opacity(0.2), lineWidth: 0.5))
                    }
                    Text(statusSubtitle)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 8)

            Toggle("", isOn: Binding(
                get: { settings.isEnabled },
                set: { newValue in
                    settings.pauseEndDate = nil
                    settings.isEnabled = newValue
                }
            ))
            .toggleStyle(.switch)
            .labelsHidden()
            .controlSize(.small)
        }
    }

    private var statusSubtitle: String {
        if !settings.isEnabled {
            return "Filter Off"
        }
        if settings.isPaused {
            return "Paused · \(formattedTime(overlayManager.remainingPauseSeconds))"
        }
        let kelvin = activeConfig.approximateKelvin
        if settings.circadianAutoSchedule {
            return "\(overlayManager.circadianPhase.rawValue) · \(kelvin)K"
        }
        let displays = max(overlayManager.connectedDisplayCount, 1)
        let displayText = displays == 1 ? "1 display" : "\(displays) displays"
        return "\(kelvin)K · \(displayText)"
    }

    // MARK: - Paused Banner

    private var pausedBanner: some View {
        HStack(spacing: 8) {
            Image(systemName: "pause.circle.fill")
                .font(.system(size: 13))
                .foregroundStyle(warmAccent)
            Text("Paused · \(formattedTime(overlayManager.remainingPauseSeconds))")
                .font(.system(size: 12, weight: .medium))
                .monospacedDigit()
            Spacer()
            Button("Resume") {
                settings.resumeFromPause()
            }
            .buttonStyle(.glassProminent)
            .controlSize(.mini)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .glassEffect(.regular.tint(warmAccent.opacity(0.22)), in: .capsule)
    }

    // MARK: - Circadian & Profiles

    private var profilesSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    Image(systemName: settings.circadianAutoSchedule ? overlayManager.circadianPhase.symbolName : "clock.arrow.2.circlepath")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(settings.circadianAutoSchedule ? warmAccent : .secondary)
                        .frame(width: 16)

                    VStack(alignment: .leading, spacing: 1) {
                        Text("Circadian Auto")
                            .font(.system(size: 12.5, weight: .medium))
                        Text(settings.circadianAutoSchedule ? overlayManager.circadianPhase.rawValue : "Auto melanopic dim before sleep")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Toggle("", isOn: $settings.circadianAutoSchedule)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .controlSize(.mini)
                }

                if settings.circadianAutoSchedule {
                    HStack(spacing: 8) {
                        Text("Bedtime")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                        Spacer()
                        Picker("", selection: $settings.bedtimeHour) {
                            ForEach(20...26, id: \.self) { hour in
                                Text(CircadianSchedule.formattedBedtime(hour: hour))
                                    .tag(hour)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.menu)
                        .controlSize(.mini)
                        .frame(width: 96)
                    }
                    .padding(.leading, 24)
                }
            }

            // 2x2 Preset Pills directly on the native popover canvas (no glass-on-glass card boxes!)
            GlassEffectContainer(spacing: 6) {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 7), GridItem(.flexible(), spacing: 7)], spacing: 7) {
                    ForEach(ComfortPreset.allCases) { preset in
                        let isSelected = settings.isEffectivelyActive
                            && !settings.circadianAutoSchedule
                            && activeConfig.matchingPreset == preset
                        Button {
                            settings.apply(preset: preset)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: preset.symbolName)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(isSelected ? warmAccent : .secondary)
                                Text(preset.rawValue)
                                    .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                                    .foregroundStyle(isSelected ? .primary : .secondary)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity)
                            .background {
                                if !isSelected {
                                    Capsule()
                                        .fill(Color.primary.opacity(0.055))
                                }
                            }
                            .modifier(PresetGlassModifier(isSelected: isSelected, accent: warmAccent))
                        }
                        .buttonStyle(.plain)
                        .help(preset.subtitle)
                    }
                }
            }
        }
    }

    // MARK: - Optics Sliders

    private var opticsSection: some View {
        VStack(spacing: 9) {
            ComfortSliderRow(
                icon: "sun.haze.fill",
                title: "Blue Light Cut",
                detail: "\(percent(activeConfig.blueLightReduction)) · \(activeConfig.approximateKelvin)K",
                value: manualBinding(\.blueLightReduction, effective: activeConfig.blueLightReduction)
            )

            ComfortSliderRow(
                icon: "doc.plaintext.fill",
                title: "Matte Paper",
                detail: "\(percent(activeConfig.matteHighlights))",
                value: manualBinding(\.matteHighlights, effective: activeConfig.matteHighlights)
            )

            ComfortSliderRow(
                icon: "light.min",
                title: "Glare Softening",
                detail: "\(percent(activeConfig.glareSoftening))",
                value: manualBinding(\.glareSoftening, effective: activeConfig.glareSoftening)
            )

            ComfortSliderRow(
                icon: "circle.dashed",
                title: "Edge Blur",
                detail: "\(percent(activeConfig.edgeBlur))",
                value: manualBinding(\.edgeBlur, effective: activeConfig.edgeBlur)
            )

            ComfortSliderRow(
                icon: "camera.filters",
                title: "Vignette",
                detail: "\(percent(activeConfig.vignette))",
                value: manualBinding(\.vignette, effective: activeConfig.vignette)
            )

            ComfortSliderRow(
                icon: "aqi.medium",
                title: "Focus Softness",
                detail: "\(percent(settings.softness))",
                value: $settings.softness
            )
        }
    }

    private func manualBinding(
        _ keyPath: ReferenceWritableKeyPath<EyeComfortSettings, Double>,
        effective: Double
    ) -> Binding<Double> {
        Binding(
            get: { effective },
            set: { newValue in
                if settings.circadianAutoSchedule {
                    let current = settings.configuration
                    settings.circadianAutoSchedule = false
                    settings.blueLightReduction = current.blueLightReduction
                    settings.edgeBlur = current.edgeBlur
                    settings.vignette = current.vignette
                    settings.glareSoftening = current.glareSoftening
                    settings.matteHighlights = current.matteHighlights
                }
                settings[keyPath: keyPath] = newValue
            }
        )
    }

    // MARK: - Eye Health & Preferences

    private var eyeHealthSection: some View {
        VStack(spacing: 8) {
            optionRow(icon: "cursorarrow.motionlines", title: "Follow Pointer Softly") {
                Toggle("", isOn: $settings.followPointer)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.mini)
            }

            optionRow(icon: "timer", title: "20-20-20 Breaks", badge: breakStatusBadge) {
                HStack(spacing: 6) {
                    if settings.isEffectivelyActive {
                        Button(isBreakingNow ? "Skip" : "Now") {
                            if isBreakingNow {
                                overlayManager.skipBreak()
                            } else {
                                overlayManager.triggerBreakNow()
                            }
                        }
                        .buttonStyle(.glass)
                        .controlSize(.mini)
                    }
                    Toggle("", isOn: $settings.breakReminderEnabled)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .controlSize(.mini)
                }
            }

            optionRow(icon: "waveform.path.ecg", title: "Peripheral Blink Cue") {
                HStack(spacing: 6) {
                    if settings.isEffectivelyActive {
                        Button("Test") {
                            overlayManager.previewBlinkCue()
                        }
                        .buttonStyle(.glass)
                        .controlSize(.mini)
                    }
                    Toggle("", isOn: Binding(
                        get: { settings.blinkCueEnabled },
                        set: { enabled in
                            settings.blinkCueEnabled = enabled
                            if enabled {
                                overlayManager.previewBlinkCue()
                            }
                        }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.mini)
                }
            }

            optionRow(icon: "camera.viewfinder", title: "Hide from Screenshots") {
                Toggle("", isOn: $settings.hideFromScreenshots)
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.mini)
            }

            if launchAtLogin.isAvailable {
                optionRow(icon: "arrow.triangle.2.circlepath", title: "Launch at Login") {
                    Toggle("", isOn: Binding(
                        get: { launchAtLogin.isEnabled },
                        set: { launchAtLogin.setEnabled($0) }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .controlSize(.mini)
                }
            }
        }
    }

    private func optionRow<Trailing: View>(
        icon: String,
        title: String,
        badge: String? = nil,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 16)

            Text(title)
                .font(.system(size: 12, weight: .medium))

            if let badge {
                Text(badge)
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Capsule().fill(Color.primary.opacity(0.07)))
            }

            Spacer(minLength: 4)

            trailing()
        }
    }

    private var isBreakingNow: Bool {
        if case .breaking = overlayManager.breakState { return true }
        return false
    }

    private var breakStatusBadge: String? {
        switch overlayManager.breakState {
        case .inactive:
            return nil
        case .counting(let remaining):
            let mins = max(Int(ceil(Double(remaining) / 60.0)), 1)
            return "\(mins)m"
        case .breaking(let remaining):
            return "\(remaining)s"
        }
    }

    // MARK: - Footer

    private var footerBar: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 7) {
                Menu {
                    Button("Pause for 15 Minutes") { settings.pause(forMinutes: 15) }
                    Button("Pause for 1 Hour") { settings.pause(forMinutes: 60) }
                    if settings.isPaused {
                        Divider()
                        Button("Resume Now") { settings.resumeFromPause() }
                    }
                } label: {
                    Label("Pause", systemImage: "pause.circle")
                        .font(.system(size: 11.5, weight: .medium))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .glassEffect(.regular.interactive(), in: .capsule)

                Spacer()

                Button {
                    settings.resetToDefault()
                } label: {
                    Label("Reset", systemImage: "arrow.counterclockwise")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.glass)
                .controlSize(.small)

                Button {
                    NSApplication.shared.terminate(nil)
                } label: {
                    Label("Quit", systemImage: "power")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .buttonStyle(.glass)
                .controlSize(.small)
                .keyboardShortcut("q", modifiers: .command)
            }
        }
    }

    // MARK: - Formatting

    private func percent(_ value: Double) -> String {
        "\(Int((value * 100.0).rounded()))%"
    }

    private func formattedTime(_ totalSeconds: Int) -> String {
        let clamped = max(totalSeconds, 0)
        let mins = clamped / 60
        let secs = clamped % 60
        if mins >= 60 {
            let hrs = mins / 60
            let remMins = mins % 60
            return "\(hrs)h \(remMins)m"
        }
        return String(format: "%d:%02d", mins, secs)
    }
}

private struct PresetGlassModifier: ViewModifier {
    let isSelected: Bool
    let accent: Color

    func body(content: Content) -> some View {
        if isSelected {
            content.glassEffect(.regular.tint(accent.opacity(0.30)).interactive(), in: .capsule)
        } else {
            content
        }
    }
}

private struct ComfortSliderRow: View {
    let icon: String
    let title: String
    let detail: String
    @Binding var value: Double

    var body: some View {
        VStack(spacing: 3) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 16)
                Text(title)
                    .font(.system(size: 12, weight: .medium))
                Spacer()
                Text(detail)
                    .font(.system(size: 11, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(value: $value, in: 0...1)
                .controlSize(.small)
        }
    }
}
