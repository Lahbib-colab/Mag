import XCTest
final class DeleteTests: XCTestCase {
    private func run(old: Bool) {
        continueAfterFailure = true
        let app = XCUIApplication()
        app.launchEnvironment = ["CAP_TAB": "2", "CAP_SAMPLE": "1", "CAP_OLD": old ? "1" : "0"]
        app.launch()
        func confirm(_ code: String) {
            Thread.sleep(forTimeInterval: 1.2)
            let b = app.buttons.matching(NSPredicate(format: "label == 'Supprimer'")).allElementsBoundByIndex.filter { $0.isHittable }
            print("@@UI", old ? "ANCIEN" : "NOUVEAU", code, "boutons", b.count)
            b.last?.tap()
            Thread.sleep(forTimeInterval: 3)
            print("@@UI", old ? "ANCIEN" : "NOUVEAU", code, "etat", app.state.rawValue, "encore la", app.state == .runningForeground ? app.staticTexts[code].exists : false)
        }
        func full(_ code: String) {      // balayage complet
            let c = app.staticTexts[code]; guard c.waitForExistence(timeout: 20) else { print("@@UI absent", code); return }
            let y = c.frame.midY, o = app.coordinate(withNormalizedOffset: .zero), w = app.frame.width
            o.withOffset(CGVector(dx: w * 0.92, dy: y)).press(forDuration: 0.05, thenDragTo: o.withOffset(CGVector(dx: 8, dy: y)))
            confirm(code)
        }
        full("JT-1202"); if app.state != .runningForeground { XCTFail("plantage 1"); return }
        // bouton de balayage
        let c = app.staticTexts["VM6-20"]; if c.waitForExistence(timeout: 5) { c.swipeLeft(velocity: .slow); Thread.sleep(forTimeInterval: 1); let s = app.buttons["Supprimer"].firstMatch; if s.exists { s.tap() }; confirm("VM6-20") }
        if app.state != .runningForeground { XCTFail("plantage 2"); return }
        // depuis la fiche
        let e = app.staticTexts["EV-24"]; if e.waitForExistence(timeout: 5) { e.swipeLeft(velocity: .slow); Thread.sleep(forTimeInterval: 1); let m = app.buttons["Modifier"].firstMatch; if m.exists { m.tap() }; Thread.sleep(forTimeInterval: 1.5); app.swipeUp(); Thread.sleep(forTimeInterval: 1)
            let d = app.buttons["Supprimer la pièce"].firstMatch; print("@@UI fiche", d.exists); if d.exists { d.tap() }; confirm("EV-24") }
        XCTAssertEqual(app.state, .runningForeground, "plantage 3")
        if !old { for k in ["JT-1202", "VM6-20", "EV-24"] { XCTAssertFalse(app.staticTexts[k].exists, k) }; XCTAssertTrue(app.staticTexts["CP-500"].exists) }
    }
    func testAncien() { run(old: true) }
    func testNouveau() { run(old: false) }
}
