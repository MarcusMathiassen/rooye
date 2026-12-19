import Foundation
import ServiceManagement

/// Manages macOS Launch at Login registration via `SMAppService.mainApp`.
@MainActor
public final class LaunchAtLoginManager: ObservableObject {
    @Published public private(set) var isEnabled: Bool = false
    @Published public private(set) var isAvailable: Bool = false

    public init() {
        refresh()
    }

    public func refresh() {
        // SMAppService.mainApp is only meaningful when running inside a `.app` bundle.
        isAvailable = Bundle.main.bundleURL.pathExtension == "app"
        guard isAvailable else {
            isEnabled = false
            return
        }
        isEnabled = SMAppService.mainApp.status == .enabled
    }

    public func setEnabled(_ enabled: Bool) {
        guard isAvailable else { return }
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            // Silently reflect actual system status below
        }
        refresh()
    }
}
