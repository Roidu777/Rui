#if os(iOS)
import ActivityKit
#endif
import SwiftUI

/// Valeurs montrées hors de la page : carte en direct et écran « À l'écoute » (remplies par MFD/Mesures.swift).
struct Valeurs: Codable, Hashable {
    var boost: Double?          // bar, au centième
    var pic: Double?            // boost maximal depuis la connexion
    var huile: Int?             // °C
    var charge: Int?            // % : montrée à la place de l'huile quand la voiture ne la donne pas
    var eau: Int?
    var air: Int?
    var volt: Double?
    var etat: String?           // à la place des valeurs : « CONTACT ? », « LIAISON PERDUE »… (nil : en direct)
    var niveauHuile = 0         // -1 froid, 0 normal, 1 seuil orange, 2 seuil rouge
    var niveauEau = 0
    var niveauAir = 0
}

/// Carte en direct (« activité en direct ») : écran verrouillé de l'iPhone et, à partir d'iOS 26, tableau de bord CarPlay.
/// Partagée entre l'app, qui la met à jour, et l'extension Carte, qui la dessine.
#if os(iOS)
@available(iOS 16.1, *)
struct MFDAttributes: ActivityAttributes {
    typealias ContentState = Valeurs
}
#endif

/// Couleurs du thème vert de la page.
enum Teinte {
    static let vert = Color(red: 0.24, green: 1, blue: 0.6), moyen = Color(red: 0.34, green: 0.73, blue: 0.54)
    static let sombre = Color(red: 0.10, green: 0.48, blue: 0.30), eteint = Color(red: 0.02, green: 0.15, blue: 0.10)
    static let ambre = Color(red: 1, green: 0.7, blue: 0), rouge = Color(red: 1, green: 0.23, blue: 0.23)
    static let bleu = Color(red: 0.42, green: 0.72, blue: 1), fond = Color(red: 0.01, green: 0.024, blue: 0.016)
    static func niveau(_ n: Int) -> Color { n == 2 ? rouge : n == 1 ? ambre : n == -1 ? bleu : vert }
}
