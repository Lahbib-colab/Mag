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
    @State private var palletFor: Level?

    struct BinRef: Identifiable { var id: String }
    private struct Hover: Equatable { var level: String; var slot: Int; var stack: Int }

    var body: some View {
        if let found = store.zone(zoneId) {
            let z = found.zone
            // Pas de List ici : elle capte le glisser pour toute la rangée et fausse la case visée.
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text(z.isRack ? "Maintenez un bac puis glissez-le : la case où il sera posé s'allume. Sur un bac, il prend sa place et décale les voisins ; au-dessus d'un bac, il se superpose. L'emplacement des articles suit. Le bouton + de chaque étagère ajoute un bac, un carton ou une palette, et permet de supprimer l'étagère." : z.isFlatbed ? "Touchez une case pour poser un carton : colonnes 1 à 3 devant, 4 et 5 derrière, sur 3 hauteurs. Maintenez un carton puis glissez-le pour le déplacer. L'emplacement est \(z.levels.first?.label ?? z.id)." : "Touchez une case pour ajouter un bac. Maintenez un bac puis glissez-le pour le déplacer : l'emplacement des articles suit.")
                        .font(.footnote).foregroundStyle(.secondary).padding(.horizontal, 4)
                    memoBanner(z)
                    ForEach(ProcessInfo.processInfo.environment["CAP_BINS"] == "1" ? z.levels : z.levels.reversed()) { lv in if z.isUsable(lv.id) { shelf(z, lv) } else { removedShelf(z, lv) } }
                    looseItems(z)
                }
                .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 40)
            }
            .background(AppBackground())
            .navigationTitle("\(z.isFlatbed ? "Cartons" : "Bacs") · \(z.label)")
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
            .confirmationDialog("Poser une palette en \(palletFor?.label ?? "") ?", isPresented: Binding(get: { palletFor != nil }, set: { if !$0 { palletFor = nil } }), titleVisibility: .visible, presenting: palletFor) { lv in
                Button("Poser la palette") { putPallet(z, lv) }
            } message: { lv in
                Text("Les \(store.entries(rack: z.id, levelId: lv.id).count) article(s) de ce niveau passent sur la palette et gardent l'emplacement \(lv.label).")
            }
            .sheet(item: $editBin) { r in BinEditor(binId: r.id, onMove: { moving = r.id }) }
        } else {
            ContentUnavailableView("Emplacement introuvable", systemImage: "questionmark.folder")
        }
    }

    private static let noRoom = "Il faut un niveau sans bac, avec 3 palettes au plus"

    private func putPallet(_ z: Zone, _ lv: Level) {
        var p: Bin?
        withAnimation { p = store.placePallet(rack: z.id, levelId: lv.id) }
        guard p != nil else { say(Self.noRoom); return }
        Haptics.success(); say(lv.id == z.levels.first?.id ? "Palette posée au sol · \(lv.label)" : "Palette posée en \(lv.label)")
    }

    private func setShelf(_ z: Zone, _ lv: Level, open: Bool) {
        var ok = false
        withAnimation { ok = store.setShelf(rack: z.id, levelId: lv.id, open: open) }
        if ok { Haptics.tap(); say(open ? "Étagère \(lv.label) supprimée" : "Étagère \(lv.label) remise") }
        else { say("Videz d'abord l'étagère \(lv.label)") }
    }

    private func drop(_ id: String, _ lv: Level, _ sl: Int, _ st: Int) {
        // Palettes : la colonne visée (1 à 5) devient un rang parmi les palettes du niveau
        let isPal = store.bin(id)?.isPallet == true
        let count = store.bin(id).map { b in store.pallets(rack: b.rackId, levelId: lv.id).count + (b.levelId == lv.id ? 0 : 1) } ?? 0
        let slot = isPal ? min(BinMove.slots - 1, sl * max(1, count) / BinMove.slots) : sl
        store.moveBin(id, levelId: lv.id, slot: slot, stack: isPal ? 0 : st); moving = nil; Haptics.tap()
        if store.bin(id)?.levelId != lv.id { say(isPal ? Self.noRoom : "Des palettes occupent déjà \(lv.label)"); return }
        if isPal { say("Palette déplacée · \(lv.label)"); return }
        if let b = store.bin(id) { say("\(b.word) déplacé vers \(lv.label) · colonne \(b.slot + 1)" + (b.stack > 0 ? " · superposé" : "")) }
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
                Text(memo > 0 ? "\(memo) article(s) à ranger ici" : "Articles rangés et enregistrés").font(.subheadline)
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
        let pals = store.pallets(rack: z.id, levelId: lv.id)
        let n = rows(z, lv), on = hover?.level == lv.id
        return VStack(spacing: Self.gap) {
            HStack(spacing: 8) {
                Text(lv.label).font(.headline).foregroundStyle(on ? Color.orange : Color.primary)
                if lv.open { Text("au sol").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 8).padding(.vertical, 3).background(Color.primary.opacity(0.08), in: Capsule()) }
                Spacer()
                shelfMenu(z, lv, palletCount: pals.count)
            }
            .frame(height: Self.headH - Self.gap)
            if !pals.isEmpty { palletRow(pals, z, lv) }
            else { ForEach((0..<n).reversed(), id: \.self) { st in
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
            } }
            if lv.open { Rectangle().fill(Color.secondary.opacity(0.45)).frame(height: 3) }      // le sol
            else { Capsule().fill(Color.orange.opacity(on ? 1 : 0.7)).frame(height: 8) }          // la lisse de l'étagère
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

    private func shelfMenu(_ z: Zone, _ lv: Level, palletCount: Int) -> some View {
        Menu {
            if palletCount > 0 && palletCount < BinMove.maxPallets {
                Button { putPallet(z, lv) } label: { Label("Palette à côté", systemImage: "square.stack.3d.up") }
            }
            if palletCount == 0 {
                Section("Ajouter en \(lv.label)") {
                    Button { add(z, lv, nil) } label: { Label("Bac", systemImage: "tray") }
                    Button { add(z, lv, "carton") } label: { Label("Carton", systemImage: "shippingbox") }
                    if z.isRack { Button { if store.entries(rack: z.id, levelId: lv.id).isEmpty { putPallet(z, lv) } else { palletFor = lv } } label: { Label(lv.id == z.levels.first?.id ? "Palette au sol" : "Palette", systemImage: "square.stack.3d.up") } }
                }
            }
            if !z.isRack { EmptyView() }
            else if lv.open { Button { setShelf(z, lv, open: false) } label: { Label("Remettre l'étagère", systemImage: "arrow.uturn.backward") } }
            else { Button(role: .destructive) { setShelf(z, lv, open: true) } label: { Label("Supprimer l'étagère", systemImage: "minus.rectangle") } }
        } label: { Label("Ajouter", systemImage: "plus.circle.fill").font(.footnote.weight(.semibold)).frame(minHeight: 30) }
    }

    private func add(_ z: Zone, _ lv: Level, _ kind: String?) {
        if let nb = store.addBin(rack: z.id, levelId: lv.id, kind: kind) { Haptics.tap(); editBin = BinRef(id: nb.id) } else { say("\(lv.label) est pleine") }
    }

    /// Étagère démontée : la place revient au niveau du dessous.
    private func removedShelf(_ z: Zone, _ lv: Level) -> some View {
        HStack {
            Text(lv.label).font(.headline).foregroundStyle(.secondary)
            Text("étagère supprimée").font(.footnote).foregroundStyle(.secondary)
            Spacer()
            Button("Remettre") { setShelf(z, lv, open: false) }.font(.footnote.weight(.semibold))
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [5])).foregroundStyle(.secondary.opacity(0.4)))
    }

    private static let wood = Color(red: 0.70, green: 0.55, blue: 0.34)
    private static let kraft = Color(red: 0.72, green: 0.55, blue: 0.36)

    /// Palettes côte à côte, et une place libre pour en ajouter une.
    private func palletRow(_ ps: [Bin], _ z: Zone, _ lv: Level) -> some View {
        HStack(alignment: .bottom, spacing: 8) {
            ForEach(ps) { p in palletCard(p, z, lv, count: ps.count) }
            if ps.count < BinMove.maxPallets {
                Button { if let m = moving { drop(m, lv, BinMove.slots - 1, 0) } else { putPallet(z, lv) } } label: {
                    VStack(spacing: 3) { Image(systemName: "plus"); Text("Palette").font(.system(size: 10, weight: .semibold)) }
                        .foregroundStyle(.secondary).frame(maxWidth: ps.count == 1 ? .infinity : 62).frame(height: 66)
                        .background(RoundedRectangle(cornerRadius: 7).strokeBorder(style: StrokeStyle(lineWidth: 1, dash: [4])).foregroundStyle(.secondary.opacity(0.5)))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("Ajouter une palette à côté")
            }
        }
    }

    private func palletFace(_ p: Bin) -> some View {
        let its = contents[p.id] ?? []
        return VStack(spacing: 0) {
                VStack(spacing: 3) {
                    Text(p.name).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.9))
                    Text(its.isEmpty ? "vide" : its.prefix(3).map { $0.code }.joined(separator: " · ") + (its.count > 3 ? "  +\(its.count - 3)" : ""))
                        .font(.system(size: 13, weight: .bold, design: .monospaced)).foregroundStyle(.black).lineLimit(1).minimumScaleFactor(0.6)
                        .padding(.horizontal, 6).padding(.vertical, 4).background(Color(white: 0.97), in: RoundedRectangle(cornerRadius: 4)).padding(.horizontal, 4)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 10)
                .background(Self.kraft.opacity(its.isEmpty ? 0.35 : 1), in: RoundedRectangle(cornerRadius: 6))
                Rectangle().fill(Self.wood).frame(height: 5).padding(.top, 2)
                HStack { ForEach(0..<3, id: \.self) { i in Rectangle().fill(Self.wood.opacity(0.85)).frame(width: 16, height: 8); if i < 2 { Spacer() } } }
            }
            .contentShape([.interaction, .dragPreview, .contextMenuPreview], RoundedRectangle(cornerRadius: 8))
    }

    private func palletCard(_ p: Bin, _ z: Zone, _ lv: Level, count: Int) -> some View {
        palletFace(p)
        .onDrag {
            dragging = p.id
            return NSItemProvider(object: p.id as NSString)
        } preview: { palletFace(p).frame(width: 110) }
        .overlay { if moving == p.id { RoundedRectangle(cornerRadius: 8).strokeBorder(Color.orange, lineWidth: 3) } }
        .onTapGesture {
            Haptics.tap()
            if let m = moving { if m != p.id { drop(m, lv, min(BinMove.slots - 1, (p.slot * BinMove.slots + count - 1) / count), 0) } else { moving = nil } } else { editBin = BinRef(id: p.id) }
        }
        .accessibilityAddTraits(.isButton)
        .contextMenu {
            Button { editBin = BinRef(id: p.id) } label: { Label("Modifier", systemImage: "pencil") }
            if p.slot > 0 { Button { withAnimation { store.moveBin(p.id, levelId: lv.id, slot: p.slot - 1, stack: 0) } } label: { Label("Décaler à gauche", systemImage: "arrow.left") } }
            if p.slot < count - 1 { Button { withAnimation { store.moveBin(p.id, levelId: lv.id, slot: p.slot + 1, stack: 0) } } label: { Label("Décaler à droite", systemImage: "arrow.right") } }
            Menu {
                ForEach(z.usableLevels.reversed()) { l2 in
                    Button(l2.label) { let ok = store.moveBinToLevel(p.id, levelId: l2.id); say(ok ? "Palette déplacée vers \(l2.label)" : Self.noRoom) }
                }
            } label: { Label("Vers le niveau…", systemImage: "square.stack.3d.up") }
            Button(role: .destructive) { store.deleteBin(p.id) } label: { Label("Supprimer la palette", systemImage: "trash") }
        }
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
        .background(b.isCarton ? Self.kraft : Color(white: 0.45), in: RoundedRectangle(cornerRadius: 8))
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
                    Button { store.setKind(b.id, b.isCarton ? nil : "carton") } label: { Label(b.isCarton ? "Changer en bac" : "Changer en carton", systemImage: b.isCarton ? "tray" : "shippingbox") }
                    Button { moving = b.id } label: { Label("Déplacer (toucher la destination)", systemImage: "arrow.up.and.down.and.arrow.left.and.right") }
                    Menu {
                        ForEach(z.usableLevels.reversed()) { l2 in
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
                        if let nb = store.addBin(rack: z.id, levelId: lv.id, slot: sl, stack: st, kind: z.isFlatbed ? "carton" : nil) { Haptics.tap(); editBin = BinRef(id: nb.id) }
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
                    Section(b.word) {
                        TextField("Nom", text: $name).onSubmit { store.renameBin(b.id, name) }
                        if !b.isPallet {
                            Picker("Type", selection: Binding(get: { b.isCarton }, set: { store.renameBin(b.id, name.isEmpty ? b.name : name); store.setKind(b.id, $0 ? "carton" : nil); name = store.bin(b.id)?.name ?? name })) {
                                Label("Bac", systemImage: "tray").tag(false); Label("Carton", systemImage: "shippingbox").tag(true)
                            }.pickerStyle(.segmented)
                        }
                        Picker("Étagère", selection: Binding(get: { b.levelId }, set: { move(b, level: $0) })) {
                            ForEach(z.usableLevels.reversed()) { Text($0.open ? "\($0.label) (au sol)" : $0.label).tag($0.id) }
                        }
                        if !b.isPallet {
                        Picker("Colonne", selection: Binding(get: { b.slot }, set: { store.moveBin(b.id, levelId: b.levelId, slot: $0, stack: b.stack) })) {
                            ForEach(0..<Store.binSlots, id: \.self) { Text("\($0 + 1)").tag($0) }
                        }
                        Picker("Hauteur (superposition)", selection: Binding(get: { b.stack }, set: { store.moveBin(b.id, levelId: b.levelId, slot: b.slot, stack: $0) })) {
                            ForEach(0..<Store.binMaxStack, id: \.self) { Text($0 == 0 ? "Sur l'étagère" : "Niveau \($0 + 1)").tag($0) }
                        }
                        }
                    }
                    let its = store.contentsByBin[b.id] ?? []
                    if !b.isPallet { Section { Button { dismiss(); onMove?() } label: { Label("Déplacer sur une autre case ou étagère…", systemImage: "arrow.up.and.down.and.arrow.left.and.right") } } }
                    Section("Articles (\(its.count))") {
                        if its.isEmpty { Text("Vide").foregroundStyle(.secondary) }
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
                    Section("Nouvel article ici") {
                        TextField("Désignation (ex. Vis M6×20)", text: $newDesignation)
                        TextField("Code article", text: $newCode).textInputAutocapitalization(.characters).autocorrectionDisabled()
                        TextField("Quantité", text: $newQty).keyboardType(.decimalPad)
                        Button { addNew(b) } label: { Label("Ajouter", systemImage: "plus.circle.fill") }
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
                    Section { Button("Supprimer \(b.isPallet ? "la palette" : b.isCarton ? "ce carton" : "ce bac")", role: .destructive) { confirmDelete = true } }
                }
                .navigationTitle(b.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("OK") { store.renameBin(b.id, name.isEmpty ? b.name : name); dismiss() } } }
                .onAppear { name = b.name }
                .confirmationDialog("Supprimer ?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Supprimer (les articles restent sur l'étagère)", role: .destructive) { store.deleteBin(b.id); dismiss() }
                }
            } else {
                ContentUnavailableView("Bac introuvable", systemImage: "tray")
            }
        }
    }

    private func move(_ b: Bin, level: String) {
        if b.isPallet { store.moveBinToLevel(b.id, levelId: level) }
        else if let f = store.freeCell(rack: b.rackId, levelId: level) { store.moveBin(b.id, levelId: level, slot: f.slot, stack: f.stack) }
    }

    private func addNew(_ b: Bin) {
        let q = Double(newQty.replacingOccurrences(of: ",", with: ".")) ?? 1
        store.newItem(designation: newDesignation, code: newCode, qty: q, inBin: b.id)
        newDesignation = ""; newCode = ""; newQty = "1"
    }
}
