import AppKit
import Darwin
import SwiftUI
import CalmEyeCore

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let settings = EyeComfortSettings()
    lazy var overlayManager = OverlayManager(settings: settings)
    let launchAtLogin = LaunchAtLoginManager()

    private var sigtermSource: DispatchSourceSignal?
    private var sigintSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Run purely as a menu bar utility with no Dock icon.
        NSApp.setActivationPolicy(.accessory)
        installTerminationSafetyNets()
        overlayManager.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        overlayManager.stop()
    }

    /// Ensures hardware display ColorSync gamma tables are ALWAYS restored even on `pkill` / Ctrl+C.
    private func installTerminationSafetyNets() {
        atexit {
            HardwareDisplayLUT.restoreColorSyncSettings()
        }

        signal(SIGTERM, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler { [weak self] in
            self?.overlayManager.stop()
            NSApp.terminate(nil)
        }
        term.resume()
        sigtermSource = term

        signal(SIGINT, SIG_IGN)
        let intr = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intr.setEventHandler { [weak self] in
            self?.overlayManager.stop()
            NSApp.terminate(nil)
        }
        intr.resume()
        sigintSource = intr
    }
}

private struct MenuBarIconLabel: View {
    @ObservedObject var settings: EyeComfortSettings

    var body: some View {
        Image(systemName: settings.isEffectivelyActive ? "eye.fill" : "eye.slash")
            .symbolRenderingMode(.hierarchical)
            .help(settings.isEffectivelyActive ? "CalmEye — Active" : "CalmEye — Off")
    }
}

@main
struct CalmEyeApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuBarContentView(
                settings: appDelegate.settings,
                overlayManager: appDelegate.overlayManager,
                launchAtLogin: appDelegate.launchAtLogin
            )
        } label: {
            MenuBarIconLabel(settings: appDelegate.settings)
        }
        .menuBarExtraStyle(.window)
    }
}
