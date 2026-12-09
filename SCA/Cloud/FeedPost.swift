import CloudKit
import UIKit

/// Ett inlägg som det visas i flödet, efter att bilderna dekrypterats.
struct FeedPost: Identifiable {
    let id: CKRecord.ID
    let isMine: Bool
    let authorName: String
    let caption: String?
    let takenAt: Date
    /// När iCloud tog emot inlägget (postens `creationDate`). Sätts av
    /// servern, så den går inte att fuska med. Används för poängen.
    let uploadedAt: Date?
    let backImage: UIImage?
    let frontImage: UIImage?
    /// Utfallet av krypteringstestet för just det här inlägget.
    let encryption: EncryptionCheck
    /// Vilka som gillat bilden.
    var likes: [Like] = []
    /// CloudKits nedladdade (krypterade) bildfiler på telefonen. Tas bort när
    /// inlägget går ut eller raderas.
    var downloadedFiles: [URL] = []

    var likedByMe: Bool { likes.contains { $0.isMine } }

    /// Båda bilderna är nedladdade och dekrypterade. Ett inlägg ändras aldrig
    /// efter uppladdningen, så nästa hämtning kan använda samma bilder.
    var hasImages: Bool { backImage != nil && frontImage != nil }

    /// Vem som tog bilden. Vänner känns igen på ägaren av zonen i iCloud,
    /// så att det inte spelar någon roll om de byter namn.
    var authorID: String { isMine ? Self.myAuthorID : id.zoneID.ownerName }
    static let myAuthorID = "me"

    /// Det som behövs för att räkna poäng.
    var play: ActionScore.Play {
        ActionScore.Play(
            id: id.recordName,
            player: authorID,
            name: authorName,
            isMe: isMine,
            takenAt: takenAt,
            uploadedAt: uploadedAt
        )
    }

    /// Inlägget försvinner 24 timmar efter att bilden togs.
    var expiresAt: Date { PostLifetime.expiry(of: takenAt) }

    func isExpired(at now: Date = .now) -> Bool {
        PostLifetime.isExpired(takenAt, now: now)
    }

    struct Like: Hashable {
        let name: String
        let isMine: Bool
    }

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

/// Fältnamn i CloudKit-posten "Like". En gillning ligger i den som gillar
/// egna zon (alla skriver bara i sin egen zon) och pekar på inlägget med dess
/// recordName, som är ett UUID och därför unikt mellan zoner.
enum LikeField {
    static let recordType = "Like"
    static let postID = "postID"
    static let createdAt = "createdAt"
    // encryptedValues
    static let likerName = "likerName"

    /// Samma namn varje gång, så att en gillning per inlägg och person räcker
    /// och att ta bort den är enkelt.
    static func recordName(forPost postID: String) -> String { "like-\(postID)" }
}
