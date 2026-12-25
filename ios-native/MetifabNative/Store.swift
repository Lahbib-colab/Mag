import Foundation
import SwiftUI

struct ZoneMatch {
    var zone: Zone
    var floor: Floor
    var level: Level?
}

final class Store: ObservableObject {
    /// Change à chaque modification du contenu (synchronisation avec l'éditeur PC).
    private(set) var contentRev = 0
    @Published var items: [Item] = [] { didSet { contentRev += 1; scheduleSave() } }
    @Published var floors: [Floor] = [] { didSet { contentRev += 1; scheduleSave() } }
    @Published var activeFloorId: String = "" { didSet { scheduleSave() } }
    @Published var bank: [String: BankEntry] = [:] { didSet { contentRev += 1; scheduleSave() } }
    @Published var bins: [Bin] = [] { didSet { contentRev += 1; scheduleSave() } }
    /// Racks dont les bacs sont gérés à la main (sinon : 5 bacs automatiques par étagère).
    @Published var binRacks: Set<String> = [] { didSet { contentRev += 1; scheduleSave() } }
    static let binSlots = 5, binMaxStack = 3
    private var idCounter = 1
    private var saveWork: DispatchWorkItem?
    private var undoStack: [[Floor]] = []
    private var redoStack: [[Floor]] = []
    @Published var canUndo = false
    @Published var canRedo = false

    /// À appeler juste avant une modification du plan pour pouvoir l'annuler.
    func checkpoint() {
        undoStack.append(floors)
        if undoStack.count > 60 { undoStack.removeFirst() }
        redoStack.removeAll()
        canUndo = true; canRedo = false
    }
    func undo() {
        guard let prev = undoStack.popLast() else { return }
        redoStack.append(floors); floors = prev
        canUndo = !undoStack.isEmpty; canRedo = true
    }
    func redo() {
        guard let next = redoStack.popLast() else { return }
        undoStack.append(floors); floors = next
        canUndo = true; canRedo = !redoStack.isEmpty
    }

    private var fileURL: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("store.json")
    }

    init() {
        if let data = try? Data(contentsOf: fileURL), let f = try? JSONDecoder().decode(StoreFile.self, from: data), !f.floors.isEmpty {
            apply(f)
        } else {
            apply(SampleData.make())
        }
    }

    private func apply(_ f: StoreFile) {
        items = f.items
        floors = f.floors
        idCounter = max(f.idCounter, (f.items.map { $0.id }.max() ?? 0) + 1)
        bins = f.bins; binRacks = Set(f.binRacks)
        if !f.bank.isEmpty { bank = Dictionary(f.bank.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b }) }
        activeFloorId = floors.contains(where: { $0.id == f.activeFloorId }) ? (f.activeFloorId ?? floors[0].id) : (floors.first?.id ?? "")
    }

    /// Plan reçu de l'éditeur PC : tout le contenu est remplacé, l'étage affiché ne change pas.
    func applyRemote(_ f: StoreFile) {
        var g = f
        g.activeFloorId = activeFloorId
        if f.bank.isEmpty { bank = [:] }
        undoStack.removeAll(); redoStack.removeAll(); canUndo = false; canRedo = false
        apply(g)
    }

    private func scheduleSave() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }

    func snapshot() -> StoreFile {
        var f = StoreFile(items: items, floors: floors, activeFloorId: activeFloorId, idCounter: idCounter)
        f.bank = bank.values.sorted { $0.code.lowercased() < $1.code.lowercased() }
        f.bins = bins; f.binRacks = binRacks.sorted()
        return f
    }

    func saveNow() {
        if let data = try? JSONEncoder().encode(snapshot()) { try? data.write(to: fileURL, options: .atomic) }
    }

    // MARK: Import / export
    func importBackup(from url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        let f = try JSONDecoder().decode(StoreFile.self, from: data)
        guard !f.floors.isEmpty else { throw NSError(domain: "Metifab", code: 1, userInfo: [NSLocalizedDescriptionKey: "Aucun plan trouvé dans ce fichier."]) }
        apply(f)
    }

    // MARK: Emplacements mémorisés (banque de codes de la web app)
    struct BankImport { var added = 0; var updated = 0; var skipped = 0 }

    func remembered(_ code: String) -> BankEntry? {
        let k = code.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return bank[k]
    }

    /// Fusionne un fichier « emplacements mémorisés » (export dédié de la web app) ou une sauvegarde JSON complète.
    @discardableResult
    func importBank(from url: URL) throws -> BankImport {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw NSError(domain: "Metifab", code: 2, userInfo: [NSLocalizedDescriptionKey: "Fichier JSON illisible."])
        }
        func entry(_ any: Any) -> BankEntry? {
            guard let d = any as? [String: Any] else { return nil }
            func s(_ k: String) -> String { (d[k] as? String) ?? (d[k] as? NSNumber)?.stringValue ?? "" }
            let code = s("code").trimmingCharacters(in: .whitespaces)
            guard !code.isEmpty else { return nil }
            return BankEntry(code: code, designation: s("designation"), loc: s("loc").trimmingCharacters(in: .whitespaces))
        }
        var found: [BankEntry] = []
        if let arr = root["emplacements"] as? [Any] { found += arr.compactMap(entry) }
        if let dict = root["codeBank"] as? [String: Any] { found += dict.values.compactMap(entry) }
        else if let arr = root["codeBank"] as? [Any] { found += arr.compactMap(entry) }
        if let arr = root["items"] as? [Any], root["emplacements"] == nil { found += arr.compactMap(entry) }
        guard !found.isEmpty else {
            throw NSError(domain: "Metifab", code: 3, userInfo: [NSLocalizedDescriptionKey: "Aucun emplacement mémorisé dans ce fichier."])
        }
        var res = BankImport()
        var merged = bank
        for e in found {
            let k = e.id
            if let old = merged[k] {
                if old.loc == e.loc && (old.designation == e.designation || e.designation.isEmpty) { res.skipped += 1; continue }
                var n = old
                if !e.loc.isEmpty { n.loc = e.loc }
                if !e.designation.isEmpty { n.designation = e.designation }
                merged[k] = n; res.updated += 1
            } else { merged[k] = e; res.added += 1 }
        }
        bank = merged
        return res
    }

    func exportURL() -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("sauvegarde-metifab.json")
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? enc.encode(snapshot()) else { return nil }
        try? data.write(to: url, options: .atomic)
        return url
    }

    func loadSample() { apply(SampleData.make()) }

    // MARK: Accès
    var activeFloor: Floor? { floors.first(where: { $0.id == activeFloorId }) ?? floors.first }
    func floor(_ id: String) -> Floor? { floors.first(where: { $0.id == id }) }
    var allRacks: [(zone: Zone, floor: Floor)] {
        floors.flatMap { f in f.zones.filter { $0.isRack }.map { (zone: $0, floor: f) } }
    }

    /// Équivalent de matchZone() / matchLevel() de la PWA : « A01B » → rack A01, niveau B.
    func match(_ loc: String) -> ZoneMatch? {
        let s = loc.trimmingCharacters(in: .whitespaces).uppercased()
        if s.isEmpty || s == "—" { return nil }
        let racks = allRacks.sorted { $0.zone.id.count > $1.zone.id.count }
        guard let found = racks.first(where: { s.hasPrefix($0.zone.id.uppercased()) }) else { return nil }
        let rest = String(s.dropFirst(found.zone.id.count))
        let level = found.zone.levels.sorted { $0.id.count > $1.id.count }.first { !rest.isEmpty && rest.hasPrefix($0.id.uppercased()) }
        return ZoneMatch(zone: found.zone, floor: found.floor, level: level)
    }

    func items(inRack id: String) -> [Item] {
        items.filter { match($0.loc)?.zone.id == id }
    }

    func counts(forRack id: String) -> (todo: Int, done: Int, low: Int) {
        var t = 0, d = 0, l = 0
        for it in items(inRack: id) {
            if it.done { d += 1 } else { t += 1; if it.qty <= 1 { l += 1 } }
        }
        return (t, d, l)
    }

    func zone(_ id: String) -> (zone: Zone, floor: Floor)? {
        for f in floors { if let z = f.zones.first(where: { $0.id == id }) { return (z, f) } }
        return nil
    }

    // MARK: Pièces
    /// Comme la web app : jamais de doublon de code ; une pièce déjà connue est mise à jour et repasse « à récupérer ».
    func addItem(designation: String, code: String, loc: String, qty: Double = 1) {
        let d = designation.trimmingCharacters(in: .whitespaces).isEmpty ? "Sans nom" : designation.trimmingCharacters(in: .whitespaces)
        let c = code.trimmingCharacters(in: .whitespaces).isEmpty ? "—" : code.trimmingCharacters(in: .whitespaces)
        let l = loc.trimmingCharacters(in: .whitespaces).isEmpty ? "—" : loc.trimmingCharacters(in: .whitespaces)
        if c != "—", let i = items.firstIndex(where: { $0.code.lowercased() == c.lowercased() }) {
            items[i].designation = d; items[i].loc = l; items[i].done = false
        } else {
            items.append(Item(id: idCounter, designation: d, code: c, loc: l, qty: qty))
            idCounter += 1
        }
        remember(code: c, designation: d, loc: l)
    }
    func update(_ item: Item) {
        if let i = items.firstIndex(where: { $0.id == item.id }) { items[i] = item }
        remember(code: item.code, designation: item.designation, loc: item.loc)
    }
    /// Mémorisation silencieuse (banque de codes), comme rememberCode() de la web app.
    func remember(code: String, designation: String, loc: String) {
        let c = code.trimmingCharacters(in: .whitespaces)
        guard !c.isEmpty, c != "—" else { return }
        bank[c.lowercased()] = BankEntry(code: c, designation: designation, loc: loc == "—" ? "" : loc)
    }
    func markAll(_ ids: [Int], done: Bool) {
        let set = Set(ids)
        for i in items.indices where set.contains(items[i].id) { items[i].done = done }
    }
    func clearDone() { items.removeAll { $0.done } }
    func delete(_ item: Item) { items.removeAll { $0.id == item.id } }
    func toggleDone(_ item: Item) {
        if let i = items.firstIndex(where: { $0.id == item.id }) { items[i].done.toggle() }
    }

    /// Applique les quantités lues dans Odoo (par identifiant de pièce).
    func applyOdoo(_ updates: [Int: (productId: Int, qty: Double)], clearMissing: Set<Int> = []) {
        for i in items.indices {
            if let u = updates[items[i].id] {
                items[i].odooProductId = u.productId; items[i].odooQty = u.qty; items[i].odooSync = Date()
            } else if clearMissing.contains(items[i].id) {
                items[i].odooProductId = nil; items[i].odooQty = nil
            }
        }
    }
    func consume(_ itemId: Int, qty: Double) {
        if let i = items.firstIndex(where: { $0.id == itemId }) { items[i].qty = max(0, items[i].qty - qty) }
    }
    func setQty(_ itemId: Int, _ q: Double) {
        if let i = items.firstIndex(where: { $0.id == itemId }) { items[i].qty = q }
    }

    // MARK: Bacs
    func bins(inRack id: String) -> [Bin] { bins.filter { $0.rackId == id } }
    func bin(_ id: String?) -> Bin? { id.flatMap { i in bins.first { $0.id == i } } }
    func items(inBin id: String) -> [Item] { items.filter { $0.binId == id } }

    func levelLabel(rack: String, levelId: String) -> String {
        zone(rack)?.zone.levels.first(where: { $0.id == levelId })?.label ?? rack
    }

    /// Passe le rack en gestion manuelle : un bac par pièce (5 colonnes par étagère, le surplus est partagé).
    func materializeBins(rack z: Zone) {
        guard !binRacks.contains(z.id) else { return }
        var out = bins
        for lv in z.levels {
            let list = items.filter { match($0.loc)?.zone.id == z.id && match($0.loc)?.level?.id == lv.id }
            var created: [Bin] = []
            for (i, it) in list.enumerated() {
                if i < Store.binSlots {
                    let b = Bin(id: UUID().uuidString, rackId: z.id, levelId: lv.id, slot: i, stack: 0, name: it.designation.isEmpty ? "Bac \(i + 1)" : String(it.designation.prefix(24)))
                    created.append(b)
                }
                if let k = items.firstIndex(where: { $0.id == it.id }) { items[k].binId = created[i % Store.binSlots].id }
            }
            out += created
        }
        bins = out
        binRacks.insert(z.id)
    }

    func freeCell(rack: String, levelId: String) -> (slot: Int, stack: Int)? {
        let used = Set(bins.filter { $0.rackId == rack && $0.levelId == levelId }.map { $0.stack * 10 + $0.slot })
        for st in 0..<Store.binMaxStack { for sl in 0..<Store.binSlots where !used.contains(st * 10 + sl) { return (sl, st) } }
        return nil
    }

    @discardableResult
    func addBin(rack: String, levelId: String, slot: Int? = nil, stack: Int? = nil, name: String? = nil) -> Bin? {
        var cell = (slot: slot ?? 0, stack: stack ?? 0)
        if slot == nil || stack == nil || bins.contains(where: { $0.rackId == rack && $0.levelId == levelId && $0.slot == cell.slot && $0.stack == cell.stack }) {
            guard let f = freeCell(rack: rack, levelId: levelId) else { return nil }
            cell = f
        }
        let b = Bin(id: UUID().uuidString, rackId: rack, levelId: levelId, slot: cell.slot, stack: cell.stack, name: name ?? "Bac \(cell.slot + 1)" + (cell.stack > 0 ? "·\(cell.stack + 1)" : ""))
        bins.append(b); binRacks.insert(rack)
        return b
    }

    /// Déplace un bac. Case libre : il s'y pose. Case occupée : il s'insère à cet endroit et les bacs de la rangée
    /// se décalent vers la droite (échange si la rangée est pleine). Les articles suivent l'étagère du bac.
    func moveBin(_ id: String, levelId: String, slot: Int, stack: Int) {
        guard let i = bins.firstIndex(where: { $0.id == id }), slot >= 0, slot < Store.binSlots, stack >= 0, stack < Store.binMaxStack else { return }
        let old = bins[i]
        func same(_ b: Bin) -> Bool { b.id != id && b.rackId == old.rackId && b.levelId == levelId && b.stack == stack }
        if bins.contains(where: { same($0) && $0.slot == slot }) {
            let row = bins.filter { same($0) }.map { $0.slot }
            // on cherche la première case libre à droite de la cible pour décaler en chaîne
            var free: Int? = nil
            for sl in (slot + 1)..<Store.binSlots where !row.contains(sl) { free = sl; break }
            if let f = free {
                for k in bins.indices where same(bins[k]) && bins[k].slot >= slot && bins[k].slot < f { bins[k].slot += 1 }
            } else if let j = bins.firstIndex(where: { same($0) && $0.slot == slot }) {
                bins[j].levelId = old.levelId; bins[j].slot = old.slot; bins[j].stack = old.stack
                relocateItems(ofBin: bins[j].id)
            }
        }
        bins[i].levelId = levelId; bins[i].slot = slot; bins[i].stack = stack
        relocateItems(ofBin: id)
    }

    /// Dépose un bac sur une étagère (première case libre).
    @discardableResult
    func moveBinToLevel(_ id: String, levelId: String) -> Bool {
        guard let b = bin(id), let f = freeCell(rack: b.rackId, levelId: levelId) else { return false }
        moveBin(id, levelId: levelId, slot: f.slot, stack: f.stack); return true
    }

    private func relocateItems(ofBin id: String) {
        guard let b = bin(id) else { return }
        let l = levelLabel(rack: b.rackId, levelId: b.levelId)
        for k in items.indices where items[k].binId == id { items[k].loc = l }
    }

    func renameBin(_ id: String, _ name: String) {
        if let i = bins.firstIndex(where: { $0.id == id }) { bins[i].name = name }
    }

    func deleteBin(_ id: String) {
        for k in items.indices where items[k].binId == id { items[k].binId = nil }
        bins.removeAll { $0.id == id }
    }

    /// Range un article dans un bac (nil : le sort du bac, il reste sur l'étagère).
    func assign(_ itemId: Int, toBin id: String?) {
        guard let k = items.firstIndex(where: { $0.id == itemId }) else { return }
        items[k].binId = id
        if let b = bin(id) { items[k].loc = levelLabel(rack: b.rackId, levelId: b.levelId) }
    }

    /// Crée un article directement dans un bac.
    func newItem(designation: String, code: String, qty: Double, inBin id: String) {
        guard let b = bin(id) else { return }
        let l = levelLabel(rack: b.rackId, levelId: b.levelId)
        let cc = code.trimmingCharacters(in: .whitespaces)
        addItem(designation: designation, code: code, loc: l, qty: qty)
        let it = cc.isEmpty ? items.last : items.first(where: { $0.code.lowercased() == cc.lowercased() })
        if let it = it { assign(it.id, toBin: id) }
    }

    // MARK: Racks
    func updateZone(_ z: Zone, floorId: String) {
        guard let fi = floors.firstIndex(where: { $0.id == floorId }),
              let zi = floors[fi].zones.firstIndex(where: { $0.id == z.id }) else { return }
        floors[fi].zones[zi] = z
    }
    /// Redimensionne la pièce de l'étage (la crée si elle n'existe pas) et ajuste l'emprise du plan.
    func setRoomSize(floorId: String, w: Double, h: Double, roomId: String? = nil) {
        checkpoint()
        guard let fi = floors.firstIndex(where: { $0.id == floorId }) else { return }
        var ox = 6.0, oy = 6.0
        if let zi = floors[fi].zones.firstIndex(where: { $0.type == "room" && (roomId == nil || $0.id == roomId) }) {
            floors[fi].zones[zi].w = w; floors[fi].zones[zi].h = h
            ox = floors[fi].zones[zi].x; oy = floors[fi].zones[zi].y
        } else {
            floors[fi].zones.insert(Zone(id: "_\(floorId)-room", label: "Pièce", type: "room", x: ox, y: oy, w: w, h: h, isPerimeter: true), at: 0)
        }
        floors[fi].width = ox + w + 8
        floors[fi].height = oy + h + 8
    }

    func addRack(_ z: Zone, floorId: String) {
        checkpoint()
        guard let fi = floors.firstIndex(where: { $0.id == floorId }) else { return }
        floors[fi].zones.append(z)
    }
    func deleteZone(_ id: String, floorId: String) {
        checkpoint()
        guard let fi = floors.firstIndex(where: { $0.id == floorId }) else { return }
        floors[fi].zones.removeAll { $0.id == id }
    }
    /// Rack suivant de la dernière lettre utilisée : A01, A02… ; B01 est suivi de B02.
    func nextRackName() -> String {
        let last = floors.flatMap { $0.zones }.last { $0.isRack && $0.id.last?.isNumber == true }?.id ?? ""
        var p = last
        while let c = p.last, c.isNumber { p.removeLast() }
        if p.isEmpty { p = "A" }
        let nums = allRacks.compactMap { r -> Int? in r.zone.id.hasPrefix(p) ? Int(r.zone.id.dropFirst(p.count)) : nil }
        var n = (nums.max() ?? 0) + 1
        while rackIdExists(p + String(format: "%02d", n)) { n += 1 }
        return p + String(format: "%02d", n)
    }
    func newZoneId(prefix: String) -> String {
        var n = 1
        while rackIdExists("\(prefix)\(n)") { n += 1 }
        return "\(prefix)\(n)"
    }

    // MARK: Étages
    func addFloor(name: String) {
        var base = name.lowercased().folding(options: .diacriticInsensitive, locale: .current)
            .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }.joined(separator: "-")
        if base.isEmpty { base = "etage" }
        var id = base, n = 2
        while floors.contains(where: { $0.id == id }) { id = "\(base)-\(n)"; n += 1 }
        let room = Zone(id: "_\(id)-room", label: "Pièce", type: "room", x: 6, y: 6, w: 398, h: 408, isPerimeter: true)
        floors.append(Floor(id: id, name: name, zones: [room], width: 410, height: 420))
        activeFloorId = id
    }
    func renameFloor(_ id: String, to name: String) {
        if let i = floors.firstIndex(where: { $0.id == id }) { floors[i].name = name }
    }
    func deleteFloor(_ id: String) {
        guard floors.count > 1 else { return }
        floors.removeAll { $0.id == id }
        for fi in floors.indices { for zi in floors[fi].zones.indices where floors[fi].zones[zi].connectsToFloorId == id { floors[fi].zones[zi].connectsToFloorId = nil } }
        if activeFloorId == id { activeFloorId = floors[0].id }
    }
    func setEntrance(_ zoneId: String?, floorId: String) {
        if let i = floors.firstIndex(where: { $0.id == floorId }) { floors[i].entranceZoneId = zoneId }
    }
    /// Crée (ou aligne) le connecteur miroir sur l'étage cible pour qu'un escalier/monte-charge soit utilisable dans les deux sens.
    func ensureMirror(of z: Zone, floorId: String) {
        guard z.isConnector, let target = z.connectsToFloorId, let ti = floors.firstIndex(where: { $0.id == target }) else { return }
        if floors[ti].zones.contains(where: { $0.isConnector && $0.connectsToFloorId == floorId }) { return }
        var m = z
        m.id = newZoneId(prefix: z.id + "-M")
        m.connectsToFloorId = floorId
        floors[ti].zones.append(m)
    }
    func rackIdExists(_ id: String) -> Bool {
        floors.contains { $0.zones.contains { $0.id.uppercased() == id.uppercased() } }
    }
}

enum SampleData {
    static func make() -> StoreFile {
        var zones: [Zone] = [Zone(id: "_rdc-room", label: "Pièce", type: "room", x: 6, y: 6, w: 338, h: 288, isPerimeter: true)]
        for (ci, col) in ["A", "B", "C", "D"].enumerated() {
            for r in 1...4 {
                let x = 30.0 + Double(ci) * 76 + (ci >= 2 ? 30 : 0)
                let y = 24.0 + Double(r - 1) * 18
                zones.append(Zone(id: String(format: "%@%02d", col, r), x: x, y: y, w: 6, h: 18))
            }
        }
        zones.append(Zone(id: "PORTE", label: "Porte", type: "door", x: 160, y: 288, w: 24, h: 8))
        zones.append(Zone(id: "ETABLI", label: "Établi", type: "bench", x: 280, y: 24, w: 50, h: 20))
        zones.append(Zone(id: "ESC1", label: "Escalier", type: "stairs", x: 300, y: 230, w: 32, h: 44, connectsToFloorId: "etage"))
        let rdc = Floor(id: "rdc", name: "Rez-de-chaussée", zones: zones, width: 350, height: 300, entranceZoneId: "PORTE")
        let upper = Floor(id: "etage", name: "Étage", zones: [
            Zone(id: "_etage-room", label: "Pièce", type: "room", x: 6, y: 6, w: 338, h: 288, isPerimeter: true),
            Zone(id: "ESC2", label: "Escalier", type: "stairs", x: 300, y: 230, w: 32, h: 44, connectsToFloorId: "rdc"),
            Zone(id: "E01", x: 40, y: 40, w: 6, h: 18), Zone(id: "E02", x: 40, y: 100, w: 6, h: 18),
            Zone(id: "E03", x: 120, y: 40, w: 6, h: 18),
        ], width: 350, height: 300, entranceZoneId: "ESC2")
        let items = [
            Item(id: 1, designation: "Joint torique 12x2", code: "JT-1202", loc: "A01B", qty: 10),
            Item(id: 2, designation: "Vis M6x20 inox", code: "VM6-20", loc: "A02C", qty: 1),
            Item(id: 3, designation: "Électrovanne 24V", code: "EV-24", loc: "B03A", qty: 2),
            Item(id: 4, designation: "Capteur de pression", code: "CP-500", loc: "C01D", qty: 4),
            Item(id: 5, designation: "Câble blindé 3x0.5", code: "CB-305", loc: "D04E", qty: 1),
            Item(id: 6, designation: "Raccord rapide 1/4", code: "RR-14", loc: "E02B", qty: 6),
        ]
        return StoreFile(items: items, floors: [rdc, upper], activeFloorId: "rdc", idCounter: 7)
    }
}
