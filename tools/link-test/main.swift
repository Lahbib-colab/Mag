import Foundation
var state = Data("{\"v\":0}".utf8)
let s = LinkHTTP { r in
    if r.path == "/" { return LinkResponse(type: "text/html; charset=utf-8", body: Data("<p>é</p>".utf8)) }
    guard r.headers["x-metifab-code"] == "123456" else { return .json(["error": "code"], status: 401) }
    if r.method == "POST" { state = r.body; return .json(["n": r.body.count]) }
    return LinkResponse(body: state)
}
s.start(ports: [8080, 8081]) { p in print("PORT", p ?? 0); fflush(stdout) }
print("ADDR", LinkHTTP.addresses())
dispatchMain()
