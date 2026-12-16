import CloudKit
import Foundation

/// Fel från iCloud som användaren själv kan åtgärda, och texterna som
/// förklarar dem.
enum CloudErrors {
    /// Sant när iCloud säger att lagringen är full (CKError 25, quotaExceeded).
    ///
    /// Allt appen sparar hamnar i den egna privata databasen, så det är
    /// alltid den som delar som har fullt, aldrig vännerna. Felet kan ligga
    /// inuti ett annat: när en post inte går att spara lägger CloudKit postens
    /// fel i ett `partialFailure`, och ibland ligger det som underliggande fel.
    static func isQuotaExceeded(_ error: Error) -> Bool {
        isQuotaExceeded(error, depth: 0)
    }

    private static func isQuotaExceeded(_ error: Error, depth: Int) -> Bool {
        guard depth < 4 else { return false }
        if let ckError = error as? CKError {
            if ckError.code == .quotaExceeded { return true }
            if let partial = ckError.partialErrorsByItemID?.values,
               partial.contains(where: { isQuotaExceeded($0, depth: depth + 1) }) {
                return true
            }
        }
        let nsError = error as NSError
        if let underlying = nsError.userInfo[NSUnderlyingErrorKey] as? Error,
           isQuotaExceeded(underlying, depth: depth + 1) {
            return true
        }
        // När en väns iCloud var full löd felet "Error uploading asset: Quota
        // exceeded". Texten kommer från iCloud och är engelsk på alla språk,
        // så den känns igen även om felkoden skulle vara en annan.
        return nsError.localizedDescription.range(of: "quota exceeded", options: .caseInsensitive) != nil
    }

    /// Texten under bilden när den inte gick att dela.
    static func uploadFailureText(for error: Error) -> String {
        if isQuotaExceeded(error) {
            return String(
                localized: "Your iCloud storage is full, so the photo couldn't be shared. Free up space in Settings > [your name] > iCloud, then tap Share again.",
                comment: "Shown under the photo when sharing fails because the user's own iCloud storage is full. Share is the button below."
            )
        }
        return String(localized: "Upload failed: \(error.localizedDescription)")
    }

    /// Förklaringen när lagringen är full. Står efter en mening om vad som
    /// inte gick, t.ex. "Kunde inte spara gillningen."
    static var storageFullText: String {
        String(
            localized: "Your iCloud storage is full. Free up space in Settings > [your name] > iCloud.",
            comment: "Follows a sentence about what failed, e.g. Couldn't save the like."
        )
    }
}
