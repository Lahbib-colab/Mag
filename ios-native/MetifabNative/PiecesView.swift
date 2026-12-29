import SwiftUI
import AVFoundation

/// Liste « Pièces » identique à l'accueil de la web app : scan / saisie / voix, recherche, filtres, étiquettes QR.
struct PiecesView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    @StateObject private var voice = VoiceInput()
    @State private var code = ""
    @State private var search = ""
    @State private var locFilter = ""
    @State private var status = 0                 // 0 toutes · 1 à récupérer · 2 récupérées
    @State private var feedback: (text: String, ok: Bool)?
    @State private var sessionScans = 0
    @State private var showScanner = false
    @State private var showBank = false
    @State private var showLabels = false
    @State private var editing: Item?
    @State private var printing: Item?
    @State private var adding: String?
    @State private var addingBlank = false
    @State private var confirmClear = false
    @State private var confirmBulk = false
    @State private var deleting: Item?

    private var locations: [String] { Array(Set(store.items.map { $0.loc }.filter { $0 != "—" && !$0.isEmpty })).sorted() }

    private var visible: [Item] {
        let q = search.trimmingCharacters(in: .whitespaces)
        return store.items.filter { it in
            (status == 0 || (status == 1 && !it.done) || (status == 2 && it.done))
            && (locFilter.isEmpty || it.loc == locFilter)
            && (q.isEmpty || it.code.localizedCaseInsensitiveContains(q) || it.designation.localizedCaseInsensitiveContains(q) || it.loc.localizedCaseInsensitiveContains(q))
        }
    }

    var body: some View {
        List {
            Section {
                scanBar
                if let f = feedback { feedbackView(f) }
            }
            .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14))

            Section {
                filters
                head
            }
            .listRowBackground(Color.clear).listRowSeparator(.hidden).listRowInsets(EdgeInsets(top: 4, leading: 14, bottom: 4, trailing: 14))

            Section {
                ForEach(visible) { it in row(it) }
            }
            .listRowSeparator(.hidden)
        }
        .listStyle(.plain)
        .overlay {
            if visible.isEmpty {
                ContentUnavailableView(store.items.isEmpty ? "Aucune pièce" : "Aucun résultat", systemImage: "shippingbox",
                                       description: Text(store.items.isEmpty ? "Scannez un code ou ajoutez une pièce." : "Modifiez la recherche ou les filtres."))
                    .padding(.top, 140)
            }
        }
        .sheet(isPresented: $showScanner) { ScannerSheet(onCode: { process($0) }, feedback: feedback?.text, count: sessionScans) }
        .sheet(isPresented: $showBank) { NavigationStack { BankView().toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fermer") { showBank = false } } } } }
        .sheet(isPresented: $showLabels) { LabelsSheet(visible: visible) }
        .sheet(item: $printing) { NiimbotPrintSheet(items: [$0]).presentationDetents([.large]) }
        .sheet(item: $editing) { ItemEditor(item: $0) }
        .sheet(isPresented: Binding(get: { adding != nil }, set: { if !$0 { adding = nil } })) { ItemEditor(item: nil, presetCode: adding ?? "") }
        .sheet(isPresented: $addingBlank) { ItemEditor(item: nil) }
        .confirmationDialog("Effacer les pièces récupérées ?", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("Effacer \(store.items.filter { $0.done }.count) pièce(s)", role: .destructive) { store.clearDone(); Haptics.success() }
        } message: { Text("Elles restent mémorisées : un nouveau scan retrouvera leur emplacement.") }
        .confirmationDialog("Marquer les \(visible.count) pièce(s) affichée(s) comme récupérées ?", isPresented: $confirmBulk, titleVisibility: .visible) {
            Button("Tout marquer récupéré") { store.markAll(visible.map { $0.id }, done: true); Haptics.success() }
        }
        .confirmationDialog("Supprimer cette pièce ?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), titleVisibility: .visible) {
            Button("Supprimer", role: .destructive) { if let d = deleting { store.deleteAfterDismiss(d) }; deleting = nil }
        } message: { Text("L'emplacement reste mémorisé pour un futur scan.") }
        .onAppear { voice.onFinal = { process($0) } }
        .onChange(of: voice.transcript) { _, t in if voice.listening { code = t } }
    }

    // MARK: Barre de scan
    private var scanBar: some View {
        HStack(spacing: 8) {
            TextField("Scannez ou saisissez un code", text: $code)
                .textInputAutocapitalization(.characters).autocorrectionDisabled()
                .submitLabel(.go).onSubmit { process(code); code = "" }
                .padding(.horizontal, 16).padding(.vertical, 13)
                .background(Theme.card, in: Capsule())
            Button { Haptics.tap(); showScanner = true } label: {
                Image(systemName: "qrcode.viewfinder").font(.system(size: 20, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 48, height: 48).background(Theme.accent.gradient, in: Circle())
                    .shadow(color: Theme.accent.opacity(0.45), radius: 8, y: 3)
            }.buttonStyle(.plain)
            Button { Haptics.tap(); voice.toggle() } label: {
                Image(systemName: voice.listening ? "waveform" : "mic.fill").font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(voice.listening ? Color.white : Color.primary)
                    .frame(width: 48, height: 48)
                    .background(voice.listening ? AnyShapeStyle(Color.red.gradient) : AnyShapeStyle(Theme.card), in: Circle())
                    .symbolEffect(.variableColor.iterative, isActive: voice.listening)
            }.buttonStyle(.plain)
        }
        .padding(6).glass(30)
    }

    private func feedbackView(_ f: (text: String, ok: Bool)) -> some View {
        HStack(spacing: 8) {
            Image(systemName: f.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill").foregroundStyle(f.ok ? Theme.route : Theme.warn)
            Text(f.text).font(.footnote.weight(.semibold)).lineLimit(2)
            Spacer()
            if sessionScans > 0 { Text("\(sessionScans) scan\(sessionScans > 1 ? "s" : "")").font(.caption2).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 14).padding(.vertical, 10).background(Theme.card, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .transition(.opacity)
    }

    // MARK: Recherche et filtres
    private var filters: some View {
        VStack(spacing: 10) {
            Text("PIÈCES").font(.caption.weight(.bold)).tracking(1).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Code, pièce, emplacement", text: $search).autocorrectionDisabled()
                    if !search.isEmpty { Button { search = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.plain) }
                }
                .padding(.horizontal, 14).padding(.vertical, 11).background(Theme.card, in: Capsule())
                Menu {
                    Button { locFilter = "" } label: { Label("Tous les lieux", systemImage: locFilter.isEmpty ? "checkmark" : "mappin") }
                    ForEach(locations, id: \.self) { l in Button { locFilter = l } label: { Label(l, systemImage: locFilter == l ? "checkmark" : "mappin") } }
                } label: {
                    HStack(spacing: 4) { Text(locFilter.isEmpty ? "Tous les lieux" : locFilter).lineLimit(1); Image(systemName: "chevron.up.chevron.down").font(.caption2) }
                        .font(.subheadline.weight(.medium)).padding(.horizontal, 12).padding(.vertical, 11).background(Theme.card, in: Capsule())
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Chip(text: "Toutes", selected: status == 0) { status = 0 }
                    Chip(text: "À récupérer", selected: status == 1) { status = 1 }
                    Chip(text: "Récupérées", selected: status == 2) { status = 2 }
                }
            }
        }
    }

    private var head: some View {
        let done = store.items.filter { $0.done }.count
        return VStack(alignment: .leading, spacing: 8) {
            Text("\(visible.count) pièce(s) — \(done) récupérée(s)").font(.footnote).foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    headButton("Étiquettes QR", "qrcode") { showLabels = true }
                    headButton("Mémorisés (\(store.bank.count))", "bookmark") { showBank = true }
                    headButton("Nouvelle pièce", "plus") { addingBlank = true }
                    if visible.contains(where: { !$0.done }) { headButton("Tout marquer récupéré", "checkmark.circle") { confirmBulk = true } }
                    if done > 0 { headButton("Effacer les récupérées", "trash", tint: .red) { confirmClear = true } }
                }
            }
        }
        .padding(.top, 4)
    }

    private func headButton(_ t: String, _ icon: String, tint: Color = Theme.accent, _ action: @escaping () -> Void) -> some View {
        Button { Haptics.tap(); action() } label: {
            Label(t, systemImage: icon).font(.footnote.weight(.semibold)).foregroundStyle(tint)
                .padding(.horizontal, 12).padding(.vertical, 8).background(tint.opacity(0.12), in: Capsule())
        }.buttonStyle(.plain)
    }

    // MARK: Ligne de pièce
    private func row(_ it: Item) -> some View {
        let known = it.loc == "—" || store.match(it.loc) != nil
        return HStack(spacing: 12) {
            Button { Haptics.tick(); withAnimation(.snappy) { store.toggleDone(it) } } label: {
                Image(systemName: it.done ? "checkmark.circle.fill" : "circle").font(.system(size: 28)).foregroundStyle(it.done ? Theme.route : Color.secondary)
            }.buttonStyle(.plain)
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(it.code).font(.system(.subheadline, design: .monospaced, weight: .bold)).foregroundStyle(Theme.accent)
                        .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 10).padding(.vertical, 4).background(Theme.accent.opacity(0.14), in: Capsule())
                    if it.loc != "—" {
                        Button {
                            if let m = store.match(it.loc) { nav.legs = []; nav.show(zone: m.zone, label: "\(it.loc) · \(it.designation)", levelId: m.level?.id, on: .plan2D, store: store, floorId: m.floor.id) }
                        } label: {
                            Label(it.loc, systemImage: "mappin.and.ellipse").labelStyle(.titleAndIcon).font(.system(.subheadline, design: .monospaced, weight: .semibold))
                                .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                                .foregroundStyle(known ? Color.purple : Theme.warn).padding(.horizontal, 10).padding(.vertical, 4)
                                .background((known ? Color.purple : Theme.warn).opacity(0.14), in: Capsule())
                        }.buttonStyle(.plain).layoutPriority(1)
                    }
                }
                Text(it.designation).font(.subheadline).strikethrough(it.done).foregroundStyle(it.done ? .secondary : .primary).lineLimit(2)
            }
            Spacer(minLength: 4)
            Button { printing = it } label: { Image(systemName: "printer").font(.system(size: 15)).foregroundStyle(.secondary).frame(width: 34, height: 34) }.buttonStyle(.plain)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .opacity(it.done ? 0.65 : 1)
        .listRowBackground(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.card).overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(Theme.hairline, lineWidth: 0.7)).padding(.vertical, 3).padding(.horizontal, 14))
        .listRowInsets(EdgeInsets(top: 0, leading: 14, bottom: 0, trailing: 14))
        .itemSwipes(it)
    }

    // MARK: Logique de scan (identique à processScan de la web app)
    func process(_ raw: String) {
        let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return }
        if value.lowercased().hasPrefix("usr:") || value.lowercased().hasPrefix("of:") {
            set("Ce type de QR (opérateur / ordre de fabrication) n'est pas géré ici.", ok: false); return
        }
        let c = value.lowercased().hasPrefix("art:") ? String(value.dropFirst(4)).trimmingCharacters(in: .whitespaces) : value
        guard !c.isEmpty else { return }
        sessionScans += 1
        if let it = store.items.first(where: { $0.code.lowercased() == c.lowercased() }) {
            store.addItem(designation: it.designation, code: it.code, loc: it.loc)
            Haptics.success(); set("\(it.designation) — à récupérer", ok: true)
        } else if let b = store.remembered(c) {
            store.addItem(designation: b.designation, code: b.code, loc: b.loc)
            Haptics.success(); set("\(b.designation.isEmpty ? b.code : b.designation) — ajoutée à votre liste à récupérer", ok: true)
        } else {
            Haptics.tap(); set("Nouveau code : \(c) — complétez la fiche", ok: true)
            adding = c
        }
        code = ""
    }

    private func set(_ t: String, ok: Bool) {
        withAnimation(.snappy) { feedback = (t, ok) }
        let snapshot = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 6) { if feedback?.text == snapshot { withAnimation { feedback = nil } } }
    }
}

// MARK: - Scanner caméra continu
struct ScannerSheet: View {
    var onCode: (String) -> Void
    var feedback: String?
    var count: Int
    @Environment(\.dismiss) var dismiss
    @State private var torch = false
    @State private var last = ""
    @State private var lastAt = Date.distantPast

    var body: some View {
        ZStack(alignment: .bottom) {
            CameraScanner(torch: torch) { c in
                if c == last && Date().timeIntervalSince(lastAt) < 2.5 { return }
                last = c; lastAt = Date(); onCode(c)
            }.ignoresSafeArea()
            ScanFrame().stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                .frame(width: 250, height: 250).frame(maxHeight: .infinity).shadow(color: Theme.accent.opacity(0.8), radius: 10).allowsHitTesting(false)
            VStack(spacing: 10) {
                if let f = feedback { Text(f).font(.footnote.weight(.semibold)).multilineTextAlignment(.center).padding(.horizontal, 14).padding(.vertical, 9).glass(18) }
                HStack {
                    Button { torch.toggle() } label: { Image(systemName: torch ? "flashlight.on.fill" : "flashlight.off.fill").frame(width: 48, height: 48).glass(24) }
                    Spacer()
                    Text("\(count) scan\(count > 1 ? "s" : "")").font(.footnote.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 8).glass(16)
                    Spacer()
                    Button { dismiss() } label: { Text("Terminer").font(.subheadline.weight(.semibold)).padding(.horizontal, 16).frame(height: 48).glass(24) }
                }
            }.padding()
        }
        .presentationDragIndicator(.visible)
    }
}

// MARK: - Étiquettes QR (PDF à imprimer)
/// Dimensions d'une étiquette sur la page A4 du PDF (l'aperçu à l'écran utilise les mêmes).
enum LabelLayout {
    static let page = CGSize(width: 595, height: 842)
    static let margin: CGFloat = 28, gap: CGFloat = 6
    static func rows(_ columns: Int) -> Int { columns == 2 ? 8 : 10 }
    static func cell(_ columns: Int) -> CGSize {
        let r = rows(columns)
        return CGSize(width: (page.width - margin * 2 - CGFloat(columns - 1) * gap) / CGFloat(columns),
                      height: (page.height - margin * 2 - CGFloat(r - 1) * gap) / CGFloat(r))
    }
}

struct LabelCell: View {
    let item: Item
    /// Étiquette « Moyenne » : QR et textes réduits pour tenir à 3 par ligne.
    var compact = false
    var body: some View {
        let qr: CGFloat = compact ? 52 : 72
        HStack(spacing: compact ? 6 : 10) {
            Image(uiImage: qrImage(item.code)).interpolation(.none).resizable().scaledToFit().frame(width: qr, height: qr)
            VStack(alignment: .leading, spacing: compact ? 2 : 4) {
                Text(item.code).font(.system(size: compact ? 12 : 16, weight: .bold, design: .monospaced))
                    .lineLimit(1).minimumScaleFactor(0.5)
                Text(item.designation).font(.system(size: compact ? 8.5 : 11)).lineLimit(2).minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
                if item.loc != "—" && !item.loc.isEmpty {
                    Text(item.loc).font(.system(size: compact ? 10 : 13, weight: .heavy, design: .monospaced))
                        .lineLimit(1).minimumScaleFactor(0.6)
                        .foregroundStyle(.white).padding(.horizontal, compact ? 4 : 6).padding(.vertical, 1)
                        .background(Color.black, in: RoundedRectangle(cornerRadius: 3))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .foregroundStyle(.black).padding(.horizontal, compact ? 6 : 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.black.opacity(0.35), lineWidth: 0.6))
    }
}

/// Étiquette à ses proportions réelles, agrandie à la largeur disponible.
struct LabelPreview: View {
    let item: Item
    let columns: Int
    var body: some View {
        let size = LabelLayout.cell(columns)
        Color.white
            .aspectRatio(size.width / size.height, contentMode: .fit)
            .overlay(GeometryReader { g in
                LabelCell(item: item, compact: columns > 2)
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(g.size.width / size.width, anchor: .topLeading)
            }, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .environment(\.colorScheme, .light)
    }
}

struct LabelsSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) var dismiss
    let visible: [Item]
    @State private var scope = 0       // 0 affichées · 1 à récupérer · 2 toutes
    @State private var cols = 2
    @State private var pdf: URL?
    @State private var busy = false
    @State private var showNiimbot = false

    private var items: [Item] {
        let base = scope == 0 ? visible : scope == 1 ? store.items.filter { !$0.done } : store.items
        return base.filter { $0.code != "—" && !$0.code.isEmpty }
    }

    var body: some View {
        SheetScaffold(title: "Étiquettes QR") {
            FormCard(title: "Pièces à étiqueter", icon: "qrcode") {
                Picker("", selection: $scope) { Text("Affichées").tag(0); Text("À récupérer").tag(1); Text("Toutes").tag(2) }.pickerStyle(.segmented)
                Picker("", selection: $cols) { Text("Grandes").tag(2); Text("Moyennes").tag(3) }.pickerStyle(.segmented)
                Text("\(items.count) étiquette(s) — le QR contient le code de la pièce, lisible par l'onglet Scan et par la web app.").font(.footnote).foregroundStyle(.secondary)
            }
            FormCard(title: "Aperçu", icon: "eye", tint: Theme.route) {
                ForEach(items.prefix(3)) { LabelPreview(item: $0, columns: cols) }
                Text("\(cols) par ligne, \(cols * LabelLayout.rows(cols)) par page A4").font(.footnote).foregroundStyle(.secondary)
            }
            Button { showNiimbot = true } label: { Label("Imprimer sur Niimbot B1", systemImage: "printer.dotmatrix").frame(maxWidth: .infinity).padding(.vertical, 14) }
                .buttonStyle(.borderedProminent).tint(Theme.accent).disabled(items.isEmpty)
            if let url = pdf {
                ShareLink(item: url) { Label("Partager / imprimer le PDF", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity).padding(.vertical, 14) }
                    .buttonStyle(.borderedProminent).tint(Theme.route)
            }
            PrimaryButton(title: pdf == nil ? "Générer le PDF" : "Régénérer", icon: "doc.richtext", busy: busy, disabled: items.isEmpty) { make() }
        }
        .sheet(isPresented: $showNiimbot) { NiimbotPrintSheet(items: items).presentationDetents([.large]) }
        .onChange(of: scope) { _, _ in pdf = nil }
        .onChange(of: cols) { _, _ in pdf = nil }
    }

    @MainActor private func make() {
        busy = true
        pdf = LabelsPDF.make(items: items, columns: cols)
        busy = false
    }
}

enum LabelsPDF {
    @MainActor static func make(items: [Item], columns: Int) -> URL? {
        let page = LabelLayout.page, margin = LabelLayout.margin
        let rows = LabelLayout.rows(columns)
        let perPage = rows * columns
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("etiquettes-metifab.pdf")
        var box = CGRect(origin: .zero, size: page)
        guard let ctx = CGContext(url as CFURL, mediaBox: &box, nil) else { return nil }
        let cw = LabelLayout.cell(columns).width, ch = LabelLayout.cell(columns).height
        for start in stride(from: 0, to: items.count, by: perPage) {
            let slice = Array(items[start..<min(start + perPage, items.count)])
            let view = ZStack(alignment: .topLeading) {
                Color.white
                VStack(spacing: 6) {
                    ForEach(0..<rows, id: \.self) { r in
                        HStack(spacing: 6) {
                            ForEach(0..<columns, id: \.self) { c in
                                let i = r * columns + c
                                if i < slice.count { LabelCell(item: slice[i], compact: columns > 2).frame(width: cw, height: ch) } else { Color.clear.frame(width: cw, height: ch) }
                            }
                        }
                    }
                }.padding(margin)
            }.frame(width: page.width, height: page.height)
            let renderer = ImageRenderer(content: view)
            renderer.proposedSize = ProposedViewSize(page)
            ctx.beginPDFPage(nil)
            renderer.render { _, draw in draw(ctx) }
            ctx.endPDFPage()
        }
        ctx.closePDF()
        return url
    }
}
