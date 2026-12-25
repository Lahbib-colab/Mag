import Foundation
import Network

// Petit serveur HTTP local, sans dépendance à l'interface : testé à part dans GitHub Actions (tools/link-test).
struct LinkRequest {
    var method = "", path = ""
    var headers: [String: String] = [:]      // noms en minuscules
    var body = Data()
}

struct LinkResponse {
    var status = 200
    var type = "application/json; charset=utf-8"
    var body = Data()

    static func json(_ o: [String: Any], status: Int = 200) -> LinkResponse {
        LinkResponse(status: status, body: (try? JSONSerialization.data(withJSONObject: o)) ?? Data())
    }
}

final class LinkHTTP {
    static let maxBody = 30_000_000
    private var listener: NWListener?
    private let queue: DispatchQueue
    private let handler: (LinkRequest) -> LinkResponse

    init(queue: DispatchQueue = .main, handler: @escaping (LinkRequest) -> LinkResponse) {
        self.queue = queue; self.handler = handler
    }

    /// Essaie les ports dans l'ordre ; `done` reçoit le port ouvert, ou nil si aucun n'est libre.
    func start(ports: [UInt16], done: @escaping (UInt16?) -> Void) {
        stop()
        guard let first = ports.first, let port = NWEndpoint.Port(rawValue: first) else { done(nil); return }
        let rest = Array(ports.dropFirst())
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        guard let l = try? NWListener(using: params, on: port) else { start(ports: rest, done: done); return }
        listener = l
        var answered = false
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        l.stateUpdateHandler = { [weak self] st in
            guard let self = self, !answered else { return }
            switch st {
            case .ready: answered = true; done(first)
            case .failed: answered = true; self.start(ports: rest, done: done)
            default: break
            }
        }
        l.start(queue: queue)
    }

    func stop() { listener?.cancel(); listener = nil }

    /// Réseau local uniquement : tout ce qui vient d'une adresse publique est refusé.
    static func isLocal(_ e: NWEndpoint) -> Bool {
        guard case let .hostPort(host, _) = e else { return false }
        func v4(_ a: IPv4Address) -> Bool {
            let b = [UInt8](a.rawValue)
            return b[0] == 10 || b[0] == 127 || (b[0] == 192 && b[1] == 168) || (b[0] == 172 && (16...31).contains(b[1])) || (b[0] == 169 && b[1] == 254)
        }
        switch host {
        case .ipv4(let a): return v4(a)
        case .ipv6(let a):
            if let m = a.asIPv4 { return v4(m) }
            let b = [UInt8](a.rawValue)
            return a.isLoopback || a.isLinkLocal || (b[0] & 0xFE) == 0xFC
        default: return false
        }
    }

    private func accept(_ c: NWConnection) {
        guard LinkHTTP.isLocal(c.endpoint) else { c.cancel(); return }
        c.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 30) { c.cancel() }
        receive(c, Data())
    }

    private func receive(_ c: NWConnection, _ buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] data, _, end, err in
            guard let self = self else { c.cancel(); return }
            var buf = buffer
            if let d = data { buf.append(d) }
            switch LinkHTTP.parse(buf) {
            case .done(let r): self.send(self.handler(r), on: c)
            case .bad(let code): self.send(.json(["error": "Requête refusée."], status: code), on: c)
            case .more: if end || err != nil { c.cancel() } else { self.receive(c, buf) }
            }
        }
    }

    enum Parsed { case more, bad(Int), done(LinkRequest) }

    static func parse(_ d: Data) -> Parsed {
        guard let sep = d.range(of: Data("\r\n\r\n".utf8)) else { return d.count > 65_536 ? .bad(431) : .more }
        guard let head = String(data: d.subdata(in: d.startIndex..<sep.lowerBound), encoding: .utf8) else { return .bad(400) }
        var lines = head.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ")
        guard first.count == 3 else { return .bad(400) }
        var r = LinkRequest()
        r.method = String(first[0])
        r.path = String(first[1].split(separator: "?", omittingEmptySubsequences: false)[0])
        for l in lines { if let i = l.firstIndex(of: ":") { r.headers[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces) } }
        let n = Int(r.headers["content-length"] ?? "0") ?? -1
        if n < 0 || r.headers["transfer-encoding"] != nil { return .bad(400) }
        if n > maxBody { return .bad(413) }
        guard d.endIndex - sep.upperBound >= n else { return .more }
        r.body = d.subdata(in: sep.upperBound..<(sep.upperBound + n))
        return .done(r)
    }

    private func send(_ r: LinkResponse, on c: NWConnection) {
        let names = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 404: "Not Found", 409: "Conflict", 413: "Payload Too Large", 431: "Header Too Large"]
        let h = "HTTP/1.1 \(r.status) \(names[r.status] ?? "Status")\r\nContent-Type: \(r.type)\r\nContent-Length: \(r.body.count)\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff\r\nX-Frame-Options: DENY\r\nConnection: close\r\n\r\n"
        c.send(content: Data(h.utf8) + r.body, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { _ in c.cancel() })
    }

    /// Adresses IPv4 de l'iPhone sur le Wi-Fi et le partage de connexion (USB compris).
    static func addresses() -> [(name: String, ip: String)] {
        var out: [(String, String)] = []
        var p: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&p) == 0 else { return [] }
        defer { freeifaddrs(p) }
        var cur = p
        while let i = cur {
            defer { cur = i.pointee.ifa_next }
            guard let sa = i.pointee.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET) else { continue }
            let name = String(cString: i.pointee.ifa_name)
            guard name.hasPrefix("en") || name.hasPrefix("bridge") else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let ip = String(cString: host)
            if !ip.hasPrefix("169.254.") { out.append((name, ip)) }
        }
        return out
    }
}
