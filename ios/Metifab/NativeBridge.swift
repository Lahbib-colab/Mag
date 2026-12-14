import UIKit
import WebKit
import CoreLocation
import UserNotifications
import AVFoundation

/// Pont JavaScript ⇄ Swift. Côté web : `window.webkit.messageHandlers.native.postMessage({action, payload})`
/// renvoie une Promise. Actions : notify.replaceAll, gps.get, scan.start.
final class NativeBridge: NSObject, WKScriptMessageHandlerWithReply, CLLocationManagerDelegate, UNUserNotificationCenterDelegate {

    private let location = CLLocationManager()
    private var locationReply: ((Any?, String?) -> Void)?
    private var locationTimer: Timer?

    override init() {
        super.init()
        location.delegate = self
        location.desiredAccuracy = kCLLocationAccuracyBest
        UNUserNotificationCenter.current().delegate = self
    }

    // MARK: Dispatch
    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        guard let body = message.body as? [String: Any], let action = body["action"] as? String else {
            replyHandler(nil, "requête invalide"); return
        }
        let payload = body["payload"] as? [String: Any] ?? [:]
        switch action {
        case "notify.replaceAll": replaceNotifications(payload, reply: replyHandler)
        case "gps.get":           getPosition(reply: replyHandler)
        case "scan.start":        startScan(reply: replyHandler)
        default:                  replyHandler(nil, "action inconnue : \(action)")
        }
    }

    // MARK: Notifications
    private func replaceNotifications(_ payload: [String: Any], reply: @escaping (Any?, String?) -> Void) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
            guard granted else { DispatchQueue.main.async { reply(["scheduled": 0, "granted": false], nil) }; return }
            center.removeAllPendingNotificationRequests()
            let items = (payload["items"] as? [[String: Any]]) ?? []
            var count = 0
            for it in items.prefix(60) {
                guard let id = it["id"] as? String,
                      let at = (it["at"] as? NSNumber)?.doubleValue else { continue }
                let date = Date(timeIntervalSince1970: at)
                if date <= Date() { continue }
                let c = UNMutableNotificationContent()
                c.title = (it["title"] as? String) ?? "Metifab"
                c.body = (it["body"] as? String) ?? ""
                c.sound = .default
                let comps = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                center.add(UNNotificationRequest(identifier: id, content: c, trigger: trigger))
                count += 1
            }
            DispatchQueue.main.async { reply(["scheduled": count, "granted": true], nil) }
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }

    // MARK: GPS
    private func finishLocation(_ value: Any?, _ error: String?) {
        locationTimer?.invalidate(); locationTimer = nil
        let r = locationReply; locationReply = nil
        r?(value, error)
    }

    private func getPosition(reply: @escaping (Any?, String?) -> Void) {
        if locationReply != nil { finishLocation(nil, "remplacé par une nouvelle demande") }
        locationReply = reply
        locationTimer = Timer.scheduledTimer(withTimeInterval: 12, repeats: false) { [weak self] _ in
            self?.finishLocation(nil, "délai dépassé")
        }
        switch location.authorizationStatus {
        case .notDetermined: location.requestWhenInUseAuthorization()
        case .denied, .restricted: finishLocation(nil, "localisation refusée (Réglages > Metifab)")
        default: location.requestLocation()
        }
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        guard locationReply != nil else { return }
        switch manager.authorizationStatus {
        case .authorizedWhenInUse, .authorizedAlways: manager.requestLocation()
        case .denied, .restricted: finishLocation(nil, "localisation refusée (Réglages > Metifab)")
        default: break
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        guard let l = locations.last else { return }
        finishLocation(["lat": l.coordinate.latitude, "lon": l.coordinate.longitude,
                        "accuracy": l.horizontalAccuracy, "timestamp": l.timestamp.timeIntervalSince1970 * 1000], nil)
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {
        finishLocation(nil, error.localizedDescription)
    }

    // MARK: Scan
    private func startScan(reply: @escaping (Any?, String?) -> Void) {
        AVCaptureDevice.requestAccess(for: .video) { granted in
            DispatchQueue.main.async {
                guard granted else { reply(nil, "caméra refusée (Réglages > Metifab)"); return }
                guard let top = Self.topViewController() else { reply(nil, "aucun écran disponible"); return }
                let vc = ScannerViewController()
                vc.modalPresentationStyle = .fullScreen
                vc.onResult = { code in reply(["code": code as Any? ?? NSNull()], nil) }
                top.present(vc, animated: true)
            }
        }
    }

    static func topViewController() -> UIViewController? {
        let root = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.rootViewController
        var top = root
        while let p = top?.presentedViewController { top = p }
        return top
    }
}

/// Scanner natif AVFoundation : QR + codes-barres 1D/2D courants.
final class ScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onResult: ((String?) -> Void)?
    private let session = AVCaptureSession()
    private var preview: AVCaptureVideoPreviewLayer?
    private var done = false

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        if let device = AVCaptureDevice.default(for: .video),
           let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
            session.addInput(input)
            let out = AVCaptureMetadataOutput()
            if session.canAddOutput(out) {
                session.addOutput(out)
                out.setMetadataObjectsDelegate(self, queue: .main)
                let wanted: [AVMetadataObject.ObjectType] = [.qr, .ean13, .ean8, .code128, .code39, .code93,
                                                             .upce, .pdf417, .dataMatrix, .aztec, .itf14, .interleaved2of5]
                out.metadataObjectTypes = wanted.filter { out.availableMetadataObjectTypes.contains($0) }
            }
            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.videoGravity = .resizeAspectFill
            view.layer.addSublayer(layer)
            preview = layer
        }

        let frame = UIView()
        frame.layer.borderColor = UIColor.white.withAlphaComponent(0.9).cgColor
        frame.layer.borderWidth = 2
        frame.layer.cornerRadius = 22
        frame.translatesAutoresizingMaskIntoConstraints = false
        frame.isUserInteractionEnabled = false
        view.addSubview(frame)

        let hint = UILabel()
        hint.text = "Visez le code"
        hint.textColor = .white
        hint.font = .systemFont(ofSize: 15, weight: .semibold)
        hint.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(hint)

        let close = UIButton(type: .system)
        close.setTitle("Fermer", for: .normal)
        close.setTitleColor(.white, for: .normal)
        close.titleLabel?.font = .systemFont(ofSize: 16, weight: .semibold)
        close.backgroundColor = UIColor.white.withAlphaComponent(0.18)
        close.layer.cornerRadius = 18
        close.contentEdgeInsets = UIEdgeInsets(top: 8, left: 18, bottom: 8, right: 18)
        close.translatesAutoresizingMaskIntoConstraints = false
        close.addTarget(self, action: #selector(cancel), for: .touchUpInside)
        view.addSubview(close)

        NSLayoutConstraint.activate([
            frame.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            frame.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            frame.widthAnchor.constraint(equalTo: view.widthAnchor, multiplier: 0.72),
            frame.heightAnchor.constraint(equalTo: frame.widthAnchor),
            hint.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            hint.topAnchor.constraint(equalTo: frame.bottomAnchor, constant: 22),
            close.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            close.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),
        ])
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        preview?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        DispatchQueue.global(qos: .userInitiated).async { [session] in session.startRunning() }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        session.stopRunning()
    }

    func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
                        from connection: AVCaptureConnection) {
        guard !done, let code = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
        done = true
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        dismiss(animated: true) { [onResult] in onResult?(code) }
    }

    @objc private func cancel() {
        guard !done else { return }
        done = true
        dismiss(animated: true) { [onResult] in onResult?(nil) }
    }
}
