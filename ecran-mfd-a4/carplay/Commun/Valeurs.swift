import ActivityKit
import Foundation

/// Contenu de la carte en direct (« activité en direct ») : écran verrouillé de l'iPhone et, à partir d'iOS 26,
/// tableau de bord CarPlay. Partagé entre l'app, qui la met à jour, et l'extension Carte, qui la dessine.
@available(iOS 16.1, *)
struct MFDAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var boost: Double?          // bar, au centième
        var pic: Double?            // boost maximal depuis la connexion
        var huile: Int?             // °C
        var eau: Int?
        var air: Int?
        var etat: String?           // à la place des valeurs : « CONTACT ? », « LIAISON PERDUE »… (nil : en direct)
        var niveauHuile = 0         // -1 froid, 0 normal, 1 seuil orange, 2 seuil rouge
        var niveauEau = 0
        var niveauAir = 0
    }
}
