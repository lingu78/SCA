import CloudKit
import UIKit

/// Exempelinnehåll för skärmdumpar och designarbete i simulatorn.
///
/// Startas med startargumentet `-SCADemo` (bara i Debug-byggen). Då pratar
/// appen inte med CloudKit och lägger inte upp notiser. `-SCADemoState`
/// väljer läge: `normal` (standard), `signal` (Action! gick nyss) eller
/// `locked` (du har inte delat idag, vännernas bilder är låsta).
/// `-SCADemoOpen topplista|kamera|granska|diagnostik` öppnar en skärm direkt.
enum DemoMode {
    static var isOn: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-SCADemo")
        #else
        return false
        #endif
    }

    private static var state: String {
        UserDefaults.standard.string(forKey: "SCADemoState") ?? "normal"
    }

    /// Skärm som ska öppnas direkt när appen startar.
    static var open: String? {
        guard isOn else { return nil }
        return UserDefaults.standard.string(forKey: "SCADemoOpen")
    }

    private static let start = Date()

    /// Dagens signaltider i demoläget, relativt till när appen startade.
    static var signals: [Date]? {
        guard isOn else { return nil }
        switch state {
        case "signal": return [start.addingTimeInterval(-5 * 3600), start.addingTimeInterval(-74), start.addingTimeInterval(3 * 3600)]
        case "locked": return [start.addingTimeInterval(-3 * 3600), start.addingTimeInterval(2 * 3600)]
        default: return [start.addingTimeInterval(-4 * 3600), start.addingTimeInterval(-50 * 60), start.addingTimeInterval(2 * 3600 + 17 * 60)]
        }
    }

    static func posts() -> [FeedPost] {
        guard let signals else { return [] }
        let latest = signals.last { $0 <= start } ?? start
        let first = signals[0]
        // Igår kväll, men inom 24 timmar så att bilderna inte hunnit gå ut.
        let lastNight = max(Calendar.current.startOfDay(for: start).addingTimeInterval(-2 * 3600), start.addingTimeInterval(-23 * 3600))
        var posts: [FeedPost] = [
            post("Maja", mine: false, at: latest.addingTimeInterval(41), scene: 0, face: "😄", caption: String(localized: "Lunch in the sun ☀️"), likes: ["Sara", "Elias", "dig"]),
            post("Elias", mine: false, at: latest.addingTimeInterval(27 * 60 < start.timeIntervalSince(latest) ? 27 * 60 : 20), scene: 1, face: "🤓", caption: nil),
            post("Sara", mine: false, at: first.addingTimeInterval(95), scene: 2, face: "😎", caption: String(localized: "Morning walk"), likes: ["Maja"]),
            post("Elias", mine: false, at: lastNight.addingTimeInterval(3 * 60), scene: 3, face: "🥶", caption: String(localized: "Cold tonight")),
            post("Linus", mine: true, at: lastNight.addingTimeInterval(14 * 60), scene: 4, face: "🙂", caption: nil),
        ]
        if first != latest {
            // Maja var snabbast på morgonens Action! också.
            posts.append(post("Maja", mine: false, at: first.addingTimeInterval(50), scene: 1, face: "🥱", caption: String(localized: "First coffee")))
        }
        if state != "locked" {
            posts.append(post("Linus", mine: true, at: first.addingTimeInterval(130), scene: 5, face: "😊", caption: String(localized: "New week")))
        }
        if state == "normal" {
            posts.append(post("Linus", mine: true, at: latest.addingTimeInterval(52), scene: 2, face: "😁", caption: nil, likes: ["Maja"]))
        }
        return posts.sorted { $0.takenAt > $1.takenAt }
    }

    /// `-SCADemoShareBack Namn` visar frågan om att dela tillbaka, som efter
    /// att du tackat ja till en inbjudan.
    static var shareBackName: String? {
        guard isOn, let name = UserDefaults.standard.string(forKey: "SCADemoShareBack"), !name.isEmpty else { return nil }
        return name
    }

    /// Vännerna i demoläget: Maja, Elias och Sara delar åt båda hållen, Klara
    /// har tackat ja men inte delat tillbaka och Noah har inte tackat ja.
    /// `-inviteBackName Namn` lägger till en vän som delar med dig men som du
    /// inte bjudit in, så att startsidan föreslår att bjuda in tillbaka.
    static func friends() -> [FriendLink] {
        guard isOn else { return [] }
        var links = ["Maja", "Elias", "Sara"].map {
            FriendLink(id: "_demo_\($0)", name: $0, sharesWithMe: true, myInvite: .accepted)
        }
        links.append(FriendLink(id: "_demo_Klara", name: "Klara", sharesWithMe: false, myInvite: .accepted))
        links.append(FriendLink(id: "_demo_Noah", name: "Noah", sharesWithMe: false, myInvite: .pending))
        if let name = UserDefaults.standard.string(forKey: AppConfig.inviteBackKey), !name.isEmpty {
            links.append(FriendLink(id: "_demo_\(name)", name: name, sharesWithMe: true, myInvite: .none))
        }
        return links
    }

    private static func post(_ name: String, mine: Bool, at date: Date, scene: Int, face: String, caption: String?, likes: [String] = []) -> FeedPost {
        // Varje vän har en egen zon, som i iCloud. Topplistan känner igen
        // personer på zonens ägare.
        let zone = CKRecordZone.ID(zoneName: AppConfig.postsZoneName, ownerName: mine ? CKCurrentUserDefaultName : "_demo_\(name)")
        return FeedPost(
            id: CKRecord.ID(recordName: UUID().uuidString, zoneID: zone),
            isMine: mine,
            authorName: name,
            caption: caption,
            takenAt: date,
            uploadedAt: date.addingTimeInterval(25),
            backImage: landscape(scene),
            frontImage: selfie(face, hue: CGFloat(scene) * 0.17),
            encryption: .ok,
            likes: likes.map { FeedPost.Like(name: $0 == "dig" ? "Linus" : $0, isMine: $0 == "dig") }
        )
    }

    // MARK: - Ritade bilder

    private static let palettes: [(sky: [UIColor], land: UIColor, sun: UIColor)] = [
        ([rgb(0.98, 0.62, 0.40), rgb(0.55, 0.36, 0.62)], rgb(0.16, 0.12, 0.22), rgb(1, 0.86, 0.55)),
        ([rgb(0.35, 0.62, 0.92), rgb(0.78, 0.88, 0.98)], rgb(0.18, 0.38, 0.28), rgb(1, 0.97, 0.85)),
        ([rgb(0.98, 0.80, 0.55), rgb(0.95, 0.55, 0.45)], rgb(0.30, 0.20, 0.25), rgb(1, 0.95, 0.80)),
        ([rgb(0.70, 0.80, 0.90), rgb(0.92, 0.95, 0.98)], rgb(0.85, 0.88, 0.94), rgb(1, 1, 1)),
        ([rgb(0.10, 0.12, 0.30), rgb(0.40, 0.25, 0.50)], rgb(0.05, 0.05, 0.12), rgb(0.95, 0.92, 0.80)),
        ([rgb(0.45, 0.75, 0.85), rgb(0.95, 0.85, 0.70)], rgb(0.12, 0.30, 0.40), rgb(1, 0.92, 0.70)),
    ]

    private static func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> UIColor {
        UIColor(red: r, green: g, blue: b, alpha: 1)
    }

    private static func landscape(_ index: Int) -> UIImage {
        let palette = palettes[index % palettes.count]
        let size = CGSize(width: 900, height: 1200)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let cg = context.cgContext
            let colors = palette.sky.map(\.cgColor) as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height * 0.7), options: [.drawsAfterEndLocation])
            }
            palette.sun.withAlphaComponent(0.9).setFill()
            cg.fillEllipse(in: CGRect(x: size.width * 0.58, y: size.height * 0.2, width: 190, height: 190))

            for layer in 0..<3 {
                let base = size.height * (0.55 + CGFloat(layer) * 0.1)
                let path = UIBezierPath()
                path.move(to: CGPoint(x: 0, y: size.height))
                path.addLine(to: CGPoint(x: 0, y: base))
                var x: CGFloat = 0
                var up = layer % 2 == 0
                while x < size.width {
                    x += CGFloat(140 + (index * 37 + layer * 53) % 120)
                    path.addLine(to: CGPoint(x: x, y: base + (up ? -90 : 40) + CGFloat(layer * 10)))
                    up.toggle()
                }
                path.addLine(to: CGPoint(x: size.width, y: size.height))
                path.close()
                palette.land.withAlphaComponent(0.55 + CGFloat(layer) * 0.2).setFill()
                path.fill()
            }
        }
    }

    private static func selfie(_ face: String, hue: CGFloat) -> UIImage {
        let size = CGSize(width: 450, height: 600)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let colors = [
                UIColor(hue: hue.truncatingRemainder(dividingBy: 1), saturation: 0.45, brightness: 0.85, alpha: 1).cgColor,
                UIColor(hue: (hue + 0.12).truncatingRemainder(dividingBy: 1), saturation: 0.6, brightness: 0.45, alpha: 1).cgColor,
            ] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
                context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            let text = face as NSString
            let font = UIFont.systemFont(ofSize: 260)
            let bounds = text.size(withAttributes: [.font: font])
            text.draw(at: CGPoint(x: (size.width - bounds.width) / 2, y: (size.height - bounds.height) / 2 + 30), withAttributes: [.font: font])
        }
    }
}
