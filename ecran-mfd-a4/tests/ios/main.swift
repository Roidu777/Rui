// Banc d'essai du protocole OBD de l'app iPhone (carplay/MFD/OBDManager.swift), sans iPhone ni voiture.
// Un adaptateur ELM327 branché sur une Audi (calculateur Simos 18) est simulé ici, comme tests/simulateur.js pour la page.
// Sur un Mac :  swiftc -o mfd-tests carplay/MFD/{OBDManager,Mesures}.swift carplay/Commun/Valeurs.swift tests/ios/main.swift && ./mfd-tests
import Foundation

final class Sim {
    var multi = true, fastReply = true, ignition = true, oilExtOnly = true, obdBlockedInExt = false, target = true, mute = false
    var water = 90
    var stall = 0.0                     // retarde la prochaine réponse (liaison ralentie)
    var gone: Set<String> = []          // valeurs que le calculateur ne donne plus
    var cmds: [String] = []
    var ext = Date.distantPast
    private var lastReply = Date.distantPast
    private var spaces = true, echo = true
    let t0 = Date()
    weak var mgr: OBDManager?
    private var buf = ""
    private var auto = false
    private let sup: Set<String> = ["01", "04", "05", "0B", "0C", "0D", "0F", "11", "1F", "20", "21", "31", "33"]

    func write(_ s: String) {
        buf += s
        while let r = buf.firstIndex(where: { $0 == "\r" || $0 == "\r\n" }) {
            let c = buf[..<r].trimmingCharacters(in: .whitespaces).uppercased()
            buf = String(buf[buf.index(after: r)...])
            if c.isEmpty { continue }
            cmds.append(c)
            if mute { continue }
            let head = echo ? c + "\r" : ""
            reply(head + answer(c))
        }
    }

    /// Les réponses arrivent toujours dans l'ordre, même en retard.
    private func reply(_ s: String) {
        lastReply = max(lastReply.addingTimeInterval(0.001), Date().addingTimeInterval(0.004 + stall))
        stall = 0
        DispatchQueue.main.asyncAfter(deadline: .now() + lastReply.timeIntervalSinceNow) { self.mgr?.testReceive(s + "\r\r>") }
    }

    /// L'adaptateur redémarre tout seul (baisse de tension au démarrage du moteur) : réglages perdus.
    func reboot() { spaces = true; echo = true; reply("\r\rELM327 v1.5") }

    private func hex(_ b: [Int]) -> String { b.map { String(format: "%02X", $0) }.joined(separator: spaces ? " " : "") }

    private func car() -> (rpm: Double, map: Double, thr: Double) {
        let s = Date().timeIntervalSince(t0)
        return (2500 + 1200 * sin(s * 0.8), 161 + 50 * sin(s * 0.8), 45 + 35 * sin(s * 0.8))
    }

    private func bitmap(_ base: Int) -> [Int] {
        var b = [0, 0, 0, 0]
        for p in sup {
            let n = Int(p, radix: 16)! - base - 1
            if n >= 0 && n < 32 { b[n >> 3] |= 0x80 >> (n & 7) }
        }
        return b
    }

    private func pid(_ p: String) -> [Int]? {
        let c = car()
        switch p {
        case "00": return bitmap(0)
        case "20": return bitmap(0x20)
        case "01": return [0x83, 0x07, 0x65, 0x21]
        case "04": return [Int((55 * 255 / 100.0).rounded())]
        case "05": return [water + 40]
        case "0B": return [Int(c.map.rounded())]
        case "0C": let v = Int((c.rpm * 4).rounded()); return [v >> 8, v & 255]
        case "0D": return [50]
        case "0F": return [35 + 40]
        case "11": return [Int((c.thr * 255 / 100).rounded())]
        case "1F": return [0x02, 0x58]
        case "21": return [0x00, 0x2A]
        case "31": return [0x04, 0xD2]
        case "33": return [101]
        default: return nil
        }
    }

    private func answer(_ c: String) -> String {
        if c.hasPrefix("AT") {
            switch c {
            case "ATZ": auto = false; spaces = true; echo = true; return "\r\rELM327 v1.5"
            case "ATE0": echo = false; return "OK"
            case "ATS0": spaces = false; return "OK"
            case "ATRV": return ignition ? "14.1V" : "12.3V"
            case "ATSP0": auto = true; return "OK"
            case "ATSP6": auto = false; return "OK"
            case "ATDPN": return auto ? "A6" : "6"
            default: return "OK"
            }
        }
        guard ignition else { return (auto && c == "0100") ? "SEARCHING...\rUNABLE TO CONNECT" : "NO DATA" }
        var req = c
        if req.count % 2 == 1 && req.hasSuffix("1") {     // suffixe « 1 » : réponse rapide
            if !fastReply { return "?" }
            req = String(req.dropLast())
        }
        let extOn = Date().timeIntervalSince(ext) < 5
        if req.hasPrefix("01") {
            if obdBlockedInExt && extOn { return hex([0x7F, 0x01, 0x7F]) }
            let chars = Array(req)
            var ps = stride(from: 2, to: chars.count - 1, by: 2).map { String(chars[$0...($0 + 1)]) }
            if !multi { ps = Array(ps.prefix(1)) }
            var out = [0x41]
            for p in ps where !gone.contains(p) { if let d = pid(p), sup.contains(p) || p == "00" { out += [Int(p, radix: 16)!] + d } }
            return out.count > 1 ? hex(out) : "NO DATA"
        }
        if req.hasPrefix("22") && req.count == 6 {
            let did = String(req.suffix(4)), m = Int((car().map * 10).rounded()), oil = Int(((92 + 273.1) * 10).rounded())
            var d: [Int]?
            switch did {
            case "202F": d = (!oilExtOnly || extOn) ? [oil >> 8, oil & 255] : nil
            case "39C0": d = [m >> 8, m & 255]
            case "39C1": d = target ? [(m + 100) >> 8, (m + 100) & 255] : nil
            default: d = nil
            }
            guard let d else { return hex([0x7F, 0x22, 0x31]) }
            return hex([0x62, Int(did.prefix(2), radix: 16)!, Int(did.suffix(2), radix: 16)!] + d)
        }
        if req == "1003" { ext = Date(); return hex([0x50, 0x03, 0x00, 0x32, 0x01, 0xF4]) }
        if req == "1001" { ext = .distantPast; return hex([0x50, 0x01, 0x00, 0x32, 0x01, 0xF4]) }
        return "NO DATA"
    }
}

// ---------------------------------------------------------------- Outils

var failures = 0, checks = 0
var logs: [String] = []

func check(_ name: String, _ ok: Bool, _ detail: @autoclosure () -> String = "") {
    checks += 1
    if ok { print("  ✓ \(name)") } else { failures += 1; print("  ✗ \(name) \(detail())") }
}

func waitUntil(_ timeout: Double, _ cond: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(timeout)
    while Date() < end {
        if cond() { return true }
        RunLoop.main.run(until: Date().addingTimeInterval(0.01))
    }
    return cond()
}

func near(_ v: Double?, _ x: Double, _ tol: Double) -> Bool { v.map { abs($0 - x) <= tol } ?? false }

func scenario(_ title: String, _ body: (OBDManager, Sim) -> Void) { scenario(title, setup: { _ in }, body) }

func scenario(_ title: String, setup: (Sim) -> Void, _ body: (OBDManager, Sim) -> Void) {
    print("• \(title)")
    let sim = Sim()
    setup(sim)
    let m = OBDManager(testWrite: { sim.write($0) })
    m.timeScale = 0.02
    sim.mgr = m
    logs = []
    m.onLog = { logs.append($0) }
    let before = failures
    m.testStart()
    body(m, sim)
    m.disconnect(forget: false)
    if failures > before {
        print("    Journal :"); logs.forEach { print("    | \($0)") }
        print("    Commandes : " + sim.cmds.suffix(40).joined(separator: " "))
    }
}

// ---------------------------------------------------------------- Décodage

print("• Décodage des réponses")
let d1 = OBDManager.data01("41 0B 65 0C 1A F8\r\r>")
check("lecture groupée 0B + 0C", d1["0B"] == [0x65] && d1["0C"] == [0x1A, 0xF8], "\(d1)")
check("lignes terminées par \\r\\n", OBDManager.data01("41 0C 1A F8\r\n\r\n>")["0C"] == [0x1A, 0xF8])
check("texte ignoré (SEARCHING...)", OBDManager.msgs("SEARCHING...\r41 00 BE 3E B8 11\r\r>") == [[0x41, 0x00, 0xBE, 0x3E, 0xB8, 0x11]])
check("trames multiples réassemblées", OBDManager.msgs("00A\r0: 43 04 01 71 03 00\r1: 03 02 00 00 00 00\r\r>")
      == [[0x43, 0x04, 0x01, 0x71, 0x03, 0x00, 0x03, 0x02, 0x00, 0x00]])
check("mode 22", OBDManager.data22("62 20 2F 0E 6B\r\r>", "202F") == [0x0E, 0x6B])
check("huile en dixièmes de kelvin", near(OBDManager.oilTemp([0x0E, 0x6B]), 96.0, 0.01))
check("refus du calculateur", OBDManager.nrc("7F 22 31\r\r>", 0x22) == 0x31)
check("« réponse en préparation » ignorée", OBDManager.nrc("7F 22 78\r62 20 2F 0E 6B\r\r>", 0x22) == nil)
check("tension", OBDManager.volts("ATRV\r14.1V\r\r>") == 14.1 && OBDManager.volts("12.6V") == 12.6)
check("liste des PID", OBDManager.bitmap([0x98, 0x18, 0x80, 0x13], 0) == ["01", "04", "05", "0C", "0D", "11", "1C", "1F", "20"])
check("nom de l'adaptateur", OBDManager.elmName("ATZ\r\r\rELM327 v1.5\r\r>") == "ELM327 v1.5")
check("SEARCHING... collé à la réponse", OBDManager.msgs("SEARCHING...4100BE3EB811\r\r>") == [[0x41, 0x00, 0xBE, 0x3E, 0xB8, 0x11]])
check("réponse incomplète signalée", OBDManager.messages("00B\r0:5902FFD12300\r\r>").first?.cut == true)
let late: [(String, String, Bool)] = [
    ("010B110D1", "410C1AF8\r\r>", true), ("010B110D1", "410B9C\r\r>", false), ("ATRV", "410B9C\r\r>", true), ("ATRV", "14.1V\r\r>", false),
    ("0100", "OK\r\r>", true), ("ATE0", "ATE0\rOK\r\r>", false), ("22202F1", "6239C10640\r\r>", true), ("22202F1", "62202F0E42\r\r>", false),
    ("22202F1", "7F2231\r\r>", false), ("010C1", "7F2231\r\r>", true), ("010C1", "NO DATA\r\r>", false), ("1003", "5003003201F4\r\r>", false),
]
let wrong = late.filter { OBDManager.isLate($0.0, $0.1) != $0.2 }
check("réponses en retard reconnues", wrong.isEmpty, "\(wrong)")

// ---------------------------------------------------------------- Scénarios

scenario("Contact mis : données en direct, lecture groupée, huile (session étendue), boost demandé, tension") { m, sim in
    check("état « live »", waitUntil(5) { m.state == .live }, "état \(m.state)")
    _ = waitUntil(3) { ["water", "load", "iat", "oil", "target", "volt"].allSatisfy { m.values[$0] != nil } }
    let v = m.values
    check("régime", v["rpm"].map { $0 > 1200 && $0 < 3800 } ?? false, "\(v["rpm"] ?? -1)")
    check("boost", v["boost"].map { $0 > -0.5 && $0 < 1.2 } ?? false, "\(v["boost"] ?? -9)")
    check("eau 90 °C", v["water"] == 90, "\(v["water"] ?? -1)")
    check("admission 35 °C", v["iat"] == 35)
    check("charge 55 %", near(v["load"], 55, 0.5))
    check("huile 92 °C", near(v["oil"], 92, 0.2), "\(v["oil"] ?? -1)")
    check("boost demandé", v["target"] != nil)
    check("tension 14.1 V", v["volt"] == 14.1)
    _ = waitUntil(1.7) { false }
    let n = { (c: String) in sim.cmds.filter { $0 == c }.count }
    check("lecture groupée + réponse rapide utilisées", n("010B110D1") > 0 && n("010C041") > 0)
    check("boost, papillon et vitesse lus le plus souvent", n("010B110D1") > n("010C041") && n("010C041") > 3 * n("01050F1"),
          "\(n("010B110D1")) / \(n("010C041")) / \(n("01050F1"))")
    check("session étendue pour l'huile", sim.cmds.contains("1003") && sim.cmds.contains("22202F1"))
    let snap = m.snapshot()
    check("instantané : 10 valeurs", snap.count == 10 && snap["rpm"] is Double)
}

scenario("Contact coupé puis remis : attente, reprise, sans PID perdus") { m, sim in
    _ = waitUntil(5) { m.state == .live }
    sim.ignition = false
    check("attente du contact", waitUntil(6) { m.state == .wait }, "état \(m.state)")
    check("valeurs effacées (sauf tension)", m.values["rpm"] == nil && m.values["water"] == nil)
    _ = waitUntil(2) { m.values["volt"] == 12.3 }
    check("tension contact coupé", m.values["volt"] == 12.3, "\(m.values["volt"] ?? -1)")
    let before = sim.cmds.count
    sim.ignition = true
    check("reprise", waitUntil(6) { m.state == .live }, "état \(m.state)")
    check("réglages de l'adaptateur refaits", sim.cmds.dropFirst(before).contains("ATS0") && sim.cmds.dropFirst(before).contains("ATSH7E0"))
    check("valeurs revenues", waitUntil(3) { m.values["rpm"] != nil && m.values["water"] != nil && m.values["oil"] != nil })
}

scenario("Contact coupé au branchement : attente puis démarrage", setup: { $0.ignition = false }) { m, sim in
    check("attente du contact", waitUntil(12) { m.state == .wait }, "état \(m.state)")
    sim.ignition = true
    check("données en direct", waitUntil(8) { m.state == .live }, "état \(m.state)")
    check("valeurs", waitUntil(3) { m.values["rpm"] != nil && m.values["water"] == 90 })
}

scenario("Adaptateur simple : sans lecture groupée ni réponse rapide", setup: { $0.multi = false; $0.fastReply = false }) { m, sim in
    check("état « live »", waitUntil(5) { m.state == .live }, "état \(m.state)")
    check("valeurs", waitUntil(3) { m.values["rpm"] != nil && m.values["thr"] != nil && m.values["water"] != nil })
    check("une valeur par requête", sim.cmds.contains("010C") && !sim.cmds.contains("010C04"))
    check("huile lue aussi", waitUntil(3) { near(m.values["oil"], 92, 0.2) })
}

scenario("Réponse en retard : pas de décalage entre questions et réponses") { m, sim in
    _ = waitUntil(5) { m.state == .live && m.values["oil"] != nil && m.values["target"] != nil }
    sim.stall = 1.7                      // plus long que le délai accordé (0,8 s + 0,6 s)
    _ = waitUntil(2.5) { false }
    let a = m.values["rpm"] ?? -1
    check("valeurs de nouveau à jour", waitUntil(1) { abs((m.values["rpm"] ?? -1) - a) > 20 }, "régime figé à \(a)")
    check("chaque valeur à sa place", m.values["speed"] == 50 && m.values["water"] == 90 && m.values["iat"] == 35 && near(m.values["oil"], 92, 0.2))
    check("toujours en direct", m.state == .live, "état \(m.state)")
}

scenario("Adaptateur qui redémarre tout seul : réglages refaits") { m, sim in
    _ = waitUntil(5) { m.state == .live && m.values["oil"] != nil }
    _ = waitUntil(0.5) { false }
    let before = sim.cmds.count
    sim.reboot()
    check("préparation relancée", waitUntil(2) { sim.cmds.dropFirst(before).contains("ATZ") })
    check("données revenues", waitUntil(5) { m.state == .live && m.values["rpm"] != nil && m.values["oil"] != nil }, "état \(m.state)")
    check("sans espaces ni écho", sim.cmds.dropFirst(before).contains("ATS0") && sim.cmds.dropFirst(before).contains("ATE0"))
}

scenario("Valeur que le calculateur ne donne plus : effacée, pas figée") { m, sim in
    _ = waitUntil(5) { m.state == .live && m.values["speed"] != nil }
    sim.gone = ["0D"]
    check("vitesse effacée après 5 s", waitUntil(7) { m.snapshot()["speed"] is NSNull })
    check("les autres valeurs restent", m.snapshot()["boost"] is Double && m.snapshot()["rpm"] is Double && m.state == .live)
}

scenario("Huile en session normale", setup: { $0.oilExtOnly = false }) { m, sim in
    _ = waitUntil(5) { m.state == .live }
    check("huile", waitUntil(2) { near(m.values["oil"], 92, 0.2) })
    check("sans session étendue", !sim.cmds.contains("1003"))
}

scenario("Calculateur qui refuse l'OBD en session étendue", setup: { $0.obdBlockedInExt = true }) { m, sim in
    _ = waitUntil(5) { m.state == .live }
    _ = waitUntil(7) { sim.cmds.filter { $0 == "1001" }.count >= 3 }
    check("régime lu", m.values["rpm"] != nil)
    check("huile lue en alternant les sessions", near(m.values["oil"], 92, 0.2) && sim.cmds.filter { $0 == "1001" }.count >= 3)
}

scenario("Sans boost demandé", setup: { $0.target = false }) { m, _ in
    _ = waitUntil(5) { m.state == .live }
    _ = waitUntil(1) { m.values["oil"] != nil }
    check("pas de repère", m.values["target"] == nil)
}

scenario("Valeurs pour CarPlay (carte en direct, « À l'écoute ») : seuils, boost maximal, états") { m, sim in
    Mesures.seuils = ["water": [110, 118], "oil": [85, 135], "iat": [60, 70]]
    check("connexion", Mesures.lire(m).etat == "CONNEXION…", Mesures.lire(m).etat ?? "valeurs")
    _ = waitUntil(5) { m.state == .live && m.values["oil"] != nil && m.values["water"] != nil }
    var v = Mesures.lire(m)
    check("valeurs en direct", v.etat == nil && v.boost != nil && v.eau == 90 && v.huile == 92, "\(v)")
    check("huile au-dessus du seuil orange réglé", v.niveauHuile == 1 && v.niveauEau == 0, "\(v)")
    sim.water = 119
    check("eau au-dessus du seuil rouge", waitUntil(6) { Mesures.lire(m).niveauEau == 2 }, "\(Mesures.lire(m))")
    sim.water = 40
    check("eau froide", waitUntil(6) { Mesures.lire(m).niveauEau == -1 }, "\(Mesures.lire(m))")
    v = Mesures.lire(m)
    check("boost maximal gardé", (v.pic ?? -9) >= (v.boost ?? 9) && (v.pic ?? 0) > 0.5, "\(v)")
    sim.mute = true
    check("liaison perdue : plus aucune valeur", waitUntil(14) { Mesures.lire(m) == { var x = Valeurs(); x.etat = "LIAISON PERDUE"; return x }() }, "\(Mesures.lire(m))")
}

scenario("Adaptateur muet : liaison perdue") { m, sim in
    _ = waitUntil(5) { m.state == .live }
    sim.mute = true
    check("liaison perdue", waitUntil(14) { m.state == .lost }, "état \(m.state)")
    check("valeurs effacées", m.values.isEmpty)
}

print("\n\(checks - failures)/\(checks) vérifications réussies")
exit(failures == 0 ? 0 : 1)
