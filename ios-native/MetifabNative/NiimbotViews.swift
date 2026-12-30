import SwiftUI

// MARK: - Formats d'étiquettes (points/mm selon la résolution, largeur limitée à la tête d'impression)
struct NiimbotSize: Identifiable, Hashable {
    let id: Int
    let wmm: Int, hmm: Int
    var name: String { "\(wmm) × \(hmm) mm" }
    static var ppm: Double { Double(NiimbotProtocol.dpi) / 25.4 }
    var px: CGSize {
        CGSize(width: min(Double(NiimbotProtocol.headWidthPx), (Double(wmm) * Self.ppm).rounded()), height: (Double(hmm) * Self.ppm).rounded())
    }
    static let all: [NiimbotSize] = [
        .init(id: 0, wmm: 50, hmm: 30), .init(id: 1, wmm: 40, hmm: 30), .init(id: 2, wmm: 50, hmm: 20),
        .init(id: 3, wmm: 40, hmm: 20), .init(id: 4, wmm: 30, hmm: 20), .init(id: 5, wmm: 50, hmm: 50), .init(id: 6, wmm: 40, hmm: 60),
    ]
}

/// Étiquette centrée et remplie : QR à gauche, code en gras, désignation, emplacement en pastille noire.
struct NiimbotLabelView: View {
    let item: Item
    let size: CGSize
    var body: some View {
        let m = CGFloat(NiimbotSize.ppm)               // pixels par mm
        let pad = 2.4 * m
        let side = min(size.height - pad * 2, size.width * 0.46)
        let hasLoc = item.loc != "—" && !item.loc.isEmpty
        HStack(alignment: .center, spacing: 3 * m) {
            Image(uiImage: qrImage(item.code)).interpolation(.none).resizable().scaledToFit().frame(width: side, height: side)
            VStack(alignment: .leading, spacing: 1.2 * m) {
                Text(item.code).font(.system(size: 4.8 * m, weight: .heavy, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.4)
                Text(item.designation).font(.system(size: 3.5 * m, weight: .semibold)).lineLimit(side > 12 * m ? 3 : 2).minimumScaleFactor(0.7)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if hasLoc {
                    Text(item.loc).font(.system(size: 4.6 * m, weight: .heavy, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.5)
                        .foregroundStyle(.white).padding(.horizontal, 2 * m).padding(.vertical, 0.8 * m)
                        .background(Color.black, in: RoundedRectangle(cornerRadius: 1.2 * m))
                }
            }
            .frame(maxWidth: .infinity, minHeight: side, maxHeight: side, alignment: .topLeading)
        }
        .padding(.horizontal, pad)
        .frame(width: size.width, height: size.height, alignment: .center)
        .foregroundStyle(.black)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }
}

enum NiimbotRender {
    @MainActor static func image(for item: Item, size: CGSize, rotate: Bool) -> UIImage? {
        let r = ImageRenderer(content: NiimbotLabelView(item: item, size: size))
        r.scale = 1
        guard let img = r.uiImage else { return nil }
        return rotate ? rotated(img) : img
    }

    @MainActor static func checklist(_ lines: [String], rows: Int, size: CGSize, rotate: Bool) -> UIImage? {
        let r = ImageRenderer(content: NiimbotChecklistView(lines: lines, rows: rows, size: size))
        r.scale = 1
        guard let img = r.uiImage else { return nil }
        return rotate ? rotated(img) : img
    }

    static func rotated(_ img: UIImage) -> UIImage {
        let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = true
        let sz = CGSize(width: img.size.height, height: img.size.width)
        return UIGraphicsImageRenderer(size: sz, format: f).image { c in
            UIColor.white.setFill(); c.fill(CGRect(origin: .zero, size: sz))
            c.cgContext.translateBy(x: sz.width, y: 0); c.cgContext.rotate(by: .pi / 2)
            img.draw(at: .zero)
        }
    }
}

/// Étiquette « liste à cocher » : un tableau, une référence par ligne, une case à cocher à droite.
struct NiimbotChecklistView: View {
    /// Références de cette étiquette ; les lignes restantes sont vides (saisie à la main).
    let lines: [String]
    let rows: Int
    let size: CGSize
    private var m: CGFloat { CGFloat(NiimbotSize.ppm) }
    private var line: CGFloat { max(2, (0.35 * m).rounded()) }
    private var w: CGFloat { size.width - 6 * m }
    private var h: CGFloat { size.height - 5 * m }
    private var rowH: CGFloat { (h - line) / CGFloat(rows) }
    private var box: CGFloat { min(w * 0.22, max(rowH * 1.4, 6 * m)) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            Color.white
            horizontals
            verticals
            texts
        }
        .frame(width: w, height: h, alignment: .topLeading)
        .frame(width: size.width, height: size.height)
        .foregroundStyle(Color.black)
        .background(Color.white)
        .environment(\.colorScheme, .light)
    }

    private var horizontals: some View {
        ForEach(0...rows, id: \.self) { (r: Int) in
            Color.black.frame(width: w, height: line).offset(x: 0, y: CGFloat(r) * rowH)
        }
    }

    private var verticals: some View {
        let xs: [CGFloat] = [0, w - box - line, w - line]
        return ForEach(0..<3, id: \.self) { (i: Int) in
            Color.black.frame(width: line, height: h).offset(x: xs[i], y: 0)
        }
    }

    private var texts: some View {
        let shown: [String] = Array(lines.prefix(rows))
        return ForEach(shown.indices, id: \.self) { (r: Int) in cell(shown[r], row: r) }
    }

    private func cell(_ text: String, row: Int) -> some View {
        let fontSize: CGFloat = min(rowH * 0.66, 5.5 * m)
        let width: CGFloat = w - box - line * 2 - m
        let x: CGFloat = line + m / 2
        let y: CGFloat = CGFloat(row) * rowH + line
        return Text(text)
            .font(.system(size: fontSize, weight: .medium))
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .frame(width: width, height: rowH - line)
            .offset(x: x, y: y)
    }
}

// MARK: - Connexion à l'imprimante
struct NiimbotConnectView: View {
    @EnvironmentObject var printer: NiimbotPrinter
    @AppStorage("niimbotSize") private var sizeId = 0
    @AppStorage("niimbotDensity") private var density = 3
    @AppStorage("niimbotRotate") private var rotate = false
    @AppStorage("niimbotDPI") private var dpi = 300
    @State private var testing = false
    @State private var result: String?

    var body: some View {
        SheetScaffold(title: "Imprimante Niimbot") {
            FormCard(title: "Connexion", icon: "printer.dotmatrix", tint: printer.isConnected ? Theme.route : Theme.accent) {
                HStack(spacing: 10) {
                    Circle().fill(printer.isConnected ? Color.green : (printer.state == .idle ? Color.gray : Color.orange)).frame(width: 10, height: 10)
                    Text(printer.status).font(.subheadline.weight(.semibold))
                    Spacer()
                    if printer.state == .scanning || printer.state == .connecting { ProgressView() }
                }
                if let e = printer.lastError { Text(e).font(.footnote).foregroundStyle(Theme.warn) }
                if printer.isConnected {
                    PrimaryButton(title: "Déconnecter", icon: "bolt.slash", tint: .gray) { printer.disconnect() }
                } else {
                    if printer.hasLast {
                        PrimaryButton(title: "Reconnecter la dernière imprimante", icon: "arrow.triangle.2.circlepath", busy: printer.state == .connecting) { printer.reconnectLast() }
                    }
                    PrimaryButton(title: printer.state == .scanning ? "Recherche…" : "Rechercher une imprimante", icon: "dot.radiowaves.left.and.right", tint: printer.hasLast ? .gray : Theme.accent, busy: printer.state == .scanning) { printer.startScan() }
                }
                Text("Allumez la B1 (voyant fixe), puis touchez « Rechercher ». Elle ne doit pas être connectée à l'app Niimbot en même temps.").font(.footnote).foregroundStyle(.secondary)
            }
            if !printer.found.isEmpty && !printer.isConnected {
                FormCard(title: "Imprimantes détectées", icon: "list.bullet", tint: Theme.route) {
                    ForEach(printer.found) { f in
                        Button { printer.connect(f) } label: {
                            HStack {
                                Image(systemName: "printer.fill")
                                VStack(alignment: .leading) { Text(f.name).font(.subheadline.weight(.semibold)); Text("Signal \(f.rssi) dBm").font(.caption).foregroundStyle(.secondary) }
                                Spacer(); Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                            }.padding(.vertical, 4).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            FormCard(title: "Réglages d'impression", icon: "slider.horizontal.3", tint: .purple) {
                Picker("Étiquette", selection: $sizeId) { ForEach(NiimbotSize.all) { Text($0.name).tag($0.id) } }
                Picker("Résolution", selection: $dpi) { Text("300 DPI (B1 Pro)").tag(300); Text("203 DPI (B1 standard)").tag(203) }
                if printer.isConnected, let m = printer.model, NiimbotB1.dpi(model: m) != nil {
                    Label("\(NiimbotB1.modelName(m)) détectée : résolution réglée automatiquement.", systemImage: "checkmark.seal.fill")
                        .font(.footnote).foregroundStyle(.green)
                }
                Stepper("Densité : \(density) / 5", value: $density, in: 1...5)
                Toggle("Pivoter de 90°", isOn: $rotate)
                Text("La B1 et la B1 Pro sont reconnues à la connexion. Pivoter si le rouleau est chargé dans l'autre sens.").font(.footnote).foregroundStyle(.secondary)
            }
            if printer.isConnected {
                PrimaryButton(title: "Imprimer une étiquette de test", icon: "printer", busy: testing) { Task { await test() } }
                if let r = result { Text(r).font(.footnote).foregroundStyle(.secondary) }
            }
            if !printer.diagnostics.isEmpty { Text(printer.diagnostics).font(.caption2.monospaced()).foregroundStyle(.tertiary) }
        }
    }

    @MainActor private func test() async {
        testing = true; result = nil
        let size = (NiimbotSize.all.first { $0.id == sizeId } ?? NiimbotSize.all[0]).px
        let it = Item(id: 0, designation: "Étiquette de test Metifab", code: "TEST-0001", loc: "A01B")
        do {
            guard let img = NiimbotRender.image(for: it, size: size, rotate: rotate) else { throw NiimbotError.invalidImage }
            try await printer.print(img, quantity: 1, density: density)
            result = "Test envoyé."; Haptics.success()
        } catch { result = error.localizedDescription }
        testing = false
    }
}

// MARK: - Impression d'étiquettes
struct NiimbotPrintSheet: View {
    @EnvironmentObject var printer: NiimbotPrinter
    @Environment(\.dismiss) var dismiss
    let items: [Item]
    @AppStorage("niimbotSize") private var sizeId = 0
    @AppStorage("niimbotDensity") private var density = 3
    @AppStorage("niimbotRotate") private var rotate = false
    @AppStorage("niimbotDPI") private var dpi = 300
    @State private var copies = 1
    @State private var showConnect = false
    @State private var busy = false
    @State private var done = 0
    @State private var message: String?
    @State private var failed = false
    @AppStorage("niimbotKind") private var kind = 0          // 0 article (QR) · 1 liste à cocher
    @AppStorage("niimbotRows") private var rows = 4
    @State private var listText: String?                     // nil : codes des pièces choisies

    /// Une référence par ligne ; par défaut, le code des pièces (ou leur désignation).
    private var text: String {
        listText ?? items.map { $0.code.isEmpty || $0.code == "—" ? $0.designation : $0.code }.joined(separator: "\n")
    }
    /// Références réparties en étiquettes de `rows` lignes.
    private var lists: [[String]] {
        let all = text.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        if all.isEmpty { return [[]] }                       // tableau vierge
        return stride(from: 0, to: all.count, by: rows).map { Array(all[$0..<min($0 + rows, all.count)]) }
    }
    private var count: Int { kind == 1 ? lists.count : items.count }

    @MainActor private func labelImage(_ i: Int) -> UIImage? {
        if kind == 1 { return NiimbotRender.checklist(lists[i], rows: rows, size: size.px, rotate: rotate) }
        return NiimbotRender.image(for: items[i], size: size.px, rotate: rotate)
    }

    private var size: NiimbotSize { NiimbotSize.all.first { $0.id == sizeId } ?? NiimbotSize.all[0] }

    var body: some View {
        SheetScaffold(title: "Imprimer sur Niimbot") {
            FormCard(title: "Imprimante", icon: "printer.dotmatrix", tint: printer.isConnected ? Theme.route : Theme.warn) {
                HStack {
                    Circle().fill(printer.isConnected ? Color.green : Color.orange).frame(width: 10, height: 10)
                    Text(printer.isConnected ? (printer.connectedName ?? "Connectée") : "Non connectée").font(.subheadline.weight(.semibold))
                    Spacer()
                    Button(printer.isConnected ? "Gérer" : "Connecter") { showConnect = true }.font(.subheadline.weight(.semibold))
                }
            }
            FormCard(title: "Type d'étiquette", icon: "tag", tint: Theme.accent) {
                Picker("Type", selection: $kind) { Text("Article (QR)").tag(0); Text("Liste à cocher").tag(1) }.pickerStyle(.segmented)
                if kind == 1 {
                    Stepper("Lignes par étiquette : \(rows)", value: $rows, in: 2...6)
                    TextEditor(text: Binding(get: { text }, set: { listText = $0 }))
                        .frame(minHeight: 110).autocorrectionDisabled().textInputAutocapitalization(.characters)
                        .scrollContentBackground(.hidden).padding(6)
                        .background(Color.gray.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                    Text("Une référence par ligne. Les lignes vides du tableau se remplissent à la main.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            FormCard(title: "Aperçu · \(size.name)", icon: "eye", tint: Theme.route) {
                if count > 0, let img = labelImage(0) {
                    Image(uiImage: img).resizable().interpolation(.none).scaledToFit().frame(maxWidth: .infinity)
                        .overlay(Rectangle().stroke(Color.gray.opacity(0.4), lineWidth: 1))
                }
                Text("\(count) étiquette(s) × \(copies) exemplaire(s) · aperçu de la première").font(.footnote).foregroundStyle(.secondary)
            }
            FormCard(title: "Options", icon: "slider.horizontal.3", tint: .purple) {
                Picker("Format", selection: $sizeId) { ForEach(NiimbotSize.all) { Text($0.name).tag($0.id) } }
                Picker("Résolution", selection: $dpi) { Text("300 DPI").tag(300); Text("203 DPI").tag(203) }.pickerStyle(.segmented)
                Stepper("Exemplaires : \(copies)", value: $copies, in: 1...20)
                Stepper("Densité : \(density) / 5", value: $density, in: 1...5)
                Toggle("Pivoter de 90°", isOn: $rotate)
            }
            if busy { ProgressView(value: Double(done), total: Double(max(1, count))) { Text("Étiquette \(min(done + 1, count)) / \(count)").font(.footnote) } }
            if let m = message { Text(m).font(.footnote).foregroundStyle(failed ? Theme.warn : Theme.route) }
            PrimaryButton(title: printer.isConnected ? "Imprimer \(count) étiquette\(count > 1 ? "s" : "")" : "Connecter l'imprimante",
                          icon: printer.isConnected ? "printer.fill" : "dot.radiowaves.left.and.right", busy: busy, disabled: count == 0) {
                if printer.isConnected { Task { await run() } } else { showConnect = true }
            }
        }
        .sheet(isPresented: $showConnect) { NiimbotConnectView().presentationDetents([.large]) }
    }

    @MainActor private func run() async {
        busy = true; done = 0; message = nil; failed = false
        do {
            for i in 0..<count {
                guard let img = labelImage(i) else { throw NiimbotError.invalidImage }
                try await printer.print(img, quantity: copies, density: density)
                done += 1
                try await Task.sleep(nanoseconds: 250_000_000)
            }
            message = "\(done) étiquette(s) envoyée(s)."; Haptics.success()
        } catch {
            failed = true
            message = "Arrêt après \(done) étiquette(s) : \(error.localizedDescription)"
        }
        busy = false
    }
}
