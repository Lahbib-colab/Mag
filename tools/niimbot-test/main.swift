import Foundation

var failures = 0
func check(_ ok: Bool, _ name: String) { print((ok ? "OK   " : "ÉCHEC ") + name); if !ok { failures += 1 } }

let blank = [UInt8](repeating: 0, count: 48)
var line = blank; line[0] = 0xFF; line[47] = 0x01

let p = NiimbotB1.rowPackets([blank, blank, line, line, line, blank])
check(p.count == 3, "lignes identiques regroupées")
check(p[0].cmd == 0x84 && p[0].data == [0, 0, 2], "lignes vides")
check(p[1].cmd == 0x85 && Array(p[1].data.prefix(6)) == [0, 2, 0, 9, 0, 3], "position, pixels noirs, répétitions")
check(p[1].data.count == 6 + 48, "largeur de ligne 384 px")
check(p[2].cmd == 0x84 && p[2].data == [0, 5, 1], "dernière ligne")

let tall = NiimbotB1.rowPackets([[UInt8]](repeating: blank, count: 450))
check(tall.map { Int($0.data[2]) } == [200, 200, 50], "répétition limitée à 200")
check(tall[2].data[0] == 1 && tall[2].data[1] == 144, "position sur 2 octets")

let full = NiimbotB1.rowPackets([[UInt8](repeating: 0xFF, count: 48)])
check(full[0].data[3] == 0x80 && full[0].data[4] == 0x01, "384 pixels noirs")

check(NiimbotB1.dpi(model: 4096) == 203 && NiimbotB1.dpi(model: 4097) == 300, "résolution par modèle")
check(NiimbotB1.dpi(model: 9999) == nil, "modèle inconnu : réglage conservé")
check(NiimbotB1.isStandard(model: 4096, dpi: 300), "B1 détectée")
check(!NiimbotB1.isStandard(model: 4097, dpi: 203), "B1 Pro jamais traitée comme B1")
check(NiimbotB1.isStandard(model: nil, dpi: 203) && !NiimbotB1.isStandard(model: nil, dpi: 300), "sans détection")

exit(failures == 0 ? 0 : 1)
