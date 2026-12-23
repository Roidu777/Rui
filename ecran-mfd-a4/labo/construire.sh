#!/bin/bash
# construire.sh [sans|sans-scene] : « sans-scene » enlève aussi la déclaration de l'affichage en plein écran.
# construire.sh [sans] : « sans » = sans l'autorisation CarPlay d'Apple, comme l'app installée avec un compte gratuit
D=(); [ -n "$1" ] && D=(CODE_SIGN_ENTITLEMENTS=)
[ "$1" = sans-scene ] && /usr/libexec/PlistBuddy -c "Delete :UIApplicationSceneManifest:UISceneConfigurations:CPTemplateApplicationSceneSessionRoleApplication" carplay/Support/Info.plist
# Journal de l'essai : chaque bouton reçu de la voiture, et l'état du son.
python3 - <<'P'
p='carplay/MFD/Ecoute.swift'; s=open(p,encoding='utf-8').read()
def r(a,b):
    global s
    assert s.count(a)==1,a; s=s.replace(a,b)
r('{ [weak self] _ in self.map(action) == true ? .success : .commandFailed }','{ [weak self] e in let avant = self?.joue == true, ok = self.map(action) == true; let c = MPRemoteCommandCenter.shared(); let n = e.command === c.playCommand ? "play" : e.command === c.pauseCommand ? "pause" : e.command === c.togglePlayPauseCommand ? "toggle" : "autre"; NSLog("MFDLOG bouton %@ avant=%d ok=%d apres=%d", n, avant ? 1 : 0, ok ? 1 : 0, self?.joue == true ? 1 : 0); return ok ? .success : .commandFailed }')
r('guard son?.play() == true else { return false }','let parti = son?.play() == true; NSLog("MFDLOG jouer parti=%d joue=%d app=%d", parti ? 1 : 0, joue ? 1 : 0, UIApplication.shared.applicationState.rawValue); guard parti else { return false }')
r('catch { OBDManager.shared.onLog?','catch { NSLog("MFDLOG refus %@", "\\(error)"); OBDManager.shared.onLog?')
r('guard let self, self.son != nil, let t','NSLog("MFDLOG interruption %@", "\\(n.userInfo ?? [:])"); guard let self, self.son != nil, let t')
r('        guard son != nil else { return }\n        if OBDManager','        guard son != nil else { return }\n        NSLog("MFDLOG publie joue=%d", joue ? 1 : 0)\n        if OBDManager')
r('    func reprendre() {\n','    func reprendre() {\n        NSLog("MFDLOG reprendre? a=%d voulu=%d app=%d sortie=%@", aReprendre ? 1 : 0, UserDefaults.standard.bool(forKey: Self.cle) ? 1 : 0, UIApplication.shared.applicationState.rawValue, AVAudioSession.sharedInstance().currentRoute.outputs.map { $0.portType.rawValue }.joined(separator: ","))\n')
r('    private func veille() { ','    private func veille() { NSLog("MFDLOG veille"); ')
open(p,'w',encoding='utf-8').write(s)
P
( cd carplay && xcodegen >/dev/null && xcodebuild -project MFD.xcodeproj -target MFD -configuration Debug -sdk iphonesimulator SYMROOT="$PWD/build" CODE_SIGN_IDENTITY=- ARCHS=arm64 "${D[@]}" build > /tmp/build.txt 2>&1
  grep -E "error:|warning: .*(MFD|Carte|Commun)|BUILD" /tmp/build.txt | sort -u | head -40 )
