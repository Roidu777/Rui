import AVFoundation
import MediaPlayer
import SwiftUI

/// Écran « À l'écoute » de CarPlay (et écran verrouillé) : l'app joue un son muet et publie ses valeurs à la place du titre
/// et de la pochette. Aucune autorisation d'Apple n'est nécessaire. En contrepartie, l'iPhone ne joue plus de musique pendant ce temps.
/// L'app dessine l'image elle-même, avec les mêmes vues que la page (carDraw dans index.html) : iOS endort la page
/// dès que l'iPhone est verrouillé, mais laisse tourner une app qui joue un son.
final class Ecoute {
    static let shared = Ecoute()
    /// Prévient la page : son en marche ou en pause, vue affichée (0 boost, 1 températures, 2 tout).
    var surEtat: ((Bool, Int) -> Void)?
    var vue = UserDefaults.standard.integer(forKey: "ecouteVue") { didSet { UserDefaults.standard.set(vue, forKey: "ecouteVue"); publier() } }
    private static let cle = "ecoute"         // affichage voulu par l'utilisateur, retenu d'un lancement à l'autre
    private var joue: Bool { son?.isPlaying == true }
    private var son: AVAudioPlayer?
    private var minuteur: Timer?
    private var branches = false              // boutons de la voiture reliés à l'app
    private var aReprendre = true             // rien joué depuis l'ouverture de l'app, ou depuis qu'on a quitté la voiture : voir reprendre()
    private var direct = Date()               // dernier moment où la voiture répondait
    private var dernier: (Valeurs, Int, Bool)?

    // MARK: Son muet et boutons

    /// Au lancement : si l'affichage était en marche la dernière fois, le bouton lecture de la voiture suffit à le relancer.
    /// iOS ouvre alors l'app en arrière-plan, iPhone verrouillé dans la poche.
    func preparer() { if UserDefaults.standard.bool(forKey: Self.cle) { boutons(true) } }

    /// Appelé régulièrement quand la voiture répond : l'affichage reprend s'il était en marche au trajet précédent. Seulement app
    /// ouverte et iPhone relié à la voiture : ailleurs, ou en arrière-plan, il couperait la musique sans qu'on ait rien demandé.
    func reprendre() {
        guard aReprendre, UserDefaults.standard.bool(forKey: Self.cle), UIApplication.shared.applicationState == .active,
              Self.enVoiture(AVAudioSession.sharedInstance().currentRoute) else { return }
        jouer()
    }

    /// Pour la page qui vient de se charger.
    func annoncer() { if son != nil { surEtat?(joue, vue) } }

    @discardableResult func jouer() -> Bool {
        aReprendre = false; direct = Date()
        do {
            if son == nil { son = try AVAudioPlayer(data: Self.silence()); son?.numberOfLoops = -1 }
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { OBDManager.shared.onLog?("Écran de la voiture : \(error.localizedDescription)"); return false }
        guard son?.play() == true else { return false }
        UserDefaults.standard.set(true, forKey: Self.cle); boutons(true)
        if minuteur == nil { minuteur = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in self?.publier() } }
        dernier = nil; publier()
        return true
    }

    func pause() { son?.pause(); publier() }

    /// Arrêt demandé dans les réglages.
    func arreter() { UserDefaults.standard.removeObject(forKey: Self.cle); boutons(false); couper() }

    /// Efface l'écran de la voiture, par exemple quand l'app se ferme.
    func couper(rendre: Bool = true) {
        minuteur?.invalidate(); minuteur = nil; dernier = nil
        son?.stop(); son = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
        try? AVAudioSession.sharedInstance().setActive(false, options: rendre ? .notifyOthersOnDeactivation : [])
    }

    /// Voiture quittée, ou muette depuis 10 minutes : inutile de garder l'iPhone éveillé. L'affichage reprendra au trajet suivant.
    /// La musique interrompue n'est pas prévenue : elle repartirait sur le haut-parleur de l'iPhone.
    private func veille() { couper(rendre: false); aReprendre = true; surEtat?(false, vue) }

    private static func enVoiture(_ sortie: AVAudioSessionRouteDescription?) -> Bool { sortie?.outputs.contains { $0.portType == .carAudio } ?? false }

    /// Boutons de l'écran de la voiture et du volant : lecture, pause, suivant et précédent (changent de vue).
    /// Rendus à la musique dès que l'affichage est arrêté.
    private func boutons(_ actifs: Bool) {
        guard actifs != branches else { return }
        branches = actifs
        let c = MPRemoteCommandCenter.shared()
        let faire: [(MPRemoteCommand, (Ecoute) -> Bool)] = [
            (c.playCommand, { $0.jouer() }),
            (c.pauseCommand, { $0.pause(); return true }),
            (c.togglePlayPauseCommand, { if $0.joue { $0.pause(); return true }; return $0.jouer() }),
            (c.nextTrackCommand, { $0.vue = ($0.vue + 1) % 3; return true }),
            (c.previousTrackCommand, { $0.vue = ($0.vue + 2) % 3; return true }),
        ]
        for (bouton, action) in faire {
            bouton.removeTarget(nil)
            if actifs { bouton.addTarget { [weak self] _ in self.map(action) == true ? .success : .commandFailed } }
        }
    }

    private init() {
        // Appel téléphonique, ou autre app qui joue de la musique : en pause, puis reprise si iOS le propose.
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, self.son != nil, let t = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
            let o = AVAudioSession.InterruptionOptions(rawValue: n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0)
            if t == AVAudioSession.InterruptionType.ended.rawValue, o.contains(.shouldResume) { self.jouer() }
        }
        // Contact coupé, câble débranché : l'écran de la voiture n'est plus là.
        NotificationCenter.default.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, self.son != nil, n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue,
                  Self.enVoiture(n.userInfo?[AVAudioSessionRouteChangePreviousRouteKey] as? AVAudioSessionRouteDescription),
                  !Self.enVoiture(AVAudioSession.sharedInstance().currentRoute) else { return }
            self.veille()
        }
    }

    /// Une minute de silence (WAV mono, 8 bits, 8 kHz), jouée en boucle.
    private static func silence() -> Data {
        let n = 8000 * 60
        var d = Data("RIFF".utf8)
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        u32(36 + n); d.append(contentsOf: "WAVEfmt ".utf8); u32(16); u16(1); u16(1); u32(8000); u32(8000); u16(1); u16(8)
        d.append(contentsOf: "data".utf8); u32(n); d.append(Data(repeating: 128, count: n))
        return d
    }

    // MARK: Titre et image

    private func publier() {
        guard son != nil else { return }
        if OBDManager.shared.state == .live { direct = Date() } else if Date().timeIntervalSince(direct) > 600 { veille(); return }
        let v = Mesures.lire(), avant = dernier
        if let a = avant, a == (v, vue, joue) { return }
        dernier = (v, vue, joue)
        if avant?.1 != vue || avant?.2 != joue { surEtat?(joue, vue) }        // bouton de la voiture, appel, iPhone débranché…
        let l = Self.lignes(v, vue), img = Self.image(v, vue)
        MPNowPlayingInfoCenter.default().nowPlayingInfo = [
            MPMediaItemPropertyTitle: l[0], MPMediaItemPropertyArtist: l[1], MPMediaItemPropertyAlbumTitle: l[2],
            MPMediaItemPropertyArtwork: MPMediaItemArtwork(boundsSize: img.size) { _ in img },
            MPNowPlayingInfoPropertyIsLiveStream: true,                 // pas de durée ni de barre de lecture
            MPNowPlayingInfoPropertyPlaybackRate: joue ? 1.0 : 0.0,
        ]
        MPNowPlayingInfoCenter.default().playbackState = joue ? .playing : .paused      // bouton pause ou lecture de l'écran
    }

    private static func bar(_ v: Double?, _ vide: String = "--") -> String { v.map { String(format: "%.2f", locale: Locale(identifier: "en_US"), $0) } ?? vide }
    /// Alertes en cours, par exemple « HUILE 128 °C · EAU 119 °C », et la pire (1 orange, 2 rouge).
    private static func alerte(_ v: Valeurs) -> (String, Int) {
        let a = [("HUILE", v.huile, v.niveauHuile), ("EAU", v.eau, v.niveauEau), ("AIR ADMISSION", v.air, v.niveauAir)].filter { $0.2 > 0 }
        return (a.map { "\($0.0) \($0.1 ?? 0) °C" }.joined(separator: " · "), a.map(\.2).max() ?? 0)
    }

    static func lignes(_ v: Valeurs, _ vue: Int) -> [String] {
        if let e = v.etat { return [e, "MFD A4", ""] }
        func t(_ n: String, _ x: Int?, _ u: String = "°C") -> String { "\(n) " + (x.map { "\($0) \(u)" } ?? "--") }
        let b = "BOOST " + bar(v.boost) + " bar", h = v.huile == nil && v.charge != nil ? t("CHARGE", v.charge, "%") : t("HUILE", v.huile), a = alerte(v)
        // Vue « tout » : l'essentiel dans le titre, seule ligne que montrent certaines voitures (audio Bluetooth, compteur numérique).
        func c(_ n: String, _ x: Int?, _ u: String = "°") -> String { "\(n) " + (x.map { "\($0)\(u)" } ?? "--") }
        let tout = bar(v.boost) + " bar · " + (v.huile == nil && v.charge != nil ? c("C", v.charge, "%") : c("H", v.huile)) + " · " + c("E", v.eau)
        var l = vue == 1 ? [h, t("EAU", v.eau) + " · " + t("ADM.", v.air)] : vue == 2 ? [tout, t("ADM.", v.air)] : [b, h + " · " + t("EAU", v.eau)]
        if a.1 > 0 { l = ["⚠ " + a.0, vue == 1 ? b : l[0]] }
        return l + ["PIC " + bar(v.pic) + " bar" + (v.volt.map { String(format: " · %.1f V", locale: Locale(identifier: "en_US"), $0) } ?? "")]
    }

    /// Un carré de 300 unités (600 points d'image), à lire de loin.
    static func image(_ v: Valeurs, _ vue: Int) -> UIImage {
        let f = UIGraphicsImageRendererFormat(); f.scale = 2; f.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: 300, height: 300), format: f).image { c in
            let g = c.cgContext
            func plein(_ t: Color, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) { g.setFillColor(UIColor(t).cgColor); g.fill(CGRect(x: x, y: y, width: w, height: h)) }
            /// Texte posé sur la ligne y, centré sur x (cale 0 : commence en x, 1 : finit en x), rétréci s'il est trop large.
            func texte(_ s: String, _ x: CGFloat, _ y: CGFloat, _ taille: CGFloat, _ t: Color, cale: CGFloat = 0.5, large: CGFloat = 300) {
                var p = UIFont.monospacedSystemFont(ofSize: taille, weight: .bold)
                let l = (s as NSString).size(withAttributes: [.font: p]).width
                if l > large { p = p.withSize(taille * large / l) }
                (s as NSString).draw(at: CGPoint(x: x - min(l, large) * cale, y: y - p.ascender), withAttributes: [.font: p, .foregroundColor: UIColor(t)])
            }
            func part(_ x: Double?, _ mn: Double, _ mx: Double, _ n: Int) -> Int { x.map { Int((min(1, max(0, ($0 - mn) / (mx - mn))) * Double(n)).rounded()) } ?? 0 }
            func boost(_ i: Int) -> Color { i < 20 ? Teinte.sombre : i >= 45 ? Teinte.rouge : i >= 39 ? Teinte.ambre : Teinte.vert }      // i : 0 à 49, de -1 à 1,5 bar
            func barre(_ n: Int, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ t: (Int) -> Color) {
                for i in 0..<16 { plein(i < n ? t(i) : Teinte.eteint, x + CGFloat(i) * w / 16, y, w / 16 - 2, h) }
            }
            typealias Case = (nom: String, texte: String, teinte: Color, niveau: Int)
            func temp(_ n: String, _ x: Int?, _ niv: Int, _ mn: Double, _ mx: Double, _ u: String = "°") -> Case {
                (n, x.map { "\($0)\(u)" } ?? "--", Teinte.niveau(niv), part(x.map(Double.init), mn, mx, 16))
            }
            let huile = v.huile == nil && v.charge != nil ? temp("CHARGE", v.charge, 0, 0, 100, "%") : temp("HUILE", v.huile, v.niveauHuile, 40, 150)
            let eau = temp("EAU", v.eau, v.niveauEau, 40, 130), air = temp("ADM.", v.air, v.niveauAir, 0, 80)
            let n = part(v.boost, -1, 1.5, 50), b = bar(v.boost, "-.--")

            plein(Teinte.fond, 0, 0, 300, 300)
            switch vue {
            case 1:
                for (i, x) in [huile, eau, air].enumerated() {
                    let y = CGFloat(i) * 100
                    texte(x.nom, 14, y + 44, 26, Teinte.moyen, cale: 0); texte(x.texte, 290, y + 72, 76, x.teinte, cale: 1)
                    barre(x.niveau, 14, y + 82, 274, 10) { _ in x.teinte }
                }
            case 2:
                texte("BOOST", 75, 34, 18, Teinte.moyen); texte(b, 75, 92, 50, Teinte.vert)
                barre(Int((Double(n) * 16 / 50).rounded()), 10, 110, 130, 12) { boost($0 * 50 / 16) }
                for (x, cx, cy) in [(huile, 150, 0), (eau, 0, 150), (air, 150, 150)] as [(Case, CGFloat, CGFloat)] {
                    texte(x.nom, cx + 75, cy + 34, 18, Teinte.moyen); texte(x.texte, cx + 75, cy + 92, 54, x.teinte)
                    barre(x.niveau, cx + 10, cy + 110, 130, 12) { _ in x.teinte }
                }
                plein(Teinte.eteint, 149, 8, 2, 284); plein(Teinte.eteint, 8, 149, 284, 2)
            default:
                for i in 0..<50 {
                    func angle(_ d: Double) -> CGFloat { CGFloat((-225 + 270 * (Double(i) + d) / 50) * .pi / 180) }
                    let o = CGPoint(x: 150, y: 140)
                    g.setFillColor(UIColor(i < n ? boost(i) : Teinte.eteint).cgColor)
                    g.addArc(center: o, radius: 115, startAngle: angle(0.15), endAngle: angle(0.85), clockwise: false)
                    g.addArc(center: o, radius: 93, startAngle: angle(0.85), endAngle: angle(0.15), clockwise: true)
                    g.closePath(); g.fillPath()
                }
                texte("BOOST", 150, 96, 17, Teinte.moyen); texte(b, 150, 160, 60, Teinte.vert); texte("bar", 150, 184, 17, Teinte.moyen)
                for (x, cx) in [(huile, 72), (eau, 228)] as [(Case, CGFloat)] { texte(x.nom, cx, 248, 15, Teinte.moyen); texte(x.texte, cx, 291, 46, x.teinte) }
            }
            // Bandeau : liaison absente, ou alerte de température.
            let a = alerte(v)
            if let m = v.etat ?? (a.1 > 0 ? a.0 : nil) {
                plein(v.etat != nil || a.1 == 1 ? Teinte.ambre : Teinte.rouge, 0, 0, 300, 44)
                texte(m, 150, 32, 27, Teinte.fond, large: 284)
            }
        }
    }
}
