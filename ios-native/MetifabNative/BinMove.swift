import Foundation
import CoreGraphics

/// Bac posé sur une étagère : colonne `slot` (0…4), hauteur `stack` (0 = posé sur l'étagère), plusieurs articles possibles.
struct Bin: Codable, Identifiable, Hashable {
    var id: String
    var rackId: String
    var levelId: String
    var slot: Int
    var stack: Int
    var name: String
    var kind: String? = nil      // nil : bac gris · "carton" · "pallet" (jusqu'à 3 côte à côte par niveau, sans bac)

    var isPallet: Bool { kind == "pallet" }
    var isCarton: Bool { kind == "carton" }
    var word: String { isPallet ? "Palette" : isCarton ? "Carton" : "Bac" }
}

/// Règles de déplacement des bacs, sans interface : testées dans GitHub Actions (tools/bin-test).
enum BinMove {
    static let slots = 5, maxStack = 3, maxPallets = 3

    /// Pose le bac dans la case visée. Case occupée : les voisins se décalent vers la case libre la plus proche ; rangée pleine : échange.
    static func move(_ all: [Bin], id: String, levelId: String, slot: Int, stack: Int) -> [Bin] {
        guard let i = all.firstIndex(where: { $0.id == id }), (0..<slots).contains(slot), (0..<maxStack).contains(stack) else { return all }
        var bins = all
        let old = bins[i]
        // Les palettes se rangent côte à côte (rang = slot) et ne partagent pas leur niveau avec des bacs.
        let there = all.filter { $0.id != id && $0.rackId == old.rackId && $0.levelId == levelId }
        if old.isPallet {
            guard there.allSatisfy({ $0.isPallet }), there.count < maxPallets else { return all }
            var row = there.sorted { $0.slot < $1.slot }.map { $0.id }
            row.insert(id, at: min(slot, row.count))
            bins[i].levelId = levelId; bins[i].stack = 0
            for (n, k) in row.enumerated() { if let j = bins.firstIndex(where: { $0.id == k }) { bins[j].slot = n } }
            return settle(bins, rack: old.rackId, levelId: old.levelId)
        }
        if there.contains(where: { $0.isPallet }) { return all }
        func inRow(_ b: Bin) -> Bool { b.id != id && b.rackId == old.rackId && b.levelId == levelId && b.stack == stack }
        let used = Set(bins.filter(inRow).map { $0.slot })
        if used.contains(slot) {
            let right = slot + 1 < slots ? ((slot + 1)..<slots).first { !used.contains($0) } : nil
            let left = (0..<slot).last { !used.contains($0) }
            let sameRow = old.levelId == levelId && old.stack == stack
            let free = sameRow ? (old.slot < slot ? left : right) : (right ?? left)      // même rangée : on comble la place quittée
            let sameColumn = old.levelId == levelId && old.slot == slot                  // pile : les deux bacs s'intervertissent
            if let f = free, !sameColumn {
                for k in bins.indices where inRow(bins[k]) {
                    if f > slot && bins[k].slot >= slot && bins[k].slot < f { bins[k].slot += 1 }
                    else if f < slot && bins[k].slot <= slot && bins[k].slot > f { bins[k].slot -= 1 }
                }
            } else if let j = bins.firstIndex(where: { inRow($0) && $0.slot == slot }) {
                bins[j].levelId = old.levelId; bins[j].slot = old.slot; bins[j].stack = old.stack
            }
        }
        bins[i].levelId = levelId; bins[i].slot = slot; bins[i].stack = stack
        return settle(settle(bins, rack: old.rackId, levelId: levelId), rack: old.rackId, levelId: old.levelId)
    }

    /// Aucun bac ne flotte : dans chaque colonne, les bacs descendent sur celui du dessous.
    static func settle(_ all: [Bin], rack: String, levelId: String) -> [Bin] {
        var bins = all
        // Palettes : rangs sans trou, de gauche à droite
        let row = bins.indices.filter { bins[$0].rackId == rack && bins[$0].levelId == levelId && bins[$0].isPallet }.sorted { bins[$0].slot < bins[$1].slot }
        for (n, k) in row.enumerated() { bins[k].slot = n; bins[k].stack = 0 }
        for s in 0..<slots {
            let col = bins.indices.filter { bins[$0].rackId == rack && bins[$0].levelId == levelId && bins[$0].slot == s }.sorted { bins[$0].stack < bins[$1].stack }
            for (n, k) in col.enumerated() { bins[k].stack = n }
        }
        return bins
    }

    /// Case la plus proche du doigt ; `p` est relatif au coin haut gauche de la grille.
    static func cell(at p: CGPoint, width: CGFloat, rows: Int, cellH: CGFloat, gap: CGFloat) -> (slot: Int, stack: Int) {
        let w = max(1, width + gap) / CGFloat(slots)
        let s = min(slots - 1, max(0, Int(((p.x + gap / 2) / w).rounded(.down))))
        let r = min(rows - 1, max(0, Int(((p.y + gap / 2) / (cellH + gap)).rounded(.down))))
        return (s, rows - 1 - r)
    }
}
