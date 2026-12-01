import CoreBluetooth
import Foundation

/// Lit les données moteur via un adaptateur ELM327 Bluetooth LE (ex. Vgate iCar Pro BLE, OBDLink CX, Veepeak BLE).
/// Attention : les adaptateurs ELM327 en Bluetooth "classique" (sans BLE) ne fonctionnent pas avec un iPhone.
final class OBDManager: NSObject, CBCentralManagerDelegate, CBPeripheralDelegate {
    static let shared = OBDManager()

    /// Dernières valeurs lues (clés identiques à l'objet S de index.html).
    private(set) var values: [String: Double] = [:]
    private(set) var isLive = false

    var onLog: ((String) -> Void)?
    /// Appelé après le scan avec la liste des adaptateurs trouvés (l'écran du téléphone affiche un choix).
    var onDevicesFound: (([CBPeripheral]) -> Void)?

    private var central: CBCentralManager!
    private var found: [CBPeripheral] = []
    private var peripheral: CBPeripheral?
    private var writeChar: CBCharacteristic?
    private var notifyChar: CBCharacteristic?
    private var servicesLeft = 0
    private var scanRequested = false

    private var buffer = ""
    private var pending: ((String) -> Void)?
    private var timeoutWork: DispatchWorkItem?

    private var baro = 101.0
    private var unsupported = Set<String>()
    private var pidIndex = 0
    private let pids = ["0C", "0D", "0B", "11", "05", "0F", "5C"]

    private override init() {
        super.init()
        central = CBCentralManager(delegate: self, queue: .main)
    }

    // MARK: - API

    func startScan() {
        scanRequested = true
        guard central.state == .poweredOn else { log("Bluetooth pas encore prêt…"); return }
        found = []
        log("Recherche d'adaptateurs OBD Bluetooth (5 s)…")
        central.scanForPeripherals(withServices: nil, options: nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            guard let self else { return }
            self.central.stopScan()
            self.scanRequested = false
            let likely = self.found.filter { Self.looksLikeOBD($0.name) }
            let list = likely.isEmpty ? self.found : likely
            if list.isEmpty { self.log("Aucun adaptateur trouvé. Contact mis ? Adaptateur bien en BLE ?") }
            self.onDevicesFound?(list)
        }
    }

    func connect(_ p: CBPeripheral) {
        disconnect()
        peripheral = p
        p.delegate = self
        log("Connexion à \(p.name ?? "adaptateur")…")
        central.connect(p, options: nil)
    }

    func disconnect() {
        if let p = peripheral { central.cancelPeripheralConnection(p) }
        reset()
    }

    // MARK: - Bluetooth

    func centralManagerDidUpdateState(_ c: CBCentralManager) {
        if c.state == .poweredOn, scanRequested { startScan() }
        if c.state == .unauthorized { log("Autorisez le Bluetooth pour l'app dans Réglages iOS.") }
    }

    func centralManager(_ c: CBCentralManager, didDiscover p: CBPeripheral,
                        advertisementData: [String: Any], rssi: NSNumber) {
        guard p.name != nil, !found.contains(where: { $0.identifier == p.identifier }) else { return }
        found.append(p)
    }

    func centralManager(_ c: CBCentralManager, didConnect p: CBPeripheral) {
        log("Connecté, recherche des services…")
        p.discoverServices(nil)
    }

    func centralManager(_ c: CBCentralManager, didFailToConnect p: CBPeripheral, error: Error?) {
        log("Échec de connexion : \(error?.localizedDescription ?? "?")")
        reset()
    }

    func centralManager(_ c: CBCentralManager, didDisconnectPeripheral p: CBPeripheral, error: Error?) {
        log("Adaptateur déconnecté.")
        reset()
    }

    func peripheral(_ p: CBPeripheral, didDiscoverServices error: Error?) {
        let services = p.services ?? []
        servicesLeft = services.count
        services.forEach { p.discoverCharacteristics(nil, for: $0) }
    }

    func peripheral(_ p: CBPeripheral, didDiscoverCharacteristicsFor service: CBService, error: Error?) {
        let chars = service.characteristics ?? []
        let n = chars.first { $0.properties.contains(.notify) || $0.properties.contains(.indicate) }
        let w = chars.first { $0.properties.contains(.write) || $0.properties.contains(.writeWithoutResponse) }
        // On prend le premier service qui sait à la fois recevoir et envoyer (FFF0 / FFE0 / 18F0 en général).
        if let n, let w, writeChar == nil {
            notifyChar = n; writeChar = w
            p.setNotifyValue(true, for: n)
            log("Liaison série trouvée (service \(service.uuid.uuidString)).")
        }
        servicesLeft -= 1
        if servicesLeft == 0 {
            if writeChar == nil { log("Cet appareil ne ressemble pas à un ELM327."); disconnect(); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.initELM() }
        }
    }

    func peripheral(_ p: CBPeripheral, didUpdateValueFor c: CBCharacteristic, error: Error?) {
        guard let d = c.value, let s = String(data: d, encoding: .ascii) else { return }
        buffer += s
        if buffer.contains(">") { finish() }
    }

    // MARK: - Protocole ELM327

    private func send(_ cmd: String, timeout: Double = 1.0, _ done: @escaping (String) -> Void) {
        guard let p = peripheral, let w = writeChar else { done(""); return }
        buffer = ""
        pending = done
        let type: CBCharacteristicWriteType = w.properties.contains(.writeWithoutResponse) ? .withoutResponse : .withResponse
        p.writeValue(Data((cmd + "\r").utf8), for: w, type: type)
        let work = DispatchWorkItem { [weak self] in self?.finish() }
        timeoutWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: work)
    }

    private func finish() {
        timeoutWork?.cancel(); timeoutWork = nil
        let cb = pending; pending = nil
        let r = buffer.replacingOccurrences(of: "SEARCHING...", with: "")
            .components(separatedBy: CharacterSet(charactersIn: "\r\n>")).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        cb?(r)
    }

    private func initELM() {
        let cmds = ["ATZ", "ATE0", "ATL0", "ATS1", "ATH0", "ATSP0"]
        func step(_ i: Int) {
            guard i < cmds.count else {
                send("0133", timeout: 3) { [weak self] r in
                    guard let self else { return }
                    if let b = Self.bytes(r, pid: "33"), let v = b.first { self.baro = Double(v) }
                    self.log("Pression atmosphérique : \(Int(self.baro)) kPa. Lecture en cours.")
                    self.isLive = true
                    self.poll()
                }
                return
            }
            send(cmds[i], timeout: 2.5) { [weak self] r in
                self?.log("\(cmds[i]) → \(r)")
                step(i + 1)
            }
        }
        step(0)
    }

    private func poll() {
        guard isLive else { return }
        let active = pids.filter { !unsupported.contains($0) }
        guard !active.isEmpty else { return }
        let pid = active[pidIndex % active.count]
        pidIndex += 1
        send("01" + pid, timeout: 0.8) { [weak self] r in
            guard let self else { return }
            if let b = Self.bytes(r, pid: pid), !b.isEmpty {
                self.apply(pid, b.map(Double.init))
            } else if r.contains("NO DATA") || r.contains("?") {
                self.unsupported.insert(pid)
                self.log("PID 01\(pid) non supporté par la voiture.")
            }
            self.poll()
        }
    }

    private func apply(_ pid: String, _ b: [Double]) {
        switch pid {
        case "0C" where b.count >= 2: values["rpm"] = (b[0] * 256 + b[1]) / 4
        case "0D": values["speed"] = b[0]
        case "05": values["water"] = b[0] - 40
        case "0F": values["iat"] = b[0] - 40
        case "11": values["thr"] = b[0] * 100 / 255
        case "0B": values["boost"] = (b[0] - baro) / 100   // pression collecteur → bar relatif
        case "5C": values["oil"] = b[0] - 40
        default: break
        }
    }

    // MARK: - Utilitaires

    /// "41 0C 1A F8" → [0x1A, 0xF8]
    static func bytes(_ resp: String, pid: String) -> [UInt8]? {
        let h = resp.replacingOccurrences(of: " ", with: "").uppercased()
        guard let r = h.range(of: "41" + pid) else { return nil }
        var out: [UInt8] = []
        var i = r.upperBound
        while let j = h.index(i, offsetBy: 2, limitedBy: h.endIndex) {
            guard let v = UInt8(h[i..<j], radix: 16) else { break }
            out.append(v); i = j
        }
        return out
    }

    static func looksLikeOBD(_ name: String?) -> Bool {
        let n = (name ?? "").uppercased()
        return ["OBD", "ELM", "VGATE", "ICAR", "VLINK", "V-LINK", "VEEPEAK", "KONNWEI", "IOS-VLINK"].contains { n.contains($0) }
    }

    private func reset() {
        timeoutWork?.cancel(); timeoutWork = nil
        pending = nil
        isLive = false
        peripheral = nil; writeChar = nil; notifyChar = nil
        unsupported = []; pidIndex = 0
    }

    private func log(_ m: String) { onLog?(m) }
}
