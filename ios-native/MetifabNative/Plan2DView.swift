import SwiftUI

struct FloorPicker: View {
    @EnvironmentObject var store: Store
    var body: some View {
        if store.floors.count > 1 {
            Picker("Étage", selection: $store.activeFloorId) {
                ForEach(store.floors) { Text($0.name).tag($0.id) }
            }.pickerStyle(.segmented)
        }
    }
}

struct Plan2DView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var selected: String?
    @State private var pulse = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                FloorPicker().padding(.horizontal)
                if let floor = store.activeFloor {
                    GeometryReader { geo in
                        let dim = floor.dimensions
                        let fit = min(geo.size.width / dim.width, geo.size.height / dim.height) * 0.96
                        let origin = CGPoint(x: (geo.size.width - dim.width * fit) / 2, y: (geo.size.height - dim.height * fit) / 2)
                        ZStack {
                            planCanvas(floor: floor, fit: fit, origin: origin)
                                .scaleEffect(scale)
                                .offset(offset)
                        }
                        .frame(width: geo.size.width, height: geo.size.height)
                        .contentShape(Rectangle())
                        .gesture(
                            SimultaneousGesture(
                                MagnifyGesture().onChanged { scale = min(8, max(0.6, lastScale * $0.magnification)) }.onEnded { _ in lastScale = scale },
                                DragGesture().onChanged { offset = CGSize(width: lastOffset.width + $0.translation.width, height: lastOffset.height + $0.translation.height) }.onEnded { _ in lastOffset = offset }
                            )
                        )
                        .simultaneousGesture(
                            SpatialTapGesture().onEnded { tap in
                                let c = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
                                let lx = (tap.location.x - offset.width - c.x) / scale + c.x
                                let ly = (tap.location.y - offset.height - c.y) / scale + c.y
                                let px = (lx - origin.x) / fit, py = (ly - origin.y) / fit
                                selected = hit(floor: floor, x: px, y: py)
                            }
                        )
                    }
                    .background(Theme.bg)
                    .clipped()
                } else {
                    ContentUnavailableView("Aucun plan", systemImage: "map", description: Text("Importez votre sauvegarde Metifab ou chargez l'exemple dans l'onglet Emplacements."))
                }
                legend
            }
            .navigationTitle("Plan 2D")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero } label: { Image(systemName: "arrow.up.left.and.down.right.magnifyingglass") }
                }
                if !nav.legs.isEmpty || nav.highlightZoneId != nil {
                    ToolbarItem(placement: .topBarLeading) { Button("Effacer") { nav.clearRoute() } }
                }
            }
            .sheet(item: Binding(get: { selected.map { QRItem(text: $0) } }, set: { selected = $0?.text })) { s in
                ZoneSheet(zoneId: s.text).presentationDetents([.medium, .large])
            }
            .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true } }
        }
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let l = nav.highlightLabel { Label("Cible : \(l)", systemImage: "mappin.and.ellipse").font(.footnote.weight(.semibold)).foregroundStyle(Theme.highlight) }
            if !nav.legs.isEmpty {
                ForEach(nav.legs) { leg in
                    Button { store.activeFloorId = leg.floorId } label: {
                        Text("• " + leg.title).font(.caption).foregroundStyle(leg.floorId == store.activeFloorId ? Theme.route : .secondary).multilineTextAlignment(.leading)
                    }
                }
            } else {
                HStack(spacing: 12) {
                    dot(Color(red: 0.25, green: 0.50, blue: 0.95), "À récupérer"); dot(Color(red: 0.85, green: 0.55, blue: 0.15), "Stock faible"); dot(Color(red: 0.20, green: 0.62, blue: 0.40), "Récupéré")
                }.font(.caption2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal).padding(.bottom, 6)
    }
    private func dot(_ c: Color, _ t: String) -> some View { HStack(spacing: 4) { Circle().fill(c).frame(width: 8, height: 8); Text(t).foregroundStyle(.secondary) } }

    private func hit(floor: Floor, x: Double, y: Double) -> String? {
        let order: [String: Int] = ["room": 0, "wall": 1, "door": 2, "stairs": 2, "lift": 2, "rack": 3]
        return floor.zones.filter { $0.type != "room" && x >= $0.x - 2 && x <= $0.x + $0.w + 2 && y >= $0.y - 2 && y <= $0.y + $0.h + 2 }
            .sorted { (order[$0.type] ?? 2) > (order[$1.type] ?? 2) }.first?.id
    }

    private func planCanvas(floor: Floor, fit: CGFloat, origin: CGPoint) -> some View {
        let legs = nav.legs.filter { $0.floorId == floor.id }
        let hl = nav.highlightZoneId
        let counts: [String: (todo: Int, done: Int, low: Int)] = Dictionary(floor.zones.filter { $0.isRack }.map { ($0.id, store.counts(forRack: $0.id)) }, uniquingKeysWith: { a, _ in a })
        return Canvas { ctx, size in
            func P(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: origin.x + x * fit, y: origin.y + y * fit) }
            let dim = floor.dimensions
            ctx.fill(Path(roundedRect: CGRect(x: origin.x, y: origin.y, width: dim.width * fit, height: dim.height * fit), cornerRadius: 8), with: .color(Theme.floor))
            for z in floor.zones {
                let rect = CGRect(x: origin.x + z.x * fit, y: origin.y + z.y * fit, width: z.w * fit, height: z.h * fit)
                var c = ctx
                if z.rot != 0 { c.translateBy(x: rect.midX, y: rect.midY); c.rotate(by: .degrees(z.rot)); c.translateBy(x: -rect.midX, y: -rect.midY) }
                if z.type == "room" {
                    c.stroke(Path(roundedRect: rect, cornerRadius: 4), with: .color(Theme.color(for: "room")), lineWidth: max(2, 4 * fit))
                    continue
                }
                var fill = Theme.color(for: z.type)
                if z.isRack, let k = counts[z.id] { fill = Theme.rackColor(todo: k.todo, done: k.done, low: k.low) }
                let isHL = hl == z.id
                let path = Path(roundedRect: rect, cornerRadius: z.isRack ? 2 : 1.5)
                c.fill(path, with: .color(fill.opacity(z.type == "door" || z.type == "window" ? 0.9 : 0.85)))
                c.stroke(path, with: .color(isHL ? Theme.highlight : .white.opacity(0.25)), lineWidth: isHL ? 3 : 0.7)
                if z.isRack, rect.width > 14 {
                    // Séparations des niveaux
                    let n = max(1, z.levels.count)
                    if n > 1 && rect.height > 30 {
                        for i in 1..<n {
                            let yy = rect.minY + rect.height * CGFloat(i) / CGFloat(n)
                            var l = Path(); l.move(to: CGPoint(x: rect.minX, y: yy)); l.addLine(to: CGPoint(x: rect.maxX, y: yy))
                            c.stroke(l, with: .color(.white.opacity(0.18)), lineWidth: 0.5)
                        }
                    }
                    c.draw(Text(z.label).font(.system(size: max(7, min(13, rect.width * 0.34)), weight: .bold)).foregroundStyle(.white), at: CGPoint(x: rect.midX, y: rect.midY))
                    if let k = counts[z.id], k.todo > 0 {
                        let r = max(5, 7 * fit)
                        let b = CGRect(x: rect.maxX - r, y: rect.minY - r * 0.4, width: r * 1.6, height: r * 1.6)
                        c.fill(Path(ellipseIn: b), with: .color(Theme.accent))
                        c.draw(Text("\(k.todo)").font(.system(size: max(6, r)).bold()).foregroundStyle(.white), at: CGPoint(x: b.midX, y: b.midY))
                    }
                } else if !z.isRack && z.type != "wall" && rect.width > 20 {
                    c.draw(Text(z.label).font(.system(size: 8)).foregroundStyle(.white.opacity(0.85)), at: CGPoint(x: rect.midX, y: rect.midY))
                }
            }
            // Itinéraire
            for leg in legs where leg.points.count > 1 {
                var p = Path()
                p.move(to: P(leg.points[0].x, leg.points[0].y))
                for pt in leg.points.dropFirst() { p.addLine(to: P(pt.x, pt.y)) }
                ctx.stroke(p, with: .color(Theme.route), style: StrokeStyle(lineWidth: max(2.5, 3.5 * fit), lineCap: .round, lineJoin: .round, dash: [8, 5]))
                let s = P(leg.points[0].x, leg.points[0].y), e = P(leg.points[leg.points.count - 1].x, leg.points[leg.points.count - 1].y)
                ctx.fill(Path(ellipseIn: CGRect(x: s.x - 6, y: s.y - 6, width: 12, height: 12)), with: .color(.white))
                ctx.stroke(Path(ellipseIn: CGRect(x: s.x - 6, y: s.y - 6, width: 12, height: 12)), with: .color(Theme.route), lineWidth: 3)
                ctx.fill(Path(ellipseIn: CGRect(x: e.x - 7, y: e.y - 7, width: 14, height: 14)), with: .color(Theme.highlight))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay {
            // halo pulsé sur la cible (hors Canvas pour pouvoir l'animer)
            if let id = hl, let z = floor.zones.first(where: { $0.id == id }) {
                RoundedRectangle(cornerRadius: 4)
                    .stroke(Theme.highlight.opacity(pulse ? 0.9 : 0.2), lineWidth: 4)
                    .frame(width: z.w * fit + 10, height: z.h * fit + 10)
                    .position(x: origin.x + (z.x + z.w / 2) * fit, y: origin.y + (z.y + z.h / 2) * fit)
                    .rotationEffect(.degrees(z.rot), anchor: .center)
                    .allowsHitTesting(false)
            }
        }
    }
}

// MARK: - Fiche d'une zone touchée
struct ZoneSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    @Environment(\.dismiss) var dismiss
    let zoneId: String

    var body: some View {
        NavigationStack {
            if let found = store.zone(zoneId) {
                let z = found.zone
                List {
                    Section {
                        Text(z.label).font(.title2.bold())
                        LabeledContent("Type", value: typeName(z.type))
                        LabeledContent("Étage", value: found.floor.name)
                        if z.isConnector, let t = z.connectsToFloorId, let tf = store.floor(t) {
                            Button { store.activeFloorId = tf.id; dismiss() } label: { Label("Aller à « \(tf.name) »", systemImage: "arrow.up.arrow.down") }
                        }
                    }
                    if z.isRack {
                        Section {
                            Button { route(z, found.floor) } label: { Label("Itinéraire jusqu'ici", systemImage: "arrow.triangle.turn.up.right.diamond") }
                            Button { nav.show(zone: z, on: .plan3D, store: store, floorId: found.floor.id); dismiss() } label: { Label("Voir en 3D", systemImage: "cube") }
                            NavigationLink { RackDetailView(zoneId: z.id) } label: { Label("Gérer le contenu", systemImage: "square.grid.3x3") }
                        }
                        Section("Contenu (\(store.items(inRack: z.id).count))") {
                            ForEach(store.items(inRack: z.id)) { it in
                                HStack { Text(it.designation).strikethrough(it.done); Spacer(); Text(it.loc).font(.caption.monospaced()).foregroundStyle(.secondary) }
                            }
                        }
                    }
                }
                .navigationTitle("Zone")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("Fermer") { dismiss() } }
            }
        }
    }

    private func typeName(_ t: String) -> String {
        ["rack": "Rack", "room": "Pièce", "wall": "Mur", "door": "Porte", "stairs": "Escalier", "bench": "Établi", "lift": "Monte-charge", "dockdoor": "Porte de quai", "window": "Fenêtre"][t] ?? t.capitalized
    }

    private func route(_ z: Zone, _ f: Floor) {
        let startFloor = store.floors.first(where: { $0.id == store.activeFloorId && $0.id != f.id }) ?? store.activeFloor ?? f
        let start = RoutePosition(floorId: startFloor.id, point: Router.entrance(of: startFloor))
        nav.legs = Router.legs(floors: store.floors, from: start, toZone: z, onFloor: f.id, label: z.label)
        nav.highlightZoneId = z.id; nav.highlightLabel = z.label
        store.activeFloorId = nav.legs.first?.floorId ?? f.id
        dismiss()
    }
}
