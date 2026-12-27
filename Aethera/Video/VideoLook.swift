import CoreImage
import CoreImage.CIFilterBuiltins

/// A colour treatment made of Core Image's own filters, light enough for the live player.
struct VideoLook: Equatable, Sendable, Identifiable {
    let name: String
    var exposure = 0.0
    var contrast = 1.0
    var saturation = 1.0
    /// Kelvin the picture is moved by: under 0 cooler, over 0 warmer.
    var warmth = 0.0
    /// Lifted blacks in linear light (0.007 is about a tenth of white on screen): the soft film floor.
    var fade = 0.0
    var vignette = 0.0
    var mono = false

    var id: String { name }

    static let natural = VideoLook(name: "natural")
    static let all: [VideoLook] = [
        natural,
        VideoLook(name: "clean", exposure: 0.12, contrast: 1.04, saturation: 1.06),
        VideoLook(name: "punch", exposure: 0.08, contrast: 1.07, saturation: 1.12, vignette: 0.3),
        VideoLook(name: "warm", exposure: 0.05, contrast: 1.04, saturation: 1.08, warmth: 700, vignette: 0.25),
        VideoLook(name: "cool", contrast: 1.06, saturation: 0.96, warmth: -700),
        VideoLook(name: "film", contrast: 0.96, saturation: 0.86, warmth: 350, fade: 0.007, vignette: 0.45),
        VideoLook(name: "documentary", contrast: 1.08, saturation: 0.72, vignette: 0.4),
        VideoLook(name: "mono", contrast: 1.12, vignette: 0.35, mono: true),
        VideoLook(name: "night", exposure: -0.22, contrast: 1.12, saturation: 0.9, warmth: -450, vignette: 0.6),
    ]

    static func named(_ name: String) -> VideoLook { all.first { $0.name == name } ?? natural }

    func applied(to image: CIImage) -> CIImage {
        guard self != .natural else { return image }
        var out = image
        if warmth != 0 {
            let f = CIFilter.temperatureAndTint()
            f.inputImage = out
            f.neutral = CIVector(x: 6500 + warmth, y: 0)
            f.targetNeutral = CIVector(x: 6500, y: 0)
            out = f.outputImage ?? out
        }
        if exposure != 0 {
            let f = CIFilter.exposureAdjust()
            f.inputImage = out
            f.ev = Float(exposure)
            out = f.outputImage ?? out
        }
        let c = CIFilter.colorControls()
        c.inputImage = out
        c.contrast = Float(contrast)
        c.saturation = mono ? 0 : Float(saturation)
        out = c.outputImage ?? out
        if fade > 0 {
            let f = CIFilter.colorMatrix()
            let k = 1 - fade
            f.inputImage = out
            f.rVector = CIVector(x: k, y: 0, z: 0, w: 0)
            f.gVector = CIVector(x: 0, y: k, z: 0, w: 0)
            f.bVector = CIVector(x: 0, y: 0, z: k, w: 0)
            f.biasVector = CIVector(x: fade, y: fade, z: fade, w: 0)
            out = f.outputImage ?? out
        }
        if vignette > 0 {
            let f = CIFilter.vignette()
            f.inputImage = out
            f.intensity = Float(vignette)
            f.radius = 1.8
            out = f.outputImage ?? out
        }
        return out.cropped(to: image.extent)
    }
}
