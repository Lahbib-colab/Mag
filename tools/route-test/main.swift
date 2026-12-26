import Foundation
import CoreGraphics

// Vérifie que les itinéraires ne traversent jamais murs, racks ni éléments pleins.
var fails = 0
func check(_ ok: Bool, _ m: String) { print(ok ? "ok   " : "ÉCHEC", m); if !ok { fails += 1 } }
func z(_ id: String, _ t: String, _ x: Double, _ y: Double, _ w: Double, _ h: Double, rot: Double = 0, to: String? = nil) -> Zone {
    Zone(id: id, type: t, x: x, y: y, w: w, h: h, rot: rot, levels: t == "rack" ? nil : [], connectsToFloorId: to)
}
/// Contrôle indépendant du calcul : échantillonnage tous les 2 cm contre les emprises réelles.
func hits(_ pts: [CGPoint], _ f: Floor, except: Set<String> = []) -> [String] {
    var out = Set<String>()
    let doors = f.zones.filter { ["door", "doubledoor", "dockdoor"].contains($0.type) }.map { Router.footprint($0).insetBy(dx: -3, dy: -3) }
    guard pts.count > 1 else { return [] }
    for i in 1..<pts.count {
        let a = pts[i - 1], b = pts[i], n = max(1, Int(hypot(b.x - a.x, b.y - a.y) / 0.2))
        for k in 0...n {
            let t = CGFloat(k) / CGFloat(n), p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            for q in f.zones where !except.contains(q.id) && q.type != "room" && q.type != "wall" && Router.blocking.contains(q.type) && Router.footprint(q).contains(p) { out.insert(q.id) }
            if !doors.contains(where: { $0.contains(p) }) {
                for q in f.zones where q.type == "wall" && Router.footprint(q).contains(p) { out.insert(q.id) }
                for q in f.zones where q.type == "room" { let r = CGRect(x: q.x, y: q.y, width: q.w, height: q.h); if r.contains(p) != r.insetBy(dx: 2.5, dy: 2.5).contains(p) { out.insert(q.id) } }
            }
        }
    }
    return out.sorted()
}

// Plan entièrement fictif : deux îlots dos à dos, une cloison, un local d'escalier, des palettes, un passage étroit.
func shop(door: Bool, rotDoor: Bool = false) -> Floor {
    var v = [z("P", "room", 0, 0, 300, 400)]
    for i in 0..<4 {
        let y = 60 + Double(i) * 40 + (i > 1 ? 16 : 0)
        v += [z("A\(i + 1)", "rack", 4, y, 20, 40), z("B\(i + 1)", "rack", 80, y, 20, 40), z("C\(i + 1)", "rack", 100, y, 20, 40), z("F\(i + 1)", "rack", 160, y, 20, 40), z("G\(i + 1)", "rack", 180, y, 20, 40), z("H\(i + 1)", "rack", 276, y, 20, 40)]
    }
    v += [z("w1", "wall", 100, 238, 120, 2), z("w2", "wall", 218, 238, 2, 60), z("esc", "stairs", 110, 290, 50, 60),
          z("w3", "wall", 104, 284, 3, 100), z("w4", "wall", 104, 284, 70, 3), z("w5", "wall", 171, 284, 3, 100), z("w6", "wall", 104, 381, 70, 3),
          z("p1", "palletload", 122, 40, 12, 12), z("p2", "palletload", 146, 38, 12, 12)]
    if door { v.append(rotDoor ? z("porte", "door", 100.5, 363, 10, 2, rot: 90) : z("porte", "door", 104, 359, 3, 10)) }
    return Floor(id: "f", name: "RDC", zones: v, width: 300, height: 400, entranceZoneId: door ? "porte" : "esc")
}
for rot in [false, true] {
    let f = shop(door: true, rotDoor: rot), t0 = Date()
    var bad: [String] = []
    let racks = f.zones.filter { $0.isRack }
    for r in racks {
        let s = Router.solve(on: f, from: Router.entrance(of: f), to: r), h = hits(s.points, f)
        if !h.isEmpty || s.issue != nil || s.points.count < 2 { bad.append("\(r.id):\(h) \(String(describing: s.issue))") }
        if let e = s.points.last { let d = Router.Slab(r).distance(Double(e.x), Double(e.y)); if d > 8 { bad.append("\(r.id) arrivée à \(d)") } }
    }
    check(bad.isEmpty, "porte d'escalier\(rot ? " tournée" : "") → \(racks.count) racks sans rien traverser \(bad)")
    print("      \(Int(Date().timeIntervalSince(t0) * 1000 / Double(racks.count))) ms par trajet (non optimisé)")
    print("      F2 :", Router.path(on: f, from: Router.entrance(of: f), to: racks.first { $0.id == "F2" }!).map { "(\(Int($0.x)),\(Int($0.y)))" }.joined(separator: " "))
}
do {    // rack à rack
    let f = shop(door: true), racks = f.zones.filter { $0.isRack }; var bad: [String] = []
    for i in stride(from: 0, to: racks.count, by: 3) { let a = racks[i], b = racks[(i * 7 + 11) % racks.count]; if a.id == b.id { continue }
        let s = Router.solve(on: f, from: a.center, to: b), h = hits(s.points, f); if !h.isEmpty || s.issue != nil { bad.append("\(a.id)→\(b.id):\(h)") } }
    check(bad.isEmpty, "tournée de rack à rack \(bad)")
}
do {    // départ enfermé : escalier entouré de murs, sans porte
    let f = shop(door: false), t = f.zones.first { $0.id == "F2" }!, s = Router.solve(on: f, from: Router.entrance(of: f), to: t)
    check(s.issue == .startEnclosed && s.points.count > 1 && hits(s.points, f).isEmpty, "départ enfermé : signalé, rien n'est traversé \(hits(s.points, f))")
}
do {    // cible enfermée
    var f = shop(door: true); f.zones += [z("m1", "wall", 146, 94, 70, 2), z("m2", "wall", 146, 144, 70, 2), z("m3", "wall", 146, 94, 2, 52), z("m4", "wall", 214, 94, 2, 52)]
    f.zones.removeAll { ["F1", "F3", "G1", "G3"].contains($0.id) }
    let t = f.zones.first { $0.id == "F2" }!, s = Router.solve(on: f, from: Router.entrance(of: f), to: t)
    check(s.issue == .targetEnclosed && hits(s.points, f).isEmpty, "cible enfermée : signalée, rien n'est traversé")
    let st = Router.steps(legs: [RouteLeg(floorId: "f", points: s.points, title: "x", targetZoneId: "F2", issue: s.issue)], unitCm: 10, arrival: "F2")
    check(st.last?.text.contains("Accès fermé") == true, "consigne d'accès fermé")
}
do {    // deux étages : on rejoint l'escalier puis on en sort
    var a = shop(door: true); a.zones[a.zones.firstIndex { $0.id == "esc" }!].connectsToFloorId = "g"
    var b = shop(door: true); b.id = "g"; b.zones[b.zones.firstIndex { $0.id == "esc" }!].connectsToFloorId = "f"
    let t = b.zones.first { $0.id == "H3" }!
    let l = Router.legs(floors: [a, b], from: RoutePosition(floorId: "f", point: CGPoint(x: 50, y: 300)), toZone: t, onFloor: "g", label: "H3")
    check(l.count == 2 && l.allSatisfy { $0.issue == nil && hits($0.points, a, except: ["esc"]).isEmpty }, "changement d'étage par la porte de l'escalier \(l.map { hits($0.points, a, except: ["esc"]) })")
}
do {    // chariot en travers d'une porte : ignoré en dernier recours
    var f = shop(door: true); f.zones.append(z("ch", "cart", 95, 359, 8, 10))
    let s = Router.solve(on: f, from: CGPoint(x: 140, y: 365), to: f.zones.first { $0.id == "A3" }!)
    check(s.issue == nil && hits(s.points, f).isEmpty, "chariot devant une porte")
}
print(fails == 0 ? "Itinéraires : tout est bon" : "\(fails) échec(s)"); exit(fails == 0 ? 0 : 1)
