import Foundation
#if canImport(UIKit)
import UIKit
#endif

/// Titel och bild för inbjudan, så att den ser ut som appen i Meddelanden och
/// i Apples delningsvy i stället för en vanlig dokumentikon.
enum ShareLook {
    /// "Linus dagliga bilder", "Agnes dagliga bilder", "Annas dagliga bilder".
    static func title(for displayName: String) -> String {
        let name = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return "Dagliga bilder" }
        return "\(genitive(name)) dagliga bilder"
    }

    /// Svensk genitiv: ett namn som slutar på s, x eller z får inget extra s.
    static func genitive(_ name: String) -> String {
        guard let last = name.last else { return name }
        return "sxzSXZ".contains(last) ? name : name + "s"
    }
}

#if canImport(UIKit)
extension ShareLook {
    /// Appikonen som liten PNG (högst 180 × 180 pixlar), eller nil om den inte hittas.
    static let iconPNG: Data? = appIcon().flatMap { pngData($0, maxSide: 180) }

    /// Xcode lägger appikonen i appen under namnen i Info.plist (CFBundleIcons).
    private static func appIcon() -> UIImage? {
        if
            let icons = Bundle.main.object(forInfoDictionaryKey: "CFBundleIcons") as? [String: Any],
            let primary = icons["CFBundlePrimaryIcon"] as? [String: Any]
        {
            let files = primary["CFBundleIconFiles"] as? [String] ?? []
            for name in files.reversed() {
                if let image = UIImage(named: name) { return image }
            }
            if let name = primary["CFBundleIconName"] as? String, let image = UIImage(named: name) {
                return image
            }
        }
        return UIImage(named: "AppIcon")
    }

    private static func pngData(_ image: UIImage, maxSide: CGFloat) -> Data? {
        let pixels = max(image.size.width, image.size.height) * image.scale
        let side = min(maxSide, pixels)
        guard side >= 1 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format)
        return renderer.pngData { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: side, height: side))
        }
    }
}
#endif
