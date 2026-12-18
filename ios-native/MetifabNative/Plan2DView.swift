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
                                .background(on ? Theme.accent : Color.primary.opacity(0.08), in: Capsule())
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal)
            }
        }
    }
}

enum DragMode { case none, pan, move, resize }

struct Plan2DView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    @EnvironmentObject var settings: Settings
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var lastOffset: CGSize = .zero
    @State private var selected: String?
    @State private var editMode = false
    @State private var editSelected: String?
    @State private var dragMode: DragMode = .none
    @State private var dragDecided = false
    @State private var dragOrigin = CGPoint.zero
    @State private var dragZone: Zone?
    @State private var guideX: Double?
    @State private var guideY: Double?
    @State private var lastSnap = CGPoint(x: -1, y: -1)
    @State private var editingZone: QRItem?
    @State private var showFloors = false
    @State private var showSettings = false
    @Environment(\.colorScheme) private var scheme

    private static let addable: [(String, String, Double, Double)] = [
        ("rack", "Rack", 28, 48), ("wall", "Mur", 80, 8), ("door", "Porte", 24, 8), ("stairs", "Escalier", 32, 44),
        ("lift", "Monte-charge", 30, 30), ("bench", "Établi", 40, 20), ("window", "Fenêtre", 40, 8), ("dockdoor", "Porte de quai", 60, 8),
        ("cabinet", "Armoire", 20, 14), ("pallet", "Palette", 24, 16), ("cart", "Chariot", 24, 36)]

    var body: some View {
        Group {
            VStack(spacing: 8) {
                FloorPicker()
                if let floor = store.activeFloor {
                    mapArea(floor)
                } else {
                    ContentUnavailableView("Aucun plan", systemImage: "map", description: Text("Importez votre sauvegarde Metifab ou chargez l'exemple dans les Réglages."))
                }
                if editMode { editBar }
                legend
            }
            .navigationTitle(editMode ? "Édition du plan" : "Plan 2D")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { editMode.toggle(); editSelected = nil; Haptics.tap() } label: { Label(editMode ? "Terminer l'édition" : "Éditer le plan", systemImage: editMode ? "checkmark" : "pencil.and.ruler") }
                        Button { showFloors = true } label: { Label("Gérer les étages", systemImage: "square.3.layers.3d") }
                        Button { settings.showGrid.toggle() } label: { Label(settings.showGrid ? "Masquer la grille" : "Afficher la grille", systemImage: "grid") }
                        Button { showSettings = true } label: { Label("Réglages", systemImage: "gearshape") }
                        Button { resetView() } label: { Label("Recentrer", systemImage: "arrow.up.left.and.down.right.magnifyingglass") }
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
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(item: $editingZone) { e in
                if let f = store.zone(e.text) {
                    if f.zone.isRack { RackEditor(rack: f.zone, floorId: f.floor.id) } else { ZoneEditor(zoneId: e.text) }
                }
            }
        }
    }

    private static let passThrough: Set<String> = ["room", "door", "window", "dockdoor", "stairs"]
    static func collides(_ z: Zone, in floor: Floor) -> Bool {
        if passThrough.contains(z.type) { return false }
        for o in floor.zones where o.id != z.id && !passThrough.contains(o.type) {
            if Snap.overlaps(z, o) { return true }
        }
        return false
    }

    private func resetView() { withAnimation(.spring) { scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero } }

    // MARK: Carte
    private func mapArea(_ floor: Floor) -> some View {
        GeometryReader { geo in
            let dim = floor.dimensions
            let fit = min(geo.size.width / dim.width, geo.size.height / dim.height) * 0.96
            let origin = CGPoint(x: (geo.size.width - dim.width * fit) / 2, y: (geo.size.height - dim.height * fit) / 2)
            let c = CGPoint(x: geo.size.width / 2, y: geo.size.height / 2)
            let animating = settings.animateRoute && (!nav.legs.isEmpty || nav.highlightZoneId != nil)

            ZStack(alignment: .bottomLeading) {
                TimelineView(.animation(minimumInterval: nil, paused: !animating)) { tl in
                    planCanvas(floor: floor, fit: fit, origin: origin, phase: tl.date.timeIntervalSinceReferenceDate)
                }
                .scaleEffect(scale)
                .offset(offset)

                scaleBar(fit: fit)
                VStack(spacing: 0) {
                    zoomButton("plus") { setScale(scale * 1.4) }
                    Divider().frame(width: 22)
                    zoomButton("minus") { setScale(scale / 1.4) }
                    Divider().frame(width: 22)
                    zoomButton("scope") { resetView() }
                }
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.8))
                .opacity(0.92)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing).padding(10)
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                SimultaneousGesture(
                    MagnifyGesture().onChanged { scale = min(8, max(0.6, lastScale * $0.magnification)) }.onEnded { _ in lastScale = scale },
                    DragGesture(minimumDistance: editMode ? 0 : 8)
                        .onChanged { v in dragChanged(v, floor: floor, fit: fit, origin: origin, c: c) }
                        .onEnded { _ in lastOffset = offset; dragMode = .none; dragDecided = false; dragZone = nil; guideX = nil; guideY = nil }
                )
            )
            .simultaneousGesture(
                SpatialTapGesture().onEnded { tap in
                    if editMode {
                        let p = toPlan(tap.location, fit: fit, origin: origin, c: c)
                        editSelected = hit(floor: floor, x: p.x, y: p.y); Haptics.tap()
                    } else {
                        let p = toPlan(tap.location, fit: fit, origin: origin, c: c)
                        selected = hit(floor: floor, x: p.x, y: p.y)
                    }
                }
            )
        }
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Theme.floor.opacity(0.55)))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
        .padding(.horizontal, Theme.gap)
    }

    private func setScale(_ s: CGFloat) { withAnimation(.spring(response: 0.3)) { scale = min(8, max(0.6, s)); lastScale = scale } }

    private func zoomButton(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: icon).font(.system(size: 14, weight: .bold)).frame(width: 40, height: 38).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func scaleBar(fit: CGFloat) -> some View {
        let options: [Double] = [1, 2, 5, 10, 20, 50]
        let unitPx = Double(fit * scale)
        let perMetre = 100 / settings.unitCm   // unités par mètre
        let m = options.last(where: { $0 * perMetre * unitPx <= 120 }) ?? options[0]
        let w = max(24, m * perMetre * unitPx)
        return VStack(alignment: .leading, spacing: 3) {
            Text("\(Int(m)) m").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
            Rectangle().fill(Color.primary.opacity(0.8)).frame(width: w, height: 2)
        }.padding(10)
    }

    // MARK: Conversions
    private func toPlan(_ p: CGPoint, fit: CGFloat, origin: CGPoint, c: CGPoint) -> CGPoint {
        let lx = (p.x - offset.width - c.x) / scale + c.x
        let ly = (p.y - offset.height - c.y) / scale + c.y
        return CGPoint(x: (lx - origin.x) / fit, y: (ly - origin.y) / fit)
    }
    private func toScreen(_ p: CGPoint, fit: CGFloat, origin: CGPoint, c: CGPoint) -> CGPoint {
        let bx = origin.x + p.x * fit, by = origin.y + p.y * fit
        return CGPoint(x: (bx - c.x) * scale + c.x + offset.width, y: (by - c.y) * scale + c.y + offset.height)
    }

    private func hit(floor: Floor, x: Double, y: Double) -> String? {
        let order: [String: Int] = ["room": 0, "wall": 1, "door": 2, "stairs": 2, "lift": 2, "rack": 3]
        return floor.zones.filter { $0.type != "room" && x >= $0.x - 2 && x <= $0.x + $0.w + 2 && y >= $0.y - 2 && y <= $0.y + $0.h + 2 }
            .sorted { (order[$0.type] ?? 2) > (order[$1.type] ?? 2) }.first?.id
    }

    // MARK: Glisser (déplacer / redimensionner / panoramique)
    private func dragChanged(_ v: DragGesture.Value, floor: Floor, fit: CGFloat, origin: CGPoint, c: CGPoint) {
        if editMode && !dragDecided {
            dragDecided = true
            if let id = editSelected, let z = floor.zones.first(where: { $0.id == id }) {
                let h = toScreen(CGPoint(x: z.x + z.w, y: z.y + z.h), fit: fit, origin: origin, c: c)
                if hypot(h.x - v.startLocation.x, h.y - v.startLocation.y) < 26 {
                    dragMode = .resize; dragZone = z; store.checkpoint(); Haptics.tap(); return
                }
            }
            let sp = toPlan(v.startLocation, fit: fit, origin: origin, c: c)
            if let id = hit(floor: floor, x: sp.x, y: sp.y), let z = floor.zones.first(where: { $0.id == id }) {
                dragMode = .move; editSelected = id; dragZone = z; dragOrigin = CGPoint(x: z.x, y: z.y); store.checkpoint(); Haptics.tap()
            } else { dragMode = .pan; editSelected = nil }
        } else if !editMode && dragMode == .none { dragMode = .pan }

        let k = scale * fit
        switch dragMode {
        case .move:
            guard let z0 = dragZone, var z = floor.zones.first(where: { $0.id == z0.id }) else { return }
            let px = Double(dragOrigin.x) + Double(v.translation.width / k)
            let py = Double(dragOrigin.y) + Double(v.translation.height / k)
            let r = Snap.move(z0, toX: px, y: py, others: floor.zones, settings: settings, threshold: Double(7 / k))
            z.x = r.x; z.y = r.y
            guideX = r.guideX; guideY = r.guideY
            if CGPoint(x: r.x, y: r.y) != lastSnap { lastSnap = CGPoint(x: r.x, y: r.y); Haptics.tick() }
            store.updateZone(z, floorId: floor.id)
        case .resize:
            guard let z0 = dragZone, var z = floor.zones.first(where: { $0.id == z0.id }) else { return }
            let pr = z0.x + z0.w + Double(v.translation.width / k)
            let pb = z0.y + z0.h + Double(v.translation.height / k)
            let r = Snap.resize(z0, toRight: pr, bottom: pb, others: floor.zones, settings: settings, threshold: Double(7 / k))
            z.w = r.x; z.h = r.y
            guideX = r.guideX; guideY = r.guideY
            if CGPoint(x: r.x, y: r.y) != lastSnap { lastSnap = CGPoint(x: r.x, y: r.y); Haptics.tick() }
            store.updateZone(z, floorId: floor.id)
        default:
            offset = CGSize(width: lastOffset.width + v.translation.width, height: lastOffset.height + v.translation.height)
        }
    }

    // MARK: Barre d'édition
    private var editBar: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    Menu {
                        ForEach(Plan2DView.addable, id: \.0) { t in Button(t.1) { addZone(type: t.0, label: t.1, w: t.2, h: t.3) } }
                    } label: { Label("Ajouter", systemImage: "plus.square.on.square").labelStyle(.titleAndIcon) }
                    Button { store.undo() } label: { Image(systemName: "arrow.uturn.backward") }.disabled(!store.canUndo)
                    Button { store.redo() } label: { Image(systemName: "arrow.uturn.forward") }.disabled(!store.canRedo)
                    Button { settings.snapEnabled.toggle(); Haptics.tap() } label: {
                        Image(systemName: settings.snapEnabled ? "magnet.fill" : "magnet").foregroundStyle(settings.snapEnabled ? Theme.accent : .secondary)
                    }
                    Menu {
                        ForEach([1.0, 2.0, 5.0, 10.0], id: \.self) { g in Button("Grille \(Int(g)) u") { settings.gridSize = g; settings.showGrid = true } }
                    } label: { Text("\(Int(settings.gridSize)) u").font(.caption.bold()).padding(.horizontal, 8).padding(.vertical, 4).background(Color.primary.opacity(0.1), in: Capsule()) }
                    if let id = editSelected, let f = store.zone(id) {
                        Divider().frame(height: 20)
                        Text(f.zone.label).font(.caption.bold()).foregroundStyle(Theme.accent)
                        Button { store.checkpoint(); var z = f.zone; z.rot = (z.rot + settings.rotationStep).truncatingRemainder(dividingBy: 360); store.updateZone(z, floorId: f.floor.id); Haptics.tick() } label: { Image(systemName: "rotate.right") }
                        Button { editingZone = QRItem(text: id) } label: { Image(systemName: "slider.horizontal.3") }
                        Button { duplicate(f.zone, f.floor.id) } label: { Image(systemName: "plus.square.on.square") }
                        Button(role: .destructive) { store.deleteZone(id, floorId: f.floor.id); editSelected = nil } label: { Image(systemName: "trash") }
                    }
                }
                .font(.system(size: 17)).padding(.horizontal, 14)
            }
            if editSelected == nil {
                Text("Touchez un élément pour le sélectionner · glissez pour le déplacer · poignée ● pour redimensionner").font(.caption2).foregroundStyle(.secondary).padding(.horizontal)
            }
        }
        .padding(.vertical, 10).glass(18).padding(.horizontal, 10)
    }

    private func addZone(type: String, label: String, w: Double, h: Double) {
        guard let f = store.activeFloor else { return }
        let prefix: String = type == "rack" ? "R" : label.prefix(3).uppercased().folding(options: .diacriticInsensitive, locale: .current)
        let id = store.newZoneId(prefix: prefix)
        let dim = f.dimensions
        let g = settings.snapEnabled ? settings.gridSize : 1
        let z = Zone(id: id, label: id, type: type, x: Snap.grid(dim.width / 2 - w / 2, g), y: Snap.grid(dim.height / 2 - h / 2, g), w: w, h: h)
        store.addRack(z, floorId: f.id)
        editSelected = id
        Haptics.success()
    }

    private func duplicate(_ z: Zone, _ floorId: String) {
        var c = z
        c.id = store.newZoneId(prefix: z.id + "-")
        c.label = c.id
        let g = settings.snapEnabled ? settings.gridSize : 10
        c.x += g * 2; c.y += g * 2
        store.addRack(c, floorId: floorId)
        editSelected = c.id
    }

    // MARK: Légende
    private var legend: some View {
        VStack(alignment: .leading, spacing: 4) {
            if nav.legs.count > 1 {
                // Trajet multi-étages : accès direct à chaque tronçon
                ForEach(nav.legs) { leg in
                    Button { store.activeFloorId = leg.floorId } label: {
                        Text("• " + leg.title).font(.caption).foregroundStyle(leg.floorId == store.activeFloorId ? Theme.route : .secondary).multilineTextAlignment(.leading)
                    }
                }
            } else if nav.legs.isEmpty && !editMode {
                HStack(spacing: 12) {
                    dot(Color(red: 0.25, green: 0.50, blue: 0.95), "À récupérer"); dot(Color(red: 0.85, green: 0.55, blue: 0.15), "Stock faible"); dot(Color(red: 0.20, green: 0.62, blue: 0.40), "Récupéré")
                }.font(.caption2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, nav.legs.count > 1 || (nav.legs.isEmpty && !editMode) ? 10 : 0)
        .glass(16).padding(.horizontal, Theme.gap).padding(.bottom, 4)
        .opacity(nav.legs.count > 1 || (nav.legs.isEmpty && !editMode) ? 1 : 0).frame(height: nav.legs.count > 1 || (nav.legs.isEmpty && !editMode) ? nil : 0)
    }
    private func dot(_ c: Color, _ t: String) -> some View { HStack(spacing: 4) { Circle().fill(c).frame(width: 8, height: 8); Text(t).foregroundStyle(.secondary) } }

    // MARK: Dessin
    private func planCanvas(floor: Floor, fit: CGFloat, origin: CGPoint, phase: Double) -> some View {
        let legs = nav.legs.filter { $0.floorId == floor.id }
        let dark = scheme == .dark
        let hl = nav.highlightZoneId
        let hlLevel = nav.highlightLevelId
        let startPt: CGPoint? = (nav.startOverride?.floorId == floor.id) ? nav.startOverride?.point : nil
        let activeSeg: (UUID, Int)? = {
            let st = nav.guideSteps
            guard !st.isEmpty else { return nil }
            let s = st[min(nav.guideIndex, st.count - 1)]
            guard nav.legs.indices.contains(s.legIndex), s.meters > 0 else { return nil }
            return (nav.legs[s.legIndex].id, s.segIndex)
        }()
        let editSel = editMode ? editSelected : nil
        let counts: [String: (todo: Int, done: Int, low: Int)] = Dictionary(floor.zones.filter { $0.isRack }.map { ($0.id, store.counts(forRack: $0.id)) }, uniquingKeysWith: { a, _ in a })
        let showGrid = settings.showGrid || editMode
        let gridSize = settings.gridSize
        let showLabels = settings.showLabels, showBadges = settings.showBadges
        let gx = guideX, gy = guideY
        let selZone = editSel.flatMap { id in floor.zones.first(where: { $0.id == id }) }
        let collide = selZone.map { Plan2DView.collides($0, in: floor) } ?? false
        return Canvas { ctx, size in
            func P(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: origin.x + x * fit, y: origin.y + y * fit) }
            let dim = floor.dimensions
            let floorRect = CGRect(x: origin.x, y: origin.y, width: dim.width * fit, height: dim.height * fit)
            ctx.fill(Path(roundedRect: floorRect, cornerRadius: 10),
                     with: .linearGradient(Gradient(colors: dark ? [Color(red: 0.13, green: 0.14, blue: 0.19), Color(red: 0.08, green: 0.09, blue: 0.13)] : [Color(red: 0.97, green: 0.975, blue: 0.99), Color(red: 0.90, green: 0.92, blue: 0.96)]),
                                           startPoint: floorRect.origin, endPoint: CGPoint(x: floorRect.maxX, y: floorRect.maxY)))
            // Grille
            if showGrid && gridSize * Double(fit) >= 4 {
                var minor = Path(), major = Path()
                var i = 0.0
                while i <= dim.width {
                    let isMajor = Int((i / gridSize).rounded()) % 5 == 0
                    var l = Path(); l.move(to: P(i, 0)); l.addLine(to: P(i, dim.height))
                    if isMajor { major.addPath(l) } else { minor.addPath(l) }
                    i += gridSize
                }
                i = 0
                while i <= dim.height {
                    let isMajor = Int((i / gridSize).rounded()) % 5 == 0
                    var l = Path(); l.move(to: P(0, i)); l.addLine(to: P(dim.width, i))
                    if isMajor { major.addPath(l) } else { minor.addPath(l) }
                    i += gridSize
                }
                ctx.stroke(minor, with: .color(Color.primary.opacity(0.05)), lineWidth: 0.5)
                ctx.stroke(major, with: .color(Color.primary.opacity(0.11)), lineWidth: 0.7)
            }
            let ordered = floor.zones.sorted { a, b in
                func w(_ z: Zone) -> Int { z.type == "room" ? 0 : z.type == "wall" ? 1 : z.isRack ? 3 : 2 }
                return w(a) < w(b)
            }
            let pulse = 0.5 + 0.5 * sin(phase * 4)
            for z in ordered {
                let rect = CGRect(x: origin.x + z.x * fit, y: origin.y + z.y * fit, width: z.w * fit, height: z.h * fit)
                var c = ctx
                if z.rot != 0 { c.translateBy(x: rect.midX, y: rect.midY); c.rotate(by: .degrees(z.rot)); c.translateBy(x: -rect.midX, y: -rect.midY) }
                let isHL = hl == z.id
                let isSel = editSel == z.id

                if z.type == "room" {
                    c.stroke(Path(roundedRect: rect, cornerRadius: 4), with: .color(Color(red: 0.62, green: 0.66, blue: 0.76)), lineWidth: max(2.5, 4 * fit))
                    c.stroke(Path(roundedRect: rect.insetBy(dx: max(1.5, 2.5 * fit), dy: max(1.5, 2.5 * fit)), cornerRadius: 3), with: .color(.black.opacity(0.35)), lineWidth: 1)
                    continue
                }
                let base = Theme.color(for: z.type)
                var fill = base
                if z.isRack, let k = counts[z.id] { fill = Theme.rackColor(todo: k.todo, done: k.done, low: k.low) }
                let path = Path(roundedRect: rect, cornerRadius: z.isRack ? 2.5 : 1.5)

                if z.isRack || z.type == "bench" || z.type == "cabinet" || z.type == "cart" || z.type == "pallet" {
                    c.fill(Path(roundedRect: rect.offsetBy(dx: 1.5, dy: 2.5), cornerRadius: 3), with: .color(.black.opacity(0.35)))
                }
                switch z.type {
                case "window":
                    c.fill(path, with: .color(Color(red: 0.55, green: 0.80, blue: 0.95).opacity(0.85)))
                    var m = Path()
                    if rect.width >= rect.height { m.move(to: CGPoint(x: rect.minX, y: rect.midY)); m.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)) }
                    else { m.move(to: CGPoint(x: rect.midX, y: rect.minY)); m.addLine(to: CGPoint(x: rect.midX, y: rect.maxY)) }
                    c.stroke(m, with: .color(.white.opacity(0.8)), lineWidth: 1)
                case "door", "dockdoor":
                    c.fill(path, with: .color(base.opacity(0.95)))
                    var arc = Path()
                    if rect.width >= rect.height {
                        arc.addArc(center: CGPoint(x: rect.minX, y: rect.midY), radius: rect.width, startAngle: .degrees(0), endAngle: .degrees(-90), clockwise: true)
                    } else {
                        arc.addArc(center: CGPoint(x: rect.midX, y: rect.minY), radius: rect.height, startAngle: .degrees(90), endAngle: .degrees(0), clockwise: true)
                    }
                    c.stroke(arc, with: .color(Color.primary.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                case "stairs":
                    c.fill(path, with: .color(base.opacity(0.9)))
                    let n = 8
                    var st = Path()
                    for i in 1..<n {
                        if rect.height >= rect.width { let y = rect.minY + rect.height * CGFloat(i) / CGFloat(n); st.move(to: CGPoint(x: rect.minX, y: y)); st.addLine(to: CGPoint(x: rect.maxX, y: y)) }
                        else { let x = rect.minX + rect.width * CGFloat(i) / CGFloat(n); st.move(to: CGPoint(x: x, y: rect.minY)); st.addLine(to: CGPoint(x: x, y: rect.maxY)) }
                    }
                    c.stroke(st, with: .color(Color.primary.opacity(0.4)), lineWidth: 0.7)
                case "lift":
                    c.fill(path, with: .color(base.opacity(0.9)))
                    var x = Path(); x.move(to: CGPoint(x: rect.minX, y: rect.minY)); x.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
                    x.move(to: CGPoint(x: rect.maxX, y: rect.minY)); x.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
                    c.stroke(x, with: .color(Color.primary.opacity(0.4)), lineWidth: 0.8)
                case "wall":
                    c.fill(path, with: .color(Color(red: 0.62, green: 0.66, blue: 0.76)))
                default:
                    c.fill(path, with: .linearGradient(Gradient(colors: [fill.opacity(0.95), fill.opacity(0.7)]), startPoint: CGPoint(x: rect.minX, y: rect.minY), endPoint: CGPoint(x: rect.maxX, y: rect.maxY)))
                }
                let strokeColor: Color = isSel ? (collide ? .red : Theme.accent) : (isHL ? Theme.highlight : Color.primary.opacity(0.22))
                c.stroke(path, with: .color(isHL ? Theme.highlight.opacity(0.5 + 0.5 * pulse) : strokeColor), style: StrokeStyle(lineWidth: isSel ? 2.2 : (isHL ? 3 : 0.7), dash: isSel ? [5, 3] : []))

                if z.isRack, rect.width > 12 {
                    let n = max(1, z.levels.count)
                    if n > 1 && rect.height > 30 {
                        for i in 1..<n {
                            let yy = rect.minY + rect.height * CGFloat(i) / CGFloat(n)
                            var l = Path(); l.move(to: CGPoint(x: rect.minX + 1, y: yy)); l.addLine(to: CGPoint(x: rect.maxX - 1, y: yy))
                            c.stroke(l, with: .color(Color.primary.opacity(0.16)), lineWidth: 0.5)
                        }
                    }
                    if isHL, let lid = hlLevel, let idx = z.levels.firstIndex(where: { $0.id == lid }), rect.height > 14 {
                        let bh = rect.height / CGFloat(n)
                        let band = CGRect(x: rect.minX, y: rect.maxY - CGFloat(idx + 1) * bh, width: rect.width, height: bh)
                        c.fill(Path(band), with: .color(Theme.highlight.opacity(0.55 + 0.4 * pulse)))
                        c.stroke(Path(band.insetBy(dx: 0.5, dy: 0.5)), with: .color(.white), lineWidth: 1.5)
                        let lt = String(z.levels[idx].label.suffix(max(1, z.levels[idx].label.count - z.id.count)))
                        c.draw(Text(lt).font(.system(size: max(8, min(14, bh * 0.8)), weight: .heavy)).foregroundStyle(.black), at: CGPoint(x: band.midX, y: band.midY))
                    }
                    if showLabels {
                        c.draw(Text(z.label).font(.system(size: max(7, min(13, rect.width * 0.34)), weight: .bold)).foregroundStyle(.white), at: CGPoint(x: rect.midX, y: rect.midY))
                    }
                    if showBadges, let k = counts[z.id], k.todo > 0 {
                        let r = max(5, 7 * fit)
                        let b = CGRect(x: rect.maxX - r, y: rect.minY - r * 0.4, width: r * 1.6, height: r * 1.6)
                        c.fill(Path(ellipseIn: b), with: .color(Theme.accent))
                        c.stroke(Path(ellipseIn: b), with: .color(.white.opacity(0.7)), lineWidth: 0.8)
                        c.draw(Text("\(k.todo)").font(.system(size: max(6, r)).bold()).foregroundStyle(.white), at: CGPoint(x: b.midX, y: b.midY))
                    }
                } else if !z.isRack && z.type != "wall" && z.type != "window" && showLabels && rect.width > 22 && rect.height > 10 {
                    c.draw(Text(z.label).font(.system(size: 8, weight: .semibold)).foregroundStyle(.white.opacity(0.9)), at: CGPoint(x: rect.midX, y: rect.midY))
                }
            }

            // Repères d'alignement
            if let gx = gx { var l = Path(); l.move(to: P(gx, 0)); l.addLine(to: P(gx, dim.height)); ctx.stroke(l, with: .color(Color(red: 1, green: 0.3, blue: 0.75)), style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
            if let gy = gy { var l = Path(); l.move(to: P(0, gy)); l.addLine(to: P(dim.width, gy)); ctx.stroke(l, with: .color(Color(red: 1, green: 0.3, blue: 0.75)), style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }

            // Poignée + cotes de l'élément sélectionné
            if let z = selZone {
                let br = P(z.x + z.w, z.y + z.h)
                let hr = CGRect(x: br.x - 8, y: br.y - 8, width: 16, height: 16)
                ctx.fill(Path(ellipseIn: hr), with: .color(.white))
                ctx.stroke(Path(ellipseIn: hr), with: .color(collide ? .red : Theme.accent), lineWidth: 3)
                let dims = "\(String(format: "%g", settings.metres(z.w))) × \(String(format: "%g", settings.metres(z.h))) m"
                let tp = CGPoint(x: origin.x + (z.x + z.w / 2) * fit, y: origin.y + (z.y + z.h) * fit + 14)
                ctx.draw(Text(dims).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white), at: tp)
            }

            // Point de départ choisi
            if let sp = startPt {
                let c0 = P(Double(sp.x), Double(sp.y))
                ctx.fill(Path(ellipseIn: CGRect(x: c0.x - 9, y: c0.y - 9, width: 18, height: 18)), with: .color(Theme.accent))
                ctx.stroke(Path(ellipseIn: CGRect(x: c0.x - 9, y: c0.y - 9, width: 18, height: 18)), with: .color(.white), lineWidth: 2.5)
                ctx.draw(Text("Départ").font(.system(size: 9, weight: .bold)).foregroundStyle(.white), at: CGPoint(x: c0.x, y: c0.y - 18))
            }
            // Itinéraire animé
            for leg in legs where leg.points.count > 1 {
                var p = Path()
                p.move(to: P(leg.points[0].x, leg.points[0].y))
                for pt in leg.points.dropFirst() { p.addLine(to: P(pt.x, pt.y)) }
                ctx.stroke(p, with: .color(Theme.route.opacity(0.22)), style: StrokeStyle(lineWidth: max(7, 9 * fit), lineCap: .round, lineJoin: .round))
                ctx.stroke(p, with: .color(Theme.route), style: StrokeStyle(lineWidth: max(2.5, 3.5 * fit), lineCap: .round, lineJoin: .round, dash: [9, 6], dashPhase: CGFloat(-phase * 30)))
                // chevrons de direction
                for i in 1..<leg.points.count {
                    let a = leg.points[i - 1], b = leg.points[i]
                    let len = hypot(Double(b.x - a.x), Double(b.y - a.y))
                    if len < 14 { continue }
                    let ang = atan2(Double(b.y - a.y), Double(b.x - a.x))
                    let mid = P(Double(a.x + b.x) / 2, Double(a.y + b.y) / 2)
                    var ch = Path()
                    let s = max(4, 5 * fit)
                    ch.move(to: CGPoint(x: mid.x - s * cos(ang - 0.6), y: mid.y - s * sin(ang - 0.6)))
                    ch.addLine(to: mid)
                    ch.addLine(to: CGPoint(x: mid.x - s * cos(ang + 0.6), y: mid.y - s * sin(ang + 0.6)))
                    ctx.stroke(ch, with: .color(.white), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
                if let a = activeSeg, a.0 == leg.id, a.1 + 1 < leg.points.count {
                    var seg = Path()
                    seg.move(to: P(leg.points[a.1].x, leg.points[a.1].y)); seg.addLine(to: P(leg.points[a.1 + 1].x, leg.points[a.1 + 1].y))
                    ctx.stroke(seg, with: .color(.white.opacity(0.9)), style: StrokeStyle(lineWidth: max(4, 5.5 * fit), lineCap: .round))
                    ctx.stroke(seg, with: .color(Theme.route), style: StrokeStyle(lineWidth: max(2.5, 3.5 * fit), lineCap: .round))
                }
                let s0 = P(leg.points[0].x, leg.points[0].y), e0 = P(leg.points[leg.points.count - 1].x, leg.points[leg.points.count - 1].y)
                ctx.fill(Path(ellipseIn: CGRect(x: s0.x - 7, y: s0.y - 7, width: 14, height: 14)), with: .color(.white))
                ctx.stroke(Path(ellipseIn: CGRect(x: s0.x - 7, y: s0.y - 7, width: 14, height: 14)), with: .color(Theme.route), lineWidth: 3.5)
                let ring = 9 + 7 * pulse
                ctx.stroke(Path(ellipseIn: CGRect(x: e0.x - ring, y: e0.y - ring, width: ring * 2, height: ring * 2)), with: .color(Theme.highlight.opacity(0.7 - 0.5 * pulse)), lineWidth: 2)
                ctx.fill(Path(ellipseIn: CGRect(x: e0.x - 7, y: e0.y - 7, width: 14, height: 14)), with: .color(Theme.highlight))
                ctx.stroke(Path(ellipseIn: CGRect(x: e0.x - 7, y: e0.y - 7, width: 14, height: 14)), with: .color(.white), lineWidth: 2)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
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
                    Section {
                        Button { startHere(z, found.floor) } label: { Label("Partir d'ici", systemImage: "figure.stand") }
                        if nav.startOverride != nil { Button { nav.startOverride = nil } label: { Label("Revenir à l'entrée comme départ", systemImage: "arrow.uturn.backward") } }
                    }
                    if z.isRack {
                        Section {
                            Button { route(z, found.floor) } label: { Label("Itinéraire jusqu'ici", systemImage: "arrow.triangle.turn.up.right.diamond") }
                            Button { nav.show(zone: z, on: .plan3D, store: store, floorId: found.floor.id); dismiss() } label: { Label("Voir en 3D", systemImage: "cube") }
                            NavigationLink { RackDetailView(zoneId: z.id) } label: { Label("Gérer le contenu", systemImage: "square.grid.3x3") }
                        }
                        Section("Contenu (\(store.items(inRack: z.id).count))") {
                            ForEach(store.items(inRack: z.id)) { it in
                                Button {
                                    if let m = store.match(it.loc) {
                                        nav.route(to: m, label: "\(it.loc) · \(it.designation)", store: store); dismiss()
                                    }
                                } label: {
                                    HStack { Text(it.designation).strikethrough(it.done).foregroundStyle(.primary); Spacer(); Text(it.loc).font(.caption.monospaced()).foregroundStyle(Theme.highlight) }
                                }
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
        nav.route(to: ZoneMatch(zone: z, floor: f, level: nil), label: z.label, store: store, tab: .plan2D)
        dismiss()
    }
    private func startHere(_ z: Zone, _ f: Floor) {
        nav.startOverride = RoutePosition(floorId: f.id, point: z.center)
        Haptics.success(); dismiss()
    }
}
