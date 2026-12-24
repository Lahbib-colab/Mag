import SwiftUI

// MARK: - Gestion des bacs d'un rack (vue de face par étagère, glisser-déposer)
struct BinManagerView: View {
    @EnvironmentObject var store: Store
    let zoneId: String
    @State private var editBin: BinRef?
    @State private var pickFor: Item?
    @State private var toast: String?
    @State private var moving: String?

    struct BinRef: Identifiable { var id: String }

    var body: some View {
        if let found = store.zone(zoneId) {
            let z = found.zone
            List {
                Section {
                    Text("Maintenez un bac puis glissez-le : sur une case (il s'insère à cet endroit et décale les autres), sur une case vide, ou sur la barre orange d'une étagère. L'emplacement des articles est mis à jour automatiquement. Touchez un bac pour le modifier ; un bac peut contenir plusieurs articles.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                .listRowBackground(Color.clear)
                ForEach(z.levels.reversed()) { lv in
                    Section {
                        grid(z, lv)
                            .listRowInsets(EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10))
                    } header: {
                        HStack {
                            Text(lv.label)
                            Spacer()
                            Button {
                                if let nb = store.addBin(rack: z.id, levelId: lv.id) { Haptics.tap(); editBin = BinRef(id: nb.id) }
                            } label: { Label("Ajouter un bac", systemImage: "plus.circle.fill").font(.footnote.weight(.semibold)) }
                            .disabled(store.freeCell(rack: z.id, levelId: lv.id) == nil)
                        }
                    }
                }
                let loose = store.items.filter { it in
                    guard let m = store.match(it.loc), m.zone.id == z.id else { return false }
                    return store.bin(it.binId)?.rackId != z.id
                }
                if !loose.isEmpty {
                    Section("Articles sans bac (\(loose.count))") {
                        ForEach(loose) { it in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(it.designation); Text(it.code).font(.caption.monospaced()).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Menu {
                                    ForEach(store.bins(inRack: z.id)) { b in
                                        Button("\(store.levelLabel(rack: z.id, levelId: b.levelId)) · \(b.name)") { store.assign(it.id, toBin: b.id) }
                                    }
                                } label: { Label("Ranger", systemImage: "tray.and.arrow.down") }
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden).background(AppBackground())
            .navigationTitle("Bacs · \(z.label)")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { store.materializeBins(rack: z) }
            .overlay(alignment: .top) {
                if let m = moving, let mb = store.bin(m) {
                    HStack {
                        Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                        Text("Touchez la case ou l'étagère de destination pour « \(mb.name) »").font(.footnote.weight(.semibold))
                        Spacer(minLength: 6)
                        Button("Annuler") { moving = nil }.font(.footnote.weight(.bold))
                    }
                    .padding(12).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14)).padding(.horizontal, 12).padding(.top, 6)
                    .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .overlay(alignment: .bottom) {
                if let t = toast {
                    Label(t, systemImage: "checkmark.circle.fill").font(.footnote.weight(.semibold))
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .background(.ultraThinMaterial, in: Capsule()).padding(.bottom, 18)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .sheet(item: $editBin) { r in BinEditor(binId: r.id, onMove: { moving = r.id }) }
        } else {
            ContentUnavailableView("Rack introuvable", systemImage: "questionmark.folder")
        }
    }

    private func drop(_ id: String, _ lv: Level, _ sl: Int, _ st: Int) {
        store.moveBin(id, levelId: lv.id, slot: sl, stack: st); moving = nil; Haptics.tap()
        say("Bac déplacé vers \(lv.label) · colonne \(sl + 1)")
    }

    private func say(_ t: String) {
        withAnimation { toast = t }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { withAnimation { toast = nil } }
    }

    private func rows(_ z: Zone, _ lv: Level) -> Int {
        let top = store.bins(inRack: z.id).filter { $0.levelId == lv.id }.map { $0.stack }.max() ?? -1
        return min(Store.binMaxStack, max(1, top + 2))
    }

    private func grid(_ z: Zone, _ lv: Level) -> some View {
        VStack(spacing: 5) {
            ForEach((0..<rows(z, lv)).reversed(), id: \.self) { st in
                HStack(spacing: 5) {
                    ForEach(0..<Store.binSlots, id: \.self) { sl in cell(z, lv, sl, st) }
                }
            }
            Rectangle().fill(Color.orange.opacity(0.7)).frame(height: 10).clipShape(Capsule())   // la lisse : y déposer = première case libre
                .overlay { Text("Déposer ici").font(.system(size: 8, weight: .bold)).foregroundStyle(.white.opacity(0.8)) }
        }
        .onTapGesture {
            if let m = moving { let ok = store.moveBinToLevel(m, levelId: lv.id); moving = nil; say(ok ? "Bac déplacé vers \(lv.label)" : "\(lv.label) est pleine") }
        }
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first, store.bin(id)?.rackId == z.id else { return false }
            let ok = store.moveBinToLevel(id, levelId: lv.id)
            if ok { say("Bac déplacé vers \(lv.label)") } else { Haptics.tap(); say("\(lv.label) est pleine") }
            return ok
        }
    }

    @ViewBuilder
    private func cell(_ z: Zone, _ lv: Level, _ sl: Int, _ st: Int) -> some View {
        let b = store.bins.first { $0.rackId == z.id && $0.levelId == lv.id && $0.slot == sl && $0.stack == st }
        Group {
            if let b = b {
                let its = store.items(inBin: b.id)
                VStack(spacing: 3) {
                    Text(b.name).font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.85)).lineLimit(1)
                    VStack(spacing: 0) {
                        Text(its.first?.code ?? "vide").font(.system(size: 11, weight: .bold, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.6)
                        if its.count > 1 { Text("+\(its.count - 1) art.").font(.system(size: 8, weight: .heavy)).foregroundStyle(.orange) }
                    }
                    .foregroundStyle(.black)
                    .frame(maxWidth: .infinity).padding(.vertical, 4)
                    .background(Color(white: 0.97), in: RoundedRectangle(cornerRadius: 3))
                    .padding(.horizontal, 5)
                }
                .frame(maxWidth: .infinity, minHeight: 62)
                .background(Color(white: 0.45), in: RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .top) { RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.16)).frame(height: 7) }
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.3), lineWidth: 1))
                .contextMenu {
                    Button { editBin = BinRef(id: b.id) } label: { Label("Modifier", systemImage: "pencil") }
                    Button { moving = b.id } label: { Label("Déplacer (toucher la destination)", systemImage: "arrow.up.and.down.and.arrow.left.and.right") }
                    Menu {
                        ForEach(z.levels.reversed()) { l2 in
                            Button(l2.label) { let ok = store.moveBinToLevel(b.id, levelId: l2.id); say(ok ? "Bac déplacé vers \(l2.label)" : "\(l2.label) est pleine") }
                        }
                    } label: { Label("Vers l'étagère…", systemImage: "square.stack.3d.up") }
                    Button { store.moveBin(b.id, levelId: b.levelId, slot: b.slot - 1, stack: b.stack) } label: { Label("Décaler à gauche", systemImage: "arrow.left") }
                    Button { store.moveBin(b.id, levelId: b.levelId, slot: b.slot + 1, stack: b.stack) } label: { Label("Décaler à droite", systemImage: "arrow.right") }
                    Button { store.moveBin(b.id, levelId: b.levelId, slot: b.slot, stack: b.stack + 1) } label: { Label("Superposer (monter)", systemImage: "arrow.up") }
                    Button { store.moveBin(b.id, levelId: b.levelId, slot: b.slot, stack: b.stack - 1) } label: { Label("Descendre", systemImage: "arrow.down") }
                    Button(role: .destructive) { store.deleteBin(b.id) } label: { Label("Supprimer", systemImage: "trash") }
                }
                .draggable(b.id) { Text(b.name).font(.caption.bold()).padding(10).background(Color(white: 0.45), in: RoundedRectangle(cornerRadius: 8)).foregroundStyle(.white) }
                .overlay { if moving == b.id { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.orange, lineWidth: 3) } }
                .onTapGesture {
                    Haptics.tap()
                    if let m = moving { if m != b.id { drop(m, lv, sl, st) } else { moving = nil } } else { editBin = BinRef(id: b.id) }
                }
            } else {
                Image(systemName: "plus").font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 62)
                    .background(RoundedRectangle(cornerRadius: 7).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4])).foregroundStyle(.secondary.opacity(0.5)))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if let m = moving { drop(m, lv, sl, st); return }
                        if let nb = store.addBin(rack: z.id, levelId: lv.id, slot: sl, stack: st) { Haptics.tap(); editBin = BinRef(id: nb.id) }
                    }
            }
        }
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first, store.bin(id)?.rackId == z.id else { return false }
            store.moveBin(id, levelId: lv.id, slot: sl, stack: st); Haptics.tap(); say("Bac déplacé vers \(lv.label) · colonne \(sl + 1)"); return true
        }
    }
}

// MARK: - Édition d'un bac
struct BinEditor: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let binId: String
    var onMove: (() -> Void)? = nil
    @State private var name = ""
    @State private var newDesignation = ""
    @State private var newCode = ""
    @State private var newQty = "1"
    @State private var search = ""
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            if let b = store.bin(binId), let z = store.zone(b.rackId)?.zone {
                Form {
                    Section("Bac") {
                        TextField("Nom du bac", text: $name).onSubmit { store.renameBin(b.id, name) }
                        Picker("Étagère", selection: Binding(get: { b.levelId }, set: { move(b, level: $0) })) {
                            ForEach(z.levels.reversed()) { Text($0.label).tag($0.id) }
                        }
                        Picker("Colonne", selection: Binding(get: { b.slot }, set: { store.moveBin(b.id, levelId: b.levelId, slot: $0, stack: b.stack) })) {
                            ForEach(0..<Store.binSlots, id: \.self) { Text("\($0 + 1)").tag($0) }
                        }
                        Picker("Hauteur (superposition)", selection: Binding(get: { b.stack }, set: { store.moveBin(b.id, levelId: b.levelId, slot: b.slot, stack: $0) })) {
                            ForEach(0..<Store.binMaxStack, id: \.self) { Text($0 == 0 ? "Sur l'étagère" : "Niveau \($0 + 1)").tag($0) }
                        }
                    }
                    let its = store.items(inBin: b.id)
                    Section { Button { dismiss(); onMove?() } label: { Label("Déplacer sur une autre case ou étagère…", systemImage: "arrow.up.and.down.and.arrow.left.and.right") } }
                    Section("Articles dans ce bac (\(its.count))") {
                        if its.isEmpty { Text("Bac vide").foregroundStyle(.secondary) }
                        ForEach(its) { it in
                            HStack {
                                VStack(alignment: .leading) { Text(it.designation); Text(it.code).font(.caption.monospaced()).foregroundStyle(.secondary) }
                                Spacer()
                                Text("×" + String(format: "%g", it.qty)).foregroundStyle(.secondary)
                            }
                            .swipeActions { Button("Retirer") { store.assign(it.id, toBin: nil) }.tint(.orange) }
                        }
                    }
                    Section("Nouvel article dans ce bac") {
                        TextField("Désignation (ex. Vis M6×20)", text: $newDesignation)
                        TextField("Code article", text: $newCode).textInputAutocapitalization(.characters).autocorrectionDisabled()
                        TextField("Quantité", text: $newQty).keyboardType(.decimalPad)
                        Button { addNew(b) } label: { Label("Ajouter au bac", systemImage: "plus.circle.fill") }
                            .disabled(newDesignation.trimmingCharacters(in: .whitespaces).isEmpty && newCode.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                    Section("Ranger un article existant") {
                        TextField("Rechercher (code, désignation)", text: $search)
                        let q = search.trimmingCharacters(in: .whitespaces)
                        let pool = store.items.filter { $0.binId != b.id && (q.isEmpty ? false : ($0.code.localizedCaseInsensitiveContains(q) || $0.designation.localizedCaseInsensitiveContains(q))) }
                        ForEach(pool.prefix(8)) { it in
                            Button { store.assign(it.id, toBin: b.id); search = "" } label: {
                                HStack {
                                    VStack(alignment: .leading) { Text(it.designation); Text("\(it.code) · \(it.hasLocation ? it.loc : "sans emplacement")").font(.caption).foregroundStyle(.secondary) }
                                    Spacer(); Image(systemName: "arrow.down.circle")
                                }
                            }
                        }
                    }
                    Section { Button("Supprimer ce bac", role: .destructive) { confirmDelete = true } }
                }
                .navigationTitle(b.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { store.renameBin(b.id, name.isEmpty ? b.name : name); dismiss() } } }
                .onAppear { name = b.name }
                .confirmationDialog("Supprimer ce bac ?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Supprimer (les articles restent sur l'étagère)", role: .destructive) { store.deleteBin(b.id); dismiss() }
                }
            } else {
                ContentUnavailableView("Bac introuvable", systemImage: "tray")
            }
        }
    }

    private func move(_ b: Bin, level: String) {
        if let f = store.freeCell(rack: b.rackId, levelId: level) { store.moveBin(b.id, levelId: level, slot: f.slot, stack: f.stack) }
    }

    private func addNew(_ b: Bin) {
        let q = Double(newQty.replacingOccurrences(of: ",", with: ".")) ?? 1
        store.newItem(designation: newDesignation, code: newCode, qty: q, inBin: b.id)
        newDesignation = ""; newCode = ""; newQty = "1"
    }
}
