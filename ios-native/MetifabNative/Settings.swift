import SwiftUI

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

    /// Préférences d'affichage et de gestes remises à zéro. L'échelle, la taille des racks et la hauteur sous plafond décrivent votre magasin : elles ne changent pas.
    func resetPreferences() {
        snapEnabled = true; snapToObjects = true; uniformRacks = true; gridSize = 5; showGrid = false; rotationStep = 90
        showLabels = true; showBadges = true; animateRoute = true
        shadows3D = true; props3D = true; bloom3D = true; quality3D = 1; ambiance3D = 0; autoOrbit = false; free3D = false; ortho3D = false
        haptics = true; appearance = 0; barOpacity = 0.85; barLabels = true
        swipeLead1 = "done"; swipeLead2 = "route"; swipeTrail1 = "delete"; swipeTrail2 = "edit"; fullSwipe = true
    }

    func metres(_ units: Double) -> Double { units * unitCm / 100 }
}
