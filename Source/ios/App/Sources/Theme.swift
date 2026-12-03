import SwiftUI

/// Visual do app Android (Ui.kt:24-32): roxo vivo, preto e branco, cartões arredondados.
enum Theme {
    static let bg = Color(red: 9 / 255, green: 5 / 255, blue: 16 / 255)
    static let bg2 = Color(red: 26 / 255, green: 11 / 255, blue: 52 / 255)
    static let card = Color(red: 24 / 255, green: 14 / 255, blue: 42 / 255)
    static let card2 = Color(red: 42 / 255, green: 25 / 255, blue: 72 / 255)
    static let accent = Color(red: 157 / 255, green: 78 / 255, blue: 255 / 255)
    static let accentDark = Color(red: 88 / 255, green: 36 / 255, blue: 170 / 255)
    static let ok = Color(red: 196 / 255, green: 148 / 255, blue: 255 / 255)
    static let muted = Color(red: 176 / 255, green: 160 / 255, blue: 208 / 255)
    static let stroke = Color(red: 157 / 255, green: 78 / 255, blue: 255 / 255).opacity(70 / 255)

    /// Fundo das telas: degradê roxo escuro → preto (Ui.screenBg).
    static var screenBackground: some View {
        LinearGradient(colors: [bg2, bg, bg], startPoint: .top, endPoint: .bottom).ignoresSafeArea()
    }

    static var accentGradient: LinearGradient {
        LinearGradient(colors: [accentDark, accent], startPoint: .leading, endPoint: .trailing)
    }
}

/// Cartão com cabeçalho (Ui.section): emoji em círculo + título + explicação.
struct SectionCard<Content: View>: View {
    let emoji: String
    let title: String
    var subtitle: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Text(emoji).font(.system(size: 20))
                    .frame(width: 42, height: 42)
                    .background(Circle().fill(Theme.card2))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 17, weight: .medium)).foregroundColor(.white)
                    if let subtitle { Text(subtitle).font(.system(size: 12.5)).foregroundColor(Theme.muted) }
                }
                Spacer(minLength: 0)
            }
            content
        }
        .padding(.horizontal, 18).padding(.vertical, 16)
        .background(RoundedRectangle(cornerRadius: 22).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 22).stroke(Theme.stroke, lineWidth: 1))
    }
}

/// Botão no estilo do Android (Ui.button): primário em degradê, secundário em cartão.
struct StormButtonStyle: ButtonStyle {
    var primary = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .medium))
            .foregroundColor(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 13).padding(.horizontal, 16)
            .background(
                Group {
                    if primary { RoundedRectangle(cornerRadius: 16).fill(Theme.accentGradient) }
                    else { RoundedRectangle(cornerRadius: 16).fill(Theme.card2) }
                }
            )
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(primary ? Color.clear : Theme.stroke, lineWidth: 1))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// Selo de disponibilidade: deixa explícito o que ainda não funciona no iOS.
struct AvailabilityBadge: View {
    let text: String
    let available: Bool
    var body: some View {
        Text(text)
            .font(.system(size: 10.5, weight: .semibold))
            .foregroundColor(available ? Theme.bg : .white)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(available ? Theme.ok : Color.gray.opacity(0.45)))
    }
}
