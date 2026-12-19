import Foundation
import CoreGraphics

/// Uniformisation et alignement des racks : même dimension, alignés entre eux (lignes, colonnes, écarts réguliers)
/// et plaqués contre les murs voisins.
enum RackLayout {
    struct Size { var L: Double; var S: Double }

    /// Dimension standard : celle réglée dans les préférences, sinon la plus fréquente parmi les racks existants.
    static func standard(in f: Floor, settings: Settings, useStored: Bool = true) -> Size? {
        if useStored && settings.rackL > 0 && settings.rackS > 0 { return Size(L: settings.rackL, S: settings.rackS) }
        let racks = f.zones.filter { $0.isRack }
        guard !racks.isEmpty else { return nil }
        var count: [String: (Int, Size)] = [:]
        for r in racks {
            let L = max(r.w, r.h).rounded(), S = min(r.w, r.h).rounded()
            let k = "\(L)x\(S)"
            count[k] = ((count[k]?.0 ?? 0) + 1, Size(L: L, S: S))
        }
        return count.values.max { $0.0 < $1.0 }?.1
    }

    /// Applique la dimension en conservant l'orientation et le centre de chaque rack.
    static func resized(_ r: Zone, to s: Size) -> Zone {
        var z = r
        let cx = r.x + r.w / 2, cy = r.y + r.h / 2
        if r.w >= r.h { z.w = s.L; z.h = s.S } else { z.w = s.S; z.h = s.L }
        z.x = cx - z.w / 2; z.y = cy - z.h / 2
        return z
    }

    static func uniformSize(floor f: Floor, to s: Size) -> [Zone] {
        f.zones.filter { $0.isRack && !$0.locked }.map { resized($0, to: s) }
    }

    /// Dimension + plaquage aux murs + alignement en lignes/colonnes + écarts réguliers.
    static func tidy(floor f: Floor, size s: Size, grid g: Double, tol: Double) -> [Zone] {
        var racks = f.zones.filter { $0.isRack && !$0.locked && $0.rot == 0 }.map { resized($0, to: s) }
        guard !racks.isEmpty else { return [] }
        let step = g > 0 ? g : 1
        for i in racks.indices { racks[i].x = (racks[i].x / step).rounded() * step; racks[i].y = (racks[i].y / step).rounded() * step }

        // 1. Plaquage contre les murs (parements intérieurs des pièces et murs dessinés)
        let walls = Openings.walls(in: f).map { $0.rect }
        var pinX = [Bool](repeating: false, count: racks.count), pinY = pinX
        for i in racks.indices {
            let r = racks[i]
            var bestX = tol + 0.001, bestY = tol + 0.001
            for w in walls {
                let wx0 = Double(w.minX), wx1 = Double(w.maxX), wy0 = Double(w.minY), wy1 = Double(w.maxY)
                let overlapY = min(r.y + r.h, wy1) - max(r.y, wy0) > 0.5
                let overlapX = min(r.x + r.w, wx1) - max(r.x, wx0) > 0.5
                if overlapY {
                    if abs(r.x - wx1) < bestX { bestX = abs(r.x - wx1); racks[i].x = wx1; pinX[i] = true }
                    if abs(r.x + r.w - wx0) < bestX { bestX = abs(r.x + r.w - wx0); racks[i].x = wx0 - r.w; pinX[i] = true }
                }
                if overlapX {
                    if abs(r.y - wy1) < bestY { bestY = abs(r.y - wy1); racks[i].y = wy1; pinY[i] = true }
                    if abs(r.y + r.h - wy0) < bestY { bestY = abs(r.y + r.h - wy0); racks[i].y = wy0 - r.h; pinY[i] = true }
                }
            }
        }

        // 2. Alignement : mêmes bords haut pour une rangée, mêmes bords gauche pour une colonne
        func cluster(_ key: (Int) -> Double) -> [[Int]] {
            let order = racks.indices.sorted { key($0) < key($1) }
            var groups: [[Int]] = []
            for i in order {
                if let first = groups.last?.first, abs(key(i) - key(first)) <= tol { groups[groups.count - 1].append(i) } else { groups.append([i]) }
            }
            return groups
        }
        for grp in cluster({ racks[$0].y }) where grp.count > 1 {
            let pinned = grp.first(where: { pinY[$0] }).map { racks[$0].y }
            let t = pinned ?? ((grp.map { racks[$0].y }.reduce(0, +) / Double(grp.count)) / step).rounded() * step
            for i in grp { racks[i].y = t; if pinned != nil { pinY[i] = true } }
        }
        for grp in cluster({ racks[$0].x }) where grp.count > 1 {
            let pinned = grp.first(where: { pinX[$0] }).map { racks[$0].x }
            let t = pinned ?? ((grp.map { racks[$0].x }.reduce(0, +) / Double(grp.count)) / step).rounded() * step
            for i in grp { racks[i].x = t; if pinned != nil { pinX[i] = true } }
        }

        // 3. Écarts réguliers dans chaque rangée / colonne
        func equalize(horizontal: Bool) {
            let groups = cluster({ horizontal ? racks[$0].y : racks[$0].x })
            for grp in groups where grp.count >= 3 {
                let sorted = grp.sorted { horizontal ? racks[$0].x < racks[$1].x : racks[$0].y < racks[$1].y }
                func start(_ i: Int) -> Double { horizontal ? racks[i].x : racks[i].y }
                func len(_ i: Int) -> Double { horizontal ? racks[i].w : racks[i].h }
                var gaps: [Double] = []
                for k in 0..<(sorted.count - 1) { gaps.append(start(sorted[k + 1]) - (start(sorted[k]) + len(sorted[k]))) }
                guard gaps.allSatisfy({ $0 >= 0 }), let mn = gaps.min(), let mx = gaps.max(), mx - mn > 0.01, mx - mn <= tol * 3 else { continue }
                let pins = horizontal ? pinX : pinY
                let firstPinned = pins[sorted.first!], lastPinned = pins[sorted.last!]
                var gap = (gaps.sorted()[gaps.count / 2] / step).rounded() * step
                if firstPinned && lastPinned {
                    let total = start(sorted.last!) + len(sorted.last!) - start(sorted.first!) - sorted.reduce(0) { $0 + len($1) }
                    gap = max(0, total / Double(sorted.count - 1))
                }
                if lastPinned && !firstPinned {
                    var pos = start(sorted.last!)
                    for k in stride(from: sorted.count - 2, through: 0, by: -1) {
                        pos -= gap + len(sorted[k])
                        if horizontal { racks[sorted[k]].x = pos } else { racks[sorted[k]].y = pos }
                    }
                } else {
                    var pos = start(sorted.first!) + len(sorted.first!) + gap
                    for k in 1..<sorted.count {
                        if horizontal { racks[sorted[k]].x = pos } else { racks[sorted[k]].y = pos }
                        pos += len(sorted[k]) + gap
                    }
                }
            }
        }
        equalize(horizontal: true)
        equalize(horizontal: false)
        return racks
    }
}
