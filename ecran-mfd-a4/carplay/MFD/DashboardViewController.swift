import CoreBluetooth
import UIKit
import WebKit

/// Affiche index.html dans une WKWebView, sur le téléphone ou sur l'écran CarPlay de l'Audi,
/// et lui transmet les données OBD 10 fois par seconde.
final class DashboardViewController: UIViewController, WKNavigationDelegate, WKScriptMessageHandler {
    private let carPlay: Bool
    private var web: WKWebView!
    private var timer: Timer?
    private var wasLive = false
    private var loaded = false

    init(carPlay: Bool) {
        self.carPlay = carPlay
        super.init(nibName: nil, bundle: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        let config = WKWebViewConfiguration()
        config.userContentController.add(WeakHandler(self), name: "mfd")
        web = WKWebView(frame: .zero, configuration: config)
        web.isOpaque = false
        web.backgroundColor = .black
        web.scrollView.isScrollEnabled = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.navigationDelegate = self
        web.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(web)

        // Sur CarPlay, on évite la zone recouverte par la barre de boutons du haut.
        let g = view.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            web.leadingAnchor.constraint(equalTo: g.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: g.trailingAnchor),
            web.topAnchor.constraint(equalTo: g.topAnchor),
            web.bottomAnchor.constraint(equalTo: g.bottomAnchor),
        ])

        if let url = Bundle.main.url(forResource: "index", withExtension: "html") {
            web.loadFileURL(url, allowingReadAccessTo: url.deletingLastPathComponent())
        }

        if !carPlay {
            OBDManager.shared.onLog = { [weak self] m in self?.js("MFD.log(\(Self.json(m)))") }
            OBDManager.shared.onDevicesFound = { [weak self] list in self?.chooseDevice(list) }
        }

        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.push() }
    }

    deinit { timer?.invalidate() }

    func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        if carPlay { js("MFD.carplay()") }
    }

    /// Commandes envoyées par la page (boutons de l'onglet Réglages).
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        switch m.body as? String {
        case "connect": OBDManager.shared.startScan()
        case "connectWifi": OBDManager.shared.connectWiFi()
        case "disconnect": OBDManager.shared.disconnect(forget: true)
        default: break
        }
    }

    func js(_ code: String) {
        guard loaded else { return }
        web.evaluateJavaScript(code, completionHandler: nil)
    }

    private func push() {
        let obd = OBDManager.shared
        if obd.isLive, !obd.values.isEmpty,
           let d = try? JSONSerialization.data(withJSONObject: obd.values),
           let s = String(data: d, encoding: .utf8) {
            js("MFD.set(\(s))")
        }
        if wasLive && !obd.isLive { js("MFD.source(false)") }
        wasLive = obd.isLive
    }

    private func chooseDevice(_ list: [CBPeripheral]) {
        guard !list.isEmpty else { return }
        let a = UIAlertController(title: "Adaptateur OBD", message: "Choisissez votre ELM327 Bluetooth", preferredStyle: .actionSheet)
        for p in list {
            a.addAction(UIAlertAction(title: p.name ?? "Sans nom", style: .default) { _ in OBDManager.shared.connect(p) })
        }
        a.addAction(UIAlertAction(title: "Annuler", style: .cancel))
        a.popoverPresentationController?.sourceView = view
        a.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY, width: 1, height: 1)
        present(a, animated: true)
    }

    private static func json(_ s: String) -> String {
        guard let d = try? JSONSerialization.data(withJSONObject: [s]), let r = String(data: d, encoding: .utf8) else { return "''" }
        return String(r.dropFirst().dropLast())   // ["texte"] → "texte"
    }
}

/// Évite que WKUserContentController retienne le contrôleur (fuite mémoire).
private final class WeakHandler: NSObject, WKScriptMessageHandler {
    weak var target: WKScriptMessageHandler?
    init(_ t: WKScriptMessageHandler) { target = t }
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        target?.userContentController(c, didReceive: m)
    }
}
