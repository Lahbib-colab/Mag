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
