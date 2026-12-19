import Foundation
import CoreGraphics

/// Aimantation : grille + bords des éléments voisins, avec repères d'alignement.
struct SnapResult {
    var x: Double
    var y: Double
    var guideX: Double? = nil
    var guideY: Double? = nil
}

enum Snap {
    static func grid(_ v: Double, _ g: Double) -> Double { g > 0 ? (v / g).rounded() * g : v.rounded() }

    private static func edgesX(_ z: Zone) -> [Double] { [z.x, z.x + z.w / 2, z.x + z.w] }
    private static func edgesY(_ z: Zone) -> [Double] { [z.y, z.y + z.h / 2, z.y + z.h] }

    /// Déplacement d'une zone vers (px, py).
    static func move(_ z: Zone, toX px: Double, y py: Double, others: [Zone], settings: Settings, threshold: Double) -> SnapResult {
        var r = SnapResult(x: px.rounded(), y: py.rounded())
        if settings.snapEnabled { r.x = grid(px, settings.gridSize); r.y = grid(py, settings.gridSize) }
        guard settings.snapToObjects else { return r }
        let cands = others.filter { $0.id != z.id && $0.type != "room" }
        var bestDX = threshold, bestDY = threshold
        // Parements intérieurs des pièces : les racks se plaquent contre les murs
        for room in others where room.type == "room" {
            let t = Openings.roomThickness
            for oe in [room.x + t, room.x + room.w - t] {
                for me in [0.0, z.w] {
                    let d = (px + me) - oe
                    if abs(d) < bestDX { bestDX = abs(d); r.x = oe - me; r.guideX = oe }
                }
            }
            for oe in [room.y + t, room.y + room.h - t] {
                for me in [0.0, z.h] {
                    let d = (py + me) - oe
                    if abs(d) < bestDY { bestDY = abs(d); r.y = oe - me; r.guideY = oe }
                }
            }
        }
        for o in cands {
            for oe in edgesX(o) {
                for (k, me) in [0.0, z.w / 2, z.w].enumerated() {
                    _ = k
                    let d = (px + me) - oe
                    if abs(d) < bestDX { bestDX = abs(d); r.x = oe - me; r.guideX = oe }
                }
            }
            for oe in edgesY(o) {
                for me in [0.0, z.h / 2, z.h] {
                    let d = (py + me) - oe
                    if abs(d) < bestDY { bestDY = abs(d); r.y = oe - me; r.guideY = oe }
                }
            }
        }
        return r
    }

    /// Redimensionnement par la poignée bas-droite : (right, bottom) cibles.
    static func resize(_ z: Zone, toRight pr: Double, bottom pb: Double, others: [Zone], settings: Settings, threshold: Double) -> SnapResult {
        var right = pr, bottom = pb
        var r = SnapResult(x: 0, y: 0)
        if settings.snapEnabled { right = grid(pr, settings.gridSize); bottom = grid(pb, settings.gridSize) }
        if settings.snapToObjects {
            var bx = threshold, by = threshold
            for o in others where o.id != z.id && o.type != "room" {
                for oe in [o.x, o.x + o.w] where abs(pr - oe) < bx { bx = abs(pr - oe); right = oe; r.guideX = oe }
                for oe in [o.y, o.y + o.h] where abs(pb - oe) < by { by = abs(pb - oe); bottom = oe; r.guideY = oe }
            }
        }
        r.x = max(4, right - z.x)   // largeur
        r.y = max(4, bottom - z.y)  // hauteur
        return r
    }

    static func overlaps(_ a: Zone, _ b: Zone) -> Bool {
        a.x < b.x + b.w - 0.5 && a.x + a.w > b.x + 0.5 && a.y < b.y + b.h - 0.5 && a.y + a.h > b.y + 0.5
    }
}
