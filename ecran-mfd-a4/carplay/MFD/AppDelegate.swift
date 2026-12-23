import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication,
                     didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        // Au plus tôt : l'app peut être lancée sans écran (raccourci « Afficher MFD sur CarPlay », bouton lecture de la voiture).
        _ = OBDManager.shared
        Ecoute.shared.preparer()
        if #available(iOS 18.0, *) { CarteEnDirect.shared.surveiller() }
        return true
    }

    /// App fermée par l'utilisateur : aucune valeur ne doit rester figée sur l'écran de la voiture.
    func applicationWillTerminate(_ application: UIApplication) {
        Ecoute.shared.couper()
        if #available(iOS 18.0, *) { CarteEnDirect.shared.finir() }
        Thread.sleep(forTimeInterval: 0.3)      // le temps qu'iOS reçoive l'effacement
    }
}

/// Écran du téléphone : même tableau de bord, avec l'onglet Réglages pour connecter l'adaptateur OBD.
final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let ws = scene as? UIWindowScene else { return }
        let w = UIWindow(windowScene: ws)
        w.rootViewController = DashboardViewController(carPlay: false)
        w.makeKeyAndVisible()
        window = w
        UIApplication.shared.isIdleTimerDisabled = true   // l'écran du téléphone ne se met pas en veille
    }
}
