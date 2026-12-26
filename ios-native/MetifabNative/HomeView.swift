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
    @Environment(\.verticalSizeClass) private var vSize
    private var land: Bool { vSize == .compact }
    private var columns: [GridItem] { Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: land ? 2 : 1) }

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
        let filled = store.rackContents
        let emptyRacks = store.allRacks.filter { filled[$0.zone.id] == nil }.count
        if emptyRacks > 0 {
            out.append(Insight(icon: "tray", color: .purple, title: "\(emptyRacks) rack(s) vide(s)",
                               detail: "Emplacements disponibles pour le prochain stockage.", action: .locations(0)))
        }
        return out
    }

    private var routableRacks: Int { Set(routable.compactMap { store.match($0.loc)?.zone.id }).count }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: land ? 18 : 26) {
                    header
                    if nav.tourActive { TourCard() }
                    if nav.tourFinished {
                        Label("Tournée terminée", systemImage: "checkmark.seal.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.route).card(22).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    let top = land ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 26))
                    top {
                    if !routable.isEmpty && !nav.tourActive { hero }
                    HStack(spacing: 12) {
                        kpi("\(pending.count)", "À récupérer", "shippingbox.fill", Theme.accent) { nav.locationsMode = 1; nav.tab = .locations }
                        kpi("\(low.count)", "Stock faible", "exclamationmark.triangle.fill", Theme.warn) { nav.locationsMode = 1; nav.tab = .locations }
                        kpi("\(store.allRacks.count)", "Racks", "square.stack.3d.up.fill", .purple) { nav.locationsMode = 0; nav.tab = .locations }
                    }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        SectionTitle(title: "Accès rapide")
                        HStack(spacing: 12) {
                            action("Scanner", "qrcode.viewfinder", Theme.accent) { nav.tab = .scan }
                            action("Tournée", "figure.walk.motion", Theme.route) { if nav.startTour(store: store) { Haptics.success(); nav.tab = .plan2D } }
                            action("Plan 3D", "cube.fill", .purple) { nav.tab = .plan3D }
                            action("Ajouter", "plus", Theme.highlight) { addingItem = true }
                        }
                    }
                    let list = insights.filter { if case .tour = $0.action { return false } else { return true } }
                    if !list.isEmpty {
                        VStack(alignment: .leading, spacing: 12) {
                            SectionTitle(title: "Suggestions")
                            LazyVGrid(columns: columns, spacing: 12) { ForEach(list) { i in
                                Button { run(i.action) } label: {
                                    HStack(spacing: 14) {
                                        Badge(icon: i.icon, color: i.color, size: 42)
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(i.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary).multilineTextAlignment(.leading)
                                            Text(i.detail).font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.leading).lineLimit(2)
                                        }
                                        Spacer(minLength: 0)
                                        Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                                    }
                                    .card(22, padding: 14)
                                }.buttonStyle(PressableStyle())
                            } }
                        }
                    }
                }
                .padding(.horizontal, Theme.margin + 4).padding(.top, 8).padding(.bottom, 24)
            }
            .background(AppBackground())
            .navigationTitle("Metifab")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button { showSettings = true } label: { Image(systemName: "gearshape.fill") } } }
            .sheet(isPresented: $addingItem) { ItemEditor(item: nil) }
            .sheet(isPresented: $showSettings) { SettingsView() }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(Date.now.formatted(.dateTime.weekday(.wide).day().month(.wide)).uppercased())
                .font(.caption.weight(.semibold)).tracking(1.2).foregroundStyle(.secondary)
            Text(greeting).font(.system(size: land ? 28 : 36, weight: .bold, design: .rounded))
            Text(pending.isEmpty ? "Tout est récupéré — beau travail." : "\(pending.count) pièce(s) à récupérer · \(store.floors.count) étage(s)")
                .font(.callout).foregroundStyle(.secondary)
        }
    }

    private var hero: some View {
        Button { run(.tour) } label: {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("TOURNÉE PRÊTE").font(.caption2.weight(.bold)).tracking(1.2).foregroundStyle(.white.opacity(0.78))
                    Text("\(routable.count) pièce(s) · \(routableRacks) rack(s)").font(.title3.weight(.bold)).foregroundStyle(.white)
                    Text("Ordre de passage optimisé").font(.footnote).foregroundStyle(.white.opacity(0.8))
                }
                Spacer(minLength: 8)
                Image(systemName: "play.fill").font(.title2).foregroundStyle(.white)
                    .frame(width: 58, height: 58).background(.white.opacity(0.22), in: Circle())
            }
            .padding(22).frame(maxWidth: .infinity)
            .background(LinearGradient(colors: [Theme.route, Color(red: 0.07, green: 0.52, blue: 0.46)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous).strokeBorder(.white.opacity(0.18), lineWidth: 0.8))
            .shadow(color: Theme.route.opacity(0.32), radius: 22, y: 12)
        }.buttonStyle(PressableStyle())
    }

    private func kpi(_ value: String, _ label: String, _ icon: String, _ color: Color, _ tap: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); tap() } label: {
            VStack(alignment: .leading, spacing: 10) {
                Badge(icon: icon, color: color, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(value).font(.system(size: 28, weight: .bold, design: .rounded)).foregroundStyle(.primary).minimumScaleFactor(0.7).lineLimit(1)
                    Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading).card(22, padding: 14)
        }.buttonStyle(PressableStyle())
    }

    private func action(_ title: String, _ icon: String, _ color: Color, _ tap: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); tap() } label: {
            VStack(spacing: 10) {
                Image(systemName: icon).font(.system(size: 19, weight: .semibold)).foregroundStyle(color)
                    .frame(width: 46, height: 46).background(color.opacity(0.16), in: Circle())
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 14).glass(22)
        }.buttonStyle(PressableStyle())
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
    @EnvironmentObject var settings: Settings
    @AppStorage("rackRealSizeAsked") private var rackSizeAsked = false
    @State private var askRackSize = false
    @Environment(\.verticalSizeClass) private var vSize
    private var land: Bool { vSize == .compact }
    private var full3D: Bool { nav.planMode == .d3 }        // carte 3D bord à bord, commandes posées dessus
    private var modePicker: some View {
        Picker("Mode", selection: $nav.planMode) {
            Text("2D").tag(PlanMode.d2)
            Text("3D").tag(PlanMode.d3)
        }.pickerStyle(.segmented)
    }
    var body: some View {
        NavigationStack {
            // Paysage : le plan prend toute la place.
            let stack = land ? AnyLayout(HStackLayout(alignment: .top, spacing: 0)) : AnyLayout(VStackLayout(spacing: nav.hideChrome ? 0 : 12))
            stack {
                if !nav.hideChrome && !land && !full3D { modePicker.frame(maxWidth: 240).padding(.top, 4) }
                Group {
                    if nav.planMode == .d2 { Plan2DView() } else { Plan3DView() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                if !nav.hideChrome && !land && !full3D { NavPanel() }      // en paysage, le guidage est posé sur le plan
            }
            // Espace réservé explicitement sous la barre flottante : rien ne passe dessous.
            .padding(.bottom, nav.hideChrome || land || full3D ? 0 : nav.barHeight + 14)
            .overlay(alignment: .topLeading) {
                if full3D && !land && !nav.hideChrome {
                    HStack(spacing: 8) {
                        modePicker.frame(width: 104).padding(5).glass(20)
                        if store.floors.count > 1 { FloorPicker().padding(.vertical, 4).glass(22) }
                    }
                    .padding(.leading, 12).padding(.trailing, 72).padding(.top, 6)
                }
            }
            .toolbarBackground(full3D ? .hidden : .automatic, for: .navigationBar)
            .toolbar(nav.hideChrome ? .hidden : .visible, for: .navigationBar)
            .background(AppBackground())
            .toolbar {
                if land { ToolbarItem(placement: .principal) { modePicker.frame(width: 170) } }
                ToolbarItem(placement: .topBarLeading) {
                    Button { nav.quickFind = true } label: { Image(systemName: "magnifyingglass") }
                }
            }
            .sheet(isPresented: $nav.quickFind) { QuickFindSheet() }
            .navigationBarTitleDisplayMode(.inline)
        }
        .animation(.snappy, value: nav.legs.isEmpty && nav.highlightZoneId == nil)
        .onAppear { if !rackSizeAsked && RackLayout.needsRealSize(store.floors, unitCm: settings.unitCm) { askRackSize = true } }
        .alert("Racks à leur vraie taille ?", isPresented: $askRackSize) {
            Button("Appliquer 1800 × 600 mm") { rackSizeAsked = true; nav.legs = []; RackLayout.applyRealSize(store: store, settings: settings) }
            Button("Garder la taille actuelle", role: .cancel) { rackSizeAsked = true }
        } message: { Text("Tous les racks passent à 1800 mm de large et 600 mm de profondeur. Les racks accolés le restent et ceux contre un mur y restent. Vous pouvez annuler depuis l'édition du plan.") }
    }
}
