import Foundation

/// 4x5 row-major RGBA color transformation matrix matching QuartzCore's CAColorMatrix layout.
public struct RooyeColorMatrix: Equatable, Sendable {
    public var m11, m12, m13, m14, m15: Float
    public var m21, m22, m23, m24, m25: Float
    public var m31, m32, m33, m34, m35: Float
    public var m41, m42, m43, m44, m45: Float

    public init(
        m11: Float, m12: Float, m13: Float, m14: Float, m15: Float,
        m21: Float, m22: Float, m23: Float, m24: Float, m25: Float,
        m31: Float, m32: Float, m33: Float, m34: Float, m35: Float,
        m41: Float, m42: Float, m43: Float, m44: Float, m45: Float
    ) {
        self.m11 = m11; self.m12 = m12; self.m13 = m13; self.m14 = m14; self.m15 = m15
        self.m21 = m21; self.m22 = m22; self.m23 = m23; self.m24 = m24; self.m25 = m25
        self.m31 = m31; self.m32 = m32; self.m33 = m33; self.m34 = m34; self.m35 = m35
        self.m41 = m41; self.m42 = m42; self.m43 = m43; self.m44 = m44; self.m45 = m45
    }

    public static let identity = RooyeColorMatrix(
        m11: 1, m12: 0, m13: 0, m14: 0, m15: 0,
        m21: 0, m22: 1, m23: 0, m24: 0, m25: 0,
        m31: 0, m32: 0, m33: 1, m34: 0, m35: 0,
        m41: 0, m42: 0, m43: 0, m44: 1, m45: 0
    )

    public var isIdentity: Bool {
        self == .identity
    }
}

/// Computes eye-friendly blue/cyan-light reduction, melanopic weighting (CIE S 026),
/// glare softening, and matte-paper highlight compression curves.
public enum ColorTemperature {
    /// Converts normalized blue-light reduction [0, 1] into approximate correlated color temperature (Kelvin).
    /// 0.0 -> 6500K (D65 daylight), 1.0 -> 1900K (warm candlelight).
    public static func approximateKelvin(forBlueLightReduction reduction: Double) -> Int {
        let t = ComfortConfiguration.clamp(reduction)
        let kelvin = 6500.0 - 4600.0 * pow(t, 0.90)
        return Int((kelvin / 50.0).rounded() * 50.0)
    }

    /// Computes RGB channel multipliers along a smooth warm Planckian-inspired curve
    /// with optional CIE S 026 melanopic cyan-blue (480–490 nm) suppression and glare softening.
    ///
    /// Keeps black levels anchored at zero (no grey washout in dark mode) while
    /// attenuating short-wavelength cyan-blue light and intense pure-white glare.
    public static func channelMultipliers(
        blueLightReduction: Double,
        glareSoftening: Double,
        melanopicWeight: Double = 0.0
    ) -> (r: Float, g: Float, b: Float) {
        let warm = ComfortConfiguration.clamp(blueLightReduction)
        let glare = ComfortConfiguration.clamp(glareSoftening)
        let melanopic = ComfortConfiguration.clamp(melanopicWeight)

        // Planckian warm curve + extra 480-490nm cyan-green attenuation when melanopic protection is elevated
        let redTemp = 1.0 - 0.02 * pow(warm, 1.8)
        let greenTemp = 1.0 - (0.34 + 0.11 * melanopic) * pow(warm, 1.25)
        let blueTemp = 1.0 - min(0.88, (0.78 + 0.08 * melanopic) * pow(warm, 0.92))

        // Gentle white-point attenuation reduces stark #FFFFFF glare & melanopic EDI dose without muddying blacks.
        let luminanceGain = 1.0 - glare * 0.24

        return (
            r: Float(max(redTemp * luminanceGain, 0.15)),
            g: Float(max(greenTemp * luminanceGain, 0.10)),
            b: Float(max(blueTemp * luminanceGain, 0.05))
        )
    }

    /// Builds a 4x5 RGBA matrix combining blue/cyan-light attenuation and subtle micro-contrast softening.
    public static func colorMatrix(
        blueLightReduction: Double,
        glareSoftening: Double,
        melanopicWeight: Double = 0.0
    ) -> RooyeColorMatrix {
        let warm = ComfortConfiguration.clamp(blueLightReduction)
        let glare = ComfortConfiguration.clamp(glareSoftening)

        if warm <= 0.0005 && glare <= 0.0005 {
            return .identity
        }

        let mult = channelMultipliers(
            blueLightReduction: warm,
            glareSoftening: glare,
            melanopicWeight: melanopicWeight
        )

        // Subtle desaturation softens harsh neon chromatic contrast while staying natural for 24/7 use.
        let desat = Float(glare * 0.08 + warm * 0.05)
        let keep = 1.0 - desat
        let lr: Float = 0.2126 * desat
        let lg: Float = 0.7152 * desat
        let lb: Float = 0.0722 * desat

        return RooyeColorMatrix(
            m11: (keep + lr) * mult.r, m12: lg * mult.r,          m13: lb * mult.r,          m14: 0, m15: 0,
            m21: lr * mult.g,          m22: (keep + lg) * mult.g, m23: lb * mult.g,          m24: 0, m25: 0,
            m31: lr * mult.b,          m32: lg * mult.b,          m33: (keep + lb) * mult.b, m34: 0, m35: 0,
            m41: 0,                    m42: 0,                    m43: 0,                    m44: 1, m45: 0
        )
    }

    /// Returns the 4 cubic Bézier control points `[y0, y1, y2, y3]` expected by QuartzCore's `curves` filter
    /// for a smooth $C^\infty$ matte-paper highlight shoulder.
    ///
    /// At `strength = 0`, returns `[0, 1/3, 2/3, 1]` (exact identity `B(t) == t`).
    /// As `strength` increases to `1`, blacks (`0`) and dark/midtones stay near 1:1 while harsh `#FFFFFF`
    /// whites smoothly compress down to `0.86` matte ivory without muddying dark mode or shifting hues.
    public static func matteHighlightBezierControlPoints(strength: Double) -> [Double] {
        let s = ComfortConfiguration.clamp(strength)
        let y0 = 0.0
        let y1 = 1.0 / 3.0
        let y2 = (2.0 / 3.0) - 0.015 * s
        let y3 = 1.0 - 0.14 * s
        return [y0, y1, y2, y3]
    }

    /// Evaluates a 4-point 1D cubic Bézier curve at `t` in `[0, 1]`.
    public static func evaluateCubicBezier(_ pts: [Double], at t: Double) -> Double {
        guard pts.count == 4 else { return t }
        let u = min(max(t, 0.0), 1.0)
        let inv = 1.0 - u
        return inv * inv * inv * pts[0]
            + 3.0 * inv * inv * u * pts[1]
            + 3.0 * inv * u * u * pts[2]
            + u * u * u * pts[3]
    }
}
