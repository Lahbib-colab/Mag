import Foundation
import CoreGraphics

// MARK: - Décodage tolérant (la sauvegarde JSON de la PWA mélange nombres et chaînes)
extension KeyedDecodingContainer {
    func flexDouble(_ key: Key) -> Double? {
        if let d = try? decode(Double.self, forKey: key) { return d }
        if let s = try? decode(String.self, forKey: key) { return Double(s.replacingOccurrences(of: ",", with: ".")) }
        return nil
    }
    func flexString(_ key: Key) -> String? {
        if let s = try? decode(String.self, forKey: key) { return s }
        if let d = try? decode(Double.self, forKey: key) { return d == d.rounded() ? String(Int(d)) : String(d) }
        return nil
    }
    func flexBool(_ key: Key) -> Bool? {
        if let b = try? decode(Bool.self, forKey: key) { return b }
        if let i = try? decode(Int.self, forKey: key) { return i != 0 }
        return nil
    }
}

struct Level: Codable, Hashable, Identifiable {
    var id: String
    var label: String
    var open: Bool = false       // étagère démontée : en bas, on pose au sol ; plus haut, la place revient au niveau du dessous

    init(id: String, label: String, open: Bool = false) { self.id = id; self.label = label; self.open = open }

    enum CodingKeys: String, CodingKey { case id, label, open }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id); try c.encode(label, forKey: .label)
        if open { try c.encode(true, forKey: .open) }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexString(.id) ?? "?"
        label = c.flexString(.label) ?? id
        open = c.flexBool(.open) ?? false
    }
}

struct Zone: Codable, Identifiable, Hashable {
    var id: String
    var label: String
    var type: String
    var x: Double
    var y: Double
    var w: Double
    var h: Double
    var rot: Double
    var levels: [Level]
    var height3d: Double?
    var connectsToFloorId: String?
    var isPerimeter: Bool
    var locked: Bool = false
    var flipH: Bool = false      // porte : charnière du côté opposé
    var flipV: Bool = false      // porte : sens d'ouverture inversé

    var center: CGPoint { CGPoint(x: x + w / 2, y: y + h / 2) }
    var isRack: Bool { type == "rack" }
    /// Éléments qui reçoivent des articles et ont leurs propres emplacements : racks, armoires ouvertes, chariots, palettes.
    static let storageLevels: [String: [String]] = ["rack": ["A", "B", "C", "D", "E"], "opencabinet": ["A", "B", "C", "D", "E"], "bincart": ["A", "B", "C"], "cart": ["A"], "pallet": ["A"]]
    var isStorage: Bool { Zone.storageLevels[type] != nil }
    /// Plateau nu (chariot, palette) : on y pose des cartons plutôt que des bacs, sur un seul niveau.
    var isFlatbed: Bool { type == "cart" || type == "pallet" }
    var storageWord: String { ["rack": "Rack", "opencabinet": "Armoire", "bincart": "Chariot", "cart": "Chariot", "pallet": "Palette"][type] ?? "Élément" }
    var storageIcon: String { ["opencabinet": "cabinet", "bincart": "tray.full.fill", "cart": "cart.fill", "pallet": "square.stack.3d.up"][type] ?? "square.stack.3d.up" }
    /// Niveaux où l'on peut poser quelque chose : les étagères présentes et le sol.
    var usableLevels: [Level] { levels.enumerated().filter { $0.offset == 0 || !$0.element.open }.map { $0.element } }
    func isUsable(_ levelId: String) -> Bool { usableLevels.contains { $0.id == levelId } }
    var isConnector: Bool { type == "stairs" || type == "lift" }

    enum CodingKeys: String, CodingKey { case id, label, type, x, y, w, h, rot, levels, height3d, connectsToFloorId, isPerimeter, locked, flipH, flipV }

    init(id: String, label: String? = nil, type: String = "rack", x: Double, y: Double, w: Double, h: Double,
         rot: Double = 0, levels: [Level]? = nil, height3d: Double? = nil, connectsToFloorId: String? = nil, isPerimeter: Bool = false) {
        self.id = id; self.label = label ?? id; self.type = type
        self.x = x; self.y = y; self.w = w; self.h = h; self.rot = rot
        self.levels = levels ?? Zone.defaultLevels(id, type: type)
        self.height3d = height3d; self.connectsToFloorId = connectsToFloorId; self.isPerimeter = isPerimeter
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexString(.id) ?? UUID().uuidString
        label = c.flexString(.label) ?? id
        type = c.flexString(.type) ?? "rack"
        x = c.flexDouble(.x) ?? 0
        y = c.flexDouble(.y) ?? 0
        w = c.flexDouble(.w) ?? 20
        h = c.flexDouble(.h) ?? 20
        rot = c.flexDouble(.rot) ?? 0
        let lv = (try? c.decode([Level].self, forKey: .levels)) ?? []
        levels = lv.isEmpty ? Zone.defaultLevels(id, type: type) : lv
        height3d = c.flexDouble(.height3d)
        connectsToFloorId = c.flexString(.connectsToFloorId)
        isPerimeter = c.flexBool(.isPerimeter) ?? false
        locked = c.flexBool(.locked) ?? false
        flipH = c.flexBool(.flipH) ?? false
        flipV = c.flexBool(.flipV) ?? false
    }

    static func defaultLevels(_ zoneId: String, type: String = "rack") -> [Level] {
        (storageLevels[type] ?? []).map { Level(id: $0, label: zoneId + $0) }
    }
}

struct Floor: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var zones: [Zone]
    var width: Double
    var height: Double
    var entranceZoneId: String?

    init(id: String, name: String, zones: [Zone] = [], width: Double = 410, height: Double = 420, entranceZoneId: String? = nil) {
        self.id = id; self.name = name; self.zones = zones; self.width = width; self.height = height; self.entranceZoneId = entranceZoneId
    }

    enum CodingKeys: String, CodingKey { case id, name, zones, width, height, entranceZoneId }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexString(.id) ?? UUID().uuidString
        name = c.flexString(.name) ?? id
        zones = (try? c.decode([Zone].self, forKey: .zones)) ?? []
        width = c.flexDouble(.width) ?? 410
        height = c.flexDouble(.height) ?? 420
        entranceZoneId = c.flexString(.entranceZoneId)
    }

    /// Même calcul que floorDimensions() de la PWA.
    var dimensions: CGSize {
        var maxX = width, maxY = height
        for z in zones { maxX = max(maxX, z.x + z.w + 14); maxY = max(maxY, z.y + z.h + 14) }
        return CGSize(width: maxX, height: maxY)
    }
}

struct Item: Codable, Identifiable, Hashable {
    var id: Int
    var designation: String
    var code: String
    var loc: String
    var qty: Double
    var done: Bool
    // Liaison Odoo (facultative)
    var odooProductId: Int? = nil
    var odooQty: Double? = nil
    var odooSync: Date? = nil
    /// Bac dans lequel la pièce est rangée (facultatif, inconnu de la PWA).
    var binId: String? = nil

    init(id: Int, designation: String, code: String, loc: String, qty: Double = 1, done: Bool = false) {
        self.id = id; self.designation = designation; self.code = code; self.loc = loc; self.qty = qty; self.done = done
    }

    enum CodingKeys: String, CodingKey { case id, designation, code, loc, qty, done, odooProductId, odooQty, odooSync, binId }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        if let p = c.flexDouble(.odooProductId) { odooProductId = Int(p) }
        odooQty = c.flexDouble(.odooQty)
        odooSync = try? c.decode(Date.self, forKey: .odooSync)
        binId = try? c.decode(String.self, forKey: .binId)
        id = Int(c.flexDouble(.id) ?? Double(Int.random(in: 100000...999999)))
        designation = c.flexString(.designation) ?? ""
        code = c.flexString(.code) ?? ""
        loc = c.flexString(.loc) ?? "—"
        qty = c.flexDouble(.qty) ?? 1
        done = c.flexBool(.done) ?? false
    }

    var hasLocation: Bool { !loc.trimmingCharacters(in: .whitespaces).isEmpty && loc != "—" }
}

/// Emplacement mémorisé (banque de codes de la web app) : code → désignation + emplacement.
struct BankEntry: Codable, Hashable, Identifiable {
    var code: String
    var designation: String
    var loc: String
    /// Bac où le code est rangé, même s'il n'est plus dans la liste.
    var binId: String? = nil
    var id: String { code.lowercased() }

    enum CodingKeys: String, CodingKey { case code, designation, loc, binId }
    init(code: String, designation: String, loc: String, binId: String? = nil) { self.code = code; self.designation = designation; self.loc = loc; self.binId = binId }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        code = (c.flexString(.code) ?? "").trimmingCharacters(in: .whitespaces)
        designation = c.flexString(.designation) ?? ""
        loc = (c.flexString(.loc) ?? "").trimmingCharacters(in: .whitespaces)
        binId = try? c.decode(String.self, forKey: .binId)
    }
}

/// Racine de la sauvegarde (compatible avec le JSON « Sauvegarder » de la PWA Metifab).
struct StoreFile: Codable {
    var items: [Item]
    var floors: [Floor]
    var activeFloorId: String?
    var idCounter: Int
    var bank: [BankEntry] = []
    var bins: [Bin] = []
    var binRacks: [String] = []

    enum CodingKeys: String, CodingKey { case items, floors, activeFloorId, idCounter, mapZones, bank, codeBank, bins, binRacks }

    init(items: [Item], floors: [Floor], activeFloorId: String?, idCounter: Int) {
        self.items = items; self.floors = floors; self.activeFloorId = activeFloorId; self.idCounter = idCounter
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        items = (try? c.decode([Item].self, forKey: .items)) ?? []
        var fl = (try? c.decode([Floor].self, forKey: .floors)) ?? []
        if fl.isEmpty, let old = try? c.decode([Zone].self, forKey: .mapZones), !old.isEmpty {
            fl = [Floor(id: "sous-sol", name: "Sous-sol", zones: old)]
        }
        floors = fl
        activeFloorId = c.flexString(.activeFloorId)
        idCounter = Int(c.flexDouble(.idCounter) ?? Double((items.map { $0.id }.max() ?? 0) + 1))
        var b = (try? c.decode([BankEntry].self, forKey: .bank)) ?? []
        if b.isEmpty {
            if let d = try? c.decode([String: BankEntry].self, forKey: .codeBank) { b = Array(d.values) }
            else if let a = try? c.decode([BankEntry].self, forKey: .codeBank) { b = a }
        }
        bank = b.filter { !$0.code.isEmpty }
        bins = (try? c.decode([Bin].self, forKey: .bins)) ?? []
        binRacks = (try? c.decode([String].self, forKey: .binRacks)) ?? []
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(items, forKey: .items)
        try c.encode(floors, forKey: .floors)
        try c.encode(activeFloorId, forKey: .activeFloorId)
        try c.encode(idCounter, forKey: .idCounter)
        try c.encode(bank, forKey: .bank)
        try c.encode(bins, forKey: .bins)
        try c.encode(binRacks, forKey: .binRacks)
    }
}
