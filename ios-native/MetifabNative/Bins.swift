import SwiftUI
import UniformTypeIdentifiers

// MARK: - Gestion des bacs d'un rack (vue de face par étagère, glisser-déposer)
struct BinManagerView: View {
    @EnvironmentObject var store: Store
    let zoneId: String
    @State private var editBin: BinRef?
    @State private var pickFor: Item?
    @State private var toast: String?
    @State private var moving: String?
    @State private var dragging: String?
    @State private var contents: [String: [BinEntry]] = [:]
    @State private var memo = 0
    @State private var arranged = false
    @State private var hover: Hover?
    @State private var gridW: CGFloat = 330

    struct BinRef: Identifiable { var id: String }
    private struct Hover: Equatable { var level: String; var slot: Int; var stack: Int }

    var body: some View {
        if let found = store.zone(zoneId) {
            let z = found.zone
            // Pas de List ici : elle capte le glisser pour toute la rangée et fausse la case visée.
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Maintenez un bac puis glissez-le : la case où il sera posé s'allume. Sur un bac, il prend sa place et décale les voisins ; au-dessus d'un bac, il se superpose. L'emplacement des articles suit. Touchez un bac pour le modifier.")
                        .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
                    memoBanner(z)
                    ForEach(z.levels.reversed()) { lv in shelf(z, lv) }
                    looseItems(z)
                }
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 40)
            }
            .background(AppBackground())
            .navigationTitle("Bacs · \(z.label)")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { store.materializeBins(rack: z) }
            .task(id: store.contentRev) { contents = store.contentsByBin; memo = store.pendingMemo(rackId: z.id).placed }
            .overlay(alignment: .top) {
                if let m = moving, let mb = store.bin(m) {
                    HStack {
                        Image(systemName: "arrow.up.and.down.and.arrow.left.and.right")
                        Text("Touchez la case de destination pour « \(mb.name) »").font(.footnote.weight(.semibold))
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
        if let b = store.bin(id) { say("Bac déplacé vers \(lv.label) · colonne \(b.slot + 1)" + (b.stack > 0 ? " · superposé" : "")) }
    }

    private func say(_ t: String) {
        withAnimation { toast = t }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.2) { withAnimation { toast = nil } }
    }

    private func rows(_ z: Zone, _ lv: Level) -> Int {
        let top = store.bins(inRack: z.id).filter { $0.levelId == lv.id }.map { $0.stack }.max() ?? -1
        return min(Store.binMaxStack, max(1, top + 2))
    }

    /// Emplacements mémorisés de ce rack pas encore rangés dans un bac.
    @ViewBuilder
    private func memoBanner(_ z: Zone) -> some View {
        if memo > 0 || (arranged && store.canUndoArrange) {
            HStack(spacing: 12) {
                Image(systemName: memo > 0 ? "bookmark.fill" : "checkmark.circle.fill").font(.title3).foregroundStyle(memo > 0 ? Color.purple : Color.green)
                Text(memo > 0 ? "\(memo) article(s) de ce rack à ranger dans un bac" : "Articles rangés et enregistrés").font(.subheadline)
                Spacer(minLength: 4)
                if memo > 0 { Button("Ranger") { withAnimation { _ = store.arrangeMemo(rackId: z.id); arranged = true }; Haptics.success() }.buttonStyle(.borderedProminent) }
                else { Button("Annuler") { withAnimation { store.undoArrange(); arranged = false } } }
            }
            .padding(14).background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    @ViewBuilder
    private func looseItems(_ z: Zone) -> some View {
        let loose = store.items.filter { it in
            guard let m = store.match(it.loc), m.zone.id == z.id else { return false }
            return store.bin(it.binId)?.rackId != z.id
        }
        if !loose.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("Articles sans bac (\(loose.count))").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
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
            .padding(14).background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    // Mesures fixes : la case visée est calculée à partir de la position du doigt.
    private static let pad: CGFloat = 10, headH: CGFloat = 34, cellH: CGFloat = 62, gap: CGFloat = 5

    /// Une étagère entière = une seule zone de dépôt (titre, cases et barre orange compris).
    private func shelf(_ z: Zone, _ lv: Level) -> some View {
        let n = rows(z, lv), on = hover?.level == lv.id
        return VStack(spacing: Self.gap) {
            HStack {
                Text(lv.label).font(.headline).foregroundStyle(on ? Color.orange : Color.primary)
                Spacer()
                Button {
                    if let nb = store.addBin(rack: z.id, levelId: lv.id) { Haptics.tap(); editBin = BinRef(id: nb.id) }
                } label: { Label("Ajouter un bac", systemImage: "plus.circle.fill").font(.footnote.weight(.semibold)) }
                .disabled(store.freeCell(rack: z.id, levelId: lv.id) == nil)
            }
            .frame(height: Self.headH - Self.gap)
            ForEach((0..<n).reversed(), id: \.self) { st in
                HStack(spacing: Self.gap) {
                    ForEach(0..<Store.binSlots, id: \.self) { sl in
                        cell(z, lv, sl, st).frame(height: Self.cellH)
                            .overlay {
                                if on, hover?.slot == sl, hover?.stack == st {
                                    RoundedRectangle(cornerRadius: 8).fill(Color.orange.opacity(0.35))
                                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.orange, lineWidth: 3)).allowsHitTesting(false)
                                }
                            }
                    }
                }
            }
            Capsule().fill(Color.orange.opacity(on ? 1 : 0.7)).frame(height: 8)      // la lisse de l'étagère
        }
        .background(GeometryReader { g in Color.clear.onAppear { gridW = g.size.width }.onChange(of: g.size.width) { _, w in gridW = w } })
        .padding(Self.pad)
        .background(Theme.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(on ? Color.orange.opacity(0.8) : Theme.hairline, lineWidth: on ? 2 : 0.6).allowsHitTesting(false))
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .onDrop(of: [.text], delegate: ShelfDrop(
            canDrop: { store.bin(dragging)?.rackId == z.id },
            over: { p in
                let c = BinMove.cell(at: CGPoint(x: p.x - Self.pad, y: p.y - Self.pad - Self.headH), width: gridW, rows: n, cellH: Self.cellH, gap: Self.gap)
                let h = Hover(level: lv.id, slot: c.slot, stack: c.stack)
                if hover != h { hover = h; Haptics.tick() }
            },
            exit: { if hover?.level == lv.id { hover = nil } },
            drop: {
                guard let id = dragging, let h = hover, h.level == lv.id else { hover = nil; dragging = nil; return false }
                hover = nil; dragging = nil
                withAnimation(.snappy) { drop(id, lv, h.slot, h.stack) }
                return true
            }))
    }

    /// Aspect d'un bac, identique dans la grille et sous le doigt.
    private func crate(_ b: Bin) -> some View {
        let its = contents[b.id] ?? []
        return VStack(spacing: 3) {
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
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(white: 0.45), in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.white.opacity(0.3), lineWidth: 1))
        .contentShape([.interaction, .dragPreview, .contextMenuPreview], RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder
    private func cell(_ z: Zone, _ lv: Level, _ sl: Int, _ st: Int) -> some View {
        let b = store.bins.first { $0.rackId == z.id && $0.levelId == lv.id && $0.slot == sl && $0.stack == st }
        Group {
            if let b = b {
                crate(b)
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
                    if store.bins.contains(where: { $0.rackId == b.rackId && $0.levelId == b.levelId && $0.slot == b.slot && $0.stack == b.stack + 1 }) {
                        Button { store.moveBin(b.id, levelId: b.levelId, slot: b.slot, stack: b.stack + 1) } label: { Label("Monter d'un niveau", systemImage: "arrow.up") }
                    }
                    if b.stack > 0 {
                        Button { store.moveBin(b.id, levelId: b.levelId, slot: b.slot, stack: b.stack - 1) } label: { Label("Descendre d'un niveau", systemImage: "arrow.down") }
                    }
                    Button(role: .destructive) { store.deleteBin(b.id) } label: { Label("Supprimer", systemImage: "trash") }
                }
                .onDrag {
                    dragging = b.id
                    return NSItemProvider(object: b.id as NSString)
                } preview: { crate(b).frame(width: max(40, (gridW - Self.gap * 4) / 5), height: Self.cellH) }
                .overlay { if moving == b.id { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.orange, lineWidth: 3) } }
                .onTapGesture {
                    Haptics.tap()
                    if let m = moving { if m != b.id { drop(m, lv, sl, st) } else { moving = nil } } else { editBin = BinRef(id: b.id) }
                }
            } else {
                Image(systemName: "plus").font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(RoundedRectangle(cornerRadius: 7).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4])).foregroundStyle(.secondary.opacity(0.5)))
                    .contentShape(Rectangle())
                    .onTapGesture {
                        if let m = moving { drop(m, lv, sl, st); return }
                        if let nb = store.addBin(rack: z.id, levelId: lv.id, slot: sl, stack: st) { Haptics.tap(); editBin = BinRef(id: nb.id) }
                    }
            }
        }
    }
}

/// Suit le doigt au-dessus d'une étagère ; le bac déplacé est connu d'avance, sans attendre le presse-papiers.
private struct ShelfDrop: DropDelegate {
    let canDrop: () -> Bool
    let over: (CGPoint) -> Void
    let exit: () -> Void
    let drop: () -> Bool
    func validateDrop(info: DropInfo) -> Bool { canDrop() }
    func dropEntered(info: DropInfo) { over(info.location) }
    func dropUpdated(info: DropInfo) -> DropProposal? { over(info.location); return DropProposal(operation: .move) }
    func dropExited(info: DropInfo) { exit() }
    func performDrop(info: DropInfo) -> Bool { over(info.location); return drop() }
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
                    let its = store.contentsByBin[b.id] ?? []
                    Section { Button { dismiss(); onMove?() } label: { Label("Déplacer sur une autre case ou étagère…", systemImage: "arrow.up.and.down.and.arrow.left.and.right") } }
                    Section("Articles dans ce bac (\(its.count))") {
                        if its.isEmpty { Text("Bac vide").foregroundStyle(.secondary) }
                        ForEach(its) { it in
                            HStack {
                                VStack(alignment: .leading) { Text(it.title); Text(it.code).font(.caption.monospaced()).foregroundStyle(.secondary) }
                                Spacer()
                                if let q = it.item?.qty { Text("×" + String(format: "%g", q)).foregroundStyle(.secondary) }
                                else { Label("Mémorisé", systemImage: "bookmark.fill").font(.caption).foregroundStyle(.purple) }
                            }
                            .swipeActions { Button("Retirer") { store.assign(it, toBin: nil) }.tint(.orange) }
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
                        let pool = q.isEmpty ? [] : Memo.entries(items: store.items, bank: Array(store.bank.values)).filter { $0.binId != b.id && (($0.code.localizedCaseInsensitiveContains(q) || $0.designation.localizedCaseInsensitiveContains(q))) }
                        ForEach(pool.prefix(8)) { it in
                            Button { store.assign(it, toBin: b.id); search = "" } label: {
                                HStack {
                                    VStack(alignment: .leading) { Text(it.title); Text("\(it.code) · \(it.loc.isEmpty || it.loc == "—" ? "sans emplacement" : it.loc)").font(.caption).foregroundStyle(.secondary) }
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
