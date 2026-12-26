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
    @Published var floors: [Floor] = [] { didSet { contentRev += 1; locator = nil; hits = [:]; scheduleSave() } }
    /// Recherche des emplacements gardée en mémoire tant que le plan ne change pas.
    private var locator: RackLocator?
    private var hits: [String: ZoneMatch?] = [:]
    @Published var activeFloorId: String = "" { didSet { scheduleSave() } }
    @Published var bank: [String: BankEntry] = [:] { didSet { contentRev += 1; scheduleSave() } }
    @Published var bins: [Bin] = [] { didSet { contentRev += 1; scheduleSave() } }
    /// Racks dont les bacs sont gérés à la main (sinon : 5 bacs automatiques par étagère).
    @Published var binRacks: Set<String> = [] { didSet { contentRev += 1; scheduleSave() } }
    static let binSlots = BinMove.slots, binMaxStack = BinMove.maxStack
    private var idCounter = 1
    private var beforeArrange: StoreFile?
    private var arrangeRev = -1
    /// Vrai tant que rien n'a changé depuis le rangement : annuler ensuite effacerait d'autres modifications.
    var canUndoArrange: Bool { beforeArrange != nil && arrangeRev == contentRev }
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
        updateRacks()
    }

    private var updateQueued = false
    /// Met les racks à jour : tout article avec un emplacement rejoint un bac de son étagère (sauf ceux sortis d'un bac à la main).
    func updateRacks() {
        guard !updateQueued else { return }
        updateQueued = true
        DispatchQueue.main.async { [weak self] in
            guard let self = self else { return }
            self.updateQueued = false
            let (f, r) = Memo.arrange(self.snapshot(), auto: true)
            if r.placed > 0 { self.applyContent(f) }
        }
    }
    private func applyContent(_ f: StoreFile) {
        items = f.items; bins = f.bins; binRacks = Set(f.binRacks)
        bank = Dictionary(f.bank.map { ($0.id, $0) }, uniquingKeysWith: { _, b in b })
    }
    var missingRacks: [Memo.Missing] { Memo.missing(snapshot()) }
    /// Crée les racks et étagères désignés par des articles mais absents du plan, puis les remplit. Annulable depuis l'édition du plan.
    func createMissingRacks() {
        checkpoint()
        floors = Memo.createMissing(snapshot(), unitCm: UserDefaults.standard.object(forKey: "unitCm") as? Double ?? 10).floors
        updateRacks()
    }

    private func apply(_ f: StoreFile) {
        // Deux articles au même numéro (anciennes sauvegardes) : supprimer l'un effaçait l'autre et déréglait les listes
        var list = f.items, seen = Set<Int>(), next = max(f.idCounter, (f.items.map { $0.id }.max() ?? 0) + 1)
        for i in list.indices where !seen.insert(list[i].id).inserted { list[i].id = next; seen.insert(next); next += 1 }
        items = list
        floors = f.floors
        idCounter = next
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
        updateRacks()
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
                if !e.loc.isEmpty { if n.loc != e.loc { n.binId = nil }; n.loc = e.loc }
                if !e.designation.isEmpty { n.designation = e.designation }
                merged[k] = n; res.updated += 1
            } else { merged[k] = e; res.added += 1 }
        }
        bank = merged
        updateRacks()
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

    /// Tout ce qui porte des emplacements : racks, armoires ouvertes, chariots, palettes.
    var allStorage: [(zone: Zone, floor: Floor)] {
        floors.flatMap { f in f.zones.filter { $0.isStorage }.map { (zone: $0, floor: f) } }
    }
    func renameStorage(_ old: String, to new: String) {
        let f = Memo.rename(snapshot(), from: old, to: new)
        undoStack.removeAll(); redoStack.removeAll(); canUndo = false; canRedo = false      // l'ancien code n'existe plus
        floors = f.floors
        applyContent(f)
        updateRacks()
    }

    /// Équivalent de matchZone() / matchLevel() de la PWA : « A01B » → rack A01, niveau B.
    func match(_ loc: String) -> ZoneMatch? {
        if let known = hits[loc] { return known }
        let l = locator ?? RackLocator(allStorage.map { $0.zone })
        locator = l
        var m: ZoneMatch?
        if let h = l.find(loc), let r = zone(h.rack.id) { m = ZoneMatch(zone: r.zone, floor: r.floor, level: h.level) }
        hits[loc] = .some(m)
        return m
    }

    /// Tous les articles ayant un emplacement, mémorisés compris : rack → étagère (« » si non précisée) → contenu. Une seule passe.
    var rackContents: [String: [String: [BinEntry]]] {
        var out: [String: [String: [BinEntry]]] = [:]
        for e in Memo.entries(items: items, bank: Array(bank.values)) {
            if let h = match(e.loc) { out[h.zone.id, default: [:]][h.level?.id ?? "", default: []].append(e) }
        }
        for r in out.keys { for l in out[r]!.keys { out[r]![l]!.sort { $0.code.localizedStandardCompare($1.code) == .orderedAscending } } }
        return out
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
            remember(code: c, designation: d, loc: l); reconcile(i); updateRacks()
            return
        } else {
            items.append(Item(id: idCounter, designation: d, code: c, loc: l, qty: qty))
            idCounter += 1
        }
        remember(code: c, designation: d, loc: l); reconcile(items.count - 1); updateRacks()
    }
    func update(_ item: Item) {
        remember(code: item.code, designation: item.designation, loc: item.loc)
        if let i = items.firstIndex(where: { $0.id == item.id }) {
            let same = items[i].loc == item.loc && items[i].binId == ""      // sorti d'un bac à la main : on respecte ce choix
            items[i] = item
            if same { return }
            reconcile(i)
        }
        updateRacks()
    }
    /// Mémorisation silencieuse (banque de codes), comme rememberCode() de la web app.
    func remember(code: String, designation: String, loc: String, binId: String? = nil) {
        let c = code.trimmingCharacters(in: .whitespaces)
        guard !c.isEmpty, c != "—" else { return }
        let l = loc == "—" ? "" : loc, old = bank[c.lowercased()]
        bank[c.lowercased()] = BankEntry(code: c, designation: designation, loc: l, binId: binId ?? (old?.loc == l ? old?.binId : nil))
    }
    /// L'emplacement de l'article et son bac doivent dire la même chose ; un code déjà rangé retrouve son bac.
    private func reconcile(_ i: Int) {
        guard items.indices.contains(i) else { return }
        func fits(_ id: String?) -> Bool { bin(id).map { levelLabel(rack: $0.rackId, levelId: $0.levelId).uppercased() == items[i].loc.uppercased() } ?? false }
        if fits(items[i].binId) { return }
        let k = bank[Memo.key(items[i].code)]?.binId
        let new = fits(k) ? k : nil
        if items[i].binId != new { items[i].binId = new }
    }
    /// Avant de retirer un article de la liste : la mémoire garde son bac.
    private func keepInMemory(_ list: [Item]) {
        for it in list where bin(it.binId) != nil { remember(code: it.code, designation: it.designation, loc: it.loc, binId: it.binId) }
    }

    // MARK: Rangement des emplacements mémorisés
    var contentsByBin: [String: [BinEntry]] {
        Dictionary(grouping: Memo.entries(items: items, bank: Array(bank.values)).filter { $0.binId != nil }.sorted { ($0.item == nil ? 1 : 0, $0.code) < ($1.item == nil ? 1 : 0, $1.code) }, by: { $0.binId! })
    }
    func pendingMemo(rackId: String? = nil) -> Memo.Result { Memo.pending(snapshot(), rackId: rackId).result }

    /// Range et enregistre aussitôt. `undoArrange` revient à l'état précédent.
    func arrangeMemo(rackId: String? = nil) -> Memo.Result {
        let before = snapshot()
        let (f, r) = Memo.arrange(before, rackId: rackId)
        guard r.placed > 0 else { return r }
        beforeArrange = before
        applyContent(f)
        arrangeRev = contentRev
        saveNow()
        return r
    }
    func undoArrange() {
        guard canUndoArrange, let f = beforeArrange else { return }
        applyContent(f)
        beforeArrange = nil; saveNow()
    }
    func assign(_ e: BinEntry, toBin id: String?) {
        if let it = e.item { assign(it.id, toBin: id); return }
        let k = Memo.key(e.code)
        guard bank[k] != nil else { return }
        bank[k]!.binId = id ?? ""
        if let b = bin(id) { bank[k]!.loc = levelLabel(rack: b.rackId, levelId: b.levelId) }
    }
    func markAll(_ ids: [Int], done: Bool) {
        let set = Set(ids)
        for i in items.indices where set.contains(items[i].id) { items[i].done = done }
    }
    func clearDone() { keepInMemory(items.filter { $0.done }); items.removeAll { $0.done } }
    /// Supprime une fois la fenêtre de confirmation refermée : la ligne qui la porte ne disparaît pas sous elle.
    func deleteAfterDismiss(_ item: Item) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in withAnimation { self?.delete(item) } }
    }
    func delete(_ item: Item) { keepInMemory([item]); items.removeAll { $0.id == item.id } }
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
                    let b = Bin(id: UUID().uuidString, rackId: z.id, levelId: lv.id, slot: i, stack: 0, name: it.designation.isEmpty ? "Bac \(i + 1)" : String(it.designation.prefix(24)), kind: z.isFlatbed ? "carton" : nil)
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
        let here = bins.filter { $0.rackId == rack && $0.levelId == levelId }
        if here.contains(where: { $0.isPallet }) || zone(rack)?.zone.isUsable(levelId) == false { return nil }
        let used = Set(here.map { $0.stack * 10 + $0.slot })
        for st in 0..<Store.binMaxStack { for sl in 0..<Store.binSlots where !used.contains(st * 10 + sl) { return (sl, st) } }
        return nil
    }

    @discardableResult
    func addBin(rack: String, levelId: String, slot: Int? = nil, stack: Int? = nil, name: String? = nil, kind: String? = nil) -> Bin? {
        if pallet(rack: rack, levelId: levelId) != nil { return nil }
        var cell = (slot: slot ?? 0, stack: stack ?? 0)
        if slot == nil || stack == nil || bins.contains(where: { $0.rackId == rack && $0.levelId == levelId && $0.slot == cell.slot && $0.stack == cell.stack }) {
            guard let f = freeCell(rack: rack, levelId: levelId) else { return nil }
            cell = f
        }
        let b = Bin(id: UUID().uuidString, rackId: rack, levelId: levelId, slot: cell.slot, stack: cell.stack, name: name ?? (kind == "carton" ? "Carton" : "Bac") + " \(cell.slot + 1)" + (cell.stack > 0 ? "·\(cell.stack + 1)" : ""), kind: kind)
        bins = BinMove.settle(bins + [b], rack: rack, levelId: levelId); binRacks.insert(rack)
        return b
    }

    /// Déplace un bac (voir BinMove). Les articles des bacs qui changent d'étagère suivent.
    func moveBin(_ id: String, levelId: String, slot: Int, stack: Int) {
        let before = Dictionary(bins.map { ($0.id, $0.levelId) }, uniquingKeysWith: { a, _ in a })
        let new = BinMove.move(bins, id: id, levelId: levelId, slot: slot, stack: stack)
        guard new != bins else { return }
        bins = new
        for b in new where before[b.id] != b.levelId { relocateItems(ofBin: b.id) }
    }

    /// Dépose un bac sur une étagère (première case libre).
    @discardableResult
    func moveBinToLevel(_ id: String, levelId: String) -> Bool {
        if let b = bin(id), b.isPallet {
            guard b.levelId != levelId, zone(b.rackId)?.zone.isUsable(levelId) == true else { return b.levelId == levelId }
            moveBin(id, levelId: levelId, slot: pallets(rack: b.rackId, levelId: levelId).count, stack: 0)
            return bin(id)?.levelId == levelId
        }
        guard let b = bin(id), let f = freeCell(rack: b.rackId, levelId: levelId) else { return false }
        moveBin(id, levelId: levelId, slot: f.slot, stack: f.stack); return bin(id)?.levelId == levelId
    }

    // MARK: Cartons, palettes et étagères démontables
    func pallets(rack: String, levelId: String) -> [Bin] { bins.filter { $0.rackId == rack && $0.levelId == levelId && $0.isPallet }.sorted { $0.slot < $1.slot } }
    func pallet(rack: String, levelId: String) -> Bin? { pallets(rack: rack, levelId: levelId).first }

    func setKind(_ id: String, _ kind: String?) {
        guard let i = bins.firstIndex(where: { $0.id == id }), !bins[i].isPallet, kind != "pallet" else { return }
        if let r = bins[i].name.range(of: #"^(Bac|Carton)(?= \d)"#, options: .regularExpression) { bins[i].name.replaceSubrange(r, with: kind == "carton" ? "Carton" : "Bac") }
        bins[i].kind = kind
    }

    /// Articles présents sur un niveau, dans un bac ou non.
    func entries(rack: String, levelId: String) -> [BinEntry] {
        let ids = Set(bins.filter { $0.rackId == rack && $0.levelId == levelId }.map { $0.id })
        return Memo.entries(items: items, bank: Array(bank.values)).filter { e in
            if let b = e.binId, bin(b) != nil { return ids.contains(b) }
            guard let m = match(e.loc) else { return false }
            return m.zone.id == rack && m.level?.id == levelId
        }
    }

    /// Démonte ou remet une étagère. Une étagère du haut doit être vide ; en bas, le contenu descend simplement au sol.
    @discardableResult
    func setShelf(rack: String, levelId: String, open: Bool) -> Bool {
        guard let f = zone(rack), f.zone.isRack, let i = f.zone.levels.firstIndex(where: { $0.id == levelId }) else { return false }
        if open, i > 0, !entries(rack: rack, levelId: levelId).isEmpty { return false }
        materializeBins(rack: f.zone)
        checkpoint()
        if open, i > 0 { bins.removeAll { $0.rackId == rack && $0.levelId == levelId } }
        var z = f.zone; z.levels[i].open = open
        updateZone(z, floorId: f.floor.id)
        return true
    }

    /// Pose une palette sur un niveau, à droite de celles déjà là (3 au plus). S'il y avait des bacs, leur contenu passe sur la palette. Au niveau du bas, elle est posée au sol.
    @discardableResult
    func placePallet(rack: String, levelId: String) -> Bin? {
        guard let f = zone(rack), f.zone.isRack, let i = f.zone.levels.firstIndex(where: { $0.id == levelId }) else { return nil }
        let row = pallets(rack: rack, levelId: levelId)
        if row.count >= BinMove.maxPallets { return nil }
        if !row.isEmpty {
            let used = Set(row.map { $0.name }), num = (1...9).first { !used.contains("Palette \($0)") } ?? row.count + 1
            let p = Bin(id: UUID().uuidString, rackId: rack, levelId: levelId, slot: row.count, stack: 0, name: "Palette \(num)", kind: "pallet")
            bins.append(p)
            return p
        }
        materializeBins(rack: f.zone)
        let moved = entries(rack: rack, levelId: levelId)
        if i == 0, !f.zone.levels[0].open { setShelf(rack: rack, levelId: levelId, open: true) }
        let p = Bin(id: UUID().uuidString, rackId: rack, levelId: levelId, slot: 0, stack: 0, name: "Palette 1", kind: "pallet")
        bins = bins.filter { !($0.rackId == rack && $0.levelId == levelId) } + [p]
        for e in moved { assign(e, toBin: p.id) }
        return p
    }

    private func relocateItems(ofBin id: String) {
        guard let b = bin(id) else { return }
        let l = levelLabel(rack: b.rackId, levelId: b.levelId)
        for k in items.indices where items[k].binId == id { items[k].loc = l }
        var m = bank, changed = false
        for (k, e) in bank where e.binId == id { m[k]!.loc = l; changed = true }
        if changed { bank = m }
    }

    func renameBin(_ id: String, _ name: String) {
        if let i = bins.firstIndex(where: { $0.id == id }) { bins[i].name = name }
    }

    func deleteBin(_ id: String) {
        let old = bin(id)
        for k in items.indices where items[k].binId == id { items[k].binId = "" }
        for (k, e) in bank where e.binId == id { bank[k]!.binId = "" }
        bins.removeAll { $0.id == id }
        if let b = old { bins = BinMove.settle(bins, rack: b.rackId, levelId: b.levelId) }
    }

    /// Range un article dans un bac (nil : le sort du bac, il reste sur l'étagère).
    func assign(_ itemId: Int, toBin id: String?) {
        guard let k = items.firstIndex(where: { $0.id == itemId }) else { return }
        items[k].binId = id ?? ""      // vide : sorti du bac à la main, le rangement automatique n'y touche plus
        if let b = bin(id) {
            items[k].loc = levelLabel(rack: b.rackId, levelId: b.levelId)
            remember(code: items[k].code, designation: items[k].designation, loc: items[k].loc, binId: id)
        } else if bank[Memo.key(items[k].code)] != nil { bank[Memo.key(items[k].code)]!.binId = "" }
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
        updateRacks()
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
