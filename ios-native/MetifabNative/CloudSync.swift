import SwiftUI
import CryptoKit

/// Synchronisation chiffrée du plan avec l'éditeur web, depuis n'importe quel PC.
/// Le serveur ne reçoit que des données chiffrées ; la phrase de chiffrement ne quitte jamais l'appareil.
@MainActor
final class CloudSync: ObservableObject {
    // Adresse et clé « publiables » : elles ne donnent accès à aucune donnée sans compte (règles d'accès côté serveur).
    private static let base = "https://uruwrncnabinakdchgwt.supabase.co"
    private static let apiKey = "sb_publishable_eUPuTAIjG7ktyreqXbjuMw_jeMmB1hv"

    @Published private(set) var email = UserDefaults.standard.string(forKey: "cloud.email") ?? ""
    @Published private(set) var signedIn = Keychain.get("cloud.refresh") != nil
    @Published private(set) var unlocked = Keychain.get("cloud.key") != nil
    @Published private(set) var status = ""
    @Published private(set) var busy = false
    @Published private(set) var lastSync: Date?
    /// Le plan a changé des deux côtés : l'utilisateur doit choisir.
    @Published private(set) var conflict = false
    @Published var error: String?

    private var token = "", userId = "", expires = Date.distantPast
    private var syncing = false

    private var lastRev: Int {
        get { UserDefaults.standard.integer(forKey: "cloud.rev") }
        set { UserDefaults.standard.set(newValue, forKey: "cloud.rev") }
    }
    private var lastHash: String {
        get { UserDefaults.standard.string(forKey: "cloud.hash") ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: "cloud.hash") }
    }
    private var key: SymmetricKey? { Keychain.get("cloud.key").flatMap { Data(base64Encoded: $0) }.map { SymmetricKey(data: $0) } }

    private struct Row: Decodable { let rev: Int; let salt: String; let iv: String; let data: String }
    private struct Problem: LocalizedError { let errorDescription: String? ; init(_ s: String) { errorDescription = s } }

    // MARK: Réseau
    private func request(_ method: String, _ path: String, body: [String: Any]? = nil, auth: Bool) async throws -> (Int, Data) {
        var r = URLRequest(url: URL(string: Self.base + path)!, timeoutInterval: 20)
        r.httpMethod = method
        r.setValue(Self.apiKey, forHTTPHeaderField: "apikey")
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.setValue("return=representation", forHTTPHeaderField: "Prefer")
        if auth { r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let b = body { r.httpBody = try JSONSerialization.data(withJSONObject: b) }
        let (d, resp) = try await URLSession.shared.data(for: r)
        return ((resp as? HTTPURLResponse)?.statusCode ?? 0, d)
    }

    private func session(_ d: Data) -> Bool {
        guard let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any],
              let a = j["access_token"] as? String, let r = j["refresh_token"] as? String,
              let u = (j["user"] as? [String: Any])?["id"] as? String else { return false }
        token = a; userId = u; expires = Date().addingTimeInterval((j["expires_in"] as? Double ?? 3600) - 60)
        Keychain.set(r, for: "cloud.refresh")
        return true
    }

    private func ensureToken() async throws {
        if !token.isEmpty && Date() < expires { return }
        guard let r = Keychain.get("cloud.refresh") else { throw Problem("Connectez-vous.") }
        let (code, d) = try await request("POST", "/auth/v1/token?grant_type=refresh_token", body: ["refresh_token": r], auth: false)
        if code == 200 && session(d) { return }
        if code == 400 || code == 401 { signOut(); throw Problem("Session expirée : reconnectez-vous.") }
        throw Problem("Serveur indisponible (\(code)).")
    }

    // MARK: Compte
    func signIn(email: String, password: String, create: Bool) async {
        busy = true; defer { busy = false }
        error = nil
        let mail = email.trimmingCharacters(in: .whitespaces).lowercased()
        do {
            let (code, d) = try await request("POST", create ? "/auth/v1/signup" : "/auth/v1/token?grant_type=password",
                                              body: ["email": mail, "password": password], auth: false)
            if (200..<300).contains(code) && session(d) {
                self.email = mail; UserDefaults.standard.set(mail, forKey: "cloud.email"); signedIn = true
            } else if (200..<300).contains(code) {
                status = "Compte créé. Ouvrez l'e-mail de confirmation, puis touchez « Se connecter »."
            } else {
                let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
                error = (j?["msg"] ?? j?["error_description"] ?? j?["message"]) as? String ?? "Refusé (\(code))."
            }
        } catch { self.error = error.localizedDescription }
    }

    func signOut() {
        Keychain.set("", for: "cloud.refresh"); Keychain.set("", for: "cloud.key")
        token = ""; expires = .distantPast; lastRev = 0; lastHash = ""
        signedIn = false; unlocked = false; conflict = false; status = ""; lastSync = nil
    }

    private func fetch() async throws -> Row? {
        try await ensureToken()
        let (code, d) = try await request("GET", "/rest/v1/plans?select=rev,salt,iv,data", auth: true)
        guard code == 200 else { throw Problem("Lecture impossible (\(code)).") }
        return try JSONDecoder().decode([Row].self, from: d).first
    }

    /// Vrai si un plan chiffré existe déjà en ligne (la phrase doit alors être la même).
    func hasOnlinePlan() async -> Bool? {
        do { return try await fetch() != nil } catch { self.error = error.localizedDescription; return nil }
    }

    func unlock(passphrase: String, store: Store) async {
        busy = true; defer { busy = false }
        error = nil
        do {
            let row = try await fetch()
            let salt = row.flatMap { Data(base64Encoded: $0.salt) } ?? CloudCrypto.random(16)
            guard let k = await Task.detached(operation: { CloudCrypto.key(passphrase: passphrase, salt: salt) }).value else { throw Problem("Chiffrement impossible.") }
            if let r = row {
                guard CloudCrypto.open(iv: r.iv, data: r.data, key: k) != nil else { throw Problem("Phrase de chiffrement incorrecte.") }
            }
            Keychain.set(k.withUnsafeBytes { Data($0) }.base64EncodedString(), for: "cloud.key")
            UserDefaults.standard.set(salt.base64EncodedString(), forKey: "cloud.salt")
            lastRev = 0; lastHash = ""; unlocked = true
        } catch { self.error = error.localizedDescription; return }
        await sync(store)
    }

    // MARK: Synchronisation
    private func payload(_ store: Store) throws -> (data: Data, hash: String) {
        var f = store.snapshot()
        f.activeFloorId = nil
        let e = JSONEncoder(); e.outputFormatting = .sortedKeys
        let plan = try e.encode(f)
        let cm = UserDefaults.standard.object(forKey: "unitCm") as? Double ?? 10
        let o: [String: Any] = ["unitCm": cm, "data": try JSONSerialization.jsonObject(with: plan)]
        let d = try JSONSerialization.data(withJSONObject: o, options: .sortedKeys)
        return (d, SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined())
    }

    func sync(_ store: Store) async {
        guard signedIn, unlocked, !syncing, !conflict else { return }
        syncing = true; defer { syncing = false }
        do {
            let row = try await fetch()
            let local = try payload(store)
            if let r = row {
                let remoteChanged = r.rev != lastRev, localChanged = local.hash != lastHash
                if remoteChanged && localChanged { conflict = true; status = "Le plan a changé des deux côtés."; return }
                if remoteChanged { try pull(r, store) } else if localChanged { try await push(local, over: r.rev) }
            } else {
                try await push(local, over: 0)
            }
            lastSync = Date(); status = "À jour"; error = nil
        } catch { status = "Non synchronisé"; self.error = error.localizedDescription }
    }

    private func push(_ local: (data: Data, hash: String), over rev: Int) async throws {
        guard let k = key, let salt = UserDefaults.standard.string(forKey: "cloud.salt") else { throw Problem("Saisissez la phrase de chiffrement.") }
        let box = try CloudCrypto.seal(local.data, key: k)
        var body: [String: Any] = ["rev": rev + 1, "iv": box.iv, "data": box.data]
        let code: Int, d: Data
        if rev == 0 {
            body["salt"] = salt
            (code, d) = try await request("POST", "/rest/v1/plans", body: body, auth: true)
        } else {
            (code, d) = try await request("PATCH", "/rest/v1/plans?user_id=eq.\(userId)&rev=eq.\(rev)", body: body, auth: true)
        }
        // Une liste vide : quelqu'un a enregistré entre-temps, on reprendra au prochain passage.
        guard (200..<300).contains(code), (try? JSONSerialization.jsonObject(with: d) as? [Any])?.isEmpty == false else {
            throw Problem("Envoi refusé, nouvel essai dans un instant.")
        }
        lastRev = rev + 1; lastHash = local.hash
    }

    private func pull(_ r: Row, _ store: Store) throws {
        guard let k = key, let plain = CloudCrypto.open(iv: r.iv, data: r.data, key: k) else {
            throw Problem("Plan en ligne illisible avec cette phrase. Déconnectez puis reconnectez le compte.")
        }
        // Rien n'est remplacé si le contenu est incomplet ou mal lu.
        guard let o = (try? JSONSerialization.jsonObject(with: plain)) as? [String: Any], let raw = o["data"] as? [String: Any],
              let body = try? JSONSerialization.data(withJSONObject: raw),
              let f = try? JSONDecoder().decode(StoreFile.self, from: body), !f.floors.isEmpty,
              f.floors.count == (raw["floors"] as? [Any])?.count,
              (raw["items"] as? [Any])?.count == f.items.count,
              ((raw["bins"] as? [Any])?.count ?? 0) == f.bins.count else { throw Problem("Plan en ligne illisible, rien n'a été modifié.") }
        let backup = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("avant-cloud.json")
        try JSONEncoder().encode(store.snapshot()).write(to: backup, options: .atomic)
        store.applyRemote(f)
        lastRev = r.rev; lastHash = try payload(store).hash
    }

    /// Règle un conflit : garder le plan de l'iPhone (envoyé) ou celui en ligne (reçu).
    func resolve(keepPhone: Bool, store: Store) async {
        busy = true; defer { busy = false }
        do {
            guard let r = try await fetch() else { conflict = false; return }
            if keepPhone { try await push(try payload(store), over: r.rev) } else { try pull(r, store) }
            conflict = false; lastSync = Date(); status = "À jour"; error = nil
        } catch { self.error = error.localizedDescription }
    }
}

struct CloudView: View {
    @EnvironmentObject var cloud: CloudSync
    @EnvironmentObject var store: Store
    @State private var email = ""
    @State private var password = ""
    @State private var phrase = ""
    @State private var again = ""
    @State private var exists: Bool?

    var body: some View {
        Form {
            if !cloud.signedIn {
                Section {
                    TextField("Adresse e-mail", text: $email).keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("Mot de passe (8 caractères minimum)", text: $password)
                    // Seuls les boutons attendent une saisie complète : désactiver la section bloquait le clavier.
                    Button("Se connecter") { Task { await cloud.signIn(email: email, password: password, create: false) } }
                        .disabled(cloud.busy || email.isEmpty || password.count < 8)
                    Button("Créer le compte") { Task { await cloud.signIn(email: email, password: password, create: true) } }
                        .disabled(cloud.busy || email.isEmpty || password.count < 8)
                } footer: { Text("Un compte pour vous seul. Utilisez l'adresse de votre compte Supabase pour recevoir l'e-mail de confirmation.") }
            } else if !cloud.unlocked {
                Section {
                    SecureField("Phrase de chiffrement (12 caractères minimum)", text: $phrase)
                    if exists == false { SecureField("Confirmez la phrase", text: $again) }
                    Button("Activer la synchronisation") { Task { await cloud.unlock(passphrase: phrase, store: store) } }
                        .disabled(cloud.busy || exists == nil || phrase.count < 12 || (exists == false && phrase != again))
                } footer: { Text("Différente du mot de passe. Elle chiffre le plan et n'est envoyée nulle part : si vous l'oubliez, personne ne peut la retrouver (le plan reste sur cet iPhone).") }
                .task { exists = await cloud.hasOnlinePlan() }
            } else {
                Section {
                    LabeledContent("Compte", value: cloud.email)
                    LabeledContent("État", value: cloud.status.isEmpty ? "En attente" : cloud.status)
                    if let d = cloud.lastSync { LabeledContent("Dernière synchro", value: d.formatted(date: .omitted, time: .standard)) }
                    Button("Synchroniser maintenant") { Task { await cloud.sync(store) } }.disabled(cloud.conflict)
                } footer: { Text("Sur le PC, ouvrez le fichier de l'éditeur Metifab, touchez « En ligne » et saisissez les mêmes identifiants. La synchronisation se fait tant que l'app est ouverte.") }
                if cloud.conflict {
                    Section("Modifié des deux côtés") {
                        Button("Garder le plan de l'iPhone") { Task { await cloud.resolve(keepPhone: true, store: store) } }
                        Button("Prendre le plan en ligne") { Task { await cloud.resolve(keepPhone: false, store: store) } }
                    }.disabled(cloud.busy)
                }
            }
            if cloud.signedIn { Section { Button("Déconnecter cet iPhone", role: .destructive) { cloud.signOut() } } }
            if !cloud.status.isEmpty && !cloud.signedIn { Section { Text(cloud.status) } }
            if let e = cloud.error { Section { Label(e, systemImage: "exclamationmark.triangle").foregroundStyle(.orange) } }
        }
        .premiumList().background(AppBackground())
        .navigationTitle("Synchronisation en ligne").navigationBarTitleDisplayMode(.inline)
    }
}
