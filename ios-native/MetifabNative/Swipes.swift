import SwiftUI

/// Actions de balayage configurables dans Réglages > Gestes de balayage.
enum SwipeKind: String, CaseIterable, Identifiable {
    case none, done, route, show, edit, consume, align, copy, delete
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return "Aucune"
        case .done: return "Récupérée / à refaire"
        case .route: return "Itinéraire"
        case .show: return "Voir sur le plan"
        case .edit: return "Modifier"
        case .consume: return "Consommer (Odoo)"
        case .align: return "Aligner sur Odoo"
        case .copy: return "Copier le code"
        case .delete: return "Supprimer"
        }
    }
    var short: String {
        switch self {
        case .done: return "Récupérée"
        case .consume: return "Consommer"
        case .align: return "Aligner"
        case .copy: return "Copier"
        case .show: return "Plan"
        default: return title
        }
    }
    var icon: String {
        switch self {
        case .none: return "nosign"
        case .done: return "checkmark.circle"
        case .route: return "figure.walk"
        case .show: return "map"
        case .edit: return "pencil"
        case .consume: return "minus.circle"
        case .align: return "equal.circle"
        case .copy: return "doc.on.doc"
        case .delete: return "trash"
        }
    }
    var tint: Color {
        switch self {
        case .done: return Theme.route
        case .route: return Theme.accent
        case .show: return .indigo
        case .edit: return .gray
        case .consume: return Theme.highlight
        case .align: return .teal
        case .copy: return .purple
        case .delete: return .red
        case .none: return .gray
        }
    }
}

struct ItemSwipes: ViewModifier {
    let itemId: Int
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    @EnvironmentObject var settings: Settings
    @EnvironmentObject var odoo: Odoo
    @State private var editing = false
    @State private var consuming = false
    @State private var confirmDelete = false

    private var item: Item? { store.items.first(where: { $0.id == itemId }) }

    func body(content: Content) -> some View {
        content
            .swipeActions(edge: .leading, allowsFullSwipe: settings.fullSwipe) { actions([settings.swipeLead1, settings.swipeLead2]) }
            .swipeActions(edge: .trailing, allowsFullSwipe: settings.fullSwipe) { actions([settings.swipeTrail1, settings.swipeTrail2]) }
            .sheet(isPresented: $editing) { ItemEditor(item: item) }
            .sheet(isPresented: $consuming) { ConsumeSheet(itemId: itemId) }
            .confirmationDialog("Supprimer cette pièce ?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Supprimer", role: .destructive) { if let i = item { if capOld { store.delete(i) } else { store.deleteAfterDismiss(i) } } }
            }
    }

    @ViewBuilder private func actions(_ raw: [String]) -> some View {
        ForEach(raw.compactMap { SwipeKind(rawValue: $0) }.filter { $0 != .none && available($0) }, id: \.self) { k in
            // Pas de rôle « destructif » : iOS retirerait la ligne avant la confirmation, et la liste ne correspondrait plus aux données (plantage).
            Button(role: capOld && k == .delete ? .destructive : nil) { run(k) } label: { Label(k.short, systemImage: k.icon) }.tint(k.tint)
        }
    }

    private func available(_ k: SwipeKind) -> Bool {
        guard let it = item else { return false }
        switch k {
        case .route, .show: return store.match(it.loc) != nil
        case .consume: return odoo.isConfigured && !it.code.isEmpty
        case .align: return it.odooQty != nil && it.odooQty! != it.qty
        default: return true
        }
    }

    private func run(_ k: SwipeKind) {
        guard let it = item else { return }
        Haptics.tap()
        switch k {
        case .none: break
        case .done: store.toggleDone(it)
        case .route: if let m = store.match(it.loc) { nav.route(to: m, label: "\(it.loc) · \(it.designation)", store: store) }
        case .show: if let m = store.match(it.loc) { nav.legs = []; nav.show(zone: m.zone, label: "\(it.loc) · \(it.designation)", levelId: m.level?.id, on: .plan2D, store: store, floorId: m.floor.id) }
        case .edit: editing = true
        case .consume: consuming = true
        case .align: if let o = it.odooQty { store.setQty(it.id, o) }
        case .copy: UIPasteboard.general.string = it.code.isEmpty ? it.designation : it.code
        case .delete: confirmDelete = true
        }
    }
}

extension View {
    func itemSwipes(_ item: Item) -> some View { modifier(ItemSwipes(itemId: item.id)) }
}

let capOld = ProcessInfo.processInfo.environment["CAP_OLD"] == "1"
