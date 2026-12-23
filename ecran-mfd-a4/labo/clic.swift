// Petit outil du Mac de test : liste les fenêtres du simulateur, ou touche un point d'un écran simulé.
//   clic liste              → position et taille de chaque fenêtre du simulateur
//   clic carplay <x> <y>    → touche l'écran CarPlay (points d'une capture de 800 × 480)
//   clic tel <x> <y>        → touche l'iPhone (écran de 393 × 852)
//   clic glisse <x1> <y1> <x2> <y2>  → glisse sur l'iPhone ; clic glissecar … : sur l'écran CarPlay
import AppKit
import CoreGraphics

let a = CommandLine.arguments
let all = (CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]]) ?? []
let sims = all.filter { ($0[kCGWindowOwnerName as String] as? String) == "Simulator" && ($0[kCGWindowLayer as String] as? Int) == 0 }
    .map { CGRect(dictionaryRepresentation: $0[kCGWindowBounds as String] as! CFDictionary)! }
guard a.count >= 4, let x = Double(a[2]), let y = Double(a[3]) else { sims.forEach { print("fenêtre", $0) }; exit(0) }
let car = a[1].hasSuffix("car") || a[1] == "carplay"
let env = ProcessInfo.processInfo.environment, W = Double(env["CARW"] ?? "") ?? 800, H = Double(env["CARH"] ?? "") ?? 480       // taille de l'écran CarPlay
guard let w = sims.first(where: { $0.height > 150 && ($0.width > $0.height) == car }) else { print("fenêtre absente", sims); exit(1) }
// Place de l'écran simulé dans sa fenêtre : depuis macOS 26, celle de CarPlay a un cadre et les barres de titre sont plus hautes.
let neuf = ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26
func at(_ x: Double, _ y: Double) -> CGPoint {
    if !car { return CGPoint(x: w.minX + 19 + x * 266 / 393, y: w.minY + (neuf ? 92 : 74) + y * 578 / 852) }
    return neuf ? CGPoint(x: w.minX + 27 + x / 2, y: w.minY + 60 + y / 2)
                : CGPoint(x: w.minX + x * w.width / W, y: w.minY + 28 + y * (w.height - 28) / H)
}
func post(_ t: CGEventType, _ p: CGPoint) {
    CGEvent(mouseEventSource: nil, mouseType: t, mouseCursorPosition: p, mouseButton: .left)?.post(tap: .cghidEventTap); usleep(90_000)
}
let p = at(x, y)
post(.mouseMoved, p); post(.leftMouseDown, p)
if a[1].hasPrefix("glisse"), a.count >= 6, let x2 = Double(a[4]), let y2 = Double(a[5]) {
    let q = at(x2, y2)
    for i in 1...8 {        // vite, comme un doigt qui balaie
        CGEvent(mouseEventSource: nil, mouseType: .leftMouseDragged, mouseCursorPosition: CGPoint(x: p.x + (q.x - p.x) * Double(i) / 8, y: p.y + (q.y - p.y) * Double(i) / 8), mouseButton: .left)?.post(tap: .cghidEventTap); usleep(16_000)
    }
    post(.leftMouseUp, q)
} else { post(.leftMouseUp, p) }
print("touche", a[1], x, y, "→", p)
