import SwiftUI
import UIKit

/// Édition du plan depuis un PC : l'iPhone sert l'éditeur web et échange le plan en direct sur le réseau local.
final class PCLink: ObservableObject {
    @Published private(set) var running = false
    @Published private(set) var port: UInt16 = 0
    @Published private(set) var addresses: [(name: String, ip: String)] = []
    @Published private(set) var code = PCLink.newCode()
    @Published private(set) var lastSeen: Date?
    @Published private(set) var lastChange: Date?
    @Published private(set) var backupDate: Date?
    @Published var error: String?

    private weak var store: Store?
    private var server: LinkHTTP?
    private var wanted = false, backedUp = false, wrong = 0
    private let boot = String(UUID().uuidString.prefix(8))

    private static func newCode() -> String { String(format: "%06d", Int.random(in: 0...999_999)) }
    private var backupURL: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("avant-pc.json") }

    init() { backupDate = (try? FileManager.default.attributesOfItem(atPath: backupURL.path))?[.modificationDate] as? Date }

    func start(_ store: Store) {
        self.store = store; wanted = true; backedUp = false; open()
    }
    func stop() {
        wanted = false; close(); code = PCLink.newCode(); lastSeen = nil
    }
    /// iOS suspend l'app en arrière-plan : on ferme proprement et on rouvre au retour.
    func scene(active: Bool) { if active { if wanted && !running { open() } } else if running { close() } }

    private func open() {
        let s = LinkHTTP { [weak self] r in self?.answer(r) ?? LinkResponse(status: 404) }
        server = s
        s.start(ports: [8080, 8081, 8090, 9080]) { [weak self] p in
            guard let self = self, self.server === s else { return }
            guard let p = p else { self.error = "Impossible d'ouvrir la connexion. Fermez l'app puis réessayez."; self.wanted = false; self.close(); return }
            self.port = p; self.running = true; self.refreshAddresses()
            UIApplication.shared.isIdleTimerDisabled = true
        }
    }
    private func close() {
        server?.stop(); server = nil; running = false
        UIApplication.shared.isIdleTimerDisabled = false
    }
    func refreshAddresses() {
        let a = LinkHTTP.addresses()
        if a.map({ $0.ip }) != addresses.map({ $0.ip }) { addresses = a }
    }

    private func rev(_ s: Store) -> String { "\(boot)-\(s.contentRev)" }

    private func answer(_ r: LinkRequest) -> LinkResponse {
        guard let store = store else { return LinkResponse(status: 404) }
        if r.method == "GET" && (r.path == "/" || r.path == "/index.html") { return page() }
        guard r.path.hasPrefix("/api/") else { return LinkResponse(status: 404) }
        guard r.headers["x-metifab-code"] == code else {
            if r.headers["x-metifab-code"] != nil { wrong += 1; if wrong >= 8 { wrong = 0; code = PCLink.newCode() } }
            return .json(["error": "Code incorrect."], status: 401)
        }
        wrong = 0; lastSeen = Date()
        switch (r.method, r.path) {
        case ("GET", "/api/rev"): return .json(["rev": rev(store)])
        case ("GET", "/api/plan"): return plan(store)
        case ("POST", "/api/plan"): return receive(r, store)
        default: return LinkResponse(status: 404)
        }
    }

    private func page() -> LinkResponse {
        guard let u = Bundle.main.url(forResource: "plan-editor", withExtension: "html"), let html = try? String(contentsOf: u, encoding: .utf8) else {
            return .json(["error": "Éditeur absent de l'app."], status: 404)
        }
        let out = html.replacingOccurrences(of: "<head>", with: "<head><script>window.METIFAB_LINK=true</script>")
        return LinkResponse(type: "text/html; charset=utf-8", body: Data(out.utf8))
    }

    private func plan(_ store: Store) -> LinkResponse {
        guard let d = try? JSONEncoder().encode(store.snapshot()), let o = try? JSONSerialization.jsonObject(with: d) else { return .json(["error": "Lecture impossible."], status: 400) }
        let cm = UserDefaults.standard.object(forKey: "unitCm") as? Double ?? 10
        return .json(["rev": rev(store), "unitCm": cm, "data": o])
    }

    private func receive(_ r: LinkRequest, _ store: Store) -> LinkResponse {
        guard r.headers["x-base-rev"] == rev(store) else { return .json(["error": "Le plan a changé sur l'iPhone.", "rev": rev(store)], status: 409) }
        // Rien n'est remplacé si le contenu est incomplet ou mal lu.
        guard let raw = (try? JSONSerialization.jsonObject(with: r.body)) as? [String: Any],
              let f = try? JSONDecoder().decode(StoreFile.self, from: r.body), !f.floors.isEmpty,
              f.floors.count == (raw["floors"] as? [Any])?.count,
              let items = raw["items"] as? [Any], items.count == f.items.count,
              ((raw["bins"] as? [Any])?.count ?? 0) == f.bins.count else { return .json(["error": "Plan illisible, rien n'a été modifié."], status: 400) }
        if !backedUp {
            guard let d = try? JSONEncoder().encode(store.snapshot()), (try? d.write(to: backupURL, options: .atomic)) != nil else { return .json(["error": "Copie de sécurité impossible, rien n'a été modifié."], status: 400) }
            backedUp = true; backupDate = Date()
        }
        store.applyRemote(f)
        lastChange = Date()
        return .json(["rev": rev(store)])
    }

    /// Revient au plan enregistré juste avant la première modification faite sur le PC.
    func restoreBackup(_ store: Store) {
        do { try store.importBackup(from: backupURL); Haptics.success() } catch { self.error = "Copie de sécurité illisible." }
    }
}

struct PCLinkView: View {
    @EnvironmentObject var link: PCLink
    @EnvironmentObject var store: Store
    @State private var confirmRestore = false

    var body: some View {
        Form {
            Section {
                Toggle(isOn: Binding(get: { link.running }, set: { $0 ? link.start(store) : link.stop() })) { Label("Connexion PC", systemImage: "desktopcomputer") }
            } footer: { Text("Le plan, les racks, les bacs et les articles se modifient dans le navigateur du PC et se mettent à jour ici en direct. Gardez l'app ouverte pendant l'édition.") }

            if link.running {
                if link.addresses.isEmpty {
                    Section { Label("Aucun réseau local. Connectez l'iPhone au même Wi-Fi que le PC, ou activez le partage de connexion.", systemImage: "wifi.slash") }
                } else {
                    Section("1. Dans le navigateur du PC, ouvrez") {
                        ForEach(link.addresses, id: \.ip) { a in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: "http://\(a.ip):\(link.port)").font(.title3.weight(.bold).monospaced()).minimumScaleFactor(0.6).lineLimit(1).textSelection(.enabled)
                                Text(a.name == "en0" ? "Wi-Fi" : a.name.hasPrefix("bridge") ? "Partage de connexion (Wi-Fi ou USB)" : "Câble").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Section("2. Saisissez ce code") {
                        Text(verbatim: link.code).font(.system(size: 40, weight: .heavy, design: .monospaced)).tracking(6).frame(maxWidth: .infinity)
                    }
                    Section {
                        TimelineView(.periodic(from: .now, by: 2)) { t in
                            let on = link.lastSeen.map { t.date.timeIntervalSince($0) < 7 } ?? false
                            Label(on ? "PC connecté" : "En attente du PC", systemImage: on ? "checkmark.circle.fill" : "clock").foregroundStyle(on ? Color.green : Color.secondary)
                        }
                        if let d = link.lastChange { LabeledContent("Dernière mise à jour", value: d.formatted(date: .omitted, time: .standard)) }
                    }
                }
            }
            if let d = link.backupDate {
                Section { Button { confirmRestore = true } label: { Label("Revenir au plan d'avant le PC", systemImage: "arrow.uturn.backward") } }
                footer: { Text("Copie faite le \(d.formatted(date: .abbreviated, time: .shortened)), avant la première modification depuis le PC.") }
            }
            Section("Par câble USB") {
                Text("Activez Réglages > Partage de connexion sur l'iPhone, branchez-le au PC, puis ouvrez l'adresse « Partage de connexion » ci-dessus. Sous Windows, l'app « Appareils Apple » ou iTunes peut être nécessaire pour que le PC reconnaisse l'iPhone.").font(.footnote).foregroundStyle(.secondary)
            }
        }
        .premiumList().background(AppBackground())
        .navigationTitle("Éditer depuis un PC").navigationBarTitleDisplayMode(.inline)
        .task { while !Task.isCancelled { if link.running { link.refreshAddresses() }; try? await Task.sleep(nanoseconds: 3_000_000_000) } }
        .alert(link.error ?? "", isPresented: Binding(get: { link.error != nil }, set: { if !$0 { link.error = nil } })) { Button("OK", role: .cancel) {} }
        .alert("Revenir au plan d'avant ?", isPresented: $confirmRestore) {
            Button("Revenir en arrière", role: .destructive) { link.restoreBackup(store) }
            Button("Annuler", role: .cancel) {}
        } message: { Text("Tout ce qui a été modifié depuis cette copie, sur le PC et sur l'iPhone, sera perdu.") }
    }
}
