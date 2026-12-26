import SwiftUI
import CoreImage.CIFilterBuiltins
import UniformTypeIdentifiers

func qrImage(_ text: String) -> UIImage {
    let f = CIFilter.qrCodeGenerator()
    f.message = Data(text.utf8)
    f.correctionLevel = "M"
    let ctx = CIContext()
    if let out = f.outputImage?.transformed(by: CGAffineTransform(scaleX: 10, y: 10)),
       let cg = ctx.createCGImage(out, from: out.extent) { return UIImage(cgImage: cg) }
    return UIImage()
}

struct LocationsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    @State private var mode = 0
    @State private var search = ""
    @State private var editingItem: Item?
    @State private var addingItem = false
    @State private var addingRack = false
    @State private var showImporter = false
    @State private var importError: String?
    @State private var confirmSample = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("", selection: $mode) {
                    Text("Pièces").tag(1); Text("Racks").tag(0); Text("Stock réel").tag(2)
                }.pickerStyle(.segmented).padding(.horizontal, Theme.margin + 4).padding(.vertical, 10)
                if mode == 0 { racksList } else if mode == 1 { PiecesView() } else { StockReelView() }
            }
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .onAppear { mode = nav.locationsMode }
            .onChange(of: nav.locationsMode) { _, v in mode = v }
            .navigationTitle("Stock")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu {
                        Button { if mode == 0 { addingRack = true } else { addingItem = true } } label: {
                            Label(mode == 0 ? "Nouveau rack" : "Nouvelle pièce", systemImage: "plus")
                        }
                        Divider()
                        Button { showImporter = true } label: { Label("Importer une sauvegarde Metifab (.json)", systemImage: "square.and.arrow.down") }
                        if let url = store.exportURL() { ShareLink(item: url) { Label("Exporter les données", systemImage: "square.and.arrow.up") } }
                        Button(role: .destructive) { confirmSample = true } label: { Label("Charger l'exemple", systemImage: "wand.and.stars") }
                    } label: { Image(systemName: "ellipsis.circle") }
                }
            }
            .sheet(item: $editingItem) { ItemEditor(item: $0) }
            .sheet(isPresented: $addingItem) { ItemEditor(item: nil) }
            .sheet(isPresented: $addingRack) { RackEditor(rack: nil, floorId: store.activeFloorId) }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { res in
                switch res {
                case .success(let url):
                    do { try store.importBackup(from: url) } catch { importError = error.localizedDescription }
                case .failure(let e): importError = e.localizedDescription
                }
            }
            .alert("Import impossible", isPresented: Binding(get: { importError != nil }, set: { if !$0 { importError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(importError ?? "") }
            .alert("Remplacer les données par l'exemple ?", isPresented: $confirmSample) {
                Button("Remplacer", role: .destructive) { store.loadSample() }
                Button("Annuler", role: .cancel) {}
            }
        }
    }

    private var racksList: some View {
        List {
            Section {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Rechercher un rack, une armoire…", text: $search).autocorrectionDisabled()
                }
                .padding(.horizontal, 16).padding(.vertical, 12).background(Theme.card, in: Capsule()).overlay(Capsule().strokeBorder(Theme.hairline, lineWidth: 0.6))
            }.listRowBackground(Color.clear).listRowSeparator(.hidden)
            MissingRacksSection()
            let filled = store.rackContents.mapValues { $0.values.reduce(0) { $0 + $1.count } }
            ForEach(store.floors) { f in
                let found = f.zones.filter { $0.isStorage && (search.isEmpty || $0.id.localizedCaseInsensitiveContains(search) || $0.label.localizedCaseInsensitiveContains(search)) }
                ForEach([true, false], id: \.self) { isRack in
                    let racks = found.filter { $0.isRack == isRack }
                    if !racks.isEmpty { Section(isRack ? f.name : "\(f.name) · armoires, chariots, palettes") {
                        ForEach(racks) { z in
                            NavigationLink { RackDetailView(zoneId: z.id) } label: {
                                let c = store.counts(forRack: z.id)
                                HStack {
                                    Badge(icon: z.storageIcon, color: Theme.rackColor(todo: c.todo, done: c.done, low: c.low), size: 36)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(z.label).font(.headline)
                                        Text("\(z.levels.count) niveau\(z.levels.count > 1 ? "x" : "") · \(filled[z.id] ?? 0) article(s)").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if c.todo > 0 { Text("\(c.todo)").font(.caption.bold()).foregroundStyle(.white).padding(.horizontal, 9).padding(.vertical, 4).background(Theme.accent.gradient, in: Capsule()) }
                                    if c.low > 0 { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                                }
                            }
                        }
                        .premiumRow()
                    } }
                }
            }
        }
        .premiumList()
    }

    private var filteredItems: [Item] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return store.items.filter { q.isEmpty || $0.code.localizedCaseInsensitiveContains(q) || $0.designation.localizedCaseInsensitiveContains(q) || $0.loc.localizedCaseInsensitiveContains(q) }
    }

    private func locColor(_ it: Item) -> Color {
        let unknown: Bool = it.hasLocation && store.match(it.loc) == nil
        return unknown ? Color.orange : Theme.accent
    }

    private var itemsList: some View {
        List {
            ForEach(filteredItems) { it in
                HStack {
                    Button { store.toggleDone(it) } label: {
                        Image(systemName: it.done ? "checkmark.circle.fill" : "circle").foregroundStyle(it.done ? .green : .secondary).font(.title3)
                    }.buttonStyle(.plain)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(it.designation).strikethrough(it.done)
                        Text(it.code).font(.caption.monospaced()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 2) {
                        Text(it.hasLocation ? it.loc : "—").font(.subheadline.monospaced()).foregroundStyle(locColor(it))
                        Text("×" + String(format: "%g", it.qty)).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { editingItem = it }
                .itemSwipes(it)
            }
        }
        .listStyle(.insetGrouped)
        .overlay { if store.items.isEmpty { ContentUnavailableView("Aucune pièce", systemImage: "shippingbox", description: Text("Ajoutez une pièce ou importez votre sauvegarde Metifab.")) } }
    }
}

/// Gestes de balayage pour les articles de la liste ; un code mémorisé peut y être ajouté.
struct EntrySwipes: ViewModifier {
    @EnvironmentObject var store: Store
    let entry: BinEntry
    func body(content: Content) -> some View {
        if let it = entry.item { content.itemSwipes(it) }
        else {
            content.swipeActions(edge: .leading) {
                Button { store.addItem(designation: entry.designation, code: entry.code, loc: entry.loc, qty: 1); Haptics.success() } label: { Label("À récupérer", systemImage: "plus.circle") }.tint(Theme.route)
            }
        }
    }
}

/// Racks désignés par des articles mais absents du plan.
struct MissingRacksSection: View {
    @EnvironmentObject var store: Store
    @State private var list: [Memo.Missing] = []
    @State private var ask = false
    private var names: String {
        let n = list.map { $0.isNew ? $0.id : "\($0.id) (étagère \($0.shelves.joined(separator: ", ")))" }
        return n.prefix(12).joined(separator: ", ") + (n.count > 12 ? " et \(n.count - 12) autres" : "")
    }
    var body: some View {
        Section {
            if !list.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Label("Des articles sont rangés dans des racks absents du plan", systemImage: "exclamationmark.triangle.fill").font(.subheadline.weight(.semibold)).foregroundStyle(Theme.warn)
                    Text(names).font(.footnote.monospaced()).foregroundStyle(.secondary)
                    Button { ask = true } label: { Text("Les créer sur le plan").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
                }
                .padding(.vertical, 4)
            }
        }
        .task(id: store.contentRev) { list = store.missingRacks }
        .alert("Créer sur le plan ?", isPresented: $ask) {
            Button("Créer") { store.createMissingRacks(); Haptics.success() }
            Button("Annuler", role: .cancel) {}
        } message: { Text("\(names)\n\nChaque rack est posé au bout de la rangée de même lettre, ou à une place libre. Vérifiez ensuite sa position dans l'édition du plan.") }
    }
}

// MARK: - Détail d'un rack
struct RackDetailView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    let zoneId: String
    @State private var editing = false
    @State private var addLevel: Level?
    @State private var qrText: String?

    var body: some View {
        if let found = store.zone(zoneId) {
            let z = found.zone
            List {
                Section {
                    LabeledContent("Étage", value: found.floor.name)
                    LabeledContent("Dimensions", value: "\(Int(z.w)) × \(Int(z.h))")
                    Button { nav.legs = []; nav.show(zone: z, on: .plan2D, store: store, floorId: found.floor.id) } label: { Label("Voir sur le plan 2D", systemImage: "map") }
                    Button { nav.legs = []; nav.show(zone: z, on: .plan3D, store: store, floorId: found.floor.id) } label: { Label("Voir en 3D", systemImage: "cube") }
                    Button { route(to: z, floor: found.floor) } label: { Label("Itinéraire jusqu'ici", systemImage: "arrow.triangle.turn.up.right.diamond") }
                    NavigationLink { BinManagerView(zoneId: z.id) } label: { Label(z.isRack ? "Gérer bacs, cartons, palette et étagères" : "Gérer les bacs et cartons", systemImage: "tray.2") }
                    Button { qrText = z.id } label: { Label("QR code", systemImage: "qrcode") }
                }
                .listRowBackground(Theme.card)
                let inside = store.rackContents[z.id] ?? [:]
                ForEach(z.usableLevels.reversed()) { lv in   // comme le vrai rack : E en haut, A en bas
                    Section {
                        let list = inside[lv.id] ?? []
                        if list.isEmpty { Text("Vide").foregroundStyle(.secondary) }
                        ForEach(list) { e in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(e.title).strikethrough(e.item?.done ?? false)
                                    Text(e.code + (store.bin(e.binId).map { " · " + $0.name } ?? "")).font(.caption.monospaced()).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Spacer()
                                if let it = e.item { Text("×" + String(format: "%g", it.qty)).foregroundStyle(.secondary) }
                                else { Label("Mémorisé", systemImage: "bookmark.fill").font(.caption).foregroundStyle(.purple) }
                            }
                            .modifier(EntrySwipes(entry: e))
                        }
                    } header: {
                        HStack {
                            Text(lv.label)
                            Spacer()
                            Button { qrText = lv.label } label: { Image(systemName: "qrcode") }
                            Button { addLevel = lv } label: { Image(systemName: "plus.circle") }
                        }
                    }
                }
                let loose = inside[""] ?? []
                if !loose.isEmpty {
                    Section("Sans niveau précis") {
                        ForEach(loose) { it in Text("\(it.title) — \(it.loc)") }
                    }
                }
            }
            .scrollContentBackground(.hidden).background(AppBackground())
            .navigationTitle(z.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Modifier") { editing = true } }
            .sheet(isPresented: $editing) { RackEditor(rack: z, floorId: found.floor.id) }
            .sheet(item: $addLevel) { lv in ItemEditor(item: nil, presetLoc: lv.label) }
            .sheet(item: Binding(get: { qrText.map { QRItem(text: $0) } }, set: { qrText = $0?.text })) { QRSheet(text: $0.text) }
        } else {
            ContentUnavailableView("Emplacement introuvable", systemImage: "questionmark.folder")
        }
    }

    private func route(to z: Zone, floor: Floor) {
        nav.route(to: ZoneMatch(zone: z, floor: floor, level: nil), label: z.label, store: store)
    }
}

struct QRItem: Identifiable { var text: String; var id: String { text } }

struct QRSheet: View {
    let text: String
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            VStack(spacing: 20) {
                Image(uiImage: qrImage(text)).interpolation(.none).resizable().scaledToFit().frame(width: 260, height: 260)
                    .padding(16).background(.white, in: RoundedRectangle(cornerRadius: 18))
                Text(text).font(.title.bold().monospaced())
                Text("Imprimez ce QR et collez-le sur l'étagère : scanné dans l'onglet Scan, il ouvre l'emplacement.")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal)
                ShareLink(item: Image(uiImage: qrImage(text)), preview: SharePreview("QR \(text)", image: Image(uiImage: qrImage(text)))) {
                    Label("Partager / imprimer", systemImage: "square.and.arrow.up")
                }
            }
            .padding()
            .navigationTitle("QR code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Fermer") { dismiss() } }
        }
    }
}

// MARK: - Édition d'une pièce
struct ItemEditor: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var odoo: Odoo
    @Environment(\.dismiss) var dismiss
    var item: Item?
    var presetCode: String = ""
    var presetLoc: String = ""
    @State private var designation = ""
    @State private var code = ""
    @State private var loc = ""
    @State private var qty = 1.0
    @State private var loaded = false
    @State private var consume = false
    @State private var lookupMsg: String?
    @State private var confirmDelete = false

    var body: some View {
        SheetScaffold(title: item == nil ? "Nouvelle pièce" : "Modifier la pièce", canSave: !(designation.isEmpty && code.isEmpty), onSave: save) {
            FormCard(title: "Pièce", icon: "shippingbox.fill") {
                FieldRow(label: "Désignation", text: $designation, placeholder: "Ex. Roulement 6204")
                FieldRow(label: "Code / référence", text: $code, placeholder: "Ex. RLT-6204", caps: true, mono: true)
                if odoo.isConfigured && !code.isEmpty {
                    Button { Task { await lookup() } } label: { Label("Renseigner depuis Odoo", systemImage: "arrow.down.doc") }
                        .buttonStyle(.bordered).controlSize(.small)
                    if let m = lookupMsg { Text(m).font(.caption).foregroundStyle(.secondary) }
                }
            }
            FormCard(title: "Quantité", icon: "number", tint: Theme.route) {
                QtyStepper(value: $qty, step: 1)
                if let i = item, let o = i.odooQty {
                    HStack {
                        Label("Stock Odoo : \(odoo.fmt(o))", systemImage: "externaldrive.connected.to.line.below").font(.footnote.weight(.semibold))
                            .foregroundStyle(o == qty ? Theme.route : Theme.warn)
                        Spacer()
                        if o != qty { Button("Aligner") { qty = o }.buttonStyle(.bordered).controlSize(.small) }
                    }
                }
                if item != nil && odoo.isConfigured {
                    PrimaryButton(title: "Consommer dans Odoo", icon: "minus.circle.fill", tint: Theme.highlight) { consume = true }
                }
            }
            FormCard(title: "Emplacement", icon: "mappin.and.ellipse", tint: Theme.highlight) {
                LocationPicker(loc: $loc)
            }
            if let item = item {
                Button(role: .destructive) { confirmDelete = true } label: {
                    Label("Supprimer la pièce", systemImage: "trash").frame(maxWidth: .infinity).padding(.vertical, 12)
                }.buttonStyle(.bordered).tint(.red)
                .confirmationDialog("Supprimer cette pièce ?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Supprimer", role: .destructive) { if capOld { store.delete(item); dismiss() } else { dismiss(); store.deleteAfterDismiss(item) } }
                }
            }
        }
        .sheet(isPresented: $consume) { if let i = item { ConsumeSheet(itemId: i.id) } }
        .onAppear {
            guard !loaded else { return }; loaded = true
            if let i = item { designation = i.designation; code = i.code; loc = i.hasLocation ? i.loc : ""; qty = i.qty }
            else { code = presetCode; loc = presetLoc }
        }
    }

    private func lookup() async {
        do {
            if let p = try await odoo.product(code: code) {
                if designation.isEmpty { designation = p.name }
                lookupMsg = "Trouvé : \(p.name) — \(odoo.fmt(p.onHand)) en stock."
            } else { lookupMsg = "Aucun article Odoo avec ce code." }
        } catch { lookupMsg = error.localizedDescription }
    }

    private func save() {
        let l = loc.trimmingCharacters(in: .whitespaces).uppercased()
        if var i = item { i.designation = designation; i.code = code; i.loc = l.isEmpty ? "—" : l; i.qty = qty; store.update(i) }
        else { store.addItem(designation: designation, code: code, loc: l, qty: qty) }
        Haptics.success(); dismiss()
    }
}

// MARK: - Édition d'un rack
struct RackEditor: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    var rack: Zone?
    var floorId: String
    @State private var id = ""
    @State private var x = "10"
    @State private var y = "10"
    @State private var w = "6"
    @State private var h = "18"
    @State private var levelsText = "A,B,C,D,E"
    @State private var rot = 0.0
    @State private var floor = ""
    @State private var loaded = false
    @State private var error: String?
    @State private var confirmDelete = false

    private var previewLevels: [Level] {
        let lv = levelsText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).uppercased() }.filter { !$0.isEmpty }
        return lv.map { Level(id: $0, label: id.uppercased() + $0) }
    }

    var body: some View {
        SheetScaffold(title: rack == nil ? "Nouveau rack" : "Modifier · \(rack?.storageWord ?? "")", canSave: !id.isEmpty, onSave: save) {
            FormCard(title: "Identité", icon: "square.grid.3x3.fill") {
                FieldRow(label: "Identifiant", text: $id, placeholder: "Ex. A01", caps: true, mono: true, disabled: rack?.isRack == true)
                if rack?.isRack == false { Text("Ce code est l'emplacement : « \(id.uppercased())\(previewLevels.first?.id ?? "A") ». Si vous le changez, les articles déjà rangés suivent.").font(.caption).foregroundStyle(.secondary) }
                if rack == nil {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Étage").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) { HStack { ForEach(store.floors) { f in Chip(text: f.name, selected: floor == f.id) { floor = f.id } } } }
                    }
                }
            }
            if rack?.isFlatbed != true { FormCard(title: "Niveaux", icon: "square.stack.3d.up.fill", tint: Theme.highlight) {
                HStack(alignment: .top, spacing: 14) {
                    RackElevationView(rack: Zone(id: id.isEmpty ? "?" : id.uppercased(), x: 0, y: 0, w: 10, h: 10, levels: previewLevels), levelId: nil, pulse: false)
                        .frame(width: 86, height: min(170, CGFloat(max(3, previewLevels.count)) * 28 + 12))
                    VStack(alignment: .leading, spacing: 8) {
                        FieldRow(label: "Niveaux (A = bas)", text: $levelsText, placeholder: "A,B,C,D,E", caps: true, mono: true)
                        Text("\(previewLevels.count) niveau(x) — codes \(previewLevels.first?.label ?? "")…\(previewLevels.last?.label ?? "")").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } }
            FormCard(title: "Position sur le plan", icon: "ruler", tint: Theme.route) {
                HStack(spacing: 10) { FieldRow(label: "X", text: $x, keyboard: .decimalPad); FieldRow(label: "Y", text: $y, keyboard: .decimalPad) }
                HStack(spacing: 10) { FieldRow(label: "Largeur", text: $w, keyboard: .decimalPad); FieldRow(label: "Hauteur", text: $h, keyboard: .decimalPad) }
                if rack?.isRack == false { Picker("Rotation", selection: $rot) { ForEach([0.0, 90, 180, 270], id: \.self) { Text("\(Int($0))°").tag($0) } }.pickerStyle(.segmented) }
            }
            if let e = error { Label(e, systemImage: "exclamationmark.triangle.fill").font(.footnote).foregroundStyle(.red) }
            if let r = rack {
                Button(role: .destructive) { confirmDelete = true } label: {
                    Label("Supprimer", systemImage: "trash").frame(maxWidth: .infinity).padding(.vertical, 12)
                }.buttonStyle(.bordered).tint(.red)
                .confirmationDialog("Supprimer cet élément ?", isPresented: $confirmDelete, titleVisibility: .visible) {
                    Button("Supprimer", role: .destructive) { store.deleteZone(r.id, floorId: floorId); dismiss() }
                }
            }
        }
        .onAppear {
            guard !loaded else { return }; loaded = true
            floor = floorId
            if let r = rack {
                id = r.id; x = fmt(r.x); y = fmt(r.y); w = fmt(r.w); h = fmt(r.h)
                levelsText = r.levels.map { $0.id }.joined(separator: ",")
                rot = [0.0, 90, 180, 270].min { abs($0 - r.rot) < abs($1 - r.rot) } ?? 0
            }
        }
    }

    private func fmt(_ d: Double) -> String { String(format: "%g", (d * 10).rounded() / 10) }
    private func num(_ s: String, _ d: Double) -> Double { Double(s.replacingOccurrences(of: ",", with: ".")) ?? d }

    private func save() {
        let ident = id.trimmingCharacters(in: .whitespaces).uppercased()
        let lv = levelsText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).uppercased() }.filter { !$0.isEmpty }
        let opened = Set((rack?.levels ?? []).filter { $0.open }.map { $0.id })
        let levels = lv.map { Level(id: $0, label: ident + $0, open: opened.contains($0)) }
        if var r = rack {
            if ident != r.id {      // armoire, chariot ou palette : nouveau code
                if ident.uppercased() != r.id.uppercased(), store.rackIdExists(ident) { error = "Cet identifiant existe déjà."; return }
                if ident.isEmpty || !ident.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "-" || $0 == "_" }) { error = "Lettres, chiffres et tirets uniquement."; return }
                store.renameStorage(r.id, to: ident)
                guard let n = store.zone(ident)?.zone else { return }
                r = n
            }
            if !r.isRack { r.rot = rot }
            r.x = num(x, r.x); r.y = num(y, r.y); r.w = max(3, num(w, r.w)); r.h = max(3, num(h, r.h)); if !levels.isEmpty { r.levels = levels }
            store.updateZone(r, floorId: floorId)
        } else {
            if store.rackIdExists(ident) { error = "Cet identifiant existe déjà."; return }
            store.addRack(Zone(id: ident, x: num(x, 10), y: num(y, 10), w: max(3, num(w, 6)), h: max(3, num(h, 18)), levels: levels), floorId: floor)
        }
        Haptics.success(); dismiss()
    }
}
