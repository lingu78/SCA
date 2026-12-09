import CloudKit
import UIKit

/// Ett inlägg som det visas i flödet, efter att bilderna dekrypterats.
struct FeedPost: Identifiable {
    let id: CKRecord.ID
    let isMine: Bool
    let authorName: String
    let caption: String?
    let takenAt: Date
    let backImage: UIImage?
    let frontImage: UIImage?
    /// Utfallet av krypteringstestet för just det här inlägget.
    let encryption: EncryptionCheck

    enum EncryptionCheck {
        /// Nyckeln lästes ur `encryptedValues` och båda bilderna kunde dekrypteras.
        case ok
        /// Något gick fel. Texten förklarar vad.
        case failed(String)
    }
}

/// Fältnamn i CloudKit-posten "Post".
enum PostField {
    static let recordType = "Post"
    // Okrypterade fält (behövs för sortering och sen-markering senare).
    static let day = "day"
    static let takenAt = "takenAt"
    static let cryptoVersion = "cryptoVersion"
    // Bildfiler, krypterade med AES-GCM innan uppladdning.
    static let backImage = "backImage"
    static let frontImage = "frontImage"
    // encryptedValues (end-to-end-krypterade av CloudKit).
    static let imageKey = "imageKey"
    static let caption = "caption"
    static let authorName = "authorName"
}
