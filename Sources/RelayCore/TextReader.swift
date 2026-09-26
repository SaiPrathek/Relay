import CoreGraphics
import Foundation
import Vision

/// On-device text recognition with Apple's Vision framework. Reading a whole
/// window takes about a tenth of a second once the recogniser is loaded.
public enum TextReader {
    /// Loads the recogniser, which takes several seconds the first time.
    public static func warmUp() {
        let context = CGContext(data: nil, width: 64, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)
        if let image = context?.makeImage() { _ = try? read(image) }
    }

    public static func read(_ image: CGImage) throws -> [TextBox] {
        try read(VNImageRequestHandler(cgImage: image))
    }

    /// Reads a captured frame directly, without converting it to an image first.
    public static func read(_ buffer: CVPixelBuffer) throws -> [TextBox] {
        try read(VNImageRequestHandler(cvPixelBuffer: buffer))
    }

    static func read(_ handler: VNImageRequestHandler) throws -> [TextBox] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        // Codes such as "B18" or "RA 218" must not be "corrected" into words.
        request.usesLanguageCorrection = false
        try handler.perform([request])
        return (request.results ?? []).compactMap { observation in
            guard let best = observation.topCandidates(1).first else { return nil }
            let b = observation.boundingBox  // normalised, bottom-left origin
            return TextBox(text: best.string,
                           rect: CGRect(x: b.minX, y: 1 - b.maxY, width: b.width, height: b.height),
                           confidence: best.confidence)
        }
    }
}
