import ActivityKit
import SwiftUI
import WidgetKit

/// Carte en direct du MFD (contenu : Commun/Valeurs.swift, mises à jour : MFD/CarteEnDirect.swift).
/// iOS la place tout seul sur l'écran verrouillé et, à partir d'iOS 26, sur le tableau de bord CarPlay.
@main
struct CarteBundle: WidgetBundle {
    var body: some Widget { Carte() }
}

private typealias Etat = MFDAttributes.ContentState
private let vert = Color(red: 0.24, green: 1, blue: 0.6), gris = Color(red: 0.34, green: 0.73, blue: 0.54)
private let ambre = Color(red: 1, green: 0.7, blue: 0), rouge = Color(red: 1, green: 0.23, blue: 0.23), bleu = Color(red: 0.42, green: 0.72, blue: 1)
private let fond = Color(red: 0.01, green: 0.024, blue: 0.016)
private func couleur(_ n: Int) -> Color { n == 2 ? rouge : n == 1 ? ambre : n == -1 ? bleu : vert }
private func deg(_ v: Int?) -> String { v.map { "\($0)°" } ?? "--" }
private func bar(_ v: Double?) -> String { v.map { String(format: "%.1f", locale: Locale(identifier: "en_US"), $0) } ?? "-.-" }

private struct Valeur: View {
    let nom: String, valeur: String, teinte: Color, taille: CGFloat
    var body: some View {
        VStack(spacing: 0) {
            Text(nom).font(.system(size: taille * 0.4, weight: .semibold, design: .monospaced)).foregroundStyle(gris)
            Text(valeur).font(.system(size: taille, weight: .bold, design: .monospaced)).foregroundStyle(teinte)
        }
        .lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: .infinity)
    }
}

private struct Vue: View {
    @Environment(\.activityFamily) private var famille
    let e: Etat, muette: Bool
    var body: some View {
        let petit = famille == .small                 // CarPlay (et Apple Watch)
        let t: CGFloat = petit ? 30 : 38
        Group {
            if let m = muette ? "OUVRIR MFD" : e.etat {
                Text(m).font(.system(size: petit ? 22 : 26, weight: .bold, design: .monospaced)).foregroundStyle(ambre)
                    .lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: .infinity)
            } else {
                HStack(spacing: petit ? 2 : 6) {
                    Valeur(nom: "HUILE", valeur: deg(e.huile), teinte: couleur(e.niveauHuile), taille: t)
                    Valeur(nom: "EAU", valeur: deg(e.eau), teinte: couleur(e.niveauEau), taille: t)
                    Valeur(nom: "BOOST", valeur: bar(e.boost), teinte: vert, taille: t)
                    if !petit { Valeur(nom: "PIC", valeur: bar(e.pic), teinte: ambre, taille: t) }
                }
            }
        }
        .padding(petit ? 6 : 14).frame(maxWidth: .infinity, maxHeight: petit ? .infinity : nil)
    }
}

struct Carte: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: MFDAttributes.self) { c in
            Vue(e: c.state, muette: c.isStale).activityBackgroundTint(fond).activitySystemActionForegroundColor(vert)
        } dynamicIsland: { c in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) { Vue(e: c.state, muette: c.isStale) }
            } compactLeading: {                       // sans nouvelles de l'app : « -- », jamais d'anciennes valeurs
                Text(deg(c.isStale ? nil : c.state.huile)).foregroundStyle(couleur(c.state.niveauHuile)).monospacedDigit()
            } compactTrailing: {
                Text(bar(c.isStale ? nil : c.state.boost)).foregroundStyle(vert).monospacedDigit()
            } minimal: {
                Text(deg(c.isStale ? nil : c.state.huile)).foregroundStyle(couleur(c.state.niveauHuile)).monospacedDigit()
            }
        }
        .supplementalActivityFamilies([.small])
    }
}
