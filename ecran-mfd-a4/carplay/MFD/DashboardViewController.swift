import CoreBluetooth
import UIKit
import WebKit

/// Affiche index.html dans une WKWebView, sur le téléphone ou sur l'écran CarPlay de l'Audi,
/// et lui transmet les données OBD 10 fois par seconde (ou l'état de la liaison : connexion, contact coupé, perdue).
final class DashboardViewController: UIViewController, WKNavigationDelegate, WKScriptMessageHandler {
    private let carPlay: Bool
    private var web: WKWebView!
    private var timer: Timer?
    private var lastState = ""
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
        config.mediaTypesRequiringUserActionForPlayback = []      // bip des alertes sans avoir touché l'écran (CarPlay)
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
            OBDManager.shared.onScan = { [weak self] on, why in
                self?.js("MFD.scan(\(on)\(why.map { "," + Self.json($0) } ?? ""))")
            }
            OBDManager.shared.onDevicesFound = { [weak self] list, sure in self?.chooseDevice(list, sure) }
            Ecoute.shared.changerVue = { [weak self] d in self?.js("MFD.carView(\(d))") }
            Ecoute.shared.surEtat = { [weak self] on in self?.js("MFD.carPlaying(\(on))") }
        }

        timer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in self?.push() }
    }

    deinit { timer?.invalidate() }

    func webView(_ w: WKWebView, didFinish navigation: WKNavigation!) {
        loaded = true
        lastState = ""
        if carPlay { js("MFD.carplay()") }
        #if DEBUG
        // Essais dans le simulateur : programme à lancer une fois la page chargée.
        if !carPlay, let t = ProcessInfo.processInfo.environment["MFD_JS"] { js(t) }
        #endif
        push()
    }

    /// Commandes envoyées par la page (boutons de l'onglet Réglages).
    func userContentController(_ c: WKUserContentController, didReceive m: WKScriptMessage) {
        switch m.body as? String {
        case "connect": OBDManager.shared.startScan()
        case "connectWifi": OBDManager.shared.connectWiFi()
        case "disconnect": OBDManager.shared.disconnect(forget: true)
        case "ecoute:stop": Ecoute.shared.arreter()
        case let t? where t.hasPrefix("ecoute:"):              // image et textes à publier dans « À l'écoute »
            guard let o = try? JSONSerialization.jsonObject(with: Data(t.dropFirst(7).utf8)) as? [String: String] else { return }
            Ecoute.shared.montrer(titre: o["t"] ?? "", artiste: o["a"] ?? "", album: o["b"] ?? "",
                                  image: o["img"].flatMap { Data(base64Encoded: $0) }.flatMap { UIImage(data: $0) })
        case "jouer": Ecoute.shared.jouer()
        case let t? where t.hasPrefix("seuils:"):              // seuils d'alerte réglés dans la page, pour la carte en direct
            if #available(iOS 18.0, *), let s = try? JSONSerialization.jsonObject(with: Data(t.dropFirst(7).utf8)) as? [String: [Double]] {
                CarteEnDirect.shared.seuils = s
            }
        default: break
        }
    }

    func js(_ code: String) {
        guard loaded else { return }
        web.evaluateJavaScript(code, completionHandler: nil)
    }

    private func push() {
        let obd = OBDManager.shared
        if obd.state == .live {
            if let d = try? JSONSerialization.data(withJSONObject: obd.snapshot()), let s = String(data: d, encoding: .utf8) {
                js("MFD.set(\(s))")
            }
            lastState = "live"
            return
        }
        // Pas de données : la page affiche « -- » et l'état (CONNEXION…, CONTACT ? avec la tension, LIAISON PERDUE, démo).
        let volt = obd.values["volt"].map { String(format: "%.2f", $0) } ?? "null"
        let st = "MFD.state('\(obd.state.rawValue)',\(volt))"
        if st != lastState { lastState = st; js(st) }
    }

    private func chooseDevice(_ list: [CBPeripheral], _ sure: Bool) {
        guard !list.isEmpty else { return }
        let a = UIAlertController(title: sure ? "Adaptateur OBD" : "Aucun adaptateur OBD reconnu",
                                  message: sure ? "Choisissez votre ELM327 Bluetooth"
                                    : "Est-il dans cette liste, sous un autre nom ? Sinon : contact mis, adaptateur bien enfoncé, autre app OBD fermée, puis réessayez.",
                                  preferredStyle: .actionSheet)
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
