import ActivityKit
import AppIntents
import UIKit

/// Carte en direct : écran verrouillé de l'iPhone et, à partir d'iOS 26, tableau de bord CarPlay.
/// Elle n'a besoin d'aucune autorisation d'Apple, contrairement à l'affichage en plein écran (CarPlaySceneDelegate).
/// iOS choisit lui-même quand la redessiner (toutes les quelques secondes) : idéal pour les températures, pas pour le boost.
@available(iOS 18.0, *)
final class CarteEnDirect {
    static let shared = CarteEnDirect()
    /// Seuils orange et rouge réglés dans la page (voir DashboardViewController).
    var seuils: [String: [Double]] = ["water": [110, 118], "oil": [125, 135], "iat": [60, 70]]
    private static let froid: [String: Double] = ["water": 70, "oil": 70]
    private typealias Etat = MFDAttributes.ContentState

    private var carte: Activity<MFDAttributes>?
    private var minuteur: Timer?
    private var dernier: Etat?
    private var envoi = Date.distantPast
    private var direct = Date()               // dernier moment où des valeurs arrivaient
    private var refusee = false               // l'utilisateur l'a balayée : on n'insiste pas avant la prochaine connexion
    private var pic: Double?

    /// À appeler au lancement de l'app.
    func surveiller() {
        guard minuteur == nil else { return }
        for a in Activity<MFDAttributes>.activities { fermer(a) }       // restée affichée après un arrêt de l'app
        minuteur = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.tour() }
    }

    /// Demandée par l'app Raccourcis, par exemple quand l'iPhone se connecte à CarPlay : possible sans ouvrir l'app.
    func demander() {
        surveiller()
        refusee = false; direct = Date()
        if carte == nil { ouvrir(etat()) }
    }

    private func tour() {
        let obd = OBDManager.shared
        if obd.state == .live { direct = Date() } else if obd.state != .wait { pic = nil }
        if obd.state == .live, let b = obd.snapshot()["boost"] as? Double { pic = max(pic ?? b, b) }
        if let c = carte {
            if c.activityState == .dismissed || c.activityState == .ended { carte = nil; refusee = true; return }
            // Plus rien à montrer : adaptateur oublié, ou voiture arrêtée depuis 10 minutes.
            if (obd.state == .idle && Date().timeIntervalSince(direct) > 60) || Date().timeIntervalSince(direct) > 600 { fermer(c); carte = nil; return }
            let e = etat(), age = Date().timeIntervalSince(envoi)
            guard e != dernier || age > 10 else { return }
            dernier = e; envoi = Date()
            Task { await c.update(contenu(e)) }
        } else if obd.state == .live {
            // iOS n'accepte une nouvelle carte que si l'app est ouverte (ou par un raccourci, voir demander()).
            if !refusee, UIApplication.shared.applicationState == .active { ouvrir(etat()) }
        } else { refusee = false }
    }

    private func ouvrir(_ e: Etat) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        dernier = e; envoi = Date()
        do { carte = try Activity.request(attributes: MFDAttributes(), content: contenu(e)) }
        catch { refusee = true; OBDManager.shared.onLog?("Carte en direct refusée : \(error.localizedDescription)") }
    }

    private func fermer(_ a: Activity<MFDAttributes>) { Task { await a.end(nil, dismissalPolicy: .immediate) } }

    /// Sans nouvelles pendant 30 s (app arrêtée), la carte le dit au lieu de garder d'anciennes valeurs.
    private func contenu(_ e: Etat) -> ActivityContent<Etat> { ActivityContent(state: e, staleDate: Date().addingTimeInterval(30)) }

    private func etat() -> Etat {
        let obd = OBDManager.shared
        var e = Etat()
        switch obd.state {
        case .live: break
        case .wait: e.etat = "CONTACT ?"
        case .lost: e.etat = "LIAISON PERDUE"
        default: e.etat = "CONNEXION…"
        }
        guard e.etat == nil else { return e }
        let v = obd.snapshot()
        func temp(_ k: String) -> (Int?, Int) {
            guard let x = v[k] as? Double else { return (nil, 0) }
            let s = seuils[k] ?? []
            let n = s.count == 2 && x >= s[1] ? 2 : s.count == 2 && x >= s[0] ? 1 : x < Self.froid[k] ?? -99 ? -1 : 0
            return (Int(x.rounded()), n)
        }
        (e.huile, e.niveauHuile) = temp("oil")
        (e.eau, e.niveauEau) = temp("water")
        (e.air, e.niveauAir) = temp("iat")
        e.boost = (v["boost"] as? Double).map { ($0 * 100).rounded() / 100 }
        e.pic = pic.map { ($0 * 100).rounded() / 100 }
        return e
    }
}

/// Action de l'app Raccourcis : à lancer tout seul à la connexion CarPlay (Automatisation → CarPlay → Est connecté).
@available(iOS 18.0, *)
struct AfficherMFD: LiveActivityIntent {
    static let title: LocalizedStringResource = "Afficher MFD sur CarPlay"
    static let description = IntentDescription("Affiche les températures et le boost sur le tableau de bord CarPlay.")
    @MainActor func perform() async throws -> some IntentResult {
        CarteEnDirect.shared.demander()
        return .result()
    }
}

@available(iOS 18.0, *)
struct RaccourcisMFD: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AfficherMFD(), phrases: ["Affiche \(.applicationName) sur CarPlay"],
                    shortTitle: "Afficher sur CarPlay", systemImageName: "gauge.with.needle")
    }
}
