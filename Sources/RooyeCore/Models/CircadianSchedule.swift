import Foundation

/// Biological time-of-day phases aligned with CIE S 026 circadian photobiology.
public enum CircadianPhase: String, Equatable, Sendable {
    case daytime = "Daytime Focus"
    case sunset = "Sunset Transition"
    case preSleep = "Pre-Sleep Wind-Down"
    case lateNight = "Deep Night Protection"

    public var symbolName: String {
        switch self {
        case .daytime: return "sun.max.fill"
        case .sunset: return "sunset.fill"
        case .preSleep: return "moon.haze.fill"
        case .lateNight: return "moon.stars.fill"
        }
    }
}

/// Evaluates smooth circadian optical settings across 24 hours based on the user's habitual bedtime.
///
/// Follows CIE S 026 / ipRGC research:
/// - Daytime: lighter attenuation to preserve alertness & color fidelity while still calming glare.
/// - Sunset (5h to 3h before bedtime): smooth cosine transition into warm amber.
/// - Pre-Sleep (3h before bedtime): steeper cyan-blue (480-490nm) melanopic suppression + luminance dose reduction.
/// - Late Night: maintains deep sleep-protective amber until smoothly returning to daytime near wake time.
public struct CircadianSchedule: Equatable, Sendable {
    /// Habitual bedtime hour in 24-hour clock (e.g., 21 = 9 PM, 23 = 11 PM, 24 = Midnight, 25 = 1 AM, 26 = 2 AM).
    public let bedtimeHour: Double
    /// Morning wake hour in 24-hour clock (defaults to bedtime - 16h, clamped to [5, 10]).
    public let wakeHour: Double

    public init(bedtimeHour: Int = 23) {
        let clampedBed = min(max(bedtimeHour, 20), 26) // 8 PM through 2 AM
        self.bedtimeHour = Double(clampedBed)
        self.wakeHour = min(max(Double(clampedBed) - 16.0, 5.0), 10.0)
    }

    /// Evaluates the current circadian phase and smoothly interpolated optical configuration.
    public func evaluate(at date: Date, calendar: Calendar = .current) -> (phase: CircadianPhase, configuration: ComfortConfiguration) {
        let comps = calendar.dateComponents([.hour, .minute], from: date)
        let hour = Double(comps.hour ?? 12) + Double(comps.minute ?? 0) / 60.0
        return evaluate(hourOfDay: hour)
    }

    /// Pure deterministic evaluation for fractional hour in `[0, 24)`.
    public func evaluate(hourOfDay rawHour: Double) -> (phase: CircadianPhase, configuration: ComfortConfiguration) {
        // Normalize hour into a continuous 24h axis anchored at wakeHour: [wakeHour, wakeHour + 24)
        var h = rawHour.truncatingRemainder(dividingBy: 24.0)
        if h < 0 { h += 24.0 }
        if h < wakeHour { h += 24.0 }

        let sunsetStart = bedtimeHour - 5.0   // e.g. 18:00 for 23:00 bedtime
        let preSleepStart = bedtimeHour - 3.0 // e.g. 20:00 (critical 3h circadian window)
        let nightPeak = bedtimeHour - 0.5     // e.g. 22:30 (full melanopic protection)
        let wakeRampStart = wakeHour + 23.0   // 1h gentle dawn transition before wakeHour

        let dayConfig = ComfortConfiguration(
            blueLightReduction: 0.22,
            softness: 0.0,
            edgeBlur: 0.28,
            vignette: 0.24,
            glareSoftening: 0.16,
            matteHighlights: 0.42,
            melanopicWeight: 0.15
        )
        let sunsetConfig = ComfortConfiguration(
            blueLightReduction: 0.50,
            softness: 0.0,
            edgeBlur: 0.42,
            vignette: 0.36,
            glareSoftening: 0.28,
            matteHighlights: 0.60,
            melanopicWeight: 0.45
        )
        let nightConfig = ComfortConfiguration(
            blueLightReduction: 0.84,
            softness: 0.0,
            edgeBlur: 0.56,
            vignette: 0.52,
            glareSoftening: 0.48,
            matteHighlights: 0.78,
            melanopicWeight: 0.90
        )

        if h < sunsetStart {
            return (.daytime, dayConfig)
        } else if h < preSleepStart {
            let t = cosineEase((h - sunsetStart) / max(preSleepStart - sunsetStart, 0.1))
            return (.sunset, lerp(dayConfig, sunsetConfig, t: t))
        } else if h < nightPeak {
            let t = cosineEase((h - preSleepStart) / max(nightPeak - preSleepStart, 0.1))
            return (.preSleep, lerp(sunsetConfig, nightConfig, t: t))
        } else if h < wakeRampStart {
            return (.lateNight, nightConfig)
        } else {
            let t = cosineEase((h - wakeRampStart) / max((wakeHour + 24.0) - wakeRampStart, 0.1))
            return (.lateNight, lerp(nightConfig, dayConfig, t: t))
        }
    }

    /// Formats bedtime hour (20...26) cleanly, e.g. "11:00 PM" or "1:00 AM".
    public static func formattedBedtime(hour: Int) -> String {
        let normalized = ((hour % 24) + 24) % 24
        if normalized == 0 { return "12:00 AM" }
        if normalized < 12 { return "\(normalized):00 AM" }
        if normalized == 12 { return "12:00 PM" }
        return "\(normalized - 12):00 PM"
    }

    private func cosineEase(_ x: Double) -> Double {
        let t = min(max(x, 0.0), 1.0)
        return 0.5 - 0.5 * cos(.pi * t)
    }

    private func lerp(_ a: ComfortConfiguration, _ b: ComfortConfiguration, t: Double) -> ComfortConfiguration {
        func mix(_ x: Double, _ y: Double) -> Double { x + (y - x) * t }
        return ComfortConfiguration(
            blueLightReduction: mix(a.blueLightReduction, b.blueLightReduction),
            softness: mix(a.softness, b.softness),
            edgeBlur: mix(a.edgeBlur, b.edgeBlur),
            vignette: mix(a.vignette, b.vignette),
            glareSoftening: mix(a.glareSoftening, b.glareSoftening),
            matteHighlights: mix(a.matteHighlights, b.matteHighlights),
            melanopicWeight: mix(a.melanopicWeight, b.melanopicWeight)
        )
    }
}
