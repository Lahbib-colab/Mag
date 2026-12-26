import SwiftUI
import AVFoundation

// MARK: - Caméra de scan (aperçu intégré, lecture continue)
struct CameraScanner: UIViewRepresentable {
    var torch: Bool
    var onCode: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onCode: onCode) }

    func makeUIView(context: Context) -> PreviewView {
        let v = PreviewView()
        context.coordinator.configure(view: v)
        return v
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {
        context.coordinator.onCode = onCode
        context.coordinator.setTorch(torch)
    }

    static func dismantleUIView(_ uiView: PreviewView, coordinator: Coordinator) {
        coordinator.stop()
    }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
        /// L'image suit l'orientation de l'iPhone (portrait ou paysage).
        override func layoutSubviews() {
            super.layoutSubviews()
            guard let c = previewLayer.connection else { return }
            let angle: CGFloat
            switch window?.windowScene?.interfaceOrientation ?? .portrait {
            case .landscapeRight: angle = 0
            case .landscapeLeft: angle = 180
            case .portraitUpsideDown: angle = 270
            default: angle = 90
            }
            if c.isVideoRotationAngleSupported(angle) { c.videoRotationAngle = angle }
        }
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        var onCode: (String) -> Void
        private let session = AVCaptureSession()
        private var device: AVCaptureDevice?
        private var lastCode = ""
        private var lastTime = Date.distantPast

        init(onCode: @escaping (String) -> Void) { self.onCode = onCode }

        func configure(view: PreviewView) {
            view.previewLayer.session = session
            view.previewLayer.videoGravity = .resizeAspectFill
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard granted, let self = self else { return }
                DispatchQueue.main.async { self.setup(); view.setNeedsLayout() }
            }
        }

        private func setup() {
            guard let dev = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: dev), session.canAddInput(input) else { return }
            device = dev
            session.addInput(input)
            let out = AVCaptureMetadataOutput()
            if session.canAddOutput(out) {
                session.addOutput(out)
                out.setMetadataObjectsDelegate(self, queue: .main)
                let wanted: [AVMetadataObject.ObjectType] = [.qr, .ean13, .ean8, .code128, .code39, .code93, .upce, .pdf417, .dataMatrix, .aztec, .itf14, .interleaved2of5]
                out.metadataObjectTypes = wanted.filter { out.availableMetadataObjectTypes.contains($0) }
            }
            DispatchQueue.global(qos: .userInitiated).async { [session] in session.startRunning() }
        }

        func stop() {
            let s = session
            DispatchQueue.global(qos: .userInitiated).async { if s.isRunning { s.stopRunning() } }
        }

        func setTorch(_ on: Bool) {
            guard let d = device, d.hasTorch else { return }
            try? d.lockForConfiguration()
            d.torchMode = on ? .on : .off
            d.unlockForConfiguration()
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard let code = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
            let now = Date()
            if code == lastCode && now.timeIntervalSince(lastTime) < 2.5 { return }
            lastCode = code; lastTime = now
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            onCode(code)
        }
    }
}

enum ScanResult: Identifiable {
    case item(Item)
    case location(ZoneMatch, String)
    case unknown(String)

    var id: String {
        switch self {
        case .item(let i): return "item-\(i.id)"
        case .location(let m, let c): return "loc-\(m.zone.id)-\(c)"
        case .unknown(let c): return "unk-\(c)"
        }
    }
}

struct ScanView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    @State private var torch = false
    @State private var result: ScanResult?
    @State private var manual = ""
    @State private var active = true
    @Environment(\.verticalSizeClass) private var vSize
    private var land: Bool { vSize == .compact }

    var body: some View {
        NavigationStack {
            ZStack(alignment: land ? .trailing : .bottom) {
                if active && nav.current == .scan {
                    CameraScanner(torch: torch) { code in handle(code) }.ignoresSafeArea()
                } else {
                    Color.black.ignoresSafeArea()
                }
                ScanFrame().stroke(.white, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    .frame(width: land ? 200 : 250, height: land ? 200 : 250).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .padding(.leading, land ? FloatingTabBar.railWidth : 0).padding(.trailing, land ? 300 : 0)
                    .shadow(color: Theme.accent.opacity(0.8), radius: 10)
                    .allowsHitTesting(false)
                VStack(spacing: 10) {
                    Text("Visez un QR code ou un code-barres (pièce ou emplacement)")
                        .font(.footnote.weight(.semibold)).multilineTextAlignment(.center).padding(.horizontal, 16).padding(.vertical, 10).glass(22)
                    HStack {
                        TextField("Saisir un code (ex. JT-1202, A01B)", text: $manual)
                            .textInputAutocapitalization(.characters).autocorrectionDisabled()
                            .submitLabel(.search).onSubmit { handle(manual); manual = "" }
                        Button { handle(manual); manual = "" } label: { Image(systemName: "magnifyingglass") }
                    }
                    .padding(16).glass(24)
                }
                .frame(maxWidth: land ? 290 : .infinity)
                .padding(.horizontal, land ? 0 : Theme.margin).padding(.bottom, land ? 0 : nav.barHeight + 12)
            }
            .navigationTitle("Scanner")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { torch.toggle() } label: { Image(systemName: torch ? "flashlight.on.fill" : "flashlight.off.fill") }
                }
            }
            .sheet(item: $result, onDismiss: { active = true }) { r in
                ScanResultSheet(result: r)
                    .presentationDetents([.medium, .large])
            }
        }
    }

    private func handle(_ raw: String) {
        var code = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if code.lowercased().hasPrefix("art:") { code = String(code.dropFirst(4)).trimmingCharacters(in: .whitespaces) }
        guard !code.isEmpty else { return }
        let norm = code.uppercased().replacingOccurrences(of: " ", with: "")
        func n(_ s: String) -> String { s.uppercased().replacingOccurrences(of: " ", with: "") }
        if let it = store.items.first(where: { n($0.code) == norm }) { result = .item(it); return }
        if let m = store.match(code) { result = .location(m, code); return }
        if let it = store.items.first(where: { !$0.code.isEmpty && (n($0.code).contains(norm) || norm.contains(n($0.code))) }) { result = .item(it); return }
        result = .unknown(code)
    }
}

struct ScanResultSheet: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var nav: Nav
    @Environment(\.dismiss) var dismiss
    let result: ScanResult
    @State private var showEditor = false

    var body: some View {
        NavigationStack {
            Group {
                switch result {
                case .item(let item): itemView(store.items.first(where: { $0.id == item.id }) ?? item)
                case .location(let m, _): locationView(m)
                case .unknown(let code): unknownView(code)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Fermer") { dismiss() } } }
        }
    }

    private func itemView(_ item: Item) -> some View {
        let m = store.match(item.loc)
        return List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.designation).font(.title3.bold())
                    Text(item.code).font(.subheadline.monospaced()).foregroundStyle(.secondary)
                }
                LabeledContent("Emplacement", value: item.hasLocation ? item.loc : "Non défini")
                LabeledContent("Quantité", value: String(format: "%g", item.qty))
                if let m = m { LabeledContent("Étage", value: m.floor.name) }
                LabeledContent("Statut", value: item.done ? "Récupérée" : "À récupérer")
            }
            Section {
                if let m = m {
                    Button { goPlan(m, item.loc, .plan2D) } label: { Label("Voir sur le plan 2D", systemImage: "map") }
                    Button { goPlan(m, item.loc, .plan3D) } label: { Label("Voir en 3D", systemImage: "cube") }
                    Button { routeTo(m, item) } label: { Label("Itinéraire jusqu'à l'emplacement", systemImage: "arrow.triangle.turn.up.right.diamond") }
                }
                Button { store.toggleDone(item) } label: {
                    Label(item.done ? "Remettre « à récupérer »" : "Marquer comme récupérée", systemImage: item.done ? "arrow.uturn.backward" : "checkmark.circle")
                }
                Button { showEditor = true } label: { Label("Modifier / changer d'emplacement", systemImage: "pencil") }
            }
        }
        .navigationTitle("Pièce")
        .sheet(isPresented: $showEditor) { ItemEditor(item: item) }
    }

    private func locationView(_ m: ZoneMatch) -> some View {
        let inRack = store.items(inRack: m.zone.id)
        let list = m.level == nil ? inRack : inRack.filter { store.match($0.loc)?.level?.id == m.level?.id }
        return List {
            Section {
                Text(m.level.map { $0.label } ?? m.zone.label).font(.title2.bold())
                LabeledContent("Étage", value: m.floor.name)
                LabeledContent("Pièces", value: "\(list.count)")
            }
            Section {
                Button { goPlan(m, m.level?.label ?? m.zone.label, .plan2D) } label: { Label("Voir sur le plan 2D", systemImage: "map") }
                Button { goPlan(m, m.level?.label ?? m.zone.label, .plan3D) } label: { Label("Voir en 3D", systemImage: "cube") }
                Button { routeToZone(m) } label: { Label("Itinéraire jusqu'ici", systemImage: "arrow.triangle.turn.up.right.diamond") }
            }
            Section("Contenu") {
                if list.isEmpty { Text("Aucune pièce à cet emplacement").foregroundStyle(.secondary) }
                ForEach(list) { it in
                    HStack {
                        VStack(alignment: .leading) { Text(it.designation); Text(it.code).font(.caption.monospaced()).foregroundStyle(.secondary) }
                        Spacer()
                        Text("×" + String(format: "%g", it.qty)).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Emplacement")
    }

    private func unknownView(_ code: String) -> some View {
        List {
            if let b = store.remembered(code) {
                Section {
                    Label("Emplacement mémorisé", systemImage: "bookmark.fill").font(.headline).foregroundStyle(Theme.accent)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(b.designation.isEmpty ? "Sans désignation" : b.designation).font(.title3.bold())
                        Text(b.code).font(.subheadline.monospaced()).foregroundStyle(.secondary)
                    }
                    LabeledContent("Emplacement", value: b.loc.isEmpty ? "Non défini" : b.loc)
                }
                Section {
                    if let m = store.match(b.loc) {
                        Button { goPlan(m, b.loc, .plan2D) } label: { Label("Voir sur le plan 2D", systemImage: "map") }
                        Button { buildRoute(m, label: "\(b.loc) (\(b.designation))") } label: { Label("Itinéraire jusqu'à l'emplacement", systemImage: "arrow.triangle.turn.up.right.diamond") }
                    }
                    Button { store.addItem(designation: b.designation, code: b.code, loc: b.loc, qty: 1); Haptics.success(); dismiss() } label: { Label("Ajouter à la liste", systemImage: "plus.circle") }
                }
            } else {
                Section {
                    Label("Code inconnu", systemImage: "questionmark.circle").font(.headline)
                    Text(code).font(.body.monospaced())
                }
                Section {
                    Button { showEditor = true } label: { Label("Créer une pièce avec ce code", systemImage: "plus.circle") }
                }
            }
        }
        .navigationTitle("Résultat")
        .sheet(isPresented: $showEditor) { ItemEditor(item: nil, presetCode: code) }
    }

    private func goPlan(_ m: ZoneMatch, _ label: String, _ tab: AppTab) {
        nav.legs = []
        nav.show(zone: m.zone, label: label, levelId: m.level?.id, on: tab, store: store, floorId: m.floor.id)
        dismiss()
    }
    private func routeTo(_ m: ZoneMatch, _ item: Item) { buildRoute(m, label: "\(item.loc) (\(item.designation))") }
    private func routeToZone(_ m: ZoneMatch) { buildRoute(m, label: m.level?.label ?? m.zone.label) }
    private func buildRoute(_ m: ZoneMatch, label: String) {
        nav.route(to: m, label: label, store: store)
        dismiss()
    }
}

struct ScanFrame: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path(); let l: CGFloat = 38, c: CGFloat = 26
        p.move(to: CGPoint(x: r.minX, y: r.minY + l)); p.addLine(to: CGPoint(x: r.minX, y: r.minY + c))
        p.addQuadCurve(to: CGPoint(x: r.minX + c, y: r.minY), control: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.minX + l, y: r.minY))
        p.move(to: CGPoint(x: r.maxX - l, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX - c, y: r.minY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.minY + c), control: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY + l))
        p.move(to: CGPoint(x: r.maxX, y: r.maxY - l)); p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - c))
        p.addQuadCurve(to: CGPoint(x: r.maxX - c, y: r.maxY), control: CGPoint(x: r.maxX, y: r.maxY)); p.addLine(to: CGPoint(x: r.maxX - l, y: r.maxY))
        p.move(to: CGPoint(x: r.minX + l, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX + c, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.minX, y: r.maxY - c), control: CGPoint(x: r.minX, y: r.maxY)); p.addLine(to: CGPoint(x: r.minX, y: r.maxY - l))
        return p
    }
}
