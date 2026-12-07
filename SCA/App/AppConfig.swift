import Foundation

enum AppConfig {
    /// Läses från Info.plist, som får värdet från Config/Shared.xcconfig.
    static var cloudKitContainer: String {
        guard
            let value = Bundle.main.object(forInfoDictionaryKey: "SCACloudKitContainer") as? String,
            value.hasPrefix("iCloud."), !value.contains("$(")
        else {
            fatalError("SCACloudKitContainer saknas i Info.plist. Kontrollera Config/Shared.xcconfig.")
        }
        return value
    }

    /// Namnet på zonen i användarens privata databas där de egna inläggen ligger.
    static let postsZoneName = "SCAPosts"

    /// Maxstorlek på bilderna innan de krypteras och laddas upp.
    static let backImageMaxDimension: CGFloat = 2048
    static let frontImageMaxDimension: CGFloat = 1024
    static let jpegQuality: CGFloat = 0.75
}
