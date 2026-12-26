import SwiftUI

// MARK: - Habillage commun aux plans 2D et 3D plein écran
// Mêmes marges, même guidage, mêmes emplacements : rien ne bouge quand on passe d'une vue à l'autre.

enum PlanHUD {
    /// Bandes couvertes par les commandes flottantes, zones système comprises.
    static func insets(safe: EdgeInsets, landscape: Bool, barHeight: CGFloat) -> (top: CGFloat, bottom: CGFloat) {
        (safe.top + (landscape ? 0 : 54), safe.bottom + (landscape ? 74 : barHeight + 84))
    }
}

/// Bandeau de guidage posé sur la carte : une ligne compacte, qu'un toucher déplie.
/// `idle` s'affiche quand rien n'est ciblé (aide aux gestes en 3D, légende en 2D).
struct FloatingGuide<Idle: View>: View {
    @EnvironmentObject var nav: Nav
    @Environment(\.verticalSizeClass) private var vSize
    @SceneStorage("planGuideExpanded") private var expanded = false      // conservé d'une vue à l'autre
    @ViewBuilder var idle: Idle
    private var land: Bool { vSize == .compact }

    var body: some View {
        Group {
            if nav.highlightZoneId == nil && nav.legs.isEmpty && !nav.tourActive {
                if !land { idle }
            } else if expanded && !land {
                NavPanel().contentShape(Rectangle()).onTapGesture { withAnimation(.snappy) { expanded = false } }
            } else {
                NavPanel(compact: true).padding(.horizontal, 12)
                    .contentShape(Rectangle()).onTapGesture { if !land { Haptics.tick(); withAnimation(.snappy) { expanded = true } } }
                    .padding(.bottom, land ? 0 : -10)
            }
        }
        .padding(.bottom, land ? 0 : nav.barHeight + 8)
    }
}

/// Transmet un zoom et un décalage animés à un contenu qui se redessine, au lieu d'agrandir une image.
struct ZoomPan<Content: View>: View, Animatable {
    var scale: CGFloat
    var offset: CGSize
    @ViewBuilder var content: (CGFloat, CGSize) -> Content
    var animatableData: AnimatablePair<CGFloat, CGSize.AnimatableData> {
        get { AnimatablePair(scale, offset.animatableData) }
        set { scale = newValue.first; offset.animatableData = newValue.second }
    }
    var body: some View { content(scale, offset) }
}

// MARK: - Cadrage du plan 2D
/// Place le plan dans la partie de l'écran laissée libre par les commandes. Purement géométrique.
struct PlanViewport: Equatable {
    let size: CGSize          // écran entier
    let free: CGRect          // zone libre entre les commandes
    let fit: CGFloat          // points par unité du plan, au zoom 1
    let origin: CGPoint       // coin haut gauche du plan, au zoom 1

    init(size: CGSize, insets: EdgeInsets, plan: CGSize) {
        self.size = size
        let r = CGRect(x: insets.leading, y: insets.top, width: max(80, size.width - insets.leading - insets.trailing), height: max(80, size.height - insets.top - insets.bottom))
        free = r
        fit = min(r.width / max(1, plan.width), r.height / max(1, plan.height))
        origin = CGPoint(x: r.midX - plan.width * fit / 2, y: r.midY - plan.height * fit / 2)
    }

    var center: CGPoint { CGPoint(x: size.width / 2, y: size.height / 2) }        // point fixe du zoom de la vue
    var focus: CGPoint { CGPoint(x: free.midX, y: free.midY) }

    private func toScreen(_ p: CGPoint, scale: CGFloat, offset: CGSize) -> CGPoint {
        CGPoint(x: (origin.x + p.x * fit - center.x) * scale + center.x + offset.width, y: (origin.y + p.y * fit - center.y) * scale + center.y + offset.height)
    }

    /// Décalage qui amène un point du plan au milieu de la zone libre.
    func offset(centering p: CGPoint, scale: CGFloat) -> CGSize {
        let q = toScreen(p, scale: scale, offset: .zero)
        return CGSize(width: focus.x - q.x, height: focus.y - q.y)
    }
}
