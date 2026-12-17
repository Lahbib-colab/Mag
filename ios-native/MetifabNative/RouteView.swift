import SwiftUI

struct RouteView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    @State private var mode = 0
    @State private var search = ""
    @State private var startFloorId = ""
    @State private var plan: [Router.Stop] = []
    @State private var planLegs: [RouteLeg] = []
    @State private var computed = false

    private var startFloor: Floor? { store.floor(startFloorId) ?? store.activeFloor }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $mode) { Text("Une pièce").tag(0); Text("Tournée").tag(1) }
                    .pickerStyle(.segmented).padding([.horizontal, .top])
                if store.floors.count > 1 {
                    HStack {
                        Text("Départ").font(.subheadline).foregroundStyle(.secondary)
                        Picker("Départ", selection: $startFloorId) { ForEach(store.floors) { Text($0.name).tag($0.id) } }
                        Spacer()
                    }.padding(.horizontal)
                }
                if mode == 0 { single } else { tour }
            }
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .navigationTitle("Tournée")
            .onAppear { if startFloorId.isEmpty { startFloorId = store.activeFloorId } }
        }
    }

    // MARK: Une pièce
    private var located: [(item: Item, match: ZoneMatch)] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return store.items.compactMap { it in
            guard let m = store.match(it.loc) else { return nil }
            if !q.isEmpty && !(it.code.localizedCaseInsensitiveContains(q) || it.designation.localizedCaseInsensitiveContains(q) || it.loc.localizedCaseInsensitiveContains(q)) { return nil }
            return (it, m)
        }
    }

    private var single: some View {
        List {
            if located.isEmpty { Text("Aucune pièce localisée sur le plan.").foregroundStyle(.secondary) }
            ForEach(located, id: \.item.id) { entry in
                Button { go(entry.item, entry.match) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(entry.item.designation).foregroundStyle(.primary).strikethrough(entry.item.done)
                            Text("\(entry.item.code) · \(entry.match.floor.name)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(entry.item.loc).font(.subheadline.monospaced()).foregroundStyle(Theme.accent)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                }
            }
        }
        .searchable(text: $search, prompt: "Pièce, code ou emplacement")
    }

    private func go(_ item: Item, _ m: ZoneMatch) {
        guard let sf = startFloor else { return }
        let start = RoutePosition(floorId: sf.id, point: Router.entrance(of: sf))
        let legs = Router.legs(floors: store.floors, from: start, toZone: m.zone, onFloor: m.floor.id, label: "\(item.loc) (\(item.designation))")
        nav.legs = legs
        nav.highlightZoneId = m.zone.id
        nav.highlightLabel = "\(item.loc) · \(item.designation)"
        store.activeFloorId = legs.first?.floorId ?? m.floor.id
        nav.tab = .plan2D
    }

    // MARK: Tournée
    private func compute() {
        guard let sf = startFloor else { return }
        let stops: [Router.Stop] = store.items.filter { !$0.done }.compactMap { it in
            guard let m = store.match(it.loc) else { return nil }
            return Router.Stop(item: it, zone: m.zone, floorId: m.floor.id, levelLabel: m.level?.label)
        }
        var pos = RoutePosition(floorId: sf.id, point: Router.entrance(of: sf))
        let ordered = Router.order(stops: stops, floors: store.floors, start: pos)
        var legs: [RouteLeg] = []
        for s in ordered {
            legs += Router.legs(floors: store.floors, from: pos, toZone: s.zone, onFloor: s.floorId, label: "\(s.item.loc) — \(s.item.designation)")
            pos = RoutePosition(floorId: s.floorId, point: s.zone.center)
        }
        plan = ordered; planLegs = legs; computed = true
    }

    private var tour: some View {
        List {
            let pending = store.items.filter { !$0.done }
            let routable = pending.filter { store.match($0.loc) != nil }.count
            Section {
                Text("\(pending.count) pièce(s) à récupérer, dont \(routable) localisée(s) sur le plan.").font(.subheadline)
                Button { Haptics.success(); if nav.startTour(store: store) { nav.tab = .plan2D } } label: { Label("Démarrer la tournée guidée", systemImage: "figure.walk.motion").fontWeight(.semibold) }
                    .disabled(routable == 0)
                Button { compute() } label: { Label("Prévisualiser l'ordre de passage", systemImage: "list.number") }
                    .disabled(routable == 0)
            }
            if computed {
                Section("Ordre de passage") {
                    ForEach(Array(plan.enumerated()), id: \.element.id) { idx, s in
                        HStack(spacing: 12) {
                            Text("\(idx + 1)").font(.headline).frame(width: 28, height: 28).background(Theme.accent, in: Circle())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(s.item.designation).strikethrough(s.item.done)
                                Text("\(s.item.loc) · \(store.floor(s.floorId)?.name ?? "")").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button { store.toggleDone(s.item); if let i = plan.firstIndex(where: { $0.id == s.id }) { plan[i].item.done.toggle() } } label: {
                                Image(systemName: s.item.done ? "checkmark.circle.fill" : "circle").font(.title3).foregroundStyle(s.item.done ? .green : .secondary)
                            }.buttonStyle(.plain)
                        }
                    }
                }
                Section {
                    Button { show(.plan2D) } label: { Label("Afficher sur le plan 2D", systemImage: "map") }
                    Button { show(.plan3D) } label: { Label("Afficher en 3D", systemImage: "cube") }
                }
                Section("Étapes") {
                    ForEach(planLegs) { Text($0.title).font(.footnote) }
                }
            }
            if routable < pending.count {
                Section { Label("\(pending.count - routable) pièce(s) sans emplacement valide sont ignorées.", systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange) }
            }
        }
    }

    private func show(_ tab: AppTab) {
        nav.legs = planLegs
        nav.highlightZoneId = plan.first?.zone.id
        nav.highlightLabel = plan.first.map { "1er arrêt : \($0.item.loc)" }
        store.activeFloorId = planLegs.first?.floorId ?? store.activeFloorId
        nav.tab = tab
    }
}
