import Foundation
import CoreGraphics

struct RoutePosition { var floorId: String; var point: CGPoint }

struct RouteLeg: Identifiable {
    let id = UUID()
    var floorId: String
    var points: [CGPoint]
    var title: String
    var targetZoneId: String?
}

/// Port Swift du calcul d'itinéraire de la PWA (grille 5 u, BFS, simplification des alignements),
/// étendu aux trajets multi-étages via les escaliers / monte-charges (connectsToFloorId).
enum Router {
    static let cell = 5.0, pad = 3.0, wallThickness = 7.0, doorClearance = 6.0
    static let blocking: Set<String> = Furniture.solid
    static func isFlat(_ t: String) -> Bool { t == "floorzone" }

    static func entrance(of floor: Floor) -> CGPoint {
        if let id = floor.entranceZoneId, let z = floor.zones.first(where: { $0.id == id }) { return z.center }
        if let z = floor.zones.first(where: { $0.isConnector }) { return z.center }
        if let z = floor.zones.first(where: { $0.type == "door" }) { return z.center }
        return CGPoint(x: floor.width / 2, y: floor.height - 20)
    }

    // MARK: Itinéraire propre : segments orthogonaux, peu de virages, arrivée face au rack

    /// Point d'arrêt devant une face de la cible. `walk` = sens de marche à l'arrivée (vers la cible).
    struct Approach { var point: CGPoint; var walk: (dx: Int, dy: Int) }
    static let standOff = 6.0     // distance entre la face et l'opérateur (≈ 60 cm)

    /// Emprise réelle d'une zone dans le plan (tient compte de la rotation autour du centre).
    static func footprint(_ z: Zone) -> CGRect {
        let c = z.center
        let a = abs(z.rot.truncatingRemainder(dividingBy: 180))
        var w = z.w, h = z.h
        if a >= 0.5 && a <= 179.5 {
            if abs(a - 90) < 0.5 { swap(&w, &h) }
            else {
                let r = z.rot * .pi / 180
                let cw = abs(cos(r)) * z.w + abs(sin(r)) * z.h, ch = abs(sin(r)) * z.w + abs(cos(r)) * z.h
                w = cw; h = ch
            }
        }
        return CGRect(x: Double(c.x) - w / 2, y: Double(c.y) - h / 2, width: w, height: h)
    }

    /// Racks : on s'arrête face aux grands côtés (côté allée). Autres éléments : les quatre faces.
    static func approaches(for t: Zone) -> [Approach] {
        let f = footprint(t), c = CGPoint(x: f.midX, y: f.midY)
        let left = Approach(point: CGPoint(x: f.minX - standOff, y: c.y), walk: (1, 0))
        let right = Approach(point: CGPoint(x: f.maxX + standOff, y: c.y), walk: (-1, 0))
        let top = Approach(point: CGPoint(x: c.x, y: f.minY - standOff), walk: (0, 1))
        let bottom = Approach(point: CGPoint(x: c.x, y: f.maxY + standOff), walk: (0, -1))
        if t.isRack { return f.height >= f.width ? [left, right] : [top, bottom] }
        return [left, right, top, bottom]
    }

    /// Vrai si aucun tronçon n'entre (à `margin` près) dans un obstacle plein (racks, établis, machines…).
    static func clearOfObstacles(_ pts: [CGPoint], in fl: Floor, margin: Double) -> Bool {
        let obs = fl.zones.filter { blocking.contains($0.type) && $0.type != "wall" }.map { footprint($0).insetBy(dx: -margin, dy: -margin) }
        guard pts.count > 1, !obs.isEmpty else { return true }
        for i in 1..<pts.count {
            let a = pts[i - 1], b = pts[i]
            let len = hypot(Double(b.x - a.x), Double(b.y - a.y))
            let n = max(1, Int(len / 0.5))
            for k in 0...n {
                let t = CGFloat(k) / CGFloat(n)
                let p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
                for r in obs where r.contains(p) { return false }
            }
        }
        return true
    }

    /// Chemin sur un seul étage, de `start` jusqu'à une position bien en face de la zone cible.
    /// Le résultat est vérifié : si un tronçon touchait un rack, on retombe sur un tracé strictement calé sur la grille.
    static func path(on fl: Floor, from rawStart: CGPoint, to target: Zone) -> [CGPoint] {
        let dim = fl.dimensions
        let cols = Int(ceil(dim.width / cell)), rows = Int(ceil(dim.height / cell))
        guard cols > 0, rows > 0 else { return [rawStart, target.center] }
        var blocked = [Bool](repeating: false, count: cols * rows)
        func setBlocked(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ v: Bool) {
            let x0 = max(0, Int(Foundation.floor((x - pad) / cell))), x1 = min(cols - 1, Int(ceil((x + w + pad) / cell)))
            let y0 = max(0, Int(Foundation.floor((y - pad) / cell))), y1 = min(rows - 1, Int(ceil((y + h + pad) / cell)))
            if x0 > x1 || y0 > y1 { return }
            for gy in y0...y1 { for gx in x0...x1 { blocked[gy * cols + gx] = v } }
        }
        for z in fl.zones {
            if z.type == "room" {
                let t = wallThickness
                setBlocked(z.x, z.y, z.w, t, true); setBlocked(z.x, z.y + z.h - t, z.w, t, true)
                setBlocked(z.x, z.y, t, z.h, true); setBlocked(z.x + z.w - t, z.y, t, z.h, true)
            } else if blocking.contains(z.type) {
                let f = footprint(z)
                setBlocked(Double(f.minX), Double(f.minY), Double(f.width), Double(f.height), true)
            }
        }
        for z in fl.zones where Openings.isDoor(z.type) || z.type == "dockdoor" {
            setBlocked(z.x - doorClearance, z.y - doorClearance, z.w + doorClearance * 2, z.h + doorClearance * 2, false)
        }
        func toCell(_ p: CGPoint) -> Int {
            let cx = min(cols - 1, max(0, Int((p.x / cell).rounded()))), cy = min(rows - 1, max(0, Int((p.y / cell).rounded())))
            return cy * cols + cx
        }
        /// Premier point libre en s'éloignant de chaque face (la marge autour des racks occupe les premières cases).
        func resolve(_ z: Zone) -> [Approach] {
            var out: [Approach] = []
            var seen = Set<Int>()
            for a in approaches(for: z) {
                for k in 0...10 {
                    let p = CGPoint(x: a.point.x - CGFloat(a.walk.dx * k), y: a.point.y - CGFloat(a.walk.dy * k))
                    let gi = toCell(p)
                    if blocked[gi] { continue }
                    var q = CGPoint(x: Double(gi % cols) * cell, y: Double(gi / cols) * cell)
                    if a.walk.dx == 0 { q.x = a.point.x } else { q.y = a.point.y }
                    if seen.insert(gi).inserted { out.append(Approach(point: q, walk: a.walk)) }
                    break
                }
            }
            return out
        }

        // Départ : jamais à l'intérieur d'un rack (ex. centre du rack précédent) — on part de l'allée, face à ce rack.
        var start = rawStart
        let solids: [Zone] = fl.zones.filter { blocking.contains($0.type) && $0.type != "wall" && $0.type != "room" }
        func holding(_ z: Zone, _ m: CGFloat) -> Bool { footprint(z).insetBy(dx: -m, dy: -m).contains(rawStart) }
        let holder: Zone? = solids.first(where: { holding($0, 0.5) && $0.id != target.id }) ?? solids.first(where: { holding($0, 0) })
        if let inside = holder {
            let tc = target.center
            func gap(_ a: Approach) -> Double { hypot(Double(a.point.x - tc.x), Double(a.point.y - tc.y)) }
            if let best = resolve(inside).min(by: { gap($0) < gap($1) }) { start = best.point }
        }
        let startIdx = toCell(start)
        blocked[startIdx] = false

        var appr: [Approach] = []
        var goalAt: [Int: Int] = [:]
        for a in resolve(target) { appr.append(a); goalAt[toCell(a.point)] = appr.count - 1 }
        if goalAt.isEmpty { return legacyPath(on: fl, from: start, to: target) }

        var near = [Bool](repeating: false, count: cols * rows)
        for cy in 0..<rows { for cx in 0..<cols where blocked[cy * cols + cx] {
            for dy in -1...1 { for dx in -1...1 {
                let nx = cx + dx, ny = cy + dy
                if nx >= 0, ny >= 0, nx < cols, ny < rows { near[ny * cols + nx] = true }
            } }
        } }

        // Dijkstra à 4 directions avec pénalité de virage : trajets droits, peu de coudes, au milieu des allées.
        let dirs: [(Int, Int)] = [(1, 0), (0, 1), (-1, 0), (0, -1)]
        var dist = [Double](repeating: .infinity, count: cols * rows * 4)
        var prev = [Int](repeating: -1, count: cols * rows * 4)
        var heap = MinHeap()
        for d in 0..<4 { dist[startIdx * 4 + d] = 0; heap.push(0, startIdx * 4 + d) }
        var found = -1
        while let (dd, st) = heap.pop() {
            if dd > dist[st] { continue }
            let ci = st / 4, d = st % 4, cx = ci % cols, cy = ci / cols
            if let gi = goalAt[ci] {
                let w = appr[gi].walk
                if (dirs[d].0 == w.dx && dirs[d].1 == w.dy) || ci == startIdx { found = st; break }
            }
            for nd in 0..<4 where nd != (d + 2) % 4 {
                let nx = cx + dirs[nd].0, ny = cy + dirs[nd].1
                if nx < 0 || ny < 0 || nx >= cols || ny >= rows { continue }
                let n = ny * cols + nx
                if blocked[n] { continue }
                let c = dd + (near[n] ? 2.0 : 1.0) + (nd != d ? 3.0 : 0)
                let ns = n * 4 + nd
                if c < dist[ns] { dist[ns] = c; prev[ns] = st; heap.push(c, ns) }
            }
        }
        if found == -1 { return legacyPath(on: fl, from: start, to: target) }

        var seq: [Int] = []
        var cur = found
        while cur != -1 { seq.append(cur); cur = prev[cur] }
        seq.reverse()
        func pt(_ st: Int) -> CGPoint { let ci = st / 4; return CGPoint(x: Double(ci % cols) * cell, y: Double(ci / cols) * cell) }
        var pts: [CGPoint] = []
        for (k, st) in seq.enumerated() {
            if k == 0 || k == seq.count - 1 { pts.append(pt(st)); continue }
            if seq[k + 1] % 4 != st % 4 { pts.append(pt(st)) }     // sommet = changement de direction
        }
        let ap = appr[goalAt[found / 4] ?? 0]
        let goal = ap.point
        let firstHorizontal = pts.count > 1 && abs(pts[1].y - pts[0].y) < 0.01

        /// Assemble le tracé final. `align` recale les deux sommets voisins du départ et de l'arrivée pour des tronçons parfaitement droits.
        func build(align: Bool) -> [CGPoint] {
            var q = pts
            q[q.count - 1] = goal
            if align, q.count >= 2 {
                let i = q.count - 2
                if ap.walk.dx == 0 { q[i].x = goal.x } else { q[i].y = goal.y }
            }
            q[0] = start
            if align, q.count >= 3 { if firstHorizontal { q[1].y = start.y } else { q[1].x = start.x } }
            var out: [CGPoint] = [q[0]]
            for i in 1..<q.count {
                let a = out[out.count - 1], b = q[i]
                if abs(b.x - a.x) > 0.5 && abs(b.y - a.y) > 0.5 {
                    out.append(i == q.count - 1 ? (ap.walk.dx == 0 ? CGPoint(x: goal.x, y: a.y) : CGPoint(x: a.x, y: goal.y)) : CGPoint(x: b.x, y: a.y))
                }
                out.append(b)
            }
            var clean: [CGPoint] = []
            for p in out {
                if let l = clean.last, hypot(Double(p.x - l.x), Double(p.y - l.y)) < 0.5 { continue }
                while clean.count >= 2 {
                    let a = clean[clean.count - 2], b = clean[clean.count - 1]
                    let sameX = abs(a.x - b.x) < 0.01 && abs(b.x - p.x) < 0.01, sameY = abs(a.y - b.y) < 0.01 && abs(b.y - p.y) < 0.01
                    if sameX || sameY { clean.removeLast() } else { break }
                }
                clean.append(p)
            }
            if clean.count < 2 { clean.append(goal) }
            return clean
        }
        let aligned = build(align: true)
        if clearOfObstacles(aligned, in: fl, margin: 0.8) { return aligned }
        let gridOnly = build(align: false)
        if clearOfObstacles(gridOnly, in: fl, margin: 0.3) { return gridOnly }
        let old = legacyPath(on: fl, from: start, to: target)
        if clearOfObstacles(old, in: fl, margin: 0.3) { return old }
        return gridOnly
    }

    /// Ancien calcul (8 directions, arrivée au plus près) : secours si aucun point d'approche n'est atteignable.
    static func legacyPath(on fl: Floor, from start: CGPoint, to target: Zone) -> [CGPoint] {
        let dim = fl.dimensions
        let cols = Int(ceil(dim.width / cell)), rows = Int(ceil(dim.height / cell))
        guard cols > 0, rows > 0 else { return [start, target.center] }
        var blocked = [Bool](repeating: false, count: cols * rows)

        func setBlocked(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ v: Bool) {
            let x0 = max(0, Int(Foundation.floor((x - pad) / cell))), x1 = min(cols - 1, Int(ceil((x + w + pad) / cell)))
            let y0 = max(0, Int(Foundation.floor((y - pad) / cell))), y1 = min(rows - 1, Int(ceil((y + h + pad) / cell)))
            if x0 > x1 || y0 > y1 { return }
            for gy in y0...y1 { for gx in x0...x1 { blocked[gy * cols + gx] = v } }
        }
        for z in fl.zones {
            if z.type == "room" {
                let t = wallThickness
                setBlocked(z.x, z.y, z.w, t, true)
                setBlocked(z.x, z.y + z.h - t, z.w, t, true)
                setBlocked(z.x, z.y, t, z.h, true)
                setBlocked(z.x + z.w - t, z.y, t, z.h, true)
            } else if blocking.contains(z.type) {
                let f = footprint(z); setBlocked(Double(f.minX), Double(f.minY), Double(f.width), Double(f.height), true)
            }
        }
        for z in fl.zones where Openings.isDoor(z.type) || z.type == "dockdoor" {
            setBlocked(z.x - doorClearance, z.y - doorClearance, z.w + doorClearance * 2, z.h + doorClearance * 2, false)
        }
        func toCell(_ p: CGPoint) -> (Int, Int) {
            (min(cols - 1, max(0, Int((p.x / cell).rounded()))), min(rows - 1, max(0, Int((p.y / cell).rounded()))))
        }
        let s = toCell(start)
        let startIdx = s.1 * cols + s.0
        blocked[startIdx] = false

        let tx0 = Int(Foundation.floor((target.x - pad) / cell)), tx1 = Int(ceil((target.x + target.w + pad) / cell))
        let ty0 = Int(Foundation.floor((target.y - pad) / cell)), ty1 = Int(ceil((target.y + target.h + pad) / cell))
        func adjacent(_ cx: Int, _ cy: Int) -> Bool { cx >= tx0 - 1 && cx <= tx1 + 1 && cy >= ty0 - 1 && cy <= ty1 + 1 }

        // Pénalité de proximité des obstacles : le trajet reste au milieu des allées.
        var near = [Bool](repeating: false, count: cols * rows)
        for cy in 0..<rows { for cx in 0..<cols where blocked[cy * cols + cx] {
            for dy in -1...1 { for dx in -1...1 {
                let nx = cx + dx, ny = cy + dy
                if nx >= 0, ny >= 0, nx < cols, ny < rows { near[ny * cols + nx] = true }
            } }
        } }

        // Dijkstra (tas binaire), 8 voisins sans couper les angles.
        var dist = [Double](repeating: .infinity, count: cols * rows)
        var prev = [Int](repeating: -1, count: cols * rows)
        var heap = MinHeap()
        dist[startIdx] = 0; heap.push(0, startIdx)
        var found = -1
        let dirs: [(Int, Int, Double)] = [(1, 0, 1), (-1, 0, 1), (0, 1, 1), (0, -1, 1), (1, 1, 1.4142), (1, -1, 1.4142), (-1, 1, 1.4142), (-1, -1, 1.4142)]
        while let (d, cur) = heap.pop() {
            if d > dist[cur] { continue }
            let cx = cur % cols, cy = cur / cols
            if adjacent(cx, cy) && !blocked[cur] { found = cur; break }
            for (dx, dy, w) in dirs {
                let nx = cx + dx, ny = cy + dy
                if nx < 0 || ny < 0 || nx >= cols || ny >= rows { continue }
                let n = ny * cols + nx
                if blocked[n] { continue }
                if dx != 0 && dy != 0 && (blocked[cy * cols + nx] || blocked[ny * cols + cx]) { continue }
                let nd = d + w * (near[n] ? 1.7 : 1.0)
                if nd < dist[n] { dist[n] = nd; prev[n] = cur; heap.push(nd, n) }
            }
        }
        let tc = target.center
        if found == -1 { return [start, CGPoint(x: start.x, y: tc.y), tc] }
        var cells: [Int] = []
        var cur = found
        while cur != -1 { cells.append(cur); cur = prev[cur] }
        cells.reverse()

        // Lissage par ligne de vue : on garde seulement les sommets nécessaires.
        func clear(_ a: Int, _ b: Int) -> Bool {
            let ax = Double(a % cols), ay = Double(a / cols), bx = Double(b % cols), by = Double(b / cols)
            let steps = Int(max(abs(bx - ax), abs(by - ay)) * 2) + 1
            for k in 0...steps {
                let t = Double(k) / Double(steps)
                let x = Int((ax + (bx - ax) * t).rounded()), y = Int((ay + (by - ay) * t).rounded())
                if blocked[y * cols + x] { return false }
            }
            return true
        }
        var keep: [Int] = [cells[0]]
        var i = 0
        while i < cells.count - 1 {
            var j = cells.count - 1
            while j > i + 1 && !clear(cells[i], cells[j]) { j -= 1 }
            keep.append(cells[j]); i = j
        }
        var pts = keep.map { CGPoint(x: Double($0 % cols) * cell, y: Double($0 / cols) * cell) }
        pts[0] = start
        if pts.count < 2 { pts.append(tc) }   // déjà devant la cible
        return pts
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
            guard p.count > 1 else { continue }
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
                if m >= 0.2 || si == 0 { out.append(Step(legIndex: li, segIndex: si, icon: icon, text: "\(verb) sur \(fmt(m))", meters: m)) }
                si += 1
            }
            let last = li == legs.count - 1
            if last { out.append(Step(legIndex: li, segIndex: max(0, p.count - 2), icon: "mappin.circle.fill", text: arrival ?? "Vous êtes arrivé", meters: 0)) }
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
                legs.append(RouteLeg(floorId: fid, points: path(on: floor, from: current, to: target),
                                     title: "\(floor.name) : rejoignez \(label)", targetZoneId: target.id))
            } else {
                let nextId = fp[i + 1]
                let nextName = floors.first(where: { $0.id == nextId })?.name ?? nextId
                guard let conn = connector(in: floor, to: nextId, floors: floors) else { return legs }
                let kind = conn.type == "lift" ? "le monte-charge" : "l'escalier"
                legs.append(RouteLeg(floorId: fid, points: path(on: floor, from: current, to: conn),
                                     title: "\(floor.name) : prenez \(kind) vers « \(nextName) »", targetZoneId: conn.id))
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
