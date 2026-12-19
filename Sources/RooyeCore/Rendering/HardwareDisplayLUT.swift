import Foundation
import CoreGraphics

/// Zero-GPU hardware display LUT controller (`CGSetDisplayTransferByTable`).
///
/// Queries each display's full native hardware LUT capacity (`CGDisplayGammaTableCapacity`,
/// typically 1024 entries / 10-bit precision on Apple Silicon displays) to eliminate color banding
/// while keeping Blue Light Cut, CIE S 026 Melanopic attenuation, Glare Softening, and Matte Paper
/// at 0.00% GPU usage.
public final class HardwareDisplayLUT {
    public static let defaultTableSize = 1024

    private struct LUTSignature: Equatable {
        let capacity: Int
        let blueLight: Int
        let glare: Int
        let matte: Int
        let melanopic: Int
    }

    private var appliedSignatures: [CGDirectDisplayID: LUTSignature] = [:]
    private var hasActiveHardwareLUT: Bool = false

    public init() {}

    /// Queries the display's native hardware LUT capacity (clamped to `[256, 4096]`, e.g. 1024 on 10-bit displays).
    public static func nativeCapacity(for displayID: CGDirectDisplayID) -> Int {
        let cap = Int(CGDisplayGammaTableCapacity(displayID))
        if cap >= 256 && cap <= 4096 {
            return cap
        }
        return defaultTableSize
    }

    /// Pure deterministic generator for high-precision RGB hardware gamma tables combining
    /// Matte Paper highlight compression, Planckian/melanopic warmth, and glare softening.
    public static func buildTables(
        for configuration: ComfortConfiguration,
        capacity: Int = defaultTableSize
    ) -> (red: [Float], green: [Float], blue: [Float]) {
        let count = max(capacity, 256)
        var r = [Float](repeating: 0, count: count)
        var g = [Float](repeating: 0, count: count)
        var b = [Float](repeating: 0, count: count)

        let mult = ColorTemperature.channelMultipliers(
            blueLightReduction: configuration.blueLightReduction,
            glareSoftening: configuration.glareSoftening,
            melanopicWeight: configuration.melanopicWeight
        )
        let matteCtrl = ColorTemperature.matteHighlightBezierControlPoints(strength: configuration.matteHighlights)
        let applyMatte = configuration.matteHighlights > 0.005

        let invMax = 1.0 / Double(count - 1)
        for i in 0..<count {
            let x = Double(i) * invMax
            let curved = applyMatte ? ColorTemperature.evaluateCubicBezier(matteCtrl, at: x) : x
            let y = Float(curved)
            r[i] = min(max(y * mult.r, 0.0), 1.0)
            g[i] = min(max(y * mult.g, 0.0), 1.0)
            b[i] = min(max(y * mult.b, 0.0), 1.0)
        }

        return (r, g, b)
    }

    /// Applies the optical color/matte transform to `displayID` using its full native LUT bit depth.
    /// Returns `true` if handled by the display controller (allowing GPU color/matte shaders to turn off).
    @discardableResult
    public func apply(configuration: ComfortConfiguration, to displayID: CGDirectDisplayID, force: Bool = false) -> Bool {
        let capacity = Self.nativeCapacity(for: displayID)
        let needsColorTransform = configuration.blueLightReduction > 0.0005
            || configuration.glareSoftening > 0.0005
            || configuration.matteHighlights > 0.005

        let sig = LUTSignature(
            capacity: capacity,
            blueLight: Int((configuration.blueLightReduction * 1000).rounded()),
            glare: Int((configuration.glareSoftening * 1000).rounded()),
            matte: Int((configuration.matteHighlights * 1000).rounded()),
            melanopic: Int((configuration.melanopicWeight * 1000).rounded())
        )

        if !force, appliedSignatures[displayID] == sig {
            return true
        }

        if !needsColorTransform {
            var identity = [CGGammaValue](repeating: 0, count: capacity)
            let invMax = 1.0 / Float(capacity - 1)
            for i in 0..<capacity { identity[i] = Float(i) * invMax }
            let err = CGSetDisplayTransferByTable(displayID, UInt32(capacity), identity, identity, identity)
            if err == .success {
                appliedSignatures[displayID] = sig
                return true
            }
            return false
        }

        let tables = Self.buildTables(for: configuration, capacity: capacity)
        let err = CGSetDisplayTransferByTable(
            displayID,
            UInt32(capacity),
            tables.red,
            tables.green,
            tables.blue
        )
        if err == .success {
            appliedSignatures[displayID] = sig
            hasActiveHardwareLUT = true
            return true
        }
        return false
    }

    /// Restores factory ColorSync display LUTs across all displays.
    public func restoreAll() {
        appliedSignatures.removeAll()
        hasActiveHardwareLUT = false
        CGDisplayRestoreColorSyncSettings()
    }

    public func forgetDisplay(_ displayID: CGDirectDisplayID) {
        appliedSignatures.removeValue(forKey: displayID)
    }

    /// Global crash-safe restoration helper usable from C signal/atexit handlers.
    public static func restoreColorSyncSettings() {
        CGDisplayRestoreColorSyncSettings()
    }
}
