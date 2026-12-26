import Foundation
import CoreGraphics

/// Contenu d'un bac : un article de la liste, ou un code mémorisé (rangé, mais absent de la liste « à récupérer »).
struct BinEntry: Identifiable, Hashable {
    var id: String
    var code: String
    var designation: String
    var loc: String
    var binId: String?
    var item: Item?

    init(_ it: Item) { id = "i\(it.id)"; code = it.code; designation = it.designation; loc = it.loc; binId = it.binId; item = it }
    init(_ e: BankEntry) { id = "m:" + e.id; code = e.code; designation = e.designation; loc = e.loc; binId = e.binId; item = nil }
    var title: String { designation.isEmpty ? code : designation }
}

/// Retrouve le rack et l'étagère d'un emplacement : « F02C » → rack F02, étagère C. « F2C » est compris comme « F02C ».
struct RackLocator {
    struct Hit { var rack: Zone; var level: Level?; var rest: String }
    private let racks: [(id: String, zone: Zone)]
    private let byNumber: [String: Zone]

    init(_ zones: [Zone]) {
        racks = zones.filter { $0.isStorage }.map { ($0.id.uppercased(), $0) }.sorted { $0.id.count > $1.id.count }
        var m: [String: Zone] = [:]
        for r in racks { if let p = RackLocator.parse(r.id), p.shelf == nil { m["\(p.prefix)#\(p.number)"] = r.zone } }
        byNumber = m
    }

    func find(_ loc: String) -> Hit? {
        let s = loc.trimmingCharacters(in: .whitespaces).uppercased()
        if s.isEmpty || s == "—" { return nil }
        for r in racks where s.hasPrefix(r.id) {
            let rest = String(s.dropFirst(r.id.count))
            let lv = RackLocator.level(r.zone, rest)
            // « F10 » n'est pas le rack F1 suivi d'un 0
            if lv == nil, let a = r.id.last, let b = rest.first, a.isNumber, b.isNumber { continue }
            return Hit(rack: r.zone, level: lv, rest: rest)
        }
        if let p = RackLocator.parse(s), let z = byNumber["\(p.prefix)#\(p.number)"] {
            return Hit(rack: z, level: RackLocator.level(z, p.shelf ?? ""), rest: p.shelf ?? "")
        }
        return nil
    }
    private static func level(_ z: Zone, _ rest: String) -> Level? {
        if rest.isEmpty { return z.isFlatbed ? z.levels.first : nil }      // chariot ou palette : un seul niveau, la lettre est facultative
        return z.levels.sorted { $0.id.count > $1.id.count }.first { rest.hasPrefix($0.id.uppercased()) }
    }

    /// Lettres + numéro + étagère facultative (une lettre) ; nil pour tout autre format.
    static func parse(_ loc: String) -> (prefix: String, number: Int, digits: String, shelf: String?)? {
        let s = loc.trimmingCharacters(in: .whitespaces).uppercased()
        let p = s.prefix { $0.isLetter }, r = s.dropFirst(p.count)
        let d = r.prefix { $0.isASCII && $0.isNumber }, t = r.dropFirst(d.count)
        guard (1...4).contains(p.count), (1...3).contains(d.count), let n = Int(d), t.count <= 1, t.allSatisfy({ $0.isASCII && $0.isLetter }) else { return nil }
        return (String(p), n, String(d), t.isEmpty ? nil : String(t))
    }
}

/// Range dans les bacs les articles et les emplacements mémorisés. Sans interface : testé dans GitHub Actions (tools/bin-test).
enum Memo {
    struct Result: Equatable {
        var placed = 0            // articles mis dans un bac
        var racks = 0             // racks concernés
        var noShelf = 0           // rack connu, étagère non précisée
        var unknown = 0           // emplacement absent du plan
    }

    static func key(_ code: String) -> String { code.trimmingCharacters(in: .whitespaces).lowercased() }
    private static func hasCode(_ c: String) -> Bool { let k = key(c); return !k.isEmpty && k != "—" }

    /// Articles de la liste, puis codes mémorisés qui n'y sont pas.
    static func entries(items: [Item], bank: [BankEntry]) -> [BinEntry] {
        let codes = Set(items.map { key($0.code) })
        return items.map(BinEntry.init) + bank.filter { !codes.contains($0.id) }.map(BinEntry.init)
    }

    struct Pending { var entry: BinEntry; var rack: Zone; var level: Level }

    /// `auto` : laisse de côté les articles que l'utilisateur a sortis d'un bac (binId vide).
    static func pending(_ f: StoreFile, rackId: String? = nil, auto: Bool = false) -> (list: [Pending], result: Result) {
        let where_ = RackLocator(f.floors.flatMap { $0.zones })
        let binIds = Set(f.bins.map { $0.id })
        let remembered = Dictionary(f.bank.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
        var out: [Pending] = [], r = Result()
        for var e in entries(items: f.items, bank: f.bank) {
            if let b = e.binId, binIds.contains(b) || (auto && b.isEmpty) { continue }
            var s = e.loc.trimmingCharacters(in: .whitespaces).uppercased()
            if (s.isEmpty || s == "—"), let m = remembered[key(e.code)] { s = m.loc.trimmingCharacters(in: .whitespaces).uppercased() }   // article sans emplacement : on reprend celui mémorisé
            if s.isEmpty || s == "—" { continue }
            guard let k = where_.find(s) else { if rackId == nil { r.unknown += 1 }; continue }
            if let only = rackId, k.rack.id != only { continue }
            guard let lv = k.level else { r.noShelf += 1; continue }
            e.loc = lv.label
            out.append(Pending(entry: e, rack: k.rack, level: lv))
        }
        r.placed = out.count; r.racks = Set(out.map { $0.rack.id }).count
        return (out, r)
    }

    /// Un article par bac tant qu'il reste de la place (5 colonnes, puis superposition jusqu'à 3), ensuite les bacs les moins remplis sont partagés.
    static func arrange(_ file: StoreFile, rackId: String? = nil, auto: Bool = false, newId: () -> String = { UUID().uuidString }) -> (file: StoreFile, result: Result) {
        var f = file
        let (list, result) = pending(f, rackId: rackId, auto: auto)
        var load: [String: Int] = [:]
        for e in entries(items: f.items, bank: f.bank) { if let b = e.binId { load[b, default: 0] += 1 } }
        var target: [String: (bin: String, loc: String)] = [:]
        let groups = Dictionary(grouping: list) { $0.rack.id + "\u{1}" + $0.level.id }
        for g in groups.keys.sorted() {
            let todo = groups[g]!.sorted { $0.entry.code.localizedStandardCompare($1.entry.code) == .orderedAscending }
            let rack = todo[0].rack.id, lv = todo[0].level, flat = todo[0].rack.isFlatbed
            for p in todo {
                let here = f.bins.filter { $0.rackId == rack && $0.levelId == lv.id }.sorted { ($0.stack, $0.slot) < ($1.stack, $1.slot) }
                let used = Set(here.map { $0.stack * 10 + $0.slot })
                let cells = (0..<BinMove.maxStack).flatMap { st in (0..<BinMove.slots).map { (st, $0) } }
                let id: String
                if let b = here.first(where: { load[$0.id, default: 0] == 0 && ($0.name.hasPrefix("Bac ") || (flat && $0.name.hasPrefix("Carton "))) }) { id = b.id }        // bac vide sans nom choisi
                else if !here.contains(where: { $0.isPallet }), let c = cells.first(where: { !used.contains($0.0 * 10 + $0.1) }) {
                    id = newId()
                    f.bins.append(Bin(id: id, rackId: rack, levelId: lv.id, slot: c.1, stack: c.0, name: String(p.entry.title.prefix(24)), kind: flat ? "carton" : nil))
                } else { id = here.min { load[$0.id, default: 0] < load[$1.id, default: 0] }!.id }
                load[id, default: 0] += 1
                target[p.entry.id] = (id, lv.label)
            }
            if !f.binRacks.contains(rack) { f.binRacks.append(rack) }
            // Des articles désignent une étagère démontée : on la remet
            for i in f.floors.indices { for k in f.floors[i].zones.indices where f.floors[i].zones[k].id == rack {
                if let l = f.floors[i].zones[k].levels.firstIndex(where: { $0.id == lv.id }), l > 0 { f.floors[i].zones[k].levels[l].open = false }
            } }
        }
        for i in f.items.indices { if let t = target["i\(f.items[i].id)"] { f.items[i].binId = t.bin; f.items[i].loc = t.loc } }
        // La mémoire retient aussi le bac : il reste connu même quand l'article quitte la liste.
        var bank = Dictionary(f.bank.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
        for k in bank.keys { if let t = target["m:" + k] { bank[k]!.binId = t.bin; bank[k]!.loc = t.loc } }
        for it in f.items where !(it.binId ?? "").isEmpty && hasCode(it.code) { bank[key(it.code)] = BankEntry(code: it.code.trimmingCharacters(in: .whitespaces), designation: it.designation, loc: it.loc, binId: it.binId) }
        f.bank = bank.values.sorted { $0.id < $1.id }
        return (f, result)
    }

    // MARK: Racks absents du plan
    struct Missing: Equatable { var id: String; var shelves: [String]; var isNew: Bool }      // isNew faux : le rack existe, il lui manque une étagère

    static func missing(_ f: StoreFile) -> [Missing] {
        let loc = RackLocator(f.floors.flatMap { $0.zones })
        var new: [String: (id: String, shelves: Set<String>)] = [:], old: [String: Set<String>] = [:]
        for e in entries(items: f.items, bank: f.bank) {
            guard let p = RackLocator.parse(e.loc) else { continue }
            if let h = loc.find(e.loc) {
                if h.level == nil, let s = p.shelf, h.rest == s, h.rack.isRack || h.rack.type == "opencabinet" { old[h.rack.id, default: []].insert(s) }
            } else {
                let k = "\(p.prefix)#\(p.number)"
                var v = new[k] ?? (p.prefix + (p.digits.count < 2 ? "0" + p.digits : p.digits), [])
                if let s = p.shelf { v.shelves.insert(s) }
                new[k] = v
            }
        }
        let a = new.values.map { Missing(id: $0.id, shelves: $0.shelves.sorted(), isNew: true) }
        let b = old.map { Missing(id: $0.key, shelves: $0.value.sorted(), isNew: false) }
        return (a + b).sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
    }

    /// Change le code d'un élément de stockage : étagères, bacs, articles et codes mémorisés suivent.
    static func rename(_ file: StoreFile, from old: String, to new: String) -> StoreFile {
        var f = file
        let loc = RackLocator(f.floors.flatMap { $0.zones })
        func moved(_ l: String) -> String? { loc.find(l).flatMap { $0.rack.id == old ? new + ($0.level?.id ?? $0.rest) : nil } }
        for i in f.items.indices { if let l = moved(f.items[i].loc) { f.items[i].loc = l } }
        for i in f.bank.indices { if let l = moved(f.bank[i].loc) { f.bank[i].loc = l } }
        for i in f.bins.indices where f.bins[i].rackId == old { f.bins[i].rackId = new }
        f.binRacks = f.binRacks.map { $0 == old ? new : $0 }
        for i in f.floors.indices {
            if f.floors[i].entranceZoneId == old { f.floors[i].entranceZoneId = new }
            for k in f.floors[i].zones.indices where f.floors[i].zones[k].id == old {
                f.floors[i].zones[k].id = new; f.floors[i].zones[k].label = new
                for l in f.floors[i].zones[k].levels.indices { f.floors[i].zones[k].levels[l].label = new + f.floors[i].zones[k].levels[l].id }
            }
        }
        return f
    }

    static func foot(_ z: Zone) -> CGRect {
        let t = abs(abs(z.rot.truncatingRemainder(dividingBy: 180)) - 90) < 1, w = t ? z.h : z.w, h = t ? z.w : z.h
        return CGRect(x: z.x + z.w / 2 - w / 2, y: z.y + z.h / 2 - h / 2, width: w, height: h)
    }

    /// Crée les racks manquants : au bout de la rangée de même lettre si possible, sinon à une place libre de la pièce.
    static func createMissing(_ file: StoreFile, unitCm: Double) -> StoreFile {
        var f = file
        guard !f.floors.isEmpty else { return f }
        for m in missing(f) {
            if !m.isNew {
                for i in f.floors.indices { for k in f.floors[i].zones.indices where f.floors[i].zones[k].isStorage && f.floors[i].zones[k].id == m.id {
                    for s in m.shelves { f.floors[i].zones[k].levels.append(Level(id: s, label: m.id + s)) }
                    f.floors[i].zones[k].levels.sort { $0.id < $1.id }
                } }
                continue
            }
            let p = RackLocator.parse(m.id)!
            let same = f.floors.enumerated().flatMap { i, fl in fl.zones.compactMap { z -> (Int, Zone, Int)? in
                guard z.isRack, let q = RackLocator.parse(z.id), q.prefix == p.prefix else { return nil }
                return (i, z, q.number)
            } }.sorted { $0.2 < $1.2 }
            let near = same.last { $0.2 < p.number } ?? same.first
            let fi = near?.0 ?? f.floors.firstIndex { $0.id == f.activeFloorId } ?? 0
            let model = near?.1 ?? f.floors[fi].zones.last { $0.isRack }
            var z = Zone(id: m.id, x: 0, y: 0, w: model?.w ?? 60 / max(1, unitCm), h: model?.h ?? 180 / max(1, unitCm), rot: model?.rot ?? 0, height3d: model?.height3d)
            let ids = Set(["A", "B", "C", "D", "E"]).union(m.shelves).sorted()
            z.levels = ids.map { Level(id: $0, label: m.id + $0) }
            let r = foot(z), o = place(size: r.size, after: near.map { foot($0.1) }, in: f.floors[fi], unit: 10 / max(1, unitCm))
            z.x = Double(o.x + r.width / 2) - z.w / 2; z.y = Double(o.y + r.height / 2) - z.h / 2
            f.floors[fi].zones.append(z)
        }
        return f
    }

    private static func place(size: CGSize, after: CGRect?, in f: Floor, unit: Double) -> CGPoint {
        let t: CGFloat = 2.5
        let rooms = f.zones.filter { $0.type == "room" }.map { foot($0).insetBy(dx: t, dy: t) }.sorted { $0.width * $0.height > $1.width * $1.height }
        let solid = f.zones.filter { $0.type != "room" && $0.type != "floorzone" }
        func hits(_ r: CGRect, _ o: CGRect) -> Bool { r.insetBy(dx: 0.3, dy: 0.3).intersects(o) }
        if let a = after {
            let vert = a.height >= a.width, step = vert ? size.height : size.width
            let home = rooms.first { $0.insetBy(dx: -1, dy: -1).contains(CGPoint(x: a.midX, y: a.midY)) } ?? CGRect(x: 0, y: 0, width: f.width, height: f.height)
            for dir in [CGFloat(1), -1] {
                var r = CGRect(origin: a.origin, size: size)
                for _ in 0..<100 {
                    r = vert ? r.offsetBy(dx: 0, dy: dir * step) : r.offsetBy(dx: dir * step, dy: 0)
                    if !home.insetBy(dx: -0.5, dy: -0.5).contains(r) { break }
                    let h = solid.first { hits(r, foot($0)) }
                    if h == nil { return r.origin }
                    if h?.isRack != true { break }
                }
            }
        }
        // Allée d'un mètre autour des racks et des ouvertures
        let aisle = CGFloat(10 * unit), openings: Set<String> = ["door", "doubledoor", "dockdoor", "lift", "stairs"]
        let blocked = solid.map { z -> CGRect in let m = z.isRack || openings.contains(z.type) ? aisle : 1; return foot(z).insetBy(dx: -m, dy: -m) }
        for room in rooms.isEmpty ? [CGRect(x: 0, y: 0, width: f.width, height: f.height)] : rooms {
            var x = room.minX
            while x + size.width <= room.maxX + 0.1 {
                var y = room.minY
                while y + size.height <= room.maxY + 0.1 {
                    let r = CGRect(origin: CGPoint(x: x, y: y), size: size)
                    if !blocked.contains(where: { hits(r, $0) }) { return r.origin }
                    y += 2
                }
                x += 2
            }
        }
        // Pièce pleine : sous le plan, à déplacer
        var x: CGFloat = 6
        let y = f.zones.filter { !$0.isRack || foot($0).minY < f.height }.map { foot($0).maxY }.max() ?? 0
        while solid.contains(where: { hits(CGRect(x: x, y: y + 6, width: size.width, height: size.height), foot($0)) }) { x += size.width }
        return CGPoint(x: x, y: y + 6)
    }
}
