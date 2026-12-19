import SwiftUI

/// Redimensionne la pièce (périmètre) de l'étage actif, en mètres.
struct RoomSizeSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var settings: Settings
    @Environment(\.dismiss) private var dismiss
    let floorId: String
    var roomId: String? = nil
    @State private var wText = ""
    @State private var hText = ""

    private var floor: Floor? { store.floor(floorId) }
    private var room: Zone? { floor?.zones.first(where: { $0.type == "room" && (roomId == nil || $0.id == roomId) }) }
    private func num(_ s: String) -> Double? { Double(s.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)) }
    private var wM: Double? { num(wText).flatMap { $0 >= 2 ? $0 : nil } }
    private var hM: Double? { num(hText).flatMap { $0 >= 2 ? $0 : nil } }
    private func units(_ m: Double) -> Double { (m * 100 / settings.unitCm).rounded() }
    private func metres(_ u: Double) -> Double { (u * settings.unitCm / 100 * 10).rounded() / 10 }
    private func fmt(_ v: Double) -> String { String(format: "%g", v).replacingOccurrences(of: ".", with: ",") }

    private var outside: Int {
        guard let f = floor, let r = room, let w = wM, let h = hM else { return 0 }
        let ox = r.x + units(w), oy = r.y + units(h)
        return f.zones.filter { $0.type != "room" && !$0.isPerimeter && ($0.x + $0.w > ox + 0.5 || $0.y + $0.h > oy + 0.5) }.count
    }

    var body: some View {
        SheetScaffold(title: "Taille de la pièce", saveTitle: "Appliquer", canSave: wM != nil && hM != nil, onSave: apply) {
            FormCard(title: "Dimensions", icon: "ruler") {
                FieldRow(label: "Largeur (m)", text: $wText, keyboard: .decimalPad)
                FieldRow(label: "Profondeur (m)", text: $hText, keyboard: .decimalPad)
                if let w = wM, let h = hM {
                    Text("Surface : \(fmt((w * h).rounded())) m²").font(.footnote).foregroundStyle(.secondary)
                } else {
                    Text("Entrez des dimensions d'au moins 2 m.").font(.footnote).foregroundStyle(Theme.warn)
                }
            }
            FormCard(title: "Raccourcis", icon: "wand.and.stars", tint: .purple) {
                Button { fitContent() } label: { Label("Ajuster au contenu (+ 1 m de marge)", systemImage: "arrow.up.left.and.arrow.down.right") }
                HStack(spacing: 8) {
                    ForEach([(10.0, 8.0), (20.0, 15.0), (30.0, 25.0), (40.0, 30.0)], id: \.0) { p in
                        Button("\(Int(p.0))×\(Int(p.1))") { wText = fmt(p.0); hText = fmt(p.1) }
                            .font(.footnote.weight(.semibold)).padding(.horizontal, 10).padding(.vertical, 6)
                            .background(Color.primary.opacity(0.08), in: Capsule())
                    }
                }
            }
            if outside > 0 {
                Label("\(outside) élément(s) dépasseront de la pièce. Ils restent en place : déplacez-les ensuite ou agrandissez la pièce.", systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote).foregroundStyle(Theme.warn).padding(.horizontal, 4)
            }
        }
        .onAppear {
            let w = room?.w ?? floor?.width ?? 0, h = room?.h ?? floor?.height ?? 0
            wText = fmt(metres(w)); hText = fmt(metres(h))
        }
    }

    private func fitContent() {
        guard let f = floor else { return }
        let ox = room?.x ?? 6, oy = room?.y ?? 6
        let others = f.zones.filter { $0.type != "room" && !$0.isPerimeter }
        guard !others.isEmpty else { return }
        let maxX = others.map { $0.x + $0.w }.max() ?? 0, maxY = others.map { $0.y + $0.h }.max() ?? 0
        wText = fmt(metres(maxX - ox) + 1); hText = fmt(metres(maxY - oy) + 1)
    }

    private func apply() {
        guard let w = wM, let h = hM else { return }
        store.setRoomSize(floorId: floorId, w: units(w), h: units(h), roomId: roomId)
        Haptics.success()
        dismiss()
    }
}
