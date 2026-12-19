import Foundation
import QuartzCore
import CoreGraphics

/// Safe runtime bridge to QuartzCore's WindowServer-aware `CABackdropLayer` and `CAFilter` classes.
public enum CAFilterBridge {
    /// Checks whether the current macOS runtime exposes `CABackdropLayer` and `CAFilter`.
    public static var isBackdropSupported: Bool {
        NSClassFromString("CABackdropLayer") != nil && NSClassFromString("CAFilter") != nil
    }

    /// Creates a `CABackdropLayer` configured for full-resolution behind-window GPU compositing.
    public static func makeBackdropLayer() -> CALayer? {
        guard let backdropClass = NSClassFromString("CABackdropLayer") as? CALayer.Type else {
            return nil
        }
        let layer = backdropClass.init()
        layer.name = "RooyeBackdrop"
        layer.masksToBounds = true
        layer.setValue(true, forKey: "enabled")
        layer.setValue(true, forKey: "windowServerAware")
        layer.setValue(1.0, forKey: "scale")
        layer.setValue(false, forKey: "disablesOccludedBackdropBlurs")
        layer.setValue(false, forKey: "reducesCaptureBitDepth")
        layer.setValue(false, forKey: "allowsInPlaceFiltering")
        return layer
    }

    /// Creates a QuartzCore `CAFilter` of the given type name.
    private static func makeFilter(type: String) -> NSObject? {
        guard let filterClass = NSClassFromString("CAFilter") as? NSObject.Type else {
            return nil
        }
        let selector = NSSelectorFromString("filterWithType:")
        guard filterClass.responds(to: selector) else {
            return nil
        }
        return filterClass.perform(selector, with: type)?.takeUnretainedValue() as? NSObject
    }

    /// Creates a `colorMatrix` CAFilter for blue-light reduction and glare softening.
    public static func makeColorMatrixFilter(matrix: RooyeColorMatrix) -> NSObject? {
        guard let filter = makeFilter(type: "colorMatrix") else {
            return nil
        }
        var raw = matrix
        let value = NSValue(bytes: &raw, objCType: "{CAColorMatrix=ffffffffffffffffffff}")
        filter.setValue(value, forKey: "inputColorMatrix")
        return filter
    }

    /// Creates a `curves` CAFilter using 4 cubic Bézier control points `[y0, y1, y2, y3]`
    /// that softly roll off harsh whites while keeping dark mode, midtones, and hues vibrant.
    public static func makeMatteHighlightFilter(strength: Double) -> NSObject? {
        let clamped = ComfortConfiguration.clamp(strength)
        guard clamped > 0.005, let filter = makeFilter(type: "curves") else {
            return nil
        }
        let controlPoints = ColorTemperature.matteHighlightBezierControlPoints(strength: clamped)
            .map { NSNumber(value: $0) }
        filter.setValue(controlPoints, forKey: "inputRedValues")
        filter.setValue(controlPoints, forKey: "inputGreenValues")
        filter.setValue(controlPoints, forKey: "inputBlueValues")
        return filter
    }

    /// Creates a uniform `gaussianBlur` CAFilter.
    /// Pass `quality: "low"` for downsampled peripheral/break blurs to minimize GPU ALU & memory bandwidth.
    public static func makeGaussianBlurFilter(radius: Double, quality: String = "default") -> NSObject? {
        guard radius > 0.001, let filter = makeFilter(type: "gaussianBlur") else {
            return nil
        }
        filter.setValue(radius, forKey: "inputRadius")
        filter.setValue(quality, forKey: "inputQuality")
        filter.setValue(true, forKey: "inputNormalizeEdges")
        filter.setValue(false, forKey: "inputHardEdges")
        filter.setValue(true, forKey: "inputDither")
        return filter
    }

    public static let variableBlurFilterName = "rooyeVariableBlur"

    /// Creates a `variableBlur` CAFilter using a radial mask image so edges blur slightly more than the center.
    public static func makeVariableBlurFilter(radius: Double, maskImage: CGImage) -> NSObject? {
        guard radius > 0.001, let filter = makeFilter(type: "variableBlur") else {
            return nil
        }
        filter.setValue(variableBlurFilterName, forKey: "name")
        filter.setValue(radius, forKey: "inputRadius")
        filter.setValue(maskImage, forKey: "inputMaskImage")
        filter.setValue("default", forKey: "inputQuality")
        filter.setValue(true, forKey: "inputNormalizeEdges")
        filter.setValue(true, forKey: "inputDither")
        return filter
    }

    /// Updates only the `inputMaskImage` of an active `variableBlur` filter in-place via key path.
    public static func updateVariableBlurMask(_ maskImage: CGImage, on backdropLayer: CALayer) {
        backdropLayer.setValue(maskImage, forKeyPath: "filters.\(variableBlurFilterName).inputMaskImage")
    }
}
