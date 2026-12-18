import SwiftUI

// MARK: - Formats d'étiquettes (203 DPI = 8 points/mm, tête B1 limitée à 384 px)
struct NiimbotSize: Identifiable, Hashable {
    let id: Int
    let wmm: Int, hmm: Int
    var name: String { "\(wmm) × \(hmm) mm" }
    var px: CGSize { CGSize(width: min(NiimbotProtocol.headWidthPx, wmm * 8), height: hmm * 8) }
    static let all: [NiimbotSize] = [
        .init(id: 0, wmm: 50, hmm: 30), .init(id: 1, wmm: 40, hmm: 30), .init(id: 2, wmm: 50, hmm: 20),
        .init(id: 3, wmm: 40, hmm: 20), .init(id: 4, wmm: 30, hmm: 20), .init(id: 5, wmm: 50, hmm: 50), .init(id: 6, wmm: 40, hmm: 60),
    ]
}

/// Étiquette dessinée au pixel près : QR + code + désignation + emplacement.
struct NiimbotLabelView: View {
    let item: Item
    let size: CGSize
    var body: some View {
        let s = min(size.width, size.height) / 240
        let pad = 10 * s
        let side = min(size.height - pad * 2, size.width * 0.5)
        HStack(alignment: .center, spacing: 12 * s) {
            Image(uiImage: qrImage(item.code)).interpolation(.none).resizable().scaledToFit().frame(width: side, height: side)
            VStack(alignment: .leading, spacing: 4 * s) {
                Text(item.code).font(.system(size: 30 * s, weight: .heavy, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.45)
                Text(item.designation).font(.system(size: 22 * s, weight: .semibold)).lineLimit(size.height > 200 ? 4 : 2).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                if item.loc != "—" && !item.loc.isEmpty {
                    Text(item.loc).font(.system(size: 28 * s, weight: .bold, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.5)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(pad)
        .frame(width: size.width, height: size.height)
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

// MARK: - Connexion à l'imprimante
struct NiimbotConnectView: View {
    @EnvironmentObject var printer: NiimbotPrinter
    @AppStorage("niimbotSize") private var sizeId = 0
    @AppStorage("niimbotDensity") private var density = 3
    @AppStorage("niimbotRotate") private var rotate = false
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
                Stepper("Densité : \(density) / 5", value: $density, in: 1...5)
                Toggle("Pivoter de 90°", isOn: $rotate)
                Text("Pivoter si votre format est chargé dans le sens de la longueur. Rouleau B1 courant : 50 × 30 mm.").font(.footnote).foregroundStyle(.secondary)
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
            FormCard(title: "Aperçu · \(size.name)", icon: "eye", tint: Theme.route) {
                if let first = items.first, let img = NiimbotRender.image(for: first, size: size.px, rotate: rotate) {
                    Image(uiImage: img).resizable().interpolation(.none).scaledToFit().frame(maxWidth: .infinity)
                        .overlay(Rectangle().stroke(Color.gray.opacity(0.4), lineWidth: 1))
                }
                Text("\(items.count) étiquette(s) × \(copies) exemplaire(s) · aperçu de la première").font(.footnote).foregroundStyle(.secondary)
            }
            FormCard(title: "Options", icon: "slider.horizontal.3", tint: .purple) {
                Picker("Format", selection: $sizeId) { ForEach(NiimbotSize.all) { Text($0.name).tag($0.id) } }
                Picker("Résolution", selection: $dpi) { Text("300 DPI").tag(300); Text("203 DPI").tag(203) }.pickerStyle(.segmented)
                Stepper("Exemplaires : \(copies)", value: $copies, in: 1...20)
                Stepper("Densité : \(density) / 5", value: $density, in: 1...5)
                Toggle("Pivoter de 90°", isOn: $rotate)
            }
            if busy { ProgressView(value: Double(done), total: Double(max(1, items.count))) { Text("Étiquette \(min(done + 1, items.count)) / \(items.count)").font(.footnote) } }
            if let m = message { Text(m).font(.footnote).foregroundStyle(failed ? Theme.warn : Theme.route) }
            PrimaryButton(title: printer.isConnected ? "Imprimer \(items.count) étiquette\(items.count > 1 ? "s" : "")" : "Connecter l'imprimante",
                          icon: printer.isConnected ? "printer.fill" : "dot.radiowaves.left.and.right", busy: busy, disabled: items.isEmpty) {
                if printer.isConnected { Task { await run() } } else { showConnect = true }
            }
        }
        .sheet(isPresented: $showConnect) { NiimbotConnectView().presentationDetents([.large]) }
    }

    @MainActor private func run() async {
        busy = true; done = 0; message = nil; failed = false
        do {
            for it in items {
                guard let img = NiimbotRender.image(for: it, size: size.px, rotate: rotate) else { throw NiimbotError.invalidImage }
                try await printer.print(img, quantity: copies, density: density)
                done += 1
                try await Task.sleep(nanoseconds: 250_000_000)
            }
            message = "\(items.count) étiquette(s) envoyée(s)."; Haptics.success()
        } catch {
            failed = true
            message = "Arrêt après \(done) étiquette(s) : \(error.localizedDescription)"
        }
        busy = false
    }
}
