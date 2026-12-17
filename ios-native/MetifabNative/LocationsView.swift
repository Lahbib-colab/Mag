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
                    Text("Racks").tag(0); Text("Pièces").tag(1)
                }.pickerStyle(.segmented).padding()
                if mode == 0 { racksList } else { itemsList }
            }
            .scrollContentBackground(.hidden)
            .background(AppBackground())
            .onAppear { mode = nav.locationsMode }
            .onChange(of: nav.locationsMode) { _, v in mode = v }
            .navigationTitle("Stock")
            .searchable(text: $search, prompt: mode == 0 ? "Rechercher un rack" : "Code, désignation, emplacement")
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
            ForEach(store.floors) { f in
                let racks = f.zones.filter { $0.isRack && (search.isEmpty || $0.id.localizedCaseInsensitiveContains(search) || $0.label.localizedCaseInsensitiveContains(search)) }
                if !racks.isEmpty {
                    Section(f.name) {
                        ForEach(racks) { z in
                            NavigationLink { RackDetailView(zoneId: z.id) } label: {
                                let c = store.counts(forRack: z.id)
                                HStack {
                                    Image(systemName: "square.stack.3d.up").foregroundStyle(Theme.rackColor(todo: c.todo, done: c.done, low: c.low))
                                    VStack(alignment: .leading) {
                                        Text(z.label).font(.headline)
                                        Text("\(z.levels.count) niveaux").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if c.todo > 0 { Text("\(c.todo)").font(.caption.bold()).padding(.horizontal, 8).padding(.vertical, 3).background(Theme.accent, in: Capsule()) }
                                    if c.low > 0 { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange) }
                                }
                            }
                        }
                    }
                }
            }
        }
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
                .swipeActions { Button(role: .destructive) { store.delete(it) } label: { Label("Supprimer", systemImage: "trash") } }
            }
        }
        .overlay { if store.items.isEmpty { ContentUnavailableView("Aucune pièce", systemImage: "shippingbox", description: Text("Ajoutez une pièce ou importez votre sauvegarde Metifab.")) } }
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
                    Button { route(to: z, floor: found.floor) } label: { Label("Itinéraire jusqu'à ce rack", systemImage: "arrow.triangle.turn.up.right.diamond") }
                    Button { qrText = z.id } label: { Label("QR code du rack", systemImage: "qrcode") }
                }
                ForEach(z.levels) { lv in
                    Section {
                        let list = store.items(inRack: z.id).filter { store.match($0.loc)?.level?.id == lv.id }
                        if list.isEmpty { Text("Vide").foregroundStyle(.secondary) }
                        ForEach(list) { it in
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(it.designation).strikethrough(it.done)
                                    Text(it.code).font(.caption.monospaced()).foregroundStyle(.secondary)
                                }
                                Spacer(); Text("×" + String(format: "%g", it.qty)).foregroundStyle(.secondary)
                            }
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
                let loose = store.items(inRack: z.id).filter { store.match($0.loc)?.level == nil }
                if !loose.isEmpty {
                    Section("Sans niveau précis") {
                        ForEach(loose) { it in Text("\(it.designation) — \(it.loc)") }
                    }
                }
            }
            .navigationTitle(z.label)
            .toolbar { Button("Modifier") { editing = true } }
            .sheet(isPresented: $editing) { RackEditor(rack: z, floorId: found.floor.id) }
            .sheet(item: $addLevel) { lv in ItemEditor(item: nil, presetLoc: lv.label) }
            .sheet(item: Binding(get: { qrText.map { QRItem(text: $0) } }, set: { qrText = $0?.text })) { QRSheet(text: $0.text) }
        } else {
            ContentUnavailableView("Rack introuvable", systemImage: "questionmark.folder")
        }
    }

    private func route(to z: Zone, floor: Floor) {
        let startFloor = store.activeFloor ?? floor
        let start = RoutePosition(floorId: startFloor.id, point: Router.entrance(of: startFloor))
        nav.legs = Router.legs(floors: store.floors, from: start, toZone: z, onFloor: floor.id, label: z.label)
        nav.highlightZoneId = z.id; nav.highlightLabel = z.label
        store.activeFloorId = nav.legs.first?.floorId ?? floor.id
        nav.tab = .plan2D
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
    @Environment(\.dismiss) var dismiss
    var item: Item?
    var presetCode: String = ""
    var presetLoc: String = ""
    @State private var designation = ""
    @State private var code = ""
    @State private var loc = ""
    @State private var qty = "1"
    @State private var loaded = false

    private var allLocs: [String] {
        store.allRacks.flatMap { r in r.zone.levels.isEmpty ? [r.zone.id] : r.zone.levels.map { $0.label } }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Pièce") {
                    TextField("Désignation", text: $designation)
                    TextField("Code", text: $code).textInputAutocapitalization(.characters).autocorrectionDisabled()
                    TextField("Quantité", text: $qty).keyboardType(.decimalPad)
                }
                Section("Emplacement") {
                    TextField("Ex. A01B", text: $loc).textInputAutocapitalization(.characters).autocorrectionDisabled()
                    if let m = store.match(loc) { Label("\(m.zone.label) · \(m.floor.name)", systemImage: "checkmark.circle").foregroundStyle(.green) }
                    else if !loc.isEmpty { Label("Emplacement inconnu du plan", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                    Picker("Choisir dans le plan", selection: $loc) {
                        Text("—").tag("")
                        ForEach(allLocs, id: \.self) { Text($0).tag($0) }
                    }
                }
                if let item = item {
                    Section { Button("Supprimer la pièce", role: .destructive) { store.delete(item); dismiss() } }
                }
            }
            .navigationTitle(item == nil ? "Nouvelle pièce" : "Modifier")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { save() }.disabled(designation.isEmpty && code.isEmpty) }
            }
            .onAppear {
                guard !loaded else { return }; loaded = true
                if let i = item { designation = i.designation; code = i.code; loc = i.hasLocation ? i.loc : ""; qty = String(format: "%g", i.qty) }
                else { code = presetCode; loc = presetLoc }
            }
        }
    }

    private func save() {
        let q = Double(qty.replacingOccurrences(of: ",", with: ".")) ?? 1
        let l = loc.trimmingCharacters(in: .whitespaces).uppercased()
        if var i = item { i.designation = designation; i.code = code; i.loc = l.isEmpty ? "—" : l; i.qty = q; store.update(i) }
        else { store.addItem(designation: designation, code: code, loc: l, qty: q) }
        dismiss()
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
    @State private var w = "28"
    @State private var h = "48"
    @State private var levelsText = "A,B,C,D,E"
    @State private var floor = ""
    @State private var loaded = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Identité") {
                    TextField("Identifiant (ex. A01)", text: $id).textInputAutocapitalization(.characters).autocorrectionDisabled().disabled(rack != nil)
                    if rack == nil {
                        Picker("Étage", selection: $floor) { ForEach(store.floors) { Text($0.name).tag($0.id) } }
                    }
                    TextField("Niveaux (séparés par des virgules)", text: $levelsText).textInputAutocapitalization(.characters).autocorrectionDisabled()
                }
                Section("Position sur le plan") {
                    HStack { Text("X"); TextField("x", text: $x).keyboardType(.decimalPad); Text("Y"); TextField("y", text: $y).keyboardType(.decimalPad) }
                    HStack { Text("Largeur"); TextField("w", text: $w).keyboardType(.decimalPad); Text("Hauteur"); TextField("h", text: $h).keyboardType(.decimalPad) }
                }
                if let e = error { Text(e).foregroundStyle(.red) }
                if let r = rack {
                    Section { Button("Supprimer le rack", role: .destructive) { store.deleteZone(r.id, floorId: floorId); dismiss() } }
                }
            }
            .navigationTitle(rack == nil ? "Nouveau rack" : "Modifier le rack")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { save() }.disabled(id.isEmpty) }
            }
            .onAppear {
                guard !loaded else { return }; loaded = true
                floor = floorId
                if let r = rack {
                    id = r.id; x = fmt(r.x); y = fmt(r.y); w = fmt(r.w); h = fmt(r.h)
                    levelsText = r.levels.map { $0.id }.joined(separator: ",")
                }
            }
        }
    }

    private func fmt(_ d: Double) -> String { String(format: "%g", (d * 10).rounded() / 10) }
    private func num(_ s: String, _ d: Double) -> Double { Double(s.replacingOccurrences(of: ",", with: ".")) ?? d }

    private func save() {
        let ident = id.trimmingCharacters(in: .whitespaces).uppercased()
        let lv = levelsText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).uppercased() }.filter { !$0.isEmpty }
        let levels = lv.map { Level(id: $0, label: ident + $0) }
        if var r = rack {
            r.x = num(x, r.x); r.y = num(y, r.y); r.w = max(8, num(w, r.w)); r.h = max(8, num(h, r.h)); r.levels = levels
            store.updateZone(r, floorId: floorId)
        } else {
            if store.rackIdExists(ident) { error = "Cet identifiant existe déjà."; return }
            store.addRack(Zone(id: ident, x: num(x, 10), y: num(y, 10), w: max(8, num(w, 28)), h: max(8, num(h, 48)), levels: levels), floorId: floor)
        }
        dismiss()
    }
}
