import SwiftUI
import SceneKit

struct Plan3DView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    @State private var selected: String?

    var body: some View {
        NavigationStack {
            VStack(spacing: 8) {
                FloorPicker().padding(.horizontal)
                if let floor = store.activeFloor {
                    SceneContainer(floor: floor,
                                   counts: Dictionary(floor.zones.filter { $0.isRack }.map { ($0.id, store.counts(forRack: $0.id)) }, uniquingKeysWith: { a, _ in a }),
                                   highlight: nav.highlightZoneId,
                                   legs: nav.legs.filter { $0.floorId == floor.id },
                                   onSelect: { selected = $0 })
                        .id(floor.id)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .padding(.horizontal, 8)
                } else {
                    ContentUnavailableView("Aucun plan", systemImage: "cube", description: Text("Importez votre sauvegarde Metifab ou chargez l'exemple dans l'onglet Emplacements."))
                }
                if let l = nav.highlightLabel {
                    Label("Cible : \(l)", systemImage: "mappin.and.ellipse").font(.footnote.weight(.semibold)).foregroundStyle(Theme.highlight)
                } else {
                    Text("Glissez pour tourner · pincez pour zoomer · touchez un rack").font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.bottom, 6)
            .navigationTitle("Plan 3D")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !nav.legs.isEmpty || nav.highlightZoneId != nil {
                    ToolbarItem(placement: .topBarLeading) { Button("Effacer") { nav.clearRoute() } }
                }
            }
            .sheet(item: Binding(get: { selected.map { QRItem(text: $0) } }, set: { selected = $0?.text })) { s in
                ZoneSheet(zoneId: s.text).presentationDetents([.medium, .large])
            }
        }
    }
}

struct SceneContainer: UIViewRepresentable {
    var floor: Floor
    var counts: [String: (todo: Int, done: Int, low: Int)]
    var highlight: String?
    var legs: [RouteLeg]
    var onSelect: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let v = SCNView()
        v.backgroundColor = UIColor(red: 0.03, green: 0.03, blue: 0.05, alpha: 1)
        v.antialiasingMode = .multisampling4X
        v.allowsCameraControl = true
        v.autoenablesDefaultLighting = false
        let scene = SCNScene()
        v.scene = scene
        let tap = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.tapped(_:)))
        v.addGestureRecognizer(tap)
        context.coordinator.view = v
        context.coordinator.rebuild(floor: floor, counts: counts, highlight: highlight, legs: legs, resetCamera: true)
        return v
    }

    func updateUIView(_ v: SCNView, context: Context) {
        context.coordinator.onSelect = onSelect
        let sig = signature()
        if sig != context.coordinator.signature {
            context.coordinator.rebuild(floor: floor, counts: counts, highlight: highlight, legs: legs, resetCamera: false)
            context.coordinator.signature = sig
        }
    }

    private func signature() -> String {
        let c = counts.keys.sorted().map { "\($0):\(counts[$0]!.todo)/\(counts[$0]!.done)/\(counts[$0]!.low)" }.joined(separator: ",")
        let l = legs.map { "\($0.points.count)-\(Int(Router.length($0.points)))" }.joined(separator: ",")
        return "\(floor.id)|\(floor.zones.count)|\(highlight ?? "")|\(c)|\(l)"
    }

    final class Coordinator: NSObject {
        weak var view: SCNView?
        var onSelect: (String) -> Void = { _ in }
        var signature = ""

        static let typeHeight: [String: CGFloat] = ["rack": 32, "wall": 40, "door": 20, "stairs": 40, "bench": 10, "lift": 40, "cart": 14,
                                                     "compressor": 20, "palletjack": 8, "pallet": 6, "carton": 14, "forklift": 26, "cabinet": 30,
                                                     "dockdoor": 30, "window": 18, "computer": 6]

        @objc func tapped(_ g: UITapGestureRecognizer) {
            guard let v = view else { return }
            let hits = v.hitTest(g.location(in: v), options: [.searchMode: SCNHitTestSearchMode.all.rawValue])
            for h in hits {
                var n: SCNNode? = h.node
                while let node = n {
                    if let name = node.name, name.hasPrefix("zone:") { onSelect(String(name.dropFirst(5))); return }
                    n = node.parent
                }
            }
        }

        private func mat(_ c: UIColor, emissive: UIColor? = nil, alpha: CGFloat = 1) -> SCNMaterial {
            let m = SCNMaterial()
            m.diffuse.contents = c.withAlphaComponent(alpha)
            m.lightingModel = .blinn
            if let e = emissive { m.emission.contents = e }
            if alpha < 1 { m.isDoubleSided = true; m.transparencyMode = .dualLayer }
            return m
        }

        private func box(_ w: CGFloat, _ h: CGFloat, _ l: CGFloat, _ m: SCNMaterial) -> SCNNode {
            let g = SCNBox(width: w, height: h, length: l, chamferRadius: 0)
            g.materials = [m]
            return SCNNode(geometry: g)
        }

        func rebuild(floor: Floor, counts: [String: (todo: Int, done: Int, low: Int)], highlight: String?, legs: [RouteLeg], resetCamera: Bool) {
            guard let scene = view?.scene else { return }
            scene.rootNode.childNode(withName: "world", recursively: false)?.removeFromParentNode()
            let world = SCNNode(); world.name = "world"
            scene.rootNode.addChildNode(world)

            let dim = floor.dimensions
            let W = CGFloat(dim.width), D = CGFloat(dim.height)

            // Sol
            let ground = box(W, 1, D, mat(UIColor(red: 0.12, green: 0.13, blue: 0.18, alpha: 1)))
            ground.position = SCNVector3(W / 2, -0.5, D / 2)
            world.addChildNode(ground)

            let hlColor = UIColor(red: 1, green: 0.55, blue: 0.1, alpha: 1)

            for z in floor.zones {
                let zx = CGFloat(z.x), zy = CGFloat(z.y), zw = CGFloat(z.w), zh = CGFloat(z.h)
                let container = SCNNode()
                container.name = "zone:\(z.id)"
                let isHL = highlight == z.id

                if z.type == "room" {
                    let t: CGFloat = 4, H: CGFloat = 40
                    let wm = mat(UIColor(white: 0.62, alpha: 1), alpha: 0.35)
                    let parts: [(CGFloat, CGFloat, CGFloat, CGFloat)] = [
                        (zw, t, zx + zw / 2, zy + t / 2), (zw, t, zx + zw / 2, zy + zh - t / 2),
                        (t, zh, zx + t / 2, zy + zh / 2), (t, zh, zx + zw - t / 2, zy + zh / 2)]
                    for p in parts {
                        let n = box(p.0, H, p.1, wm); n.position = SCNVector3(p.2, H / 2, p.3); container.addChildNode(n)
                    }
                    world.addChildNode(container)
                    continue
                }

                let height = CGFloat(z.height3d.flatMap { $0 > 0 ? $0 : nil } ?? Double(Coordinator.typeHeight[z.type] ?? 20))
                var base = UIColor(Theme.color(for: z.type))
                if z.isRack, let k = counts[z.id] { base = UIColor(Theme.rackColor(todo: k.todo, done: k.done, low: k.low)) }

                if z.isRack {
                    let n = max(1, z.levels.count)
                    let post = mat(base.withAlphaComponent(1), emissive: isHL ? hlColor.withAlphaComponent(0.6) : nil)
                    let shelf = mat(base, emissive: isHL ? hlColor.withAlphaComponent(0.5) : nil)
                    for i in 0..<n {
                        let slab = box(zw, 1.2, zh, shelf)
                        slab.position = SCNVector3(0, CGFloat(i) * height / CGFloat(n) + 0.6, 0)
                        container.addChildNode(slab)
                    }
                    let top = box(zw, 1.2, zh, shelf); top.position = SCNVector3(0, height, 0); container.addChildNode(top)
                    for (dx, dz) in [(-1, -1), (1, -1), (-1, 1), (1, 1)] as [(CGFloat, CGFloat)] {
                        let p = box(1.4, height, 1.4, post)
                        p.position = SCNVector3(dx * (zw / 2 - 0.7), height / 2, dz * (zh / 2 - 0.7))
                        container.addChildNode(p)
                    }
                    // Cartons visibles sur les niveaux occupés
                    if let k = counts[z.id], k.todo + k.done > 0 {
                        let carton = mat(UIColor(red: 0.72, green: 0.55, blue: 0.34, alpha: 1))
                        let filled = min(n, k.todo + k.done)
                        for i in 0..<filled {
                            let c = box(zw * 0.7, height / CGFloat(n) * 0.55, zh * 0.7, carton)
                            c.position = SCNVector3(0, CGFloat(i) * height / CGFloat(n) + 1.2 + height / CGFloat(n) * 0.275, 0)
                            container.addChildNode(c)
                        }
                    }
                    // Étiquette
                    let text = SCNText(string: z.label, extrusionDepth: 0.2)
                    text.font = UIFont.boldSystemFont(ofSize: 6)
                    text.flatness = 0.4
                    text.firstMaterial?.diffuse.contents = UIColor.white
                    let tn = SCNNode(geometry: text)
                    let (mn, mx) = tn.boundingBox
                    tn.pivot = SCNMatrix4MakeTranslation((mn.x + mx.x) / 2, (mn.y + mx.y) / 2, 0)
                    let s = min(1, Float(zw * 0.8) / max(1, mx.x - mn.x))
                    tn.scale = SCNVector3(s, s, s)
                    tn.eulerAngles = SCNVector3(-Float.pi / 2, 0, 0)
                    tn.position = SCNVector3(0, height + 1.6, 0)
                    container.addChildNode(tn)
                } else if z.type == "stairs" {
                    let steps = 8
                    let m = mat(base)
                    for i in 0..<steps {
                        let sh = height * CGFloat(i + 1) / CGFloat(steps)
                        let s = box(zw, sh, zh / CGFloat(steps), m)
                        s.position = SCNVector3(0, sh / 2, -zh / 2 + zh / CGFloat(steps) * (CGFloat(i) + 0.5))
                        container.addChildNode(s)
                    }
                } else if z.type == "door" || z.type == "window" || z.type == "dockdoor" {
                    let n = box(zw, height, max(2, zh), mat(base, emissive: isHL ? hlColor : nil, alpha: z.type == "window" ? 0.5 : 0.95))
                    n.position = SCNVector3(0, height / 2, 0); container.addChildNode(n)
                } else {
                    let alpha: CGFloat = z.type == "lift" ? 0.55 : 1
                    let n = box(zw, height, zh, mat(base, emissive: isHL ? hlColor : nil, alpha: alpha))
                    n.position = SCNVector3(0, height / 2, 0); container.addChildNode(n)
                }

                container.position = SCNVector3(zx + zw / 2, 0, zy + zh / 2)
                container.eulerAngles = SCNVector3(0, -Float(z.rot) * .pi / 180, 0)
                world.addChildNode(container)

                if isHL {
                    // Repère flottant au-dessus de la cible
                    let cone = SCNCone(topRadius: 0, bottomRadius: 5, height: 10)
                    cone.firstMaterial = mat(hlColor, emissive: hlColor)
                    let pin = SCNNode(geometry: cone)
                    pin.eulerAngles = SCNVector3(Float.pi, 0, 0)
                    pin.position = SCNVector3(zx + zw / 2, height + 18, zy + zh / 2)
                    pin.runAction(.repeatForever(.sequence([.moveBy(x: 0, y: 5, z: 0, duration: 0.6), .moveBy(x: 0, y: -5, z: 0, duration: 0.6)])))
                    world.addChildNode(pin)
                }
            }

            // Itinéraire : ruban au sol + bille qui parcourt le trajet
            let routeColor = UIColor(Theme.route)
            for leg in legs where leg.points.count > 1 {
                var actions: [SCNAction] = []
                for i in 1..<leg.points.count {
                    let a = leg.points[i - 1], b = leg.points[i]
                    let dx = b.x - a.x, dz = b.y - a.y
                    let len = max(0.1, hypot(dx, dz))
                    let seg = box(len + 2.5, 0.8, 2.5, mat(routeColor, emissive: routeColor.withAlphaComponent(0.7)))
                    seg.position = SCNVector3((a.x + b.x) / 2, 0.6, (a.y + b.y) / 2)
                    seg.eulerAngles = SCNVector3(0, -atan2(dz, dx), 0)
                    world.addChildNode(seg)
                    actions.append(.move(to: SCNVector3(b.x, 3, b.y), duration: Double(len) / 60))
                }
                let ball = SCNNode(geometry: SCNSphere(radius: 3.2))
                ball.geometry?.firstMaterial = mat(.white, emissive: .white)
                ball.position = SCNVector3(leg.points[0].x, 3, leg.points[0].y)
                ball.runAction(.repeatForever(.sequence(actions + [.move(to: SCNVector3(leg.points[0].x, 3, leg.points[0].y), duration: 0.01), .wait(duration: 0.6)])))
                world.addChildNode(ball)
            }

            if scene.rootNode.childNode(withName: "lights", recursively: false) == nil {
                let lights = SCNNode(); lights.name = "lights"
                let amb = SCNNode(); amb.light = SCNLight(); amb.light?.type = .ambient; amb.light?.intensity = 650
                let sun = SCNNode(); sun.light = SCNLight(); sun.light?.type = .directional; sun.light?.intensity = 900
                sun.eulerAngles = SCNVector3(-Float.pi / 3, Float.pi / 5, 0)
                lights.addChildNode(amb); lights.addChildNode(sun)
                scene.rootNode.addChildNode(lights)
            }

            if resetCamera || scene.rootNode.childNode(withName: "cam", recursively: false) == nil {
                scene.rootNode.childNode(withName: "cam", recursively: false)?.removeFromParentNode()
                let cam = SCNNode(); cam.name = "cam"
                cam.camera = SCNCamera(); cam.camera?.zFar = 5000; cam.camera?.fieldOfView = 50
                let dist = max(W, D) * 1.15
                cam.position = SCNVector3(W / 2, dist * 0.8, D / 2 + dist * 0.75)
                cam.look(at: SCNVector3(W / 2, 0, D / 2))
                scene.rootNode.addChildNode(cam)
                view?.pointOfView = cam
                view?.defaultCameraController.interactionMode = .orbitTurntable
                view?.defaultCameraController.target = SCNVector3(W / 2, 0, D / 2)
            }
        }
    }
}
