import SwiftUI
import ARKit
import SceneKit
import Vision
import AVFoundation

// MARK: - Données transmises à l'AR (lecture seule, unités du plan)
struct ARPlanData: Equatable {
    var floorId: String
    var metres: Float                // mètres par unité
    var points: [CGPoint]            // tracé de l'étage affiché
    var legTitle: String
    var racks: [Zone]
    var target: Zone?
    var levelId: String?
    var label: String
    var isLastLeg: Bool

    static func height(_ z: Zone) -> Float { Float(z.height3d.flatMap { $0 > 0 ? $0 : nil } ?? Furniture.kind(z.type).map { Double($0.height) } ?? 32) }
}

// MARK: - État partagé entre la session AR et l'interface
final class ARGuideModel: ObservableObject {
    enum Phase: Equatable { case choose, start, left(String), right(String), guiding }
    enum Access { case checking, ok, denied, unsupported }

    @Published var access: Access = .checking
    @Published var phase: Phase = .choose
    @Published var calibrated = false
    @Published var problem: String?          // suivi dégradé : ce qu'il faut faire
    @Published var lost = false              // dégradé depuis plusieurs secondes : on propose de recaler
    @Published var aimed = false             // le viseur touche le sol
    @Published var along = 0.0               // avancement sur le tracé, en unités
    @Published var offRoute = 0.0            // écart au tracé, en mètres
    @Published var turn: Double?             // direction du prochain point quand il est hors champ (degrés, + = droite)
    @Published var toast: String?
    weak var engine: ARGuideEngine?

    func say(_ t: String) {
        withAnimation(.snappy) { toast = t }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in if self?.toast == t { withAnimation(.snappy) { self?.toast = nil } } }
    }

    func requestAccess() {
        if let e = ProcessInfo.processInfo.environment["CAP_AR"] {
            access = .ok
            if e != "choose" { calibrated = true; phase = .guiding; along = e == "end" ? 330 : 0; if e == "go" { turn = 60 } }
            return
        }
        guard ARWorldTrackingConfiguration.isSupported else { access = .unsupported; return }
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: access = .ok
        case .notDetermined: AVCaptureDevice.requestAccess(for: .video) { ok in DispatchQueue.main.async { self.access = ok ? .ok : .denied } }
        default: access = .denied
        }
    }
}

// MARK: - Contenu 3D superposé (en unités du plan ; le nœud racine porte l'échelle et le recalage)
enum ARRouteContent {
    static let route = UIColor(red: 0.20, green: 0.90, blue: 0.58, alpha: 1)
    static let cyan = UIColor(red: 0.0, green: 0.90, blue: 1.0, alpha: 1)

    static func flat(_ c: UIColor) -> SCNMaterial {
        let m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = c; m.isDoubleSided = true; m.writesToDepthBuffer = false
        return m
    }

    /// Chevrons au sol tous les 60 cm ; renvoie leur avancement pour n'afficher que les prochains mètres.
    static func path(_ track: ARPlanMath.Track, metres: Float, into root: SCNNode) -> [(node: SCNNode, along: Double)] {
        let u = CGFloat(1 / metres)          // un mètre, en unités
        let shape = UIBezierPath()
        shape.move(to: CGPoint(x: -0.17 * u, y: -0.10 * u)); shape.addLine(to: CGPoint(x: 0, y: 0.08 * u)); shape.addLine(to: CGPoint(x: 0.17 * u, y: -0.10 * u))
        shape.addLine(to: CGPoint(x: 0.17 * u, y: 0)); shape.addLine(to: CGPoint(x: 0, y: 0.18 * u)); shape.addLine(to: CGPoint(x: -0.17 * u, y: 0)); shape.close()
        let geo = SCNShape(path: shape, extrusionDepth: 0); geo.materials = [flat(route)]
        var out: [(node: SCNNode, along: Double)] = []
        var d = Double(u) * 0.5
        while d < track.total - Double(u) * 0.3 {
            let p = track.point(at: d), q = track.point(at: d + 0.5)
            let holder = SCNNode(); holder.position = SCNVector3(Float(p.x), 0.02 / metres, Float(p.y))
            holder.eulerAngles.y = atan2(Float(q.x - p.x), Float(q.y - p.y))
            let n = SCNNode(geometry: geo); n.eulerAngles.x = .pi / 2        // couché : la pointe (+y du tracé) regarde +z
            holder.addChildNode(n); holder.opacity = 0
            root.addChildNode(holder); out.append((holder, d))
            d += Double(u) * 0.6
        }
        return out
    }

    /// Flèche flottante à hauteur des yeux à chaque changement de direction.
    static func turns(_ track: ARPlanMath.Track, metres: Float, into root: SCNNode) -> [(node: SCNNode, along: Double)] {
        guard track.points.count > 2 else { return [] }
        let u = CGFloat(1 / metres)
        let s = UIBezierPath()
        s.move(to: CGPoint(x: -0.05 * u, y: -0.22 * u)); s.addLine(to: CGPoint(x: 0.05 * u, y: -0.22 * u)); s.addLine(to: CGPoint(x: 0.05 * u, y: 0.04 * u)); s.addLine(to: CGPoint(x: 0.16 * u, y: 0.04 * u))
        s.addLine(to: CGPoint(x: 0, y: 0.24 * u)); s.addLine(to: CGPoint(x: -0.16 * u, y: 0.04 * u)); s.addLine(to: CGPoint(x: -0.05 * u, y: 0.04 * u)); s.close()
        let geo = SCNShape(path: s, extrusionDepth: 0.03 * u); geo.materials = [flat(route)]
        var out: [(node: SCNNode, along: Double)] = []
        for i in 1..<(track.points.count - 1) {
            let a = track.points[i - 1], p = track.points[i], b = track.points[i + 1]
            let h0 = atan2(Float(p.x - a.x), Float(p.y - a.y)), h1 = atan2(Float(b.x - p.x), Float(b.y - p.y))
            guard abs(ARPlanMath.wrap(h1 - h0)) > 0.35 else { continue }
            let n = SCNNode(); n.position = SCNVector3(Float(p.x), 1.25 / metres, Float(p.y)); n.eulerAngles.y = h1
            let g = SCNNode(geometry: geo); g.eulerAngles.x = .pi / 2 - 0.35      // légèrement relevée : lisible de loin
            n.addChildNode(g); n.opacity = 0
            root.addChildNode(n); out.append((n, track.starts[i]))
        }
        return out
    }

    /// Destination : contour du rack, étagère visée et étiquette flottante.
    static func destination(_ d: ARPlanData, into root: SCNNode) -> SCNNode? {
        let u = CGFloat(1 / d.metres)
        guard d.isLastLeg, let z = d.target else {
            guard let p = d.points.last else { return nil }
            let tag = label(d.legTitle, sub: nil, metres: d.metres); tag.position = SCNVector3(Float(p.x), 1.7 / d.metres, Float(p.y)); root.addChildNode(tag)
            return tag
        }
        let H = CGFloat(ARPlanData.height(z)), W = CGFloat(z.w), D = CGFloat(z.h), t = 0.025 * u
        let node = SCNNode(); node.position = SCNVector3(Float(z.x + z.w / 2), 0, Float(z.y + z.h / 2)); node.eulerAngles.y = -Float(z.rot) * .pi / 180
        root.addChildNode(node)
        let m = flat(cyan)
        func bar(_ w: CGFloat, _ h: CGFloat, _ l: CGFloat, _ x: CGFloat, _ y: CGFloat, _ zz: CGFloat) {
            let b = SCNBox(width: w, height: h, length: l, chamferRadius: 0); b.materials = [m]
            let n = SCNNode(geometry: b); n.position = SCNVector3(Float(x), Float(y), Float(zz)); node.addChildNode(n)
        }
        for a in [CGFloat(-0.5), 0.5] { for b in [CGFloat(-0.5), 0.5] {
            bar(t, H, t, a * W, H / 2, b * D); bar(W, t, t, 0, (a + 0.5) * H, b * D); bar(t, t, D, a * W, (b + 0.5) * H, 0)
        } }
        var sub: String?
        if let id = d.levelId, let i = z.levels.firstIndex(where: { $0.id == id }) {
            let lh = (H - 3) / CGFloat(max(1, z.levels.count))      // mêmes hauteurs d'étagères que la vue 3D
            let lm = flat(cyan); lm.transparency = 0.30
            let b = SCNBox(width: W * 0.98, height: lh * 0.9, length: D * 0.98, chamferRadius: 0); b.materials = [lm]
            let n = SCNNode(geometry: b); n.position = SCNVector3(0, Float(3 + (CGFloat(i) + 0.5) * lh), 0); node.addChildNode(n)
            n.runAction(.repeatForever(.sequence([.fadeOpacity(to: 0.4, duration: 0.8), .fadeOpacity(to: 1, duration: 0.8)])))
            sub = "Étagère \(id)"
        }
        let tag = label(z.label, sub: sub, metres: d.metres); tag.position = SCNVector3(node.position.x, Float(H) + 0.35 / d.metres, node.position.z)
        root.addChildNode(tag)
        return tag
    }

    static func label(_ text: String, sub: String?, metres: Float) -> SCNNode {
        let size = CGSize(width: 512, height: sub == nil ? 176 : 256)
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = false
        let img = UIGraphicsImageRenderer(size: size, format: f).image { _ in
            UIColor(red: 0.03, green: 0.07, blue: 0.13, alpha: 0.90).setFill()
            let r = UIBezierPath(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 6), cornerRadius: 54); r.fill()
            cyan.setStroke(); r.lineWidth = 8; r.stroke()
            func line(_ s: String, _ y: CGFloat, _ fs: CGFloat, _ c: UIColor) {
                var k = fs
                while k > 22, (s as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: k, weight: .heavy)]).width > size.width - 60 { k -= 3 }
                let a: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: k, weight: .heavy), .foregroundColor: c]
                let q = (s as NSString).size(withAttributes: a)
                (s as NSString).draw(at: CGPoint(x: (size.width - q.width) / 2, y: y - q.height / 2), withAttributes: a)
            }
            line(text, sub == nil ? size.height / 2 : 98, 112, .white)
            if let s = sub { line(s, 194, 52, cyan) }
        }
        let w = CGFloat(0.7 / metres), p = SCNPlane(width: w, height: w * size.height / size.width)
        let m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = img; m.isDoubleSided = true; m.readsFromDepthBuffer = false; m.writesToDepthBuffer = false
        p.materials = [m]
        let n = SCNNode(geometry: p); n.renderingOrder = 100
        let b = SCNBillboardConstraint(); b.freeAxes = .Y; n.constraints = [b]
        return n
    }

    static func reticle() -> SCNNode {
        let n = SCNNode()
        for (r, w) in [(CGFloat(0.07), CGFloat(0.012)), (0.008, 0.008)] {
            let t = SCNTube(innerRadius: r - w + 0.0001, outerRadius: r, height: 0.002); t.materials = [flat(cyan)]; n.addChildNode(SCNNode(geometry: t))
        }
        n.isHidden = true
        return n
    }
}

// MARK: - Session AR : suivi de mouvement, recalage, repli
final class ARGuideEngine: NSObject, ARSCNViewDelegate, ARSessionDelegate {
    let view = ARSCNView(frame: .zero)
    private let model: ARGuideModel
    private var data: ARPlanData
    private var track: ARPlanMath.Track

    private let root = SCNNode()                 // plan → monde : seul nœud déplacé par le recalage
    private var content = SCNNode()
    private var chevrons: [(node: SCNNode, along: Double)] = []
    private var arrows: [(node: SCNNode, along: Double)] = []
    private var tag: SCNNode?
    private let reticle = ARRouteContent.reticle()
    private var planAnchor: ARAnchor?
    private var floorY: Float?
    private var aim: SIMD3<Float>?
    private var firstFoot: SIMD2<Float>?
    private var along: Double?
    private var frameNo = 0
    private var degradedSince: TimeInterval?

    private let visionQueue = DispatchQueue(label: "metifab.ar.qr", qos: .userInitiated)
    private var scanning = false
    private var lastQR: TimeInterval = 0

    init(model: ARGuideModel, data: ARPlanData) {
        self.model = model; self.data = data; track = ARPlanMath.Track(data.points)
        super.init()
        model.engine = self
        view.delegate = self
        view.session.delegate = self
        view.automaticallyUpdatesLighting = false
        view.antialiasingMode = .multisampling2X
        view.preferredFramesPerSecond = 60
        view.rendersMotionBlur = false; view.rendersCameraGrain = false
        root.addChildNode(content); root.isHidden = true
        view.scene.rootNode.addChildNode(root)
        view.scene.rootNode.addChildNode(reticle)
        rebuild()
    }

    // MARK: Cycle de vie
    func start() {
        UIApplication.shared.isIdleTimerDisabled = true
        run(reset: true)
    }

    func stop() {
        UIApplication.shared.isIdleTimerDisabled = false
        view.session.pause()
    }

    private func run(reset: Bool) {
        let c = ARWorldTrackingConfiguration()
        c.worldAlignment = .gravity                  // pas de boussole : l'acier des racks la fausse
        c.planeDetection = [.horizontal, .vertical]
        c.environmentTexturing = .none
        view.session.run(c, options: reset ? [.resetTracking, .removeExistingAnchors] : [])
    }

    func update(_ d: ARPlanData) {
        guard d != data else { return }
        let otherFloor = d.floorId != data.floorId || d.metres != data.metres
        data = d; track = ARPlanMath.Track(d.points); along = nil
        rebuild()
        if otherFloor { invalidate(); model.phase = .choose }
    }

    private func rebuild() {
        content.removeFromParentNode(); content = SCNNode(); root.addChildNode(content)
        chevrons = ARRouteContent.path(track, metres: data.metres, into: content)
        arrows = ARRouteContent.turns(track, metres: data.metres, into: content)
        tag = ARRouteContent.destination(data, into: content)
    }

    // MARK: Recalage
    private var pose: ARPlanMath.Pose? {
        guard model.calibrated else { return nil }
        let m = root.simdWorldTransform
        return ARPlanMath.Pose(theta: atan2(m.columns.2.x, m.columns.2.z), t: SIMD2(m.columns.3.x, m.columns.3.z), scale: data.metres)
    }

    /// Le plan est accroché à une ancre ARKit posée près de l'utilisateur : ARKit la corrige lui-même quand sa carte s'affine.
    private func apply(_ p: ARPlanMath.Pose, message: String) {
        let y = ground()
        let world = p.matrix(floorY: y)
        if let a = planAnchor { view.session.remove(anchor: a) }
        root.removeFromParentNode(); view.scene.rootNode.addChildNode(root)
        root.simdTransform = world
        var at = matrix_identity_float4x4
        let cam = view.pointOfView?.simdWorldPosition ?? .zero
        at.columns.3 = SIMD4(cam.x, y, cam.z, 1)
        let a = ARAnchor(name: "plan", transform: at)
        planAnchor = a
        view.session.add(anchor: a)
        root.isHidden = false
        firstFoot = nil; along = nil; degradedSince = nil
        model.calibrated = true; model.lost = false; model.phase = .guiding
        Haptics.success(); model.say(message)
    }

    private func invalidate() {
        if let a = planAnchor { view.session.remove(anchor: a) }
        planAnchor = nil; root.removeFromParentNode(); view.scene.rootNode.addChildNode(root); root.isHidden = true
        firstFoot = nil; along = nil; model.calibrated = false
    }

    func recalibrate() { firstFoot = nil; model.phase = .choose }
    /// Le suivi est perdu : on repart d'une session neuve.
    func restart() { invalidate(); floorY = nil; degradedSince = nil; model.lost = false; model.phase = .choose; run(reset: true) }

    private var viewer: (pos: SIMD3<Float>, dir: SIMD2<Float>)? {
        guard let p = view.pointOfView else { return nil }
        var f = p.simdWorldFront
        if hypot(f.x, f.z) < 0.35 { f = p.simdWorldUp * (f.y < 0 ? 1 : -1) }      // téléphone tenu à plat : le haut de l'écran donne la direction
        let d = SIMD2(f.x, f.z)
        return simd_length(d) > 0.05 ? (p.simdWorldPosition, simd_normalize(d)) : nil
    }

    /// Au point de départ, téléphone pointé le long du premier tronçon.
    func calibrateStart() {
        guard track.points.count > 1, let v = viewer else { model.say("Aucun tracé à cet étage"); return }
        guard model.problem == nil else { model.say("Attendez que le suivi soit stable"); return }
        let a = track.points[0], b = track.point(at: min(track.total, Double(1.5 / data.metres)))
        apply(ARPlanMath.pose(plan: a, planDir: SIMD2(Float(b.x - a.x), Float(b.y - a.y)), ar: SIMD2(v.pos.x, v.pos.z), arDir: v.dir, scale: data.metres), message: "Calé sur le départ")
    }

    /// Pied gauche puis pied droit du rack, visés au sol.
    func captureFoot() {
        guard let p = aim else { model.say("Visez le sol au pied du montant"); return }
        let q = SIMD2(p.x, p.z)
        switch model.phase {
        case .left(let id): firstFoot = q; model.phase = .right(id); Haptics.tap()
        case .right(let id):
            guard let a = firstFoot, let z = data.racks.first(where: { $0.id == id }) else { model.phase = .choose; return }
            let f = face(z)
            let r = ARPlanMath.pose(planA: f.leftFoot, planB: f.rightFoot, arA: a, arB: q, scale: data.metres)
            guard abs(r.measured - r.expected) < max(0.25, r.expected * 0.2) else {
                model.say(String(format: "%.1f m mesurés au lieu de %.1f m : recommencez", r.measured, r.expected)); firstFoot = nil; model.phase = .left(id); return
            }
            apply(r.pose, message: "Calé sur \(z.label)")
        default: break
        }
    }

    /// Côté du rack où l'on se trouve : position connue, sinon point du tracé le plus proche.
    private func face(_ z: Zone) -> ARPlanMath.RackFace {
        let near: CGPoint
        if let p = pose, let v = viewer { near = p.toPlan(SIMD2(v.pos.x, v.pos.z)) }
        else { near = track.point(at: track.project(z.center, near: nil).along) }
        return ARPlanMath.face(x: z.x, y: z.y, w: z.w, h: z.h, rot: z.rot, toward: near)
    }

    /// Réglage fin : pivote autour de l'utilisateur ou décale dans sa direction.
    func nudge(degrees: Float = 0, right: Float = 0, forward: Float = 0) {
        guard model.calibrated, let v = viewer else { return }
        let c = SIMD3<Float>(v.pos.x, 0, v.pos.z), rt = SIMD2(-v.dir.y, v.dir.x)
        var t1 = matrix_identity_float4x4, t2 = matrix_identity_float4x4, mv = matrix_identity_float4x4
        t1.columns.3 = SIMD4(c, 1); t2.columns.3 = SIMD4(-c, 1)
        mv.columns.3 = SIMD4(rt.x * right + v.dir.x * forward, 0, rt.y * right + v.dir.y * forward, 1)
        let r = simd_float4x4(simd_quatf(angle: -degrees * .pi / 180, axis: SIMD3(0, 1, 0)))
        root.simdWorldTransform = mv * t1 * r * t2 * root.simdWorldTransform
        Haptics.tick()
    }

    // MARK: Sol
    private func ground() -> Float { floorY ?? ((view.pointOfView?.simdWorldPosition.y ?? 0) - 1.4) }

    private func refineGround(_ frame: ARFrame) {
        let cam = frame.camera.transform.columns.3.y
        var best: Float?
        for case let p as ARPlaneAnchor in frame.anchors where p.alignment == .horizontal {
            let y = p.transform.columns.3.y, drop = cam - y
            guard drop > 0.7, drop < 2.2, p.classification == .floor || p.planeExtent.width * p.planeExtent.height > 0.6 else { continue }
            best = min(best ?? y, y)      // le plus bas : jamais une table ou une étagère
        }
        guard let b = best else { return }
        floorY = floorY.map { $0 + (b - $0) * 0.3 } ?? b
        if model.calibrated, let f = floorY { let y = root.simdWorldPosition.y; if abs(y - f) > 0.01 { root.simdWorldPosition.y = y + (f - y) * 0.25 } }
    }

    // MARK: ARSCNViewDelegate (fil de rendu)
    func renderer(_ renderer: SCNSceneRenderer, didAdd node: SCNNode, for anchor: ARAnchor) {
        guard anchor.name == "plan" else { return }
        DispatchQueue.main.async { [self] in
            guard planAnchor?.identifier == anchor.identifier else { return }
            let w = root.simdWorldTransform
            root.removeFromParentNode(); node.addChildNode(root); root.simdWorldTransform = w
        }
    }

    // MARK: ARSessionDelegate (fil principal)
    func session(_ session: ARSession, didUpdate frame: ARFrame) {
        frameNo += 1
        updateAim()
        guard frameNo % 6 == 0 else { return }      // 10 fois par seconde suffisent pour le guidage
        let now = frame.timestamp
        if let since = degradedSince, !model.lost, now - since > 6 { model.lost = true }
        if model.problem == nil || !model.calibrated { refineGround(frame) }
        guide(now)
        if frameNo % 18 == 0 { scanQR(frame) }
    }

    private func updateAim() {
        let aiming: Bool
        switch model.phase { case .left, .right: aiming = true; default: aiming = false }
        guard aiming, frameNo % 2 == 0 || !aiming else { if !aiming { reticle.isHidden = true }; return }
        let c = CGPoint(x: view.bounds.midX, y: view.bounds.midY)
        if let q = view.raycastQuery(from: c, allowing: .estimatedPlane, alignment: .horizontal), let hit = view.session.raycast(q).first {
            let p = SIMD3(hit.worldTransform.columns.3.x, hit.worldTransform.columns.3.y, hit.worldTransform.columns.3.z)
            aim = aim.map { $0 + (p - $0) * 0.5 } ?? p
            reticle.simdWorldPosition = aim!; reticle.isHidden = false
        } else { aim = nil; reticle.isHidden = true }
        if model.aimed != (aim != nil) { model.aimed = aim != nil }
    }

    private func guide(_ now: TimeInterval) {
        guard let p = pose, let v = viewer, !track.points.isEmpty else { if model.turn != nil { model.turn = nil }; return }
        let here = p.toPlan(SIMD2(v.pos.x, v.pos.z)), q = track.project(here, near: along)
        along = q.along
        if abs(model.along - q.along) * Double(data.metres) > 0.15 { model.along = q.along }
        let off = q.off * Double(data.metres)
        if abs(model.offRoute - off) > 0.2 { model.offRoute = off }

        let stable: CGFloat = model.problem == nil ? 1 : 0.35
        let m = Double(data.metres), wave = now.truncatingRemainder(dividingBy: 1.2) / 1.2
        for c in chevrons {
            let ahead = (c.along - q.along) * m          // mètres devant l'utilisateur
            let fade = ahead < -0.4 ? 0 : max(0, min(1, (14 - ahead) / 5))
            let flow = 0.6 + 0.4 * max(0, cos((ahead / 2.4 - wave) * 2 * .pi))      // onde qui avance vers la destination
            c.node.opacity = CGFloat(fade * flow) * stable
        }
        for a in arrows { let ahead = (a.along - q.along) * m; a.node.opacity = ahead > -0.3 && ahead < 9 ? stable : 0 }
        if let t = tag { let d = simd_distance(t.simdWorldPosition, v.pos), k = max(0.8, min(4.5, d / 3)); t.simdScale = SIMD3(repeating: k) }

        // Où regarder : prochain point à 2,5 m sur le tracé, ou la destination à l'arrivée
        let left = (track.total - q.along) * m
        let goal = left < 1.5 ? (data.isLastLeg ? data.target?.center : nil) ?? track.point(at: track.total) : track.point(at: q.along + 2.5 / m)
        let to = p.toAR(goal) - SIMD2(v.pos.x, v.pos.z)
        var turn: Double?
        if simd_length(to) > 0.4 {
            let deg = Double(ARPlanMath.wrap(ARPlanMath.heading(v.dir) - ARPlanMath.heading(to)) * 180 / .pi)
            if abs(deg) > (model.turn == nil ? 32 : 24) { turn = deg }
        }
        if (turn == nil) != (model.turn == nil) || abs((turn ?? 0) - (model.turn ?? 0)) > 4 { model.turn = turn }
    }

    // MARK: QR de rack : recalage automatique
    private func scanQR(_ frame: ARFrame) {
        guard !scanning, model.problem == nil, frame.timestamp - lastQR > 2.5 else { return }
        switch model.phase { case .left, .right: return; default: break }
        scanning = true
        let buffer = frame.capturedImage, cam = frame.camera, time = frame.timestamp
        visionQueue.async { [weak self] in
            let req = VNDetectBarcodesRequest(); req.symbologies = [.qr]
            try? VNImageRequestHandler(cvPixelBuffer: buffer, orientation: .up).perform([req])
            let found = (req.results ?? []).compactMap { r -> (String, CGPoint)? in
                guard let s = r.payloadStringValue else { return nil }
                return (s, CGPoint(x: (r.topLeft.x + r.topRight.x + r.bottomLeft.x + r.bottomRight.x) / 4, y: 1 - (r.topLeft.y + r.topRight.y + r.bottomLeft.y + r.bottomRight.y) / 4))
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.scanning = false
                for (s, p) in found where self.useQR(s, at: p, camera: cam) { self.lastQR = time; break }
            }
        }
    }

    private func useQR(_ text: String, at p: CGPoint, camera: ARCamera) -> Bool {
        let code = text.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard let z = data.racks.first(where: { $0.id.uppercased() == code || $0.levels.contains { $0.label.uppercased() == code } }) else { return false }
        // Rayon caméra → QR, puis plan vertical sur lequel il est collé
        let k = camera.intrinsics, res = camera.imageResolution
        let local = SIMD4<Float>((Float(p.x * res.width) - k.columns.2.x) / k.columns.0.x, -(Float(p.y * res.height) - k.columns.2.y) / k.columns.1.y, -1, 0)
        let w = camera.transform * local, o = camera.transform.columns.3
        let origin = SIMD3(o.x, o.y, o.z), dir = simd_normalize(SIMD3(w.x, w.y, w.z))
        let query = ARRaycastQuery(origin: origin, direction: dir, allowing: .estimatedPlane, alignment: .vertical)
        guard let hit = view.session.raycast(query).first else { return false }
        let h = hit.worldTransform.columns.3, y = hit.worldTransform.columns.1
        guard simd_distance(SIMD3(h.x, h.y, h.z), origin) < 2.5 else { return false }      // trop loin : imprécis
        var n = SIMD2(y.x, y.z)
        guard simd_length(n) > 0.8 else { return false }
        n = simd_normalize(n)
        if simd_dot(n, SIMD2(origin.x - h.x, origin.z - h.z)) < 0 { n = -n }
        let f = face(z), at = SIMD2(h.x, h.z)
        var spot = f.front
        if let old = pose {
            // Le QR peut être collé n'importe où sur la largeur : on garde alors la position connue le long du rack
            let q = old.toPlan(at), s = Float(q.x - f.front.x) * f.right.x + Float(q.y - f.front.y) * f.right.y
            if abs(s) < f.length / 2 { spot = CGPoint(x: f.front.x + CGFloat(f.right.x * s), y: f.front.y + CGFloat(f.right.y * s)) }
        }
        let new = ARPlanMath.pose(plan: spot, planDir: f.normal, ar: at, arDir: n, scale: data.metres)
        if let old = pose, let v = viewer {
            let here = SIMD2(v.pos.x, v.pos.z), a = old.toPlan(here), b = new.toPlan(here)
            if Float(hypot(a.x - b.x, a.y - b.y)) * data.metres < 0.12, abs(ARPlanMath.wrap(old.theta - new.theta)) < 0.03 { return true }      // déjà juste
        }
        apply(new, message: "Recalé sur le QR \(code)")
        return true
    }

    // MARK: Qualité du suivi
    func session(_ session: ARSession, cameraDidChangeTrackingState camera: ARCamera) {
        let text: String?
        switch camera.trackingState {
        case .normal: text = nil
        case .notAvailable: text = "Suivi indisponible"
        case .limited(.initializing): text = "Bougez lentement le téléphone pour démarrer"
        case .limited(.excessiveMotion): text = "Mouvement trop rapide, ralentissez"
        case .limited(.insufficientFeatures): text = "Visez une zone éclairée et texturée"
        case .limited(.relocalizing): text = "Reprise du suivi : revisez la même zone"
        case .limited: text = "Suivi limité"
        }
        if text == nil { degradedSince = nil; model.lost = false }
        else if degradedSince == nil { degradedSince = session.currentFrame?.timestamp }
        model.problem = text
    }

    func sessionShouldAttemptRelocalization(_ session: ARSession) -> Bool { true }
    func sessionWasInterrupted(_ session: ARSession) { model.problem = "Caméra en pause" }

    func session(_ session: ARSession, didFailWithError error: Error) {
        if (error as? ARError)?.code == .cameraUnauthorized { model.access = .denied; return }
        model.problem = "Suivi interrompu"; model.lost = true
    }
}

private struct ARGuideContainer: UIViewRepresentable {
    let model: ARGuideModel
    let data: ARPlanData
    func makeCoordinator() -> ARGuideEngine { ARGuideEngine(model: model, data: data) }
    func makeUIView(context: Context) -> ARSCNView { context.coordinator.start(); return context.coordinator.view }
    func updateUIView(_ v: ARSCNView, context: Context) {
        let e = context.coordinator, d = data
        DispatchQueue.main.async { e.update(d) }
    }
    static func dismantleUIView(_ v: ARSCNView, coordinator: ARGuideEngine) { coordinator.stop() }
}

// MARK: - Écran AR
struct ARGuideScreen: View {
    var data: ARPlanData
    var step: (Double) -> Router.Step?          // consigne pour un avancement (unités) sur l'étage affiché
    var nextFloor: (() -> Void)?                // trajet suivant, s'il y en a un
    var close: () -> Void
    @EnvironmentObject var nav: Nav
    @StateObject private var model = ARGuideModel()
    @State private var tuning = false
    @Environment(\.verticalSizeClass) private var vSize
    private var land: Bool { vSize == .compact }

    private var remaining: Double { max(0, ARPlanMath.Track(data.points).total - model.along) * Double(data.metres) }
    private var arrived: Bool { model.calibrated && remaining < 1.2 && model.offRoute < 3 }
    private var guiding: Bool { model.phase == .guiding && model.calibrated }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if model.access == .ok { CapFake(data: data).ignoresSafeArea() }
            if model.access == .ok { hud } else { gate }
        }
        .onAppear { model.requestAccess(); if ProcessInfo.processInfo.environment["CAP_2D"] == "arclose" { DispatchQueue.main.asyncAfter(deadline: .now() + 4) { close() } } }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in if model.access == .denied { model.requestAccess() } }
        .animation(.snappy, value: model.phase)
        .animation(.snappy, value: model.problem)
        .animation(.snappy, value: tuning)
    }

    // MARK: Caméra refusée ou appareil incompatible : repli vers la 3D
    private var gate: some View {
        VStack(spacing: 14) {
            Image(systemName: "arkit").font(.system(size: 44)).foregroundStyle(Theme.accent)
            switch model.access {
            case .denied:
                Text("Caméra non autorisée").font(.headline)
                Text("Le guidage AR affiche le tracé dans l'image de la caméra. Autorisez-la dans les réglages de l'iPhone.").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Ouvrir les réglages") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }.buttonStyle(.borderedProminent)
            case .unsupported:
                Text("Réalité augmentée indisponible").font(.headline)
                Text("Cet appareil ne prend pas en charge le suivi AR.").font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
            default: ProgressView()
            }
            Button("Revenir à la carte 3D", action: close).buttonStyle(.bordered)
        }
        .padding(24).glass(28).frame(maxWidth: 420).padding(24)
    }

    // MARK: Commandes flottantes
    private var hud: some View {
        ZStack {
            VStack(spacing: 10) {
                topBar
                if let p = model.problem { problemBar(p) }
                if let t = model.toast { Text(t).font(.footnote.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 9).glass(18).transition(.opacity) }
                Spacer(minLength: 0)
                bottom
            }
            .frame(maxWidth: land ? 460 : .infinity)
            .padding(.horizontal, 12).padding(.top, 6).padding(.bottom, 10)
            if guiding, let t = model.turn { turnHint(t) }
            if guiding { sideButtons.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing).padding(.trailing, 12) }
        }
    }

    private var topBar: some View {
        let s = guiding ? step(model.along) : nil
        let title: String = {
            if !guiding { return "Réalité augmentée" }
            if arrived { return data.isLastLeg ? "Arrivé · \(data.label)" : data.legTitle }
            return s?.text ?? "Suivez les flèches"
        }()
        let sub: String = {
            if !guiding { return data.label }
            if model.offRoute > 2.5 { return String(format: "À %.0f m du tracé", model.offRoute) }
            return arrived ? "Vérifiez l'étagère en surbrillance" : String(format: remaining < 10 ? "%.1f m restants · %@" : "%.0f m restants · %@", remaining, data.label)
        }()
        return HStack(spacing: 12) {
            Image(systemName: !guiding ? "arkit" : arrived ? "mappin.circle.fill" : s?.icon ?? "arrow.up").font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                .frame(width: 40, height: 40).background((arrived ? Theme.highlight : Theme.route).gradient, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.subheadline.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.85)
                Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { Haptics.tap(); close() } label: { Label("3D", systemImage: "cube").font(.footnote.weight(.bold)).padding(.horizontal, 11).frame(height: 38).background(Color.primary.opacity(0.12), in: Capsule()) }
                .buttonStyle(.plain).accessibilityLabel("Quitter la réalité augmentée")
        }
        .padding(8).glass(24)
    }

    private func problemBar(_ p: String) -> some View {
        VStack(spacing: 10) {
            Label(p, systemImage: "exclamationmark.triangle.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.warn)
            if model.lost {
                HStack(spacing: 10) {
                    Button("Recaler") { model.engine?.restart() }.buttonStyle(.borderedProminent)
                    Button("Carte 3D", action: close).buttonStyle(.bordered)
                }.controlSize(.small)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10).glass(20)
    }

    private func turnHint(_ deg: Double) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "arrow.up").font(.system(size: 34, weight: .heavy)).foregroundStyle(Theme.route).rotationEffect(.degrees(deg))
            Text(abs(deg) > 135 ? "Derrière vous" : deg > 0 ? "Tournez à droite" : "Tournez à gauche").font(.caption.weight(.semibold))
        }
        .padding(land ? 10 : 16).glass(26).allowsHitTesting(false).offset(y: land ? -20 : -150)      // au-dessus du tracé
    }

    private var sideButtons: some View {
        ControlCluster {
            ClusterButton(icon: "scope", label: "Recaler le plan") { model.engine?.recalibrate(); tuning = false }
            ClusterDivider()
            ClusterButton(icon: "slider.horizontal.3", label: "Réglage fin", tint: tuning ? Theme.accent : nil) { tuning.toggle() }
        }
    }

    @ViewBuilder private var bottom: some View {
        switch model.phase {
        case .choose: chooseCard
        case .start: startCard
        case .left: footCard("Pied gauche de \(rackName)", "Face au rack, visez le sol au pied du montant gauche, côté allée.")
        case .right: footCard("Pied droit de \(rackName)", "Visez maintenant le pied du montant droit.")
        case .guiding:
            if tuning { tuneCard }
            else if arrived, !data.isLastLeg, let n = nextFloor {
                Button { Haptics.tap(); n() } label: { Label("Je suis à l'étage suivant", systemImage: "arrow.up.right.circle.fill").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).frame(height: 30) }
                    .buttonStyle(.borderedProminent).tint(Theme.route)
            } else if nav.currentStop != nil { NavPanel(compact: true) }
        }
    }

    private var rackName: String {
        switch model.phase { case .left(let id), .right(let id): return data.racks.first { $0.id == id }?.label ?? id; default: return "" }
    }

    /// Racks proposés pour le recalage, du plus proche de la position (ou du départ) au plus loin.
    private var nearRacks: [Zone] {
        let p = data.points.isEmpty ? .zero : ARPlanMath.Track(data.points).point(at: model.along)
        return data.racks.sorted { hypot($0.center.x - p.x, $0.center.y - p.y) < hypot($1.center.x - p.x, $1.center.y - p.y) }
    }

    private var chooseCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(model.calibrated ? "Recaler le plan" : "Où êtes-vous ?").font(.headline)
                Spacer()
                if model.calibrated { Button("Annuler") { model.phase = .guiding }.font(.subheadline) }
            }
            Text("Visez le QR d'un rack : le recalage est automatique. Sinon :").font(.footnote).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button { model.phase = .start } label: { Label("Au départ", systemImage: "figure.stand").frame(maxWidth: .infinity) }.disabled(data.points.count < 2)
                Menu {
                    ForEach(nearRacks.prefix(40)) { z in Button(z.label) { model.phase = .left(z.id) } }
                } label: { Label("Devant un rack", systemImage: "rectangle.split.3x3").frame(maxWidth: .infinity) }.disabled(data.racks.isEmpty)
            }
            .font(.subheadline.weight(.semibold)).buttonStyle(.bordered).controlSize(.large).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(16).glass(26)
    }

    private var startCard: some View {
        actionCard("Placez-vous au départ", "Tenez le téléphone droit devant vous, dans le sens du premier trajet\(step(0).map { " (« \($0.text) »)" } ?? "").", "Je suis prêt", enabled: model.problem == nil) { model.engine?.calibrateStart() }
    }

    private func footCard(_ t: String, _ s: String) -> some View {
        actionCard(t, s, "Valider ce point", enabled: model.aimed && model.problem == nil) { model.engine?.captureFoot() }
    }

    private func actionCard(_ t: String, _ s: String, _ action: String, enabled: Bool, _ run: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(t).font(.headline)
            Text(s).font(.footnote).foregroundStyle(.secondary)
            HStack(spacing: 10) {
                Button("Retour") { model.phase = .choose }.buttonStyle(.bordered)
                Button(action: run) { Text(action).frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent).disabled(!enabled)
            }.controlSize(.large).font(.subheadline.weight(.semibold))
        }
        .padding(16).frame(maxWidth: .infinity, alignment: .leading).glass(26)
    }

    private var tuneCard: some View {
        VStack(spacing: 10) {
            Text("Réglage fin : alignez le tracé sur l'allée").font(.footnote.weight(.semibold))
            HStack(spacing: 6) {
                tune("rotate.left", "Pivoter à gauche") { model.engine?.nudge(degrees: -1) }
                tune("rotate.right", "Pivoter à droite") { model.engine?.nudge(degrees: 1) }
                tune("arrow.left", "Décaler à gauche") { model.engine?.nudge(right: -0.1) }
                tune("arrow.right", "Décaler à droite") { model.engine?.nudge(right: 0.1) }
                tune("arrow.up", "Avancer") { model.engine?.nudge(forward: 0.1) }
                tune("arrow.down", "Reculer") { model.engine?.nudge(forward: -0.1) }
            }
        }
        .padding(12).glass(26)
    }

    private func tune(_ icon: String, _ label: String, _ run: @escaping () -> Void) -> some View {
        Button(action: run) { Image(systemName: icon).font(.system(size: 16, weight: .bold)).frame(maxWidth: 52).frame(height: 44).background(Color.primary.opacity(0.10), in: RoundedRectangle(cornerRadius: 13)) }
            .buttonStyle(.plain).buttonRepeatBehavior(.enabled).accessibilityLabel(label)
    }
}

struct CapFake: UIViewRepresentable {
    var data: ARPlanData
    func makeUIView(context: Context) -> SCNView {
        let v = SCNView(); v.scene = SCNScene(); v.backgroundColor = UIColor(white: 0.35, alpha: 1)
        let root = SCNNode(); let t = ARPlanMath.Track(data.points)
        root.simdTransform = ARPlanMath.Pose(theta: 0.7, t: SIMD2(3, -2), scale: data.metres).matrix(floorY: -1.4)
        v.scene!.rootNode.addChildNode(root)
        let end = ProcessInfo.processInfo.environment["CAP_AR"] == "end", d = end ? max(0, t.total - 30) : 0
        for c in ARRouteContent.path(t, metres: data.metres, into: root) + ARRouteContent.turns(t, metres: data.metres, into: root) { c.node.opacity = c.along > d && c.along < d + 140 ? 1 : 0 }
        let tag = ARRouteContent.destination(data, into: root); if end { tag?.simdScale = SIMD3(repeating: 1.2) }
        let cam = SCNNode(); cam.camera = SCNCamera(); cam.camera!.fieldOfView = 62; cam.camera!.zNear = 0.05
        let p = t.point(at: d), q = end ? (data.target?.center ?? t.point(at: t.total)) : t.point(at: d + 40)
        cam.simdPosition = root.simdConvertPosition(SIMD3(Float(p.x), 1.6 / data.metres, Float(p.y)), to: nil)
        v.scene!.rootNode.addChildNode(cam)
        cam.simdLook(at: root.simdConvertPosition(SIMD3(Float(q.x), 0.9 / data.metres, Float(q.y)), to: nil))
        v.pointOfView = cam
        return v
    }
    func updateUIView(_ v: SCNView, context: Context) {}
}
