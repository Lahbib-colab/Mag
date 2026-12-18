import SwiftUI
import UniformTypeIdentifiers

/// Emplacements mémorisés importés depuis la web app (banque de codes).
struct BankView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    @State private var search = ""
    @State private var showImporter = false
    @State private var message: String?

    private var rows: [BankEntry] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return store.bank.values.filter {
            q.isEmpty || $0.code.localizedCaseInsensitiveContains(q) || $0.designation.localizedCaseInsensitiveContains(q) || $0.loc.localizedCaseInsensitiveContains(q)
        }.sorted { $0.code.lowercased() < $1.code.lowercased() }
    }

    var body: some View {
        List {
            Section {
                Button { showImporter = true } label: { Label("Importer depuis la web app (.json)", systemImage: "square.and.arrow.down") }
                Text("Dans la web app : Réglages > Données > « Exporter les emplacements mémorisés ». Les fichiers se fusionnent : rien n'est effacé.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Section("\(rows.count) emplacement(s)") {
                ForEach(rows) { e in
                    let inList = store.items.contains { $0.code.lowercased() == e.id }
                    let m = store.match(e.loc)
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(e.designation.isEmpty ? e.code : e.designation).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Text(e.code).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                        Spacer()
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(e.loc.isEmpty ? "—" : e.loc).font(.subheadline.monospaced()).foregroundStyle(m == nil && !e.loc.isEmpty ? Theme.warn : Theme.accent)
                            if inList { Text("dans la liste").font(.caption2).foregroundStyle(.secondary) }
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if let m = m { nav.legs = []; nav.show(zone: m.zone, label: e.loc, levelId: m.level?.id, on: .plan2D, store: store, floorId: m.floor.id) }
                    }
                    .swipeActions(edge: .leading) {
                        if !inList {
                            Button { store.addItem(designation: e.designation, code: e.code, loc: e.loc, qty: 1); Haptics.success() } label: { Label("Ajouter", systemImage: "plus.circle") }.tint(Theme.route)
                        }
                    }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { store.bank.removeValue(forKey: e.id) } label: { Label("Oublier", systemImage: "trash") }
                    }
                }
            }
        }
        .scrollContentBackground(.hidden).background(AppBackground())
        .searchable(text: $search, prompt: "Code, désignation ou emplacement")
        .navigationTitle("Emplacements mémorisés").navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { res in
            switch res {
            case .success(let url):
                do {
                    let r = try store.importBank(from: url)
                    Haptics.success()
                    message = "\(r.added) ajouté(s), \(r.updated) mis à jour, \(r.skipped) inchangé(s)."
                } catch { message = error.localizedDescription }
            case .failure(let e): message = e.localizedDescription
            }
        }
        .alert("Emplacements mémorisés", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(message ?? "") }
        .overlay { if store.bank.isEmpty { ContentUnavailableView("Aucun emplacement mémorisé", systemImage: "bookmark", description: Text("Importez l'export de la web app pour retrouver vos codes et leurs emplacements.")) } }
    }
}
