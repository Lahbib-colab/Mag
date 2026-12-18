import SwiftUI
import SceneKit

struct CameraCommand: Equatable {
    enum Kind: Equatable { case iso, top, front, focus, rotL, rotR, tiltUp, tiltDown }
    var id = UUID()
    var kind: Kind
}

struct CartonSpec: Hashable { var level: Int; var status: Int; var seed: Int }

struct SceneOptions: Equatable {
    var shadows = true, props = true, bloom = true, labels = true
    var ambiance = 0
}

struct Plan3DView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    @EnvironmentObject var settings: Settings
    @State private var selected: String?
    @State private var command: CameraCommand?
    @State private var showSettings = false

    private func cartons(for floor: Floor) -> [String: [CartonSpec]] {
        var out: [String: [CartonSpec]] = [:]
        for it in store.items {
            guard let m = store.match(it.loc), m.floor.id == floor.id else { continue }
            let li = m.level.flatMap { lv in m.zone.levels.firstIndex(where: { $0.id == lv.id }) } ?? 0
            let status = it.done ? 1 : (it.qty <= 1 ? 2 : 0)
            out[m.zone.id, default: []].append(CartonSpec(level: li, status: status, seed: it.id))
        }
        return out
    }

    var body: some View {
        Group {
            VStack(spacing: 8) {
                FloorPicker()
                if let floor = store.activeFloor {
                    ZStack(alignment: .topTrailing) {
                        SceneContainer(floor: floor,
                                       counts: Dictionary(floor.zones.filter { $0.isRack }.map { ($0.id, store.counts(forRack: $0.id)) }, uniquingKeysWith: { a, _ in a }),
                                       cartons: cartons(for: floor),
                                       highlight: nav.highlightZoneId,
                                       highlightLabel: nav.highlightLabel,
                                       highlightLevel: nav.highlightLevelId,
                                       legs: nav.legs.filter { $0.floorId == floor.id },
                                       opts: SceneOptions(shadows: settings.shadows3D, props: settings.props3D, bloom: settings.bloom3D, labels: settings.showLabels, ambiance: settings.ambiance3D),
                                       autoOrbit: settings.autoOrbit,
                                       freeOrbit: settings.free3D,
                                       command: command,
                                       onSelect: { selected = $0 })
                            .id(floor.id)
                        controls
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 1))
                    .padding(.horizontal, Theme.gap)
                } else {
                    ContentUnavailableView("Aucun plan", systemImage: "cube", description: Text("Importez votre sauvegarde Metifab ou chargez l'exemple dans les Réglages."))
                }
                if nav.highlightLabel == nil {
                    Text(settings.free3D ? "1 doigt : tourner · 2 doigts : déplacer · pincer : zoom · double-tap : cadrer" : "Glisser : déplacer · pincer : zoom · ↺ ↻ : pivoter de 90° · double-tap : cadrer").font(.caption2).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity).padding(.vertical, 8).padding(.horizontal, 8).glass(14).padding(.horizontal, Theme.gap).padding(.bottom, 4)
                }
            }
            .navigationTitle("Plan 3D")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { Button { showSettings = true } label: { Image(systemName: "gearshape") } }
                if !nav.legs.isEmpty || nav.highlightZoneId != nil {
                    ToolbarItem(placement: .topBarLeading) { Button("Effacer") { nav.clearRoute() } }
                }
            }
            .sheet(item: Binding(get: { selected.map { QRItem(text: $0) } }, set: { selected = $0?.text })) { s in
                ZoneSheet(zoneId: s.text).presentationDetents([.medium, .large])
            }
            .sheet(isPresented: $showSettings) { SettingsView() }
        }
    }

    private var controls: some View {
        VStack(spacing: 10) {
            ctl("rotate.left", "Pivoter à gauche de 90°") { command = CameraCommand(kind: .rotL) }
            ctl("rotate.right", "Pivoter à droite de 90°") { command = CameraCommand(kind: .rotR) }
            ctl("chevron.up", "Plus de dessus") { command = CameraCommand(kind: .tiltUp) }
            ctl("chevron.down", "Plus de face") { command = CameraCommand(kind: .tiltDown) }
            ctl("cube.transparent", "Vue d'ensemble") { command = CameraCommand(kind: .iso) }
            ctl("arrow.down.to.line", "Vue de dessus") { command = CameraCommand(kind: .top) }
            ctl("rectangle.portrait.arrowtriangle.2.outward", "Vue de face") { command = CameraCommand(kind: .front) }
            if nav.highlightZoneId != nil { ctl("scope", "Cadrer la cible") { command = CameraCommand(kind: .focus) } }
            Button { settings.autoOrbit.toggle(); Haptics.tap() } label: {
                Image(systemName: "rotate.3d").font(.system(size: 15, weight: .bold)).frame(width: 38, height: 38)
                    .foregroundStyle(settings.autoOrbit ? Theme.accent : Color.primary).glass(19)
            }.buttonStyle(.plain)
        }
        .padding(10)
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
    var command: CameraCommand?
    var onSelect: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView()
        v.backgroundColor = .black
        v.antialiasingMode = .multisampling4X
        v.allowsCameraControl = false
        v.rendersContinuously = true
        let co = context.coordinator
        co.view = v
        v.delegate = co
        co.installGestures(on: v)
        co.onSelect = onSelect
        co.autoOrbit = autoOrbit; co.freeOrbit = freeOrbit
        co.rebuild(floor: floor, counts: counts, cartons: cartons, highlight: highlight, level: highlightLevel, label: highlightLabel, legs: legs, opts: opts, resetCamera: true)
        co.signature = signature()
        co.lastHighlight = highlight
        return v
    }

    func updateUIView(_ v: SCNView, context: Context) {
        let co = context.coordinator
        co.onSelect = onSelect
        co.autoOrbit = autoOrbit
        if co.freeOrbit != freeOrbit { co.freeOrbit = freeOrbit; if !freeOrbit { co.snapView() } }
        let sig = signature()
        if sig != co.signature {
            co.signature = sig
            co.rebuild(floor: floor, counts: counts, cartons: cartons, highlight: highlight, level: highlightLevel, label: highlightLabel, legs: legs, opts: opts, resetCamera: false)
        }
        if highlight != co.lastHighlight {
            co.lastHighlight = highlight
            if let h = highlight { co.focus(zoneId: h) }
        }
        if let cmd = command, cmd.id != co.lastCommand {
            co.lastCommand = cmd.id
            co.run(cmd.kind, highlight: highlight)
        }
    }

    private func signature() -> String {
        let c = counts.keys.sorted().map { "\($0):\(counts[$0]!.todo)/\(counts[$0]!.done)/\(counts[$0]!.low)" }.joined(separator: ",")
        let k = cartons.keys.sorted().map { "\($0):\(cartons[$0]!.count)" }.joined(separator: ",")
        let l = legs.map { "\($0.points.count)-\(Int(Router.length($0.points)))" }.joined(separator: ",")
        let z = floor.zones.map { "\($0.id)@\($0.x),\($0.y),\($0.w),\($0.h),\($0.rot)" }.joined(separator: ";")
        return "\(floor.id)|\(z)|\(highlight ?? "")|\(highlightLevel ?? "")|\(c)|\(k)|\(l)|\(opts.shadows)\(opts.props)\(opts.bloom)\(opts.labels)\(opts.ambiance)"
    }

    // MARK: - Coordinateur : caméra orbitale maison + sélection
    final class Coordinator: NSObject, SCNSceneRendererDelegate, UIGestureRecognizerDelegate {
        weak var view: SCNView?
        var onSelect: (String) -> Void = { _ in }
        var signature = ""
        var lastHighlight: String?
        var lastCommand: UUID?
        var autoOrbit = false
        var freeOrbit = false
        private var interacting = false
        private var lastTime: TimeInterval = 0

        private var cam: SCNNode?
        private var animNode = SCNNode()
        private var target = SCNVector3(0, 0, 0)
        private var yaw: Float = 0
        private var pitch: Float = 0.85
        private var dist: Float = 400
        private var centers: [String: SCNVector3] = [:]
        private var floorCenter = SCNVector3(0, 0, 0)
        private var floorSpan: Float = 400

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
            for g in [orbit, pan, pinch, tap, dbl] as [UIGestureRecognizer] { g.delegate = self; v.addGestureRecognizer(g) }
        }

        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool { true }

        @objc func orbitPan(_ g: UIPanGestureRecognizer) {
            guard let v = g.view else { return }
            interacting = g.state == .began || g.state == .changed
            let t = g.translation(in: v); g.setTranslation(.zero, in: v)
            if freeOrbit {
                yaw -= Float(t.x) * 0.008
                pitch = min(1.52, max(0.05, pitch + Float(t.y) * 0.006))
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
            guard let v = g.view else { return }
            interacting = g.state == .began || g.state == .changed
            let t = g.translation(in: v); g.setTranslation(.zero, in: v)
            let k = dist * 0.0016
            let right = SCNVector3(cos(yaw), 0, -sin(yaw)), fwd = SCNVector3(-sin(yaw), 0, -cos(yaw))
            target.x += -right.x * Float(t.x) * k + fwd.x * Float(t.y) * k
            target.z += -right.z * Float(t.x) * k + fwd.z * Float(t.y) * k
            applyCamera()
        }

        @objc func zoom(_ g: UIPinchGestureRecognizer) {
            interacting = g.state == .began || g.state == .changed
            dist = min(floorSpan * 3, max(30, dist / Float(g.scale)))
            g.scale = 1
            applyCamera()
        }

        private func zoneId(at p: CGPoint) -> String? {
            guard let v = view else { return nil }
            let hits = v.hitTest(p, options: [.searchMode: SCNHitTestSearchMode.all.rawValue])
            for h in hits {
                var n: SCNNode? = h.node
                while let node = n {
                    if let name = node.name, name.hasPrefix("zone:") { return String(name.dropFirst(5)) }
                    n = node.parent
                }
            }
            return nil
        }

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let v = g.view else { return }
            if let id = zoneId(at: g.location(in: v)) { UIImpactFeedbackGenerator(style: .light).impactOccurred(); onSelect(id) }
        }

        @objc func doubleTapped(_ g: UITapGestureRecognizer) {
            guard let v = g.view else { return }
            if let id = zoneId(at: g.location(in: v)) { focus(zoneId: id) }
        }

        // MARK: Caméra
        private func applyCamera() {
            let cp = cos(pitch), sp = sin(pitch)
            cam?.position = SCNVector3(target.x + dist * cp * sin(yaw), target.y + dist * sp, target.z + dist * cp * cos(yaw))
            cam?.look(at: target)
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

        func run(_ kind: CameraCommand.Kind, highlight: String?) {
            switch kind {
            case .iso: animate(target: floorCenter, yaw: freeOrbit ? .pi / 4 : 0, pitch: 0.85, dist: floorSpan * 1.25)
            case .top: animate(target: floorCenter, yaw: snappedYaw(), pitch: 1.5, dist: floorSpan * 1.15)
            case .front: animate(target: floorCenter, yaw: snappedYaw(), pitch: 0.2, dist: floorSpan * 1.1)
            case .rotL: animate(target: target, yaw: snappedYaw() - .pi / 2, pitch: pitch, dist: dist, duration: 0.55)
            case .rotR: animate(target: target, yaw: snappedYaw() + .pi / 2, pitch: pitch, dist: dist, duration: 0.55)
            case .tiltUp: animate(target: target, yaw: yaw, pitch: min(1.5, pitch + 0.25), dist: dist, duration: 0.4)
            case .tiltDown: animate(target: target, yaw: yaw, pitch: max(0.2, pitch - 0.25), dist: dist, duration: 0.4)
            case .focus: if let h = highlight { focus(zoneId: h) } else { run(.iso, highlight: nil) }
            }
        }

        private func snappedYaw() -> Float { (yaw / (.pi / 2)).rounded() * (.pi / 2) }

        /// Remet la vue d'aplomb (alignée sur les axes) quand on quitte la rotation libre.
        func snapView() { animate(target: target, yaw: snappedYaw(), pitch: min(1.5, max(0.3, pitch)), dist: dist, duration: 0.5) }

        func focus(zoneId: String) {
            guard let c = centers[zoneId] else { return }
            animate(target: c, yaw: yaw, pitch: max(0.6, pitch), dist: min(dist, 170))
        }

        func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
            let dt = lastTime == 0 ? 0 : Float(time - lastTime)
            lastTime = time
            if autoOrbit && !interacting && dt < 0.2 { yaw += dt * 0.18; applyCamera() }
        }

        // MARK: Construction de la scène
        func rebuild(floor: Floor, counts: [String: (todo: Int, done: Int, low: Int)], cartons: [String: [CartonSpec]],
                     highlight: String?, level: String?, label: String?, legs: [RouteLeg], opts: SceneOptions, resetCamera: Bool) {
            guard let v = view else { return }
            let b = SceneBuilder(floor: floor, counts: counts, cartons: cartons, highlight: highlight, level: level, label: label, legs: legs, opts: opts)
            let scene = b.build()
            centers = b.centers
            floorCenter = SCNVector3(Float(b.W / 2), 0, Float(b.D / 2))
            floorSpan = Float(max(b.W, b.D))
            animNode = SCNNode(); scene.rootNode.addChildNode(animNode)
            let camNode = SCNNode()
            let cam = SCNCamera()
            cam.zNear = 1; cam.zFar = 8000; cam.fieldOfView = 45
            cam.wantsHDR = opts.bloom
            if opts.bloom { cam.bloomIntensity = 0.8; cam.bloomThreshold = 0.82; cam.bloomBlurRadius = 10 }
            cam.vignettingIntensity = 0.35; cam.vignettingPower = 1
            camNode.camera = cam
            scene.rootNode.addChildNode(camNode)
            self.cam = camNode
            if resetCamera || dist < 1 {
                target = floorCenter; yaw = 0; pitch = 0.85; dist = floorSpan * 1.25
            }
            v.scene = scene
            v.pointOfView = camNode
            applyCamera()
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

    init(floor: Floor, counts: [String: (todo: Int, done: Int, low: Int)], cartons: [String: [CartonSpec]],
         highlight: String?, level: String?, label: String?, legs: [RouteLeg], opts: SceneOptions) {
        self.floor = floor; self.counts = counts; self.cartons = cartons; self.highlight = highlight; self.highlightLevel = level; self.label = label; self.legs = legs; self.opts = opts
        var c: [String: SCNVector3] = [:]
        for z in floor.zones { c[z.id] = SCNVector3(Float(z.x + z.w / 2), Float(16), Float(z.y + z.h / 2)) }
        centers = c
    }

    static let heights: [String: CGFloat] = ["rack": 32, "wall": 40, "door": 22, "stairs": 40, "bench": 10, "lift": 40, "cart": 14,
                                            "compressor": 20, "palletjack": 8, "pallet": 6, "carton": 14, "forklift": 26, "cabinet": 30,
                                            "dockdoor": 30, "window": 18, "computer": 6]

    // Helpers
    private func v3(_ x: CGFloat, _ y: CGFloat, _ z: CGFloat) -> SCNVector3 { SCNVector3(Float(x), Float(y), Float(z)) }

    private func pbr(_ c: UIColor, metal: CGFloat = 0.1, rough: CGFloat = 0.6, emissive: UIColor? = nil, alpha: CGFloat = 1) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = c.withAlphaComponent(alpha)
        m.metalness.contents = metal
        m.roughness.contents = rough
        if let e = emissive { m.emission.contents = e }
        if alpha < 1 { m.isDoubleSided = true; m.transparencyMode = .dualLayer; m.writesToDepthBuffer = false }
        return m
    }

    private func box(_ w: CGFloat, _ h: CGFloat, _ l: CGFloat, _ m: SCNMaterial, chamfer: CGFloat = 0.25) -> SCNNode {
        let g = SCNBox(width: w, height: h, length: l, chamferRadius: min(chamfer, min(w, h, l) / 2.5))
        g.materials = [m]
        return SCNNode(geometry: g)
    }

    private func put(_ n: SCNNode, _ x: CGFloat, _ y: CGFloat, _ z: CGFloat, to p: SCNNode) { n.position = v3(x, y, z); p.addChildNode(n) }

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
        sun.light?.shadowRadius = 5
        sun.light?.shadowSampleCount = 8
        sun.light?.shadowColor = UIColor(white: 0, alpha: 0.55)
        sun.light?.shadowMapSize = CGSize(width: 2048, height: 2048)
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
        addRoute(to: world)
        return scene
    }

    // MARK: Zones
    private func buildZone(_ z: Zone) -> SCNNode {
        let zw = CGFloat(z.w), zh = CGFloat(z.h)
        let container = SCNNode()
        container.name = "zone:\(z.id)"
        container.position = v3(CGFloat(z.x) + zw / 2, 0, CGFloat(z.y) + zh / 2)
        container.eulerAngles = v3(0, -CGFloat(z.rot) * .pi / 180, 0)
        let isHL = highlight == z.id
        let height = (z.height3d.flatMap { $0 > 0 ? $0 : nil }).map { CGFloat($0) } ?? (SceneBuilder.heights[z.type] ?? 20)
        let hl = UIColor(red: 1, green: 0.55, blue: 0.1, alpha: 1)

        switch z.type {
        case "room": room(z, container)
        case "rack": rack(z, container, height: height, isHL: isHL, hl: hl)
        case "wall": along(container, zw, zh) { n, L, T in
            let m = pbr(UIColor(white: 0.78, alpha: 1), metal: 0, rough: 0.8, alpha: 0.88)
            self.put(self.box(L, height, T, m, chamfer: 0.2), 0, height / 2, 0, to: n)
            self.put(self.box(L + 0.4, 1, T + 0.6, self.pbr(UIColor(white: 0.95, alpha: 1), rough: 0.5), chamfer: 0.2), 0, height, 0, to: n) }
        case "door": door(container, zw, zh, height: height, isHL: isHL, hl: hl)
        case "dockdoor": dockDoor(container, zw, zh, height: height)
        case "window": window(container, zw, zh)
        case "stairs": stairs(container, zw, zh, height: height, color: UIColor(Theme.color(for: "stairs")))
        case "lift": lift(container, zw, zh, height: height)
        case "bench": bench(container, zw, zh, height: height)
        case "pallet": pallet(container, zw, zh)
        case "cabinet":
            put(box(zw, height, zh, pbr(UIColor(red: 0.55, green: 0.58, blue: 0.62, alpha: 1), metal: 0.6, rough: 0.4), chamfer: 0.4), 0, height / 2, 0, to: container)
            put(box(0.5, height * 0.9, 0.4, pbr(.black, rough: 0.5)), 0, height / 2, zh / 2 + 0.1, to: container)
            for sx in [-1, 1] as [CGFloat] { put(box(0.6, 5, 0.8, pbr(UIColor(white: 0.85, alpha: 1), metal: 0.9, rough: 0.2)), sx * 1.4, height / 2, zh / 2 + 0.5, to: container) }
        case "cart":
            put(box(zw, 1.6, zh, pbr(UIColor(red: 0.30, green: 0.34, blue: 0.40, alpha: 1), metal: 0.7, rough: 0.35)), 0, 5, 0, to: container)
            for (sx, sz) in [(-1, -1), (1, -1), (-1, 1), (1, 1)] as [(CGFloat, CGFloat)] {
                let wheel = SCNNode(geometry: SCNCylinder(radius: 2, height: 1.4)); wheel.geometry?.firstMaterial = pbr(.black, rough: 0.9)
                wheel.eulerAngles = v3(0, 0, .pi / 2); put(wheel, sx * (zw / 2 - 2), 2, sz * (zh / 2 - 3), to: container)
            }
            put(box(zw, 9, 0.8, pbr(UIColor(red: 0.30, green: 0.34, blue: 0.40, alpha: 1), metal: 0.7, rough: 0.35)), 0, 10, -zh / 2 + 0.4, to: container)
        case "carton":
            put(box(zw, height, zh, pbr(UIColor(red: 0.76, green: 0.60, blue: 0.38, alpha: 1), rough: 0.8), chamfer: 0.3), 0, height / 2, 0, to: container)
            put(box(zw * 0.15, 0.2, zh + 0.1, pbr(UIColor(red: 0.85, green: 0.78, blue: 0.6, alpha: 1), rough: 0.5)), 0, height + 0.05, 0, to: container)
        default:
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

    private func room(_ z: Zone, _ container: SCNNode) {
        let zw = CGFloat(z.w), zh = CGFloat(z.h), t: CGFloat = 4, H: CGFloat = 40
        let glass = pbr(UIColor(red: 0.72, green: 0.78, blue: 0.90, alpha: 1), metal: 0.1, rough: 0.25, alpha: 0.18)
        let base = pbr(UIColor(red: 0.22, green: 0.24, blue: 0.30, alpha: 1), rough: 0.6)
        let cap = pbr(UIColor(white: 0.9, alpha: 1), rough: 0.4)
        let parts: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [(zw, t, 0, -zh / 2 + t / 2), (zw, t, 0, zh / 2 - t / 2), (t, zh, -zw / 2 + t / 2, 0), (t, zh, zw / 2 - t / 2, 0)]
        for p in parts {
            put(box(p.0, H, p.1, glass, chamfer: 0), p.2, H / 2, p.3, to: container)
            put(box(p.0 + 0.1, 4, p.1 + 0.4, base, chamfer: 0.2), p.2, 2, p.3, to: container)
            put(box(p.0 + 0.2, 0.9, p.1 + 0.6, cap, chamfer: 0.2), p.2, H, p.3, to: container)
        }
    }

    private func rack(_ z: Zone, _ c: SCNNode, height: CGFloat, isHL: Bool, hl: UIColor) {
        let zw = CGFloat(z.w), zh = CGFloat(z.h)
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
        for (sx, sz) in [(-1, -1), (1, -1), (-1, 1), (1, 1)] as [(CGFloat, CGFloat)] {
            put(box(1.6, height, 1.6, postM, chamfer: 0.2), sx * (zw / 2 - 0.8), height / 2, sz * (zh / 2 - 0.8), to: c)
        }
        let usable = height - 3
        let lh = usable / CGFloat(n)
        let hlIdx: Int? = isHL ? z.levels.firstIndex(where: { $0.id == highlightLevel }) : nil
        let hlBeam = pbr(UIColor(red: 1, green: 0.78, blue: 0.25, alpha: 1), metal: 0.2, rough: 0.35, emissive: hl)
        hlBeam.emission.intensity = 0.9
        for i in 0..<n {
            let y = 3 + CGFloat(i) * lh
            let bm = (hlIdx == i) ? hlBeam : beamM
            for sz in [-1, 1] as [CGFloat] { put(box(zw - 1.6, 2.2, 1.0, bm, chamfer: 0.2), 0, y, sz * (zh / 2 - 0.9), to: c) }
            put(box(zw - 2.2, 0.5, zh - 2.0, deckM, chamfer: 0.1), 0, y + 0.9, 0, to: c)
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
        put(box(zw - 1.6, 2.2, 1.0, beamM, chamfer: 0.2), 0, height - 1, -zh / 2 + 0.9, to: c)
        put(box(zw - 1.6, 2.2, 1.0, beamM, chamfer: 0.2), 0, height - 1, zh / 2 - 0.9, to: c)

        // Cartons : un par pièce stockée, posé sur son niveau
        if opts.props, let specs = cartons[z.id] {
            var perLevel: [Int: [CartonSpec]] = [:]
            for s in specs { perLevel[min(s.level, n - 1), default: []].append(s) }
            for (li, list) in perLevel {
                let shown = Array(list.prefix(3))
                let slot = (zw - 4) / CGFloat(max(1, shown.count))
                let baseY = 3 + CGFloat(li) * lh + 1.15
                for (idx, s) in shown.enumerated() {
                    let r = CGFloat((s.seed &* 2654435761) % 1000) / 1000
                    let ch = min(lh - 2.5, 6 + r * 6), cw = slot * (0.62 + 0.25 * r), cd = (zh - 4) * (0.6 + 0.3 * (1 - r))
                    let col: UIColor
                    switch s.status {
                    case 1: col = UIColor(red: 0.46, green: 0.66, blue: 0.48, alpha: 1)
                    case 2: col = UIColor(red: 0.90, green: 0.62, blue: 0.22, alpha: 1)
                    default: col = UIColor(red: 0.76, green: 0.60, blue: 0.38, alpha: 1)
                    }
                    let b = box(cw, ch, cd, pbr(col, rough: 0.85), chamfer: 0.3)
                    put(b, -zw / 2 + 2 + slot * (CGFloat(idx) + 0.5), baseY + ch / 2, 0, to: c)
                    put(box(cw * 0.7, 0.15, 0.5, pbr(.white, rough: 0.6)), -zw / 2 + 2 + slot * (CGFloat(idx) + 0.5), baseY + ch * 0.6, cd / 2 + 0.1, to: c)
                    put(box(cw * 0.18, ch + 0.1, cd + 0.1, pbr(UIColor(red: 0.85, green: 0.78, blue: 0.62, alpha: 1), rough: 0.5)), -zw / 2 + 2 + slot * (CGFloat(idx) + 0.5), baseY + ch / 2, 0, to: c)
                }
            }
        }

        if opts.labels {
            let text = SCNText(string: z.label, extrusionDepth: 0.2)
            text.font = UIFont.boldSystemFont(ofSize: 6); text.flatness = 0.3
            text.firstMaterial = pbr(.white, rough: 0.4, emissive: UIColor(white: 0.5, alpha: 1))
            let tn = SCNNode(geometry: text)
            let (mn, mx) = tn.boundingBox
            tn.pivot = SCNMatrix4MakeTranslation((mn.x + mx.x) / 2, (mn.y + mx.y) / 2, 0)
            let s = min(1, Float(zw * 0.8) / max(1, mx.x - mn.x))
            tn.scale = SCNVector3(s, s, s)
            tn.eulerAngles = v3(-.pi / 2, 0, 0)
            tn.position = v3(0, height + 1.6, 0)
            c.addChildNode(tn)
        }
    }

    private func door(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height: CGFloat, isHL: Bool, hl: UIColor) {
        along(c, zw, zh) { n, L, T in
            let frame = self.pbr(UIColor(red: 0.30, green: 0.22, blue: 0.15, alpha: 1), rough: 0.6, emissive: isHL ? hl.withAlphaComponent(0.5) : nil)
            let leaf = self.pbr(UIColor(red: 0.58, green: 0.40, blue: 0.24, alpha: 1), metal: 0.05, rough: 0.55)
            self.put(self.box(2.4, height, T + 1, frame), -L / 2 + 1.2, height / 2, 0, to: n)
            self.put(self.box(2.4, height, T + 1, frame), L / 2 - 1.2, height / 2, 0, to: n)
            self.put(self.box(L, 2.4, T + 1, frame), 0, height - 1.2, 0, to: n)
            let pivot = SCNNode(); pivot.position = self.v3(-L / 2 + 2.4, 0, 0); pivot.eulerAngles = self.v3(0, -1.15, 0)
            self.put(self.box(L - 4.8, height - 2.6, 1.1, leaf, chamfer: 0.2), (L - 4.8) / 2, (height - 2.6) / 2, 0, to: pivot)
            self.put(self.box(0.8, 0.8, 1.6, self.pbr(UIColor(white: 0.85, alpha: 1), metal: 0.95, rough: 0.2)), L - 4.8 - 1.5, height * 0.45, 0, to: pivot)
            n.addChildNode(pivot)
        }
    }

    private func dockDoor(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height: CGFloat) {
        along(c, zw, zh) { n, L, T in
            let frame = self.pbr(UIColor(white: 0.35, alpha: 1), metal: 0.6, rough: 0.4)
            let slat = self.pbr(UIColor(red: 0.82, green: 0.58, blue: 0.26, alpha: 1), metal: 0.5, rough: 0.45)
            self.put(self.box(3, height, T + 1, frame), -L / 2 + 1.5, height / 2, 0, to: n)
            self.put(self.box(3, height, T + 1, frame), L / 2 - 1.5, height / 2, 0, to: n)
            self.put(self.box(L, 3, T + 1.5, frame), 0, height - 1.5, 0, to: n)
            for i in 0..<5 { self.put(self.box(L - 6, 1.6, 1.2, slat, chamfer: 0.2), 0, height - 5 - CGFloat(i) * 1.9, 0, to: n) }
        }
    }

    private func window(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat) {
        along(c, zw, zh) { n, L, T in
            let wall = self.pbr(UIColor(white: 0.85, alpha: 1), metal: 0, rough: 0.8)
            let frame = self.pbr(UIColor(white: 0.92, alpha: 1), metal: 0.3, rough: 0.35)
            let glass = self.pbr(UIColor(red: 0.55, green: 0.78, blue: 0.95, alpha: 1), metal: 0.9, rough: 0.05, alpha: 0.30)
            self.put(self.box(L, 10, T, wall, chamfer: 0.1), 0, 5, 0, to: n)
            self.put(self.box(L, 12, T, wall, chamfer: 0.1), 0, 34, 0, to: n)
            self.put(self.box(L - 1, 18, 0.5, glass, chamfer: 0), 0, 19, 0, to: n)
            for sx in [-1, 1] as [CGFloat] { self.put(self.box(1.2, 18.6, T + 0.4, frame), sx * (L / 2 - 0.6), 19, 0, to: n) }
            for sy in [10.3, 27.7] as [CGFloat] { self.put(self.box(L, 1.0, T + 0.5, frame), 0, sy, 0, to: n) }
            self.put(self.box(0.7, 18, T + 0.3, frame), 0, 19, 0, to: n)
        }
    }

    private func stairs(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat, height: CGFloat, color: UIColor) {
        let steps = 10
        let m = pbr(color, metal: 0.2, rough: 0.6)
        for i in 0..<steps {
            let sh = height * CGFloat(i + 1) / CGFloat(steps)
            put(box(zw, sh, zh / CGFloat(steps), m, chamfer: 0.15), 0, sh / 2, -zh / 2 + zh / CGFloat(steps) * (CGFloat(i) + 0.5), to: c)
        }
        let rail = pbr(UIColor(white: 0.85, alpha: 1), metal: 0.9, rough: 0.25)
        let ang = atan2(height, zh), len = hypot(height, zh)
        for sx in [-1, 1] as [CGFloat] {
            let r = box(0.8, 0.8, len, rail, chamfer: 0.2)
            r.position = v3(sx * (zw / 2 - 0.5), height / 2 + 8, 0); r.eulerAngles = v3(-ang, 0, 0)
            c.addChildNode(r)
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

    private func pallet(_ c: SCNNode, _ zw: CGFloat, _ zh: CGFloat) {
        let wood = pbr(UIColor(red: 0.70, green: 0.55, blue: 0.34, alpha: 1), rough: 0.85)
        for i in 0..<5 { put(box(zw, 0.9, zh / 7, wood, chamfer: 0.1), 0, 5.3, -zh / 2 + zh / 10 + CGFloat(i) * zh / 5.2, to: c) }
        for sx in [-1, 0, 1] as [CGFloat] { put(box(zw / 8, 3.6, zh, wood, chamfer: 0.1), sx * (zw / 2 - zw / 16), 3, 0, to: c) }
        for i in 0..<3 { put(box(zw, 0.9, zh / 7, wood, chamfer: 0.1), 0, 0.5, -zh / 2 + zh / 10 + CGFloat(i) * zh / 2.4, to: c) }
    }

    private func addPin(to c: SCNNode, height: CGFloat) {
        let hl = UIColor(red: 1, green: 0.55, blue: 0.1, alpha: 1)
        let cone = SCNCone(topRadius: 0, bottomRadius: 4.5, height: 9)
        cone.firstMaterial = pbr(hl, rough: 0.3, emissive: hl)
        let pin = SCNNode(geometry: cone)
        pin.eulerAngles = v3(.pi, 0, 0)
        pin.position = v3(0, height + 16, 0)
        pin.runAction(.repeatForever(.sequence([.moveBy(x: 0, y: 4, z: 0, duration: 0.6), .moveBy(x: 0, y: -4, z: 0, duration: 0.6)])))
        c.addChildNode(pin)
        if let l = label, !l.isEmpty {
            let t = SCNText(string: l, extrusionDepth: 0.4)
            t.font = UIFont.boldSystemFont(ofSize: 5); t.flatness = 0.3
            t.firstMaterial = pbr(.white, rough: 0.4, emissive: .white)
            let tn = SCNNode(geometry: t)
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
