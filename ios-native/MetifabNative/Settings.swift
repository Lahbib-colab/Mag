import SwiftUI
import UniformTypeIdentifiers

/// Réglages persistants (UserDefaults) : grille magnétique, plan 2D/3D, interface.
final class Settings: ObservableObject {
    private let d = UserDefaults.standard

    // Édition
    @Published var snapEnabled: Bool { didSet { d.set(snapEnabled, forKey: "snapEnabled") } }
    @Published var rackL: Double { didSet { d.set(rackL, forKey: "rackL") } }
    @Published var rackS: Double { didSet { d.set(rackS, forKey: "rackS") } }
    @Published var uniformRacks: Bool { didSet { d.set(uniformRacks, forKey: "uniformRacks") } }
    @Published var snapToObjects: Bool { didSet { d.set(snapToObjects, forKey: "snapToObjects") } }
    @Published var gridSize: Double { didSet { d.set(gridSize, forKey: "gridSize") } }
    @Published var showGrid: Bool { didSet { d.set(showGrid, forKey: "showGrid") } }
    @Published var rotationStep: Double { didSet { d.set(rotationStep, forKey: "rotationStep") } }
    // Plan
    @Published var unitCm: Double { didSet { d.set(unitCm, forKey: "unitCm") } }
    @Published var showLabels: Bool { didSet { d.set(showLabels, forKey: "showLabels") } }
    @Published var showBadges: Bool { didSet { d.set(showBadges, forKey: "showBadges") } }
    @Published var animateRoute: Bool { didSet { d.set(animateRoute, forKey: "animateRoute") } }
    // 3D
    @Published var shadows3D: Bool { didSet { d.set(shadows3D, forKey: "shadows3D") } }
    @Published var props3D: Bool { didSet { d.set(props3D, forKey: "props3D") } }
    @Published var bloom3D: Bool { didSet { d.set(bloom3D, forKey: "bloom3D") } }
    @Published var quality3D: Int { didSet { d.set(quality3D, forKey: "quality3D") } }
    @Published var ambiance3D: Int { didSet { d.set(ambiance3D, forKey: "ambiance3D") } }
    @Published var autoOrbit: Bool { didSet { d.set(autoOrbit, forKey: "autoOrbit") } }
    @Published var ceilingM: Double { didSet { d.set(ceilingM, forKey: "ceilingM") } }
    @Published var free3D: Bool { didSet { d.set(free3D, forKey: "free3D") } }
    @Published var ortho3D: Bool { didSet { d.set(ortho3D, forKey: "ortho3D") } }
    // Interface
    @Published var haptics: Bool { didSet { d.set(haptics, forKey: "haptics"); Haptics.enabled = haptics } }
    @Published var appearance: Int { didSet { d.set(appearance, forKey: "appearance") } }          // 0 système, 1 sombre, 2 clair
    @Published var barOpacity: Double { didSet { d.set(barOpacity, forKey: "barOpacity") } }       // opacité de la barre d'onglets
    @Published var barLabels: Bool { didSet { d.set(barLabels, forKey: "barLabels") } }
    @Published var swipeLead1: String { didSet { d.set(swipeLead1, forKey: "swipeLead1") } }
    @Published var swipeLead2: String { didSet { d.set(swipeLead2, forKey: "swipeLead2") } }
    @Published var swipeTrail1: String { didSet { d.set(swipeTrail1, forKey: "swipeTrail1") } }
    @Published var swipeTrail2: String { didSet { d.set(swipeTrail2, forKey: "swipeTrail2") } }
    @Published var fullSwipe: Bool { didSet { d.set(fullSwipe, forKey: "fullSwipe") } }

    var colorScheme: ColorScheme? { appearance == 1 ? .dark : appearance == 2 ? .light : nil }

    init() {
        func b(_ k: String, _ v: Bool) -> Bool { UserDefaults.standard.object(forKey: k) as? Bool ?? v }
        func n(_ k: String, _ v: Double) -> Double { UserDefaults.standard.object(forKey: k) as? Double ?? v }
        snapEnabled = b("snapEnabled", true); snapToObjects = b("snapToObjects", true); rackL = n("rackL", 0); rackS = n("rackS", 0); uniformRacks = b("uniformRacks", true)
        gridSize = n("gridSize", 5); showGrid = b("showGrid", false); rotationStep = n("rotationStep", 90)
        unitCm = n("unitCm", 10); showLabels = b("showLabels", true); showBadges = b("showBadges", true); animateRoute = b("animateRoute", true)
        shadows3D = b("shadows3D", true); props3D = b("props3D", true); bloom3D = b("bloom3D", true); quality3D = Int(n("quality3D", 1))
        ambiance3D = Int(n("ambiance3D", 0)); autoOrbit = b("autoOrbit", false); ceilingM = n("ceilingM", 4); free3D = b("free3D", false); ortho3D = b("ortho3D", false)
        haptics = b("haptics", true)
        appearance = Int(n("appearance", 0)); barOpacity = n("barOpacity", 0.85); barLabels = b("barLabels", true)
        let sd = UserDefaults.standard
        swipeLead1 = sd.string(forKey: "swipeLead1") ?? "done"; swipeLead2 = sd.string(forKey: "swipeLead2") ?? "route"
        swipeTrail1 = sd.string(forKey: "swipeTrail1") ?? "delete"; swipeTrail2 = sd.string(forKey: "swipeTrail2") ?? "edit"
        fullSwipe = b("fullSwipe", true)
        Haptics.enabled = haptics
    }

    func metres(_ units: Double) -> Double { units * unitCm / 100 }
}

struct SettingsView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var settings: Settings
    @Environment(\.dismiss) var dismiss
    @State private var showImporter = false
    @State private var message: String?
    @State private var confirmSample = false
    @State private var showNiimbot = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { PCLinkView() } label: { Label("Éditer le plan depuis un PC", systemImage: "desktopcomputer") }
                } footer: { Text("En direct par Wi-Fi ou par câble, sans fichier à transférer.") }
                Section {
                    NavigationLink { OdooSettingsView() } label: { Label("Connexion Odoo", systemImage: "link") }
                } header: { Text("Stock réel") } footer: { Text("Lit le stock Odoo et consomme les articles (sortie, ordre de fabrication, inventaire).") }
                Section {
                    Toggle("Grille magnétique", isOn: $settings.snapEnabled)
                    Picker("Pas de la grille", selection: $settings.gridSize) {
                        ForEach([1.0, 2.0, 5.0, 10.0], id: \.self) { Text("\(Int($0)) u · \(String(format: "%g", settings.metres($0))) m").tag($0) }
                    }
                    Toggle("Aimanter aux autres éléments", isOn: $settings.snapToObjects)
                    Toggle("Racks toujours de même dimension", isOn: $settings.uniformRacks)
                    Toggle("Afficher la grille", isOn: $settings.showGrid)
                    Picker("Pas de rotation", selection: $settings.rotationStep) {
                        ForEach([15.0, 45.0, 90.0], id: \.self) { Text("\(Int($0))°").tag($0) }
                    }
                } header: { Text("Édition du plan") } footer: { Text("Les éléments se calent sur la grille et s'alignent sur les bords voisins, avec des repères visibles pendant le déplacement.") }

                Section("Plan 2D") {
                    Stepper(value: $settings.unitCm, in: 1...100, step: 1) { LabeledContent("Échelle", value: "1 u = \(Int(settings.unitCm)) cm") }
                    Toggle("Noms des éléments", isOn: $settings.showLabels)
                    Toggle("Pastilles de pièces à récupérer", isOn: $settings.showBadges)
                    Toggle("Itinéraire animé", isOn: $settings.animateRoute)
                }

                Section("Plan 3D") {
                    Picker("Ambiance", selection: $settings.ambiance3D) {
                        Text("Atelier").tag(0); Text("Jour").tag(1); Text("Nuit").tag(2)
                    }
                    Picker("Qualité de rendu (Metal)", selection: $settings.quality3D) {
                        Text("Standard").tag(0); Text("Élevée").tag(1); Text("Photoréaliste").tag(2)
                    }
                    Toggle("Ombres portées", isOn: $settings.shadows3D)
                    Toggle("Cartons et accessoires", isOn: $settings.props3D)
                    Toggle("Éclat lumineux (bloom)", isOn: $settings.bloom3D)
                    Picker("Hauteur sous plafond", selection: $settings.ceilingM) {
                        Text("2,50 m").tag(2.5); Text("3,00 m").tag(3.0); Text("4,00 m").tag(4.0); Text("5,00 m").tag(5.0); Text("6,00 m").tag(6.0)
                    }
                    Toggle("Rotation libre (1 doigt)", isOn: $settings.free3D)
                    Toggle("Projection orthographique (CAO)", isOn: $settings.ortho3D)
                    Toggle("Rotation automatique", isOn: $settings.autoOrbit)
                }

                Section {
                    Picker("Thème", selection: $settings.appearance) {
                        Text("Système").tag(0); Text("Sombre").tag(1); Text("Clair").tag(2)
                    }.pickerStyle(.segmented)
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent("Transparence de la barre", value: "\(Int((1 - settings.barOpacity) * 100)) %")
                        Slider(value: $settings.barOpacity, in: 0.15...1)
                    }
                    Toggle("Libellés de la barre", isOn: $settings.barLabels)
                    Toggle("Retours haptiques", isOn: $settings.haptics)
                } header: { Text("Apparence") }

                Section {
                    Picker("Glisser → (1re action)", selection: $settings.swipeLead1) { ForEach(SwipeKind.allCases) { Label($0.title, systemImage: $0.icon).tag($0.rawValue) } }
                    Picker("Glisser → (2e action)", selection: $settings.swipeLead2) { ForEach(SwipeKind.allCases) { Label($0.title, systemImage: $0.icon).tag($0.rawValue) } }
                    Picker("← Glisser (1re action)", selection: $settings.swipeTrail1) { ForEach(SwipeKind.allCases) { Label($0.title, systemImage: $0.icon).tag($0.rawValue) } }
                    Picker("← Glisser (2e action)", selection: $settings.swipeTrail2) { ForEach(SwipeKind.allCases) { Label($0.title, systemImage: $0.icon).tag($0.rawValue) } }
                    Toggle("Balayage complet = 1re action", isOn: $settings.fullSwipe)
                } header: { Text("Gestes de balayage") } footer: { Text("S'applique aux listes de pièces : stock, rack, tournée et stock réel.") }

                Section("Données") {
                    Button { showNiimbot = true } label: { Label("Imprimante Niimbot", systemImage: "printer.dotmatrix") }
                    NavigationLink { BankView() } label: { LabeledContent { Text("\(store.bank.count)").foregroundStyle(.secondary) } label: { Label("Emplacements mémorisés", systemImage: "bookmark") } }
                    Button { showImporter = true } label: { Label("Importer une sauvegarde Metifab (.json)", systemImage: "square.and.arrow.down") }
                    if let url = store.exportURL() { ShareLink(item: url) { Label("Exporter les données", systemImage: "square.and.arrow.up") } }
                    Button(role: .destructive) { confirmSample = true } label: { Label("Recharger le plan d'exemple", systemImage: "wand.and.stars") }
                    LabeledContent("Pièces", value: "\(store.items.count)")
                    LabeledContent("Étages", value: "\(store.floors.count)")
                }

                Section("À propos") {
                    LabeledContent("Version", value: appVersion)
                    Text("Metifab — gestion de magasin, plans 2D/3D et itinéraires.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            .premiumList()
            .background(AppBackground())
            .sheet(isPresented: $showNiimbot) { NiimbotConnectView().presentationDetents([.large]) }
            .navigationTitle("Réglages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("OK") { dismiss() } }
            .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { res in
                switch res {
                case .success(let url): do { try store.importBackup(from: url); message = "Sauvegarde importée." } catch { message = error.localizedDescription }
                case .failure(let e): message = e.localizedDescription
                }
            }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) { Button("OK", role: .cancel) {} }
            .alert("Remplacer les données par l'exemple ?", isPresented: $confirmSample) {
                Button("Remplacer", role: .destructive) { store.loadSample() }
                Button("Annuler", role: .cancel) {}
            }
        }
    }
}

/// Version affichée dans les réglages : identique à celle indiquée sur GitHub, ex. « 3.8.0 (48) ».
private var appVersion: String {
    let i = Bundle.main.infoDictionary
    let v = i?["CFBundleShortVersionString"] as? String ?? "?"
    let b = i?["CFBundleVersion"] as? String ?? "?"
    return "\(v) (\(b))"
}
