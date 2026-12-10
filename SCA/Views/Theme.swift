import SwiftUI

/// Gemensamma färger och komponenter. Appen är alltid mörk, som en kamera.
///
/// Från iOS 26 används Liquid Glass (`glassEffect`, `.glass`-knappar).
/// På iOS 17–25 faller samma komponenter tillbaka på material, så att
/// appen ser likadan ut i stort och fungerar överallt.
enum Theme {
    static let accent = Color(red: 1.0, green: 0.80, blue: 0.30)
    static let coral = Color(red: 1.0, green: 0.45, blue: 0.36)
    static let violet = Color(red: 0.45, green: 0.32, blue: 0.95)
    static let background = Color(red: 0.03, green: 0.03, blue: 0.05)
    static let card = Color(white: 0.09)
    static let field = Color.white.opacity(0.10)
    static let secondaryText = Color.white.opacity(0.6)
    static let tertiaryText = Color.white.opacity(0.4)
    static let gradient = LinearGradient(
        colors: [accent, coral], startPoint: .topLeading, endPoint: .bottomTrailing
    )

    /// Liquid Glass används från iOS 26. Startas ett Debug-bygge med
    /// `-SCANoGlass` visas reservutseendet för iOS 17–25 även på nyare iOS,
    /// så att det går att granska i en simulator med iOS 26 eller senare.
    static let glassEnabled: Bool = {
        #if DEBUG
        return !ProcessInfo.processInfo.arguments.contains("-SCANoGlass")
        #else
        return true
        #endif
    }()
}

// MARK: - Bakgrund

/// Mörk bakgrund med mjuka, långsamt rörliga färgfält. Glaset behöver något
/// att bryta ljuset i, annars syns det inte mot helt svart.
struct AmbientBackground: View {
    var intensity: Double = 1

    var body: some View {
        ZStack {
            Theme.background
            if #available(iOS 18.0, *) {
                TimelineView(.animation(minimumInterval: 1 / 15)) { context in
                    let t = Float(context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 120) / 120 * 2 * .pi)
                    MeshGradient(
                        width: 3, height: 3,
                        points: [
                            [0, 0], [0.5, 0], [1, 0],
                            [0, 0.5], [0.5 + 0.15 * sin(t), 0.45 + 0.1 * cos(t)], [1, 0.5],
                            [0, 1], [0.5, 1], [1, 1],
                        ],
                        colors: [
                            Theme.coral.opacity(0.55 * intensity), Theme.background, Theme.violet.opacity(0.45 * intensity),
                            Theme.background, Theme.background, Theme.background,
                            Theme.background, Theme.accent.opacity(0.18 * intensity), Theme.background,
                        ]
                    )
                }
            } else {
                RadialGradient(colors: [Theme.coral.opacity(0.45 * intensity), .clear], center: .topLeading, startRadius: 0, endRadius: 420)
                RadialGradient(colors: [Theme.violet.opacity(0.4 * intensity), .clear], center: .topTrailing, startRadius: 0, endRadius: 380)
            }
        }
        .ignoresSafeArea()
    }
}

// MARK: - Glas

extension View {
    /// Liquid Glass i en form, med material som reserv före iOS 26.
    @ViewBuilder
    func scaGlass<S: Shape>(in shape: S, tint: Color? = nil, interactive: Bool = false) -> some View {
        if #available(iOS 26.0, *) {
            if Theme.glassEnabled {
                self.glassEffect(Glass.regular.tint(tint).interactive(interactive), in: shape)
            } else {
                scaMaterial(in: shape, tint: tint)
            }
        } else {
            scaMaterial(in: shape, tint: tint)
        }
    }

    /// Reserven för glaset före iOS 26: frostat material med en tunn kant.
    private func scaMaterial<S: Shape>(in shape: S, tint: Color?) -> some View {
        self
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    if let tint { shape.fill(tint.opacity(0.35)) }
                }
            }
            .overlay(shape.stroke(Color.white.opacity(0.14), lineWidth: 0.75))
    }

    /// Huvudknapp: tonat glas på iOS 26, annars en färgad kapsel.
    @ViewBuilder
    func scaPrimaryButton() -> some View {
        if #available(iOS 26.0, *) {
            if Theme.glassEnabled {
                self
                    .buttonStyle(.glassProminent)
                    .controlSize(.large)
                    .tint(Theme.accent)
                    .foregroundStyle(.black)
            } else {
                self.buttonStyle(PrimaryButtonStyle())
            }
        } else {
            self.buttonStyle(PrimaryButtonStyle())
        }
    }

    /// Sekundär knapp: klart glas på iOS 26, annars en ljus kapsel.
    @ViewBuilder
    func scaSecondaryButton() -> some View {
        if #available(iOS 26.0, *) {
            if Theme.glassEnabled {
                self
                    .buttonStyle(.glass)
                    .controlSize(.large)
                    .foregroundStyle(.white)
            } else {
                self.buttonStyle(SecondaryButtonStyle())
            }
        } else {
            self.buttonStyle(SecondaryButtonStyle())
        }
    }

    /// Mjuk toning där innehållet scrollar in under glaset (iOS 26).
    @ViewBuilder
    func scaSoftScrollEdges() -> some View {
        if #available(iOS 26.0, *) {
            if Theme.glassEnabled {
                self.scrollEdgeEffectStyle(.soft, for: [.top, .bottom])
            } else {
                self
            }
        } else {
            self
        }
    }

    /// Flytande innehåll längst ner i en scrollvy, t.ex. kameraknappen.
    /// På iOS 26 som `safeAreaBar`, så att flödet tonas ut mjukt under
    /// knappen. Annars tonas bakgrunden in bakom knappen, så att den inte
    /// krockar med kort och text som scrollar förbi under den.
    func scaBottomBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        modifier(EdgeBarModifier(edge: .bottom, bar: bar()))
    }

    /// Fast rubrik överst i en scrollvy, t.ex. i ett blad. Innehållet som
    /// scrollar under den tonas ut, så att rubriken aldrig krockar med texten.
    func scaTopBar<Bar: View>(@ViewBuilder _ bar: () -> Bar) -> some View {
        modifier(EdgeBarModifier(edge: .top, bar: bar()))
    }
}

private struct EdgeBarModifier<Bar: View>: ViewModifier {
    let edge: VerticalEdge
    let bar: Bar

    @ViewBuilder
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            if Theme.glassEnabled {
                content.safeAreaBar(edge: edge) { bar }
            } else {
                content.safeAreaInset(edge: edge) { faded }
            }
        } else {
            content.safeAreaInset(edge: edge) { faded }
        }
    }

    private var faded: some View {
        let outer: UnitPoint = edge == .bottom ? .bottom : .top
        let inner: UnitPoint = edge == .bottom ? .top : .bottom
        return bar.background(alignment: edge == .bottom ? .bottom : .top) {
            LinearGradient(
                stops: [
                    .init(color: Theme.background.opacity(0), location: 0),
                    .init(color: Theme.background.opacity(0.85), location: 0.55),
                    .init(color: Theme.background.opacity(0.95), location: 1),
                ],
                startPoint: inner,
                endPoint: outer
            )
            .padding(edge == .bottom ? .top : .bottom, -32)
            .ignoresSafeArea(edges: edge == .bottom ? .bottom : .top)
            .allowsHitTesting(false)
        }
    }
}

/// Grupp av glaselement som smälter ihop när de ligger nära varandra.
struct GlassGroup<Content: View>: View {
    var spacing: CGFloat = 12
    @ViewBuilder let content: Content

    var body: some View {
        if #available(iOS 26.0, *) {
            if Theme.glassEnabled {
                GlassEffectContainer(spacing: spacing) { content }
            } else {
                content
            }
        } else {
            content
        }
    }
}

// MARK: - Logotyp och avatarer

/// Appens namn som logotyp.
struct Wordmark: View {
    var size: CGFloat = 26

    var body: some View {
        HStack(spacing: 0) {
            Text(verbatim: "SCA")
                .foregroundStyle(Theme.gradient)
            Text(verbatim: ".")
                .foregroundStyle(.white)
        }
        .font(.system(size: size, weight: .heavy, design: .rounded))
        .accessibilityLabel(Text(verbatim: "Smile Camera Action"))
    }
}

/// Rund bricka med personens initial.
struct Avatar: View {
    let name: String
    var size: CGFloat = 36
    var ring: Bool = false

    var body: some View {
        Circle()
            .fill(Theme.gradient)
            .frame(width: size, height: size)
            .overlay(
                Text(String(name.prefix(1)).uppercased())
                    .font(.system(size: size * 0.45, weight: .bold, design: .rounded))
                    .foregroundStyle(.black)
            )
            .padding(ring ? 3 : 0)
            .overlay {
                if ring {
                    Circle().strokeBorder(Theme.gradient, lineWidth: 2)
                }
            }
            .accessibilityHidden(true)
    }
}

// MARK: - Knappar

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.black)
            .padding(.vertical, 16)
            .padding(.horizontal, 20)
            .background(Capsule().fill(Theme.gradient))
            .opacity(configuration.isPressed ? 0.8 : 1)
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

struct SecondaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.white)
            .padding(.vertical, 16)
            .padding(.horizontal, 20)
            .background(Capsule().fill(.ultraThinMaterial))
            .overlay(Capsule().stroke(Color.white.opacity(0.14), lineWidth: 0.75))
            .opacity(configuration.isPressed ? 0.7 : 1)
    }
}

/// Rund ikonknapp i glas.
struct IconButton: View {
    let systemName: String
    let label: LocalizedStringKey
    var size: CGFloat = 44
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .scaGlass(in: Circle(), interactive: true)
        .accessibilityLabel(label)
    }
}

// MARK: - Text

extension String {
    /// Stor bokstav bara först: "Onsdag 9 december". `capitalized` gör
    /// stor bokstav på varje ord, vilket blir fel på svenska och norska.
    var capitalizedFirst: String {
        prefix(1).uppercased() + String(dropFirst())
    }
}

// MARK: - Fält och meddelanden

/// Textfält i glas.
struct ThemedTextField: View {
    let placeholder: LocalizedStringKey
    @Binding var text: String

    var body: some View {
        // Ingen synlig etikett, bara platshållaren. TextField("") skulle ge en
        // tom text i strängkatalogen.
        TextField(text: $text, prompt: Text(placeholder).foregroundStyle(Theme.secondaryText)) { EmptyView() }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
            .scaGlass(in: Capsule())
    }
}

/// Felmeddelande som glider in uppifrån och försvinner av sig självt.
struct ErrorToast: View {
    let message: String
    let onDismiss: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "exclamationmark.circle.fill")
                .font(.title3)
                .foregroundStyle(Theme.coral)
            Text(message)
                .font(.subheadline)
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.footnote.bold())
                    .foregroundStyle(Theme.secondaryText)
            }
            .accessibilityLabel("Close")
        }
        .padding(16)
        .scaGlass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, 16)
        .task(id: message) {
            try? await Task.sleep(for: .seconds(7))
            onDismiss()
        }
    }
}

/// Korta delar som "Idag 12:28 · 27 min sen" på en rad när de får plats.
/// Med stor text blir det en del per rad i stället, så att raden aldrig
/// klipps eller bryts mitt i en del.
struct SplitLine: View {
    let parts: [String]

    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(parts.joined(separator: " · "))
                .lineLimit(1)
            VStack(alignment: .leading, spacing: 1) {
                ForEach(Array(parts.enumerated()), id: \.offset) { item in
                    Text(item.element)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// Liten etikett i glas, t.ex. "Sen · 12 min".
struct GlassChip: View {
    let text: LocalizedStringKey
    var systemImage: String?
    var tint: Color? = nil

    var body: some View {
        HStack(spacing: 5) {
            if let systemImage { Image(systemName: systemImage) }
            Text(text)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.white)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .scaGlass(in: Capsule(), tint: tint)
    }
}
