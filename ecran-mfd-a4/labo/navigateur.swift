// Navigateur minimal (WKWebView sans son en arrière-plan), du même genre que Bluefy : la page s'affiche-t-elle aussi dans « À l'écoute » ?
import UIKit
import WebKit

final class Page: UIViewController {
    override func loadView() {
        let c = WKWebViewConfiguration(); c.allowsInlineMediaPlayback = true
        if Bundle.main.object(forInfoDictionaryKey: "MFDAuto") != nil { c.mediaTypesRequiringUserActionForPlayback = [] }     // essais : son lancé sans toucher
        let w = WKWebView(frame: .zero, configuration: c)
        w.load(URLRequest(url: URL(string: "http://localhost:8123/nav.html")!)); view = w
    }
}

@main final class Navigateur: UIResponder, UIApplicationDelegate {
    var window: UIWindow?
    func application(_ a: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        window = UIWindow(frame: UIScreen.main.bounds); window?.rootViewController = Page(); window?.makeKeyAndVisible(); return true
    }
}
