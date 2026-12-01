import CarPlay
import UIKit

/// Écran affiché sur le MMI de l'Audi quand l'iPhone est connecté en CarPlay.
/// L'app se déclare en catégorie "navigation" : c'est la seule catégorie CarPlay
/// qui permet de dessiner librement sur l'écran (ici, notre page index.html).
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private var interfaceController: CPInterfaceController?
    private var window: CPWindow?
    private var dashboard: DashboardViewController?

    func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                  didConnect interfaceController: CPInterfaceController,
                                  to window: CPWindow) {
        self.interfaceController = interfaceController
        self.window = window

        let dash = DashboardViewController(carPlay: true)
        dashboard = dash
        window.rootViewController = dash

        // Sur CarPlay, on ne peut pas toucher directement la page :
        // on la pilote avec les boutons de la barre du haut (écran tactile ou molette MMI).
        let page = CPBarButton(title: "Page") { [weak dash] _ in dash?.js("MFD.nextPage()") }
        let chrono = CPBarButton(title: "Chrono") { [weak dash] _ in dash?.js("MFD.chrono()") }
        let reset = CPBarButton(title: "RAZ") { [weak dash] _ in dash?.js("MFD.chronoReset()") }

        let map = CPMapTemplate()
        map.automaticallyHidesNavigationBar = false
        map.leadingNavigationBarButtons = [page]
        map.trailingNavigationBarButtons = [chrono, reset]
        interfaceController.setRootTemplate(map, animated: false, completion: nil)
    }

    func templateApplicationScene(_ scene: CPTemplateApplicationScene,
                                  didDisconnect interfaceController: CPInterfaceController,
                                  from window: CPWindow) {
        self.interfaceController = nil
        self.window = nil
        dashboard = nil
    }
}
