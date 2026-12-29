import Foundation

// MARK: - Particularités de la Niimbot B1 standard (203 DPI, protocole 3)
// Partie sans interface ni Bluetooth, testée par tools/niimbot-test.

enum NiimbotB1 {
    /// Identifiants de modèle renvoyés par la commande 0x40 08.
    static let b1 = 4096, b1Pro = 4097, b1SE = 4098

    static func dpi(model: Int) -> Int? {
        switch model {
        case b1, b1SE: return 203
        case b1Pro: return 300
        default: return nil
        }
    }

    static func modelName(_ model: Int) -> String {
        switch model {
        case b1: return "B1"
        case b1SE: return "B1 SE"
        case b1Pro: return "B1 Pro"
        default: return "modèle \(model)"
        }
    }

    /// Faut-il utiliser la séquence B1 standard ? Le modèle détecté prime ; sinon on suit la résolution choisie.
    static func isStandard(model: Int?, dpi: Int) -> Bool {
        if let m = model { return m == b1 || m == b1SE }
        return dpi == 203
    }

    /// Lignes d'image au format B1 : ligne vide = 0x84 [y, y, répétitions] ;
    /// ligne imprimée = 0x85 [y, y, 0, nbNoirs bas, nbNoirs haut, répétitions, pixels…].
    static func rowPackets(_ rows: [[UInt8]]) -> [(cmd: UInt8, data: [UInt8], y: Int)] {
        var out: [(cmd: UInt8, data: [UInt8], y: Int)] = []
        var y = 0
        while y < rows.count {
            let row = rows[y]
            var n = 1
            while y + n < rows.count && n < 200 && rows[y + n] == row { n += 1 }
            let pos = [UInt8(y >> 8 & 0xFF), UInt8(y & 0xFF)]
            let black = row.reduce(0) { $0 + $1.nonzeroBitCount }
            if black == 0 {
                out.append((0x84, pos + [UInt8(n)], y))
            } else {
                out.append((0x85, pos + [0, UInt8(black & 0xFF), UInt8(black >> 8 & 0xFF), UInt8(n)] + row, y))
            }
            y += n
        }
        return out
    }
}
