import SwiftUI

/// Composants d'interface communs (plan 2D / 3D) : mêmes dimensions, mêmes espacements, même verre.
extension Theme {
    /// Marge extérieure des écrans et cartes flottantes.
    static let margin: CGFloat = 16
    /// Rayon des grandes cartes et du cadre du plan.
    static let cardRadius: CGFloat = 28
    /// Pas des boutons de commande.
    static let control: CGFloat = 44
}

/// Icône d'un bouton de commande (cible tactile 44 pt).
struct ClusterIcon: View {
    var icon: String
    var tint: Color? = nil
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: 16, weight: .semibold))
            .foregroundStyle(tint ?? Color.primary)
            .frame(width: Theme.control, height: Theme.control)
            .contentShape(Rectangle())
    }
}

struct ClusterButton: View {
    var icon: String
    var label: String
    var tint: Color? = nil
    var action: () -> Void
    var body: some View {
        Button { Haptics.tap(); action() } label: { ClusterIcon(icon: icon, tint: tint) }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
    }
}

struct ClusterDivider: View {
    var body: some View { Rectangle().fill(Theme.hairline).frame(width: 22, height: 0.5) }
}

/// Bloc de commandes en verre : plusieurs boutons réunis dans une seule capsule.
struct ControlCluster<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .glass(22)
    }
}

// MARK: - Système de design premium (communs à tous les écrans)

/// Retour tactile doux : léger rétrécissement et fondu à l'appui.
struct PressableStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.88 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

/// Titre de section : petites capitales espacées, action facultative à droite.
struct SectionTitle: View {
    var title: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title.uppercased()).font(.caption.weight(.semibold)).tracking(1.1).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if let t = actionTitle, let a = action {
                Button { Haptics.tap(); a() } label: { Text(t).font(.footnote.weight(.semibold)) }.buttonStyle(.plain).foregroundStyle(Theme.accent)
            }
        }
        .padding(.horizontal, 4)
    }
}

/// Pastille d'icône colorée (carré arrondi à dégradé) — taille réglable.
struct Badge: View {
    var icon: String
    var color: Color
    var size: CGFloat = 40
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(LinearGradient(colors: [color, color.opacity(0.62)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: size * 0.32, style: .continuous))
            .shadow(color: color.opacity(0.28), radius: 8, y: 4)
    }
}

extension View {
    /// Carte en verre avec marge intérieure uniforme.
    func card(_ radius: CGFloat = 24, padding: CGFloat = 16) -> some View { self.padding(padding).glass(radius) }
    /// Fond de ligne de liste harmonisé (coins arrondis, trait fin).
    func premiumRow() -> some View {
        self.listRowBackground(
            RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.card)
                .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.6))
                .padding(.vertical, 3)
        )
    }
    /// Liste/Formulaire sur le fond de l'app avec sections aérées.
    func premiumList() -> some View {
        self.scrollContentBackground(.hidden).listSectionSpacing(.custom(22)).tint(Theme.accent)
    }
}
