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
                                                                .padding(.horizontal, 16).padding(.vertical, 8)
                                .foregroundStyle(on ? Color.white : Color.secondary)
                                .background(on ? Theme.accent : Color.primary.opacity(0.08), in: Capsule())
                        }.buttonStyle(.plain)
                    }
                }.padding(.horizontal, Theme.margin)
            }
        }
    }
}

enum DragMode { case none, pan, move, resize, resizeTL, resizeTR, resizeBL }

struct Plan2DView: View {
    var openAR: () -> Void = {}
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
    @State private var editTab = 0
    @State private var tidyInfo: String?
    @State private var pendingKind: FurnitureKind?
    @State private var showWallPicker = false
    @State private var dragMode: DragMode = .none
    @State private var dragDecided = false
    @State private var dragOrigin = CGPoint.zero
    @State private var dragZone: Zone?
    @State private var guideX: Double?
    @State private var guideY: Double?
    @State private var lastSnap = CGPoint(x: -1, y: -1)
    @State private var hostWallId: String?          // mur qui accueille l'ouverture en cours de déplacement
    @State private var dragHosted: [Zone] = []      // ouvertures qui suivent le mur déplacé
    @State private var editingZone: QRItem?
    @State private var showFloors = false
    @State private var showSettings = false
    @State private var showRoom = false
    @State private var arNeedsRoute = false
    @State private var roomSizeId: String?
    @AppStorage("planShowDims") private var showDims = true
    @Environment(\.verticalSizeClass) private var vSize
    private var land: Bool { vSize == .compact }
    @Environment(\.colorScheme) private var scheme

    private static let addable: [(String, String, Double, Double)] = [
        ("rack", "Rack", 6, 18), ("wall", "Mur", 80, 8), ("door", "Porte", 24, 8), ("stairs", "Escalier", 32, 44),
        ("lift", "Monte-charge", 30, 30), ("bench", "Établi", 40, 20), ("window", "Fenêtre", 40, 8), ("dockdoor", "Porte de quai", 60, 8),
        ("cabinet", "Armoire", 20, 14), ("pallet", "Palette", 24, 16), ("cart", "Chariot", 24, 36)]

    var body: some View {
        Group {
            GeometryReader { geo in
                if let floor = store.activeFloor {
                    let vp = viewport(floor, geo)
                    ZStack {
                        mapArea(floor, vp).ignoresSafeArea()
                        hud(floor, vp)
                            .onReceive(Timer.publish(every: 6, on: .main, in: .common).autoconnect()) { _ in
                                guard !capDone else { return }; capDone = true
                                let k = ProcessInfo.processInfo.environment["CAP_2D"]
                                if k == "focus", let f = store.activeFloor, let z = target(in: f) { focus(on: z, vp) }
                                if k == "zoom" { setScale(1.96, vp) }
                                if k == "edit" { editMode = true; editSelected = "A02" }
                                if k == "ar" || k == "arclose" { openAR() }
                            }
                    }
                } else {
                    ContentUnavailableView("Aucun plan", systemImage: "map", description: Text("Importez votre sauvegarde Metifab ou chargez l'exemple dans les Réglages."))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .navigationTitle(editMode ? "Édition du plan" : "Plan 2D")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { editMode.toggle(); editSelected = nil; Haptics.tap() } label: { Label(editMode ? "Terminer l'édition" : "Éditer le plan", systemImage: editMode ? "checkmark" : "pencil.and.ruler") }
                        Button { roomSizeId = nil; showRoom = true } label: { Label("Taille de la pièce", systemImage: "ruler") }
                        Button { showFloors = true } label: { Label("Gérer les étages", systemImage: "square.3.layers.3d") }
                        Button { settings.showGrid.toggle() } label: { Label(settings.showGrid ? "Masquer la grille" : "Afficher la grille", systemImage: "grid") }
                        Button { showSettings = true } label: { Label("Réglages", systemImage: "gearshape") }
                        Button { resetView() } label: { Label("Plan entier", systemImage: "arrow.up.left.and.down.right.magnifyingglass") }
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
            .alert("Aucun itinéraire", isPresented: $arNeedsRoute) { Button("OK", role: .cancel) {} } message: { Text("Lancez d'abord un itinéraire vers une pièce ou un rack : la réalité augmentée affichera son tracé.") }
            .sheet(isPresented: $showRoom) { if let f = store.activeFloor { RoomSizeSheet(floorId: f.id, roomId: roomSizeId).presentationDetents([.medium, .large]) } }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(item: $editingZone) { e in
                if let f = store.zone(e.text) {
                    if f.zone.isStorage { RackEditor(rack: f.zone, floorId: f.floor.id) } else { ZoneEditor(zoneId: e.text) }
                }
            }
        }
    }

    private static let passThrough: Set<String> = ["room", "door", "doubledoor", "window", "dockdoor", "stairs", "floorzone"]
    static func collides(_ z: Zone, in floor: Floor) -> Bool {
        if passThrough.contains(z.type) { return false }
        for o in floor.zones where o.id != z.id && !passThrough.contains(o.type) {
            if Snap.overlaps(z, o) { return true }
        }
        return false
    }

    private func resetView() { withAnimation(.spring) { scale = 1; lastScale = 1; offset = .zero; lastOffset = .zero } }

    // MARK: Plein écran et commandes flottantes
    /// Mêmes bandes que la 3D, plus la rangée de zoom (portrait) ou les outils d'édition.
    private func viewport(_ floor: Floor, _ geo: GeometryProxy) -> PlanViewport {
        let safe = geo.safeAreaInsets
        let hud = PlanHUD.insets(safe: safe, landscape: land, barHeight: nav.barHeight)
        let floorsShown = land && store.floors.count > 1          // paysage : les étages gardent leur place, sans couvrir le plan
        let edges = EdgeInsets(top: hud.top + (land ? 8 : 0) + (floorsShown && editMode ? 46 : 0), leading: safe.leading + (floorsShown && !editMode ? 206 : 12),
                               bottom: land ? (editMode ? safe.bottom + 12 : hud.bottom) : hud.bottom + (editMode ? 150 : 52),
                               trailing: safe.trailing + (land ? (editMode ? 346 : 72) : 12))
        let full = CGSize(width: geo.size.width + safe.leading + safe.trailing, height: geo.size.height + safe.top + safe.bottom)
        return PlanViewport(size: full, insets: edges, plan: floor.dimensions)
    }

    private func target(in floor: Floor) -> Zone? { floor.zones.first { $0.id == nav.highlightZoneId } }

    private func hud(_ floor: Floor, _ vp: PlanViewport) -> some View {
        ZStack {
            if !editMode {
                HStack(alignment: .top, spacing: 10) {
                    ControlCluster { ClusterButton(icon: "arkit", label: "Réalité augmentée", tint: Theme.accent) { startAR(floor) } }
                    if land { ControlCluster { zoomButtons(floor, vp) { ClusterDivider() } } }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(14)
            }
            if land {
                FloorPicker().frame(maxWidth: editMode ? 340 : 200).padding(.top, 10).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                scaleBar(fit: vp.fit).allowsHitTesting(false).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                if editMode { editBar.frame(width: 340).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing).padding(.top, 8) }
                else { FloatingGuide { EmptyView() }.frame(maxHeight: .infinity, alignment: .bottom) }
            } else {
                VStack(spacing: 8) {
                    HStack(alignment: .bottom) {
                        scaleBar(fit: vp.fit).allowsHitTesting(false)
                        Spacer(minLength: 0)
                        HStack(spacing: 0) { zoomButtons(floor, vp) { Divider().frame(height: 20) } }.glass(22)
                    }
                    .padding(.horizontal, 12)
                    if editMode { editBar.padding(.bottom, nav.barHeight + 8) }
                    else {
                        if nav.legs.count > 1 { legLinks }
                        FloatingGuide { legend }
                    }
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
            }
        }
        .animation(.snappy(duration: 0.3), value: editMode)
    }

    /// Zoom, plan entier et cible : les mêmes boutons en rangée (portrait) ou en colonne (paysage).
    @ViewBuilder private func zoomButtons<D: View>(_ floor: Floor, _ vp: PlanViewport, @ViewBuilder divider: () -> D) -> some View {
        ClusterButton(icon: "minus", label: "Zoom arrière") { setScale(scale / 1.4, vp) }
        divider()
        ClusterButton(icon: "plus", label: "Zoom avant") { setScale(scale * 1.4, vp) }
        divider()
        ClusterButton(icon: "arrow.up.left.and.arrow.down.right", label: "Plan entier") { resetView() }
        if let z = target(in: floor) {
            divider()
            ClusterButton(icon: "scope", label: "Cadrer la cible", tint: Theme.highlight) { focus(on: z, vp) }
        }
    }

    private func startAR(_ floor: Floor) {
        if nav.legs.contains(where: { $0.floorId == floor.id }) { openAR() } else { arNeedsRoute = true }
    }

    /// Zoom sur le rack visé, au milieu de la zone libre.
    private func focus(on z: Zone, _ vp: PlanViewport) {
        let s = min(4, max(1.5, min(vp.free.width, vp.free.height) * 0.3 / (CGFloat(max(z.w, z.h)) * vp.fit)))
        withAnimation(.spring) { scale = s; lastScale = s; offset = vp.offset(centering: z.center, scale: s); lastOffset = offset }
    }

    // MARK: Carte
    private func mapArea(_ floor: Floor, _ vp: PlanViewport) -> some View {
        let fit = vp.fit, origin = vp.origin, c = vp.center
        let animating = settings.animateRoute && (!nav.legs.isEmpty || nav.highlightZoneId != nil)

        return ZStack {
            ZoomPan(scale: scale, offset: offset) { s, o in
                TimelineView(.animation(minimumInterval: nil, paused: !animating)) { tl in
                    planCanvas(floor: floor, fit: fit, origin: origin, center: c, scale: s, offset: o, phase: tl.date.timeIntervalSinceReferenceDate)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)      // = vp.size, bord à bord
        .background(Theme.floor.opacity(0.55))
        .contentShape(Rectangle())
        .gesture(
            SimultaneousGesture(
                MagnifyGesture().onChanged { scale = min(8, max(0.6, lastScale * $0.magnification)) }.onEnded { _ in lastScale = scale },
                DragGesture(minimumDistance: editMode ? 0 : 8)
                    .onChanged { v in dragChanged(v, floor: floor, fit: fit, origin: origin, c: c) }
                    .onEnded { _ in lastOffset = offset; dragMode = .none; dragDecided = false; dragZone = nil; guideX = nil; guideY = nil; hostWallId = nil; dragHosted = [] }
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

    /// Zoom des boutons : le milieu de la zone libre reste fixe.
    private func setScale(_ s: CGFloat, _ vp: PlanViewport) {
        let n = min(8, max(0.6, s)), k = 1 - n / scale
        withAnimation(.spring(response: 0.3)) {
            offset = CGSize(width: offset.width + (vp.focus.x - vp.center.x - offset.width) * k, height: offset.height + (vp.focus.y - vp.center.y - offset.height) * k)
            scale = n; lastScale = n; lastOffset = offset
        }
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
        let order: [String: Int] = ["room": 0, "wall": 1, "door": 2, "doubledoor": 2, "stairs": 2, "lift": 2, "rack": 3]
        if let id = floor.zones.filter({ $0.type != "room" && x >= $0.x - 2 && x <= $0.x + $0.w + 2 && y >= $0.y - 2 && y <= $0.y + $0.h + 2 })
            .sorted(by: { (order[$0.type] ?? 2) > (order[$1.type] ?? 2) }).first?.id { return id }
        guard editMode else { return nil }
        // Pièce : se saisit par son pourtour (bande de 40 cm), pas par son intérieur.
        let band = 4.0
        return floor.zones.first { r in
            r.type == "room" && x >= r.x - band && x <= r.x + r.w + band && y >= r.y - band && y <= r.y + r.h + band
                && !(x > r.x + band && x < r.x + r.w - band && y > r.y + band && y < r.y + r.h - band)
        }?.id
    }

    // MARK: Glisser (déplacer / redimensionner / panoramique)
    private func dragChanged(_ v: DragGesture.Value, floor: Floor, fit: CGFloat, origin: CGPoint, c: CGPoint) {
        if editMode && !dragDecided {
            dragDecided = true
            if let id = editSelected, let z = floor.zones.first(where: { $0.id == id }), !z.locked {
                let corners: [(DragMode, CGPoint)] = [(.resize, CGPoint(x: z.x + z.w, y: z.y + z.h)), (.resizeTL, CGPoint(x: z.x, y: z.y)),
                                                      (.resizeTR, CGPoint(x: z.x + z.w, y: z.y)), (.resizeBL, CGPoint(x: z.x, y: z.y + z.h))]
                for (m, pt) in corners {
                    let h = toScreen(pt, fit: fit, origin: origin, c: c)
                    if hypot(h.x - v.startLocation.x, h.y - v.startLocation.y) < 26 {
                        dragMode = m; dragZone = z; store.checkpoint(); Haptics.tap()
                        dragHosted = []
                        if z.type == "room" {
                            for w in Openings.walls(in: floor) where w.id.hasPrefix(z.id + ":") {
                                for o in Openings.hosted(by: w, in: floor) where !dragHosted.contains(where: { $0.id == o.id }) { dragHosted.append(o) }
                            }
                        }
                        return
                    }
                }
            }
            let sp = toPlan(v.startLocation, fit: fit, origin: origin, c: c)
            if let id = hit(floor: floor, x: sp.x, y: sp.y), let z = floor.zones.first(where: { $0.id == id }), z.locked {
                editSelected = id; dragMode = .pan; Haptics.tick()      // élément verrouillé : sélection sans déplacement
            } else if let id = hit(floor: floor, x: sp.x, y: sp.y), let z = floor.zones.first(where: { $0.id == id }) {
                dragMode = .move; editSelected = id; dragZone = z; dragOrigin = CGPoint(x: z.x, y: z.y); store.checkpoint(); Haptics.tap()
                dragHosted = []
                if z.type == "room" {                  // la pièce emmène son contenu et ses ouvertures
                    let rr = CGRect(x: z.x - 1, y: z.y - 1, width: z.w + 2, height: z.h + 2)
                    dragHosted = floor.zones.filter { $0.id != z.id && $0.type != "room" && rr.contains($0.center) }
                    for w in Openings.walls(in: floor) where w.id.hasPrefix(z.id + ":") {
                        for o in Openings.hosted(by: w, in: floor) where !dragHosted.contains(where: { $0.id == o.id }) { dragHosted.append(o) }
                    }
                }
                if z.type == "wall", z.rot == 0 {      // les portes et fenêtres du mur le suivent
                    dragHosted = Openings.hosted(by: WallSeg(id: z.id, rect: CGRect(x: z.x, y: z.y, width: z.w, height: z.h)), in: floor)
                }
            } else { dragMode = .pan; editSelected = nil }
        } else if !editMode && dragMode == .none { dragMode = .pan }

        let k = scale * fit
        switch dragMode {
        case .move:
            guard let z0 = dragZone, var z = floor.zones.first(where: { $0.id == z0.id }) else { return }
            let px = Double(dragOrigin.x) + Double(v.translation.width / k)
            let py = Double(dragOrigin.y) + Double(v.translation.height / k)
            if Openings.isOpening(z0) {
                // Porte / fenêtre : s'accroche au mur le plus proche, adopte son épaisseur, coulisse le long du mur.
                let centre = CGPoint(x: px + z0.w / 2, y: py + z0.h / 2)
                let walls = Openings.walls(in: floor)
                if let w = Openings.nearest(to: centre, in: walls, maxDist: Double(34 / k) + (z0.type == "lift" ? max(z0.w, z0.h) / 2 : 0)) {
                    let step = settings.snapEnabled ? settings.gridSize / 2 : nil
                    z = Openings.attach(z0, to: w, centerAlong: Openings.along(centre, w), step: step, others: floor.zones, in: floor)
                    if hostWallId != w.id { hostWallId = w.id; Haptics.success() }
                    guideX = nil; guideY = nil
                    let np = CGPoint(x: z.x, y: z.y)
                    if np != lastSnap { lastSnap = np; Haptics.tick() }
                } else {
                    hostWallId = nil
                    z.x = px; z.y = py
                }
                store.updateZone(z, floorId: floor.id)
                return
            }
            let r = Snap.move(z0, toX: px, y: py, others: floor.zones, settings: settings, threshold: Double(7 / k))
            z.x = r.x; z.y = r.y
            if z.isRack { z = Snap.separate(z, others: floor.zones) }
            guideX = r.guideX; guideY = r.guideY
            if CGPoint(x: r.x, y: r.y) != lastSnap { lastSnap = CGPoint(x: r.x, y: r.y); Haptics.tick() }
            store.updateZone(z, floorId: floor.id)
            for h in dragHosted {                       // les ouvertures accompagnent le mur
                var hz = h
                hz.x += r.x - z0.x; hz.y += r.y - z0.y
                store.updateZone(hz, floorId: floor.id)
            }
        case .resize:
            guard let z0 = dragZone, var z = floor.zones.first(where: { $0.id == z0.id }) else { return }
            let pr = z0.x + z0.w + Double(v.translation.width / k)
            let pb = z0.y + z0.h + Double(v.translation.height / k)
            let r = Snap.resize(z0, toRight: pr, bottom: pb, others: floor.zones, settings: settings, threshold: Double(7 / k))
            z.w = r.x; z.h = r.y
            guideX = r.guideX; guideY = r.guideY
            if CGPoint(x: r.x, y: r.y) != lastSnap { lastSnap = CGPoint(x: r.x, y: r.y); Haptics.tick() }
            store.updateZone(z, floorId: floor.id)
            reflowOpenings(old: z0, new: z, floorId: floor.id)
            syncRacks(from: z, floorId: floor.id)
        case .resizeTL, .resizeTR, .resizeBL:
            guard let z0 = dragZone, var z = floor.zones.first(where: { $0.id == z0.id }) else { return }
            let dx = Double(v.translation.width / k), dy = Double(v.translation.height / k)
            let g = settings.snapEnabled ? settings.gridSize : 1
            var left = z0.x, top = z0.y, right = z0.x + z0.w, bottom = z0.y + z0.h
            if dragMode == .resizeTL || dragMode == .resizeBL { left = min(Snap.grid(z0.x + dx, g), right - 6) }
            if dragMode == .resizeTL || dragMode == .resizeTR { top = min(Snap.grid(z0.y + dy, g), bottom - 6) }
            if dragMode == .resizeTR { right = max(Snap.grid(right + dx, g), left + 6) }
            if dragMode == .resizeBL { bottom = max(Snap.grid(bottom + dy, g), top + 6) }
            let np = CGPoint(x: left, y: top)
            z.x = left; z.y = top; z.w = right - left; z.h = bottom - top
            if np != lastSnap { lastSnap = np; Haptics.tick() }
            store.updateZone(z, floorId: floor.id)
            reflowOpenings(old: z0, new: z, floorId: floor.id)
            syncRacks(from: z, floorId: floor.id)
        default:
            offset = CGSize(width: lastOffset.width + v.translation.width, height: lastOffset.height + v.translation.height)
        }
    }

    // MARK: Barre d'édition
    private var editBar: some View {
        VStack(spacing: 6) {
            // Rangée 1 : outils globaux
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    Menu {
                        Button { addRoom() } label: { Label("Nouvelle pièce", systemImage: "square.dashed") }
                        ForEach(Furniture.categories, id: \.self) { cat in
                            Section(cat) {
                                ForEach(Furniture.kinds(in: cat)) { k in
                                    Button { requestAdd(k) } label: { Label(k.name, systemImage: k.icon) }
                                }
                            }
                        }
                    } label: {
                        Label("Ajouter", systemImage: "plus").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 14).frame(height: 38)
                            .background(Theme.accent, in: Capsule())
                    }
                    pill {
                        barButton("arrow.uturn.backward", enabled: store.canUndo) { store.undo() }
                        barButton("arrow.uturn.forward", enabled: store.canRedo) { store.redo() }
                    }
                    pill {
                        toolToggle("magnet.fill", "magnet", "Aimant", on: settings.snapEnabled) { settings.snapEnabled.toggle() }
                        toolToggle("rectangle.connected.to.line.below", "rectangle.connected.to.line.below", "Objets", on: settings.snapToObjects) { settings.snapToObjects.toggle() }
                        toolToggle("ruler.fill", "ruler", "Cotes", on: showDims) { showDims.toggle() }
                        toolToggle("grid", "grid", "Grille", on: settings.showGrid) { settings.showGrid.toggle() }
                    }
                    Menu {
                        ForEach([1.0, 2.0, 5.0, 10.0, 20.0], id: \.self) { g in
                            Button { settings.gridSize = g; settings.showGrid = true } label: {
                                Label("\(Int(g)) u · \(Int((g * settings.unitCm).rounded())) cm", systemImage: settings.gridSize == g ? "checkmark" : "square.grid.3x3")
                            }
                        }
                    } label: {
                        Text("\(Int((settings.gridSize * settings.unitCm).rounded())) cm").font(.footnote.weight(.semibold)).monospacedDigit()
                            .padding(.horizontal, 12).frame(height: 38).background(Color.primary.opacity(0.08), in: Capsule())
                    }
                    Menu {
                        Button { tidyRacks() } label: { Label("Uniformiser et aligner les racks", systemImage: "rectangle.split.3x3") }
                        Button { RackLayout.applyRealSize(store: store, settings: settings) } label: { Label("Racks 1800 × 600 mm (tous les étages)", systemImage: "ruler") }
                        Button { uniformRackSize(nil) } label: { Label("Même dimension pour tous les racks", systemImage: "square.on.square") }
                        Button { snapAllToGrid() } label: { Label("Aligner tout sur la grille", systemImage: "square.grid.3x3") }
                        Button { setLock(types: ["room", "wall"], true) } label: { Label("Verrouiller murs et pièce", systemImage: "lock") }
                        Button { setLock(types: nil, true) } label: { Label("Tout verrouiller", systemImage: "lock.fill") }
                        Button { setLock(types: nil, false) } label: { Label("Tout déverrouiller", systemImage: "lock.open") }
                    } label: {
                        Image(systemName: "wand.and.stars").font(.system(size: 16, weight: .semibold)).frame(width: 38, height: 38)
                            .background(Color.primary.opacity(0.08), in: Circle())
                    }
                }
                .padding(.horizontal, 12)
            }

            if let id = editSelected, let f = store.zone(id) {
                let z = f.zone
                // Fiche de l'élément sélectionné
                HStack(spacing: 10) {
                    Image(systemName: Furniture.kind(z.type)?.icon ?? (z.isRack ? "books.vertical.fill" : "square.dashed"))
                        .font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.accent)
                        .frame(width: 32, height: 32).background(Theme.accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(z.label).font(.subheadline.weight(.semibold)).lineLimit(1)
                            if z.locked { Image(systemName: "lock.fill").font(.caption2).foregroundStyle(Theme.warn) }
                        }
                        Text(String(format: "%@ · %.2f × %.2f m", (Furniture.kind(z.type)?.name ?? (z.isRack ? "Rack" : z.type.capitalized)), settings.metres(z.w), settings.metres(z.h)).replacingOccurrences(of: ".", with: ","))
                            .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Spacer(minLength: 4)
                    Button { editingZone = QRItem(text: id) } label: {
                        Label("Détails", systemImage: "slider.horizontal.3").font(.footnote.weight(.semibold))
                            .padding(.horizontal, 12).frame(height: 34).background(Color.primary.opacity(0.08), in: Capsule())
                    }
                    Button { editSelected = nil } label: {
                        Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(width: 34, height: 34).background(Color.primary.opacity(0.08), in: Circle())
                    }
                }
                .padding(.horizontal, 12)

                // Actions : une seule rangée défilante, groupées par fonction (icônes seules pour gagner de la place)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        if z.type == "room" {
                            Button { roomSizeId = id; showRoom = true } label: { actionLabel("Dimensions", "ruler") }
                        }
                        pill {
                            nudgeButton("arrow.left", id, -1, 0); nudgeButton("arrow.up", id, 0, -1)
                            nudgeButton("arrow.down", id, 0, 1); nudgeButton("arrow.right", id, 1, 0)
                        }
                        pill {
                            barButton("rotate.left") { mutate(id) { $0.rot = ($0.rot - settings.rotationStep).truncatingRemainder(dividingBy: 360) } }
                            barButton("rotate.right") { mutate(id) { $0.rot = ($0.rot + settings.rotationStep).truncatingRemainder(dividingBy: 360) } }
                            barButton("arrow.left.arrow.right.square") { swapSides(id) }
                        }
                        if Openings.isOpening(z) {
                            Menu {
                                ForEach(Openings.walls(in: f.floor), id: \.id) { w in
                                    Button(Openings.name(of: w, in: f.floor)) { mutate(id) { $0 = Openings.move($0, to: w, in: f.floor) }; Haptics.success() }
                                }
                            } label: { iconCircle("rectangle.split.1x2") }
                        }
                        if Openings.isDoor(z.type) {
                            pill {
                                barButton("arrow.left.and.right.righttriangle.left.righttriangle.right") { mutate(id) { $0.flipH.toggle() }; Haptics.tap() }
                                barButton("arrow.up.and.down.righttriangle.up.righttriangle.down") { mutate(id) { $0.flipV.toggle() }; Haptics.tap() }
                            }
                        }
                        Menu {
                            Button { align(id, .centerH) } label: { Label("Centrer horizontalement", systemImage: "align.horizontal.center") }
                            Button { align(id, .centerV) } label: { Label("Centrer verticalement", systemImage: "align.vertical.center") }
                            Button { align(id, .left) } label: { Label("Coller à gauche", systemImage: "align.horizontal.left") }
                            Button { align(id, .right) } label: { Label("Coller à droite", systemImage: "align.horizontal.right") }
                            Button { align(id, .top) } label: { Label("Coller en haut", systemImage: "align.vertical.top") }
                            Button { align(id, .bottom) } label: { Label("Coller en bas", systemImage: "align.vertical.bottom") }
                            Button { align(id, .grid) } label: { Label("Caler sur la grille", systemImage: "square.grid.3x3") }
                        } label: { iconCircle("align.horizontal.center") }
                        Menu {
                            Section("Vers la droite") { ForEach([2, 3, 4, 5, 6], id: \.self) { n in Button("× \(n)") { repeatZone(id, count: n, horizontal: true) } } }
                            Section("Vers le bas") { ForEach([2, 3, 4, 5, 6], id: \.self) { n in Button("× \(n)") { repeatZone(id, count: n, horizontal: false) } } }
                        } label: { iconCircle("square.on.square.dashed") }
                        if z.isRack { Button { uniformRackSize(z) } label: { iconCircle("square.arrowtriangle.4.outward") } }
                        Button { duplicate(z, f.floor.id) } label: { iconCircle("plus.square.on.square") }
                        Button { mutate(id) { $0.locked.toggle() }; Haptics.tap() } label: { iconCircle(z.locked ? "lock.fill" : "lock.open", tint: z.locked ? Theme.warn : nil) }
                        Button(role: .destructive) { Haptics.tap(); store.deleteZone(id, floorId: f.floor.id); editSelected = nil } label: { iconCircle("trash", tint: .red) }
                    }
                    .padding(.horizontal, 12)
                }
            } else {
                HStack(spacing: 8) {
                    Image(systemName: "hand.tap").foregroundStyle(Theme.accent)
                    Text("Touchez un élément pour le modifier · glissez pour le déplacer · poignées aux coins pour le redimensionner")
                        .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.padding(.horizontal, 14).padding(.bottom, 2)
            }
        }
        .tint(Theme.accent)
        .padding(.vertical, 8).glass(20).padding(.horizontal, Theme.gap)
        .confirmationDialog("Placer sur quel mur ?", isPresented: $showWallPicker, titleVisibility: .visible) {
            if let k = pendingKind, let f = store.activeFloor {
                ForEach(Openings.walls(in: f), id: \.id) { w in
                    Button(Openings.name(of: w, in: f)) { addZone(type: k.type, label: k.name, w: Double(k.w), h: Double(k.h), wall: w) }
                }
            }
            Button("Annuler", role: .cancel) {}
        }
        .alert("Racks alignés", isPresented: Binding(get: { tidyInfo != nil }, set: { if !$0 { tidyInfo = nil } })) { Button("OK", role: .cancel) {} } message: { Text(tidyInfo ?? "") }
        .animation(.snappy(duration: 0.25), value: editSelected)
        .animation(.snappy(duration: 0.2), value: editTab)
    }

    // MARK: Composants de la barre d'édition
    private func pill<C: View>(@ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 0) { content() }
            .padding(.horizontal, 4).frame(height: 38).background(Color.primary.opacity(0.08), in: Capsule())
    }
    private func barButton(_ icon: String, enabled: Bool = true, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: { Image(systemName: icon).font(.system(size: 16, weight: .semibold)).frame(width: 38, height: 38).contentShape(Rectangle()) }
            .disabled(!enabled).opacity(enabled ? 1 : 0.35)
    }
    private func toolToggle(_ on: String, _ off: String, _ name: String, on isOn: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: isOn ? on : off).font(.system(size: 16, weight: .semibold))
                .foregroundStyle(isOn ? Theme.accent : Color.secondary).frame(width: 38, height: 38).contentShape(Rectangle())
        }.accessibilityLabel(name)
    }
    private func iconCircle(_ icon: String, tint: Color? = nil) -> some View {
        Image(systemName: icon).font(.system(size: 16, weight: .semibold)).foregroundStyle(tint ?? Color.primary)
            .frame(width: 38, height: 38).background((tint ?? Color.primary).opacity(tint == nil ? 0.08 : 0.14), in: Circle())
    }
    private func actionLabel(_ title: String, _ icon: String, tint: Color? = nil) -> some View {
        Label(title, systemImage: icon).font(.footnote.weight(.semibold)).foregroundStyle(tint ?? Color.primary)
            .padding(.horizontal, 14).frame(height: 38).background((tint ?? Color.primary).opacity(tint == nil ? 0.08 : 0.14), in: Capsule())
    }

    private var barDivider: some View { Divider().frame(height: 20) }
    private func toggleIcon(_ on: String, _ off: String, on isOn: Bool, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: { Image(systemName: isOn ? on : off).foregroundStyle(isOn ? Theme.accent : .secondary) }
    }
    private func nudgeButton(_ icon: String, _ id: String, _ dx: Double, _ dy: Double) -> some View {
        Button {
            let g = settings.snapEnabled ? settings.gridSize : 1
            mutate(id) { if !$0.locked { $0.x += dx * g; $0.y += dy * g } }
            Haptics.tick()
        } label: { Image(systemName: icon).font(.system(size: 15, weight: .bold)).frame(width: 38, height: 38).contentShape(Rectangle()) }
    }

    // MARK: Actions d'édition
    private enum AlignMode { case centerH, centerV, left, right, top, bottom, grid }

    private func mutate(_ id: String, _ change: (inout Zone) -> Void) {
        guard let found = store.zone(id) else { return }
        var z = found.zone
        store.checkpoint()
        change(&z)
        store.updateZone(z, floorId: found.floor.id)
    }

    private func swapSides(_ id: String) {
        mutate(id) { z in
            guard !z.locked else { return }
            let cx = z.x + z.w / 2, cy = z.y + z.h / 2
            swap(&z.w, &z.h)
            z.x = cx - z.w / 2; z.y = cy - z.h / 2
        }
        Haptics.tick()
    }

    private func roomRect(_ f: Floor) -> CGRect {
        if let r = f.zones.first(where: { $0.type == "room" }) { return CGRect(x: r.x, y: r.y, width: r.w, height: r.h) }
        let d = f.dimensions
        return CGRect(x: 0, y: 0, width: d.width, height: d.height)
    }

    private func align(_ id: String, _ mode: AlignMode) {
        guard let found = store.zone(id) else { return }
        let r = roomRect(found.floor)
        let g = settings.snapEnabled ? settings.gridSize : 1
        mutate(id) { z in
            if z.locked { return }
            switch mode {
            case .centerH: z.x = Snap.grid(r.midX - z.w / 2, g)
            case .centerV: z.y = Snap.grid(r.midY - z.h / 2, g)
            case .left: z.x = r.minX + 4
            case .right: z.x = r.maxX - z.w - 4
            case .top: z.y = r.minY + 4
            case .bottom: z.y = r.maxY - z.h - 4
            case .grid: z.x = Snap.grid(z.x, g); z.y = Snap.grid(z.y, g)
            }
        }
        Haptics.success()
    }

    /// Si « Racks toujours de même dimension » est actif, redimensionner un rack redimensionne tous les autres.
    private func syncRacks(from z: Zone, floorId: String) {
        guard settings.uniformRacks, z.isRack, let f = store.floor(floorId) else { return }
        let size = RackLayout.Size(L: max(z.w, z.h), S: min(z.w, z.h))
        settings.rackL = size.L; settings.rackS = size.S
        for r in f.zones where r.isRack && r.id != z.id && !r.locked {
            let n = RackLayout.resized(r, to: size)
            if n.w != r.w || n.h != r.h { store.updateZone(n, floorId: floorId) }
        }
    }

    /// Même dimension pour tous les racks (celle du rack choisi, sinon la plus fréquente).
    private func uniformRackSize(_ ref: Zone?) {
        guard let f = store.activeFloor else { return }
        let size: RackLayout.Size
        if let r = ref { size = RackLayout.Size(L: max(r.w, r.h).rounded(), S: min(r.w, r.h).rounded()) }
        else if let s = RackLayout.standard(in: f, settings: settings, useStored: false) { size = s }
        else { return }
        store.checkpoint()
        settings.rackL = size.L; settings.rackS = size.S
        for z in RackLayout.uniformSize(floor: f, to: size) { store.updateZone(z, floorId: f.id) }
        Haptics.success()
    }

    /// Même dimension, plaqués aux murs, alignés en lignes et colonnes, écarts réguliers.
    private func tidyRacks() {
        guard let f = store.activeFloor else { return }
        guard let size = RackLayout.standard(in: f, settings: settings) else { return }
        store.checkpoint()
        settings.rackL = size.L; settings.rackS = size.S
        let g = settings.snapEnabled ? settings.gridSize : 1
        let res = RackLayout.arrange(floor: f, size: size, grid: g, tol: max(3, g))
        for z in res.zones { store.updateZone(z, floorId: f.id) }
        Haptics.success()
        var msg = "\(res.rows) rangée(s) de racks accolés, plaqués aux murs."
        func m(_ u: Double) -> String { String(format: "%.2f m", settings.metres(u)).replacingOccurrences(of: ".", with: ",") }
        if let a = res.aisleY { msg += "\nAllées entre rangées : \(m(a))" + (settings.metres(a) < 1.2 ? " (étroite : moins de 1,20 m)." : ".") }
        if let a = res.aisleX { msg += "\nAllées dans les rangées : \(m(a))" + (settings.metres(a) < 1.2 ? " (étroite : moins de 1,20 m)." : ".") }
        tidyInfo = msg
    }

    private func snapAllToGrid() {
        guard let f = store.activeFloor else { return }
        let g = settings.gridSize
        store.checkpoint()
        for var z in f.zones where z.type != "room" && !z.locked {
            z.x = Snap.grid(z.x, g); z.y = Snap.grid(z.y, g)
            store.updateZone(z, floorId: f.id)
        }
        Haptics.success()
    }

    private func setLock(types: Set<String>?, _ value: Bool) {
        guard let f = store.activeFloor else { return }
        store.checkpoint()
        for var z in f.zones where types == nil || types!.contains(z.type) {
            z.locked = value
            store.updateZone(z, floorId: f.id)
        }
        Haptics.success()
    }

    /// Identifiant suivant : A01 → A02, R3 → R4… (sinon préfixe + numéro libre).
    private func nextId(_ id: String) -> String {
        let digits = id.reversed().prefix(while: { $0.isNumber })
        guard !digits.isEmpty, let n0 = Int(String(digits.reversed())) else { return store.newZoneId(prefix: id + "-") }
        let prefix = String(id.dropLast(digits.count))
        var n = n0 + 1
        while true {
            let cand = prefix + String(format: "%0\(digits.count)d", n)
            if !store.rackIdExists(cand) { return cand }
            n += 1
        }
    }

    private func clone(_ z: Zone) -> Zone {
        var c = z
        c.id = nextId(z.id)
        c.label = c.id
        c.locked = false
        if z.isStorage { c.levels = z.levels.map { var l = $0; l.label = c.id + $0.id; return l } }
        return c
    }

    private func repeatZone(_ id: String, count: Int, horizontal: Bool) {
        guard let f = store.zone(id), count > 1 else { return }
        let gap = max(settings.snapEnabled ? settings.gridSize : 2, 2)
        store.checkpoint()
        var last = f.zone
        for _ in 1..<count {
            var c = clone(last)
            if horizontal { c.x = last.x + last.w + gap } else { c.y = last.y + last.h + gap }
            store.addRack(c, floorId: f.floor.id)
            last = c
        }
        Haptics.success()
    }

    /// Poignées, cotes et écarts de l'élément sélectionné (taille constante à l'écran quel que soit le zoom).
    private func drawSelectionOverlay(_ ctx: inout GraphicsContext, z: Zone, floor: Floor, origin: CGPoint, fit: CGFloat, collide: Bool, showDims: Bool) {
        func P(_ x: Double, _ y: Double) -> CGPoint { CGPoint(x: origin.x + x * fit, y: origin.y + y * fit) }
        let inv: CGFloat = 1 / max(0.2, scale)
        let tint: Color = collide ? .red : Theme.accent
        if showDims {
            let cotes = Color(red: 0.25, green: 0.85, blue: 0.95)
            for g in gaps(of: z, in: floor) where g.d >= 0.5 {
                let a = P(Double(g.a.x), Double(g.a.y)), b = P(Double(g.b.x), Double(g.b.y))
                var l = Path(); l.move(to: a); l.addLine(to: b)
                ctx.stroke(l, with: .color(cotes.opacity(0.9)), style: StrokeStyle(lineWidth: 1.1 * inv, dash: [3 * inv, 2 * inv]))
                let ang = atan2(Double(b.y - a.y), Double(b.x - a.x)) + .pi / 2
                for e in [a, b] {
                    var t = Path(); t.move(to: CGPoint(x: e.x - 3 * inv * CGFloat(cos(ang)), y: e.y - 3 * inv * CGFloat(sin(ang)))); t.addLine(to: CGPoint(x: e.x + 3 * inv * CGFloat(cos(ang)), y: e.y + 3 * inv * CGFloat(sin(ang))))
                    ctx.stroke(t, with: .color(cotes), lineWidth: 1.2 * inv)
                }
                let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                let txt = Text(String(format: "%.1f m", settings.metres(g.d))).font(.system(size: 9 * inv, weight: .bold)).foregroundStyle(.black)
                let bw: CGFloat = 36 * inv, bh: CGFloat = 13 * inv
                let box = CGRect(x: mid.x - bw / 2, y: mid.y - bh / 2, width: bw, height: bh)
                ctx.fill(Path(roundedRect: box, cornerRadius: 6 * inv), with: .color(cotes))
                ctx.draw(txt, at: mid)
            }
        }
        // poignées aux 4 coins (pas sur un élément verrouillé)
        if !z.locked {
            for pt in [P(z.x, z.y), P(z.x + z.w, z.y), P(z.x, z.y + z.h), P(z.x + z.w, z.y + z.h)] {
                let hr = CGRect(x: pt.x - 7 * inv, y: pt.y - 7 * inv, width: 14 * inv, height: 14 * inv)
                ctx.fill(Path(ellipseIn: hr), with: .color(.white))
                ctx.stroke(Path(ellipseIn: hr), with: .color(tint), lineWidth: 2.6 * inv)
            }
        }
        let dims = "\(String(format: "%g", settings.metres(z.w))) × \(String(format: "%g", settings.metres(z.h))) m" + (z.locked ? "  🔒" : "")
        let tp = CGPoint(x: origin.x + (z.x + z.w / 2) * fit, y: origin.y + (z.y + z.h) * fit + 16 * inv)
        ctx.draw(Text(dims).font(.system(size: 10 * inv, weight: .semibold)).foregroundStyle(Color.primary), at: tp)
    }

    static func drawBadge(_ c: inout GraphicsContext, _ n: Int, _ rect: CGRect, _ fit: CGFloat) {
        let r = max(5, 7 * fit)
        let b = CGRect(x: rect.maxX - r, y: rect.minY - r * 0.4, width: r * 1.6, height: r * 1.6)
        c.fill(Path(ellipseIn: b), with: .color(Theme.accent))
        c.stroke(Path(ellipseIn: b), with: .color(.white.opacity(0.7)), lineWidth: 0.8)
        c.draw(Text("\(n)").font(.system(size: max(6, r)).bold()).foregroundStyle(.white), at: CGPoint(x: b.midX, y: b.midY))
    }

    private static func drawTarget(_ ctx: inout GraphicsContext, name: String, zone z: Zone, at p: CGPoint, fit: CGFloat, inv: CGFloat, below: Bool) {
        let half = CGFloat(Int(abs(z.rot)) % 180 == 90 ? z.w : z.h) * fit / 2
        let t = ctx.resolve(Text(name).font(.system(size: 14 * inv, weight: .heavy)).foregroundStyle(.black))
        let m = t.measure(in: CGSize(width: 400 * inv, height: 60 * inv))
        let w = m.width + 16 * inv, h = m.height + 7 * inv, dir: CGFloat = below ? 1 : -1
        let tip = CGPoint(x: p.x, y: p.y + dir * (half + 4 * inv))
        let box = CGRect(x: p.x - w / 2, y: tip.y + (below ? 7 * inv : -7 * inv - h), width: w, height: h)
        var arrow = Path()
        arrow.move(to: tip); arrow.addLine(to: CGPoint(x: p.x - 6 * inv, y: tip.y + dir * 8 * inv)); arrow.addLine(to: CGPoint(x: p.x + 6 * inv, y: tip.y + dir * 8 * inv)); arrow.closeSubpath()
        let pill = Path(roundedRect: box, cornerRadius: 8 * inv)
        ctx.stroke(pill, with: .color(.white), lineWidth: 3 * inv)
        ctx.fill(arrow, with: .color(Theme.highlight)); ctx.fill(pill, with: .color(Theme.highlight))
        ctx.draw(t, at: CGPoint(x: box.midX, y: box.midY))
    }

    private static func drawRoomLabel(_ c: inout GraphicsContext, rect: CGRect, text: String) {
        guard rect.width > 50 else { return }
        let t = c.resolve(Text(text).font(.system(size: 11, weight: .semibold)).foregroundColor(Color.primary.opacity(0.55)))
        c.draw(t, at: CGPoint(x: rect.minX + 10, y: rect.minY + 12), anchor: .topLeading)
    }

    /// Symbole d'architecte : vantail ouvert à 90° + arc de débattement ; charnière et sens réglables.
    private static func drawDoorSwing(_ c: inout GraphicsContext, rect: CGRect, flipH: Bool, flipV: Bool) {
        let horiz = rect.width >= rect.height
        let L: CGFloat = horiz ? rect.width : rect.height
        let hx: CGFloat = horiz ? (flipH ? rect.maxX : rect.minX) : rect.midX
        let hy: CGFloat = horiz ? rect.midY : (flipH ? rect.maxY : rect.minY)
        let ax: CGFloat = horiz ? (flipH ? -1 : 1) : 0
        let ay: CGFloat = horiz ? 0 : (flipH ? -1 : 1)
        let px: CGFloat = horiz ? 0 : (flipV ? -1 : 1)
        let py: CGFloat = horiz ? (flipV ? 1 : -1) : 0
        var arc = Path()
        for i in 0...14 {
            let th = Double(i) / 14 * Double.pi / 2
            let co = CGFloat(cos(th)), si = CGFloat(sin(th))
            let pt = CGPoint(x: hx + L * (ax * co + px * si), y: hy + L * (ay * co + py * si))
            if i == 0 { arc.move(to: pt) } else { arc.addLine(to: pt) }
        }
        c.stroke(arc, with: .color(Color.primary.opacity(0.35)), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
        var leaf = Path()
        leaf.move(to: CGPoint(x: hx, y: hy)); leaf.addLine(to: CGPoint(x: hx + px * L, y: hy + py * L))
        c.stroke(leaf, with: .color(Color.primary.opacity(0.7)), lineWidth: 1.4)
    }

    /// Crée une pièce (4 murs) au centre de l'étage, 8 m × 6 m.
    private func addRoom() {
        guard let f = store.activeFloor else { return }
        let w = (800 / settings.unitCm).rounded(), h = (600 / settings.unitCm).rounded()
        let g = settings.snapEnabled ? settings.gridSize : 1
        let n = f.zones.filter { $0.type == "room" }.count + 1
        let id = store.newZoneId(prefix: "P")
        let dim = f.dimensions
        let z = Zone(id: id, label: "Pièce \(n)", type: "room", x: Snap.grid(Double(dim.width) / 2 - w / 2, g), y: Snap.grid(Double(dim.height) / 2 - h / 2, g), w: w, h: h, isPerimeter: true)
        store.addRack(z, floorId: f.id)
        editSelected = id
        Haptics.success()
    }

    /// Quand une pièce est redimensionnée, ses portes et fenêtres restent sur leur mur.
    private func reflowOpenings(old: Zone, new: Zone, floorId: String) {
        guard new.type == "room" else { return }
        let t = Openings.roomThickness
        for h0 in dragHosted where Openings.isOpening(h0) {
            var h = h0
            if h0.y + h0.h > old.y + old.h - t - 1 && h0.w >= h0.h { h.y = h0.y + (new.y + new.h) - (old.y + old.h) }          // mur bas
            else if h0.y < old.y + t + 1 && h0.w >= h0.h { h.y = h0.y + new.y - old.y }                                          // mur haut
            if h0.x + h0.w > old.x + old.w - t - 1 && h0.h > h0.w { h.x = h0.x + (new.x + new.w) - (old.x + old.w) }            // mur droit
            else if h0.x < old.x + t + 1 && h0.h > h0.w { h.x = h0.x + new.x - old.x }                                           // mur gauche
            store.updateZone(h, floorId: floorId)
        }
    }

    /// Les ouvertures et le monte-charge demandent sur quel mur les placer.
    private func requestAdd(_ k: FurnitureKind) {
        if Openings.types.contains(k.type), let f = store.activeFloor, !Openings.walls(in: f).isEmpty {
            pendingKind = k; showWallPicker = true
        } else { addZone(type: k.type, label: k.name, w: Double(k.w), h: Double(k.h)) }
    }

    private func addZone(type: String, label: String, w: Double, h: Double, wall: WallSeg? = nil) {
        guard let f = store.activeFloor else { return }
        let prefix: String = type == "rack" ? "R" : label.prefix(3).uppercased().folding(options: .diacriticInsensitive, locale: .current)
        let id = type == "rack" ? store.nextRackName() : store.newZoneId(prefix: prefix)
        let k = 10 / max(1, settings.unitCm)               // les tailles du catalogue sont en unités de 10 cm
        var w = w * k, h = h * k
        if type == "stairs" {                              // marche ≤ 17 cm, giron 28 cm, largeur 1,40 m
            let n = (settings.ceilingM * 100 / 17).rounded(.up)
            w = 140 / settings.unitCm; h = (n * 28 / settings.unitCm).rounded()
        }
        if type == "rack", let s = RackLayout.standard(in: f, settings: settings) { w = s.S; h = s.L }
        let dim = f.dimensions
        let g = settings.snapEnabled ? settings.gridSize : 1
        var z = Zone(id: id, label: id, type: type, x: Snap.grid(dim.width / 2 - w / 2, g), y: Snap.grid(dim.height / 2 - h / 2, g), w: w, h: h)
        if Openings.types.contains(type) {            // une ouverture se pose dans un mur : le mur sélectionné, sinon le bas de la pièce
            let walls = Openings.walls(in: f)
            let wall = wall ?? editSelected.flatMap { sel in walls.first { $0.id == sel } }
                ?? walls.first { $0.id.hasSuffix(":bottom") } ?? walls.first
            if let wall = wall {
                let c = CGPoint(x: wall.rect.midX, y: wall.rect.midY)
                z = Openings.attach(z, to: wall, centerAlong: Openings.along(c, wall), step: nil, others: f.zones, in: f)
            }
        }
        store.addRack(z, floorId: f.id)
        editSelected = id
        Haptics.success()
    }

    private func duplicate(_ z: Zone, _ floorId: String) {
        var c = clone(z)
        let g = settings.snapEnabled ? settings.gridSize : 10
        c.x += g * 2; c.y += g * 2
        if Openings.isOpening(z), let f = store.floors.first(where: { $0.id == floorId }) {
            // Une ouverture dupliquée reste dans son mur, dans la première place libre.
            let walls = Openings.walls(in: f)
            if let w = Openings.host(for: z, in: walls) {
                c = Openings.attach(c, to: w, centerAlong: Openings.along(z.center, w) + max(z.w, z.h), step: nil, others: f.zones + [z])
            }
        }
        store.addRack(c, floorId: floorId)
        editSelected = c.id
        Haptics.success()
    }

    /// Écarts mesurés entre l'élément sélectionné et ses voisins (ou les murs de la pièce).
    private func gaps(of z: Zone, in f: Floor) -> [(a: CGPoint, b: CGPoint, d: Double)] {
        var out: [(a: CGPoint, b: CGPoint, d: Double)] = []
        let others = f.zones.filter { $0.id != z.id && $0.type != "room" && !$0.isPerimeter }
        let room = roomRect(f)
        func ov(_ a0: Double, _ a1: Double, _ b0: Double, _ b1: Double) -> (Double, Double)? { let lo = max(a0, b0), hi = min(a1, b1); return hi > lo ? (lo, hi) : nil }
        // gauche
        var best: (d: Double, y: Double)? = nil
        for o in others where o.x + o.w <= z.x + 0.01 { if let r = ov(z.y, z.y + z.h, o.y, o.y + o.h) { let d = z.x - (o.x + o.w); if best == nil || d < best!.d { best = (d, (r.0 + r.1) / 2) } } }
        if let b = best { out.append((CGPoint(x: z.x - b.d, y: b.y), CGPoint(x: z.x, y: b.y), b.d)) }
        else if z.x - room.minX > 0.5 { out.append((CGPoint(x: room.minX, y: z.y + z.h / 2), CGPoint(x: z.x, y: z.y + z.h / 2), z.x - room.minX)) }
        // droite
        best = nil
        for o in others where o.x >= z.x + z.w - 0.01 { if let r = ov(z.y, z.y + z.h, o.y, o.y + o.h) { let d = o.x - (z.x + z.w); if best == nil || d < best!.d { best = (d, (r.0 + r.1) / 2) } } }
        if let b = best { out.append((CGPoint(x: z.x + z.w, y: b.y), CGPoint(x: z.x + z.w + b.d, y: b.y), b.d)) }
        else if room.maxX - (z.x + z.w) > 0.5 { out.append((CGPoint(x: z.x + z.w, y: z.y + z.h / 2), CGPoint(x: room.maxX, y: z.y + z.h / 2), room.maxX - (z.x + z.w))) }
        // haut
        best = nil
        for o in others where o.y + o.h <= z.y + 0.01 { if let r = ov(z.x, z.x + z.w, o.x, o.x + o.w) { let d = z.y - (o.y + o.h); if best == nil || d < best!.d { best = (d, (r.0 + r.1) / 2) } } }
        if let b = best { out.append((CGPoint(x: b.y, y: z.y - b.d), CGPoint(x: b.y, y: z.y), b.d)) }
        else if z.y - room.minY > 0.5 { out.append((CGPoint(x: z.x + z.w / 2, y: room.minY), CGPoint(x: z.x + z.w / 2, y: z.y), z.y - room.minY)) }
        // bas
        best = nil
        for o in others where o.y >= z.y + z.h - 0.01 { if let r = ov(z.x, z.x + z.w, o.x, o.x + o.w) { let d = o.y - (z.y + z.h); if best == nil || d < best!.d { best = (d, (r.0 + r.1) / 2) } } }
        if let b = best { out.append((CGPoint(x: b.y, y: z.y + z.h), CGPoint(x: b.y, y: z.y + z.h + b.d), b.d)) }
        else if room.maxY - (z.y + z.h) > 0.5 { out.append((CGPoint(x: z.x + z.w / 2, y: z.y + z.h), CGPoint(x: z.x + z.w / 2, y: room.maxY), room.maxY - (z.y + z.h))) }
        return out
    }

    // MARK: Légende
    /// Trajet multi-étages : accès direct à chaque tronçon.
    private var legLinks: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(nav.legs) { leg in
                Button { store.activeFloorId = leg.floorId } label: {
                    Text("• " + leg.title).font(.caption).foregroundStyle(leg.floorId == store.activeFloorId ? Theme.route : .secondary).multilineTextAlignment(.leading)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 12).padding(.vertical, 8)
        .glass(16).padding(.horizontal, 12)
    }

    private var legend: some View {
        HStack(spacing: 12) {
            dot(Color(red: 0.25, green: 0.50, blue: 0.95), "À récupérer"); dot(Color(red: 0.85, green: 0.55, blue: 0.15), "Stock faible"); dot(Color(red: 0.20, green: 0.62, blue: 0.40), "Récupéré")
        }
        .font(.caption2).padding(.vertical, 7).padding(.horizontal, 12).glass(16).allowsHitTesting(false)
    }
    private func dot(_ c: Color, _ t: String) -> some View { HStack(spacing: 4) { Circle().fill(c).frame(width: 8, height: 8); Text(t).foregroundStyle(.secondary) } }

    // MARK: Dessin
    private func planCanvas(floor: Floor, fit: CGFloat, origin: CGPoint, center: CGPoint, scale: CGFloat, offset: CGSize, phase: Double) -> some View {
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
        let animateRoute = settings.animateRoute
        let routeT0 = nav.routeStartedAt.timeIntervalSinceReferenceDate
        let showDims = self.showDims && editMode
        let counts: [String: (todo: Int, done: Int, low: Int)] = Dictionary(floor.zones.filter { $0.isStorage }.map { ($0.id, store.counts(forRack: $0.id)) }, uniquingKeysWith: { a, _ in a })
        let showGrid = settings.showGrid || editMode
        let gridSize = settings.gridSize
        let showLabels = settings.showLabels, showBadges = settings.showBadges
        let gx = guideX, gy = guideY
        let selZone = editSel.flatMap { id in floor.zones.first(where: { $0.id == id }) }
        let collide = selZone.map { Plan2DView.collides($0, in: floor) } ?? false
        return Canvas { ctx, size in
            // Zoom appliqué au tracé lui-même : traits et textes restent nets à tous les niveaux
            ctx.translateBy(x: center.x + offset.width, y: center.y + offset.height)
            ctx.scaleBy(x: scale, y: scale)
            ctx.translateBy(x: -center.x, y: -center.y)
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
            if let hid = hostWallId, let hw = Openings.walls(in: floor).first(where: { $0.id == hid }) {
                let r = CGRect(x: origin.x + hw.rect.minX * fit, y: origin.y + hw.rect.minY * fit, width: hw.rect.width * fit, height: hw.rect.height * fit).insetBy(dx: -3, dy: -3)
                ctx.stroke(Path(roundedRect: r, cornerRadius: 3), with: .color(Theme.accent.opacity(0.9)), lineWidth: 2.5)
            }
            let multiRoom = floor.zones.filter { $0.type == "room" }.count > 1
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
                    if isSel { c.stroke(Path(roundedRect: rect.insetBy(dx: -3, dy: -3), cornerRadius: 6), with: .color(Theme.accent), style: StrokeStyle(lineWidth: 2, dash: [6, 4])) }
                    if multiRoom || isSel { Self.drawRoomLabel(&c, rect: rect, text: z.label) }
                    continue
                }
                let base = Theme.color(for: z.type)
                var fill = base
                if z.isRack, let k = counts[z.id] { fill = Theme.rackColor(todo: k.todo, done: k.done, low: k.low) }
                let path = Path(roundedRect: rect, cornerRadius: z.isRack ? 2.5 : 1.5)

                if z.isRack || (Furniture.kind(z.type) != nil && !Router.isFlat(z.type)) {
                    c.fill(Path(roundedRect: rect.offsetBy(dx: 1.5, dy: 2.5), cornerRadius: 3), with: .color(.black.opacity(0.35)))
                }
                switch z.type {
                case "window":
                    c.fill(path, with: .color(Color(red: 0.55, green: 0.80, blue: 0.95).opacity(0.85)))
                    var m = Path()
                    if rect.width >= rect.height { m.move(to: CGPoint(x: rect.minX, y: rect.midY)); m.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)) }
                    else { m.move(to: CGPoint(x: rect.midX, y: rect.minY)); m.addLine(to: CGPoint(x: rect.midX, y: rect.maxY)) }
                    c.stroke(m, with: .color(.white.opacity(0.8)), lineWidth: 1)
                case "door", "doubledoor", "dockdoor":
                    c.fill(path, with: .color(base.opacity(0.95)))
                    if z.type == "door" { Self.drawDoorSwing(&c, rect: rect, flipH: z.flipH, flipV: z.flipV) }
                    if z.type == "doubledoor" {
                        let horiz = rect.width >= rect.height
                        let a = horiz ? CGRect(x: rect.minX, y: rect.minY, width: rect.width / 2, height: rect.height) : CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height / 2)
                        let b = horiz ? CGRect(x: rect.midX, y: rect.minY, width: rect.width / 2, height: rect.height) : CGRect(x: rect.minX, y: rect.midY, width: rect.width, height: rect.height / 2)
                        Self.drawDoorSwing(&c, rect: a, flipH: false, flipV: z.flipV)
                        Self.drawDoorSwing(&c, rect: b, flipH: true, flipV: z.flipV)
                    }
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
                    if !z.isRack, let k = Furniture.kind(z.type), min(rect.width, rect.height) > 14 {
                        var img = c.resolve(Image(systemName: k.icon))
                        img.shading = .color(.white.opacity(0.9))
                        let s = min(24, min(rect.width, rect.height) * 0.5)
                        let k2 = min(s / max(1, img.size.width), s / max(1, img.size.height)), iw = img.size.width * k2, ih = img.size.height * k2
                        let up: CGFloat = showLabels && rect.width > 22 && rect.height > s + 14 ? 6 : 0      // place au nom, sous l'icône
                        c.draw(img, in: CGRect(x: rect.midX - iw / 2, y: rect.midY - ih / 2 - up, width: iw, height: ih))
                    }
                }
                let strokeColor: Color = isSel ? (collide ? .red : Theme.accent) : (isHL ? Theme.highlight : Color.primary.opacity(0.22))
                c.stroke(path, with: .color(isHL ? Theme.highlight.opacity(0.5 + 0.5 * pulse) : strokeColor), style: StrokeStyle(lineWidth: isSel ? 2.2 : (isHL ? 3 : 0.7), dash: isSel ? [5, 3] : []))

                if z.isRack, rect.width <= 12, showLabels, max(rect.width, rect.height) > 12 {   // rack étroit : nom dans le sens de la longueur
                    let long = max(rect.width, rect.height), short = min(rect.width, rect.height)
                    var r = c
                    r.translateBy(x: rect.midX, y: rect.midY)
                    if rect.height > rect.width { r.rotate(by: .degrees(-90)) }
                    let fs: CGFloat = max(5, min(12, min(short * 0.95, long * 0.38)))
                    r.draw(Text(z.label).font(.system(size: fs, weight: .bold)).foregroundStyle(.white), at: .zero)
                }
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
                    if showBadges, let k = counts[z.id], k.todo > 0 { Self.drawBadge(&c, k.todo, rect, fit) }
                }
                if z.isStorage, !z.isRack, showBadges, let k = counts[z.id], k.todo > 0 { Self.drawBadge(&c, k.todo, rect, fit) }
                if !z.isRack && z.type != "wall" && z.type != "window" && showLabels && rect.width > 22 && rect.height > 10 {
                    let icon = Furniture.kind(z.type) != nil && !["stairs", "lift", "door", "doubledoor", "dockdoor", "floorzone"].contains(z.type) && min(rect.width, rect.height) > 14
                    let s = min(24, min(rect.width, rect.height) * 0.5)
                    if !icon || rect.height > s + 14 {
                        // Nom réduit pour tenir dans l'élément ; masqué plutôt que superposé à l'icône s'il n'y a pas la place
                        var fs: CGFloat = 8
                        var t = c.resolve(Text(z.label).font(.system(size: fs, weight: .semibold)).foregroundStyle(.white.opacity(0.9)))
                        let tw = t.measure(in: CGSize(width: 400, height: 40)).width
                        if tw > rect.width - 3 { fs = 8 * (rect.width - 3) / tw; t = c.resolve(Text(z.label).font(.system(size: max(5, fs), weight: .semibold)).foregroundStyle(.white.opacity(0.9))) }
                        if fs >= 5 { c.draw(t, at: CGPoint(x: rect.midX, y: icon ? rect.midY + s / 2 + 1 : rect.midY)) }
                    }
                }
            }

            // Nom de la cible : pastille à fort contraste, de taille constante quel que soit le zoom
            if !editMode, let id = hl, let z = floor.zones.first(where: { $0.id == id }) {
                Self.drawTarget(&ctx, name: z.levels.first(where: { $0.id == hlLevel })?.label ?? z.label, zone: z, at: P(z.x + z.w / 2, z.y + z.h / 2), fit: fit, inv: 1 / max(0.2, scale), below: P(0, z.y).y < 60)
            }

            // Repères d'alignement
            if let gx = gx { var l = Path(); l.move(to: P(gx, 0)); l.addLine(to: P(gx, dim.height)); ctx.stroke(l, with: .color(Color(red: 1, green: 0.3, blue: 0.75)), style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }
            if let gy = gy { var l = Path(); l.move(to: P(0, gy)); l.addLine(to: P(dim.width, gy)); ctx.stroke(l, with: .color(Color(red: 1, green: 0.3, blue: 0.75)), style: StrokeStyle(lineWidth: 1, dash: [4, 3])) }

            // Verrous (mode édition)
            if editMode {
                for z in floor.zones where z.locked && z.type != "room" {
                    let p = P(z.x, z.y)
                    let r = CGRect(x: p.x - 2, y: p.y - 2, width: 13, height: 13)
                    ctx.fill(Path(ellipseIn: r), with: .color(Theme.warn))
                    var img = ctx.resolve(Image(systemName: "lock.fill"))
                    img.shading = .color(.white)
                    ctx.draw(img, in: r.insetBy(dx: 3, dy: 2.5))
                }
            }
            // Poignées, cotes et écarts de l'élément sélectionné
            if let z = selZone { drawSelectionOverlay(&ctx, z: z, floor: floor, origin: origin, fit: fit, collide: collide, showDims: showDims) }

            // Point de départ choisi
            if let sp = startPt {
                let c0 = P(Double(sp.x), Double(sp.y))
                ctx.fill(Path(ellipseIn: CGRect(x: c0.x - 9, y: c0.y - 9, width: 18, height: 18)), with: .color(Theme.accent))
                ctx.stroke(Path(ellipseIn: CGRect(x: c0.x - 9, y: c0.y - 9, width: 18, height: 18)), with: .color(.white), lineWidth: 2.5)
                ctx.draw(Text("Départ").font(.system(size: 9, weight: .bold)).foregroundStyle(.white), at: CGPoint(x: c0.x, y: c0.y - 18))
            }
            // Itinéraire animé : tracé progressif, flux de points, comète lumineuse, ondes à l'arrivée
            let t0 = routeT0
            let sinceStart = phase - t0
            let intro = animateRoute ? min(1, max(0, sinceStart / 1.3)) : 1
            let introE = 1 - pow(1 - intro, 3)
            for leg in legs where leg.points.count > 1 {
                let pp = leg.points.map { P(Double($0.x), Double($0.y)) }
                let m = PolyMeasure(pp)
                guard m.total > 1 else { continue }
                let drawn = m.total * CGFloat(introE)
                let base = m.sub(0, drawn)
                let lw = max(2.8, 3.6 * fit)
                ctx.stroke(base, with: .color(Theme.route.opacity(0.18)), style: StrokeStyle(lineWidth: max(9, 11 * fit), lineCap: .round, lineJoin: .round))
                ctx.stroke(base, with: .color(Theme.route.opacity(0.55)), style: StrokeStyle(lineWidth: lw, lineCap: .round, lineJoin: .round))
                if animateRoute {
                    ctx.stroke(base, with: .color(.white.opacity(0.7)), style: StrokeStyle(lineWidth: max(1.4, lw * 0.45), lineCap: .round, lineJoin: .round, dash: [0.1, 11], dashPhase: CGFloat(-phase * 38)))
                }
                if let a = activeSeg, a.0 == leg.id, a.1 + 1 < pp.count {
                    var seg = Path(); seg.move(to: pp[a.1]); seg.addLine(to: pp[a.1 + 1])
                    ctx.stroke(seg, with: .color(.white.opacity(0.9)), style: StrokeStyle(lineWidth: max(4.5, 6 * fit), lineCap: .round))
                    ctx.stroke(seg, with: .color(Theme.route), style: StrokeStyle(lineWidth: max(2.8, 3.8 * fit), lineCap: .round))
                }
                // Comète : tête brillante et traînée qui s'estompe, en boucle
                if animateRoute && intro >= 1 {
                    let travel = max(1.8, min(6.0, Double(m.total / fit) / 60))
                    let cycle = travel + 1.0
                    let u = (sinceStart - 1.3).truncatingRemainder(dividingBy: cycle)
                    let prog = min(1, u / travel)
                    let eased = CGFloat(prog * prog * (3 - 2 * prog))
                    let fade = u <= travel ? 1.0 : max(0, 1 - (u - travel) / 0.6)
                    let head = eased * m.total
                    let tail = min(m.total * 0.4, max(46, 120 * fit))
                    let slices = 12
                    for j in 0..<slices {
                        let f0 = head - tail * (1 - CGFloat(j) / CGFloat(slices)), f1 = head - tail * (1 - CGFloat(j + 1) / CGFloat(slices))
                        if f1 <= 0 { continue }
                        let k = Double(j + 1) / Double(slices)
                        ctx.stroke(m.sub(max(0, f0), f1), with: .color(Color.white.opacity((0.08 + 0.85 * k * k) * fade)),
                                   style: StrokeStyle(lineWidth: max(2, lw * (0.6 + 0.9 * CGFloat(k))), lineCap: .round, lineJoin: .round))
                    }
                    let (hp, ang) = m.point(at: head)
                    let halo = max(9, 11 * fit)
                    ctx.fill(Path(ellipseIn: CGRect(x: hp.x - halo, y: hp.y - halo, width: halo * 2, height: halo * 2)), with: .color(Theme.route.opacity(0.28 * fade)))
                    var arrow = Path()
                    let s = max(6, 7.5 * fit)
                    arrow.move(to: CGPoint(x: hp.x + s * cos(ang), y: hp.y + s * sin(ang)))
                    arrow.addLine(to: CGPoint(x: hp.x + s * 0.8 * cos(ang + 2.5), y: hp.y + s * 0.8 * sin(ang + 2.5)))
                    arrow.addLine(to: CGPoint(x: hp.x + s * 0.8 * cos(ang - 2.5), y: hp.y + s * 0.8 * sin(ang - 2.5)))
                    arrow.closeSubpath()
                    ctx.fill(arrow, with: .color(.white.opacity(fade)))
                    ctx.stroke(arrow, with: .color(Theme.route.opacity(fade)), style: StrokeStyle(lineWidth: 1.6, lineJoin: .round))
                }
                // Départ et arrivée
                let s0 = pp[0], e0 = pp[pp.count - 1]
                ctx.fill(Path(ellipseIn: CGRect(x: s0.x - 7, y: s0.y - 7, width: 14, height: 14)), with: .color(.white))
                ctx.stroke(Path(ellipseIn: CGRect(x: s0.x - 7, y: s0.y - 7, width: 14, height: 14)), with: .color(Theme.route), lineWidth: 3.5)
                if intro >= 1 {
                    for kk in 0..<2 {
                        let q = (phase * 0.7 + Double(kk) * 0.5).truncatingRemainder(dividingBy: 1)
                        let r = 7 + 24 * q
                        ctx.stroke(Path(ellipseIn: CGRect(x: e0.x - r, y: e0.y - r, width: r * 2, height: r * 2)), with: .color(Theme.highlight.opacity(0.75 * (1 - q))), lineWidth: 2.2)
                    }
                    ctx.fill(Path(ellipseIn: CGRect(x: e0.x - 7, y: e0.y - 7, width: 14, height: 14)), with: .color(Theme.highlight))
                    ctx.stroke(Path(ellipseIn: CGRect(x: e0.x - 7, y: e0.y - 7, width: 14, height: 14)), with: .color(.white), lineWidth: 2)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Mesure d'une polyligne (animation des itinéraires)
struct PolyMeasure {
    let pts: [CGPoint]
    let cum: [CGFloat]
    var total: CGFloat { cum.last ?? 0 }

    init(_ p: [CGPoint]) {
        pts = p
        var c: [CGFloat] = [0]
        for i in 1..<max(1, p.count) { c.append(c[i - 1] + hypot(p[i].x - p[i - 1].x, p[i].y - p[i - 1].y)) }
        cum = c
    }

    /// Position et direction (radians) à la distance d le long de la ligne.
    func point(at d: CGFloat) -> (CGPoint, Double) {
        guard pts.count > 1 else { return (pts.first ?? .zero, 0) }
        let dd = min(max(0, d), total)
        var i = 1
        while i < cum.count - 1 && cum[i] < dd { i += 1 }
        let seg = max(0.0001, cum[i] - cum[i - 1])
        let t = (dd - cum[i - 1]) / seg
        let a = pts[i - 1], b = pts[i]
        return (CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t), atan2(Double(b.y - a.y), Double(b.x - a.x)))
    }

    /// Sous-chemin entre deux distances.
    func sub(_ from: CGFloat, _ to: CGFloat) -> Path {
        var path = Path()
        guard pts.count > 1, to > from else { return path }
        let f = max(0, from), t = min(total, to)
        path.move(to: point(at: f).0)
        for i in 1..<pts.count where cum[i] > f && cum[i] < t { path.addLine(to: pts[i]) }
        path.addLine(to: point(at: t).0)
        return path
    }
}

// MARK: - Fiche d'une zone touchée
struct ZoneSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    @EnvironmentObject var settings: Settings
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
                    let checks = norms(z)
                    if !checks.isEmpty {
                        Section {
                            ForEach(checks, id: \.text) { ch in
                                Label { Text(ch.text).font(.footnote) } icon: {
                                    Image(systemName: ch.ok ? "checkmark.seal.fill" : "exclamationmark.triangle.fill").foregroundStyle(ch.ok ? Color.green : Theme.warn)
                                }
                            }
                        } header: { Text("Repères réglementaires (France)") } footer: {
                            Text("Indicatif : Code du travail (dégagements, art. R4216-5) et arrêté du 20 avril 2017 (accessibilité ERP). Ne remplace pas un contrôle de conformité.")
                        }
                    }
                    Section {
                        Button { startHere(z, found.floor) } label: { Label("Partir d'ici", systemImage: "figure.stand") }
                        if nav.startOverride != nil { Button { nav.startOverride = nil } label: { Label("Revenir à l'entrée comme départ", systemImage: "arrow.uturn.backward") } }
                    }
                    if z.isStorage {
                        Section {
                            Button { route(z, found.floor) } label: { Label("Itinéraire jusqu'ici", systemImage: "arrow.triangle.turn.up.right.diamond") }
                            Button { nav.show(zone: z, on: .plan3D, store: store, floorId: found.floor.id); dismiss() } label: { Label("Voir en 3D", systemImage: "cube") }
                            NavigationLink { RackDetailView(zoneId: z.id) } label: { Label("Gérer le contenu", systemImage: "square.grid.3x3") }
                        NavigationLink { BinManagerView(zoneId: z.id) } label: { Label("Gérer les bacs et cartons", systemImage: "tray.2") }
                        }
                        let inside = (store.rackContents[z.id] ?? [:]).sorted { $0.key < $1.key }.flatMap { $0.value }
                        Section("Contenu (\(inside.count))") {
                            ForEach(inside) { it in
                                Button {
                                    if let m = store.match(it.loc) {
                                        nav.route(to: m, label: "\(it.loc) · \(it.title)", store: store); dismiss()
                                    }
                                } label: {
                                    HStack { Text(it.title).strikethrough(it.item?.done ?? false).foregroundStyle(.primary); Spacer(); Text(it.loc).font(.caption.monospaced()).foregroundStyle(Theme.highlight) }
                                }
                            }
                        }
                    }
                }
                .navigationTitle("Zone")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        NavigationLink { if z.isStorage { RackEditor(rack: z, floorId: found.floor.id) } else { ZoneEditor(zoneId: z.id) } } label: { Text("Modifier") }
                    }
                    ToolbarItem(placement: .topBarTrailing) { Button("Fermer") { dismiss() } }
                }
            }
        }
    }

    private func norms(_ z: Zone) -> [(ok: Bool, text: String)] {
        let u = settings.unitCm / 100
        func m(_ v: Double) -> String { String(format: "%.2f", v).replacingOccurrences(of: ".", with: ",") + " m" }
        switch z.type {
        case "doubledoor":
            let len = max(z.w, z.h) * u
            return [(len >= 1.40, len >= 1.40 ? "Passage \(m(len)) : conforme à deux unités de passage (1,40 m)." : "Passage \(m(len)) : inférieur aux 1,40 m pour deux unités de passage.")]
        case "door":
            let len = max(z.w, z.h) * u
            var out: [(ok: Bool, text: String)] = [(len >= 0.90, len >= 0.90 ? "Passage \(m(len)) : conforme à l'unité de passage de 0,90 m." : "Passage \(m(len)) : inférieur aux 0,90 m exigés pour une unité de passage.")]
            if len > 1.20 && len < 1.40 { out.append((false, "Entre 1,20 m et 1,40 m : deux unités de passage portent la largeur à 1,40 m.")) }
            return out
        case "stairs":
            let hCm = (z.height3d.flatMap { $0 > 0 ? $0 : nil } ?? settings.ceilingM * 100 / settings.unitCm) * settings.unitCm
            let n = max(1, Int((hCm / 16).rounded(.up)))
            let giron = z.h * settings.unitCm / Double(n)
            let width = z.w * u
            return [(width >= 1.20, "Largeur \(m(width)) : 1,20 m minimum entre mains courantes."),
                    (giron >= 28, "\(n) marches de \(Int((hCm / Double(n)).rounded())) cm, giron \(Int(giron.rounded())) cm (exigé : hauteur ≤ 16 cm, giron ≥ 28 cm).")]
        default: return []
        }
    }

    private func typeName(_ t: String) -> String {
        if t == "room" { return "Pièce" }
        return Furniture.kind(t)?.name ?? t.capitalized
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

private var capDone = false
