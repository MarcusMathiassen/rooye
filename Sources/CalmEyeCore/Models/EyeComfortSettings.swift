import Foundation
import Combine

/// Curated eye-comfort profiles tuned for different lighting conditions.
public enum ComfortPreset: String, CaseIterable, Identifiable, Codable, Sendable {
    case allDay = "24/7 Comfort"
    case daylight = "Daylight Soft"
    case evening = "Deep Evening"
    case nightOwl = "Night Owl"

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .allDay: return "eye.circle.fill"
        case .daylight: return "sun.max.fill"
        case .evening: return "sunset.fill"
        case .nightOwl: return "moon.stars.fill"
        }
    }

    public var subtitle: String {
        switch self {
        case .allDay: return "Crisp focus, matte paper & soft edges"
        case .daylight: return "Subtle daytime anti-glare"
        case .evening: return "Warm amber & soft edges"
        case .nightOwl: return "Maximum melanopic sleep protection"
        }
    }

    public var configuration: ComfortConfiguration {
        switch self {
        case .allDay:
            return ComfortConfiguration(
                blueLightReduction: 0.36,
                softness: 0.0,
                edgeBlur: 0.38,
                vignette: 0.34,
                glareSoftening: 0.24,
                matteHighlights: 0.50,
                melanopicWeight: ComfortConfiguration.inferredMelanopicWeight(forBlueLightReduction: 0.36)
            )
        case .daylight:
            return ComfortConfiguration(
                blueLightReduction: 0.20,
                softness: 0.0,
                edgeBlur: 0.26,
                vignette: 0.22,
                glareSoftening: 0.14,
                matteHighlights: 0.36,
                melanopicWeight: ComfortConfiguration.inferredMelanopicWeight(forBlueLightReduction: 0.20)
            )
        case .evening:
            return ComfortConfiguration(
                blueLightReduction: 0.62,
                softness: 0.0,
                edgeBlur: 0.50,
                vignette: 0.46,
                glareSoftening: 0.34,
                matteHighlights: 0.65,
                melanopicWeight: ComfortConfiguration.inferredMelanopicWeight(forBlueLightReduction: 0.62)
            )
        case .nightOwl:
            return ComfortConfiguration(
                blueLightReduction: 0.84,
                softness: 0.0,
                edgeBlur: 0.60,
                vignette: 0.58,
                glareSoftening: 0.48,
                matteHighlights: 0.78,
                melanopicWeight: ComfortConfiguration.inferredMelanopicWeight(forBlueLightReduction: 0.84)
            )
        }
    }
}

/// Value type holding normalized [0, 1] eye-comfort parameters.
public struct ComfortConfiguration: Equatable, Codable, Sendable {
    /// 0.0 = 6500K neutral, 1.0 = ~1900K deep amber blue-light cut.
    public var blueLightReduction: Double
    /// 0.0 = crisp native sharpness in focus zone, 1.0 = subtle 0.60pt micro-softening.
    public var softness: Double
    /// 0.0 = uniform sharpness to edges, 1.0 = +4.8pt smooth edge/corner blur.
    public var edgeBlur: Double
    /// 0.0 = none, 1.0 = 0.58 max corner warm vignette opacity.
    public var vignette: Double
    /// 0.0 = full white luminance, 1.0 = gentler matte white-point softening.
    public var glareSoftening: Double
    /// 0.0 = linear highlights, 1.0 = smooth C1 matte-paper highlight shoulder (>72% luma).
    public var matteHighlights: Double
    /// 0.0 = standard warm shift, 1.0 = enhanced 480-490nm cyan-blue melanopic suppression (CIE S 026).
    public var melanopicWeight: Double

    public init(
        blueLightReduction: Double = 0.36,
        softness: Double = 0.0,
        edgeBlur: Double = 0.38,
        vignette: Double = 0.34,
        glareSoftening: Double = 0.24,
        matteHighlights: Double = 0.50,
        melanopicWeight: Double = 0.25
    ) {
        self.blueLightReduction = Self.clamp(blueLightReduction)
        self.softness = Self.clamp(softness)
        self.edgeBlur = Self.clamp(edgeBlur)
        self.vignette = Self.clamp(vignette)
        self.glareSoftening = Self.clamp(glareSoftening)
        self.matteHighlights = Self.clamp(matteHighlights)
        self.melanopicWeight = Self.clamp(melanopicWeight)
    }

    public static func clamp(_ value: Double) -> Double {
        min(max(value, 0.0), 1.0)
    }

    public static func inferredMelanopicWeight(forBlueLightReduction reduction: Double) -> Double {
        clamp((clamp(reduction) - 0.15) / 0.75)
    }

    /// Optional subtle micro-softening blur radius in the focus area (capped low so text stays legible).
    public var globalBlurRadiusPoints: Double {
        Self.clamp(softness) * 0.60
    }

    /// Additional radial blur radius in points applied smoothly toward edges and corners.
    public var edgeBlurRadiusPoints: Double {
        Self.clamp(edgeBlur) * 4.8
    }

    /// Total maximum blur radius at the extreme corners in points.
    public var maxBlurRadiusPoints: Double {
        globalBlurRadiusPoints + edgeBlurRadiusPoints
    }

    /// Peak warm darkening opacity at the extreme screen corners.
    public var maxVignetteOpacity: Double {
        Self.clamp(vignette) * 0.58
    }

    /// Approximate equivalent correlated color temperature in Kelvin.
    public var approximateKelvin: Int {
        ColorTemperature.approximateKelvin(forBlueLightReduction: blueLightReduction)
    }

    /// Returns the matching preset if user-facing sliders are within a small epsilon.
    public var matchingPreset: ComfortPreset? {
        for preset in ComfortPreset.allCases {
            let p = preset.configuration
            if abs(p.blueLightReduction - blueLightReduction) < 0.015,
               abs(p.softness - softness) < 0.015,
               abs(p.edgeBlur - edgeBlur) < 0.015,
               abs(p.vignette - vignette) < 0.015,
               abs(p.glareSoftening - glareSoftening) < 0.015,
               abs(p.matteHighlights - matteHighlights) < 0.015 {
                return preset
            }
        }
        return nil
    }
}

/// Persistent observable state driving the CalmEye overlays and menu bar UI.
@MainActor
public final class EyeComfortSettings: ObservableObject {
    private enum StorageKey {
        static let settingsVersion = "calmeye.settingsVersion"
        static let isEnabled = "calmeye.isEnabled"
        static let blueLightReduction = "calmeye.blueLightReduction"
        static let softness = "calmeye.softness"
        static let edgeBlur = "calmeye.edgeBlur"
        static let vignette = "calmeye.vignette"
        static let glareSoftening = "calmeye.glareSoftening"
        static let matteHighlights = "calmeye.matteHighlights"
        static let hideFromScreenshots = "calmeye.hideFromScreenshots"
        static let followPointer = "calmeye.followPointer"
        static let circadianAutoSchedule = "calmeye.circadianAutoSchedule"
        static let bedtimeHour = "calmeye.bedtimeHour"
        static let blinkCueEnabled = "calmeye.blinkCueEnabled"
        static let breakReminderEnabled = "calmeye.breakReminderEnabled"
    }

    private static let currentSettingsVersion = 3
    private let defaults: UserDefaults

    @Published public var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: StorageKey.isEnabled) }
    }

    @Published public var blueLightReduction: Double {
        didSet {
            let clamped = ComfortConfiguration.clamp(blueLightReduction)
            if clamped != blueLightReduction { blueLightReduction = clamped; return }
            defaults.set(clamped, forKey: StorageKey.blueLightReduction)
        }
    }

    @Published public var softness: Double {
        didSet {
            let clamped = ComfortConfiguration.clamp(softness)
            if clamped != softness { softness = clamped; return }
            defaults.set(clamped, forKey: StorageKey.softness)
        }
    }

    @Published public var edgeBlur: Double {
        didSet {
            let clamped = ComfortConfiguration.clamp(edgeBlur)
            if clamped != edgeBlur { edgeBlur = clamped; return }
            defaults.set(clamped, forKey: StorageKey.edgeBlur)
        }
    }

    @Published public var vignette: Double {
        didSet {
            let clamped = ComfortConfiguration.clamp(vignette)
            if clamped != vignette { vignette = clamped; return }
            defaults.set(clamped, forKey: StorageKey.vignette)
        }
    }

    @Published public var glareSoftening: Double {
        didSet {
            let clamped = ComfortConfiguration.clamp(glareSoftening)
            if clamped != glareSoftening { glareSoftening = clamped; return }
            defaults.set(clamped, forKey: StorageKey.glareSoftening)
        }
    }

    @Published public var matteHighlights: Double {
        didSet {
            let clamped = ComfortConfiguration.clamp(matteHighlights)
            if clamped != matteHighlights { matteHighlights = clamped; return }
            defaults.set(clamped, forKey: StorageKey.matteHighlights)
        }
    }

    @Published public var hideFromScreenshots: Bool {
        didSet { defaults.set(hideFromScreenshots, forKey: StorageKey.hideFromScreenshots) }
    }

    @Published public var followPointer: Bool {
        didSet { defaults.set(followPointer, forKey: StorageKey.followPointer) }
    }

    /// Feature #1: Automatically transition cyan-blue & luminance along a CIE S 026 circadian schedule.
    @Published public var circadianAutoSchedule: Bool {
        didSet { defaults.set(circadianAutoSchedule, forKey: StorageKey.circadianAutoSchedule) }
    }

    /// Habitual bedtime hour in [20, 26] (8 PM through 2 AM) for circadian wind-down scheduling.
    @Published public var bedtimeHour: Int {
        didSet {
            let clamped = min(max(bedtimeHour, 20), 26)
            if clamped != bedtimeHour { bedtimeHour = clamped; return }
            defaults.set(clamped, forKey: StorageKey.bedtimeHour)
        }
    }

    /// Feature #3: Gentle subconscious peripheral vignette pulse every ~14s to nudge complete blinks.
    @Published public var blinkCueEnabled: Bool {
        didSet { defaults.set(blinkCueEnabled, forKey: StorageKey.blinkCueEnabled) }
    }

    /// Feature #4: Active-time 20-20-20 accommodative rest break every 20 minutes of active screen use.
    @Published public var breakReminderEnabled: Bool {
        didSet { defaults.set(breakReminderEnabled, forKey: StorageKey.breakReminderEnabled) }
    }

    /// Optional end date when temporarily paused.
    @Published public var pauseEndDate: Date? = nil

    public var isPaused: Bool {
        guard let end = pauseEndDate else { return false }
        return end > Date()
    }

    public var isEffectivelyActive: Bool {
        isEnabled && !isPaused
    }

    /// Manual slider configuration (used directly when `circadianAutoSchedule` is off).
    public var manualConfiguration: ComfortConfiguration {
        ComfortConfiguration(
            blueLightReduction: blueLightReduction,
            softness: softness,
            edgeBlur: edgeBlur,
            vignette: vignette,
            glareSoftening: glareSoftening,
            matteHighlights: matteHighlights,
            melanopicWeight: ComfortConfiguration.inferredMelanopicWeight(forBlueLightReduction: blueLightReduction)
        )
    }

    /// Current effective configuration (either circadian-evaluated or manual).
    public func effectiveConfiguration(at date: Date = Date()) -> ComfortConfiguration {
        if circadianAutoSchedule {
            let evaluated = CircadianSchedule(bedtimeHour: bedtimeHour).evaluate(at: date).configuration
            // Preserve user's explicit Focus Softness preference even in circadian auto mode
            return ComfortConfiguration(
                blueLightReduction: evaluated.blueLightReduction,
                softness: softness,
                edgeBlur: evaluated.edgeBlur,
                vignette: evaluated.vignette,
                glareSoftening: evaluated.glareSoftening,
                matteHighlights: evaluated.matteHighlights,
                melanopicWeight: evaluated.melanopicWeight
            )
        }
        return manualConfiguration
    }

    /// Convenience accessor for current effective configuration.
    public var configuration: ComfortConfiguration {
        effectiveConfiguration(at: Date())
    }

    /// Current circadian phase when auto schedule is active.
    public func currentCircadianPhase(at date: Date = Date()) -> CircadianPhase {
        CircadianSchedule(bedtimeHour: bedtimeHour).evaluate(at: date).phase
    }

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let defaultConfig = ComfortPreset.allDay.configuration

        if defaults.object(forKey: StorageKey.isEnabled) != nil {
            self.isEnabled = defaults.bool(forKey: StorageKey.isEnabled)
        } else {
            self.isEnabled = true
        }

        let savedVersion = defaults.integer(forKey: StorageKey.settingsVersion)
        let hadLegacyPrefs = savedVersion > 0 || defaults.object(forKey: StorageKey.softness) != nil
        if savedVersion < 2 && hadLegacyPrefs {
            defaults.set(0.0, forKey: StorageKey.softness)
        }
        if savedVersion < 3 && hadLegacyPrefs {
            // Enable Matte Paper gently on upgrade from v1/v2
            if defaults.object(forKey: StorageKey.matteHighlights) == nil {
                defaults.set(defaultConfig.matteHighlights, forKey: StorageKey.matteHighlights)
            }
        }
        defaults.set(Self.currentSettingsVersion, forKey: StorageKey.settingsVersion)

        self.blueLightReduction = defaults.object(forKey: StorageKey.blueLightReduction) != nil
            ? ComfortConfiguration.clamp(defaults.double(forKey: StorageKey.blueLightReduction))
            : defaultConfig.blueLightReduction

        self.softness = defaults.object(forKey: StorageKey.softness) != nil
            ? ComfortConfiguration.clamp(defaults.double(forKey: StorageKey.softness))
            : defaultConfig.softness

        self.edgeBlur = defaults.object(forKey: StorageKey.edgeBlur) != nil
            ? ComfortConfiguration.clamp(defaults.double(forKey: StorageKey.edgeBlur))
            : defaultConfig.edgeBlur

        self.vignette = defaults.object(forKey: StorageKey.vignette) != nil
            ? ComfortConfiguration.clamp(defaults.double(forKey: StorageKey.vignette))
            : defaultConfig.vignette

        self.glareSoftening = defaults.object(forKey: StorageKey.glareSoftening) != nil
            ? ComfortConfiguration.clamp(defaults.double(forKey: StorageKey.glareSoftening))
            : defaultConfig.glareSoftening

        self.matteHighlights = defaults.object(forKey: StorageKey.matteHighlights) != nil
            ? ComfortConfiguration.clamp(defaults.double(forKey: StorageKey.matteHighlights))
            : defaultConfig.matteHighlights

        self.hideFromScreenshots = defaults.object(forKey: StorageKey.hideFromScreenshots) != nil
            ? defaults.bool(forKey: StorageKey.hideFromScreenshots)
            : true

        self.followPointer = defaults.object(forKey: StorageKey.followPointer) != nil
            ? defaults.bool(forKey: StorageKey.followPointer)
            : true

        self.circadianAutoSchedule = defaults.object(forKey: StorageKey.circadianAutoSchedule) != nil
            ? defaults.bool(forKey: StorageKey.circadianAutoSchedule)
            : false

        self.bedtimeHour = defaults.object(forKey: StorageKey.bedtimeHour) != nil
            ? min(max(defaults.integer(forKey: StorageKey.bedtimeHour), 20), 26)
            : 23

        self.blinkCueEnabled = defaults.object(forKey: StorageKey.blinkCueEnabled) != nil
            ? defaults.bool(forKey: StorageKey.blinkCueEnabled)
            : true

        self.breakReminderEnabled = defaults.object(forKey: StorageKey.breakReminderEnabled) != nil
            ? defaults.bool(forKey: StorageKey.breakReminderEnabled)
            : true
    }

    public func apply(preset: ComfortPreset) {
        let config = preset.configuration
        circadianAutoSchedule = false
        blueLightReduction = config.blueLightReduction
        softness = config.softness
        edgeBlur = config.edgeBlur
        vignette = config.vignette
        glareSoftening = config.glareSoftening
        matteHighlights = config.matteHighlights
        pauseEndDate = nil
        if !isEnabled {
            isEnabled = true
        }
    }

    public func resetToDefault() {
        apply(preset: .allDay)
        followPointer = true
        blinkCueEnabled = true
        breakReminderEnabled = true
        bedtimeHour = 23
    }

    public func pause(forMinutes minutes: Int) {
        pauseEndDate = Date().addingTimeInterval(TimeInterval(minutes * 60))
    }

    public func resumeFromPause() {
        pauseEndDate = nil
    }
}
