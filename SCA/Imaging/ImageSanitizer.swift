import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Skriver om bilden från grunden så att ingen EXIF-, GPS- eller TIFF-metadata
/// (plats, telefonmodell, tidpunkt) följer med.
enum ImageSanitizer {
    /// Ritar om bilden upprätt i given maxstorlek och kodar den som JPEG
    /// utan metadata.
    static func cleanJPEG(from data: Data, maxDimension: CGFloat, quality: CGFloat) -> Data? {
        guard let image = UIImage(data: data) else { return nil }
        return cleanJPEG(from: image, maxDimension: maxDimension, quality: quality)
    }

    static func cleanJPEG(from image: UIImage, maxDimension: CGFloat, quality: CGFloat) -> Data? {
        let size = image.size
        let scale = min(1, maxDimension / max(size.width, size.height))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())

        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        // UIImage.draw tar hänsyn till orienteringen, så resultatet blir upprätt
        // och behöver ingen orienteringstagg.
        let redrawn = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        guard let cgImage = redrawn.cgImage else { return nil }

        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output, UTType.jpeg.identifier as CFString, 1, nil
        ) else { return nil }
        let options = [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary
        CGImageDestinationAddImage(destination, cgImage, options)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return output as Data
    }

    /// Returnerar de känsliga metadatafält som finns kvar i bilden.
    /// Tom lista betyder att bilden är ren.
    static func sensitiveMetadata(in data: Data) -> [String] {
        guard
            let source = CGImageSourceCreateWithData(data as CFData, nil),
            let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { return [String(localized: "unreadable image")] }

        var found: [String] = []
        if properties[kCGImagePropertyGPSDictionary] != nil { found.append("GPS") }
        if let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            if tiff[kCGImagePropertyTIFFMake] != nil { found.append("TIFF.Make") }
            if tiff[kCGImagePropertyTIFFModel] != nil { found.append("TIFF.Model") }
            if tiff[kCGImagePropertyTIFFDateTime] != nil { found.append("TIFF.DateTime") }
            if tiff[kCGImagePropertyTIFFSoftware] != nil { found.append("TIFF.Software") }
        }
        if let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any] {
            if exif[kCGImagePropertyExifDateTimeOriginal] != nil { found.append("Exif.DateTimeOriginal") }
            if exif[kCGImagePropertyExifLensModel] != nil { found.append("Exif.LensModel") }
            if exif[kCGImagePropertyExifBodySerialNumber] != nil { found.append("Exif.BodySerialNumber") }
        }
        if properties[kCGImagePropertyMakerAppleDictionary] != nil { found.append("MakerApple") }
        return found
    }

    /// Testbild för simulatorn, där kameran inte finns.
    static func testImage(label: String, size: CGSize, hue: CGFloat) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colors = [
                UIColor(hue: hue, saturation: 0.7, brightness: 0.9, alpha: 1).cgColor,
                UIColor(hue: (hue + 0.3).truncatingRemainder(dividingBy: 1), saturation: 0.7, brightness: 0.5, alpha: 1).cgColor,
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                context.cgContext.drawLinearGradient(
                    gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: []
                )
            }
            let text = "\(label)\n\(Date().formatted(date: .abbreviated, time: .standard))" as NSString
            // Centrerad och smal nog att synas även när bilden fyller en hög skärm.
            let paragraph = NSMutableParagraphStyle()
            paragraph.alignment = .center
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.boldSystemFont(ofSize: size.width / 24),
                .foregroundColor: UIColor.white,
                .paragraphStyle: paragraph,
            ]
            text.draw(in: CGRect(x: size.width * 0.2, y: size.height * 0.42, width: size.width * 0.6, height: size.height * 0.3), withAttributes: attributes)
        }
    }
}
