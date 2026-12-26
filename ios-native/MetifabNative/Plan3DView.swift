import CoreImage
import SwiftUI
import SceneKit
import Metal

/// Vues normalisées comme dans un logiciel de CAO (axe vertical fixe, plan jamais retourné).
enum ViewPreset: String, CaseIterable, Identifiable {
    case top = "Dessus", front = "Face", back = "Arrière", left = "Gauche", right = "Droite"
    case isoSE = "Isométrique SE", isoSW = "Isométrique SO", isoNE = "Isométrique NE", isoNW = "Isométrique NO"
    var id: String { rawValue }
    var icon: String {
        switch self {
        case .top: return "square.dashed"
        case .front, .back, .left, .right: return "rectangle"
        default: return "cube"
        }
    }
    /// (lacet, inclinaison) en radians — isométrique réel : 45° / 35,264°.
    var angles: (Float, Float) {
        let iso: Float = 0.61548
        switch self {
        case .top: return (0, .pi / 2)
        case .front: return (0, 0)
        case .back: return (.pi, 0)
        case .right: return (.pi / 2, 0)
        case .left: return (-.pi / 2, 0)
        case .isoSE: return (.pi / 4, iso)
        case .isoSW: return (-.pi / 4, iso)
        case .isoNE: return (3 * .pi / 4, iso)
        case .isoNW: return (-3 * .pi / 4, iso)
        }
    }
    var lateral: Bool { self == .front || self == .back || self == .left || self == .right }
}

struct CameraCommand: Equatable {
    enum Kind: Equatable { case iso, top, front, focus, shelfFront, rotL, rotR, tiltUp, tiltDown, preset(ViewPreset), snapshot, photo }
    var id = UUID()
    var kind: Kind
}

struct CartonSpec: Hashable { var level: Int; var status: Int; var seed: Int; var code: String = ""; var loc: String = ""; var hl: Bool = false; var slot: Int = -1; var stack: Int = 0; var extra: Int = 0; var empty: Bool = false; var kind: String = "" }

struct SceneOptions: Equatable {
    var shadows = true, props = true, bloom = true, labels = true
    var ambiance = 0
    var ceiling: CGFloat = 40
    var quality = 1          // 0 standard · 1 élevée (HDR, SSAO, ombres douces) · 2 photoréaliste
}

/// Vue SceneKit qui signale sa taille à chaque mise en page.
final class PlanSCNView: SCNView {
    var onSize: (CGSize) -> Void = { _ in }
    override func layoutSubviews() { super.layoutSubviews(); onSize(bounds.size) }
}

struct Plan3DView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    @EnvironmentObject var settings: Settings
    @State private var selected: String?
    @State private var command: CameraCommand?
    @State private var face = true          // cible en cours : rack isolé et cadré de face
    @Environment(\.verticalSizeClass) private var vSize
    private var land: Bool { vSize == .compact }
    private var targetIsRack: Bool { nav.highlightZoneId.flatMap { id in store.activeFloor?.zones.first { $0.id == id } }?.isStorage ?? false }
    private var facing: Bool { face && targetIsRack && !edit3D }
    @State private var snapshotImage: SnapshotItem?
    @State private var photo: PTCapture?
    @State private var edit3D = false
    @State private var pendingKind: FurnitureKind?
    @State private var showWallPicker = false
    @State private var editSel: String?
    @State private var showSettings = false
    @State private var imm = false
    @State private var imPlaying = true
    @State private var imWasPlaying = true
    @State private var imProgress = 0.0
    @State private var imSpeed = 1.0
    @State private var imChase = false
    @State private var imSeek = UUID()
    @State private var hudExpanded = false
    @State private var scrubbing = false
    @State private var hudStamp = UUID()
    @State private var ar: Bool                 // guidage en réalité augmentée
    @Binding private var startInAR: Bool        // demandée depuis le plan 2D
    @State private var arNeedsRoute = false

    /// La pièce visée par l'itinéraire / « Voir » : son libellé commence par son emplacement.
    private func isTarget(_ it: BinEntry, zone: Zone) -> Bool {
        guard nav.highlightZoneId == zone.id, !it.loc.isEmpty, let l = nav.highlightLabel, l.hasPrefix(it.loc) else { return false }
        let rest = l.dropFirst(it.loc.count)
        guard let ch = rest.first else { return true }
        if ch.isLetter || ch.isNumber || ch == "-" { return false }
        // « F02D · Écrou frein M3 » : seul le bac de cette pièce s'allume, pas toute l'étagère
        return (!it.designation.isEmpty && rest.contains(it.designation)) || (it.code.count > 1 && rest.contains(it.code))
    }

    private func cartons(for floor: Floor) -> [String: [CartonSpec]] {
        var out: [String: [CartonSpec]] = [:]
        let contents = store.contentsByBin
        for z in floor.zones where z.isStorage && store.binRacks.contains(z.id) {   // bacs gérés à la main
            var list: [CartonSpec] = []
            for b in store.bins(inRack: z.id) {
                guard let li = z.levels.firstIndex(where: { $0.id == b.levelId }) else { continue }
                let its = contents[b.id] ?? [], real = its.compactMap { $0.item }
                let status = its.isEmpty ? 3 : (real.isEmpty || real.allSatisfy { $0.done } ? 1 : (real.contains { !$0.done && $0.qty <= 1 } ? 2 : 0))
                let target = its.first(where: { isTarget($0, zone: z) })
                let first = target ?? its.first
                list.append(CartonSpec(level: li, status: status, seed: b.id.hashValue, code: first?.code ?? b.name, loc: first?.loc ?? "",
                                       hl: target != nil, slot: b.slot, stack: b.stack, extra: max(0, its.count - 1), empty: its.isEmpty, kind: b.kind ?? ""))
            }
            // Pas de bac vide en 3D, sauf s'il en porte un plein (sinon celui du dessus flotterait)
            out[z.id] = list.filter { a in !a.empty || a.kind == "pallet" || list.contains { !$0.empty && $0.level == a.level && $0.slot == a.slot && $0.stack > a.stack } }
        }
        for it in store.items {
            guard let m = store.match(it.loc), m.floor.id == floor.id, !store.binRacks.contains(m.zone.id) else { continue }
            let li = m.level.flatMap { lv in m.zone.levels.firstIndex(where: { $0.id == lv.id }) } ?? 0
            let status = it.done ? 1 : (it.qty <= 1 ? 2 : 0)
            out[m.zone.id, default: []].append(CartonSpec(level: li, status: status, seed: it.id, code: it.code, loc: it.loc, hl: isTarget(BinEntry(it), zone: m.zone)))
        }
        return out
    }

    init(startInAR: Binding<Bool> = .constant(false)) {
        _startInAR = startInAR
        _ar = State(initialValue: startInAR.wrappedValue)
    }

    // Découpé en étapes : au-delà, le compilateur renonce à vérifier l'expression.
    var body: some View {
        withSheets
            .onAppear { let k = ProcessInfo.processInfo.environment["CAP_CAM"]; if k != nil { DispatchQueue.main.asyncAfter(deadline: .now() + 8) { if k == "imm" { startImmersion() } else if k == "ar" { ar = true } else { face = false } } } }
            .onChange(of: nav.legs.count) { _, n in if n == 0 { imm = false; ar = false } }
            .onAppear { if startInAR { startInAR = false; nav.immersive = true } }
            .onChange(of: ar) { _, v in withAnimation(.snappy(duration: 0.35)) { nav.immersive = v } }
            .alert("Aucun itinéraire", isPresented: $arNeedsRoute) { Button("OK", role: .cancel) {} } message: { Text("Lancez d'abord un itinéraire vers une pièce ou un rack : la réalité augmentée affichera son tracé.") }
            .onChange(of: targetKey) { _, _ in face = true }
            .onChange(of: imm) { _, v in withAnimation(.snappy(duration: 0.35)) { nav.immersive = v }; hudExpanded = false }
            .onChange(of: nav.current) { _, _ in if imm { imm = false }; if ar { ar = false } }
            .onDisappear { if nav.immersive { nav.immersive = false } }
            .task(id: hudStamp) { try? await Task.sleep(nanoseconds: 5_000_000_000); if !scrubbing && hudExpanded { withAnimation(.snappy) { hudExpanded = false } } }
            .onChange(of: store.activeFloor?.id) { _, _ in imm = false }
    }

    private var withSheets: some View {
        withToolbar
            .sheet(item: Binding(get: { selected.map { QRItem(text: $0) } }, set: { selected = $0?.text })) { s in
                ZoneSheet(zoneId: s.text).presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
            .fullScreenCover(item: $photo) { PathTraceSheet(capture: $0) }
            .sheet(item: $snapshotImage) { ActivitySheet(items: [$0.image]) }
    }

    private var withToolbar: some View {
        stage
            .navigationTitle("Plan 3D")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button { showSettings = true } label: { Image(systemName: "gearshape") } }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { edit3D.toggle(); editSel = nil; Haptics.tap() } label: { Image(systemName: edit3D ? "pencil.circle.fill" : "pencil.and.ruler") }
                }
                if !nav.legs.isEmpty || nav.highlightZoneId != nil {
                    ToolbarItem(placement: .topBarLeading) { Button("Effacer") { nav.clearRoute() } }
                }
            }
    }

    private var stage: some View {
        GeometryReader { geo in
            if let floor = store.activeFloor {
                if ar { arScreen(floor) } else {
                    mapStage(floor, insets: sceneInsets(geo.safeAreaInsets))
                }
            } else {
                ContentUnavailableView("Aucun plan", systemImage: "cube", description: Text("Importez votre sauvegarde Metifab ou chargez l'exemple dans les Réglages."))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    // MARK: Carte 3D et commandes flottantes
    private func scene(_ floor: Floor, insets: (top: CGFloat, bottom: CGFloat)) -> some View {
        SceneContainer(floor: floor,
                       counts: Dictionary(floor.zones.filter { $0.isRack }.map { ($0.id, store.counts(forRack: $0.id)) }, uniquingKeysWith: { a, _ in a }),
                       cartons: cartons(for: floor),
                       highlight: nav.highlightZoneId,
                       highlightLabel: nav.highlightLabel,
                       highlightLevel: nav.highlightLevelId,
                       legs: nav.legs.filter { $0.floorId == floor.id },
                       opts: SceneOptions(shadows: settings.shadows3D, props: settings.props3D, bloom: settings.bloom3D, labels: settings.showLabels, ambiance: settings.ambiance3D, ceiling: CGFloat(settings.ceilingM * 100 / max(1, settings.unitCm)), quality: settings.quality3D),
                       autoOrbit: settings.autoOrbit,
                       freeOrbit: settings.free3D,
                       ortho: settings.ortho3D,
                       immersive: imm, immPlaying: imPlaying, immSpeed: imSpeed, immChase: imChase, immSeekId: imSeek,
                       immProgress: $imProgress,
                       command: command,
                       onSelect: { selected = $0 },
                       onSnapshot: { snapshotImage = SnapshotItem(image: $0) },
                       onPhoto: { photo = $0 },
                       editMode: edit3D, selectedId: editSel, gridStep: gridStep3D,
                       onEditTap: { editSel = $0 },
                       onMoveCommit: { id, x, y in commitMove(id, x: x, y: y) },
                       face: facing, landscape: land, insets: insets)
    }

    private func mapStage(_ floor: Floor, insets: (top: CGFloat, bottom: CGFloat)) -> some View {
        let legs = nav.legs.filter { $0.floorId == floor.id }
        return ZStack(alignment: .topTrailing) {
            scene(floor, insets: insets)
                .ignoresSafeArea()
                .id(floor.id)
            if !imm && !edit3D { controls(hasRoute: !legs.isEmpty) }
        }
        .overlay(alignment: .topLeading) { if land && !imm && !edit3D { FloorPicker().frame(maxWidth: 340).padding(.top, 10) } }
        .overlay(alignment: .bottom) { if !imm && !edit3D { floatingGuide } }
        .overlay { if imm { Color.clear.contentShape(Rectangle()).onTapGesture { withAnimation(.snappy) { hudExpanded.toggle() }; hudStamp = UUID() } } }
        .overlay(alignment: .top) { if imm { immHUD(legs: legs).transition(.move(edge: .top).combined(with: .opacity)) } }
        .overlay(alignment: .bottom) { if edit3D && !imm { editBar3D(floor).frame(maxWidth: 620).padding(.bottom, land ? 0 : nav.barHeight + 6) } }
        .animation(.snappy(duration: 0.35), value: imm)
    }

    private var targetKey: String { [nav.highlightZoneId, nav.highlightLevelId, nav.highlightLabel].map { $0 ?? "" }.joined(separator: "|") }

    // MARK: Plein écran et réalité augmentée
    /// Bandes couvertes par les commandes : le cadrage du rack se fait dans l'espace libre entre les deux.
    private func sceneInsets(_ safe: EdgeInsets) -> (top: CGFloat, bottom: CGFloat) {
        if imm { return (safe.top + 66, safe.bottom) }
        return PlanHUD.insets(safe: safe, landscape: land, barHeight: nav.barHeight)
    }

    /// Guidage posé sur la carte : une barre compacte, qu'un toucher déplie.
    private var floatingGuide: some View {
        FloatingGuide {
            Text(settings.free3D ? "1 doigt : tourner · 2 doigts : déplacer · pincer : zoom" : "Glisser : déplacer · pincer : zoom · double-tap : cadrer").font(.caption2).foregroundStyle(.secondary)
                .padding(.vertical, 7).padding(.horizontal, 12).glass(16).allowsHitTesting(false)
        }
    }

    private func startAR(hasRoute: Bool) {
        if hasRoute { ar = true } else { arNeedsRoute = true }
    }

    private func arScreen(_ floor: Floor) -> some View {
        let i = nav.legs.firstIndex { $0.floorId == floor.id } ?? 0
        let leg = nav.legs.indices.contains(i) ? nav.legs[i] : nil
        let last = i >= nav.legs.count - 1
        let data = ARPlanData(floorId: floor.id, metres: Float(max(0.1, settings.unitCm) / 100), points: leg?.points ?? [], legTitle: leg?.title ?? "", racks: floor.zones.filter { $0.isRack },
                              target: floor.zones.first { $0.id == nav.highlightZoneId }, levelId: nav.highlightLevelId, label: nav.highlightLabel ?? "Destination", isLastLeg: last)
        return ARGuideScreen(data: data, step: { d in currentStep(legs: leg.map { [$0] } ?? [], dist: d) },
                             nextFloor: last ? nil : { store.activeFloorId = nav.legs[i + 1].floorId }, close: { ar = false })
    }

    // MARK: Édition en 3D
    private var gridStep3D: Double { settings.snapEnabled ? settings.gridSize : 0 }

    private func mutate3D(_ id: String, _ change: (inout Zone) -> Void) {
        guard let f = store.zone(id) else { return }
        var z = f.zone
        store.checkpoint()
        change(&z)
        store.updateZone(z, floorId: f.floor.id)
    }

    /// Valide un déplacement : une ouverture s'accroche au mur le plus proche, un mur emmène ses ouvertures.
    private func commitMove(_ id: String, x: Double, y: Double) {
        guard let f = store.zone(id) else { return }
        let z0 = f.zone
        var z = z0
        z.x = x; z.y = y
        var shifted: [Zone] = []
        if z0.type == "wall", z0.rot == 0 {
            let seg = WallSeg(id: z0.id, rect: CGRect(x: z0.x, y: z0.y, width: z0.w, height: z0.h))
            shifted = Openings.hosted(by: seg, in: f.floor).map { var h = $0; h.x += x - z0.x; h.y += y - z0.y; return h }
        }
        if Openings.isOpening(z0) {
            let centre = CGPoint(x: x + z0.w / 2, y: y + z0.h / 2)
            if let w = Openings.nearest(to: centre, in: Openings.walls(in: f.floor), maxDist: 4 + (z0.type == "lift" ? max(z0.w, z0.h) / 2 : 0)) {
                z = Openings.attach(z0, to: w, centerAlong: Openings.along(centre, w), step: settings.snapEnabled ? settings.gridSize / 2 : nil, others: f.floor.zones, in: f.floor)
            }
        }
        if z.isRack { z = Snap.separate(z, others: f.floor.zones) }
        store.checkpoint()
        store.updateZone(z, floorId: f.floor.id)
        for h in shifted { store.updateZone(h, floorId: f.floor.id) }
        Haptics.tick()
    }

    private func nudge3D(_ id: String, _ dx: Double, _ dy: Double) {
        guard let f = store.zone(id), !f.zone.locked else { return }
        let g = settings.snapEnabled ? settings.gridSize : 1
        commitMove(id, x: f.zone.x + dx * g, y: f.zone.y + dy * g)
    }

    private func currentHeight(_ z: Zone) -> Double {
        if let h = z.height3d, h > 0 { return h }
        if ["wall", "stairs", "lift", "pillar"].contains(z.type) { return settings.ceilingM * 100 / max(1, settings.unitCm) }
        return Furniture.kind(z.type).map { Double($0.height) } ?? 20
    }

    private func requestAdd3D(_ k: FurnitureKind) {
        if Openings.types.contains(k.type), let f = store.activeFloor, !Openings.walls(in: f).isEmpty { pendingKind = k; showWallPicker = true }
        else { addElement(k) }
    }

    private func addElement(_ k: FurnitureKind, wall chosen: WallSeg? = nil) {
        guard let f = store.activeFloor else { return }
        let prefix = k.type == "rack" ? "R" : k.name.prefix(3).uppercased().folding(options: .diacriticInsensitive, locale: .current)
        let id = k.type == "rack" ? store.nextRackName() : store.newZoneId(prefix: prefix)
        let sc = 10 / max(1, settings.unitCm)
        var w = Double(k.w) * sc, h = Double(k.h) * sc
        if k.type == "stairs" { let n = (settings.ceilingM * 100 / 17).rounded(.up); w = 140 / settings.unitCm; h = (n * 28 / settings.unitCm).rounded() }
        let dim = f.dimensions
        let g = settings.snapEnabled ? settings.gridSize : 1
        var z = Zone(id: id, label: id, type: k.type, x: Snap.grid(Double(dim.width) / 2 - w / 2, g), y: Snap.grid(Double(dim.height) / 2 - h / 2, g), w: w, h: h)
        if Openings.types.contains(k.type) {
            let walls = Openings.walls(in: f)
            let wall = chosen ?? editSel.flatMap { sel in walls.first { $0.id == sel } } ?? walls.first { $0.id.hasSuffix(":bottom") } ?? walls.first
            if let wall = wall {
                z = Openings.attach(z, to: wall, centerAlong: Openings.along(CGPoint(x: wall.rect.midX, y: wall.rect.midY), wall), step: nil, others: f.zones, in: f)
            }
        }
        store.addRack(z, floorId: f.id)
        editSel = id
        Haptics.success()
    }

    private func editBar3D(_ floor: Floor) -> some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Menu {
                    ForEach(Furniture.categories, id: \.self) { cat in
                        Section(cat) { ForEach(Furniture.kinds(in: cat)) { k in Button { requestAdd3D(k) } label: { Label(k.name, systemImage: k.icon) } } }
                    }
                } label: {
                    Label("Ajouter", systemImage: "plus").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 14).frame(height: 36).background(Theme.accent, in: Capsule())
                }
                bar3Button("arrow.uturn.backward", enabled: store.canUndo) { store.undo() }
                bar3Button("arrow.uturn.forward", enabled: store.canRedo) { store.redo() }
                bar3Button(settings.snapEnabled ? "magnet.fill" : "magnet", tint: settings.snapEnabled ? Theme.accent : nil) { settings.snapEnabled.toggle() }
                Spacer(minLength: 0)
                Button { edit3D = false; editSel = nil; Haptics.tap() } label: {
                    Text("Terminer").font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(height: 36).background(Color.primary.opacity(0.1), in: Capsule())
                }.buttonStyle(.plain)
            }
            if let id = editSel, let f = store.zone(id) {
                let z = f.zone
                HStack(spacing: 6) {
                    VStack(alignment: .leading, spacing: 0) {
                        Text(z.label).font(.footnote.weight(.semibold)).lineLimit(1)
                        Text(String(format: "%.2f × %.2f m · h %.2f m", settings.metres(z.w), settings.metres(z.h), settings.metres(currentHeight(z))).replacingOccurrences(of: ".", with: ","))
                            .font(.caption2).foregroundStyle(.secondary).monospacedDigit()
                    }
                    Spacer(minLength: 4)
                    Button { selected = id } label: { Image(systemName: "slider.horizontal.3").frame(width: 34, height: 34) }
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        bar3Button("arrow.left") { nudge3D(id, -1, 0) }; bar3Button("arrow.up") { nudge3D(id, 0, -1) }
                        bar3Button("arrow.down") { nudge3D(id, 0, 1) }; bar3Button("arrow.right") { nudge3D(id, 1, 0) }
                        Divider().frame(height: 20)
                        bar3Button("rotate.left") { mutate3D(id) { $0.rot = ($0.rot - settings.rotationStep).truncatingRemainder(dividingBy: 360) } }
                        bar3Button("rotate.right") { mutate3D(id) { $0.rot = ($0.rot + settings.rotationStep).truncatingRemainder(dividingBy: 360) } }
                        if !Openings.isOpening(z) {
                            bar3Button("minus.square") { mutate3D(id) { $0.height3d = max(2, currentHeight($0) - 1) } }
                            bar3Button("plus.square") { mutate3D(id) { $0.height3d = currentHeight($0) + 1 } }
                        }
                        if Openings.isOpening(z) {
                            Menu {
                                ForEach(Openings.walls(in: f.floor), id: \.id) { w in
                                    Button(Openings.name(of: w, in: f.floor)) { mutate3D(id) { $0 = Openings.move($0, to: w, in: f.floor) }; Haptics.success() }
                                }
                            } label: {
                                Image(systemName: "rectangle.split.1x2").font(.system(size: 15, weight: .semibold)).frame(width: 36, height: 36).background(Color.primary.opacity(0.08), in: Circle())
                            }
                        }
                        if Openings.isDoor(z.type) {
                            bar3Button("arrow.left.and.right.righttriangle.left.righttriangle.right") { mutate3D(id) { $0.flipH.toggle() } }
                            bar3Button("arrow.up.and.down.righttriangle.up.righttriangle.down") { mutate3D(id) { $0.flipV.toggle() } }
                        }
                        Divider().frame(height: 20)
                        bar3Button("plus.square.on.square") { duplicate3D(z, f.floor) }
                        bar3Button(z.locked ? "lock.fill" : "lock.open", tint: z.locked ? Theme.warn : nil) { mutate3D(id) { $0.locked.toggle() } }
                        bar3Button("trash", tint: .red) { store.deleteZone(id, floorId: f.floor.id); editSel = nil }
                    }
                }
            } else {
                Text("Touchez un élément pour le sélectionner, puis glissez-le sur le sol pour le déplacer.")
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .tint(Theme.accent)
        .padding(12).glass(22).padding(.horizontal, 10).padding(.bottom, 8)
        .confirmationDialog("Placer sur quel mur ?", isPresented: $showWallPicker, titleVisibility: .visible) {
            if let k = pendingKind {
                ForEach(Openings.walls(in: floor), id: \.id) { w in
                    Button(Openings.name(of: w, in: floor)) { addElement(k, wall: w) }
                }
            }
            Button("Annuler", role: .cancel) {}
        }
    }

    private func bar3Button(_ icon: String, enabled: Bool = true, tint: Color? = nil, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(tint ?? Color.primary)
                .frame(width: 36, height: 36).background(Color.primary.opacity(0.08), in: Circle())
        }.buttonStyle(.plain).disabled(!enabled).opacity(enabled ? 1 : 0.35)
    }

    private func duplicate3D(_ z: Zone, _ floor: Floor) {
        var c = z
        c.id = store.newZoneId(prefix: String(z.id.prefix(3)))
        c.label = c.id
        let g = settings.snapEnabled ? settings.gridSize : 10
        c.x += g * 2; c.y += g * 2
        if Openings.isOpening(z), let w = Openings.host(for: z, in: Openings.walls(in: floor)) {
            c = Openings.attach(c, to: w, centerAlong: Openings.along(z.center, w) + max(z.w, z.h), step: nil, others: floor.zones + [z])
        }
        store.addRack(c, floorId: floor.id)
        editSel = c.id
        Haptics.success()
    }

    private func startImmersion() {
        imProgress = 0; imPlaying = true; imWasPlaying = true; imSeek = UUID(); hudExpanded = false; face = true; imm = true; Haptics.success()
    }

    /// Distance (unités) au début de chaque consigne, pour afficher l'étape en cours.
    private func currentStep(legs: [RouteLeg], dist: Double) -> Router.Step? {
        let steps = Router.steps(legs: legs, unitCm: settings.unitCm, arrival: nav.highlightLabel)
        var legStart: [Double] = []; var acc = 0.0
        for l in legs { legStart.append(acc); acc += Router.length(l.points) }
        var best: Router.Step?
        for s in steps where s.legIndex < legs.count {
            let pts = legs[s.legIndex].points
            let start: Double
            if s.meters == 0 { start = legStart[s.legIndex] + Router.length(pts) }
            else { start = legStart[s.legIndex] + Router.length(Array(pts.prefix(s.segIndex + 1))) }
            if start <= dist + 0.5 { best = s }
        }
        return best ?? steps.first
    }

    /// Lecteur d'immersion discret : une fine pastille en haut (consigne + lecture + fermer).
    /// Un tap sur la scène déploie la timeline et les réglages ; ils se replient seuls après 5 s.
    private func immHUD(legs: [RouteLeg]) -> some View {
        let total = max(1, legs.reduce(0.0) { $0 + Router.length($1.points) })
        let dist = imProgress * total
        let remaining = settings.metres(max(0, total - dist))
        let arrived = imProgress >= 0.999
        let step = currentStep(legs: legs, dist: dist)
        return VStack(spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: arrived ? "mappin.circle.fill" : (step?.icon ?? "figure.walk")).font(.system(size: 18, weight: .bold))
                    .foregroundStyle(arrived ? Theme.highlight : Theme.route).frame(width: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(arrived ? "Arrivé · \(nav.highlightLabel ?? "destination")" : (step?.text ?? "En route")).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(arrived ? "Itinéraire terminé" : "\(String(format: remaining < 10 ? "%.1f" : "%.0f", remaining)) m restants").font(.caption).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                Button {
                    if arrived { imProgress = 0; imSeek = UUID(); imPlaying = true } else { imPlaying.toggle() }
                    Haptics.tap()
                } label: { Image(systemName: imPlaying && !arrived ? "pause.fill" : "play.fill").font(.system(size: 14, weight: .bold)).frame(width: 36, height: 36).background(Theme.route.opacity(0.22), in: Circle()) }
                Button { imm = false; Haptics.tap() } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).frame(width: 36, height: 36).background(Color.primary.opacity(0.1), in: Circle()) }
            }
            .buttonStyle(.plain)
            if hudExpanded {
                Slider(value: $imProgress, in: 0...1) { editing in
                    scrubbing = editing
                    if editing { imWasPlaying = imPlaying; imPlaying = false } else { imPlaying = imWasPlaying && imProgress < 0.999; hudStamp = UUID() }
                }.tint(Theme.route)
                HStack(spacing: 26) {
                    Button { imProgress = 0; imSeek = UUID(); imPlaying = true; Haptics.tap(); hudStamp = UUID() } label: { Image(systemName: "arrow.counterclockwise") }
                    Menu {
                        ForEach([0.5, 1.0, 2.0, 3.0], id: \.self) { v in Button { imSpeed = v; hudStamp = UUID() } label: { Label("\(v == 0.5 ? "0,5" : String(Int(v))) ×", systemImage: imSpeed == v ? "checkmark" : "speedometer") } }
                    } label: { Text("\(imSpeed == 0.5 ? "0,5" : String(Int(imSpeed))) ×").font(.subheadline.weight(.bold)).frame(width: 46, height: 32).background(Color.primary.opacity(0.1), in: Capsule()) }
                    Button { imChase.toggle(); imSeek = UUID(); Haptics.tap(); hudStamp = UUID() } label: { Image(systemName: imChase ? "person.fill.viewfinder" : "eye.fill").foregroundStyle(imChase ? Theme.accent : Color.primary) }
                }.font(.system(size: 17)).buttonStyle(.plain)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .glass(26)
        .overlay(alignment: .bottomLeading) {
            Capsule().fill(Theme.route).frame(height: 3).scaleEffect(x: max(0.001, imProgress), anchor: .leading)
                .padding(.horizontal, 22).padding(.bottom, 4)
        }
        .frame(maxWidth: land ? 430 : .infinity)
        .padding(.horizontal, Theme.margin).padding(.top, 8)
        .animation(.snappy, value: hudExpanded)
    }

    private func controls(hasRoute: Bool) -> some View {
        let stack = land ? AnyLayout(HStackLayout(alignment: .top, spacing: 10)) : AnyLayout(VStackLayout(alignment: .trailing, spacing: 12))
        return stack {
            ControlCluster {
                ClusterButton(icon: "arkit", label: "Réalité augmentée", tint: Theme.accent) { startAR(hasRoute: hasRoute) }
                if hasRoute { ClusterDivider(); ClusterButton(icon: "figure.walk", label: "Immersion dans l'itinéraire", tint: Theme.route) { startImmersion() } }
                if targetIsRack { ClusterDivider(); ClusterButton(icon: face ? "map" : "viewfinder", label: face ? "Vue d'ensemble" : "Vue de face", tint: Color.cyan) { face.toggle() } }
            }
            if !facing { ControlCluster {
                ClusterButton(icon: "rotate.left", label: "Pivoter à gauche de 90°") { command = CameraCommand(kind: .rotL) }
                ClusterDivider()
                ClusterButton(icon: "rotate.right", label: "Pivoter à droite de 90°") { command = CameraCommand(kind: .rotR) }
                if !targetIsRack || land {      // en portrait, la place manque quand une cible est affichée
                ClusterDivider()
                ClusterButton(icon: "chevron.up", label: "Plus de dessus") { command = CameraCommand(kind: .tiltUp) }
                ClusterDivider()
                ClusterButton(icon: "chevron.down", label: "Plus de face") { command = CameraCommand(kind: .tiltDown) }
                }
            } }
            ControlCluster {
                Menu {
                    Section("Vues normalisées") {
                        ForEach([ViewPreset.top, .front, .back, .left, .right]) { p in Button { Haptics.tap(); face = false; command = CameraCommand(kind: .preset(p)) } label: { Label(p.rawValue, systemImage: p.icon) } }
                    }
                    Section("Isométrique") {
                        ForEach([ViewPreset.isoSE, .isoSW, .isoNE, .isoNW]) { p in Button { Haptics.tap(); face = false; command = CameraCommand(kind: .preset(p)) } label: { Label(p.rawValue, systemImage: p.icon) } }
                    }
                    Section("Affichage") {
                        Button { settings.ortho3D.toggle(); Haptics.tap() } label: { Label("Projection orthographique", systemImage: settings.ortho3D ? "checkmark" : "perspective") }
                        Button { settings.autoOrbit.toggle(); Haptics.tap() } label: { Label("Rotation automatique", systemImage: settings.autoOrbit ? "checkmark" : "rotate.3d") }
                        if nav.highlightZoneId != nil { Button { Haptics.tap(); face = false; command = CameraCommand(kind: .focus) } label: { Label("Cadrer la cible", systemImage: "scope") } }
                    }
                } label: { ClusterIcon(icon: "cube.transparent", tint: (settings.ortho3D || settings.autoOrbit) ? Theme.accent : nil) }
                .accessibilityLabel("Vues et affichage")
                ClusterDivider()
                Menu {
                    Button { Haptics.tap(); command = CameraCommand(kind: .photo) } label: { Label("Rendu photo (lancer de rayons)", systemImage: "sparkles") }
                    Button { Haptics.tap(); command = CameraCommand(kind: .snapshot) } label: { Label("Rendu HD", systemImage: "camera.aperture") }
                } label: { ClusterIcon(icon: "camera.aperture") }
                .accessibilityLabel("Rendus")
            }
        }
        .padding(14)
    }

    private func ctl(_ icon: String, _ label: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Image(systemName: icon).font(.system(size: 15, weight: .bold)).frame(width: 38, height: 38).glass(19)
        }.buttonStyle(.plain).accessibilityLabel(label)
    }
}

struct SceneContainer: UIViewRepresentable {
    var floor: Floor
    var counts: [String: (todo: Int, done: Int, low: Int)]
    var cartons: [String: [CartonSpec]]
    var highlight: String?
    var highlightLabel: String?
    var highlightLevel: String?
    var legs: [RouteLeg]
    var opts: SceneOptions
    var autoOrbit: Bool
    var freeOrbit: Bool
    var ortho: Bool
    var immersive: Bool
    var immPlaying: Bool
    var immSpeed: Double
    var immChase: Bool
    var immSeekId: UUID
    @Binding var immProgress: Double
    var command: CameraCommand?
    var onSelect: (String) -> Void
    var onSnapshot: (UIImage) -> Void
    var onPhoto: (PTCapture) -> Void
    var editMode = false
    var selectedId: String? = nil
    var gridStep: Double = 0
    var onEditTap: (String?) -> Void = { _ in }
    var onMoveCommit: (String, Double, Double) -> Void = { _, _, _ in }
    var face = false
    var landscape = false
    var insets: (top: CGFloat, bottom: CGFloat) = (0, 0)

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        // Moteur Metal explicite (SceneKit PBR sur GPU) ; jitter temporel pour un anticrénelage plus fin.
        let v = PlanSCNView(frame: .zero, options: [SCNView.Option.preferredRenderingAPI.rawValue: SCNRenderingAPI.metal.rawValue])
        v.backgroundColor = .black
        v.antialiasingMode = .multisampling4X
        v.isJitteringEnabled = opts.quality >= 1
        v.preferredFramesPerSecond = 60
        v.allowsCameraControl = false
        v.rendersContinuously = true
        let co = context.coordinator
        co.view = v
        v.delegate = co
        v.onSize = { [weak co] s in co?.resized(s) }
        co.installGestures(on: v)
        co.onSelect = onSelect; co.onSnapshot = onSnapshot; co.onPhoto = onPhoto
        co.onEditTap = onEditTap; co.onMoveCommit = onMoveCommit
        co.editMode = editMode; co.gridStep = gridStep; co.selectedId = selectedId
        co.autoOrbit = autoOrbit; co.freeOrbit = freeOrbit; co.ortho = ortho
        co.face = face && highlight != nil; co.landscape = landscape; co.faceId = highlight; co.faceLevel = highlightLevel
        co.insets = insets
        co.rebuild(floor: floor, counts: counts, cartons: cartons, highlight: highlight, level: highlightLevel, label: highlightLabel, legs: legs, opts: opts, resetCamera: true)
        co.signature = signature()
        co.lastHighlight = highlight
        return v
    }

    func updateUIView(_ v: SCNView, context: Context) {
        let co = context.coordinator
        co.onSelect = onSelect; co.onSnapshot = onSnapshot; co.onPhoto = onPhoto
        co.onEditTap = onEditTap; co.onMoveCommit = onMoveCommit
        co.gridStep = gridStep
        if co.editMode != editMode || co.selectedId != selectedId { co.editMode = editMode; co.selectedId = selectedId; co.applySelection() }
        co.autoOrbit = autoOrbit
        if co.freeOrbit != freeOrbit { co.freeOrbit = freeOrbit; if !freeOrbit { co.snapView() } }
        if co.ortho != ortho { co.ortho = ortho; co.refreshCamera() }
        co.immPlaying = immPlaying; co.immSpeed = immSpeed
        let wantFace = face && highlight != nil
        let faceChanged = co.face != wantFace, targetChanged = co.faceId != highlight || co.faceLevel != highlightLevel
        co.face = wantFace; co.landscape = landscape; co.faceId = highlight; co.faceLevel = highlightLevel
        if co.immChase != immChase { co.immChase = immChase }
        let insetsChanged = abs(co.insets.top - insets.top) > 1 || abs(co.insets.bottom - insets.bottom) > 1
        co.insets = insets
        if immersive != co.imm {
            if immersive {
                let b = $immProgress
                co.startImmersion(legs: legs, progress: immProgress, report: { p in b.wrappedValue = p })
                co.lastSeek = immSeekId
            } else { co.stopImmersion() }
        } else if immersive {
            if co.lastSeek != immSeekId { co.lastSeek = immSeekId; co.seek(immProgress) }
            else if !immPlaying && abs(immProgress - co.immProgress) > 0.0005 { co.seek(immProgress) }
        }
        let sig = signature()
        if sig != co.signature {
            co.signature = sig
            co.rebuild(floor: floor, counts: counts, cartons: cartons, highlight: highlight, level: highlightLevel, label: highlightLabel, legs: legs, opts: opts, resetCamera: false)
        }
        if highlight != co.lastHighlight {
            co.lastHighlight = highlight
            if let h = highlight, !wantFace { co.focus(zoneId: h) }
        }
        if !co.imm, faceChanged || (wantFace && (targetChanged || insetsChanged)) {
            co.isolate(wantFace)
            if wantFace { co.frameFace() } else if highlight != nil { co.overview() }
        }
        if let cmd = command, cmd.id != co.lastCommand {
            co.lastCommand = cmd.id
            co.run(cmd.kind, highlight: highlight)
        }
    }

    private func signature() -> String {
        let c = counts.keys.sorted().map { "\($0):\(counts[$0]!.todo)/\(counts[$0]!.done)/\(counts[$0]!.low)" }.joined(separator: ",")
        let k = cartons.keys.sorted().map { "\($0):\(cartons[$0]!.hashValue)" }.joined(separator: ",")
        let l = legs.map { "\($0.points.count)-\(Int(Router.length($0.points)))" }.joined(separator: ",")
        let z = floor.zones.map { "\($0.id)@\($0.x),\($0.y),\($0.w),\($0.h),\($0.rot)\($0.levels.filter { $0.open }.map { $0.id }.joined())" }.joined(separator: ";")
        return "\(floor.id)|\(z)|\(highlight ?? "")|\(highlightLevel ?? "")|\(c)|\(k)|\(l)|\(opts.shadows)\(opts.props)\(opts.bloom)\(opts.labels)\(opts.ambiance)\(opts.ceiling)\(opts.quality)"
    }

    // MARK: - Coordinateur : caméra orbitale maison + sélection
    final class Coordinator: NSObject, SCNSceneRendererDelegate, UIGestureRecognizerDelegate {
        weak var view: SCNView?
        var onSelect: (String) -> Void = { _ in }
        var onSnapshot: (UIImage) -> Void = { _ in }
        var onPhoto: (PTCapture) -> Void = { _ in }
        var ambiance = 0
        var onEditTap: (String?) -> Void = { _ in }
        var onMoveCommit: (String, Double, Double) -> Void = { _, _, _ in }
        var editMode = false
        var selectedId: String?
        var gridStep: Double = 0
        var zones: [String: Zone] = [:]
        private var editPanGR: UIPanGestureRecognizer?
        private var orbitGR: UIPanGestureRecognizer?
        private var dragOff = (x: Float(0), z: Float(0))
        private var dragStart = SCNVector3Zero
        private var dragCur = (x: 0.0, y: 0.0)
        private var dragging = false
        var signature = ""
        var lastHighlight: String?
        var lastCommand: UUID?
        var lastLegs: [RouteLeg] = []
        var autoOrbit = false
        var freeOrbit = false
        var ortho = false
        private var interacting = false
        private var lastTime: TimeInterval = 0

        private var cam: SCNNode?
        private var animNode = SCNNode()
        private var target = SCNVector3(0, 0, 0)
        private var yaw: Float = .pi / 4
        private var pitch: Float = 0.61548
        private var dist: Float = 400
        private var centers: [String: SCNVector3] = [:]
        private var floorCenter = SCNVector3(0, 0, 0)
        private var floorSpan: Float = 400
        // Face au rack
        var face = false
        var insets: (top: CGFloat, bottom: CGFloat) = (0, 0)
        var landscape = false
        var faceId: String?
        var faceLevel: String?
        private var facings: [String: (yaw: Float, both: Bool)] = [:]
        private var heights: [String: Float] = [:]
        private var viewSize = CGSize(width: 360, height: 420)
        private var isolated = false

        func installGestures(on v: SCNView) {
            let orbit = UIPanGestureRecognizer(target: self, action: #selector(orbitPan(_:)))
            orbit.minimumNumberOfTouches = 1; orbit.maximumNumberOfTouches = 1
            let pan = UIPanGestureRecognizer(target: self, action: #selector(movePan(_:)))
            pan.minimumNumberOfTouches = 2; pan.maximumNumberOfTouches = 2
            let pinch = UIPinchGestureRecognizer(target: self, action: #selector(zoom(_:)))
            let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
            let dbl = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:)))
            dbl.numberOfTapsRequired = 2
            tap.require(toFail: dbl)
            let ed = UIPanGestureRecognizer(target: self, action: #selector(editDrag(_:)))
            ed.minimumNumberOfTouches = 1; ed.maximumNumberOfTouches = 1
            editPanGR = ed; orbitGR = orbit
            for g in [orbit, ed, pan, pinch, tap, dbl] as [UIGestureRecognizer] { g.delegate = self; v.addGestureRecognizer(g) }
        }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let v = view else { return true }
            if g === editPanGR || g === orbitGR {
                let onSel = editMode && selectedId != nil && zoneId(at: g.location(in: v)) == selectedId && zones[selectedId ?? ""]?.locked == false
                return g === editPanGR ? onSel : !onSel
            }
            return true
        }

        /// Point du sol (y = 0) sous un point de l'écran.
        private func groundPoint(_ p: CGPoint, _ v: SCNView) -> SCNVector3? {
            let a = v.unprojectPoint(SCNVector3(Float(p.x), Float(p.y), 0)), b = v.unprojectPoint(SCNVector3(Float(p.x), Float(p.y), 1))
            let dy = b.y - a.y
            guard abs(dy) > 1e-6 else { return nil }
            let t = -a.y / dy
            return SCNVector3(a.x + (b.x - a.x) * t, 0, a.z + (b.z - a.z) * t)
        }

        @objc func editDrag(_ g: UIPanGestureRecognizer) {
            guard let v = g.view as? SCNView, editMode, let id = selectedId, let z = zones[id],
                  let node = v.scene?.rootNode.childNode(withName: "zone:\(id)", recursively: true) else { return }
            switch g.state {
            case .began:
                guard let h = groundPoint(g.location(in: v), v) else { return }
                dragOff = (h.x - Float(z.x), h.z - Float(z.y)); dragStart = node.position
                dragCur = (z.x, z.y); dragging = true; interacting = true
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            case .changed:
                guard dragging, let h = groundPoint(g.location(in: v), v) else { return }
                var nx = Double(h.x - dragOff.x), ny = Double(h.z - dragOff.z)
                if gridStep > 0 { nx = (nx / gridStep).rounded() * gridStep; ny = (ny / gridStep).rounded() * gridStep }
                if nx != dragCur.x || ny != dragCur.y { dragCur = (nx, ny); UISelectionFeedbackGenerator().selectionChanged() }
                node.position = SCNVector3(Float(nx + z.w / 2), node.position.y, Float(ny + z.h / 2))
            case .ended:
                if dragging { dragging = false; interacting = false; onMoveCommit(id, dragCur.x, dragCur.y) }
            default:
                if dragging { dragging = false; interacting = false; node.position = dragStart }
            }
        }

        /// Cadre de sélection (boîte translucide + arêtes) autour de l'élément édité.
        func applySelection() {
            guard let root = view?.scene?.rootNode else { return }
            var old: [SCNNode] = []
            root.enumerateChildNodes { n, _ in if n.name == "selbox" { old.append(n) } }
            old.forEach { $0.removeFromParentNode() }
            guard editMode, let id = selectedId, let z = zones[id], let c = root.childNode(withName: "zone:\(id)", recursively: true) else { return }
            let hgt = max(CGFloat(c.boundingBox.max.y), 6)
            let accent = UIColor(red: 0.36, green: 0.64, blue: 1.0, alpha: 1)
            let holder = SCNNode(); holder.name = "selbox"; holder.position = SCNVector3(0, Float(hgt / 2), 0)
            for wire in [false, true] {
                let b = SCNBox(width: CGFloat(z.w) + 0.8, height: hgt + 0.8, length: CGFloat(z.h) + 0.8, chamferRadius: 0)
                let m = SCNMaterial()
                m.lightingModel = .constant; m.isDoubleSided = true; m.writesToDepthBuffer = false
                m.diffuse.contents = wire ? accent : accent.withAlphaComponent(0.16)
                if wire { m.fillMode = .lines }
                b.materials = [m]
                let n = SCNNode(geometry: b); n.renderingOrder = 100
                holder.addChildNode(n)
            }
            c.addChildNode(holder)
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }

        @objc func orbitPan(_ g: UIPanGestureRecognizer) {
            guard let v = g.view, !imm else { return }
            interacting = g.state == .began || g.state == .changed
            let t = g.translation(in: v); g.setTranslation(.zero, in: v)
            if face { slideFace(t); return }
            if freeOrbit {
                yaw -= Float(t.x) * 0.008
                pitch = min(.pi / 2, max(0, pitch + Float(t.y) * 0.006))
            } else {
                // Mode droit : un doigt déplace le plan, la vue reste alignée sur les axes
                let k = dist * 0.0016
                let right = SCNVector3(cos(yaw), 0, -sin(yaw)), fwd = SCNVector3(-sin(yaw), 0, -cos(yaw))
                target.x += -right.x * Float(t.x) * k + fwd.x * Float(t.y) * k
                target.z += -right.z * Float(t.x) * k + fwd.z * Float(t.y) * k
            }
            applyCamera()
        }

        @objc func movePan(_ g: UIPanGestureRecognizer) {
            guard let v = g.view, !imm else { return }
            interacting = g.state == .began || g.state == .changed
            let t = g.translation(in: v); g.setTranslation(.zero, in: v)
            if face { slideFace(t); return }
            let k = dist * 0.0016
            let right = SCNVector3(cos(yaw), 0, -sin(yaw)), fwd = SCNVector3(-sin(yaw), 0, -cos(yaw))
            target.x += -right.x * Float(t.x) * k + fwd.x * Float(t.y) * k
            target.z += -right.z * Float(t.x) * k + fwd.z * Float(t.y) * k
            applyCamera()
        }

        @objc func zoom(_ g: UIPinchGestureRecognizer) {
            guard !imm else { return }
            interacting = g.state == .began || g.state == .changed
            dist = min(floorSpan * max(3, 1.8 * fit), max(face ? 9 : 30, dist / Float(g.scale)))
            g.scale = 1
            applyCamera()
        }

        private func zoneId(at p: CGPoint) -> String? {
            guard let v = view else { return nil }
            let hits = v.hitTest(p, options: [.searchMode: SCNHitTestSearchMode.all.rawValue])
            for h in hits {
                var n: SCNNode? = h.node
                while let node = n {
                    if let name = node.name, name.hasPrefix("zone:") {
                        let zid = String(name.dropFirst(5))
                        if editMode && zones[zid]?.type == "room" { break }
                        return zid
                    }
                    n = node.parent
                }
            }
            return nil
        }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let v = g.view else { return }
            let id = zoneId(at: g.location(in: v))
            if editMode { UIImpactFeedbackGenerator(style: .light).impactOccurred(); onEditTap(id); return }
            if let id = id { UIImpactFeedbackGenerator(style: .light).impactOccurred(); onSelect(id) }
        }

        @objc func doubleTapped(_ g: UITapGestureRecognizer) {
            guard let v = g.view else { return }
            if face { frameFace(); return }
            if let id = zoneId(at: g.location(in: v)) { focus(zoneId: id) }
        }

        // MARK: Caméra
        private func applyCamera() {
            if imm { return }
            let cp = cos(pitch), sp = sin(pitch)
            cam?.position = SCNVector3(target.x + dist * cp * sin(yaw), target.y + dist * sp, target.z + dist * cp * cos(yaw))
            // Vecteur « haut » exact de la caméra orbitale : jamais de roulis, plan toujours à l'endroit (turntable CAO).
            let up = SCNVector3(-sp * sin(yaw), cp, -sp * cos(yaw))
            cam?.look(at: target, up: up, localFront: SCNVector3(0, 0, -1))
            if let c = cam?.camera {
                c.usesOrthographicProjection = ortho
                if ortho { c.orthographicScale = Double(dist) * tan(22.5 * Double.pi / 180) }
            }
        }

        private func animate(target t: SCNVector3, yaw ny: Float, pitch np: Float, dist nd: Float, duration: Double = 0.8) {
            let (t0, y0, p0, d0) = (target, yaw, pitch, dist)
            var dy = ny - y0
            while dy > .pi { dy -= 2 * .pi }
            while dy < -.pi { dy += 2 * .pi }
            animNode.removeAllActions()
            animNode.runAction(.customAction(duration: duration) { [weak self] _, el in
                guard let self = self else { return }
                var k = Float(el / CGFloat(duration)); k = k * k * (3 - 2 * k)
                self.target = SCNVector3(t0.x + (t.x - t0.x) * k, t0.y + (t.y - t0.y) * k, t0.z + (t.z - t0.z) * k)
                self.yaw = y0 + dy * k
                self.pitch = p0 + (np - p0) * k
                self.dist = d0 + (nd - d0) * k
                self.applyCamera()
            })
        }

        /// Rendu HD hors écran (≈ 3200 px, MSAA 4×, mêmes ombres/HDR/SSAO) à partager ou enregistrer.
        func renderHD() {
            guard let v = view, let sc = v.scene, let dev = MTLCreateSystemDefaultDevice() else { return }
            let r = SCNRenderer(device: dev, options: nil)
            r.scene = sc; r.pointOfView = v.pointOfView
            let ar = max(0.2, v.bounds.width / max(1, v.bounds.height))
            let w: CGFloat = 3200
            let img = r.snapshot(atTime: v.sceneTime, with: CGSize(width: w, height: (w / ar).rounded()), antialiasingMode: .multisampling4X)
            onSnapshot(img)
        }

        func run(_ kind: CameraCommand.Kind, highlight: String?) {
            switch kind {
            case .iso: applyPreset(.isoSE)
            case .top: applyPreset(.top)
            case .front: applyPreset(.front)
            case .preset(let p): applyPreset(p)
            case .rotL: animate(target: target, yaw: snappedYaw() - .pi / 2, pitch: pitch, dist: dist, duration: 0.55)
            case .rotR: animate(target: target, yaw: snappedYaw() + .pi / 2, pitch: pitch, dist: dist, duration: 0.55)
            case .tiltUp: animate(target: target, yaw: yaw, pitch: min(.pi / 2, pitch + 0.25), dist: dist, duration: 0.4)
            case .tiltDown: animate(target: target, yaw: yaw, pitch: max(0, pitch - 0.25), dist: dist, duration: 0.4)
            case .snapshot: renderHD()
            case .photo: if let v = view, let cap = PTExtract.capture(view: v, ambiance: ambiance) { onPhoto(cap) }
            case .focus: if let h = highlight { focus(zoneId: h) } else { run(.iso, highlight: nil) }
            case .shelfFront: if highlight != nil { frameFace() } else { run(.iso, highlight: nil) }
            }
        }

        func refreshCamera() { applyCamera() }

        // MARK: Immersion (visite guidée de l'itinéraire à la première personne ou en suivi)
        var imm = false
        var immPlaying = true
        var immSpeed = 1.0
        var immChase = false
        var immProgress = 0.0
        var lastSeek: UUID?
        private var immPath: [SCNVector3] = []
        private var immCum: [Float] = []
        private var immDir = SCNVector3(0, 0, -1)
        private var immInit = false
        private var immTurn: Float = 0          // 0 : en marche · 1 : tourné face au rack
        private var immAvatar: SCNNode?
        var immReport: (Double) -> Void = { _ in }
        private var lastReport: TimeInterval = 0
        var immTotal: Float { immCum.last ?? 0 }

        func startImmersion(legs: [RouteLeg], progress: Double, report: @escaping (Double) -> Void) {
            var pts: [SCNVector3] = []
            for l in legs { for p in l.points {
                let v = SCNVector3(Float(p.x), 0, Float(p.y))
                if let last = pts.last, hypot(v.x - last.x, v.z - last.z) < 0.01 { continue }
                pts.append(v)
            } }
            guard pts.count > 1 else { return }
            var cum: [Float] = [0]
            for i in 1..<pts.count { cum.append(cum[i - 1] + hypot(pts[i].x - pts[i - 1].x, pts[i].z - pts[i - 1].z)) }
            immPath = pts; immCum = cum; immReport = report
            imm = true; immProgress = progress; immInit = false; immTurn = 0
            animNode.removeAllActions()
            isolate(false, animated: false)
            cam?.camera?.usesOrthographicProjection = false
            cam?.camera?.zNear = 0.5
            ensureAvatar()
            immApply(dt: 1)
        }

        func stopImmersion() {
            imm = false
            immAvatar?.removeFromParentNode(); immAvatar = nil
            cam?.camera?.fieldOfView = 45
            cam?.camera?.zNear = 1
            isolate(face, animated: false)
            if face, let p = facePose() { target = p.t; yaw = p.yaw; pitch = facePitch; dist = p.dist }
            applyCamera()
        }

        func seek(_ p: Double) { immProgress = min(1, max(0, p)); immInit = false; if immProgress < 1 { immTurn = 0 }; immApply(dt: 0.016) }

        private func ensureAvatar() {
            guard immAvatar == nil, let root = view?.scene?.rootNode else { return }
            let n = SCNNode()
            let body = SCNCapsule(capRadius: 2.2, height: 9)
            let hl = UIColor(red: 1, green: 0.55, blue: 0.1, alpha: 1)
            let m = SCNMaterial(); m.lightingModel = .physicallyBased; m.diffuse.contents = hl; m.emission.contents = hl.withAlphaComponent(0.6); m.roughness.contents = 0.4
            body.materials = [m]
            let b = SCNNode(geometry: body); b.position = SCNVector3(0, 4.6, 0); n.addChildNode(b)
            let cone = SCNCone(topRadius: 0, bottomRadius: 1.8, height: 4); cone.materials = [m]
            let c = SCNNode(geometry: cone); c.eulerAngles = SCNVector3(Float.pi / 2, 0, 0); c.position = SCNVector3(0, 5, 3.6); n.addChildNode(c)
            root.addChildNode(n); immAvatar = n
        }

        private func immPoint(at d: Float) -> SCNVector3 {
            let total = immTotal
            let n = immPath.count
            if d >= total {
                let a = immPath[n - 2], b = immPath[n - 1]
                let L = max(0.001, immCum[n - 1] - immCum[n - 2]), k = (d - total) / L
                return SCNVector3(b.x + (b.x - a.x) * k, 0, b.z + (b.z - a.z) * k)
            }
            let dd = max(0, d)
            var i = 1
            while i < n - 1 && immCum[i] < dd { i += 1 }
            let seg = max(0.001, immCum[i] - immCum[i - 1]), t = (dd - immCum[i - 1]) / seg
            let a = immPath[i - 1], b = immPath[i]
            return SCNVector3(a.x + (b.x - a.x) * t, 0, a.z + (b.z - a.z) * t)
        }

        private func immApply(dt: Float) {
            guard imm, let camNode = cam, immPath.count > 1 else { return }
            let d = Float(immProgress) * immTotal
            let p = immPoint(at: d)
            let ahead = immPoint(at: d + (immChase ? 22 : 34))
            var dx = ahead.x - p.x, dz = ahead.z - p.z
            let l = hypot(dx, dz)
            if l > 0.001 { dx /= l; dz /= l } else { dx = immDir.x; dz = immDir.z }
            if !immInit { immDir = SCNVector3(dx, 0, dz); immInit = true }
            else {
                let k = 1 - exp(-dt * 4.5)
                var nx = immDir.x + (dx - immDir.x) * k, nz = immDir.z + (dz - immDir.z) * k
                let nl = hypot(nx, nz)
                if nl > 0.001 { nx /= nl; nz /= nl } else { nx = dx; nz = dz }
                immDir = SCNVector3(nx, 0, nz)
            }
            let up = SCNVector3(0, 1, 0), front = SCNVector3(0, 0, -1)
            camNode.camera?.fieldOfView = immChase ? 55 : 72
            if immChase {
                camNode.position = SCNVector3(p.x - immDir.x * 34, 26, p.z - immDir.z * 34)
                camNode.look(at: SCNVector3(p.x + immDir.x * 14, 6, p.z + immDir.z * 14), up: up, localFront: front)
            } else {
                camNode.position = SCNVector3(p.x, 17, p.z)
                camNode.look(at: SCNVector3(p.x + immDir.x * 30, 14.5, p.z + immDir.z * 30), up: up, localFront: front)
            }
            // Arrivée : la caméra pivote d'elle-même face au rack et le reste s'efface
            let arrived = immProgress >= 0.999
            let pose = arrived ? facePose() : nil
            if arrived != isolated, !arrived || pose != nil { isolate(arrived) }
            immTurn = pose != nil ? min(1, immTurn + dt / 1.3) : 0
            if let f = pose {
                let k = immTurn * immTurn * (3 - 2 * immTurn), a = camNode.position
                let look = immChase ? SCNVector3(p.x + immDir.x * 14, 6, p.z + immDir.z * 14) : SCNVector3(p.x + immDir.x * 30, 14.5, p.z + immDir.z * 30)
                let cp = cos(facePitch) * f.dist
                let b = SCNVector3(f.t.x + cp * sin(f.yaw), f.t.y + sin(facePitch) * f.dist, f.t.z + cp * cos(f.yaw))
                func mix(_ u: SCNVector3, _ v: SCNVector3) -> SCNVector3 { SCNVector3(u.x + (v.x - u.x) * k, u.y + (v.y - u.y) * k, u.z + (v.z - u.z) * k) }
                camNode.position = mix(a, b)
                camNode.look(at: mix(look, f.t), up: up, localFront: front)
                let fov: CGFloat = immChase ? 55 : 72
                camNode.camera?.fieldOfView = fov + (45 - fov) * CGFloat(k)
            }
            immAvatar?.position = SCNVector3(p.x, 0, p.z)
            immAvatar?.isHidden = !immChase || arrived
            immAvatar?.eulerAngles = SCNVector3(0, atan2(immDir.x, immDir.z), 0)
        }
        private func snappedYaw() -> Float { (yaw / (.pi / 4)).rounded() * (.pi / 4) }

        private func applyPreset(_ p: ViewPreset) {
            let (y, pt) = p.angles
            let t = SCNVector3(floorCenter.x, p.lateral ? 16 : 0, floorCenter.z)
            animate(target: t, yaw: y, pitch: pt, dist: floorSpan * (p == .top ? 1.15 : p.lateral ? 1.1 : 1.25) * fit)
        }

        /// Remet la vue d'aplomb (alignée sur les axes) quand on quitte la rotation libre.
        func snapView() { animate(target: target, yaw: snappedYaw(), pitch: min(.pi / 2, max(0, pitch)), dist: dist, duration: 0.5) }

        /// Cadrage exactement de face : toute la largeur du rack, centrée sur l'étagère visée, hors des boutons.
        private func facePose() -> (t: SCNVector3, yaw: Float, dist: Float)? {
            guard let id = faceId, let z = zones[id], z.isStorage, let c = centers[id], let f = facings[id] else { return nil }
            var ny = f.yaw
            if f.both, let l = lastLegs.last, l.points.count > 1 {      // deux allées : celle par où l'on arrive
                let p = l.points[l.points.count - 2]
                if (Float(p.x) - c.x) * sin(ny) + (Float(p.y) - c.z) * cos(ny) < 0 { ny += .pi }
            }
            let L = Float(max(z.w, z.h)), depth = Float(min(z.w, z.h)), H = heights[id] ?? 32, n = Float(max(1, z.levels.count))
            let vw = Float(max(1, viewSize.width)), vh = Float(max(1, viewSize.height))
            let side: Float = imm || landscape ? 0 : 66                                   // boutons de droite
            let top = Float(insets.top), low = Float(insets.bottom), free = max(80, vh - top - low)      // espace libre entre les commandes
            // unités visibles : largeur utile = rack + marge, et au moins deux étagères en hauteur
            var upp = max(L * 1.06 / max(1, vw - side), (H - 3) / n * 2.1 / free)
            let whole = (H + 3) / free
            if whole > upp, whole < upp * 1.35 { upp = whole }      // presque tout le rack tient : autant le montrer en entier
            let visH = upp * vh, room = upp * free
            let idx = Float(z.levels.firstIndex { $0.id == faceLevel } ?? 0)
            let lo = room / 2 - 2.5, hi = H + 2 - room / 2
            let mid = lo > hi ? H / 2 : min(hi, max(lo, 3 + (idx + 0.42) * (H - 3) / n))
            let y = mid + upp * (top - low) / 2
            let shift = upp * side / 2
            let t = SCNVector3(c.x + sin(ny) * depth / 2 + cos(ny) * shift, y, c.z + cos(ny) * depth / 2 - sin(ny) * shift)
            return (t, ny, visH / 2 / tan(22.5 * .pi / 180))
        }
        private let facePitch: Float = 0.05

        func frameFace(duration: Double = 0.9) {
            guard let p = facePose() else { return }
            animate(target: p.t, yaw: p.yaw, pitch: facePitch, dist: p.dist, duration: duration)
        }

        /// Première mise en page, passage en plein écran ou rotation de l'iPhone : on recadre.
        func resized(_ s: CGSize) {
            guard s.width > 1, s.height > 1, s != viewSize else { return }
            let before = fit
            viewSize = s
            if face && !imm { frameFace(duration: 0.3) }
            else if !imm { dist *= fit / before; applyCamera() }
        }

        /// Retour à la vue d'ensemble du plan et du tracé.
        func overview() { animate(target: floorCenter, yaw: .pi / 4, pitch: 0.61548, dist: floorSpan * 1.25 * fit) }
        /// Recul nécessaire pour que le plan tienne en largeur : la carte plein écran est bien plus haute que large en portrait.
        private var fit: Float { max(1, 1.1 * Float(viewSize.height / max(1, viewSize.width))) }

        /// Un doigt fait glisser la vue le long du rack et entre les étagères, sans jamais quitter la face.
        private func slideFace(_ d: CGPoint) {
            guard let id = faceId, let z = zones[id], let c = centers[id] else { return }
            animNode.removeAllActions()
            let k = 2 * dist * tan(22.5 * .pi / 180) / Float(max(1, viewSize.height))
            let rx = cos(yaw), rz = -sin(yaw), half = Float(max(z.w, z.h)) / 2 + 3
            let u = (target.x - c.x) * rx + (target.z - c.z) * rz
            let nu = min(half, max(-half, u - Float(d.x) * k))
            target.x += rx * (nu - u); target.z += rz * (nu - u)
            target.y = min((heights[id] ?? 32) + 2, max(1, target.y + Float(d.y) * k))
            applyCamera()
        }

        /// N'affiche que le rack visé et le sol : les autres racks, murs, objets, tracé et repères disparaissent en fondu.
        func isolate(_ on: Bool, animated: Bool = true) {
            guard on != isolated || !animated, let root = view?.scene?.rootNode else { return }
            isolated = on
            var list: [SCNNode] = []
            root.enumerateChildNodes { n, _ in
                guard let nm = n.name else { return }
                if nm == "route" || nm == "pin" || nm == "nameplate" || (nm.hasPrefix("zone:") && nm != "zone:\(faceId ?? "")") { list.append(n) }
            }
            for n in list {
                n.removeAction(forKey: "iso")
                if !animated { n.opacity = on ? 0 : 1; n.isHidden = on; continue }
                if on { n.runAction(.sequence([.fadeOut(duration: 0.35), .run { $0.isHidden = true }]), forKey: "iso") }
                else { n.isHidden = false; n.runAction(.fadeIn(duration: 0.35), forKey: "iso") }
            }
            if !animated || !on { return }
            root.childNode(withName: "zone:\(faceId ?? "")", recursively: true).map { $0.isHidden = false; $0.opacity = 1 }
        }

        func focus(zoneId: String) {
            guard let c = centers[zoneId] else { return }
            animate(target: c, yaw: yaw, pitch: max(0.6, pitch), dist: min(dist, zones[zoneId].map { $0.isStorage ? max(90, Float(max($0.w, $0.h)) * 3) : 170 } ?? 170))
        }

        func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
            let dt = lastTime == 0 ? 0 : Float(time - lastTime)
            lastTime = time
            if imm {
                let step = dt < 0.2 ? dt : 0
                if immPlaying && immProgress < 1 {
                    immProgress = min(1, immProgress + Double(step) * immSpeed * 22 / Double(max(1, immTotal)))
                }
                immApply(dt: step)
                if time - lastReport > 0.1 || immProgress >= 1 { lastReport = time; let p = immProgress; DispatchQueue.main.async { [weak self] in self?.immReport(p) } }
                return
            }
            if autoOrbit && !face && !interacting && dt < 0.2 { yaw += dt * 0.18; applyCamera() }
        }

        // MARK: Construction de la scène
        func rebuild(floor: Floor, counts: [String: (todo: Int, done: Int, low: Int)], cartons: [String: [CartonSpec]],
                     highlight: String?, level: String?, label: String?, legs: [RouteLeg], opts: SceneOptions, resetCamera: Bool) {
            guard let v = view else { return }
            let b = SceneBuilder(floor: floor, counts: counts, cartons: cartons, highlight: highlight, level: level, label: label, legs: legs, opts: opts)
            let scene = b.build()
            ambiance = opts.ambiance
            lastLegs = legs
            zones = Dictionary(floor.zones.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            centers = b.centers
            facings = [:]; heights = [:]
            for z in floor.zones where z.isStorage { facings[z.id] = b.facing(z); heights[z.id] = Float(b.zoneHeight(z)) }
            floorCenter = SCNVector3(Float(b.W / 2), 0, Float(b.D / 2))
            floorSpan = Float(max(b.W, b.D))
            animNode = SCNNode(); scene.rootNode.addChildNode(animNode)
            let camNode = SCNNode()
            let cam = SCNCamera()
            cam.zNear = 1; cam.zFar = Double(max(8000, floorSpan * 8)); cam.fieldOfView = 45
            cam.wantsHDR = opts.bloom || opts.quality >= 1
            if opts.bloom { cam.bloomIntensity = 0.55; cam.bloomThreshold = 0.88; cam.bloomBlurRadius = 12 }
            if opts.quality >= 1 {      // post-traitement Metal : occlusion ambiante écran, exposition, contraste
                cam.screenSpaceAmbientOcclusionIntensity = opts.quality >= 2 ? 1.6 : 1.0
                cam.screenSpaceAmbientOcclusionRadius = 8
                cam.screenSpaceAmbientOcclusionBias = 0.03
                cam.screenSpaceAmbientOcclusionDepthThreshold = 0.2
                cam.screenSpaceAmbientOcclusionNormalThreshold = 0.3
                cam.contrast = 0.12; cam.saturation = 1.08
                cam.exposureOffset = 0.1
            }
            if opts.quality >= 2 {
                cam.grainIntensity = 0.06; cam.grainScale = 1.2
                cam.bloomIntensity = 0.55; cam.bloomThreshold = 0.9
            }
            cam.vignettingIntensity = 0.35; cam.vignettingPower = 1
            camNode.camera = cam
            scene.rootNode.addChildNode(camNode)
            self.cam = camNode
            if resetCamera || dist < 1 {
                target = floorCenter; target.y = 4; yaw = ProcessInfo.processInfo.environment["CAP_YAW"] == "1" ? 3.6 : 0.6; pitch = 0.42; dist = floorSpan * 0.8 * fit
            }
            v.scene = scene
            v.pointOfView = camNode
            applyCamera()
            applySelection()
            isolated = false
            if face && !imm { isolate(true, animated: false); if resetCamera, let p = facePose() { target = p.t; yaw = p.yaw; pitch = facePitch; dist = p.dist; applyCamera() } }
            if imm { immAvatar = nil; ensureAvatar(); immInit = false; immApply(dt: 1) }
        }
    }
}

// MARK: - Générateur de scène réaliste (PBR, ombres, accessoires)
struct SceneBuilder {
    let floor: Floor
    let counts: [String: (todo: Int, done: Int, low: Int)]
    let cartons: [String: [CartonSpec]]
    let highlight: String?
    let highlightLevel: String?
    let label: String?
    let legs: [RouteLeg]
    let opts: SceneOptions

    var W: CGFloat { CGFloat(floor.dimensions.width) }
    var D: CGFloat { CGFloat(floor.dimensions.height) }
    private(set) var centers: [String: SCNVector3] = [:]
    private var wallSegs: [WallSeg] { Openings.walls(in: floor) }

    init(floor: Floor, counts: [String: (todo: Int, done: Int, low: Int)], cartons: [String: [CartonSpec]],
         highlight: String?, level: String?, label: String?, legs: [RouteLeg], opts: SceneOptions) {
        self.floor = floor; self.counts = counts; self.cartons = cartons; self.highlight = highlight; self.highlightLevel = level; self.label = label; self.legs = legs; self.opts = opts
        var c: [String: SCNVector3] = [:]
        for z in floor.zones { c[z.id] = SCNVector3(Float(z.x + z.w / 2), Float(16), Float(z.y + z.h / 2)) }
        centers = c
    }

    static let heights: [String: CGFloat] = ["rack": 32, "wall": 40, "door": 22, "doubledoor": 22, "stairs": 40, "bench": 10, "lift": 40, "cart": 14,
                                            "compressor": 20, "palletjack": 8, "pallet": 6, "carton": 14, "forklift": 26, "cabinet": 30,
                                            "dockdoor": 30, "window": 18, "computer": 6]

    // Helpers
    func v3(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> SCNVector3 { SCNVector3(Float(x), Float(y), Float(z)) }

    func pbr(_ c: UIColor, metal: CGFloat = 0.1, rough: CGFloat = 0.6, emissive: UIColor? = nil, alpha: CGFloat = 1) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = c.withAlphaComponent(alpha)
        m.metalness.contents = metal
        m.roughness.contents = rough
        if let e = emissive { m.emission.contents = e }
        if alpha < 1 { m.isDoubleSided = true; m.transparencyMode = .dualLayer; m.writesToDepthBuffer = false }
        return m
    }

    func box(_ w: CGFloat, _ h: CGFloat, _ l: CGFloat, _ m: SCNMaterial, chamfer: CGFloat = 0.25) -> SCNNode {
        let g = SCNBox(width: w, height: h, length: l, chamferRadius: min(chamfer, min(w, h, l) / 2.5))
        g.materials = [m]
        return SCNNode(geometry: g)
    }

    private static var labelCache: [String: UIImage] = [:]

    /// Étiquette du bac : « CODE ARTICLE », code-barres Code 128 lisible, code en gros.
    /// Un seul contexte, sans carte graphique : dessiner les codes-barres ne fait plus attendre l'affichage.
    private static let barcodeContext = CIContext(options: [.useSoftwareRenderer: true])
    static func labelImage(_ code: String, extra: Int = 0, loc: String = "") -> UIImage {
        let key = "\(code)|\(extra)|\(loc)"
        if let i = labelCache[key] { return i }
        let w: CGFloat = 640, h = (w * CGFloat(CrateData.labelH / CrateData.labelW)).rounded()
        var bars: UIImage?
        if let data = code.data(using: .ascii), let f = CIFilter(name: "CICode128BarcodeGenerator") {
            f.setValue(data, forKey: "inputMessage"); f.setValue(0, forKey: "inputQuietSpace")
            if let o = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 4, y: 4)), let cg = barcodeContext.createCGImage(o, from: o.extent) { bars = UIImage(cgImage: cg) }
        }
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        let img = UIGraphicsImageRenderer(size: CGSize(width: w, height: h), format: fmt).image { ctx in
            let g = ctx.cgContext
            UIColor(white: 0.97, alpha: 1).setFill(); g.fill(CGRect(x: 0, y: 0, width: w, height: h))
            if !loc.isEmpty {      // en itinéraire : code en haut, emplacement en blanc sur bandeau bleu
                func fit(_ t: String, _ r: CGRect, _ color: UIColor, _ weight: UIFont.Weight) {
                    let at: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: r.height * 0.92, weight: weight), .foregroundColor: color]
                    let z = (t as NSString).size(withAttributes: at), k = min(1, r.width / max(1, z.width))
                    g.saveGState(); g.translateBy(x: r.midX - z.width * k / 2, y: r.midY - z.height / 2); g.scaleBy(x: k, y: 1)
                    (t as NSString).draw(at: .zero, withAttributes: at)
                    g.restoreGState()
                }
                routeBlue.setFill(); g.fill(CGRect(x: 0, y: h * 0.54, width: w, height: h * 0.46))
                fit(code, CGRect(x: 20, y: h * 0.03, width: w - 40, height: h * 0.49), .black, .bold)
                fit(loc + (extra > 0 ? "  +\(extra)" : ""), CGRect(x: 20, y: h * 0.56, width: w - 40, height: h * 0.42), .white, .heavy)
                return
            }
            let orange = UIColor(red: 0.85, green: 0.35, blue: 0.0, alpha: 1)
            let small: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: h * 0.15, weight: extra > 0 ? .heavy : .medium), .foregroundColor: extra > 0 ? orange : UIColor.black]
            ((extra > 0 ? "+\(extra) ARTICLE\(extra > 1 ? "S" : "")" : "CODE ARTICLE") as NSString).draw(at: CGPoint(x: 24, y: h * 0.10), withAttributes: small)
            g.interpolationQuality = .none
            bars?.draw(in: CGRect(x: w * 0.50, y: h * 0.08, width: w * 0.46, height: h * 0.30))
            let big: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: h * 0.50, weight: .bold), .foregroundColor: UIColor.black]
            let ts = (code as NSString).size(withAttributes: big)
            let k = min(1.25, (w - 48) / max(1, ts.width))
            g.saveGState(); g.translateBy(x: 24, y: h * 0.68 - ts.height / 2); g.scaleBy(x: k, y: 1)
            (code as NSString).draw(at: .zero, withAttributes: big)
            g.restoreGState()
        }
        labelCache[key] = img
        return img
    }

    private static func decodeMesh(_ v: String, _ i: String) -> SCNGeometry {
        let vd = Data(base64Encoded: v) ?? Data(), idx = Data(base64Encoded: i) ?? Data()
        func u16(_ d: Data, _ k: Int) -> UInt16 { UInt16(d[k * 2]) | (UInt16(d[k * 2 + 1]) << 8) }
        var pos: [SCNVector3] = [], nor: [SCNVector3] = []
        for n in 0..<(vd.count / 12) {
            var c = [Float](repeating: 0, count: 6)
            for k in 0..<6 { c[k] = Float(Int16(bitPattern: u16(vd, n * 6 + k))) }
            pos.append(SCNVector3(c[0] / 100, c[1] / 100, c[2] / 100))
            nor.append(SCNVector3(c[3] / 32000, c[4] / 32000, c[5] / 32000))
        }
        let ind: [UInt16] = (0..<(idx.count / 2)).map { u16(idx, $0) }
        return SCNGeometry(sources: [SCNGeometrySource(vertices: pos), SCNGeometrySource(normals: nor)],
                           elements: [SCNGeometryElement(indices: ind, primitiveType: .triangles)])
    }
    private static let crateNear = decodeMesh(CrateData.vertices, CrateData.indices)
    private static let crateFar = decodeMesh(CrateData.farVertices, CrateData.farIndices)

    /// Modèle du bac (mm), partagé par tous les bacs ; version légère quand il est petit à l'écran.
    func crateGeometry(_ m: SCNMaterial) -> SCNGeometry {
        let far = SceneBuilder.crateFar.copy() as! SCNGeometry; far.materials = [m]
        let g = SceneBuilder.crateNear.copy() as! SCNGeometry; g.materials = [m]
        g.levelsOfDetail = [SCNLevelOfDetail(geometry: far, screenSpaceRadius: 14)]
        return g
    }

    static let routeBlue = UIColor(red: 0.04, green: 0.40, blue: 1.0, alpha: 1)

    /// Palette sous le rack ou sur une étagère, de la même profondeur que le rack, chargée de cartons si elle contient des articles, avec l'étiquette de l'emplacement.
    private func palletInRack(_ bc: SCNNode, _ sp: CartonSpec, x: CGFloat, w: CGFloat, D d: CGFloat, base: CGFloat, room: CGFloat, sgn: CGFloat, both: Bool, guiding: Bool) {
        let node = SCNNode()
        put(node, x, base, 0, to: bc)
        euroPallet(node, w, d)
        let load: CGFloat = sp.empty ? 0 : max(1.2, min(11, room * 0.86 - 1.44))
        if load > 0 { cartonLayers(node, w - 0.3, d - 0.3, from: 1.44, height: load, jitter: 0.4, ragged: false) }
        let lm = SCNMaterial(); lm.lightingModel = guiding ? .constant : .physicallyBased
        lm.diffuse.contents = SceneBuilder.labelImage(sp.empty ? "PALETTE" : sp.code, extra: sp.extra, loc: guiding ? sp.loc : "")
        lm.roughness.contents = 0.8; lm.diffuse.mipFilter = .linear; lm.diffuse.maxAnisotropy = 8
        let lw: CGFloat = load > 0 ? min(3.6, w * 0.55) : 2.4
        let faces: [CGFloat] = both ? [1, -1] : [sgn]
        for s in faces {
            let g = SCNPlane(width: lw, height: lw * 0.38); g.materials = [lm]
            let n = SCNNode(geometry: g); n.eulerAngles = v3(0, s < 0 ? .pi : 0, 0)
            put(n, 0, load > 0 ? 1.44 + load * 0.5 : 0.72, s * (d / 2 + 0.03), to: node)
        }
        if sp.hl { addOutline(to: bc, x: x, y: base, z: 0, size: (w, 1.44 + load, d), faces: faces) }
    }

    /// Contour cyan du bac visé : un trait fin qui épouse la façade et le rebord supérieur.
    func addOutline(to parent: SCNNode, x: CGFloat, y: CGFloat, z: CGFloat, size: (w: CGFloat, h: CGFloat, d: CGFloat), faces: [CGFloat]) {
        let m = SCNMaterial(); m.lightingModel = .constant; m.isDoubleSided = true
        m.diffuse.contents = UIColor(red: 0.0, green: 0.90, blue: 1.0, alpha: 1)
        let o = SCNNode(); o.position = v3(x, y, z)
        func ring(_ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> SCNNode {
            let t: CGFloat = 0.075      // 7,5 mm
            let p = UIBezierPath(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerRadius: r)
            p.append(UIBezierPath(roundedRect: CGRect(x: -w / 2 + t, y: -h / 2 + t, width: w - 2 * t, height: h - 2 * t), cornerRadius: max(0.01, r - t)))
            p.usesEvenOddFillRule = true; p.flatness = 0.01
            let g = SCNShape(path: p, extrusionDepth: 0.05); g.materials = [m]
            let n = SCNNode(geometry: g); n.castsShadow = false
            return n
        }
        for s in faces { put(ring(size.w + 0.06, size.h + 0.04, 0.14), 0, size.h / 2 + 0.02, s * (size.d / 2 + 0.05), to: o) }
        let rim = ring(size.w + 0.06, size.d + 0.1, 0.2); rim.eulerAngles = v3(-.pi / 2, 0, 0)
        put(rim, 0, size.h + 0.03, 0, to: o)
        o.runAction(.repeatForever(.sequence([.fadeOpacity(to: 0.6, duration: 0.8), .fadeOpacity(to: 1, duration: 0.8)])))
        parent.addChildNode(o)
    }

    func put(_ n: SCNNode, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat, to p: SCNNode) { n.position = v3(x, y, z); p.addChildNode(n) }

    private func gradient(_ top: UIColor, _ bottom: UIColor, size: CGSize) -> UIImage {
        UIGraphicsImageRenderer(size: size).image { ctx in
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [top.cgColor, bottom.cgColor] as CFArray, locations: [0, 1])!
            ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
        }
    }

    private func concrete() -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256)).image { ctx in
            let c = ctx.cgContext
            UIColor(red: 0.17, green: 0.18, blue: 0.22, alpha: 1).setFill(); c.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
            var rng = SystemRandomNumberGenerator()
            for _ in 0..<1400 {
                let x = CGFloat.random(in: 0..<256, using: &rng), y = CGFloat.random(in: 0..<256, using: &rng)
                UIColor(white: CGFloat.random(in: 0.1...0.35, using: &rng), alpha: 0.18).setFill()
                c.fill(CGRect(x: x, y: y, width: 2, height: 2))
            }
            UIColor(white: 1, alpha: 0.10).setStroke(); c.setLineWidth(2)
            c.stroke(CGRect(x: 1, y: 1, width: 254, height: 254))
        }
    }

    func build() -> SCNScene {
        let scene = SCNScene()
        let amb = opts.ambiance
        let top: UIColor, bottom: UIColor
        switch amb {
        case 1: top = UIColor(red: 0.45, green: 0.68, blue: 0.95, alpha: 1); bottom = UIColor(red: 0.86, green: 0.92, blue: 0.98, alpha: 1)
        case 2: top = UIColor(red: 0.01, green: 0.02, blue: 0.06, alpha: 1); bottom = UIColor(red: 0.04, green: 0.05, blue: 0.10, alpha: 1)
        default: top = UIColor(red: 0.03, green: 0.04, blue: 0.07, alpha: 1); bottom = UIColor(red: 0.12, green: 0.14, blue: 0.20, alpha: 1)
        }
        scene.background.contents = gradient(top, bottom, size: CGSize(width: 8, height: 512))
        scene.lightingEnvironment.contents = gradient(amb == 1 ? UIColor(white: 0.95, alpha: 1) : UIColor(white: 0.55, alpha: 1),
                                                      amb == 2 ? UIColor(white: 0.05, alpha: 1) : UIColor(white: 0.18, alpha: 1), size: CGSize(width: 256, height: 128))
        scene.lightingEnvironment.intensity = amb == 1 ? 1.3 : (amb == 2 ? 0.35 : 0.8)

        let world = SCNNode(); scene.rootNode.addChildNode(world)

        // Lumières
        let sun = SCNNode(); sun.light = SCNLight(); sun.light?.type = .directional
        sun.light?.intensity = amb == 1 ? 1700 : (amb == 2 ? 260 : 1100)
        sun.light?.color = amb == 2 ? UIColor(red: 0.6, green: 0.7, blue: 1, alpha: 1) : UIColor(red: 1, green: 0.96, blue: 0.9, alpha: 1)
        sun.light?.castsShadow = opts.shadows
        sun.light?.shadowMode = .deferred
        sun.light?.shadowRadius = opts.quality >= 2 ? 9 : (opts.quality == 1 ? 7 : 5)
        sun.light?.shadowSampleCount = opts.quality >= 2 ? 32 : (opts.quality == 1 ? 16 : 8)
        sun.light?.automaticallyAdjustsShadowProjection = true
        sun.light?.shadowColor = UIColor(white: 0, alpha: 0.55)
        let sm: CGFloat = opts.quality >= 1 ? 4096 : 2048
        sun.light?.shadowMapSize = CGSize(width: sm, height: sm)
        sun.position = v3(W / 2 + 220, 700, D / 2 + 260)
        sun.look(at: v3(W / 2, 0, D / 2))
        scene.rootNode.addChildNode(sun)
        let ambient = SCNNode(); ambient.light = SCNLight(); ambient.light?.type = .ambient
        ambient.light?.intensity = amb == 1 ? 500 : (amb == 2 ? 80 : 280)
        scene.rootNode.addChildNode(ambient)
        if amb == 2 {
            let cols = max(1, Int(W / 110)), rows = max(1, Int(D / 110))
            for i in 0..<cols { for j in 0..<rows where i * rows + j < 8 {
                let o = SCNNode(); o.light = SCNLight(); o.light?.type = .omni
                o.light?.intensity = 520; o.light?.color = UIColor(red: 1, green: 0.85, blue: 0.6, alpha: 1)
                o.light?.attenuationEndDistance = 220
                o.position = v3((CGFloat(i) + 0.5) * W / CGFloat(cols), 60, (CGFloat(j) + 0.5) * D / CGFloat(rows))
                scene.rootNode.addChildNode(o)
            } }
        }

        // Sol
        let gm = pbr(.white, metal: 0, rough: 0.85)
        gm.diffuse.contents = concrete()
        gm.diffuse.wrapS = .repeat; gm.diffuse.wrapT = .repeat
        gm.diffuse.contentsTransform = SCNMatrix4MakeScale(Float(W / 24), Float(D / 24), 1)
        let ground = box(W + 6, 1.5, D + 6, gm, chamfer: 0)
        put(ground, W / 2, -0.75, D / 2, to: world)

        for z in floor.zones { world.addChildNode(buildZone(z)) }
        let route = SCNNode(); route.name = "route"; world.addChildNode(route)
        addRoute(to: route)
        return scene
    }

    // MARK: Zones
    func zoneHeight(_ z: Zone) -> CGFloat { (z.height3d.flatMap { $0 > 0 ? $0 : nil }).map { CGFloat($0) } ?? defaultHeight(z.type) }
    /// Direction de la face allée d'un rack (angle de caméra) ; `both` = accessible des deux côtés.
    func facing(_ z: Zone) -> (yaw: Float, both: Bool) {
        if !z.isRack { return stowFacing(z) }
        var z2 = z, extra: CGFloat = 0
        if z.h > z.w {
            z2.w = z.h; z2.h = z.w; z2.x = z.x + z.w / 2 - z2.w / 2; z2.y = z.y + z.h / 2 - z2.h / 2; extra = .pi / 2
        }
        let s = aisleSides(z2, extra: extra)
        return (Float(-CGFloat(z.rot) * .pi / 180 + extra) + (s.front < 0 ? .pi : 0), s.back)
    }
    private func defaultHeight(_ t: String) -> CGFloat {
        if ["wall", "stairs", "lift", "pillar"].contains(t) { return opts.ceiling }
        return Furniture.kind(t).map { CGFloat($0.height) } ?? SceneBuilder.heights[t] ?? 20
    }

    private func buildZone(_ z: Zone) -> SCNNode {
        let zw = CGFloat(z.w), zh = CGFloat(z.h)
        let container = SCNNode()
        container.name = "zone:\(z.id)"
        container.position = v3(CGFloat(z.x) + zw / 2, 0, CGFloat(z.y) + zh / 2)
        container.eulerAngles = v3(0, -CGFloat(z.rot) * .pi / 180, 0)
        let isHL = highlight == z.id
        let height = zoneHeight(z)
        let hl = UIColor(red: 1, green: 0.55, blue: 0.1, alpha: 1)

        switch z.type {
        case "room": room(z, container)
        case "rack":
            if z.h > z.w {      // grand axe selon Z : on dessine le rack « couché » pour que les faces allée soient les grands côtés
                var z2 = z; z2.w = z.h; z2.h = z.w
                z2.x = z.x + z.w / 2 - z2.w / 2; z2.y = z.y + z.h / 2 - z2.h / 2
                let inner = SCNNode(); inner.eulerAngles = v3(0, .pi / 2, 0)
                container.addChildNode(inner)
                rack(z2, inner, height: height, isHL: isHL, hl: hl, extra: .pi / 2)
            } else { rack(z, container, height: height, isHL: isHL, hl: hl) }
        case "wall": along(container, zw, zh) { n, L, T in
            let m = pbr(UIColor(white: 0.78, alpha: 1), metal: 0, rough: 0.8, alpha: 0.88)
            let seg = WallSeg(id: z.id, rect: CGRect(x: z.x, y: z.y, width: z.w, height: z.h))
            let cs = z.rot == 0 ? self.cuts(for: seg, vertical: zh > zw, negate: zh > zw) : []
            self.wallPieces(L: L, T: T, height: height, cuts: cs, mat: m, chamfer: 0.2, alongZ: false, into: n)
            self.put(self.box(L + 0.4, 1, T + 0.6, self.pbr(UIColor(white: 0.95, alpha: 1), rough: 0.5), chamfer: 0.2), 0, height, 0, to: n) }
        case "door", "doubledoor": door(container, zw, zh, height: height, isHL: isHL, hl: hl, flipH: z.flipH, flipV: z.flipV, forceDouble: z.type == "doubledoor")
        case "dockdoor": dockDoor(container, zw, zh, height: height)
        case "window": window(container, zw, zh, hosted: Openings.host(for: z, in: wallSegs) != nil)
        case "stairs": stairs(container, zw, zh, height: height, color: UIColor(Theme.color(for: "stairs")))
        case "lift": lift(container, zw, zh, height: height)
        case "bench": benchPro(container, zw, zh, height: height)
        case "pallet": euroPallet(container, zw, zh); stowFlatbed(z, container, deck: 1.44)
        case "palletload": palletLoad(container, zw, zh, height: height)
        case "cartonstack": cartonLayers(container, zw, zh, from: 0, height: height, jitter: 1, ragged: true)
        case "cartonopen": cartonOpen(container, zw, zh, height: height)
        case "palletjack": palletTruck(container, zw, zh, height: height)
        case "forklift": liftTruck(container, zw, zh, height: height)
        case "drum": drum(container, zw, zh, height: height)
        case "cabinet": cabinetPro(container, zw, zh, height: height)
        case "cart": platformCart(container, zw, zh, height: height); stowFlatbed(z, container, deck: 2.55 * height / 10)
        case "bincart": binCart(z, container, zw, zh, height: height)
        case "opencabinet": openCabinet(z, container, zw, zh, height: height)
        case "strapped": strappedCartons(container, zw, zh, height: height)
        case "flatpack": flatCartons(container, zw, zh, height: height)
        case "stepladder": stepLadder(container, zw, zh, height: height)
        case "carton": cartonBox(container, zw, zh, height: height)
        default:
            if furniture(z.type, container, zw, zh, height: height) { break }
            let col = UIColor(Theme.color(for: z.type))
            put(box(zw, height, zh, pbr(col, metal: 0.3, rough: 0.5, emissive: isHL ? hl : nil), chamfer: 0.5), 0, height / 2, 0, to: container)
        }

        if isHL { addPin(to: container, height: height) }
        return container
    }

    /// Construit un élément « linéaire » dans le repère local, orienté selon sa plus grande dimension.
    private func along(_ container: SCNNode, _ zw: CGFloat, _ zh: CGFloat, _ build: (SCNNode, CGFloat, CGFloat) -> Void) {
        let inner = SCNNode()
        if zh > zw { inner.eulerAngles = v3(0, .pi / 2, 0) }
        build(inner, max(zw, zh), min(zw, zh))
        container.addChildNode(inner)
    }

    // MARK: Ouvertures dans les murs
    /// Découpe d'un mur : intervalle le long du mur (repère centré), allège et linteau.
    struct Cut { var u0: CGFloat; var u1: CGFloat; var sill: CGFloat; var head: CGFloat }

    private func cutHeights(_ o: Zone) -> (sill: CGFloat, head: CGFloat) {
        let h = (o.height3d.flatMap { $0 > 0 ? $0 : nil }).map { CGFloat($0) } ?? defaultHeight(o.type)
        if o.type == "window" { return (9, 9 + 13.5) }
        if o.type == "lift" { return (0, 10000) }       // monte-charge encastré : le mur est supprimé sur toute sa hauteur
        return (0, h)
    }

    /// Découpes d'un mur hôte. `vertical` + `negate` : pour un mur dessiné tourné par `along` (u = −Δy).
    private func cuts(for wall: WallSeg, vertical: Bool, negate: Bool) -> [Cut] {
        let r = wall.rect
        let c0 = vertical ? r.midY : r.midX
        return Openings.hosted(by: wall, in: floor).map { o in
            let a = vertical ? CGFloat(o.y) - c0 : CGFloat(o.x) - c0
            let l = CGFloat(vertical ? o.h : o.w)
            let (u0, u1) = negate ? (-(a + l), -a) : (a, a + l)
            let hh = cutHeights(o)
            return Cut(u0: u0, u1: u1, sill: hh.sill, head: hh.head)
        }.sorted { $0.u0 < $1.u0 }
    }

    /// Pièces de mur autour des ouvertures : plein entre elles, linteau au-dessus, allège sous les fenêtres.
    /// `along` axis : x local si !alongZ, sinon z.
    private func wallPieces(L: CGFloat, T: CGFloat, height: CGFloat, cuts: [Cut], mat: SCNMaterial, chamfer: CGFloat,
                            alongZ: Bool, grow: CGFloat = 0, into n: SCNNode) {
        func piece(_ a0: CGFloat, _ a1: CGFloat, _ y0: CGFloat, _ y1: CGFloat) {
            let len = a1 - a0, h = y1 - y0
            guard len > 0.05, h > 0.05 else { return }
            let mid = (a0 + a1) / 2
            let node = box(alongZ ? T + grow : len, h, alongZ ? len : T + grow, mat, chamfer: min(chamfer, len / 2, h / 2))
            put(node, alongZ ? 0 : mid, y0 + h / 2, alongZ ? mid : 0, to: n)
        }
        var cursor = -L / 2
        for c in cuts {
            let u0 = max(-L / 2, c.u0), u1 = min(L / 2, c.u1)
            guard u1 > u0 else { continue }
            piece(cursor, u0, 0, height)
            piece(u0, u1, 0, min(c.sill, height))
            if c.head < height { piece(u0, u1, c.head, height) }
            cursor = max(cursor, u1)
        }
        piece(cursor, L / 2, 0, height)
    }

    private func room(_ z: Zone, _ container: SCNNode) {
        let zw = CGFloat(z.w), zh = CGFloat(z.h), t: CGFloat = 2.5, H: CGFloat = opts.ceiling
        let glass = pbr(UIColor(red: 0.72, green: 0.78, blue: 0.90, alpha: 1), metal: 0.1, rough: 0.25, alpha: 0.18)
        let base = pbr(UIColor(red: 0.22, green: 0.24, blue: 0.30, alpha: 1), rough: 0.6)
        let cap = pbr(UIColor(white: 0.72, alpha: 1), rough: 0.5)
        let segs: [(String, CGFloat, CGFloat, CGFloat, Bool)] = [("top", zw, 0, -zh / 2 + t / 2, false), ("bottom", zw, 0, zh / 2 - t / 2, false),
                                                                  ("left", zh, -zw / 2 + t / 2, 0, true), ("right", zh, zw / 2 - t / 2, 0, true)]
        for (name, L, px, pz, vertical) in segs {
            let side = SCNNode()
            side.position = v3(px, 0, pz)
            let wall = WallSeg(id: z.id + ":" + name, rect: wallRect(z, name))
            let cs = z.rot == 0 ? cuts(for: wall, vertical: vertical, negate: false) : []
            wallPieces(L: L, T: t, height: H, cuts: cs, mat: glass, chamfer: 0, alongZ: vertical, into: side)
            wallPieces(L: L, T: t, height: 4, cuts: cs, mat: base, chamfer: 0.2, alongZ: vertical, grow: 0.4, into: side)
            put(box(vertical ? t + 0.6 : L + 0.2, 0.9, vertical ? L + 0.2 : t + 0.6, cap, chamfer: 0.2), 0, H, 0, to: side)
            container.addChildNode(side)
        }
    }

    private func wallRect(_ z: Zone, _ name: String) -> CGRect {
        let t = Openings.roomThickness
        switch name {
        case "top": return CGRect(x: z.x, y: z.y, width: z.w, height: t)
        case "bottom": return CGRect(x: z.x, y: z.y + z.h - t, width: z.w, height: t)
        case "left": return CGRect(x: z.x, y: z.y, width: t, height: z.h)
        default: return CGRect(x: z.x + z.w - t, y: z.y, width: t, height: z.h)
        }
    }

    private func rack(_ z: Zone, _ c: SCNNode, height: CGFloat, isHL: Bool, hl: UIColor, extra: CGFloat = 0) {
        let zw = CGFloat(z.w), zh = CGFloat(z.h)
        let isHL = isHL && !(cartons[z.id]?.contains { $0.hl } ?? false)   // bac ciblé : on n'allume que le bac
        let n = max(1, z.levels.count)
        let k = counts[z.id]
        var steel = UIColor(red: 0.12, green: 0.26, blue: 0.58, alpha: 1)
        if let k = k { if k.low > 0 { steel = UIColor(red: 0.55, green: 0.32, blue: 0.10, alpha: 1) } else if k.todo > 0 { steel = UIColor(red: 0.14, green: 0.30, blue: 0.70, alpha: 1) } else if k.done > 0 { steel = UIColor(red: 0.12, green: 0.42, blue: 0.28, alpha: 1) } }
        let postM = pbr(steel, metal: 0.65, rough: 0.35, emissive: isHL ? hl.withAlphaComponent(0.55) : nil)
        let beamM = pbr(UIColor(red: 0.96, green: 0.46, blue: 0.10, alpha: 1), metal: 0.35, rough: 0.45, emissive: isHL ? hl.withAlphaComponent(0.7) : nil)
        let deckM = pbr(UIColor(white: 0.62, alpha: 1), metal: 0.7, rough: 0.5)
        if isHL {
            for m in [postM, beamM] {
                m.emission.intensity = 0.4
                let a = SCNAction.repeatForever(.customAction(duration: 1.6) { _, t in m.emission.intensity = 0.35 + 0.45 * CGFloat(0.5 + 0.5 * sin(Double(t) / 1.6 * 2 * .pi)) })
                c.runAction(a)
            }
        }
        // Sections proportionnées à la profondeur : rack de 600 mm → montants de 7 cm, lisses de 5 cm
        let D0 = min(zw, zh)
        let post = max(0.4, min(1.6, D0 * 0.115)), beamH = max(0.5, min(1.0, D0 * 0.07)), beamT = max(0.4, min(1.0, D0 * 0.07))
        for (sx, sz) in [(-1, -1), (1, -1), (-1, 1), (1, 1)] as [(CGFloat, CGFloat)] {
            put(box(post, height, post, postM, chamfer: 0.12), sx * (zw / 2 - post / 2), height / 2, sz * (zh / 2 - post / 2), to: c)
        }
        let usable = height - 3
        let lh = usable / CGFloat(n)
        let hlIdx: Int? = isHL ? z.levels.firstIndex(where: { $0.id == highlightLevel }) : nil
        let hlBeam = pbr(UIColor(red: 1, green: 0.78, blue: 0.25, alpha: 1), metal: 0.2, rough: 0.35, emissive: hl)
        hlBeam.emission.intensity = 0.9
        for i in 0..<n {
            if i < z.levels.count, z.levels[i].open { continue }      // étagère démontée
            let y = 3 + CGFloat(i) * lh
            let bm = (hlIdx == i) ? hlBeam : beamM
            for sz in [-1, 1] as [CGFloat] { put(box(zw - post, beamH, beamT, bm, chamfer: 0.1), 0, y + 1.1 - beamH / 2, sz * (zh / 2 - beamT / 2 - 0.1), to: c) }
            put(box(zw - post * 1.4, 0.2, zh - beamT * 2, deckM, chamfer: 0.04), 0, y + 1.05, 0, to: c)
        }
        if let hi = hlIdx {
            // Alvéole ciblée : volume translucide pulsant + flèche d'entrée côté allée.
            let slotM = pbr(hl, rough: 0.5, emissive: hl, alpha: 0.30)
            slotM.isDoubleSided = true; slotM.writesToDepthBuffer = false
            let sh = lh - 1.6
            let slot = box(zw - 2.4, sh, zh - 2.2, slotM, chamfer: 0.2)
            slot.runAction(.repeatForever(.customAction(duration: 1.4) { _, t in slotM.transparency = 0.22 + 0.22 * CGFloat(0.5 + 0.5 * sin(Double(t) / 1.4 * 2 * .pi)) }))
            let cy = 3 + CGFloat(hi) * lh + 1.2 + sh / 2
            put(slot, 0, cy, 0, to: c)
            let arrow = SCNNode(geometry: SCNCone(topRadius: 0, bottomRadius: 2.6, height: 6))
            arrow.geometry?.firstMaterial = pbr(hl, rough: 0.3, emissive: hl)
            arrow.eulerAngles = v3(-.pi / 2, 0, 0)       // pointe vers le rack (-Z)
            arrow.position = v3(0, cy, zh / 2 + 6)
            arrow.runAction(.repeatForever(.sequence([.moveBy(x: 0, y: 0, z: -3, duration: 0.5), .moveBy(x: 0, y: 0, z: 3, duration: 0.5)])))
            c.addChildNode(arrow)
        }

        // Bacs gris : 5 par étagère, étiquette blanche (code-barres + code article noir) sur les faces avant/arrière
        if opts.props {
            // Le grand côté du rack (face allée) est son axe « L » ; si w < h, le repère des bacs est tourné de 90°.
            let L = max(zw, zh), D = min(zw, zh)
            let bc = SCNNode()
            if zw < zh { bc.eulerAngles = v3(0, .pi / 2, 0) }
            c.addChildNode(bc)
            var perLevel: [Int: [CartonSpec]] = [:]
            for s in cartons[z.id] ?? [] { perLevel[min(s.level, n - 1), default: []].append(s) }
            let binG = crateGeometry(pbr(UIColor(red: 0.42, green: 0.435, blue: 0.455, alpha: 1), metal: 0, rough: 0.62))
            // Itinéraire ou destination affichés : les étiquettes montrent aussi l'emplacement
            let guiding = highlight != nil || !legs.isEmpty
            let slot = (L - 2 * post - 0.4) / 5      // 1800 mm : 5 bacs de 300 mm côte à côte
            // Bac 400×300 : le petit côté (poignée + étiquette) fait face à l'allée
            let bw = slot * 0.94, bd = min(bw * 4 / 3, D - 2 * beamT - 0.4)
            // Côté allée : face libre du rack (pas collée à un autre rack) ; les bacs sont posés au ras de cette face.
            let sides = aisleSides(z, extra: extra)
            let sgn: CGFloat = sides.front
            let zc = sgn * (D / 2 - beamT - 0.2 - bd / 2)
            // Hauteur de pose d'un niveau (sol si l'étagère du bas est démontée) et dessous de l'étagère suivante
            func isOpen(_ i: Int) -> Bool { i < z.levels.count && z.levels[i].open }
            func baseOf(_ i: Int) -> CGFloat { i == 0 && isOpen(0) ? 0.03 : 3 + CGFloat(i) * lh + 1.15 }
            func ceilOf(_ i: Int) -> CGFloat {
                var k = i + 1
                while k < n && isOpen(k) { k += 1 }
                return k < n ? 3 + CGFloat(k) * lh + 1.1 - beamH : height
            }
            var cartonGeos: [Int: SCNGeometry] = [:]
            for li in 0..<n {
                var list = perLevel[li] ?? []
                let pals = list.filter { $0.kind == "pallet" }.sorted { $0.slot < $1.slot }
                if !pals.isEmpty {
                    // Deux places de 800 mm par travée de 1800, trois plus étroites si besoin ; la première est à gauche vue de l'allée
                    let places = max(2, pals.count), pitch = (L - 2 * post - 0.2) / CGFloat(places)
                    for (k, p) in pals.enumerated() {
                        let x = sgn * (CGFloat(k) - CGFloat(places - 1) / 2) * pitch
                        palletInRack(bc, p, x: x, w: min(8, pitch - 0.25), D: D, base: baseOf(li), room: ceilOf(li) - baseOf(li), sgn: sgn, both: sides.back, guiding: guiding)
                    }
                    continue
                }
                if let hi = list.firstIndex(where: { $0.hl }), hi >= 5, !(list.first?.slot ?? -1 >= 0) { list.swapAt(hi, 4) }
                let managed = list.contains { $0.slot >= 0 }
                let stacks = managed ? (list.map { $0.stack }.max() ?? 0) + 1 : 1
                let baseY0 = baseOf(li)
                // Vide au-dessus du bac (≈ 1/3 de l'étagère) pour voir l'ouverture sous la lisse du dessus
                let clear = ceilOf(li) - baseY0
                let binH = max(0.4, min(bw * 0.35, clear * (stacks > 1 ? 0.88 : 0.70) / CGFloat(stacks)))
                let cartonH = max(0.4, min(bw * 0.8, clear * 0.9 / CGFloat(stacks)))
                var cells: [(slot: Int, stack: Int, sp: CartonSpec?)] = []
                if managed { cells = list.map { ($0.slot, $0.stack, $0) } }
                else { for idx in 0..<min(5, list.count) { cells.append((idx, 0, list[idx])) } }      // aucun bac vide
                for cell in cells {
                    let idx = max(0, min(4, cell.slot))
                    let isBox = cell.sp?.kind == "carton", bh = isBox ? cartonH : binH
                    var baseY = baseY0
                    for u in cells where u.slot == cell.slot && u.stack < cell.stack { baseY += u.sp?.kind == "carton" ? cartonH : binH * 0.98 }
                    let x = sgn * (-L / 2 + post + 0.2 + slot * (CGFloat(idx) + 0.5))   // colonne 1 à gauche, vu depuis l'allée
                    let sp = cell.sp
                    let isHi = sp?.hl ?? false
                    let sx = bw / CGFloat(CrateData.width), sy = bh / CGFloat(CrateData.height), sz = bd / CGFloat(CrateData.depth)
                    if isBox {
                        let tone = Int((sp?.seed ?? 0).magnitude % 3)
                        let g = cartonGeos[tone] ?? cartonGeometry(bw, bh, bd, tone: tone, printed: false)
                        cartonGeos[tone] = g
                        put(SCNNode(geometry: g), x, baseY + bh / 2, zc, to: bc)
                    } else {
                        let crate = SCNNode(geometry: binG)
                        crate.scale = v3(sx, sy, sz)
                        crate.position = v3(x, baseY, zc)
                        bc.addChildNode(crate)
                    }
                    if let sp = sp {
                        let lm = SCNMaterial(); lm.lightingModel = .physicallyBased
                        lm.diffuse.contents = SceneBuilder.labelImage(sp.code, extra: sp.extra, loc: guiding ? sp.loc : "")
                        if guiding { lm.lightingModel = .constant }      // lisible même à l'ombre
                        lm.roughness.contents = 0.8; lm.metalness.contents = 0.0
                        lm.diffuse.mipFilter = .linear; lm.diffuse.maxAnisotropy = 8
                        for sd in (sides.back ? [sgn, -sgn] : [sgn]) {
                            let pl = SCNPlane(width: (CGFloat(CrateData.labelW) - 4) * sx, height: isBox ? (CGFloat(CrateData.labelW) - 4) * sx * 0.38 : (CGFloat(CrateData.labelH) - 3) * sy)
                            pl.materials = [lm]
                            let pn = SCNNode(geometry: pl)
                            let front: CGFloat = isBox ? bd / 2 : CGFloat(CrateData.labelZ) * sz
                            pn.position = v3(x, baseY + (isBox ? bh * 0.45 : CGFloat(CrateData.labelY) * sy), zc + sd * (front + 0.03))
                            if sd < 0 { pn.eulerAngles = v3(0, .pi, 0) }
                            if guiding { pn.scale = v3(1.35, 1.35, 1) }
                            bc.addChildNode(pn)
                        }
                    }
                    guard let sp = sp else { continue }
                    if isHi {
                        addOutline(to: bc, x: x, y: baseY, z: zc, size: (bw, bh, bd), faces: sides.back ? [1, -1] : [sgn])
                    }
                }
            }
        }

        if opts.labels {
            let text = SCNText(string: z.label, extrusionDepth: 0.2)
            text.font = UIFont.boldSystemFont(ofSize: 6); text.flatness = 0.3
            text.firstMaterial = pbr(.white, rough: 0.4, emissive: UIColor(white: 0.5, alpha: 1))
            let tn = SCNNode(geometry: text); tn.name = "nameplate"
            let (mn, mx) = tn.boundingBox
            tn.pivot = SCNMatrix4MakeTranslation((mn.x + mx.x) / 2, (mn.y + mx.y) / 2, 0)
            let s = min(1, Float(zw * 0.8) / max(1, mx.x - mn.x), Float(zh * 0.7) / max(1, mx.y - mn.y))
            tn.scale = SCNVector3(s, s, s)
            tn.eulerAngles = v3(-.pi / 2, 0, 0)
            tn.position = v3(0, height + 1.6, 0)
            c.addChildNode(tn)
        }
    }

    private func door(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height: CGFloat, isHL: Bool, hl: UIColor, flipH: Bool, flipV: Bool, forceDouble: Bool = false) {
        let vert = zh > zw
        let hingeLeft = vert ? flipH : !flipH                 // même convention que le symbole du plan 2D
        let sg: CGFloat = (vert ? !flipV : flipV) ? 1 : -1       // +1 : le vantail s'ouvre vers +z local
        along(c, zw, zh) { n, L, T in
            // Bloc-porte : huisserie 7 cm, vantail 4 cm, hauteur 2,04 m, poignée à 1,05 m, seuil à barre de seuil.
            let frame = self.pbr(UIColor(red: 0.30, green: 0.22, blue: 0.15, alpha: 1), rough: 0.6, emissive: isHL ? hl.withAlphaComponent(0.5) : nil)
            let leaf = self.pbr(UIColor(red: 0.58, green: 0.40, blue: 0.24, alpha: 1), metal: 0.05, rough: 0.55)
            let steel = self.pbr(UIColor(white: 0.85, alpha: 1), metal: 0.95, rough: 0.2)
            let glass = self.pbr(UIColor(red: 0.6, green: 0.8, blue: 0.95, alpha: 1), metal: 0.8, rough: 0.05, alpha: 0.35)
            let fw: CGFloat = 0.7
            self.put(self.box(fw, height, T + 0.4, frame, chamfer: 0.05), -L / 2 + fw / 2, height / 2, 0, to: n)
            self.put(self.box(fw, height, T + 0.4, frame, chamfer: 0.05), L / 2 - fw / 2, height / 2, 0, to: n)
            self.put(self.box(L, fw, T + 0.4, frame, chamfer: 0.05), 0, height - fw / 2, 0, to: n)
            self.put(self.box(L, 0.2, T, steel, chamfer: 0.05), 0, 0.1, 0, to: n)
            let clear = L - fw * 2
            let double = forceDouble || L > 11                       // au-delà de 1,10 m : porte à deux vantaux
            let lh = height - fw - 0.2
            func vantail(_ w: CGFloat, left: Bool) {
                let pivot = SCNNode()
                pivot.position = self.v3(left ? -L / 2 + fw : L / 2 - fw, 0.2, 0)
                pivot.eulerAngles = self.v3(0, (left ? -1.05 : 1.05) * sg, 0)
                let dir: CGFloat = left ? 1 : -1
                self.put(self.box(w, lh, 0.4, leaf, chamfer: 0.08), dir * w / 2, lh / 2, 0, to: pivot)
                self.put(self.box(w * 0.9, 0.9, 0.45, steel, chamfer: 0.05), dir * w / 2, 0.45, 0, to: pivot)       // plaque de propreté
                self.put(self.box(min(3.5, w * 0.35), 5.5, 0.1, glass, chamfer: 0), dir * w / 2, lh * 0.72, 0.21, to: pivot)  // oculus
                self.put(self.box(0.3, 0.3, 1.2, steel, chamfer: 0.05), dir * (w - 0.9), 10.5, 0.4, to: pivot)       // poignée à 1,05 m
                n.addChildNode(pivot)
            }
            if double { vantail(clear / 2, left: true); vantail(clear / 2, left: false) } else { vantail(clear, left: hingeLeft) }
        }
    }

    private func dockDoor(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height: CGFloat) {
        along(c, zw, zh) { n, L, T in
            let frame = self.pbr(UIColor(white: 0.35, alpha: 1), metal: 0.6, rough: 0.4)
            let slat = self.pbr(UIColor(red: 0.82, green: 0.58, blue: 0.26, alpha: 1), metal: 0.5, rough: 0.45)
            let rub = self.pbr(UIColor(white: 0.08, alpha: 1), rough: 0.9)
            let yel = self.pbr(UIColor(red: 0.95, green: 0.78, blue: 0.1, alpha: 1), rough: 0.5)
            self.put(self.box(1.2, height, T + 0.6, frame), -L / 2 + 0.6, height / 2, 0, to: n)
            self.put(self.box(1.2, height, T + 0.6, frame), L / 2 - 0.6, height / 2, 0, to: n)
            self.put(self.box(L, 1.2, T + 0.8, frame), 0, height - 0.6, 0, to: n)
            // tablier sectionnel partiellement relevé (panneaux de 50 cm)
            let panels = max(3, Int((height * 0.3) / 0.5))
            for i in 0..<panels { self.put(self.box(L - 2.4, 0.46, 0.5, slat, chamfer: 0.08), 0, height - 1.4 - CGFloat(i) * 0.5, 0, to: n) }
            // butoirs de quai + bandes de sécurité
            for sx in [-1, 1] as [CGFloat] {
                self.put(self.box(1.4, 2.0, 1.0, rub, chamfer: 0.15), sx * (L / 2 - 1.4), 12, T / 2 + 0.6, to: n)
                self.put(self.box(0.4, height * 0.9, 0.2, yel, chamfer: 0), sx * (L / 2 + 0.2), height * 0.45, T / 2 + 0.4, to: n)
            }
        }
    }

    private func window(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, hosted: Bool) {
        along(c, zw, zh) { n, L, T in
            // Allège 0,90 m, ouvrant 1,35 m, linteau jusqu'au plafond.
            let ceil = self.opts.ceiling, sill: CGFloat = 9, wh: CGFloat = 13.5, head = sill + wh
            let wall = self.pbr(UIColor(white: 0.85, alpha: 1), metal: 0, rough: 0.8)
            let frame = self.pbr(UIColor(white: 0.92, alpha: 1), metal: 0.3, rough: 0.35)
            let glass = self.pbr(UIColor(red: 0.55, green: 0.78, blue: 0.95, alpha: 1), metal: 0.9, rough: 0.05, alpha: 0.30)
            if !hosted {      // fenêtre isolée : elle apporte son propre pan de mur
                self.put(self.box(L, sill, T, wall, chamfer: 0.1), 0, sill / 2, 0, to: n)
                self.put(self.box(L, max(1, ceil - head), T, wall, chamfer: 0.1), 0, head + max(1, ceil - head) / 2, 0, to: n)
            }
            self.put(self.box(L - 1, wh, 0.4, glass, chamfer: 0), 0, sill + wh / 2, 0, to: n)
            for sx in [-1, 1] as [CGFloat] { self.put(self.box(0.6, wh + 0.6, T + 0.3, frame), sx * (L / 2 - 0.3), sill + wh / 2, 0, to: n) }
            for sy in [sill + 0.3, head - 0.3] as [CGFloat] { self.put(self.box(L, 0.6, T + 0.3, frame), 0, sy, 0, to: n) }
            if L > 9 { self.put(self.box(0.5, wh, T + 0.2, frame), 0, sill + wh / 2, 0, to: n) }
            self.put(self.box(L + 0.6, 0.4, T + 0.8, frame, chamfer: 0.1), 0, sill - 0.2, 0, to: n)   // appui de fenêtre
        }
    }

    private func stairs(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height: CGFloat, color: UIColor) {
        // Contremarche ≤ 17 cm ; main courante à 0,90 m ; premier et dernier nez de marche contrastés.
        let steps = max(3, Int((height / 1.7).rounded(.up)))
        let m = pbr(color, metal: 0.2, rough: 0.6)
        let yel = pbr(UIColor(red: 0.95, green: 0.78, blue: 0.1, alpha: 1), rough: 0.5)
        let run = zh / CGFloat(steps)
        for i in 0..<steps {
            let sh = height * CGFloat(i + 1) / CGFloat(steps)
            put(box(zw, sh, run, m, chamfer: 0.08), 0, sh / 2, -zh / 2 + run * (CGFloat(i) + 0.5), to: c)
            if i == 0 || i == steps - 1 { put(box(zw, 0.06, 0.5, yel, chamfer: 0), 0, sh + 0.03, -zh / 2 + run * (CGFloat(i) + 1) - 0.25, to: c) }
        }
        let rail = pbr(UIColor(white: 0.85, alpha: 1), metal: 0.9, rough: 0.25)
        let ang = atan2(height, zh), len = hypot(height, zh)
        for sx in [-1, 1] as [CGFloat] {
            let r = box(0.5, 0.5, len, rail, chamfer: 0.15)
            r.position = v3(sx * (zw / 2 - 0.4), height / 2 + 9, 0); r.eulerAngles = v3(-ang, 0, 0)
            c.addChildNode(r)
            var i = 0
            while i < steps {
                let sh = height * CGFloat(i + 1) / CGFloat(steps)
                put(box(0.3, 9, 0.3, rail, chamfer: 0.05), sx * (zw / 2 - 0.4), sh + 4.5, -zh / 2 + run * (CGFloat(i) + 0.5), to: c)
                i += 3
            }
        }
    }

    private func lift(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height: CGFloat) {
        let shaft = pbr(UIColor(red: 0.60, green: 0.66, blue: 0.78, alpha: 1), metal: 0.5, rough: 0.25, alpha: 0.32)
        let steel = pbr(UIColor(white: 0.55, alpha: 1), metal: 0.9, rough: 0.3)
        put(box(zw, height, zh, shaft, chamfer: 0), 0, height / 2, 0, to: c)
        for (sx, sz) in [(-1, -1), (1, -1), (-1, 1), (1, 1)] as [(CGFloat, CGFloat)] { put(box(1.2, height, 1.2, steel), sx * (zw / 2 - 0.6), height / 2, sz * (zh / 2 - 0.6), to: c) }
        for sx in [-1, 1] as [CGFloat] { put(box(zw / 2 - 1, 22, 0.8, steel, chamfer: 0.2), sx * (zw / 4 - 0.1), 12, zh / 2 - 0.2, to: c) }
        put(box(4, 1.4, 0.8, pbr(.black, emissive: UIColor(red: 0.2, green: 1, blue: 0.5, alpha: 1)), chamfer: 0.1), 0, 26, zh / 2 + 0.2, to: c)
    }

    private func bench(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height: CGFloat) {
        put(box(zw, 3, zh, pbr(UIColor(red: 0.62, green: 0.46, blue: 0.30, alpha: 1), rough: 0.55), chamfer: 0.3), 0, height - 1.5, 0, to: c)
        let steel = pbr(UIColor(white: 0.4, alpha: 1), metal: 0.85, rough: 0.35)
        for (sx, sz) in [(-1, -1), (1, -1), (-1, 1), (1, 1)] as [(CGFloat, CGFloat)] { put(box(1.8, height - 3, 1.8, steel), sx * (zw / 2 - 1.5), (height - 3) / 2, sz * (zh / 2 - 1.5), to: c) }
        put(box(zw - 4, 1, 1, steel), 0, 3, 0, to: c)
    }

    private func addPin(to c: SCNNode, height: CGFloat) {
        let hl = UIColor(red: 1, green: 0.55, blue: 0.1, alpha: 1)
        let cone = SCNCone(topRadius: 0, bottomRadius: 4.5, height: 9)
        cone.firstMaterial = pbr(hl, rough: 0.3, emissive: hl)
        let pin = SCNNode(geometry: cone); pin.name = "pin"
        pin.eulerAngles = v3(.pi, 0, 0)
        pin.position = v3(0, height + 16, 0)
        pin.runAction(.repeatForever(.sequence([.moveBy(x: 0, y: 4, z: 0, duration: 0.6), .moveBy(x: 0, y: -4, z: 0, duration: 0.6)])))
        c.addChildNode(pin)
        if let l = label, !l.isEmpty {
            let t = SCNText(string: l, extrusionDepth: 0.4)
            t.font = UIFont.boldSystemFont(ofSize: 5); t.flatness = 0.3
            t.firstMaterial = pbr(.white, rough: 0.4, emissive: .white)
            let tn = SCNNode(geometry: t); tn.name = "pin"
            let (mn, mx) = tn.boundingBox
            tn.pivot = SCNMatrix4MakeTranslation((mn.x + mx.x) / 2, mn.y, 0)
            let s = min(1.1, 90 / max(1, mx.x - mn.x))
            tn.scale = SCNVector3(s, s, s)
            tn.position = v3(0, height + 28, 0)
            tn.constraints = [SCNBillboardConstraint()]
            c.addChildNode(tn)
        }
    }

    // MARK: Itinéraire
    /// Point au sol devant la face (longue) du rack ciblé, côté allée le plus proche du tracé : calculé avec la même transformation que le rack 3D.
    private func rackFacePoint(_ z: Zone, near p: CGPoint) -> CGPoint {
        let cx = CGFloat(z.x + z.w / 2), cy = CGFloat(z.y + z.h / 2)
        let swapped = z.h > z.w
        let th = -CGFloat(z.rot) * .pi / 180 + (swapped ? .pi / 2 : 0)
        let off = CGFloat(min(z.w, z.h)) / 2 + 6
        func world(_ lz: CGFloat) -> CGPoint { CGPoint(x: cx + lz * sin(th), y: cy + lz * cos(th)) }
        let a = world(off), b = world(-off)
        return hypot(a.x - p.x, a.y - p.y) <= hypot(b.x - p.x, b.y - p.y) ? a : b
    }

    /// Faces du rack côté allée : `front` = signe local de la face dégagée (la plus libre), `back` = l'autre face est aussi dégagée.
    private func aisleSides(_ z: Zone, extra: CGFloat) -> (front: CGFloat, back: Bool) {
        let cx = CGFloat(z.x + z.w / 2), cy = CGFloat(z.y + z.h / 2)
        let th = -CGFloat(z.rot) * .pi / 180 + extra
        func blocked(_ lz: CGFloat) -> Bool {
            let alongX = z.w < z.h        // face allée = ±x local quand le rack est plus profond que large
            let off = CGFloat(alongX ? z.w : z.h) / 2 + 3
            let pt = alongX ? CGPoint(x: cx + (lz * off) * cos(th), y: cy - (lz * off) * sin(th))
                            : CGPoint(x: cx + (lz * off) * sin(th), y: cy + (lz * off) * cos(th))
            return floor.zones.contains { $0.id != z.id && ($0.isRack || $0.type == "wall") && Router.footprint($0).contains(pt) }
        }
        let bp = blocked(1), bm = blocked(-1)
        if bp && !bm { return (-1, false) }
        if bm && !bp { return (1, false) }
        return (1, true)
    }

    private func addRoute(to world: SCNNode) {
        let rc = UIColor(Theme.route)
        let glow = pbr(rc, rough: 0.4, emissive: rc.withAlphaComponent(0.9))
        let chev = pbr(.white, rough: 0.4, emissive: .white)
        for leg in legs where leg.points.count > 1 {
            var actions: [SCNAction] = []
            for i in 1..<leg.points.count {
                let a = leg.points[i - 1], b = leg.points[i]
                let dx = b.x - a.x, dz = b.y - a.y
                let len = max(0.1, hypot(dx, dz))
                let seg = box(len + 2.6, 0.7, 2.6, glow, chamfer: 0.2)
                seg.position = v3((a.x + b.x) / 2, 0.5, (a.y + b.y) / 2)
                seg.eulerAngles = v3(0, -atan2(dz, dx), 0)
                world.addChildNode(seg)
                var d: CGFloat = 14
                while d < len - 6 {
                    let holder = SCNNode(); holder.position = v3(a.x + dx * d / len, 1.2, a.y + dz * d / len); holder.eulerAngles = v3(0, -atan2(dz, dx), 0)
                    let cone = SCNNode(geometry: SCNCone(topRadius: 0, bottomRadius: 1.8, height: 3.6)); cone.geometry?.firstMaterial = chev
                    cone.eulerAngles = v3(0, 0, -.pi / 2); holder.addChildNode(cone); world.addChildNode(holder)
                    d += 24
                }
                actions.append(.move(to: v3(b.x, 3.5, b.y), duration: Double(len) / 55))
                if i < leg.points.count - 1 {      // jonction arrondie aux virages
                    let joint = SCNNode(geometry: SCNCylinder(radius: 1.6, height: 0.7)); joint.geometry?.firstMaterial = glow
                    joint.position = v3(b.x, 0.5, b.y); world.addChildNode(joint)
                }
            }
            if var e = leg.points.last, leg.targetZoneId != nil {   // pastille d'arrivée au sol, face à la cible
                if let tz = floor.zones.first(where: { $0.id == leg.targetZoneId }), tz.type == "rack" {
                    e = rackFacePoint(tz, near: leg.points.count > 1 ? leg.points[leg.points.count - 2] : e)
                }
                let pad = SCNNode(geometry: SCNCylinder(radius: 5.5, height: 0.25)); pad.geometry?.firstMaterial = pbr(UIColor(Theme.highlight), rough: 0.5, emissive: UIColor(Theme.highlight).withAlphaComponent(0.8))
                pad.position = v3(e.x, 0.4, e.y); world.addChildNode(pad)
            }
            let avatar = SCNNode()
            let orb = SCNNode(geometry: SCNSphere(radius: 2.8)); orb.geometry?.firstMaterial = pbr(.white, rough: 0.3, emissive: .white)
            let ring = SCNNode(geometry: SCNTorus(ringRadius: 5, pipeRadius: 0.5)); ring.geometry?.firstMaterial = glow
            ring.runAction(.repeatForever(.sequence([.scale(to: 1.5, duration: 0.7), .scale(to: 1, duration: 0.7)])))
            avatar.addChildNode(orb); avatar.addChildNode(ring)
            avatar.position = v3(leg.points[0].x, 3.5, leg.points[0].y)
            avatar.runAction(.repeatForever(.sequence(actions + [.wait(duration: 0.5), .move(to: v3(leg.points[0].x, 3.5, leg.points[0].y), duration: 0.01)])))
            world.addChildNode(avatar)
        }
    }
}

// MARK: - Banque de mobilier 3D (modèles détaillés)
extension SceneBuilder {
    func cylN(_ r: CGFloat, _ h: CGFloat, _ m: SCNMaterial) -> SCNNode {
        let g = SCNCylinder(radius: r, height: h); g.materials = [m]; return SCNNode(geometry: g)
    }
    private func paintM(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, metal: CGFloat = 0.35, rough: CGFloat = 0.45) -> SCNMaterial {
        pbr(UIColor(red: r, green: g, blue: b, alpha: 1), metal: metal, rough: rough)
    }
    private var corners4: [(CGFloat, CGFloat)] { [(-1, -1), (1, -1), (-1, 1), (1, 1)] }

    /// Retourne true si le type est géré par la banque de mobilier.
    func furniture(_ type: String, _ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height H: CGFloat) -> Bool {
        let steel = pbr(UIColor(white: 0.45, alpha: 1), metal: 0.85, rough: 0.35)
        let dark = pbr(UIColor(white: 0.12, alpha: 1), metal: 0.3, rough: 0.5)
        let wood = woodMat(2, warm: true)
        let yellow = paintM(0.95, 0.78, 0.10, metal: 0.1, rough: 0.5)
        switch type {
        case "table":
            put(box(zw, 1.4, zh, wood, chamfer: 0.3), 0, H - 0.7, 0, to: c)
            for (sx, sz) in corners4 { put(box(1.2, H - 1.4, 1.2, steel), sx * (zw / 2 - 1), (H - 1.4) / 2, sz * (zh / 2 - 1), to: c) }
            put(box(zw - 2.4, 0.5, 0.5, steel), 0, 2.2, zh / 2 - 1, to: c)
            put(box(zw - 2.4, 0.5, 0.5, steel), 0, 2.2, -zh / 2 + 1, to: c)
        case "desk":
            put(box(zw, 1.2, zh, wood, chamfer: 0.25), 0, H - 0.6, 0, to: c)
            let pw = min(zw * 0.3, 6)
            let ped = paintM(0.55, 0.58, 0.62)
            put(box(pw, H - 1.2, zh - 1, ped), zw / 2 - pw / 2 - 0.3, (H - 1.2) / 2, 0, to: c)
            for i in 0..<3 {
                put(box(pw * 0.55, 0.25, 0.2, steel), zw / 2 - pw / 2 - 0.3, 1.3 + CGFloat(i) * (H - 2.6) / 2.4, zh / 2 - 0.4, to: c)
            }
            put(box(0.8, H - 1.2, zh - 1, steel), -zw / 2 + 0.6, (H - 1.2) / 2, 0, to: c)
            let mw = min(zw * 0.3, 9)
            put(box(mw, 5, 0.5, dark, chamfer: 0.15), -zw * 0.12, H + 3.4, -zh * 0.25, to: c)
            put(box(mw - 0.6, 4.2, 0.1, pbr(.black, rough: 0.2, emissive: UIColor(red: 0.2, green: 0.45, blue: 0.9, alpha: 1))), -zw * 0.12, H + 3.4, -zh * 0.25 + 0.31, to: c)
            put(box(1, 1.4, 0.6, steel), -zw * 0.12, H + 0.9, -zh * 0.25, to: c)
            put(box(2.6, 0.2, 1.6, steel), -zw * 0.12, H + 0.1, -zh * 0.25, to: c)
            put(box(min(zw * 0.25, 7), 0.25, 2.2, dark, chamfer: 0.1), -zw * 0.12, H + 0.13, zh * 0.12, to: c)
        case "machine":
            let body = paintM(0.30, 0.42, 0.55, metal: 0.4)
            let hood = paintM(0.72, 0.75, 0.80, metal: 0.5)
            put(box(zw, 1.4, zh, dark, chamfer: 0.3), 0, 0.7, 0, to: c)
            put(box(zw * 0.92, H * 0.55, zh * 0.62, body, chamfer: 0.4), 0, 1.4 + H * 0.275, -zh * 0.12, to: c)
            put(box(zw * 0.96, H * 0.12, zh * 0.66, hood, chamfer: 0.3), 0, 1.4 + H * 0.61, -zh * 0.12, to: c)
            let fz = zh * 0.19
            put(box(zw * 0.4, H * 0.3, 0.1, pbr(UIColor(red: 0.7, green: 0.85, blue: 0.95, alpha: 1), metal: 0.1, rough: 0.2, alpha: 0.35)), -zw * 0.2, 1.4 + H * 0.3, fz + 0.06, to: c)
            put(box(zw * 0.3, 4, 1.2, dark, chamfer: 0.2), zw * 0.28, 1.4 + H * 0.34, fz + 0.6, to: c)
            put(box(zw * 0.2, 2, 0.1, pbr(.black, rough: 0.2, emissive: UIColor(red: 0.1, green: 0.8, blue: 0.4, alpha: 1))), zw * 0.28, 1.4 + H * 0.34 + 0.5, fz + 1.25, to: c)
            let btn = cylN(0.45, 0.5, pbr(UIColor(red: 0.9, green: 0.1, blue: 0.1, alpha: 1), rough: 0.3, emissive: UIColor(red: 0.5, green: 0, blue: 0, alpha: 1)))
            btn.eulerAngles = v3(.pi / 2, 0, 0); put(btn, zw * 0.28 + zw * 0.1, 1.4 + H * 0.34 - 1.2, fz + 1.4, to: c)
            put(box(zw * 0.93, 0.35, zh * 0.64, yellow, chamfer: 0.1), 0, 1.55, -zh * 0.12, to: c)
            put(cylN(0.6, 1.4, pbr(UIColor(red: 0.1, green: 0.9, blue: 0.4, alpha: 1), rough: 0.3, emissive: UIColor(red: 0.1, green: 0.7, blue: 0.3, alpha: 1))), zw * 0.35, 1.4 + H * 0.67 + 0.7, -zh * 0.12, to: c)
        case "compressor":
            let red = paintM(0.78, 0.12, 0.10, metal: 0.4)
            let r = min(zh * 0.38, H * 0.3)
            let tg = SCNCapsule(capRadius: r, height: zw * 0.92); tg.materials = [red]; let tank = SCNNode(geometry: tg); tank.eulerAngles = v3(0, 0, .pi / 2); put(tank, 0, 2 + r, 0, to: c)
            for sx in [-1, 1] as [CGFloat] { put(box(1, 2, zh * 0.7, dark), sx * zw * 0.3, 1, 0, to: c) }
            put(box(zw * 0.35, H * 0.26, zh * 0.5, red, chamfer: 0.4), -zw * 0.15, 2 + 2 * r + H * 0.12, 0, to: c)
            put(cylN(1.2, H * 0.22, steel), zw * 0.2, 2 + 2 * r + H * 0.1, 0, to: c)
            let gauge = cylN(0.9, 0.4, pbr(.white, rough: 0.3)); gauge.eulerAngles = v3(.pi / 2, 0, 0)
            put(gauge, zw * 0.38, 2 + r, zh * 0.15, to: c)
            put(box(zw * 0.5, 0.4, 0.4, steel), 0, 2 + 2 * r + 0.2, zh * 0.3, to: c)
        case "locker":
            let n = max(2, Int((zw / 4).rounded()))
            let w = zw / CGFloat(n)
            let door = paintM(0.25, 0.42, 0.65, metal: 0.5, rough: 0.4)
            put(box(zw, H, zh, paintM(0.18, 0.30, 0.48, metal: 0.5), chamfer: 0.3), 0, H / 2, 0, to: c)
            for i in 0..<n {
                let x = -zw / 2 + w * (CGFloat(i) + 0.5)
                put(box(w - 0.25, H - 0.9, 0.3, door, chamfer: 0.15), x, H / 2, zh / 2 + 0.1, to: c)
                for k in 0..<3 { put(box(w * 0.5, 0.12, 0.1, dark), x, H * 0.84 + CGFloat(k) * 0.35, zh / 2 + 0.3, to: c) }
                put(box(0.25, 1.1, 0.3, steel), x + w * 0.3, H * 0.55, zh / 2 + 0.4, to: c)
            }
        case "shelving":
            let orange = paintM(0.92, 0.52, 0.12, metal: 0.3)
            for (sx, sz) in corners4 { put(box(0.6, H, 0.6, steel), sx * (zw / 2 - 0.3), H / 2, sz * (zh / 2 - 0.3), to: c) }
            for i in 0..<4 { put(box(zw, 0.35, zh, orange, chamfer: 0.1), 0, 0.3 + CGFloat(i) * (H - 0.6) / 3, 0, to: c) }
            for i in 0..<3 {
                let y = 0.48 + CGFloat(i) * (H - 0.6) / 3, g = (H - 0.6) / 3
                for (k, q) in ([(-0.30, 0.30, 0.62), (0.06, 0.24, 0.42), (0.34, 0.22, 0.54)] as [(CGFloat, CGFloat, CGFloat)]).enumerated() where (i + k) % 4 != 3 {
                    let n = SCNNode(); cartonBox(n, zw * q.1, zh * 0.7, height: g * q.2, tone: i + k)
                    n.eulerAngles = v3(0, (CGFloat((i + k) % 3) - 1) * 0.06, 0); put(n, zw * q.0, y, 0, to: c)
                }
            }
        case "pillar":
            put(box(zw, H, zh, pbr(UIColor(white: 0.62, alpha: 1), metal: 0, rough: 0.9), chamfer: 0.3), 0, H / 2, 0, to: c)
            put(box(zw + 0.3, 3, zh + 0.3, yellow, chamfer: 0.1), 0, 1.5, 0, to: c)
            put(box(zw + 0.4, 0.8, zh + 0.4, pbr(UIColor(white: 0.8, alpha: 1), rough: 0.6), chamfer: 0.2), 0, H - 0.4, 0, to: c)
        case "barrier":
            along(c, zw, zh) { n, L, T in
                let blk = self.pbr(UIColor(white: 0.1, alpha: 1), rough: 0.5)
                let np = max(2, Int(L / 10) + 1)
                for i in 0..<np { self.put(self.box(0.9, H, 0.9, yellow, chamfer: 0.2), -L / 2 + L * CGFloat(i) / CGFloat(np - 1), H / 2, 0, to: n) }
                let segs = max(2, Int(L / 2))
                let sl = L / CGFloat(segs)
                for y in [H * 0.85, H * 0.5] as [CGFloat] {
                    for s in 0..<segs { self.put(self.box(sl, 1.2, max(0.5, T * 0.4), s % 2 == 0 ? yellow : blk, chamfer: 0.05), -L / 2 + sl * (CGFloat(s) + 0.5), y, 0, to: n) }
                }
            }
        case "floorzone":
            put(box(zw, 0.12, zh, pbr(UIColor(red: 0.95, green: 0.80, blue: 0.15, alpha: 1), metal: 0, rough: 0.9, alpha: 0.22), chamfer: 0), 0, 0.06, 0, to: c)
            for sz in [-1, 1] as [CGFloat] { put(box(zw, 0.16, 0.5, yellow, chamfer: 0), 0, 0.08, sz * (zh / 2 - 0.25), to: c) }
            for sx in [-1, 1] as [CGFloat] { put(box(0.5, 0.16, zh, yellow, chamfer: 0), sx * (zw / 2 - 0.25), 0.08, 0, to: c) }
        case "bin":
            let blue = paintM(0.15, 0.45, 0.75, metal: 0.3, rough: 0.5)
            put(box(zw, 0.6, zh, blue, chamfer: 0.2), 0, 0.3, 0, to: c)
            for sz in [-1, 1] as [CGFloat] { put(box(zw, H, 0.5, blue, chamfer: 0.2), 0, H / 2, sz * (zh / 2 - 0.25), to: c) }
            for sx in [-1, 1] as [CGFloat] { put(box(0.5, H, zh - 1, blue, chamfer: 0.2), sx * (zw / 2 - 0.25), H / 2, 0, to: c) }
            put(box(zw + 0.4, 0.5, 0.8, paintM(0.85, 0.88, 0.92, metal: 0.4), chamfer: 0.15), 0, H, zh / 2, to: c)
            put(box(zw + 0.4, 0.5, 0.8, paintM(0.85, 0.88, 0.92, metal: 0.4), chamfer: 0.15), 0, H, -zh / 2, to: c)
            for i in 0..<5 {
                let s = CGFloat(2 + i % 3)
                put(box(s, s * 0.7, s, pbr(UIColor(white: 0.3 + CGFloat(i) * 0.08, alpha: 1), metal: 0.6, rough: 0.6), chamfer: 0.3), -zw * 0.3 + CGFloat(i) * zw * 0.15, 0.6 + s * 0.35, CGFloat(i % 2 == 0 ? -1 : 1) * zh * 0.15, to: c)
            }
        case "electrical":
            let g = paintM(0.65, 0.68, 0.72, metal: 0.5, rough: 0.4)
            put(box(zw, H, zh, g, chamfer: 0.3), 0, H / 2, 0, to: c)
            put(box(zw - 0.8, H - 1, 0.2, paintM(0.74, 0.77, 0.80, metal: 0.5), chamfer: 0.1), 0, H / 2, zh / 2 + 0.1, to: c)
            let tri = box(1.5, 1.5, 0.1, pbr(UIColor(red: 1, green: 0.85, blue: 0.1, alpha: 1), rough: 0.4, emissive: UIColor(red: 0.6, green: 0.45, blue: 0, alpha: 1)), chamfer: 0)
            tri.eulerAngles = v3(0, 0, .pi / 4); put(tri, 0, H * 0.72, zh / 2 + 0.25, to: c)
            put(box(0.3, 1.4, 0.3, steel), zw * 0.3, H * 0.45, zh / 2 + 0.3, to: c)
            for k in 0..<4 { put(box(zw * 0.6, 0.15, 0.1, dark), 0, 1.2 + CGFloat(k) * 0.5, zh / 2 + 0.25, to: c) }
        case "extinguisher":
            let r = min(zw, zh) * 0.4
            let eg = SCNCapsule(capRadius: r, height: H * 0.84); eg.materials = [paintM(0.85, 0.06, 0.05, metal: 0.2, rough: 0.28)]; put(SCNNode(geometry: eg), 0, H * 0.42, 0, to: c)
            put(cylN(r + 0.02, H * 0.18, pbr(.white, rough: 0.5)), 0, H * 0.4, 0, to: c)
            put(cylN(r * 0.45, H * 0.15, dark), 0, H * 0.87, 0, to: c)
            put(box(r * 1.4, 0.25, 0.25, dark), r * 0.5, H * 0.95, 0, to: c)
        default:
            return false
        }
        return true
    }

    func benchPro(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height: CGFloat) {
        let steel = pbr(UIColor(white: 0.4, alpha: 1), metal: 0.85, rough: 0.35)
        let dark = pbr(UIColor(white: 0.12, alpha: 1), metal: 0.3, rough: 0.5)
        put(box(zw, 0.6, zh, woodMat(1, warm: true), chamfer: 0.12), 0, height - 0.3, 0, to: c)
        put(box(zw - 1, 0.8, zh - 1, steel, chamfer: 0.1), 0, height - 1.0, 0, to: c)
        for (sx, sz) in corners4 { put(box(1.8, height - 3, 1.8, steel), sx * (zw / 2 - 1.5), (height - 3) / 2, sz * (zh / 2 - 1.5), to: c) }
        put(box(zw - 4, 1, 1, steel), 0, 3, -zh / 2 + 1.5, to: c)
        put(box(zw - 3.6, 0.6, zh - 3.2, pbr(UIColor(red: 0.45, green: 0.33, blue: 0.22, alpha: 1), rough: 0.7), chamfer: 0.15), 0, 3.4, 0, to: c)
        // caisson à tiroirs
        let dw = min(zw * 0.22, 9)
        let blue = paintM(0.20, 0.35, 0.58, metal: 0.5, rough: 0.4)
        let dx = zw / 2 - dw / 2 - 1.2
        put(box(dw, height - 3.4, zh - 2.6, blue, chamfer: 0.25), dx, (height - 3.4) / 2 + 0.2, 0, to: c)
        for i in 0..<3 {
            let y = 0.9 + CGFloat(i) * (height - 4.6) / 2.6 + 0.5
            put(box(dw - 0.4, (height - 4.6) / 3.2, 0.15, paintM(0.26, 0.42, 0.68, metal: 0.5), chamfer: 0.08), dx, y, (zh - 2.6) / 2 + 0.05, to: c)
            put(box(dw * 0.5, 0.2, 0.25, steel), dx, y + 0.2, (zh - 2.6) / 2 + 0.2, to: c)
        }
        // étau
        put(box(2.2, 1.8, 2.4, steel, chamfer: 0.2), -zw / 2 + 3.5, height + 0.9, zh / 2 - 2.4, to: c)
        let jaw = cylN(0.35, 2.6, steel); jaw.eulerAngles = v3(.pi / 2, 0, 0); put(jaw, -zw / 2 + 3.5, height + 1.0, zh / 2 + 0.6, to: c)
        // panneau d'outils
        put(box(zw * 0.86, 6, 0.4, pbr(UIColor(red: 0.30, green: 0.34, blue: 0.40, alpha: 1), metal: 0.5, rough: 0.5), chamfer: 0.15), 0, height + 3, -zh / 2 + 0.3, to: c)
        let tools: [UIColor] = [UIColor(red: 0.9, green: 0.2, blue: 0.15, alpha: 1), UIColor(red: 0.95, green: 0.75, blue: 0.1, alpha: 1), UIColor(red: 0.2, green: 0.5, blue: 0.9, alpha: 1), UIColor(white: 0.75, alpha: 1), UIColor(red: 0.9, green: 0.2, blue: 0.15, alpha: 1)]
        for (i, col) in tools.enumerated() {
            let x = -zw * 0.32 + CGFloat(i) * zw * 0.16
            put(box(0.5, 3 + CGFloat(i % 2), 0.4, pbr(col, metal: 0.4, rough: 0.5), chamfer: 0.1), x, height + 3, -zh / 2 + 0.7, to: c)
        }
        put(box(zw * 0.5, 0.3, 0.3, dark), 0, height + 6.3, -zh / 2 + 0.5, to: c)
    }

    func cabinetPro(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height H: CGFloat) {
        let steel = pbr(UIColor(white: 0.85, alpha: 1), metal: 0.9, rough: 0.2)
        let dark = pbr(UIColor(white: 0.12, alpha: 1), metal: 0.3, rough: 0.5)
        let body = paintM(0.62, 0.66, 0.72, metal: 0.6, rough: 0.4)
        put(box(zw, 1.2, zh, dark, chamfer: 0.2), 0, 0.6, 0, to: c)
        put(box(zw, H - 1.2, zh, body, chamfer: 0.4), 0, 1.2 + (H - 1.2) / 2, 0, to: c)
        for sx in [-1, 1] as [CGFloat] {
            put(box(zw / 2 - 0.25, H - 2.4, 0.25, paintM(0.70, 0.74, 0.80, metal: 0.6, rough: 0.35), chamfer: 0.1), sx * zw / 4, 1.2 + (H - 2.4) / 2 + 0.4, zh / 2 + 0.1, to: c)
            put(box(0.35, H * 0.25, 0.4, steel), sx * 0.9, H * 0.52, zh / 2 + 0.4, to: c)
        }
        for k in 0..<4 { put(box(zw * 0.5, 0.15, 0.1, dark), 0, H - 1.1 - CGFloat(k) * 0.4, zh / 2 + 0.28, to: c) }
        put(box(zw + 0.3, 0.6, zh + 0.3, pbr(UIColor(white: 0.9, alpha: 1), metal: 0.4, rough: 0.4), chamfer: 0.15), 0, H, 0, to: c)
    }
}

struct SnapshotItem: Identifiable { let id = UUID(); let image: UIImage }

struct ActivitySheet: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
