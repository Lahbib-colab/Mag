import SwiftUI

// MARK: - Composants de formulaire premium
struct FormCard<Content: View>: View {
    var title: String
    var icon: String
    var tint: Color = Theme.accent
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                IconTile(systemName: icon, color: tint).frame(width: 30, height: 30)
                Text(title.uppercased()).font(.caption.weight(.bold)).tracking(0.8).foregroundStyle(.secondary)
                Spacer()
            }
            content
        }
        .padding(16)
        .glass(24)
    }
}

struct FieldRow: View {
    var label: String
    @Binding var text: String
    var placeholder = ""
    var keyboard: UIKeyboardType = .default
    var caps = false
    var mono = false
    var disabled = false
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            TextField(placeholder.isEmpty ? label : placeholder, text: $text)
                .keyboardType(keyboard)
                .textInputAutocapitalization(caps ? .characters : ((keyboard == .URL || keyboard == .emailAddress) ? .never : .sentences))
                .autocorrectionDisabled(caps || mono)
                .font(mono ? .body.monospaced() : .body)
                .disabled(disabled)
                .padding(.horizontal, 14).padding(.vertical, 12)
                .background(Color.primary.opacity(disabled ? 0.03 : 0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.7))
        }
    }
}

struct QtyStepper: View {
    @Binding var value: Double
    var step = 1.0
    var unit = ""
    var minValue = 0.0
    var body: some View {
        HStack(spacing: 14) {
            roundButton("minus") { value = max(minValue, value - step) }
            VStack(spacing: 0) {
                Text(String(format: "%g", (value * 100).rounded() / 100)).font(.system(size: 34, weight: .bold, design: .rounded)).monospacedDigit()
                    .contentTransition(.numericText())
                if !unit.isEmpty { Text(unit).font(.caption).foregroundStyle(.secondary) }
            }.frame(maxWidth: .infinity)
            roundButton("plus") { value += step }
        }
        .animation(.snappy, value: value)
    }
    private func roundButton(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tick(); action() } label: {
            Image(systemName: icon).font(.system(size: 18, weight: .bold)).frame(width: 48, height: 48)
                .background(Color.primary.opacity(0.09), in: Circle()).overlay(Circle().strokeBorder(Color.primary.opacity(0.12)))
        }.buttonStyle(.plain)
    }
}

struct Chip: View {
    var text: String
    var selected: Bool
    var tint: Color = Theme.accent
    var action: () -> Void
    var body: some View {
        Button { Haptics.tick(); action() } label: {
            Text(text).font(.subheadline.weight(.semibold)).padding(.horizontal, 14).padding(.vertical, 8)
                .foregroundStyle(selected ? Color.white : Color.primary.opacity(0.85))
                .background { Capsule().fill(selected ? AnyShapeStyle(tint.gradient) : AnyShapeStyle(Color.primary.opacity(0.08))) }
                .overlay(Capsule().strokeBorder(Color.primary.opacity(selected ? 0 : 0.10), lineWidth: 0.7))
        }.buttonStyle(.plain)
    }
}

struct PrimaryButton: View {
    var title: String
    var icon: String? = nil
    var tint: Color = Theme.accent
    var busy = false
    var disabled = false
    var action: () -> Void
    var body: some View {
        Button { Haptics.tap(); action() } label: {
            HStack(spacing: 8) {
                if busy { ProgressView().tint(.white) } else if let i = icon { Image(systemName: i) }
                Text(title).fontWeight(.semibold)
            }
            .frame(maxWidth: .infinity).padding(.vertical, 15)
            .foregroundStyle(.white)
            .background(tint.gradient.opacity(disabled ? 0.35 : 1), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: tint.opacity(disabled ? 0 : 0.35), radius: 12, y: 6)
        }
        .buttonStyle(.plain).disabled(disabled || busy)
    }
}

/// Cadre commun des feuilles de formulaire : fond animé, défilement, boutons Annuler / Enregistrer.
struct SheetScaffold<Content: View>: View {
    var title: String
    var saveTitle = "Enregistrer"
    var canSave = true
    var onSave: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @ViewBuilder var content: Content
    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) { content }.padding(.horizontal, 14).padding(.vertical, 10)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(AppBackground())
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Annuler") { dismiss() } }
                if let onSave = onSave {
                    ToolbarItem(placement: .confirmationAction) { Button(saveTitle) { onSave() }.fontWeight(.semibold).disabled(!canSave) }
                }
            }
        }
        .presentationDragIndicator(.visible)
    }
}

extension View {
    /// Habille un Form standard : fond de l'app, sections en verre.
    func premiumForm() -> some View {
        self.scrollContentBackground(.hidden).background(AppBackground())
            .listRowBackground(Color.primary.opacity(0.06))
    }
}

// MARK: - Sélecteur d'emplacement : étage → rack → niveau, avec aperçu de face
struct LocationPicker: View {
    @EnvironmentObject var store: Store
    @Binding var loc: String
    @State private var floorId = ""
    @State private var rackId = ""

    private var racks: [Zone] {
        (store.floor(floorId)?.zones ?? []).filter { $0.isStorage }.sorted { ($0.isRack ? 0 : 1, $0.id) < ($1.isRack ? 0 : 1, $1.id) }
    }
    private var rack: Zone? { racks.first(where: { $0.id == rackId }) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if store.floors.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(store.floors) { f in Chip(text: f.name, selected: f.id == floorId) { floorId = f.id; rackId = racks.first?.id ?? "" } } }
                }
            }
            if racks.isEmpty {
                Text("Aucun rack, armoire, chariot ni palette sur cet étage — saisissez l'emplacement à la main.").font(.footnote).foregroundStyle(.secondary)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack { ForEach(racks) { r in Chip(text: r.label, selected: r.id == rackId, tint: Theme.accent) { rackId = r.id; if let f = r.levels.first { loc = f.label } } } }
                }
            }
            if let r = rack, !r.levels.isEmpty {
                HStack(alignment: .top, spacing: 14) {
                    RackElevationView(rack: r, levelId: r.levels.first(where: { $0.label == loc.uppercased() })?.id, pulse: true)
                        .frame(width: 90, height: min(170, CGFloat(max(3, r.levels.count)) * 28 + 12))
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Niveau").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 64), spacing: 8)], alignment: .leading, spacing: 8) {
                            ForEach(r.usableLevels.reversed()) { lv in
                                Chip(text: String(lv.label.suffix(max(1, lv.label.count - r.id.count))), selected: lv.label == loc.uppercased(), tint: Theme.highlight) { loc = lv.label }
                            }
                        }
                    }
                }
            }
            FieldRow(label: "Code emplacement", text: $loc, placeholder: "Ex. A01B", caps: true, mono: true)
            if let m = store.match(loc) {
                Label("\(m.zone.label) · \(m.floor.name)", systemImage: "checkmark.seal.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.route)
            } else if !loc.isEmpty {
                Label("Emplacement inconnu du plan", systemImage: "exclamationmark.triangle.fill").font(.footnote.weight(.semibold)).foregroundStyle(Theme.warn)
            }
        }
        .onAppear { sync() }
    }

    private func sync() {
        if let m = store.match(loc) { floorId = m.floor.id; rackId = m.zone.id }
        else { floorId = store.activeFloorId.isEmpty ? (store.floors.first?.id ?? "") : store.activeFloorId; rackId = racks.first?.id ?? "" }
    }
}
