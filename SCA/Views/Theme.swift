import SwiftUI

/// Gemensamma färger och komponenter. Appen är alltid mörk, som en kamera.
enum Theme {
    static let accent = Color(red: 1.0, green: 0.80, blue: 0.30)
    static let coral = Color(red: 1.0, green: 0.45, blue: 0.36)
    static let background = Color.black
    static let card = Color(white: 0.09)
    static let field = Color.white.opacity(0.10)
    static let secondaryText = Color.white.opacity(0.55)
    static let gradient = LinearGradient(
        colors: [accent, coral], startPoint: .topLeading, endPoint: .bottomTrailing
    )
}

/// Appens namn som logotyp.
struct Wordmark: View {
    var size: CGFloat = 26

    var body: some View {
        HStack(spacing: 0) {
            Text("SCA")
                .foregroundStyle(Theme.gradient)
            Text(".")
                .foregroundStyle(.white)
        }
        .font(.system(size: size, weight: .heavy, design: .rounded))
        .accessibilityLabel("Smile Camera Action")
    }
}

/// Rund bricka med personens initial.
struct Avatar: View {
    let name: String
    var size: CGFloat = 36

    var body: some View {
        Circle()
            .fill(Theme.gradient)
            .frame(width: size, height: size)
            .overlay(
                Text(String(name.prefix(1)).uppercased())
                    .font(.system(size: size * 0.45, weight: .bold, design: .rounded))
                    .foregroundStyle(.black)
            )
            .accessibilityHidden(true)
    }
}

struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(.black)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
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
            .frame(maxWidth: .infinity)
            .padding(.vertical, 16)
            .background(Capsule().fill(Color.white.opacity(configuration.isPressed ? 0.2 : 0.12)))
    }
}

/// Liten rund ikonknapp för verktygsraden.
struct IconButton: View {
    let systemName: String
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Color.white.opacity(0.10)))
        }
        .accessibilityLabel(label)
    }
}

/// Textfält i appens stil.
struct ThemedTextField: View {
    let placeholder: String
    @Binding var text: String

    var body: some View {
        TextField("", text: $text, prompt: Text(placeholder).foregroundStyle(Theme.secondaryText))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.field))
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
            .accessibilityLabel("Stäng")
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color(white: 0.14))
                .shadow(color: .black.opacity(0.5), radius: 20, y: 8)
        )
        .padding(.horizontal, 16)
        .task(id: message) {
            try? await Task.sleep(for: .seconds(7))
            onDismiss()
        }
    }
}
