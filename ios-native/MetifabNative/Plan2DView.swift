import SwiftUI

struct FloorPicker: View {
    @EnvironmentObject var store: Store
    var body: some View {
        if store.floors.count > 1 {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(store.floors) { f in
                        let on = f.id == store.activeFloorId
                        Button { Haptics.tap(); store.activeFloorId = f.id } label: {
                            Text(f.name).font(.subheadline.weight(.semibold))
                                .padding(.horizontal, 14).padding(.vertical, 7)
                                .foregroundStyle(on ? Color.white : Color.secondary)
                                .background(on ? Theme.accent : Color.white.opacity(0.08), in: Capsule())
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal)
            }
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
    @State private var editMode = false
    @State private var editSelected: String?
    @State private var dragZoneId: String?
    @State private var dragDecided = false
    @State private var dragOrigin = CGPoint.zero
    @State private var editingZone: QRItem?
    @State private var showFloors = false

    var body: some View {
        Group {
            VStack(spacing: 8) {
                FloorPicker()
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
                                DragGesture(minimumDistance: editMode ? 0 : 8)
                                    .onChanged { v in
                                        let c = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
                                        func toPlan(_ p: CGPoint) -> CGPoint {
                                            let lx = (p.x - offset.width - c.x) / scale + c.x
                                            let ly = (p.y - offset.height - c.y) / scale + c.y
                                            return CGPoint(x: (lx - origin.x) / fit, y: (ly - origin.y) / fit)
                                        }
                                        if editMode && !dragDecided {
                                            dragDecided = true
                                            let sp = toPlan(v.startLocation)
                                            if let id = hit(floor: floor, x: sp.x, y: sp.y), let z = floor.zones.first(where: { $0.id == id }) {
                                                dragZoneId = id; editSelected = id; dragOrigin = CGPoint(x: z.x, y: z.y)
                                            } else { editSelected = nil }
                                        }
                                        if editMode, let id = dragZoneId, var z = floor.zones.first(where: { $0.id == id }) {
                                            z.x = (Double(dragOrigin.x) + Double(v.translation.width / (scale * fit))).rounded()
                                            z.y = (Double(dragOrigin.y) + Double(v.translation.height / (scale * fit))).rounded()
                                            store.updateZone(z, floorId: floor.id)
                                        } else {
                                            offset = CGSize(width: lastOffset.width + v.translation.width, height: lastOffset.height + v.translation.height)
                                        }
                                    }
                                    .onEnded { _ in lastOffset = offset; dragZoneId = nil; dragDecided = false }
                            )
                        )
                        .simultaneousGesture(
                            SpatialTapGesture().onEnded { tap in
                                if editMode { return }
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
                if editMode { editBar }
                legend
            }
            .navigationTitle("Plan 2D")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { editMode.toggle(); editSelected = nil } label: { Label(editMode ? "Terminer l'édition" : "Éditer le plan", systemImage: editMode ? "checkmark" : "pencil.and.ruler") }
                        Button { showFloors = true } label: { Label("Gérer les étages", systemImage: "square.3.layers.3d") }
                        Button { scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero } label: { Label("Recentrer", systemImage: "arrow.up.left.and.down.right.magnifyingglass") }
                    } label: { Image(systemName: editMode ? "pencil.circle.fill" : "ellipsis.circle") }
                }
                if !nav.legs.isEmpty || nav.highlightZoneId != nil {
                    ToolbarItem(placement: .topBarLeading) { Button("Effacer") { nav.clearRoute() } }
                }
            }
            .sheet(item: Binding(get: { selected.map { QRItem(text: $0) } }, set: { selected = $0?.text })) { s in
                ZoneSheet(zoneId: s.text).presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showFloors) { FloorsSheet() }
            .sheet(item: $editingZone) { e in
                if let f = store.zone(e.text) {
                    if f.zone.isRack { RackEditor(rack: f.zone, floorId: f.floor.id) } else { ZoneEditor(zoneId: e.text) }
                }
            }
            .onAppear { withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true } }
        }
    }

    private static let addable: [(String, String, Double, Double)] = [
        ("rack", "Rack", 28, 48), ("wall", "Mur", 80, 8), ("door", "Porte", 24, 8), ("stairs", "Escalier", 32, 44),
        ("lift", "Monte-charge", 30, 30), ("bench", "Établi", 40, 20), ("window", "Fenêtre", 40, 8), ("dockdoor", "Porte de quai", 60, 8),
        ("cabinet", "Armoire", 20, 14), ("pallet", "Palette", 24, 16), ("cart", "Chariot", 24, 36)]

    private var editBar: some View {
        HStack(spacing: 14) {
            Menu {
                ForEach(Plan2DView.addable, id: \.0) { t in
                    Button(t.1) { addZone(type: t.0, label: t.1, w: t.2, h: t.3) }
                }
            } label: { Label("Ajouter", systemImage: "plus.square.on.square") }
            Spacer()
            if let id = editSelected, let f = store.zone(id) {
                Text(f.zone.label).font(.caption.bold()).foregroundStyle(Theme.accent)
                Button { var z = f.zone; z.rot = (z.rot + 90).truncatingRemainder(dividingBy: 360); store.updateZone(z, floorId: f.floor.id) } label: { Image(systemName: "rotate.right") }
                Button { editingZone = QRItem(text: id) } label: { Image(systemName: "slider.horizontal.3") }
                Button { duplicate(f.zone, f.floor.id) } label: { Image(systemName: "plus.square.on.square") }
                Button(role: .destructive) { store.deleteZone(id, floorId: f.floor.id); editSelected = nil } label: { Image(systemName: "trash") }
            } else {
                Text("Touchez ou glissez un élément").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10).glass(18).padding(.horizontal, 10)
    }

    private func addZone(type: String, label: String, w: Double, h: Double) {
        guard let f = store.activeFloor else { return }
        let prefix: String = type == "rack" ? "R" : label.prefix(3).uppercased().folding(options: .diacriticInsensitive, locale: .current)
        let id = store.newZoneId(prefix: prefix)
        let dim = f.dimensions
        let z = Zone(id: id, label: id, type: type, x: (dim.width / 2 - w / 2).rounded(), y: (dim.height / 2 - h / 2).rounded(), w: w, h: h)
        store.addRack(z, floorId: f.id)
        editSelected = id
    }

    private func duplicate(_ z: Zone, _ floorId: String) {
        var c = z
        c.id = store.newZoneId(prefix: z.id + "-")
        c.label = c.id
        c.x += 12; c.y += 12
        store.addRack(c, floorId: floorId)
        editSelected = c.id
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
        .frame(maxWidth: .infinity, alignment: .leading).padding(12).glass(16).padding(.horizontal, 10).padding(.bottom, 4)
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
        let editSel = editSelected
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
                let isHL = hl == z.id || editSelected == z.id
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
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        NavigationLink { if z.isRack { RackEditor(rack: z, floorId: found.floor.id) } else { ZoneEditor(zoneId: z.id) } } label: { Text("Modifier") }
                    }
                    ToolbarItem(placement: .topBarTrailing) { Button("Fermer") { dismiss() } }
                }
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
