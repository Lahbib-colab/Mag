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
    static let blocking: Set<String> = ["rack", "wall", "bench"]

    static func entrance(of floor: Floor) -> CGPoint {
        if let id = floor.entranceZoneId, let z = floor.zones.first(where: { $0.id == id }) { return z.center }
        if let z = floor.zones.first(where: { $0.isConnector }) { return z.center }
        if let z = floor.zones.first(where: { $0.type == "door" }) { return z.center }
        return CGPoint(x: floor.width / 2, y: floor.height - 20)
    }

    /// Chemin sur un seul étage, de `start` jusqu'à la zone cible.
    static func path(on fl: Floor, from start: CGPoint, to target: Zone) -> [CGPoint] {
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
                setBlocked(z.x, z.y, z.w, z.h, true)
            }
        }
        for z in fl.zones where z.type == "door" {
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

        var prev = [Int](repeating: -1, count: cols * rows)
        var visited = [Bool](repeating: false, count: cols * rows)
        var queue = [startIdx]; visited[startIdx] = true
        var head = 0, found = -1
        while head < queue.count {
            let cur = queue[head]; head += 1
            let cx = cur % cols, cy = cur / cols
            if adjacent(cx, cy) && !blocked[cur] { found = cur; break }
            for (dx, dy) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let nx = cx + dx, ny = cy + dy
                if nx < 0 || ny < 0 || nx >= cols || ny >= rows { continue }
                let n = ny * cols + nx
                if visited[n] || blocked[n] { continue }
                visited[n] = true; prev[n] = cur; queue.append(n)
            }
        }
        let tc = target.center
        if found == -1 { return [start, CGPoint(x: start.x, y: tc.y), tc] }
        var cells: [Int] = []
        var cur = found
        while cur != -1 { cells.append(cur); cur = prev[cur] }
        cells.reverse()
        var pts = cells.map { CGPoint(x: Double($0 % cols) * cell, y: Double($0 / cols) * cell) }
        pts[0] = start
        pts.append(tc)
        var out = [pts[0]]
        if pts.count > 2 {
            for i in 1..<(pts.count - 1) {
                let a = out[out.count - 1], b = pts[i], c = pts[i + 1]
                let collinear = (a.x == b.x && b.x == c.x) || (a.y == b.y && b.y == c.y)
                if !collinear { out.append(b) }
            }
        }
        out.append(pts[pts.count - 1])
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
