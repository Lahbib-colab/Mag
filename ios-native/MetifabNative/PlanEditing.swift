import SwiftUI

/// Édition d'un élément du plan (mur, porte, escalier, établi…).
struct ZoneEditor: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let zoneId: String
    @State private var label = ""
    @State private var x = ""
    @State private var y = ""
    @State private var w = ""
    @State private var h = ""
    @State private var rot = 0.0
    @State private var height3d = ""
    @State private var connects = ""
    @State private var isEntrance = false
    @State private var loaded = false

    var body: some View {
        if let f = store.zone(zoneId) {
            let z = f.zone
            Form {
                Section("Élément") {
                    TextField("Nom", text: $label)
                    LabeledContent("Type", value: z.type)
                }
                Section("Position et taille") {
                    HStack { Text("X"); TextField("x", text: $x).keyboardType(.decimalPad); Text("Y"); TextField("y", text: $y).keyboardType(.decimalPad) }
                    HStack { Text("Largeur"); TextField("w", text: $w).keyboardType(.decimalPad); Text("Hauteur"); TextField("h", text: $h).keyboardType(.decimalPad) }
                    Picker("Rotation", selection: $rot) { ForEach([0.0, 90, 180, 270], id: \.self) { Text("\(Int($0))°").tag($0) } }
                    TextField("Hauteur 3D (optionnel)", text: $height3d).keyboardType(.decimalPad)
                }
                if z.isConnector {
                    Section("Liaison entre étages") {
                        Picker("Mène à", selection: $connects) {
                            Text("—").tag("")
                            ForEach(store.floors.filter { $0.id != f.floor.id }) { Text($0.name).tag($0.id) }
                        }
                        Text("Un élément miroir est créé automatiquement sur l'étage d'arrivée.").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if z.isConnector || Openings.isDoor(z.type) || z.type == "dockdoor" {
                    Section("Itinéraires") { Toggle("Point de départ des itinéraires sur cet étage", isOn: $isEntrance) }
                }
                Section { Button("Supprimer", role: .destructive) { store.deleteZone(z.id, floorId: f.floor.id); dismiss() } }
            }
            .premiumForm()
            .navigationTitle(z.label)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Enregistrer") { save(z, f.floor) }.fontWeight(.semibold) } }
            .onAppear {
                guard !loaded else { return }; loaded = true
                label = z.label; x = fmt(z.x); y = fmt(z.y); w = fmt(z.w); h = fmt(z.h); rot = [0.0, 90, 180, 270].min { abs($0 - z.rot) < abs($1 - z.rot) } ?? 0
                height3d = z.height3d.map { fmt($0) } ?? ""
                connects = z.connectsToFloorId ?? ""
                isEntrance = f.floor.entranceZoneId == z.id
            }
        }
    }

    private func fmt(_ d: Double) -> String { String(format: "%g", (d * 10).rounded() / 10) }
    private func num(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".")) }

    private func save(_ z0: Zone, _ floor: Floor) {
        var z = z0
        z.label = label.isEmpty ? z.id : label
        z.x = num(x) ?? z.x; z.y = num(y) ?? z.y; z.w = max(2, num(w) ?? z.w); z.h = max(2, num(h) ?? z.h)
        z.rot = rot
        z.height3d = num(height3d)
        z.connectsToFloorId = connects.isEmpty ? nil : connects
        store.updateZone(z, floorId: floor.id)
        store.ensureMirror(of: z, floorId: floor.id)
        if isEntrance { store.setEntrance(z.id, floorId: floor.id) }
        else if floor.entranceZoneId == z.id { store.setEntrance(nil, floorId: floor.id) }
        dismiss()
    }
}

/// Gestion des étages : créer, renommer, supprimer, choisir le point de départ.
struct FloorsSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    @State private var newName = ""
    @State private var pendingDelete: Floor?

    var body: some View {
        NavigationStack {
            List {
                Section("Étages") {
                    ForEach(store.floors) { f in
                        VStack(alignment: .leading, spacing: 6) {
                            TextField("Nom", text: Binding(get: { store.floor(f.id)?.name ?? f.name }, set: { store.renameFloor(f.id, to: $0) }))
                                .font(.headline)
                            let starts = f.zones.filter { $0.isConnector || Openings.isDoor($0.type) || $0.type == "dockdoor" }
                            if !starts.isEmpty {
                                Picker("Départ", selection: Binding(get: { store.floor(f.id)?.entranceZoneId ?? "" }, set: { store.setEntrance($0.isEmpty ? nil : $0, floorId: f.id) })) {
                                    Text("Automatique").tag("")
                                    ForEach(starts) { Text($0.label).tag($0.id) }
                                }.font(.subheadline)
                            }
                            Text("\(f.zones.filter { $0.isRack }.count) racks · \(f.zones.count) éléments").font(.caption).foregroundStyle(.secondary)
                        }
                        .swipeActions { if store.floors.count > 1 { Button(role: .destructive) { pendingDelete = f } label: { Label("Supprimer", systemImage: "trash") } } }
                    }
                }
                Section("Nouvel étage") {
                    TextField("Nom (ex. Mezzanine)", text: $newName)
                    Button { store.addFloor(name: newName.trimmingCharacters(in: .whitespaces)); newName = "" } label: { Label("Créer l'étage", systemImage: "plus") }
                        .disabled(newName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                Section { Text("Pour relier deux étages, ajoutez un escalier ou un monte-charge et choisissez l'étage d'arrivée dans ses réglages.").font(.footnote).foregroundStyle(.secondary) }
            }
            .premiumForm()
            .navigationTitle("Étages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Fermer") { dismiss() } }
            .alert("Supprimer cet étage ?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } })) {
                Button("Supprimer", role: .destructive) { if let f = pendingDelete { store.deleteFloor(f.id) }; pendingDelete = nil }
                Button("Annuler", role: .cancel) { pendingDelete = nil }
            } message: { Text("Les racks et éléments de cet étage seront perdus.") }
        }
    }
}
