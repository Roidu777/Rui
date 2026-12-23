// App native minimale : elle joue un son muet et publie elle-même un titre qui change chaque seconde (témoin des essais).
import AVFoundation
import MediaPlayer
import UIKit

@main final class Son: UIResponder, UIApplicationDelegate {
    var window: UIWindow?, joueur: AVAudioPlayer?, n = 0
    func application(_ a: UIApplication, didFinishLaunchingWithOptions o: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        let v = UIViewController(); v.view.backgroundColor = .darkGray
        window = UIWindow(frame: UIScreen.main.bounds); window?.rootViewController = v; window?.makeKeyAndVisible()
        try? AVAudioSession.sharedInstance().setCategory(.playback); try? AVAudioSession.sharedInstance().setActive(true)
        let c = MPRemoteCommandCenter.shared()
        for k in [c.playCommand, c.pauseCommand, c.nextTrackCommand, c.previousTrackCommand] { k.addTarget { _ in .success } }
        joueur = try? AVAudioPlayer(data: Self.silence()); joueur?.numberOfLoops = -1; joueur?.play()
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self else { return }; self.n += 1
            MPNowPlayingInfoCenter.default().nowPlayingInfo = [MPMediaItemPropertyTitle: "SON \(self.n) bar", MPMediaItemPropertyArtist: "app native",
                MPNowPlayingInfoPropertyIsLiveStream: true, MPNowPlayingInfoPropertyPlaybackRate: 1.0]
            MPNowPlayingInfoCenter.default().playbackState = .playing
        }
        return true
    }
    static func silence() -> Data {
        let n = 8000 * 60; var d = Data(); func e(_ x: Int, _ o: Int) { for i in 0..<o { d.append(UInt8(x >> (8 * i) & 255)) } }
        d += Data("RIFF".utf8); e(36 + n, 4); d += Data("WAVEfmt ".utf8); e(16, 4); e(1, 2); e(1, 2); e(8000, 4); e(8000, 4); e(1, 2); e(8, 2); d += Data("data".utf8); e(n, 4)
        d.append(Data(repeating: 128, count: n)); return d
    }
}
