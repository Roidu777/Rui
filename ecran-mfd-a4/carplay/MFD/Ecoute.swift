import AVFoundation
import MediaPlayer
import UIKit

/// Écran « À l'écoute » de CarPlay (et écran verrouillé) : l'app joue un son muet et publie ses valeurs à la place du titre
/// et de la pochette. Aucune autorisation d'Apple n'est nécessaire. L'image et les textes viennent de la page (« Écran de la voiture »).
final class Ecoute {
    static let shared = Ecoute()
    /// Boutons suivant (1) et précédent (-1), sur l'écran de la voiture ou au volant.
    var changerVue: ((Int) -> Void)?
    /// Lecture ou pause depuis la voiture, ou son coupé par une autre app.
    var surEtat: ((Bool) -> Void)?
    private var son: AVAudioPlayer?
    private var infos: [String: Any] = [:]

    private init() {
        let c = MPRemoteCommandCenter.shared()
        c.playCommand.addTarget { [weak self] _ in self?.jouer() == true ? .success : .commandFailed }
        c.pauseCommand.addTarget { [weak self] _ in self?.pause(); return .success }
        c.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self else { return .commandFailed }
            if self.son?.isPlaying == true { self.pause() } else { self.jouer() }
            return .success
        }
        c.nextTrackCommand.addTarget { [weak self] _ in self?.changerVue?(1); return .success }
        c.previousTrackCommand.addTarget { [weak self] _ in self?.changerVue?(-1); return .success }
        NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] n in
            guard let self, self.son != nil, let t = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt else { return }
            let reprise = (n.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt).map { AVAudioSession.InterruptionOptions(rawValue: $0).contains(.shouldResume) } ?? false
            if t == AVAudioSession.InterruptionType.began.rawValue { self.surEtat?(false) } else if reprise { self.jouer() }
        }
    }

    @discardableResult func jouer() -> Bool {
        do {
            if son == nil { son = try AVAudioPlayer(data: Self.silence()); son?.numberOfLoops = -1 }
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
        } catch { OBDManager.shared.onLog?("Écran de la voiture : \(error.localizedDescription)"); return false }
        guard son?.play() == true else { return false }
        publier(); surEtat?(true)
        return true
    }

    func pause() { son?.pause(); publier(); surEtat?(false) }

    func arreter() {
        son?.stop(); son = nil; infos = [:]
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    func montrer(titre: String, artiste: String, album: String, image: UIImage?) {
        infos = [MPMediaItemPropertyTitle: titre, MPMediaItemPropertyArtist: artiste, MPMediaItemPropertyAlbumTitle: album]
        if let image { infos[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image } }
        publier()
    }

    private func publier() {
        guard let son, !infos.isEmpty else { return }
        infos[MPNowPlayingInfoPropertyIsLiveStream] = true                 // pas de durée ni de barre de lecture
        infos[MPNowPlayingInfoPropertyPlaybackRate] = son.isPlaying ? 1.0 : 0.0
        MPNowPlayingInfoCenter.default().nowPlayingInfo = infos
    }

    /// Une seconde de silence (WAV mono, 8 bits, 8 kHz), jouée en boucle.
    private static func silence() -> Data {
        let n = 8000
        var d = Data("RIFF".utf8)
        func u32(_ v: Int) { withUnsafeBytes(of: UInt32(v).littleEndian) { d.append(contentsOf: $0) } }
        func u16(_ v: Int) { withUnsafeBytes(of: UInt16(v).littleEndian) { d.append(contentsOf: $0) } }
        u32(36 + n); d.append(contentsOf: "WAVEfmt ".utf8); u32(16); u16(1); u16(1); u32(8000); u32(8000); u16(1); u16(8)
        d.append(contentsOf: "data".utf8); u32(n); d.append(Data(repeating: 128, count: n))
        return d
    }
}
