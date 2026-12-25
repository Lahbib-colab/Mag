import Foundation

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

    static func pending(_ f: StoreFile, rackId: String? = nil) -> (list: [Pending], result: Result) {
        let racks = f.floors.flatMap { $0.zones.filter { $0.isRack } }.map { (id: $0.id.uppercased(), z: $0) }.sorted { $0.id.count > $1.id.count }
        let binIds = Set(f.bins.map { $0.id })
        let remembered = Dictionary(f.bank.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
        var out: [Pending] = [], r = Result()
        for var e in entries(items: f.items, bank: f.bank) {
            if let b = e.binId, binIds.contains(b) { continue }
            var s = e.loc.trimmingCharacters(in: .whitespaces).uppercased()
            if (s.isEmpty || s == "—"), let m = remembered[key(e.code)] { s = m.loc.trimmingCharacters(in: .whitespaces).uppercased() }   // article sans emplacement : on reprend celui mémorisé
            if s.isEmpty || s == "—" { continue }
            guard let k = racks.first(where: { s.hasPrefix($0.id) }) else { if rackId == nil { r.unknown += 1 }; continue }
            if let only = rackId, k.z.id != only { continue }
            let rest = s.dropFirst(k.id.count)
            guard let lv = k.z.levels.sorted(by: { $0.id.count > $1.id.count }).first(where: { !rest.isEmpty && rest.hasPrefix($0.id.uppercased()) }) else { r.noShelf += 1; continue }
            e.loc = lv.label
            out.append(Pending(entry: e, rack: k.z, level: lv))
        }
        r.placed = out.count; r.racks = Set(out.map { $0.rack.id }).count
        return (out, r)
    }

    /// Un article par bac tant qu'il reste de la place (5 colonnes, puis superposition jusqu'à 3), ensuite les bacs les moins remplis sont partagés.
    static func arrange(_ file: StoreFile, rackId: String? = nil, newId: () -> String = { UUID().uuidString }) -> (file: StoreFile, result: Result) {
        var f = file
        let (list, result) = pending(f, rackId: rackId)
        var load: [String: Int] = [:]
        for e in entries(items: f.items, bank: f.bank) { if let b = e.binId { load[b, default: 0] += 1 } }
        var target: [String: (bin: String, loc: String)] = [:]
        let groups = Dictionary(grouping: list) { $0.rack.id + "\u{1}" + $0.level.id }
        for g in groups.keys.sorted() {
            let todo = groups[g]!.sorted { $0.entry.code.localizedStandardCompare($1.entry.code) == .orderedAscending }
            let rack = todo[0].rack.id, lv = todo[0].level
            for p in todo {
                let here = f.bins.filter { $0.rackId == rack && $0.levelId == lv.id }.sorted { ($0.stack, $0.slot) < ($1.stack, $1.slot) }
                let used = Set(here.map { $0.stack * 10 + $0.slot })
                let cells = (0..<BinMove.maxStack).flatMap { st in (0..<BinMove.slots).map { (st, $0) } }
                let id: String
                if let b = here.first(where: { load[$0.id, default: 0] == 0 && $0.name.hasPrefix("Bac ") }) { id = b.id }        // bac vide sans nom choisi
                else if let c = cells.first(where: { !used.contains($0.0 * 10 + $0.1) }) {
                    id = newId()
                    f.bins.append(Bin(id: id, rackId: rack, levelId: lv.id, slot: c.1, stack: c.0, name: String(p.entry.title.prefix(24))))
                } else { id = here.min { load[$0.id, default: 0] < load[$1.id, default: 0] }!.id }
                load[id, default: 0] += 1
                target[p.entry.id] = (id, lv.label)
            }
            if !f.binRacks.contains(rack) { f.binRacks.append(rack) }
        }
        for i in f.items.indices { if let t = target["i\(f.items[i].id)"] { f.items[i].binId = t.bin; f.items[i].loc = t.loc } }
        // La mémoire retient aussi le bac : il reste connu même quand l'article quitte la liste.
        var bank = Dictionary(f.bank.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
        for k in bank.keys { if let t = target["m:" + k] { bank[k]!.binId = t.bin; bank[k]!.loc = t.loc } }
        for it in f.items where it.binId != nil && hasCode(it.code) { bank[key(it.code)] = BankEntry(code: it.code.trimmingCharacters(in: .whitespaces), designation: it.designation, loc: it.loc, binId: it.binId) }
        f.bank = bank.values.sorted { $0.id < $1.id }
        return (f, result)
    }
}
