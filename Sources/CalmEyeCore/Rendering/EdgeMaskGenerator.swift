import Foundation
import CoreGraphics

/// Generates aspect-aware smooth radial masks for variable edge blur and warm vignetting.
public enum EdgeMaskGenerator {
    static let sRGB = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
    static let deviceGray = CGColorSpaceCreateDeviceGray()

    /// Precomputed 1D LUT for `|d|^2.4` on `[0, 2.0]` (eliminates all `pow()` calls during pointer tracking).
    static let powerLUTSize = 2048
    static let powerLUTMaxD: Float = 2.0
    static let powerLUT: [Float] = {
        var table = [Float](repeating: 0, count: powerLUTSize)
        let inv = Double(powerLUTMaxD) / Double(powerLUTSize - 1)
        for i in 0..<powerLUTSize {
            table[i] = Float(pow(Double(i) * inv, 2.4))
        }
        return table
    }()

    /// Precomputed 1D falloff LUT mapping `s = |dx|^2.4 + |dy|^2.4` in `[0, blurLUTMaxS]`
    /// to `smootherstep(0.56, 1.26, s^(1/2.4))` for ultra-fast pointer-following mask generation.
    static let blurLUTSize = 1024
    static let blurLUTMaxS: Float = 1.80 // r = 1.26 => r^2.4 ≈ 1.741
    static let blurFalloffLUT: [Float] = {
        var table = [Float](repeating: 1.0, count: blurLUTSize)
        let inv = Double(blurLUTMaxS) / Double(blurLUTSize - 1)
        for i in 0..<blurLUTSize {
            let s = Double(i) * inv
            let r = pow(s, 1.0 / 2.4)
            table[i] = Float(smootherstep(0.56, 1.26, r))
        }
        return table
    }()

    /// Quintic smoothstep with zero 1st and 2nd derivatives at endpoints for imperceptible transitions.
    @inline(__always)
    public static func smootherstep(_ edge0: Double, _ edge1: Double, _ x: Double) -> Double {
        guard edge1 > edge0 else { return x >= edge1 ? 1.0 : 0.0 }
        let t = min(max((x - edge0) / (edge1 - edge0), 0.0), 1.0)
        return t * t * t * (t * (t * 6.0 - 15.0) + 10.0)
    }

    /// Superellipse radial metric tailored to rectangular displays.
    /// Returns 0 at center, 1.0 at mid-edges, and ~1.335 at extreme corners.
    @inline(__always)
    public static func superellipseDistance(nx: Double, ny: Double, power: Double = 2.4) -> Double {
        let ax = pow(abs(nx), power)
        let ay = pow(abs(ny), power)
        return pow(ax + ay, 1.0 / power)
    }

    /// Computes normalized edge-blur mask intensity in [baseRatio, 1.0] at normalized screen point (nx, ny)
    /// relative to a focal center `(centerX, centerY)` in screen-normalized coordinates (+X right, +Y up).
    @inline(__always)
    public static func blurMaskValue(
        nx: Double,
        ny: Double,
        baseRatio: Double,
        centerX: Double = 0.0,
        centerY: Double = 0.0
    ) -> Double {
        let base = ComfortConfiguration.clamp(baseRatio)
        let r = superellipseDistance(nx: nx - centerX, ny: ny - centerY, power: 2.4)
        let falloff = smootherstep(0.56, 1.26, r)
        return base + (1.0 - base) * falloff
    }

    /// Computes warm vignette alpha in [0, maxOpacity] at normalized screen point (nx, ny)
    /// relative to a focal center `(centerX, centerY)` in screen-normalized coordinates (+X right, +Y up).
    @inline(__always)
    public static func vignetteAlpha(
        nx: Double,
        ny: Double,
        maxOpacity: Double,
        centerX: Double = 0.0,
        centerY: Double = 0.0
    ) -> Double {
        let peak = ComfortConfiguration.clamp(maxOpacity)
        if peak <= 0.0005 { return 0.0 }
        let r = superellipseDistance(nx: nx - centerX, ny: ny - centerY, power: 2.35)
        let t = smootherstep(0.50, 1.335, r)
        return peak * pow(t, 1.35)
    }

    /// Generates an 8-bit `alphaOnly` CGImage (1 byte/pixel — 4x smaller than RGBA, bit-exact in `variableBlur`).
    /// Coordinate convention: `(centerX, centerY)` uses +X right, +Y up (AppKit screen space),
    /// while CGImage row 0 is at the top (+Y = +1.0).
    public static func makeVariableBlurMask(
        width: Int = 64,
        height: Int = 40,
        baseRatio: Double,
        centerX: Double = 0.0,
        centerY: Double = 0.0
    ) -> CGImage? {
        let renderer = VariableBlurMaskRenderer(width: max(width, 8), height: max(height, 8))
        return renderer.render(baseRatio: baseRatio, centerX: centerX, centerY: centerY)
    }

    /// Generates a smooth, band-free **16-bit per component (65,536-level)** warm-umber radial vignette CGImage.
    public static func makeVignetteImage(
        width: Int = 384,
        height: Int = 240,
        maxOpacity: Double,
        extent: Double = 1.0
    ) -> CGImage? {
        let w = max(width, 8)
        let h = max(height, 8)
        let range = max(extent, 1.0)
        var pixels = [UInt16](repeating: 0, count: w * h * 4)

        let tintR = 16.0 / 255.0
        let tintG = 10.0 / 255.0
        let tintB = 5.0 / 255.0
        let maxU16 = 65535.0

        for y in 0..<h {
            let ny = (1.0 - ((Double(y) + 0.5) / Double(h)) * 2.0) * range
            let rowOffset = y * w * 4
            for x in 0..<w {
                let nx = (((Double(x) + 0.5) / Double(w)) * 2.0 - 1.0) * range
                let alpha = vignetteAlpha(nx: nx, ny: ny, maxOpacity: maxOpacity)
                let idx = rowOffset + x * 4
                if alpha <= 0.00001 {
                    pixels[idx] = 0
                    pixels[idx + 1] = 0
                    pixels[idx + 2] = 0
                    pixels[idx + 3] = 0
                } else {
                    let a16 = UInt16(min(max((alpha * maxU16).rounded(), 0.0), maxU16))
                    let effAlpha = Double(a16) / maxU16
                    pixels[idx]     = UInt16(min(max((tintR * effAlpha * maxU16).rounded(), 0.0), Double(a16)))
                    pixels[idx + 1] = UInt16(min(max((tintG * effAlpha * maxU16).rounded(), 0.0), Double(a16)))
                    pixels[idx + 2] = UInt16(min(max((tintB * effAlpha * maxU16).rounded(), 0.0), Double(a16)))
                    pixels[idx + 3] = a16
                }
            }
        }

        return makeRGBA16Image(pixels: pixels, width: w, height: h)
    }

    /// Generates a band-free **16-bit per component (65,536-level)** warm-amber peripheral rim halo.
    public static func makeBlinkCueRimImage(
        width: Int = 256,
        height: Int = 160
    ) -> CGImage? {
        let w = max(width, 8)
        let h = max(height, 8)
        var pixels = [UInt16](repeating: 0, count: w * h * 4)

        let tintR = 255.0 / 255.0
        let tintG = 196.0 / 255.0
        let tintB = 122.0 / 255.0
        let maxU16 = 65535.0

        for y in 0..<h {
            let ny = 1.0 - ((Double(y) + 0.5) / Double(h)) * 2.0
            let absY = abs(ny)
            let rowOffset = y * w * 4
            for x in 0..<w {
                let nx = ((Double(x) + 0.5) / Double(w)) * 2.0 - 1.0
                let absX = abs(nx)

                let edgeDist = max(absX * 0.94, absY)
                let rim = smootherstep(0.80, 1.0, edgeDist)
                let alpha = pow(rim, 1.4)

                let idx = rowOffset + x * 4
                if alpha <= 0.00001 {
                    pixels[idx] = 0
                    pixels[idx + 1] = 0
                    pixels[idx + 2] = 0
                    pixels[idx + 3] = 0
                } else {
                    let a16 = UInt16(min(max((alpha * maxU16).rounded(), 0.0), maxU16))
                    let effAlpha = Double(a16) / maxU16
                    pixels[idx]     = UInt16(min(max((tintR * effAlpha * maxU16).rounded(), 0.0), Double(a16)))
                    pixels[idx + 1] = UInt16(min(max((tintG * effAlpha * maxU16).rounded(), 0.0), Double(a16)))
                    pixels[idx + 2] = UInt16(min(max((tintB * effAlpha * maxU16).rounded(), 0.0), Double(a16)))
                    pixels[idx + 3] = a16
                }
            }
        }

        return makeRGBA16Image(pixels: pixels, width: w, height: h)
    }

    /// Generates a band-free **16-bit per component (65,536-level)** oversized radial blur mask
    /// spanning `[-extent, +extent]` (0 in the crisp focus zone, 65535 at peripheral edges).
    public static func makeOversizedEdgeBlurMask(
        width: Int = 256,
        height: Int = 160,
        extent: Double = 2.15
    ) -> CGImage? {
        let w = max(width, 8)
        let h = max(height, 8)
        let range = max(extent, 1.0)
        var pixels = [UInt16](repeating: 0, count: w * h * 4)
        let maxU16 = 65535.0

        for y in 0..<h {
            let ny = (1.0 - ((Double(y) + 0.5) / Double(h)) * 2.0) * range
            let rowOffset = y * w * 4
            for x in 0..<w {
                let nx = (((Double(x) + 0.5) / Double(w)) * 2.0 - 1.0) * range
                let v = blurMaskValue(nx: nx, ny: ny, baseRatio: 0.0)
                let idx = rowOffset + x * 4
                let a16: UInt16
                if v <= 0.00001 {
                    a16 = 0
                } else if v >= 0.99999 {
                    a16 = 65535
                } else {
                    a16 = UInt16(min(max((v * maxU16).rounded(), 0.0), maxU16))
                }
                pixels[idx] = a16
                pixels[idx + 1] = a16
                pixels[idx + 2] = a16
                pixels[idx + 3] = a16
            }
        }

        return makeRGBA16Image(pixels: pixels, width: w, height: h)
    }

    private static func makeRGBA16Image(pixels: [UInt16], width: Int, height: Int) -> CGImage? {
        let data = pixels.withUnsafeBytes { Data($0) }
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let bitmapInfo = CGBitmapInfo(
            rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder16Little.rawValue
        )
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 16,
            bitsPerPixel: 64,
            bytesPerRow: width * 8,
            space: sRGB,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: true,
            intent: .defaultIntent
        )
    }
}

/// Zero-allocation reusable 8-bit `alphaOnly` variable-blur mask renderer.
///
/// Reuses a single `CGContext` pixel buffer and precomputed `Float` power/falloff LUTs so pointer-following
/// mask updates perform zero heap allocations and zero `pow()` calls (~5 microseconds per frame).
public final class VariableBlurMaskRenderer {
    public let width: Int
    public let height: Int

    private let context: CGContext?
    private let basePointer: UnsafeMutablePointer<UInt8>?
    private var xPow: [Float]
    private var yPow: [Float]

    public init(width: Int, height: Int) {
        let w = max(width, 8)
        let h = max(height, 8)
        self.width = w
        self.height = h
        self.xPow = [Float](repeating: 0, count: w)
        self.yPow = [Float](repeating: 0, count: h)

        let ctx = CGContext(
            data: nil,
            width: w,
            height: h,
            bitsPerComponent: 8,
            bytesPerRow: w,
            space: EdgeMaskGenerator.deviceGray,
            bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue
        )
        self.context = ctx
        self.basePointer = ctx?.data?.assumingMemoryBound(to: UInt8.self)
    }

    /// Renders an 8-bit `alphaOnly` `CGImage` for the given focal center and base softness ratio.
    public func render(baseRatio: Double, centerX: Double, centerY: Double) -> CGImage? {
        guard let ctx = context, let dst = basePointer else { return nil }

        let w = width
        let h = height
        let base = Float(ComfortConfiguration.clamp(baseRatio))
        let span = 1.0 - base
        let cx = Float(centerX)
        let cy = Float(centerY)

        let invW = 2.0 / Float(w)
        let invH = 2.0 / Float(h)
        let powScale = Float(EdgeMaskGenerator.powerLUTSize - 1) / EdgeMaskGenerator.powerLUTMaxD
        let maxPowIdx = EdgeMaskGenerator.powerLUTSize - 1
        let maxD = EdgeMaskGenerator.powerLUTMaxD

        EdgeMaskGenerator.powerLUT.withUnsafeBufferPointer { pLut in
            for x in 0..<w {
                let dx = abs((Float(x) + 0.5) * invW - 1.0 - cx)
                if dx >= maxD {
                    xPow[x] = EdgeMaskGenerator.blurLUTMaxS
                } else {
                    let idx = min(Int(dx * powScale + 0.5), maxPowIdx)
                    xPow[x] = pLut[idx]
                }
            }
            for y in 0..<h {
                // Row 0 of CGImage maps to top of screen (+1.0), row h-1 maps to bottom (-1.0)
                let dy = abs(1.0 - (Float(y) + 0.5) * invH - cy)
                if dy >= maxD {
                    yPow[y] = EdgeMaskGenerator.blurLUTMaxS
                } else {
                    let idx = min(Int(dy * powScale + 0.5), maxPowIdx)
                    yPow[y] = pLut[idx]
                }
            }
        }

        let maxS = EdgeMaskGenerator.blurLUTMaxS
        let lutScale = Float(EdgeMaskGenerator.blurLUTSize - 1) / maxS
        let maxLutIdx = EdgeMaskGenerator.blurLUTSize - 1
        let baseByte = UInt8(min(max((base * 255.0 + 0.5), 0.0), 255.0))

        EdgeMaskGenerator.blurFalloffLUT.withUnsafeBufferPointer { fLut in
            xPow.withUnsafeBufferPointer { xp in
                yPow.withUnsafeBufferPointer { yp in
                    for y in 0..<h {
                        let yv = yp[y]
                        let row = dst.advanced(by: y * w)
                        for x in 0..<w {
                            let s = xp[x] + yv
                            if s >= maxS {
                                row[x] = 255
                            } else if s <= 0.24 {
                                // Fast path inside the crisp central focal zone (0.56^2.4 ≈ 0.249)
                                row[x] = baseByte
                            } else {
                                let fIdx = s * lutScale
                                let i0 = Int(fIdx)
                                let falloff: Float
                                if i0 >= maxLutIdx {
                                    falloff = 1.0
                                } else {
                                    let frac = fIdx - Float(i0)
                                    falloff = fLut[i0] + (fLut[i0 + 1] - fLut[i0]) * frac
                                }
                                let v = (base + span * falloff) * 255.0 + 0.5
                                row[x] = UInt8(min(max(Int(v), 0), 255))
                            }
                        }
                    }
                }
            }
        }

        return ctx.makeImage()
    }
}

/// Shared main-actor cache so multiple displays with matching aspect ratios reuse the same static GPU textures.
@MainActor
public final class PeripheralTextureCache {
    public static let shared = PeripheralTextureCache()

    private var vignetteImages: [Int: CGImage] = [:]
    private var blinkRimImages: [Int: CGImage] = [:]
    private var edgeBlurMaskImages: [Int: CGImage] = [:]

    private init() {}

    public func vignetteImage(aspectBucket: Int, width: Int, height: Int, extent: Double) -> CGImage? {
        if let cached = vignetteImages[aspectBucket] {
            return cached
        }
        guard let created = EdgeMaskGenerator.makeVignetteImage(
            width: width,
            height: height,
            maxOpacity: 1.0,
            extent: extent
        ) else { return nil }
        vignetteImages[aspectBucket] = created
        return created
    }

    public func edgeBlurMaskImage(aspectBucket: Int, width: Int, height: Int, extent: Double) -> CGImage? {
        if let cached = edgeBlurMaskImages[aspectBucket] {
            return cached
        }
        guard let created = EdgeMaskGenerator.makeOversizedEdgeBlurMask(
            width: width,
            height: height,
            extent: extent
        ) else { return nil }
        edgeBlurMaskImages[aspectBucket] = created
        return created
    }

    public func blinkRimImage(aspectBucket: Int, width: Int, height: Int) -> CGImage? {
        if let cached = blinkRimImages[aspectBucket] {
            return cached
        }
        guard let created = EdgeMaskGenerator.makeBlinkCueRimImage(width: width, height: height) else {
            return nil
        }
        blinkRimImages[aspectBucket] = created
        return created
    }

    public func clearBlinkRimCache() {
        blinkRimImages.removeAll()
    }
}

/// Pure 1:1 coordinate mapper converting global AppKit pointer position to per-display normalized `[-1, 1]` coordinates.
public enum PointerFocusMapper {
    /// Returns exact 1:1 normalized `(nx, ny)` in `[-1, 1]` when `point` lies within `displayFrame`,
    /// or `(0, 0)` (screen center) when the pointer is on another display or follow is disabled.
    public static func normalizedCenter(for point: CGPoint?, in displayFrame: CGRect) -> (nx: Double, ny: Double) {
        guard let point,
              displayFrame.width > 1,
              displayFrame.height > 1,
              displayFrame.contains(point) else {
            return (0.0, 0.0)
        }
        let nx = ((Double(point.x - displayFrame.minX) / Double(displayFrame.width)) * 2.0) - 1.0
        let ny = ((Double(point.y - displayFrame.minY) / Double(displayFrame.height)) * 2.0) - 1.0
        return (
            nx: min(max(nx, -1.0), 1.0),
            ny: min(max(ny, -1.0), 1.0)
        )
    }
}

/// Pure-math balanced exponential pointer follower for calm, jitter-free focal gliding.
public struct SoftPointerSmoother: Equatable, Sendable {
    public var currentX: Double
    public var currentY: Double

    /// How strongly the focal zone drifts toward the pointer (0 = locked center, 1 = full lock).
    /// 0.56 keeps corners clear with calm, restrained motion.
    public let followInfluence: Double

    /// Exponential damping time constant in seconds (~0.165s = calm, balanced glide).
    public let timeConstant: Double

    public init(
        currentX: Double = 0.0,
        currentY: Double = 0.0,
        followInfluence: Double = 0.56,
        timeConstant: Double = 0.165
    ) {
        self.currentX = currentX
        self.currentY = currentY
        self.followInfluence = followInfluence
        self.timeConstant = max(timeConstant, 0.01)
    }

    /// Advances the smoothed focal center toward a raw normalized target `(targetX, targetY)` in `[-1, 1]`.
    /// Returns `true` if the focal center moved meaningfully and visual layers should update.
    @discardableResult
    public mutating func step(
        towardRawX targetX: Double?,
        rawY targetY: Double?,
        dt: Double
    ) -> Bool {
        let goalX: Double
        let goalY: Double
        if let tx = targetX, let ty = targetY {
            goalX = min(max(tx, -1.0), 1.0) * followInfluence
            goalY = min(max(ty, -1.0), 1.0) * followInfluence
        } else {
            goalX = 0.0
            goalY = 0.0
        }

        let dx = goalX - currentX
        let dy = goalY - currentY
        let distSq = dx * dx + dy * dy

        if distSq < 0.00000036 { // < 0.0006 normalized units
            if currentX != goalX || currentY != goalY {
                currentX = goalX
                currentY = goalY
                return true
            }
            return false
        }

        let clampedDt = min(max(dt, 0.001), 0.1)
        let alpha = 1.0 - exp(-clampedDt / timeConstant)
        currentX += dx * alpha
        currentY += dy * alpha
        return true
    }
}
