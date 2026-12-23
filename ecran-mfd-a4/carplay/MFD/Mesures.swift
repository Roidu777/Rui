import Foundation

/// Valeurs du moment pour la carte en direct et « À l'écoute » : elles viennent directement de l'adaptateur,
/// car iOS endort la page dès que l'iPhone est verrouillé.
enum Mesures {
    /// Seuils orange et rouge réglés dans la page (voir DashboardViewController), gardés pour les lancements sans écran.
    static var seuils = UserDefaults.standard.dictionary(forKey: "seuils") as? [String: [Double]]
        ?? ["water": [110, 118], "oil": [125, 135], "iat": [60, 70]] {
        didSet { UserDefaults.standard.set(seuils, forKey: "seuils") }
    }
    private static let froid: [String: Double] = ["water": 70, "oil": 70]

    static func lire() -> Valeurs {
        let obd = OBDManager.shared
        var e = Valeurs()
        switch obd.state {
        case .live: break
        case .wait: e.etat = "CONTACT ?"
        case .lost: e.etat = "LIAISON PERDUE"
        case .connecting: e.etat = "CONNEXION…"
        case .idle: e.etat = "PAS CONNECTÉ"
        }
        guard e.etat == nil else { return e }
        let v = obd.snapshot()
        func rond(_ k: String, _ n: Double) -> Double? { (v[k] as? Double).map { ($0 * n).rounded() / n } }
        func temp(_ k: String) -> (Int?, Int) {
            guard let x = v[k] as? Double else { return (nil, 0) }
            let s = seuils[k] ?? []
            let n = s.count == 2 && x >= s[1] ? 2 : s.count == 2 && x >= s[0] ? 1 : x < froid[k] ?? -99 ? -1 : 0
            return (Int(x.rounded()), n)
        }
        (e.huile, e.niveauHuile) = temp("oil")
        (e.eau, e.niveauEau) = temp("water")
        (e.air, e.niveauAir) = temp("iat")
        e.charge = rond("load", 1).map { Int($0) }
        e.boost = rond("boost", 100)
        e.pic = obd.pic.map { ($0 * 100).rounded() / 100 }
        e.volt = rond("volt", 10)
        return e
    }
}
