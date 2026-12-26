import Foundation
import CoreGraphics

struct RoutePosition { var floorId: String; var point: CGPoint }

struct RouteLeg: Identifiable {
    let id = UUID()
    var floorId: String
    var points: [CGPoint]
    var title: String
    var targetZoneId: String?
    var issue: Router.Issue?      // aucun passage sur le plan au départ ou à l'arrivée
}

// MARK: - Calcul d'itinéraire
/// Port Swift du calcul de la PWA, réécrit : grille fine (≈ 20 cm), distances réelles aux obstacles, portes percées dans
/// leurs murs seulement. Règle absolue : aucun tracé ne traverse un mur, un rack ou un élément plein. S'il n'existe aucun
/// passage, le trajet s'arrête (ou commence) au point accessible le plus proche et l'indique.
enum Router {
    /// Éléments à contourner. Les engins mobiles ne sont ignorés qu'en dernier recours.
    static let mobile: Set<String> = ["cart", "bincart", "palletjack", "stepladder"]
    static let blocking: Set<String> = Furniture.solid.union(["pallet", "carton", "cartonopen", "forklift", "stairs", "lift"])
    static func isFlat(_ t: String) -> Bool { t == "floorzone" }

    static func entrance(of floor: Floor) -> CGPoint {
        if let id = floor.entranceZoneId, let z = floor.zones.first(where: { $0.id == id }) { return z.center }
        if let z = floor.zones.first(where: { $0.isConnector }) { return z.center }
        if let z = floor.zones.first(where: { $0.type == "door" }) { return z.center }
        return CGPoint(x: floor.width / 2, y: floor.height - 20)
    }

    // MARK: Géométrie
    /// Rectangle orienté.
    struct Slab {
        var cx: Double, cy: Double, hw: Double, hh: Double, c: Double, s: Double
        init(x: Double, y: Double, w: Double, h: Double, about o: CGPoint, rot: Double) {
            let r = rot * .pi / 180
            c = cos(r); s = sin(r); hw = w / 2; hh = h / 2
            let dx = x + w / 2 - Double(o.x), dy = y + h / 2 - Double(o.y)
            cx = Double(o.x) + dx * c - dy * s; cy = Double(o.y) + dx * s + dy * c
        }
        init(_ z: Zone) { self.init(x: z.x, y: z.y, w: z.w, h: z.h, about: z.center, rot: z.rot) }
        /// Distance au bord, 0 à l'intérieur.
        func distance(_ x: Double, _ y: Double) -> Double {
            let dx = x - cx, dy = y - cy
            let u = max(0, abs(dx * c + dy * s) - hw), v = max(0, abs(dy * c - dx * s) - hh)
            return (u * u + v * v).squareRoot()
        }
        var reachX: Double { abs(c) * hw + abs(s) * hh }
        var reachY: Double { abs(s) * hw + abs(c) * hh }
        func grown(_ a: Double, _ b: Double) -> Slab { var q = self; q.hw = max(0.5, hw + a); q.hh = max(0.5, hh + b); return q }
        func touches(_ o: Slab, _ m: Double) -> Bool {      // boîtes englobantes : suffisant pour associer porte et mur
            abs(cx - o.cx) <= reachX + o.reachX + m && abs(cy - o.cy) <= reachY + o.reachY + m
        }
    }

    /// Emprise réelle d'une zone dans le plan (tient compte de la rotation autour du centre).
    static func footprint(_ z: Zone) -> CGRect {
        let s = Slab(z)
        return CGRect(x: s.cx - s.reachX, y: s.cy - s.reachY, width: s.reachX * 2, height: s.reachY * 2)
    }

    static func wallSlabs(_ fl: Floor) -> [Slab] {
        var out: [Slab] = []
        let t = Openings.roomThickness
        for z in fl.zones {
            if z.type == "wall" { out.append(Slab(z)) }
            if z.type == "room" {
                let o = z.center
                out.append(Slab(x: z.x, y: z.y, w: z.w, h: t, about: o, rot: z.rot))
                out.append(Slab(x: z.x, y: z.y + z.h - t, w: z.w, h: t, about: o, rot: z.rot))
                out.append(Slab(x: z.x, y: z.y, w: t, h: z.h, about: o, rot: z.rot))
                out.append(Slab(x: z.x + z.w - t, y: z.y, w: t, h: z.h, about: o, rot: z.rot))
            }
        }
        return out
    }

    /// Grille des distances à l'obstacle le plus proche (plafonnée à `far`).
    struct Field {
        static let far = 8.0
        var cell: Double, cols: Int, rows: Int
        var clear: [Double]
        var outside: [Bool]
        func index(_ p: CGPoint) -> Int {
            let cx = min(cols - 1, max(0, Int((Double(p.x) / cell).rounded()))), cy = min(rows - 1, max(0, Int((Double(p.y) / cell).rounded())))
            return cy * cols + cx
        }
        func point(_ i: Int) -> CGPoint { CGPoint(x: Double(i % cols) * cell, y: Double(i / cols) * cell) }
    }

    /// Obstacles d'un étage. `ends` : escalier ou monte-charge de départ / d'arrivée, dans lequel on peut entrer.
    struct Scene {
        var solids: [Slab] = []
        var walls: [(slab: Slab, gates: [Slab])] = []

        init(_ fl: Floor, ends: Set<String>, ignoreMobile: Bool) {
            for z in fl.zones where z.type != "wall" && !(z.isConnector && ends.contains(z.id)) {      // la cible reste un obstacle : on s'arrête devant
                if Router.blocking.contains(z.type) || ((!ignoreMobile || ends.contains(z.id)) && Router.mobile.contains(z.type)) { solids.append(Slab(z)) }
            }
            var gates: [(door: Slab, gate: Slab)] = []
            for z in fl.zones {
                let s = Slab(z)
                if Openings.isDoor(z.type) || z.type == "dockdoor" {
                    let side = -min(1.2, max(s.hw, s.hh) * 0.2)
                    gates.append((s, s.hw >= s.hh ? s.grown(side, 7) : s.grown(7, side)))
                } else if z.type == "lift" && ends.contains(z.id) { gates.append((s, s.grown(5, 5))) }
            }
            for w in Router.wallSlabs(fl) {
                walls.append((w, gates.filter { $0.door.touches(w, 1.5) }.map { $0.gate }))
            }
        }

        func distance(_ x: Double, _ y: Double) -> Double {
            var d = Field.far
            for s in solids { d = min(d, s.distance(x, y)) }
            for w in walls {
                let q = w.slab.distance(x, y)
                if q < d && !w.gates.contains(where: { $0.distance(x, y) == 0 }) { d = q }
            }
            return d
        }

        func field(_ fl: Floor) -> Field {
            let dim = fl.dimensions, W = max(10, Double(dim.width)), H = max(10, Double(dim.height))
            let cell = max(2, (W * H / 120_000).squareRoot())
            let cols = Int(ceil(W / cell)) + 1, rows = Int(ceil(H / cell)) + 1
            var clear = [Double](repeating: Field.far, count: cols * rows)
            func stamp(_ s: Slab, _ gates: [Slab]) {
                let x0 = max(0, Int((s.cx - s.reachX - Field.far) / cell)), x1 = min(cols - 1, Int((s.cx + s.reachX + Field.far) / cell) + 1)
                let y0 = max(0, Int((s.cy - s.reachY - Field.far) / cell)), y1 = min(rows - 1, Int((s.cy + s.reachY + Field.far) / cell) + 1)
                guard x0 <= x1, y0 <= y1 else { return }
                for gy in y0...y1 { for gx in x0...x1 {
                    let x = Double(gx) * cell, y = Double(gy) * cell, d = s.distance(x, y), i = gy * cols + gx
                    if d < clear[i] && !gates.contains(where: { $0.distance(x, y) == 0 }) { clear[i] = d }
                } }
            }
            for s in solids { stamp(s, []) }
            for w in walls { stamp(w.slab, w.gates) }
            // hors des pièces : on évite de sortir du bâtiment pour y rentrer par une autre porte
            let rooms = fl.zones.filter { $0.type == "room" }.map { Slab($0) }
            var outside = [Bool](repeating: false, count: cols * rows)
            if !rooms.isEmpty {
                for i in 0..<outside.count {
                    let x = Double(i % cols) * cell, y = Double(i / cols) * cell
                    outside[i] = !rooms.contains { $0.distance(x, y) == 0 }
                }
            }
            return Field(cell: cell, cols: cols, rows: rows, clear: clear, outside: outside)
        }

        /// Vrai si tout le tracé reste à au moins `margin` des obstacles.
        func isClear(_ pts: [CGPoint], margin: Double) -> Bool {
            guard pts.count > 1 else { return true }
            for i in 1..<pts.count {
                let ax = Double(pts[i - 1].x), ay = Double(pts[i - 1].y), dx = Double(pts[i].x) - ax, dy = Double(pts[i].y) - ay
                let n = max(1, Int((dx * dx + dy * dy).squareRoot() / 0.5))
                for k in 0...n {
                    let t = Double(k) / Double(n)
                    if distance(ax + dx * t, ay + dy * t) < margin { return false }
                }
            }
            return true
        }
    }

    /// Point d'arrêt devant une face de la cible. `walk` = sens de marche à l'arrivée (vers la cible).
    struct Approach { var point: CGPoint; var walk: (dx: Int, dy: Int); var extra: Double }

    /// Racks : face aux grands côtés (côté allée). Autres éléments : les quatre faces.
    /// On se rapproche de la face si l'allée est étroite, on se décale si une palette gêne ; jamais au-delà d'un autre obstacle.
    static func approaches(for t: Zone, in f: Field, margin: Double) -> [Approach] {
        let r = footprint(t)
        var faces: [(dx: Int, dy: Int)] = [(1, 0), (-1, 0), (0, 1), (0, -1)]
        if t.isRack { faces = r.height >= r.width ? [(1, 0), (-1, 0)] : [(0, 1), (0, -1)] }
        let front = t.type == "opencabinet" || t.type == "bincart"      // face avant : portes ou bacs
        if front {
            let a = t.rot * .pi / 180, nx = -sin(a), ny = cos(a)
            faces.sort { Double($0.dx) * nx + Double($0.dy) * ny < Double($1.dx) * nx + Double($1.dy) * ny }
        }
        var gaps: [Double] = [6, 5, 4, 3]
        if t.isConnector { gaps += [2, 1, 0, -2, -4] }
        var out: [Approach] = []
        for w in faces {
            search: for shift in [0, 0.25, -0.25, 0.42, -0.42] {
                for g in gaps {
                    let x = w.dx == 0 ? Double(r.midX) + shift * Double(r.width) : (w.dx > 0 ? Double(r.minX) - g : Double(r.maxX) + g)
                    let y = w.dy == 0 ? Double(r.midY) + shift * Double(r.height) : (w.dy > 0 ? Double(r.minY) - g : Double(r.maxY) + g)
                    let p = CGPoint(x: x, y: y)
                    guard x >= 0, y >= 0, x <= Double(f.cols - 1) * f.cell, y <= Double(f.rows - 1) * f.cell, f.clear[f.index(p)] >= margin else { continue }
                    out.append(Approach(point: p, walk: w, extra: abs(shift) * 20 + (6 - g)))
                    break search
                }
            }
            if front && !out.isEmpty { return out }
        }
        return out
    }

    enum Issue { case startEnclosed, targetEnclosed }
    struct Solution { var points: [CGPoint]; var issue: Issue? }

    static func path(on fl: Floor, from start: CGPoint, to target: Zone) -> [CGPoint] { solve(on: fl, from: start, to: target).points }

    /// Chemin sur un étage, de `start` jusque devant la zone cible.
    static func solve(on fl: Floor, from start: CGPoint, to target: Zone) -> Solution {
        let holder = fl.zones.first { $0.isConnector && Slab($0).distance(Double(start.x), Double(start.y)) == 0 }
        let ends = Set([target.id, holder?.id].compactMap { $0 })
        // d'abord large (50 cm de passage), puis serré, puis en déplaçant chariots et escabeaux
        for (margin, mob) in [(2.5, false), (1.5, false), (1.5, true)] as [(Double, Bool)] {
            let scene = Scene(fl, ends: ends, ignoreMobile: mob), f = scene.field(fl)
            let s = seeds(start, fl, target, f, margin), g = approaches(for: target, in: f, margin: margin)
            if let p = search(f, scene, seeds: s, goals: g, margin: margin) { return Solution(points: p, issue: nil) }
        }
        // Aucun passage : on relie ce qui est accessible, sans rien traverser.
        let m = 1.5, scene = Scene(fl, ends: ends, ignoreMobile: true), f = scene.field(fl)
        let goals = approaches(for: target, in: f, margin: m)
        let from = flood(f, seeds(start, fl, target, f, m).map { f.index($0) }, m), to = flood(f, goals.map { f.index($0.point) }, m)
        let nFrom = from.reduce(0) { $0 + ($1 ? 1 : 0) }, nTo = to.reduce(0) { $0 + ($1 ? 1 : 0) }
        func nearest(_ set: [Bool], _ d: (Double, Double) -> Double) -> CGPoint? {
            var best: (Int, Double)?
            for i in 0..<set.count where set[i] {
                let p = f.point(i), q = d(Double(p.x), Double(p.y))
                if best == nil || q < best!.1 { best = (i, q) }
            }
            return best.map { f.point($0.0) }
        }
        if nTo > nFrom {
            if let p = nearest(to, { hypot($0 - Double(start.x), $1 - Double(start.y)) }),
               let r = search(f, scene, seeds: [p], goals: goals, margin: m) { return Solution(points: r, issue: .startEnclosed) }
        } else if nFrom > 0 {
            let t = Slab(target)
            if let p = nearest(from, { t.distance($0, $1) }) {
                let any = [(1, 0), (-1, 0), (0, 1), (0, -1)].map { Approach(point: p, walk: (dx: $0.0, dy: $0.1), extra: 0) }
                if let r = search(f, scene, seeds: seeds(start, fl, target, f, m), goals: any, margin: m) { return Solution(points: r, issue: .targetEnclosed) }
            }
        }
        return Solution(points: [], issue: .targetEnclosed)
    }

    /// Points de départ possibles : la position elle-même, sinon l'allée devant le rack où l'on se trouve, sinon le sol libre voisin.
    private static func seeds(_ p: CGPoint, _ fl: Floor, _ target: Zone, _ f: Field, _ margin: Double) -> [CGPoint] {
        if let rack = fl.zones.first(where: { $0.isStorage && Slab($0).distance(Double(p.x), Double(p.y)) == 0 }) {
            let a = approaches(for: rack, in: f, margin: margin).map { $0.point }
            if !a.isEmpty { return a }
        }
        if f.clear[f.index(p)] >= margin { return [p] }
        var free: [(CGPoint, Double)] = []
        var best = Double.infinity
        for i in 0..<f.clear.count where f.clear[i] >= margin {
            let q = f.point(i), d = hypot(Double(q.x - p.x), Double(q.y - p.y))
            if d < best + 4 { free.append((q, d)); best = min(best, d) }
        }
        return free.filter { $0.1 <= best + 4 }.map { $0.0 }      // sur un mur : les deux côtés sont possibles
    }

    private static func flood(_ f: Field, _ from: [Int], _ margin: Double) -> [Bool] {
        var seen = [Bool](repeating: false, count: f.clear.count), stack: [Int] = []
        for i in from where !seen[i] { seen[i] = true; stack.append(i) }
        while let i = stack.popLast() {
            let x = i % f.cols, y = i / f.cols
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let nx = x + dx, ny = y + dy
                guard nx >= 0, ny >= 0, nx < f.cols, ny < f.rows else { continue }
                let n = ny * f.cols + nx
                if !seen[n] && f.clear[n] >= margin { seen[n] = true; stack.append(n) }
            }
        }
        return seen
    }

    /// A* à 4 directions : tronçons droits, peu de virages, au milieu des allées, arrivée face à la cible.
    private static func search(_ f: Field, _ scene: Scene, seeds: [CGPoint], goals: [Approach], margin: Double) -> [CGPoint]? {
        guard !seeds.isEmpty, !goals.isEmpty else { return nil }
        let cols = f.cols, rows = f.rows, cell = f.cell
        let dirs: [(Int, Int)] = [(1, 0), (0, 1), (-1, 0), (0, -1)]
        let ends = goals.map { f.index($0.point) }
        func rest(_ i: Int) -> Double {
            var b = Double.infinity
            for g in ends { b = min(b, Double(abs(i % cols - g % cols) + abs(i / cols - g / cols))) }
            return b * cell
        }
        var dist = [Double](repeating: .infinity, count: cols * rows * 4)
        var prev = [Int](repeating: -1, count: cols * rows * 4)
        var seedOf: [Int: CGPoint] = [:]
        var heap = MinHeap()
        for s in seeds {
            let i = f.index(s); seedOf[i] = s
            for d in 0..<4 { dist[i * 4 + d] = 0; heap.push(rest(i), i * 4 + d) }
        }
        // arrivée : états virtuels numérotés après la grille
        let base = cols * rows * 4
        var endDist = [Double](repeating: .infinity, count: goals.count), endPrev = [Int](repeating: -1, count: goals.count)
        var found = -1
        while let (key, st) = heap.pop() {
            if st >= base { if key <= endDist[st - base] { found = st - base; break }; continue }
            let ci = st / 4, d = st % 4, cx = ci % cols, cy = ci / cols, dd = dist[st]
            if key > dd + rest(ci) + 0.001 { continue }
            for (k, g) in goals.enumerated() where ends[k] == ci {
                let facing = dirs[d].0 == g.walk.dx && dirs[d].1 == g.walk.dy
                let c = dd + g.extra + (facing ? 0 : 16)
                if c < endDist[k] { endDist[k] = c; endPrev[k] = st; heap.push(c, base + k) }
            }
            for nd in 0..<4 where nd != (d + 2) % 4 {
                let nx = cx + dirs[nd].0, ny = cy + dirs[nd].1
                if nx < 0 || ny < 0 || nx >= cols || ny >= rows { continue }
                let n = ny * cols + nx, q = f.clear[n]
                if q < margin { continue }
                let near = q < 3 ? 3.0 : q < 5 ? 1.8 : q < 7 ? 1.3 : 1.0
                let c = dd + cell * near * (f.outside[n] ? 4 : 1) + (nd != d ? 12 : 0), ns = n * 4 + nd
                if c < dist[ns] { dist[ns] = c; prev[ns] = st; heap.push(c + rest(n), ns) }
            }
        }
        guard found >= 0 else { return nil }

        var seq: [Int] = []
        var cur = endPrev[found]
        while cur != -1 { seq.append(cur); cur = prev[cur] }
        seq.reverse()
        var pts: [CGPoint] = []
        for (k, st) in seq.enumerated() where k == 0 || k == seq.count - 1 || seq[k + 1] % 4 != st % 4 { pts.append(f.point(st / 4)) }
        let goal = goals[found].point, start = seedOf[seq[0] / 4] ?? pts[0]
        let grid = tidy(pts)
        // recalage exact sur le départ et l'arrivée, gardé seulement s'il reste dégagé
        for (a, b) in [(start, goal), (pts[0], goal), (start, pts[pts.count - 1])] {
            let q = tidy(anchored(pts, a, b))
            if scene.isClear(q, margin: margin * 0.8) { return q }
        }
        return grid
    }

    /// Remplace les extrémités en gardant des angles droits.
    private static func anchored(_ pts: [CGPoint], _ a: CGPoint, _ b: CGPoint) -> [CGPoint] {
        guard pts.count >= 2 else { return [a, CGPoint(x: b.x, y: a.y), b] }
        var q = pts
        let n = q.count
        let firstH = abs(pts[1].y - pts[0].y) < 0.01, lastH = abs(pts[n - 1].y - pts[n - 2].y) < 0.01
        if n == 2 { return firstH ? [a, CGPoint(x: b.x, y: a.y), b] : [a, CGPoint(x: a.x, y: b.y), b] }
        if firstH { q[1].y = a.y } else { q[1].x = a.x }
        if lastH { q[n - 2].y = b.y } else { q[n - 2].x = b.x }
        q[0] = a; q[n - 1] = b
        return q
    }

    /// Retire les doublons et les points alignés.
    private static func tidy(_ pts: [CGPoint]) -> [CGPoint] {
        var out: [CGPoint] = []
        for p in pts {
            if let l = out.last, hypot(Double(p.x - l.x), Double(p.y - l.y)) < 0.05 { continue }
            while out.count >= 2 {
                let a = out[out.count - 2], b = out[out.count - 1]
                let sameX = abs(a.x - b.x) < 0.01 && abs(b.x - p.x) < 0.01, sameY = abs(a.y - b.y) < 0.01 && abs(b.y - p.y) < 0.01
                if sameX || sameY { out.removeLast() } else { break }
            }
            out.append(p)
        }
        if out.count == 1 { out.append(out[0]) }
        return out
    }

    struct MinHeap {
        private var a: [(Double, Int)] = []
        mutating func push(_ k: Double, _ v: Int) {
            a.append((k, v)); var i = a.count - 1
            while i > 0 { let p = (i - 1) / 2; if a[p].0 <= a[i].0 { break }; a.swapAt(p, i); i = p }
        }
        mutating func pop() -> (Double, Int)? {
            guard !a.isEmpty else { return nil }
            let top = a[0], last = a.removeLast()
            if !a.isEmpty {
                a[0] = last; var i = 0
                while true {
                    let l = 2 * i + 1, r = l + 1; var m = i
                    if l < a.count && a[l].0 < a[m].0 { m = l }
                    if r < a.count && a[r].0 < a[m].0 { m = r }
                    if m == i { break }
                    a.swapAt(i, m); i = m
                }
            }
            return top
        }
    }

    // MARK: Instructions pas à pas
    struct Step: Identifiable {
        let id = UUID()
        var legIndex: Int
        var segIndex: Int          // segment points[segIndex] -> points[segIndex+1]
        var icon: String
        var text: String
        var meters: Double
    }

    /// Transforme les trajets en consignes (tout droit / gauche / droite / demi-tour) avec distances en mètres.
    static func steps(legs: [RouteLeg], unitCm: Double, arrival: String?) -> [Step] {
        var out: [Step] = []
        func fmt(_ m: Double) -> String { m < 10 ? String(format: "%.1f m", m) : String(format: "%.0f m", m.rounded()) }
        for (li, leg) in legs.enumerated() {
            let p = leg.points
            guard p.count > 1 else {
                if leg.issue != nil { out.append(Step(legIndex: li, segIndex: 0, icon: "exclamationmark.triangle.fill", text: "Aucun passage sur le plan : ajoutez une porte ou dégagez l'allée", meters: 0)) }
                continue
            }
            var si = 0
            while si < p.count - 1 {
                let a = p[si], b = p[si + 1]
                let m = hypot(Double(b.x - a.x), Double(b.y - a.y)) * unitCm / 100
                var icon = "arrow.up", verb = li == 0 && si == 0 ? "Avancez" : "Continuez"
                if si > 0 {
                    let o = p[si - 1]
                    let v1 = (Double(a.x - o.x), Double(a.y - o.y)), v2 = (Double(b.x - a.x), Double(b.y - a.y))
                    let cross = v1.0 * v2.1 - v1.1 * v2.0, dot = v1.0 * v2.0 + v1.1 * v2.1
                    let ang = atan2(cross, dot) * 180 / .pi
                    if abs(ang) < 20 { icon = "arrow.up"; verb = "Continuez tout droit" }
                    else if abs(ang) > 150 { icon = "arrow.uturn.left"; verb = "Faites demi-tour" }
                    else if ang > 0 { icon = abs(ang) > 100 ? "arrow.turn.down.right" : "arrow.turn.up.right"; verb = "Tournez à droite" }
                    else { icon = abs(ang) > 100 ? "arrow.turn.down.left" : "arrow.turn.up.left"; verb = "Tournez à gauche" }
                }
                if si == 0 && leg.issue == .startEnclosed { verb = "Départ fermé sur le plan (porte manquante). Depuis le tracé, avancez" }
                if m >= 0.2 || si == 0 { out.append(Step(legIndex: li, segIndex: si, icon: icon, text: "\(verb) sur \(fmt(m))", meters: m)) }
                si += 1
            }
            let last = li == legs.count - 1
            if last { out.append(Step(legIndex: li, segIndex: max(0, p.count - 2), icon: "mappin.circle.fill", text: leg.issue == .targetEnclosed ? "Accès fermé sur le plan : ajoutez une porte ou dégagez l'allée" : arrival ?? "Vous êtes arrivé", meters: 0)) }
            else { out.append(Step(legIndex: li, segIndex: max(0, p.count - 2), icon: "arrow.up.arrow.down", text: leg.title.components(separatedBy: " : ").last ?? leg.title, meters: 0)) }
        }
        return out
    }

    static func length(_ pts: [CGPoint]) -> Double {
        guard pts.count > 1 else { return 0 }
        var d = 0.0
        for i in 1..<pts.count { d += hypot(Double(pts[i].x - pts[i - 1].x), Double(pts[i].y - pts[i - 1].y)) }
        return d
    }

    /// Plus court chemin d'étages (liste d'identifiants, départ et arrivée inclus), ou nil.
    static func floorPath(_ floors: [Floor], from a: String, to b: String) -> [String]? {
        if a == b { return [a] }
        var adj: [String: Set<String>] = [:]
        for f in floors { adj[f.id] = [] }
        for f in floors { for z in f.zones where z.isConnector {
            if let t = z.connectsToFloorId, adj[t] != nil { adj[f.id]?.insert(t); adj[t]?.insert(f.id) }
        } }
        var visited: Set<String> = [a]
        var queue: [[String]] = [[a]]
        while !queue.isEmpty {
            let p = queue.removeFirst()
            guard let last = p.last else { continue }
            if last == b { return p }
            for n in adj[last] ?? [] where !visited.contains(n) { visited.insert(n); queue.append(p + [n]) }
        }
        return nil
    }

    private static func connector(in floor: Floor, to otherId: String, floors: [Floor]) -> Zone? {
        if let z = floor.zones.first(where: { $0.isConnector && $0.connectsToFloorId == otherId }) { return z }
        if let other = floors.first(where: { $0.id == otherId }),
           other.zones.contains(where: { $0.isConnector && $0.connectsToFloorId == floor.id }) {
            return floor.zones.first(where: { $0.isConnector })
        }
        return nil
    }

    /// Itinéraire complet (éventuellement sur plusieurs étages) d'une position vers une zone cible.
    static func legs(floors: [Floor], from pos: RoutePosition, toZone target: Zone, onFloor targetFloorId: String, label: String) -> [RouteLeg] {
        guard let fp = floorPath(floors, from: pos.floorId, to: targetFloorId) else { return [] }
        var legs: [RouteLeg] = []
        var current = pos.point
        for (i, fid) in fp.enumerated() {
            guard let floor = floors.first(where: { $0.id == fid }) else { continue }
            if i == fp.count - 1 {
                let r = solve(on: floor, from: current, to: target)
                legs.append(RouteLeg(floorId: fid, points: r.points, title: "\(floor.name) : rejoignez \(label)", targetZoneId: target.id, issue: r.issue))
            } else {
                let nextId = fp[i + 1]
                let nextName = floors.first(where: { $0.id == nextId })?.name ?? nextId
                guard let conn = connector(in: floor, to: nextId, floors: floors) else { return legs }
                let kind = conn.type == "lift" ? "le monte-charge" : "l'escalier"
                let r = solve(on: floor, from: current, to: conn)
                legs.append(RouteLeg(floorId: fid, points: r.points, title: "\(floor.name) : prenez \(kind) vers « \(nextName) »", targetZoneId: conn.id, issue: r.issue))
                // Arrivée : connecteur miroir sur l'étage suivant, sinon l'entrée de cet étage.
                if let nf = floors.first(where: { $0.id == nextId }) {
                    if let mirror = nf.zones.first(where: { $0.isConnector && $0.connectsToFloorId == fid }) { current = mirror.center }
                    else { current = entrance(of: nf) }
                }
            }
        }
        return legs
    }

    static func totalLength(_ legs: [RouteLeg]) -> Double { legs.reduce(0) { $0 + length($1.points) } }

    // MARK: Tournée de picking
    struct Stop: Identifiable {
        let id = UUID()
        var item: Item
        var zone: Zone
        var floorId: String
        var levelLabel: String?
        var levelId: String?
    }

    /// Ordonne les arrêts : étages par proximité (en nombre de changements), puis plus proche voisin.
    static func order(stops: [Stop], floors: [Floor], start: RoutePosition) -> [Stop] {
        var remaining = stops
        var result: [Stop] = []
        var pos = start
        while !remaining.isEmpty {
            func hops(_ s: Stop) -> Int { floorPath(floors, from: pos.floorId, to: s.floorId)?.count ?? 99 }
            func dist(_ s: Stop) -> Double { hypot(Double(s.zone.center.x - pos.point.x), Double(s.zone.center.y - pos.point.y)) }
            let best = remaining.enumerated().min { a, b in
                let ha = hops(a.element), hb = hops(b.element)
                if ha != hb { return ha < hb }
                return dist(a.element) < dist(b.element)
            }!
            remaining.remove(at: best.offset)
            result.append(best.element)
            pos = RoutePosition(floorId: best.element.floorId, point: best.element.zone.center)
        }
        return result
    }
}
