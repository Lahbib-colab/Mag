import SwiftUI

struct Insight: Identifiable {
    enum Action { case tour, locations(Int), rack(String), none }
    let id = UUID()
    var icon: String
    var color: Color
    var title: String
    var detail: String
    var action: Action
}

struct HomeView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    @State private var addingItem = false
    @State private var showSettings = false

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        return h < 6 ? "Bonne nuit" : h < 18 ? "Bonjour" : "Bonsoir"
    }

    private var pending: [Item] { store.items.filter { !$0.done } }
    private var low: [Item] { pending.filter { $0.qty <= 1 } }
    private var unlocated: [Item] { store.items.filter { !$0.done && (!$0.hasLocation || store.match($0.loc) == nil) } }
    private var routable: [Item] { pending.filter { store.match($0.loc) != nil } }

    private var insights: [Insight] {
        var out: [Insight] = []
        if !routable.isEmpty {
            let racks = Set(routable.compactMap { store.match($0.loc)?.zone.id })
            out.append(Insight(icon: "figure.walk.motion", color: Theme.route, title: "Tournée prête",
                               detail: "\(routable.count) pièce(s) dans \(racks.count) rack(s) — ordre de passage optimisé.", action: .tour))
        }
        var perRack: [String: Int] = [:]
        for it in routable { if let z = store.match(it.loc)?.zone.id { perRack[z, default: 0] += 1 } }
        if let top = perRack.max(by: { $0.value < $1.value }), top.value >= 2 {
            out.append(Insight(icon: "square.stack.3d.up.fill", color: Theme.accent, title: "\(top.key) concentre \(top.value) pièces",
                               detail: "Un seul passage devant ce rack suffit.", action: .rack(top.key)))
        }
        if !low.isEmpty {
            out.append(Insight(icon: "exclamationmark.triangle.fill", color: Theme.warn, title: "\(low.count) pièce(s) en stock faible",
                               detail: low.prefix(3).map { $0.code.isEmpty ? $0.designation : $0.code }.joined(separator: " · "), action: .locations(1)))
        }
        if !unlocated.isEmpty {
            out.append(Insight(icon: "mappin.slash", color: .red, title: "\(unlocated.count) pièce(s) sans emplacement valide",
                               detail: "Elles sont ignorées des tournées. Corrigez leur emplacement.", action: .locations(1)))
        }
        let gaps = store.items.filter { $0.odooQty != nil && $0.odooQty! != $0.qty }
        if !gaps.isEmpty {
            out.append(Insight(icon: "externaldrive.badge.exclamationmark", color: Theme.warn, title: "\(gaps.count) écart(s) avec Odoo",
                               detail: "Quantité locale différente du stock réel : " + gaps.prefix(3).map { $0.code.isEmpty ? $0.designation : $0.code }.joined(separator: " · "), action: .locations(2)))
        }
        let emptyRacks = store.allRacks.filter { store.items(inRack: $0.zone.id).isEmpty }.count
        if emptyRacks > 0 {
            out.append(Insight(icon: "tray", color: .purple, title: "\(emptyRacks) rack(s) vide(s)",
                               detail: "Emplacements disponibles pour le prochain stockage.", action: .locations(0)))
        }
        return out
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(greeting).font(.system(.largeTitle, design: .rounded, weight: .bold))
                        Text(pending.isEmpty ? "Tout est récupéré — beau travail." : "\(pending.count) pièce(s) à récupérer · \(store.floors.count) étage(s)")
                            .foregroundStyle(.secondary)
                    }
                    if nav.tourActive { TourCard() }
                    if nav.tourFinished {
                        Label("Tournée terminée", systemImage: "checkmark.seal.fill").foregroundStyle(Theme.route).padding().frame(maxWidth: .infinity, alignment: .leading).glass(20)
                    }
                    HStack(spacing: 12) {
                        kpi("\(pending.count)", "À récupérer", "shippingbox.fill", Theme.accent) { nav.locationsMode = 1; nav.tab = .locations }
                        kpi("\(low.count)", "Stock faible", "exclamationmark.triangle.fill", Theme.warn) { nav.locationsMode = 1; nav.tab = .locations }
                        kpi("\(store.allRacks.count)", "Racks", "square.stack.3d.up.fill", .purple) { nav.locationsMode = 0; nav.tab = .locations }
                    }
                    HStack(spacing: 12) {
                        action("Scanner", "qrcode.viewfinder") { nav.tab = .scan }
                        action("Tournée", "figure.walk.motion") { if nav.startTour(store: store) { Haptics.success(); nav.tab = .plan2D } }
                        action("Plan 3D", "cube.fill") { nav.tab = .plan3D }
                        action("Ajouter", "plus") { addingItem = true }
                    }
                    if !insights.isEmpty {
                        VStack(alignment: .leading, spacing: 10) {
                            Text("Suggestions").font(.title3.bold())
                            ForEach(insights) { i in
                                Button { run(i.action) } label: {
                                    HStack(spacing: 12) {
                                        IconTile(systemName: i.icon, color: i.color)
                                        VStack(alignment: .leading, spacing: 2) {
                                            Text(i.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).multilineTextAlignment(.leading)
                                            Text(i.detail).font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.leading)
                                        }
                                        Spacer(minLength: 0)
                                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                                    }
                                    .padding(12).glass(18)
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                }
                .padding()
            }
            .background(AppBackground())
            .navigationTitle("Metifab")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { showSettings = true } label: { Image(systemName: "gearshape.fill") } } }
            .sheet(isPresented: $addingItem) { ItemEditor(item: nil) }
            .sheet(isPresented: $showSettings) { SettingsView() }
        }
    }

    private func kpi(_ value: String, _ label: String, _ icon: String, _ color: Color, _ tap: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); tap() } label: {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: icon).foregroundStyle(color)
                Text(value).font(.system(.title, design: .rounded, weight: .bold)).foregroundStyle(.primary)
                Text(label).font(.caption).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(14).glass(20)
        }.buttonStyle(.plain)
    }

    private func action(_ title: String, _ icon: String, _ tap: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); tap() } label: {
            VStack(spacing: 8) {
                Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(Theme.accent)
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 14).glass(18)
        }.buttonStyle(.plain)
    }

    private func run(_ a: Insight.Action) {
        Haptics.tap()
        switch a {
        case .tour: if nav.startTour(store: store) { nav.tab = .plan2D }
        case .locations(let m): nav.locationsMode = m; nav.tab = .locations
        case .rack(let id): if let f = store.zone(id) { nav.legs = []; nav.show(zone: f.zone, on: .plan2D, store: store, floorId: f.floor.id) }
        case .none: break
        }
    }
}

struct PlanTabView: View {
    @EnvironmentObject var nav: Nav
    @EnvironmentObject var store: Store
    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("Mode", selection: $nav.planMode) {
                    Text("2D").tag(PlanMode.d2)
                    Text("3D").tag(PlanMode.d3)
                }
                .pickerStyle(.segmented).frame(maxWidth: 240).padding(.top, 4)
                Group {
                    if nav.planMode == .d2 { Plan2DView() } else { Plan3DView() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                NavPanel()
            }
            // Espace réservé explicitement sous la barre flottante : rien ne passe dessous.
            .padding(.bottom, nav.barHeight + 14)
            .background(AppBackground())
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { nav.quickFind = true } label: { Image(systemName: "magnifyingglass") }
                }
            }
            .sheet(isPresented: $nav.quickFind) { QuickFindSheet() }
            .navigationBarTitleDisplayMode(.inline)
        }
        .animation(.snappy, value: nav.legs.isEmpty && nav.highlightZoneId == nil)
    }
}
