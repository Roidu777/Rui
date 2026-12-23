// Petit outil du Mac de test : liste les fenêtres du simulateur, ou touche un point d'une fenêtre (en % de sa surface).
//   clic liste            → nom, position et taille de chaque fenêtre du simulateur
//   clic <nom> <x%> <y%>  → clic à cet endroit de la fenêtre dont le nom contient <nom>
import AppKit
import CoreGraphics

let a = CommandLine.arguments
let all = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
let sims = all.filter { ($0[kCGWindowOwnerName as String] as? String) == "Simulator" }
func rect(_ w: [String: Any]) -> CGRect { CGRect(dictionaryRepresentation: w[kCGWindowBounds as String] as! CFDictionary)! }
func name(_ w: [String: Any]) -> String { (w[kCGWindowName as String] as? String) ?? "" }
if a.count < 4 {
    for w in sims { print("fenêtre « \(name(w)) »", rect(w), "couche", w[kCGWindowLayer as String] ?? "") }
    exit(0)
}
guard let w = sims.first(where: { name($0).localizedCaseInsensitiveContains(a[1]) }), let x = Double(a[2]), let y = Double(a[3]) else {
    print("fenêtre « \(a[1]) » introuvable"); exit(1)
}
let r = rect(w), p = CGPoint(x: r.minX + r.width * x / 100, y: r.minY + r.height * y / 100)
for t in [CGEventType.mouseMoved, .leftMouseDown, .leftMouseUp] {
    CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap)
    usleep(120_000)
}
print("clic en", p, "dans", r)
