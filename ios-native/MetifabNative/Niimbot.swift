import SwiftUI
import CoreBluetooth

// MARK: - Protocole Niimbot (non officiel, d'après niimprint / NiimBlue — même logique que niimbotService.js)

enum NiimbotError: LocalizedError {
    case notConnected, busy, timeout(UInt8), printer, disconnected, invalidImage, bluetoothOff, unauthorized, noChannel(String)
    var errorDescription: String? {
        switch self {
        case .notConnected: return "Imprimante non connectée."
        case .busy: return "Une impression est déjà en cours."
        case .timeout(let c): return String(format: "Pas de réponse de l'imprimante (commande 0x%02X).", c)
        case .printer: return "L'imprimante signale une erreur : étiquettes absentes, capot ouvert ou format non supporté ?"
        case .disconnected: return "Connexion Bluetooth perdue avec l'imprimante."
        case .invalidImage: return "Image d'étiquette invalide."
        case .bluetoothOff: return "Le Bluetooth est désactivé. Activez-le dans Réglages."
        case .unauthorized: return "Accès Bluetooth refusé. Autorisez Metifab dans Réglages › Confidentialité › Bluetooth."
        case .noChannel(let s): return "Canal de communication introuvable. \(s)"
        }
    }
}

struct NPacket { let cmd: UInt8; let data: [UInt8] }

enum NiimbotProtocol {
    /// Résolution : 300 DPI (tête 576 px) par défaut, 203 DPI (tête 384 px) sur les B1 classiques.
    static var dpi: Int { let v = UserDefaults.standard.integer(forKey: "niimbotDPI"); return v == 203 ? 203 : 300 }
    static var headWidthPx: Int { dpi == 203 ? 384 : 576 }
    static let candidateServices = ["E7810A71-73AE-499D-8C15-FAA9AEF0C3F2", "49535343-FE7D-4AE5-8FA9-9FAFD205E455", "0000FF00-0000-1000-8000-00805F9B34FB"].map { CBUUID(string: $0) }

    enum Cmd {
        static let startPrint: UInt8 = 0x01, startPage: UInt8 = 0x03, setDimension: UInt8 = 0x13
        static let density: UInt8 = 0x21, labelType: UInt8 = 0x23, imageRow: UInt8 = 0x85
        static let status: UInt8 = 0xA3, endPage: UInt8 = 0xE3, endPrint: UInt8 = 0xF3, error: UInt8 = 0xDB
    }

    /// 55 55 | cmd | len | data | checksum (XOR cmd, len, data) | AA AA
    static func packet(_ cmd: UInt8, _ data: [UInt8]) -> Data {
        var out: [UInt8] = [0x55, 0x55, cmd, UInt8(data.count)] + data
        var cs = cmd ^ UInt8(data.count)
        for b in data { cs ^= b }
        out += [cs, 0xAA, 0xAA]
        return Data(out)
    }

    struct Parser {
        private var buf: [UInt8] = []
        mutating func push(_ d: Data) -> [NPacket] {
            buf += [UInt8](d)
            var out: [NPacket] = []
            while true {
                var start = -1
                if buf.count >= 2 { for i in 0..<(buf.count - 1) where buf[i] == 0x55 && buf[i + 1] == 0x55 { start = i; break } }
                if start < 0 { buf = Array(buf.suffix(1)); break }
                if start > 0 { buf.removeFirst(start) }
                if buf.count < 4 { break }
                let len = Int(buf[3]), total = len + 7
                if buf.count < total { break }
                let frame = Array(buf[0..<total]); buf.removeFirst(total)
                guard frame[total - 2] == 0xAA, frame[total - 1] == 0xAA else { continue }
                let data = Array(frame[4..<(4 + len)])
                var cs = frame[2] ^ UInt8(len)
                for b in data { cs ^= b }
                guard cs == frame[4 + len] else { continue }
                out.append(NPacket(cmd: frame[2], data: data))
            }
            return out
        }
    }

    /// Image → bitmap monochrome (1 = noir, bit de poids fort à gauche), largeur limitée à la tête.
    static func bitmap(_ image: UIImage, threshold: Int) -> (w: Int, h: Int, rows: [[UInt8]])? {
        guard let cg = image.cgImage else { return nil }
        var w = cg.width, h = cg.height
        guard w > 0, h > 0 else { return nil }
        if w > headWidthPx { h = max(1, Int((Double(h) * Double(headWidthPx) / Double(w)).rounded())); w = headWidthPx }
        var gray = [UInt8](repeating: 255, count: w * h)
        let ok: Bool = gray.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                      space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            ctx.setFillColor(gray: 1, alpha: 1); ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.interpolationQuality = .high
            ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        let bpr = (w + 7) / 8
        var rows: [[UInt8]] = []
        rows.reserveCapacity(h)
        for y in 0..<h {
            var row = [UInt8](repeating: 0, count: bpr)
            for x in 0..<w where Int(gray[y * w + x]) < threshold { row[x >> 3] |= UInt8(0x80 >> (x & 7)) }
            rows.append(row)
        }
        return (w, h, rows)
    }
}

// MARK: - Imprimante (CoreBluetooth)

struct NiimbotFound: Identifiable, Hashable {
    let id: UUID
    let name: String
    var rssi: Int
}

@MainActor
final class NiimbotPrinter: NSObject, ObservableObject {
    enum State: Equatable { case idle, scanning, connecting, connected, printing }

    @Published private(set) var state: State = .idle
    @Published private(set) var status = "Imprimante non connectée"
    @Published private(set) var found: [NiimbotFound] = []
    @Published private(set) var connectedName: String?
    @Published private(set) var progress: Double = 0
    /// Modèle annoncé par l'imprimante à la connexion (nil si elle ne répond pas).
    @Published private(set) var model: Int?
    @Published var lastError: String?
    @Published private(set) var diagnostics = ""
    var prefixesText: String {
        get { UserDefaults.standard.string(forKey: "niimbotPrefixes") ?? "B1,B21,B3,D1" }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: "niimbotPrefixes") }
    }

    private var central: CBCentralManager!
    private var peripherals: [UUID: CBPeripheral] = [:]
    private var peripheral: CBPeripheral?
    private var characteristic: CBCharacteristic?
    /// Canaux utilisables, dans l'ordre de découverte.
    private var channels: [(service: CBUUID, ch: CBCharacteristic)] = []
    private var pendingServices = 0
    private var parser = NiimbotProtocol.Parser()
    private var wantScan = false
    private var wantReconnect = false
    private var identifying = false
    private var protocolVersion: Int?
    private var printerErrorCode: UInt8?

    private struct Waiter { let id = UUID(); let codes: [UInt8]; let cont: CheckedContinuation<NPacket, Error> }
    private var waiters: [Waiter] = []

    private var lastId: UUID? {
        get { UserDefaults.standard.string(forKey: "niimbotLastId").flatMap(UUID.init) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: "niimbotLastId") }
    }
    var hasLast: Bool { lastId != nil }
    var isConnected: Bool { state == .connected || state == .printing }

    override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main, options: [CBCentralManagerOptionShowPowerAlertKey: true])
    }

    private var prefixes: [String] { prefixesText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces).uppercased() }.filter { !$0.isEmpty } }

    // MARK: Connexion
    func startScan() {
        lastError = nil; found = []
        guard checkReady() else { wantScan = true; return }
        wantScan = false
        state = .scanning; status = "Recherche de l'imprimante…"
        central.scanForPeripherals(withServices: nil, options: [CBCentralManagerScanOptionAllowDuplicatesKey: false])
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 20_000_000_000)
            if state == .scanning { stopScan(); status = found.isEmpty ? "Aucune imprimante trouvée — allumez la B1 et rapprochez-vous." : "Recherche terminée" }
        }
    }

    func stopScan() {
        central.stopScan()
        if state == .scanning { state = .idle }
    }

    func connect(_ f: NiimbotFound) {
        guard let p = peripherals[f.id] else { return }
        open(p)
    }

    /// Reconnexion à la dernière imprimante utilisée (sans nouvelle recherche).
    func reconnectLast() {
        guard let id = lastId, checkReady() else { return }
        if let p = central.retrievePeripherals(withIdentifiers: [id]).first { peripherals[id] = p; open(p) } else { startScan() }
    }

    private func open(_ p: CBPeripheral) {
        central.stopScan()
        peripheral = p; p.delegate = self
        state = .connecting; status = "Connexion à \(p.name ?? "l'imprimante")…"; lastError = nil
        characteristic = nil; channels = []; identifying = false; parser = NiimbotProtocol.Parser(); diagnostics = ""
        central.connect(p, options: nil)
        let id = p.identifier
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            if state == .connecting, !identifying, peripheral?.identifier == id { disconnect(); lastError = "Délai dépassé. Vérifiez que l'imprimante est allumée et non connectée à un autre appareil."; status = "Connexion échouée" }
        }
    }

    func disconnect() {
        wantReconnect = false
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        cleanup(); state = .idle; status = "Imprimante déconnectée"
    }

    private func checkReady() -> Bool {
        switch central.state {
        case .poweredOn: return true
        case .unauthorized: lastError = NiimbotError.unauthorized.errorDescription; status = "Bluetooth non autorisé"; return false
        case .poweredOff: lastError = NiimbotError.bluetoothOff.errorDescription; status = "Bluetooth désactivé"; return false
        case .unsupported: lastError = "Bluetooth non supporté sur cet appareil."; return false
        default: return false          // .unknown / .resetting : on réessaiera à la mise à jour d'état
        }
    }

    private func cleanup() {
        characteristic = nil; channels = []; peripheral = nil; connectedName = nil; model = nil; protocolVersion = nil; identifying = false; parser = NiimbotProtocol.Parser()
        failWaiters(NiimbotError.disconnected)
    }

    private func failWaiters(_ e: Error) {
        let ws = waiters; waiters = []
        ws.forEach { $0.cont.resume(throwing: e) }
    }

    // MARK: Échanges
    private func writeRaw(_ data: Data) async throws {
        guard let p = peripheral, let ch = characteristic, isConnected || identifying else { throw NiimbotError.notConnected }
        let mtu = max(20, p.maximumWriteValueLength(for: .withoutResponse))
        let useNoResp = ch.properties.contains(.writeWithoutResponse)
        var i = 0
        while i < data.count {
            let part = data.subdata(in: i..<min(i + mtu, data.count)); i += mtu
            if useNoResp {
                var guardCount = 0
                while !p.canSendWriteWithoutResponse && guardCount < 400 { try await Task.sleep(nanoseconds: 5_000_000); guardCount += 1 }
                p.writeValue(part, for: ch, type: .withoutResponse)
            } else {
                p.writeValue(part, for: ch, type: .withResponse)
                try await Task.sleep(nanoseconds: 15_000_000)
            }
        }
    }

    private func send(_ cmd: UInt8, _ data: [UInt8]) async throws { try await writeRaw(NiimbotProtocol.packet(cmd, data)) }

    @discardableResult
    private func transceive(_ cmd: UInt8, _ data: [UInt8], timeout: Double = 3, replies: [UInt8]? = nil) async throws -> NPacket {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<NPacket, Error>) in
            let w = Waiter(codes: replies ?? [cmd &+ 1, cmd &+ 16], cont: cont)
            waiters.append(w)
            let wid = w.id
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                if let i = waiters.firstIndex(where: { $0.id == wid }) { let x = waiters.remove(at: i); x.cont.resume(throwing: NiimbotError.timeout(cmd)) }
            }
            Task { @MainActor in
                do { try await send(cmd, data) } catch {
                    if let i = waiters.firstIndex(where: { $0.id == wid }) { let x = waiters.remove(at: i); x.cont.resume(throwing: error) }
                }
            }
        }
    }

    private func handle(_ pk: NPacket) {
        if pk.cmd == NiimbotProtocol.Cmd.error { printerErrorCode = pk.data.first; failWaiters(NiimbotError.printer); return }
        if let i = waiters.firstIndex(where: { $0.codes.contains(pk.cmd) }) { let w = waiters.remove(at: i); w.cont.resume(returning: pk) }
    }

    // MARK: Choix du canal et identification
    /// La B1 expose plusieurs canaux Bluetooth mais ne répond que sur l'un d'eux :
    /// on les essaie (celui de Niimbot en premier) et on garde le premier qui répond.
    private func selectChannel(_ p: CBPeripheral) async {
        let niimbot = NiimbotProtocol.candidateServices[0]
        let order = channels.filter { $0.service == niimbot } + channels.filter { $0.service != niimbot }
        var chosen: CBCharacteristic?
        for c in order {
            guard identifying, state == .connecting, peripheral === p else { return }
            characteristic = c.ch
            parser = NiimbotProtocol.Parser()
            p.setNotifyValue(true, for: c.ch)
            for _ in 0..<40 where !c.ch.isNotifying { try? await Task.sleep(nanoseconds: 50_000_000) }
            guard c.ch.isNotifying else { continue }
            let answered = await identify()
            diagnostics += " · canal \(c.service.uuidString.prefix(8))/\(c.ch.uuid.uuidString.prefix(13)) \(answered ? "répond" : "muet")"
            if answered { chosen = c.ch; break }
        }
        guard identifying, state == .connecting, peripheral === p else { return }
        // Aucune réponse : on garde le canal utilisé par les versions précédentes.
        characteristic = chosen ?? (channels.first { NiimbotProtocol.candidateServices.contains($0.service) } ?? channels.first)?.ch
        guard let ch = characteristic else { fail(NiimbotError.noChannel(diagnostics)); return }
        if !ch.isNotifying { p.setNotifyValue(true, for: ch) }
        identifying = false
        connectedName = p.name ?? "Niimbot"
        lastId = p.identifier
        state = .connected; status = "Connectée : \(connectedName ?? "Niimbot")"
        var info = model.map { "\(NiimbotB1.modelName($0)) (\($0))" } ?? "modèle non communiqué"
        if let v = protocolVersion { info += " · protocole \(v)" }
        diagnostics += " · \(info) · \(NiimbotProtocol.dpi) DPI"
        Haptics.success()
    }

    /// Présente l'app à l'imprimante et lui demande son modèle. La B1 standard refuse
    /// d'imprimer sans cette initialisation. Renvoie false si le canal reste muet.
    private func identify() async -> Bool {
        // Paquet de connexion : précédé d'un octet 0x03.
        let hello = Data([0x03]) + NiimbotProtocol.packet(0xC1, [0x01])
        let greeting = try? await rawExchange(hello, reply: 0xC2, timeout: 1.2)
        let status = try? await transceive(0xA5, [0x01], timeout: 1.2)
        let info = try? await transceive(0x40, [0x08], timeout: 1.5, replies: [0x48])
        guard greeting != nil || status != nil || info != nil else { return false }
        if let d = status?.data, d.count > 12 { protocolVersion = Int(d[11]) * 100 + Int(d[12]) }
        if let r = info, let first = r.data.first {
            model = r.data.count >= 2 ? Int(first) << 8 | Int(r.data[1]) : Int(first) << 8
        }
        if let m = model, let d = NiimbotB1.dpi(model: m) { UserDefaults.standard.set(d, forKey: "niimbotDPI") }
        if NiimbotB1.isStandard(model: model, dpi: NiimbotProtocol.dpi) {
            for sub: UInt8 in [0x0B, 0x0D, 0x0A, 0x07, 0x03, 0x0C, 0x09] {
                _ = try? await transceive(0x40, [sub], timeout: 0.4, replies: [0x40 &+ sub])
            }
            _ = try? await transceive(0xDC, [0x04], timeout: 0.6, replies: [0xD9, 0xDD, 0xDE, 0xDF])
        }
        return true
    }

    /// Envoi d'une trame déjà construite, puis attente d'un code de réponse.
    private func rawExchange(_ frame: Data, reply: UInt8, timeout: Double) async throws -> NPacket {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<NPacket, Error>) in
            let w = Waiter(codes: [reply], cont: cont)
            waiters.append(w)
            let wid = w.id
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                if let i = waiters.firstIndex(where: { $0.id == wid }) { let x = waiters.remove(at: i); x.cont.resume(throwing: NiimbotError.timeout(reply)) }
            }
            Task { @MainActor in
                do { try await writeRaw(frame) } catch {
                    if let i = waiters.firstIndex(where: { $0.id == wid }) { let x = waiters.remove(at: i); x.cont.resume(throwing: error) }
                }
            }
        }
    }

    // MARK: Impression
    /// Imprime une étiquette (image déjà au bon format : largeur ≤ tête d'impression).
    func print(_ image: UIImage, quantity: Int = 1, density: Int = 3, labelType: Int = 1, threshold: Int = 140) async throws {
        guard isConnected else { throw NiimbotError.notConnected }
        guard state != .printing else { throw NiimbotError.busy }
        guard let bmp = NiimbotProtocol.bitmap(image, threshold: threshold) else { throw NiimbotError.invalidImage }
        let q = max(1, min(65535, quantity))
        state = .printing; status = "Impression en cours…"; progress = 0
        defer { if state == .printing { state = .connected; status = "Connectée : \(connectedName ?? "Niimbot")" } }
        typealias C = NiimbotProtocol.Cmd
        let standard = NiimbotB1.isStandard(model: model, dpi: NiimbotProtocol.dpi)
        printerErrorCode = nil
        defer { if let c = printerErrorCode { diagnostics += " · erreur imprimante \(c)" } }
        try await transceive(C.density, [UInt8(max(1, min(5, density)))])
        try await transceive(C.labelType, [UInt8(labelType & 0xFF)])
        // B1 : total de pages (u16), 4 octets à zéro, couleur de page (0 = monochrome)
        try await transceive(C.startPrint, [UInt8(q >> 8 & 0xFF), UInt8(q & 0xFF), 0, 0, 0, 0, 0])
        try await transceive(C.startPage, [0x01])
        try await transceive(C.setDimension, [UInt8(bmp.h >> 8 & 0xFF), UInt8(bmp.h & 0xFF), UInt8(bmp.w >> 8 & 0xFF), UInt8(bmp.w & 0xFF), UInt8(q >> 8 & 0xFF), UInt8(q & 0xFF)])
        if standard {
            for p in NiimbotB1.rowPackets(bmp.rows) {
                try await send(p.cmd, p.data)
                try await Task.sleep(nanoseconds: 10_000_000)
                progress = Double(p.y) / Double(bmp.h)
            }
        } else {
            for (y, row) in bmp.rows.enumerated() {
                try await send(C.imageRow, [UInt8(y >> 8 & 0xFF), UInt8(y & 0xFF), 0, 0, 0, 1] + row)
                try await Task.sleep(nanoseconds: 8_000_000)
                if y % 12 == 0 { progress = Double(y) / Double(bmp.h) }
            }
        }
        progress = 1
        try await transceive(C.endPage, [0x01])
        let deadline = Date().addingTimeInterval(standard ? 25 : 15)
        while Date() < deadline {
            do {
                let st = try await transceive(C.status, [0x01], timeout: 1.5)
                let page = st.data.count >= 2 ? Int(st.data[0]) << 8 | Int(st.data[1]) : 0
                // B1 standard : attendre aussi la fin du chauffage et de l'avance, sinon l'étiquette est coupée.
                let finished = !standard || st.data.count < 4 || (st.data[2] >= 100 && st.data[3] >= 100)
                if page >= q && finished { break }
            } catch let e as NiimbotError {
                if case .timeout = e { } else { throw e }
            }
            try await Task.sleep(nanoseconds: 150_000_000)
        }
        for _ in 0..<30 {
            let r = try await transceive(C.endPrint, [0x01])
            if let b = r.data.first, b != 0 { break }
            try await Task.sleep(nanoseconds: 100_000_000)
        }
    }
}

// MARK: - Délégués CoreBluetooth (file principale)
extension NiimbotPrinter: CBCentralManagerDelegate, CBPeripheralDelegate {
    nonisolated func centralManagerDidUpdateState(_ c: CBCentralManager) {
        Task { @MainActor in
            if c.state == .poweredOn { if wantScan { startScan() } }
            else if isConnected || state == .connecting { cleanup(); state = .idle; status = "Bluetooth indisponible" }
        }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral, advertisementData: [String: Any], rssi RSSI: NSNumber) {
        let name = p.name ?? (advertisementData[CBAdvertisementDataLocalNameKey] as? String) ?? ""
        let id = p.identifier, rssi = RSSI.intValue
        Task { @MainActor in
            guard !name.isEmpty, prefixes.contains(where: { name.uppercased().hasPrefix($0) }) else { return }
            peripherals[id] = p
            if let i = found.firstIndex(where: { $0.id == id }) { found[i].rssi = rssi } else { found.append(NiimbotFound(id: id, name: name, rssi: rssi)) }
            found.sort { $0.rssi > $1.rssi }
        }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        Task { @MainActor in status = "Lecture des services…"; p.discoverServices(nil) }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        let msg = error?.localizedDescription ?? "inconnue"
        Task { @MainActor in cleanup(); state = .idle; status = "Connexion échouée"; lastError = "Connexion impossible : \(msg)" }
    }

    nonisolated func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        Task { @MainActor in
            let was = state
            cleanup(); state = .idle
            status = was == .printing ? "Connexion perdue pendant l'impression" : "Imprimante déconnectée"
        }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        Task { @MainActor in
            let svcs = p.services ?? []
            pendingServices = svcs.count
            diagnostics = "Services : " + svcs.map { $0.uuid.uuidString }.joined(separator: ", ")
            if svcs.isEmpty { fail(NiimbotError.noChannel("Aucun service détecté.")); return }
            svcs.forEach { p.discoverCharacteristics(nil, for: $0) }
        }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor s: CBService, error: Error?) {
        Task { @MainActor in
            pendingServices -= 1
            if let u = (s.characteristics ?? []).first(where: { $0.properties.contains(.notify) && ($0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse)) }) {
                channels.append((s.uuid, u))
            }
            guard pendingServices <= 0, state == .connecting, !identifying else { return }
            if channels.isEmpty { fail(NiimbotError.noChannel(diagnostics)); return }
            identifying = true
            status = "Identification de l'imprimante…"
            await selectChannel(p)
        }
    }

    nonisolated func peripheral(_ p: CBPeripheral, didUpdateValueFor ch: CBCharacteristic, error: Error?) {
        guard let d = ch.value else { return }
        Task { @MainActor in parser.push(d).forEach { handle($0) } }
    }

    private func fail(_ e: Error) {
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        cleanup(); state = .idle; status = "Connexion échouée"; lastError = e.localizedDescription
    }
}
