import Foundation
import Security
import SwiftUI

// MARK: - Trousseau (le mot de passe / la clé n'est jamais stocké en clair)
enum Keychain {
    static func set(_ value: String, for key: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key, kSecAttrService as String: "com.metifab.odoo"]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(add as CFDictionary, nil)
    }
    static func get(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrAccount as String: key, kSecAttrService as String: "com.metifab.odoo",
                                kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
}

struct OdooError: LocalizedError {
    var message: String
    init(_ m: String) { message = m }
    var errorDescription: String? { message }
}

struct OdooLocation: Identifiable, Hashable {
    var id: Int
    var name: String
    var qty: Double
    var reserved: Double
}

struct OdooProduct {
    var id: Int
    var name: String
    var code: String
    var uomId: Int
    var uomName: String
    var onHand: Double
    var free: Double
    var forecast: Double
    var locations: [OdooLocation]
}

struct OdooMO: Identifiable, Hashable {
    var id: Int
    var name: String
    var finished: String
    var state: String
    var moveId: Int
    var demand: Double
    var consumed: Double
}

struct OdooLogEntry: Codable, Identifiable {
    var id = UUID()
    var date = Date()
    var text: String
    var ok: Bool
}

/// Client Odoo par API externe JSON-RPC (/jsonrpc) — authentification par mot de passe du compte (une clé API reste acceptée à la même place).
@MainActor
final class Odoo: ObservableObject {
    private let d = UserDefaults.standard
    @Published var enabled: Bool { didSet { d.set(enabled, forKey: "odoo.enabled") } }
    @Published var url: String { didSet { d.set(url, forKey: "odoo.url"); uid = nil } }
    @Published var db: String { didSet { d.set(db, forKey: "odoo.db"); uid = nil } }
    @Published var login: String { didSet { d.set(login, forKey: "odoo.login"); uid = nil } }
    @Published var password: String { didSet { Keychain.set(password, for: "password"); uid = nil } }
    @Published var databases: [String] = []
    @Published var loadingDatabases = false
    @Published var busy = false
    @Published var status = ""
    @Published var serverVersion = ""
    @Published var lastSync: Date?
    @Published var log: [OdooLogEntry] = []

    private var uid: Int?
    private var consumedField: String?
    private var hasPicked = false

    init() {
        enabled = d.bool(forKey: "odoo.enabled")
        url = d.string(forKey: "odoo.url") ?? ""
        db = d.string(forKey: "odoo.db") ?? ""
        login = d.string(forKey: "odoo.login") ?? ""
        password = Keychain.get("password") ?? Keychain.get("apikey") ?? ""
        lastSync = d.object(forKey: "odoo.lastSync") as? Date
        if let data = d.data(forKey: "odoo.log"), let l = try? JSONDecoder().decode([OdooLogEntry].self, from: data) { log = l }
    }

    var isConfigured: Bool { enabled && !url.trimmingCharacters(in: .whitespaces).isEmpty && !db.isEmpty && !login.isEmpty && !password.isEmpty }

    private func addLog(_ text: String, ok: Bool) {
        log.insert(OdooLogEntry(text: text, ok: ok), at: 0)
        if log.count > 40 { log.removeLast(log.count - 40) }
        if let data = try? JSONEncoder().encode(log) { d.set(data, forKey: "odoo.log") }
    }

    // MARK: Transport
    /// Adresse normalisée. Sans préfixe : « http:// » pour une adresse du réseau local (IP, nom .local/.lan, port), sinon « https:// ».
    private func baseURL() throws -> String {
        var s = url.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.isEmpty { throw OdooError("Adresse du serveur non renseignée.") }
        if !s.lowercased().hasPrefix("http") {
            let host = s.split(separator: "/").first.map(String.init) ?? s
            let name = host.split(separator: ":").first.map(String.init) ?? host
            let isIP = name.split(separator: ".").count == 4 && name.split(separator: ".").allSatisfy { Int($0) != nil }
            let local = isIP || host.contains(":") || name.hasSuffix(".local") || name.hasSuffix(".lan") || !name.contains(".")
            s = (local ? "http://" : "https://") + s
        }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    private func endpoint() throws -> URL {
        guard let u = URL(string: try baseURL() + "/jsonrpc") else { throw OdooError("Adresse du serveur invalide.") }
        return u
    }

    /// Liste les bases de données du serveur (si le serveur n'a pas masqué cette liste).
    func loadDatabases() async {
        loadingDatabases = true; defer { loadingDatabases = false }
        do {
            var list: [String] = []
            if let r = try? await rpc(service: "db", method: "list", args: []) as? [String] { list = r }
            if list.isEmpty {
                var req = URLRequest(url: URL(string: try baseURL() + "/web/database/list")!)
                req.httpMethod = "POST"; req.timeoutInterval = 15
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "method": "call", "params": [String: Any]()])
                let (data, _) = try await URLSession.shared.data(for: req)
                if let o = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let r = o["result"] as? [String] { list = r }
            }
            databases = list.sorted()
            if list.isEmpty { status = "Le serveur ne publie pas la liste des bases : saisissez son nom." }
            else {
                status = "\(list.count) base(s) trouvée(s)."
                if db.isEmpty || !list.contains(db), list.count == 1 { db = list[0] }
            }
        } catch {
            databases = []
            status = "Serveur injoignable : \(error.localizedDescription)"
        }
    }

    private func rpc(service: String, method: String, args: [Any]) async throws -> Any {
        var req = URLRequest(url: try endpoint())
        req.httpMethod = "POST"
        req.timeoutInterval = 25
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = ["jsonrpc": "2.0", "method": "call", "id": Int.random(in: 1...999_999),
                                   "params": ["service": service, "method": method, "args": args]]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data, resp: URLResponse
        do { (data, resp) = try await URLSession.shared.data(for: req) }
        catch { throw OdooError("Connexion impossible : \(error.localizedDescription)") }
        if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { throw OdooError("Réponse HTTP \(h.statusCode) — vérifiez l'URL du serveur.") }
        guard let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw OdooError("Réponse illisible : ce n'est pas un serveur Odoo ?") }
        if let err = obj["error"] as? [String: Any] {
            let dd = err["data"] as? [String: Any]
            let msg = (dd?["message"] as? String) ?? (err["message"] as? String) ?? "Erreur Odoo"
            throw OdooError(msg)
        }
        return obj["result"] ?? NSNull()
    }

    private func ensureUID() async throws -> Int {
        if let u = uid { return u }
        let r = try await rpc(service: "common", method: "authenticate", args: [db, login, password, [String: Any]()])
        if let n = r as? Int, n > 0 { uid = n; return n }
        throw OdooError("Connexion refusée : vérifiez la base, l'e-mail et le mot de passe. (Si la double authentification est active sur ce compte, saisissez une clé API à la place du mot de passe.)")
    }

    private func call(_ model: String, _ method: String, _ args: [Any], _ kw: [String: Any] = [:]) async throws -> Any {
        let u = try await ensureUID()
        return try await rpc(service: "object", method: "execute_kw", args: [db, u, password, model, method, args, kw])
    }

    // MARK: Utilitaires de lecture
    private func t(_ field: String, _ op: String, _ value: Any) -> [Any] { [field, op, value] }
    private func num(_ a: Any?) -> Double { (a as? NSNumber)?.doubleValue ?? 0 }
    private func m2o(_ a: Any?) -> (Int, String)? {
        guard let arr = a as? [Any], arr.count == 2, let i = (arr[0] as? NSNumber)?.intValue else { return nil }
        return (i, (arr[1] as? String) ?? "")
    }

    // MARK: Connexion
    func testConnection() async {
        busy = true; defer { busy = false }
        do {
            let v = try await rpc(service: "common", method: "version", args: [])
            serverVersion = ((v as? [String: Any])?["server_version"] as? String) ?? "?"
            uid = nil
            let u = try await ensureUID()
            status = "Connecté — Odoo \(serverVersion), utilisateur #\(u)"
            addLog("Connexion réussie (Odoo \(serverVersion))", ok: true)
        } catch {
            status = error.localizedDescription
            addLog("Connexion échouée : \(error.localizedDescription)", ok: false)
        }
    }

    // MARK: Produits et stock
    func product(code: String) async throws -> OdooProduct? {
        let fields = ["id", "name", "default_code", "uom_id", "qty_available", "free_qty", "virtual_available"]
        var res = try await call("product.product", "search_read", [[t("default_code", "=", code)]], ["fields": fields, "limit": 1]) as? [[String: Any]] ?? []
        if res.isEmpty { res = try await call("product.product", "search_read", [[t("barcode", "=", code)]], ["fields": fields, "limit": 1]) as? [[String: Any]] ?? [] }
        guard let p = res.first, let pid = (p["id"] as? NSNumber)?.intValue else { return nil }
        let quants = try await call("stock.quant", "search_read",
                                    [[t("product_id", "=", pid), t("location_id.usage", "=", "internal")]],
                                    ["fields": ["location_id", "quantity", "reserved_quantity"]]) as? [[String: Any]] ?? []
        var merged: [Int: OdooLocation] = [:]
        for q in quants {
            guard let (lid, lname) = m2o(q["location_id"]) else { continue }
            var l = merged[lid] ?? OdooLocation(id: lid, name: lname, qty: 0, reserved: 0)
            l.qty += num(q["quantity"]); l.reserved += num(q["reserved_quantity"])
            merged[lid] = l
        }
        let uom = m2o(p["uom_id"])
        return OdooProduct(id: pid, name: (p["name"] as? String) ?? "", code: (p["default_code"] as? String) ?? code,
                           uomId: uom?.0 ?? 0, uomName: uom?.1 ?? "", onHand: num(p["qty_available"]), free: num(p["free_qty"]),
                           forecast: num(p["virtual_available"]), locations: merged.values.sorted { $0.qty > $1.qty })
    }

    /// Synchronise le stock réel de toutes les pièces possédant un code (référence interne Odoo).
    func syncAll(store: Store) async {
        busy = true; defer { busy = false }
        do {
            let withCode = store.items.filter { !$0.code.trimmingCharacters(in: .whitespaces).isEmpty }
            guard !withCode.isEmpty else { status = "Aucune pièce avec un code à synchroniser."; return }
            let codes = Array(Set(withCode.map { $0.code.trimmingCharacters(in: .whitespaces) }))
            var map: [String: (Int, Double)] = [:]
            for chunk in stride(from: 0, to: codes.count, by: 150).map({ Array(codes[$0..<min($0 + 150, codes.count)]) }) {
                let rows = try await call("product.product", "search_read", [[t("default_code", "in", chunk)]],
                                          ["fields": ["id", "default_code", "qty_available"]]) as? [[String: Any]] ?? []
                for r in rows {
                    if let c = r["default_code"] as? String, let id = (r["id"] as? NSNumber)?.intValue { map[c] = (id, num(r["qty_available"])) }
                }
            }
            var updates: [Int: (productId: Int, qty: Double)] = [:]
            var missing = Set<Int>()
            for it in withCode {
                if let m = map[it.code.trimmingCharacters(in: .whitespaces)] { updates[it.id] = (m.0, m.1) } else { missing.insert(it.id) }
            }
            store.applyOdoo(updates, clearMissing: missing)
            lastSync = Date(); d.set(lastSync, forKey: "odoo.lastSync")
            status = "\(updates.count) pièce(s) synchronisée(s), \(missing.count) introuvable(s) dans Odoo."
            addLog(status, ok: true)
        } catch {
            status = error.localizedDescription
            addLog("Synchronisation échouée : \(error.localizedDescription)", ok: false)
        }
    }

    // MARK: Consommation
    /// Sortie de stock directe (mise au rebut / consommation) via stock.scrap.
    func scrap(product p: OdooProduct, qty: Double, locationId: Int, note: String) async throws {
        let vals: [String: Any] = ["product_id": p.id, "scrap_qty": qty, "product_uom_id": p.uomId, "location_id": locationId, "origin": note]
        let created = try await call("stock.scrap", "create", [[vals]])
        let sid: Int
        if let n = created as? Int { sid = n } else if let arr = created as? [Int], let f = arr.first { sid = f } else { throw OdooError("Création de la sortie de stock impossible.") }
        let r = try await call("stock.scrap", "action_validate", [[sid]])
        if r is [String: Any] { throw OdooError("Stock insuffisant à cet emplacement dans Odoo.") }
        addLog("Sortie de \(fmt(qty)) × \(p.code) (\(note))", ok: true)
    }

    private func detectMoveFields() async throws {
        if consumedField != nil { return }
        let f = try await call("stock.move", "fields_get", [["quantity_done", "quantity", "picked"]], ["attributes": ["type"]]) as? [String: Any] ?? [:]
        consumedField = f["quantity_done"] != nil ? "quantity_done" : "quantity"
        hasPicked = f["picked"] != nil
    }

    /// Ordres de fabrication en cours consommant ce produit.
    func openMOs(productId: Int) async throws -> [OdooMO] {
        try await detectMoveFields()
        let cf = consumedField ?? "quantity"
        let mos = try await call("mrp.production", "search_read",
                                 [[t("state", "in", ["confirmed", "progress", "to_close"]), t("move_raw_ids.product_id", "=", productId)]],
                                 ["fields": ["name", "product_id", "state"], "limit": 25, "order": "date_start desc, id desc"]) as? [[String: Any]] ?? []
        guard !mos.isEmpty else { return [] }
        let ids = mos.compactMap { ($0["id"] as? NSNumber)?.intValue }
        let moves = try await call("stock.move", "search_read",
                                   [[t("raw_material_production_id", "in", ids), t("product_id", "=", productId)]],
                                   ["fields": ["raw_material_production_id", "product_uom_qty", cf]]) as? [[String: Any]] ?? []
        var out: [OdooMO] = []
        for mv in moves {
            guard let (moId, _) = m2o(mv["raw_material_production_id"]), let mid = (mv["id"] as? NSNumber)?.intValue,
                  let mo = mos.first(where: { ($0["id"] as? NSNumber)?.intValue == moId }) else { continue }
            out.append(OdooMO(id: moId, name: (mo["name"] as? String) ?? "OF", finished: m2o(mo["product_id"])?.1 ?? "",
                              state: (mo["state"] as? String) ?? "", moveId: mid, demand: num(mv["product_uom_qty"]), consumed: num(mv[cf])))
        }
        return out
    }

    /// Impute une consommation de composant sur un ordre de fabrication.
    func consumeOnMO(_ mo: OdooMO, qty: Double, code: String) async throws {
        try await detectMoveFields()
        let cf = consumedField ?? "quantity"
        var vals: [String: Any] = [cf: mo.consumed + qty]
        if hasPicked { vals["picked"] = true }
        _ = try await call("stock.move", "write", [[mo.moveId], vals])
        addLog("Consommation de \(fmt(qty)) × \(code) sur \(mo.name)", ok: true)
    }

    /// Ajuste l'inventaire d'un emplacement à la quantité comptée.
    func setInventory(product p: OdooProduct, locationId: Int, counted: Double) async throws {
        let quants = try await call("stock.quant", "search_read", [[t("product_id", "=", p.id), t("location_id", "=", locationId)]],
                                    ["fields": ["id"], "limit": 1]) as? [[String: Any]] ?? []
        let qid: Int
        if let f = quants.first, let n = (f["id"] as? NSNumber)?.intValue {
            let wvals: [String: Any] = ["inventory_quantity": counted]
            _ = try await call("stock.quant", "write", [[n], wvals])
            qid = n
        } else {
            let qvals: [String: Any] = ["product_id": p.id, "location_id": locationId, "inventory_quantity": counted]
            let created = try await call("stock.quant", "create", [[qvals]], ["context": ["inventory_mode": true] as [String: Any]])
            if let n = created as? Int { qid = n } else if let arr = created as? [Int], let f = arr.first { qid = f } else { throw OdooError("Création de la ligne d'inventaire impossible.") }
        }
        _ = try await call("stock.quant", "action_apply_inventory", [[qid]])
        addLog("Inventaire \(p.code) : \(fmt(counted)) compté", ok: true)
    }

    func fmt(_ v: Double) -> String { String(format: "%g", (v * 100).rounded() / 100) }

    func noteFailure(_ e: Error, action: String) { addLog("\(action) : \(e.localizedDescription)", ok: false) }
}
