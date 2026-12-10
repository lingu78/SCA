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

    /// Version och byggnummer, som TestFlight visar dem: "0.1 (202612091326)".
    /// Syns i diagnostiken, så att det går att se vilket bygge en testare har.
    static var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }

    /// Telefonmodellens kod, t.ex. "iPhone15,4" för iPhone 15.
    static var deviceModel: String {
        if let simulated = ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] {
            return "\(simulated) (simulator)"
        }
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: &system.machine) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }
    }

    /// Namnet på zonen i användarens privata databas där de egna inläggen ligger.
    static let postsZoneName = "SCAPosts"

    /// Startargument i demoläget (`-inviteBackName Namn`): en vän som delar med
    /// dig men som du inte bjudit in. Riktiga vänner läses från iCloud.
    static let inviteBackKey = "inviteBackName"

    /// Maxstorlek på bilderna innan de krypteras och laddas upp.
    static let backImageMaxDimension: CGFloat = 2048
    static let frontImageMaxDimension: CGFloat = 1024
    static let jpegQuality: CGFloat = 0.75

    /// Gemensam nyckel som alla enheter räknar fram bildsignalernas tider ur,
    /// så att hela gruppen får notisen samtidigt. Tills appen har riktiga
    /// grupper delar alla som har appen samma nyckel. Byts nyckeln flyttas
    /// alla tider.
    static let signalGroupKey = Data(base64Encoded: "Z0qacX3630To9v3ObEfXf6LRVnwGCqCdeN/WrKqbGNY=")!
}
