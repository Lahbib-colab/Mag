import SwiftUI

// MARK: - Réglages de la connexion Odoo
struct OdooSettingsView: View {
    @EnvironmentObject var odoo: Odoo
    @EnvironmentObject var store: Store
    @State private var showKey = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                FormCard(title: "Connexion", icon: "link", tint: Color(red: 0.55, green: 0.30, blue: 0.75)) {
                    Toggle("Activer l'intégration Odoo", isOn: $odoo.enabled).tint(Theme.route)
                    FieldRow(label: "Adresse du serveur", text: $odoo.url, placeholder: "192.168.1.20:8080", keyboard: .URL)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("Base de données").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            Spacer()
                            Button { Task { await odoo.loadDatabases() } } label: {
                                HStack(spacing: 5) {
                                    if odoo.loadingDatabases { ProgressView().controlSize(.mini) } else { Image(systemName: "arrow.clockwise") }
                                    Text("Rechercher les bases")
                                }.font(.caption.weight(.semibold))
                            }.disabled(odoo.url.isEmpty || odoo.loadingDatabases)
                        }
                        if odoo.databases.isEmpty {
                            FieldRow(label: "", text: $odoo.db, placeholder: "Nom de la base (ex. Tech)")
                        } else {
                            Menu {
                                ForEach(odoo.databases, id: \.self) { n in Button { odoo.db = n; Haptics.tick() } label: { Label(n, systemImage: odoo.db == n ? "checkmark" : "cylinder") } }
                            } label: {
                                HStack { Text(odoo.db.isEmpty ? "Choisir une base" : odoo.db).foregroundStyle(odoo.db.isEmpty ? .secondary : .primary); Spacer(); Image(systemName: "chevron.up.chevron.down").font(.footnote).foregroundStyle(.secondary) }
                                    .padding(.horizontal, 14).padding(.vertical, 12)
                                    .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                        }
                    }
                    FieldRow(label: "Adresse e-mail (identifiant)", text: $odoo.login, placeholder: "prenom.nom@entreprise.fr", keyboard: .emailAddress)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Mot de passe").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        HStack {
                            Group { if showKey { TextField("Mot de passe", text: $odoo.password) } else { SecureField("Mot de passe", text: $odoo.password) } }
                                .textInputAutocapitalization(.never).autocorrectionDisabled().textContentType(.password)
                            Button { showKey.toggle() } label: { Image(systemName: showKey ? "eye.slash" : "eye").foregroundStyle(.secondary) }
                        }
                        .padding(.horizontal, 14).padding(.vertical, 12)
                        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        Text("Stocké dans le trousseau sécurisé de l'iPhone, jamais dans les sauvegardes ni dans l'export JSON.").font(.caption2).foregroundStyle(.secondary)
                    }
                    PrimaryButton(title: "Tester la connexion", icon: "bolt.horizontal.fill", busy: odoo.busy,
                                  disabled: odoo.url.isEmpty || odoo.db.isEmpty || odoo.login.isEmpty || odoo.password.isEmpty) { Task { await odoo.testConnection() } }
                    if !odoo.status.isEmpty { Text(odoo.status).font(.footnote).foregroundStyle(odoo.status.hasPrefix("Connecté") || odoo.status.contains("trouvée") ? Theme.route : Theme.warn) }
                }

                FormCard(title: "Synchronisation du stock", icon: "arrow.triangle.2.circlepath", tint: Theme.route) {
                    Text("Chaque pièce dont le code correspond à la « Référence interne » (ou au code-barres) d'un article Odoo reçoit sa quantité réelle en stock.").font(.footnote).foregroundStyle(.secondary)
                    PrimaryButton(title: "Synchroniser toutes les pièces", icon: "arrow.down.circle.fill", tint: Theme.route, busy: odoo.busy, disabled: !odoo.isConfigured) {
                        Task { await odoo.syncAll(store: store); Haptics.success() }
                    }
                    if let d = odoo.lastSync { Text("Dernière synchro : \(d.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary) }
                }

                FormCard(title: "Journal des opérations", icon: "list.bullet.rectangle", tint: .gray) {
                    if odoo.log.isEmpty { Text("Aucune opération pour l'instant.").font(.footnote).foregroundStyle(.secondary) }
                    ForEach(odoo.log.prefix(12)) { e in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: e.ok ? "checkmark.circle.fill" : "xmark.octagon.fill").foregroundStyle(e.ok ? Theme.route : .red)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(e.text).font(.footnote)
                                Text(e.date.formatted(date: .omitted, time: .shortened)).font(.caption2).foregroundStyle(.secondary)
                            }
                        }
                    }
                }

                FormCard(title: "Mode d'emploi", icon: "info.circle", tint: Theme.accent) {
                    Text("""
                    1. Saisissez l'adresse du serveur, par exemple 192.168.1.20:8080 (« http:// » est ajouté automatiquement sur le réseau local).
                    2. Touchez « Rechercher les bases » puis choisissez votre base (ex. Tech). Si la liste est masquée par le serveur, tapez son nom.
                    3. Renseignez l'e-mail et le mot de passe de votre compte Odoo : aucune clé API n'est nécessaire.
                    4. Le compte doit avoir les droits Inventaire (et Fabrication pour imputer sur un OF). iOS demandera l'autorisation d'accès au réseau local.
                    5. Seule exception : si la double authentification est active sur le compte, saisissez une clé API à la place du mot de passe.
                    """).font(.footnote).foregroundStyle(.secondary)
                }
            }.padding(14)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(AppBackground())
        .navigationTitle("Odoo").navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Consommation d'un article dans Odoo
struct ConsumeSheet: View {
    @EnvironmentObject var odoo: Odoo
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let itemId: Int
    enum Mode: String, CaseIterable, Identifiable { case exit = "Sortie de stock", mo = "Ordre de fabrication", count = "Inventaire"; var id: String { rawValue } }

    @State private var product: OdooProduct?
    @State private var loading = true
    @State private var error: String?
    @State private var mode: Mode = .exit
    @State private var qty = 1.0
    @State private var locationId = 0
    @State private var mos: [OdooMO] = []
    @State private var moId = 0
    @State private var alsoLocal = true
    @State private var confirm = false
    @State private var busy = false
    @State private var done: String?

    private var item: Item? { store.items.first(where: { $0.id == itemId }) }

    var body: some View {
        SheetScaffold(title: "Consommer (Odoo)", onSave: nil) {
            if let it = item {
                if loading { ProgressView("Lecture d'Odoo…").padding(40) }
                else if let p = product {
                    FormCard(title: "Article", icon: "shippingbox.fill") {
                        Text(p.name).font(.headline)
                        HStack {
                            stat("En stock", p.onHand); stat("Disponible", p.free); stat("Prévisionnel", p.forecast); stat("Local", it.qty)
                        }
                        Text("Réf. \(p.code) · unité \(p.uomName)").font(.caption).foregroundStyle(.secondary)
                    }
                    FormCard(title: "Type d'opération", icon: "arrow.left.arrow.right", tint: Theme.highlight) {
                        Picker("", selection: $mode) { ForEach(Mode.allCases) { Text($0.rawValue).tag($0) } }.pickerStyle(.segmented)
                        Text(modeHelp).font(.caption).foregroundStyle(.secondary)
                    }
                    if mode != .mo && !p.locations.isEmpty {
                        FormCard(title: "Emplacement Odoo", icon: "mappin.and.ellipse", tint: Theme.accent) {
                            ForEach(p.locations) { l in
                                Button { locationId = l.id; Haptics.tick() } label: {
                                    HStack {
                                        Image(systemName: locationId == l.id ? "largecircle.fill.circle" : "circle").foregroundStyle(Theme.accent)
                                        Text(l.name).font(.subheadline).lineLimit(1)
                                        Spacer()
                                        Text(odoo.fmt(l.qty)).font(.subheadline.monospacedDigit().weight(.semibold))
                                    }
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    if mode == .mo {
                        FormCard(title: "Ordre de fabrication", icon: "gearshape.2.fill", tint: Color(red: 0.55, green: 0.30, blue: 0.75)) {
                            if mos.isEmpty { Text("Aucun ordre de fabrication ouvert n'utilise cet article.").font(.footnote).foregroundStyle(.secondary) }
                            ForEach(mos) { m in
                                Button { moId = m.id; Haptics.tick() } label: {
                                    HStack {
                                        Image(systemName: moId == m.id ? "largecircle.fill.circle" : "circle").foregroundStyle(Theme.accent)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(m.name).font(.subheadline.weight(.semibold))
                                            Text("\(m.finished) · \(odoo.fmt(m.consumed))/\(odoo.fmt(m.demand)) consommé").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        Spacer()
                                    }
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    FormCard(title: mode == .count ? "Quantité comptée" : "Quantité", icon: "number", tint: Theme.route) {
                        QtyStepper(value: $qty, step: 1, unit: p.uomName)
                        if mode != .count { Toggle("Déduire aussi du stock local", isOn: $alsoLocal).tint(Theme.route) }
                    }
                    if let e = error { Label(e, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.red) }
                    if let d = done { Label(d, systemImage: "checkmark.circle.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.route) }
                    PrimaryButton(title: mode == .count ? "Appliquer l'inventaire" : "Valider dans Odoo", icon: "paperplane.fill", tint: Theme.route, busy: busy,
                                  disabled: qty <= 0 && mode != .count || (mode == .mo && moId == 0)) { confirm = true }
                } else {
                    FormCard(title: "Article introuvable", icon: "questionmark.circle", tint: .orange) {
                        Text(error ?? "Aucun article Odoo ne porte la référence « \(it.code) ».").font(.footnote)
                        PrimaryButton(title: "Réessayer", icon: "arrow.clockwise") { Task { await load() } }
                    }
                }
            }
        }
        .task { await load() }
        .confirmationDialog("Confirmer l'écriture dans Odoo ?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Valider", role: .destructive) { Task { await run() } }
            Button("Annuler", role: .cancel) {}
        } message: { Text(confirmText) }
    }

    private var modeHelp: String {
        switch mode {
        case .exit: return "Sortie directe du stock (consommation hors fabrication)."
        case .mo: return "Impute la quantité sur la ligne de composant d'un ordre de fabrication ouvert."
        case .count: return "Fixe la quantité réelle comptée à cet emplacement (ajustement d'inventaire)."
        }
    }
    private var confirmText: String { "\(mode.rawValue) · \(odoo.fmt(qty)) × \(product?.code ?? "")" }

    private func stat(_ t: String, _ v: Double) -> some View {
        VStack(spacing: 2) { Text(odoo.fmt(v)).font(.headline.monospacedDigit()); Text(t).font(.caption2).foregroundStyle(.secondary) }.frame(maxWidth: .infinity)
    }

    private func load() async {
        guard let it = item else { return }
        loading = true; error = nil
        do {
            product = try await odoo.product(code: it.code)
            if let p = product {
                locationId = p.locations.first?.id ?? 0
                mos = (try? await odoo.openMOs(productId: p.id)) ?? []
                moId = mos.first?.id ?? 0
                if mode == .count { qty = p.onHand }
            }
        } catch { self.error = error.localizedDescription; product = nil }
        loading = false
    }

    private func run() async {
        guard let p = product, let it = item else { return }
        busy = true; error = nil; defer { busy = false }
        do {
            switch mode {
            case .exit:
                guard locationId != 0 else { throw OdooError("Choisissez l'emplacement Odoo.") }
                try await odoo.scrap(product: p, qty: qty, locationId: locationId, note: "Metifab")
                if alsoLocal { store.consume(it.id, qty: qty) }
            case .mo:
                guard let mo = mos.first(where: { $0.id == moId }) else { throw OdooError("Choisissez un ordre de fabrication.") }
                try await odoo.consumeOnMO(mo, qty: qty, code: p.code)
                if alsoLocal { store.consume(it.id, qty: qty) }
            case .count:
                guard locationId != 0 else { throw OdooError("Choisissez l'emplacement Odoo.") }
                try await odoo.setInventory(product: p, locationId: locationId, counted: qty)
            }
            if let np = try await odoo.product(code: it.code) {
                store.applyOdoo([it.id: (np.id, np.onHand)])
                if mode == .count { store.setQty(it.id, np.onHand) }
            }
            Haptics.success(); done = "Opération enregistrée dans Odoo."
            try? await Task.sleep(nanoseconds: 900_000_000)
            dismiss()
        } catch {
            self.error = error.localizedDescription
            odoo.noteFailure(error, action: mode.rawValue)
        }
    }
}

// MARK: - Stock réel (local vs Odoo)
struct StockReelView: View {
    @EnvironmentObject var odoo: Odoo
    @EnvironmentObject var store: Store
    @State private var onlyGaps = false
    @State private var consuming: Item?
    @State private var configuring = false

    private var rows: [Item] {
        store.items.filter { !$0.code.isEmpty }.filter { !onlyGaps || (($0.odooQty ?? $0.qty) != $0.qty) }
            .sorted { abs(($0.odooQty ?? $0.qty) - $0.qty) > abs(($1.odooQty ?? $1.qty) - $1.qty) }
    }
    private var gaps: Int { store.items.filter { $0.odooQty != nil && $0.odooQty! != $0.qty }.count }

    var body: some View {
        List {
            Section {
                if !odoo.isConfigured {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("Odoo n'est pas connecté", systemImage: "link.badge.plus").font(.headline)
                        Text("Reliez Metifab à Odoo pour lire le stock réel et consommer les articles.").font(.footnote).foregroundStyle(.secondary)
                        Button("Configurer Odoo") { configuring = true }.buttonStyle(.borderedProminent)
                    }
                } else {
                    HStack {
                        VStack(alignment: .leading) {
                            Text("\(gaps) écart(s)").font(.title3.bold()).foregroundStyle(gaps == 0 ? Theme.route : Theme.warn)
                            Text(odoo.lastSync.map { "Synchro \($0.formatted(date: .omitted, time: .shortened))" } ?? "Jamais synchronisé").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button { Task { await odoo.syncAll(store: store); Haptics.success() } } label: {
                            if odoo.busy { ProgressView() } else { Label("Synchroniser", systemImage: "arrow.triangle.2.circlepath") }
                        }.buttonStyle(.borderedProminent).tint(Theme.route).disabled(odoo.busy)
                    }
                    Toggle("Afficher seulement les écarts", isOn: $onlyGaps)
                    if gaps > 0 {
                        Button { alignAll() } label: { Label("Aligner tout le local sur Odoo", systemImage: "equal.circle") }
                    }
                    if !odoo.status.isEmpty { Text(odoo.status).font(.caption).foregroundStyle(.secondary) }
                }
            }
            Section("Pièces (\(rows.count))") {
                ForEach(rows) { it in
                    let o = it.odooQty
                    let delta = o.map { $0 - it.qty }
                    HStack(spacing: 10) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(it.designation).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text("\(it.code) · \(it.loc)").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("Local \(odoo.fmt(it.qty))").font(.caption.monospacedDigit())
                            if let o = o {
                                Text("Odoo \(odoo.fmt(o))").font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(delta == 0 ? Theme.route : Theme.warn)
                            } else { Text("non lié").font(.caption2).foregroundStyle(.tertiary) }
                        }
                    }
                    .itemSwipes(it)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .sheet(item: $consuming) { it in ConsumeSheet(itemId: it.id) }
        .sheet(isPresented: $configuring) { NavigationStack { OdooSettingsView() } }
    }

    private func alignAll() {
        for it in store.items { if let o = it.odooQty, o != it.qty { store.setQty(it.id, o) } }
        Haptics.success()
    }
}
