package fr.perso.mfd

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.BluetoothGattCallback
import android.bluetooth.BluetoothGattCharacteristic
import android.bluetooth.BluetoothGattDescriptor
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothProfile
import android.bluetooth.BluetoothSocket
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanResult
import android.content.Context
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Handler
import android.os.Looper
import java.io.InputStream
import java.io.OutputStream
import java.net.InetSocketAddress
import java.net.Socket
import java.util.UUID
import java.util.concurrent.Executors

/**
 * Lecture des données moteur via un adaptateur ELM327.
 * Trois liaisons possibles : Bluetooth LE, Bluetooth « classique » (Android le permet, contrairement à l'iPhone)
 * et Wi-Fi (192.168.0.10:35000).
 * Tout le protocole tourne sur le fil principal ; seules les lectures/écritures réseau ont leur propre fil.
 */
@SuppressLint("MissingPermission")
object OBD {
    /** Dernières valeurs lues (mêmes clés que l'objet S de index.html). */
    val values = HashMap<String, Double>()
    @Volatile var isLive = false
        private set

    var onLog: ((String) -> Unit)? = null
    var onDevices: ((List<BluetoothDevice>) -> Unit)? = null

    private lateinit var ctx: Context
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private var adapter: BluetoothAdapter? = null

    // Bluetooth LE
    private var gatt: BluetoothGatt? = null
    private var device: BluetoothDevice? = null
    private var writeChar: BluetoothGattCharacteristic? = null
    // Bluetooth classique ou Wi-Fi : un flux d'octets
    private var stream: OutputStream? = null
    private var closer: (() -> Unit)? = null

    private var userDisconnect = false
    private val found = ArrayList<BluetoothDevice>()

    private val buffer = StringBuilder()
    private var pending: ((String) -> Unit)? = null
    private var timeout: Runnable? = null
    private var session = 0   // change à chaque connexion : ignore les réponses d'une ancienne liaison

    private var baro = 101.0
    private val unsupported = HashSet<String>()
    private val fastPids = listOf("0B", "0C", "11")          // boost, régime, papillon : à chaque tour
    private val slowPids = listOf("04", "0D", "05", "0F")    // charge, vitesse, eau, admission : une à la fois
    private var slowIndex = 0
    private val queue = ArrayDeque<String>()
    private var fastReply = true
    // Température d'huile Audi (« mode 22 », dixièmes de kelvin) : 202F = Simos 18 (EA888 / DMSA), 11BE = autres.
    private val OIL_KNOWN = listOf("202F", "11BE")
    private var oilDid: String? = null

    private val SPP = UUID.fromString("00001101-0000-1000-8000-00805f9b34fb")
    private val CCCD = UUID.fromString("00002902-0000-1000-8000-00805f9b34fb")
    private val PREFERRED = listOf("fff0", "ffe0", "18f0", "ae00", "ffb0").map {
        UUID.fromString("0000$it-0000-1000-8000-00805f9b34fb")
    } + listOf(
        UUID.fromString("e7810a71-73ae-499d-8c15-faa9aef0c3f2"),
        UUID.fromString("49535343-fe7d-4ae5-8fa9-9fafd205e455"),
        UUID.fromString("6e400001-b5a3-f393-e0a9-e50e24dcca9e"),
    )

    fun init(c: Context) {
        ctx = c.applicationContext
        adapter = (ctx.getSystemService(Context.BLUETOOTH_SERVICE) as? BluetoothManager)?.adapter
    }

    private val prefs get() = ctx.getSharedPreferences("mfd", Context.MODE_PRIVATE)

    // ---------------------------------------------------------------- API

    /** Reconnexion au dernier adaptateur utilisé (appelée au lancement). */
    fun autoConnect() {
        if (isLive || gatt != null || stream != null) return
        when (prefs.getString("type", null)) {
            "wifi" -> connectWifi()
            "ble", "classic" -> {
                val a = adapter ?: return
                if (!a.isEnabled) { log("Bluetooth désactivé."); return }
                val mac = prefs.getString("mac", null) ?: return
                connect(a.getRemoteDevice(mac))
            }
        }
    }

    fun startScan() {
        val a = adapter
        if (a == null || !a.isEnabled) { log("Activez le Bluetooth du boîtier / téléphone."); return }
        found.clear()
        // Appareils déjà appairés (adaptateurs Bluetooth classiques)
        a.bondedDevices?.forEach { if (looksLikeOBD(it.name)) found.add(it) }
        val sc = a.bluetoothLeScanner
        log("Recherche d'adaptateurs OBD (5 s)… Contact mis ?")
        try { sc?.startScan(scanCb) } catch (e: Exception) { log("Scan impossible : ${e.message}") }
        main.postDelayed({
            try { sc?.stopScan(scanCb) } catch (_: Exception) {}
            val likely = found.filter { looksLikeOBD(it.name) }
            val list = likely.ifEmpty { found.toList() }
            if (list.isEmpty()) log("Aucun adaptateur trouvé. Contact mis ? S'il est en Wi-Fi, utilisez le bouton Wi-Fi.")
            onDevices?.invoke(list)
        }, 5000)
    }

    private val scanCb = object : ScanCallback() {
        override fun onScanResult(type: Int, r: ScanResult) {
            val d = r.device
            main.post { if (d.name != null && found.none { it.address == d.address }) found.add(d) }
        }
    }

    fun connect(d: BluetoothDevice) {
        disconnect(false)
        userDisconnect = false
        device = d
        // Type DUAL ou CLASSIC appairé : liaison série classique ; sinon Bluetooth LE.
        val classic = d.type == BluetoothDevice.DEVICE_TYPE_CLASSIC ||
            (d.type == BluetoothDevice.DEVICE_TYPE_DUAL && d.bondState == BluetoothDevice.BOND_BONDED)
        prefs.edit().putString("type", if (classic) "classic" else "ble").putString("mac", d.address).apply()
        log("Connexion à ${d.name ?: d.address}…")
        if (classic) connectClassic(d) else connectBle(d, false)
    }

    fun connectWifi(host: String = "192.168.0.10", port: Int = 35000) {
        disconnect(false)
        userDisconnect = false
        prefs.edit().putString("type", "wifi").apply()
        log("Connexion Wi-Fi à $host:$port… (le boîtier doit être sur le Wi-Fi de l'adaptateur)")
        val my = ++session
        io.execute {
            try {
                // Utilise le Wi-Fi même s'il n'a pas Internet (sinon Android passe par la 4G).
                val cm = ctx.getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
                val wifi = cm.allNetworks.firstOrNull {
                    cm.getNetworkCapabilities(it)?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true
                }
                val s = wifi?.socketFactory?.createSocket() ?: Socket()
                s.connect(InetSocketAddress(host, port), 4000)
                startStream(my, s.getInputStream(), s.getOutputStream()) { try { s.close() } catch (_: Exception) {} }
            } catch (e: Exception) {
                main.post {
                    if (my != session) return@post
                    if (host == "192.168.0.10") connectWifi("192.168.1.10", port)
                    else { log("Adaptateur Wi-Fi injoignable : ${e.message}"); disconnect(false) }
                }
            }
        }
    }

    /** forget = true : oublie aussi l'adaptateur (plus de reconnexion automatique). */
    fun disconnect(forget: Boolean) {
        userDisconnect = true
        if (forget) prefs.edit().clear().apply()
        session++
        gatt?.let { try { it.disconnect(); it.close() } catch (_: Exception) {} }
        gatt = null; writeChar = null
        closer?.invoke(); closer = null; stream = null
        resetProtocol()
    }

    // ---------------------------------------------------------------- Bluetooth classique (SPP)

    private fun connectClassic(d: BluetoothDevice) {
        val my = ++session
        io.execute {
            try {
                adapter?.cancelDiscovery()
                val s: BluetoothSocket = d.createRfcommSocketToServiceRecord(SPP)
                s.connect()
                startStream(my, s.inputStream, s.outputStream) { try { s.close() } catch (_: Exception) {} }
            } catch (e: Exception) {
                main.post { if (my == session) { log("Échec Bluetooth classique : ${e.message}"); retryLater() } }
            }
        }
    }

    /** Démarre la lecture d'un flux (classique ou Wi-Fi) sur un fil dédié. */
    private fun startStream(my: Int, input: InputStream, output: OutputStream, close: () -> Unit) {
        main.post {
            if (my != session) { close(); return@post }
            stream = output; closer = close
            log("Connecté.")
            initELM()
        }
        Thread {
            val buf = ByteArray(1024)
            try {
                while (true) {
                    val n = input.read(buf)
                    if (n < 0) break
                    val str = String(buf, 0, n, Charsets.US_ASCII)
                    main.post { if (my == session) received(str) }
                }
            } catch (_: Exception) {}
            main.post { if (my == session) { log("Liaison coupée."); stream = null; closer = null; retryLater() } }
        }.start()
    }

    // ---------------------------------------------------------------- Bluetooth LE

    private fun connectBle(d: BluetoothDevice, auto: Boolean) {
        session++
        gatt = if (android.os.Build.VERSION.SDK_INT >= 23)
            d.connectGatt(ctx, auto, gattCb, BluetoothDevice.TRANSPORT_LE)
        else d.connectGatt(ctx, auto, gattCb)
    }

    private val gattCb = object : BluetoothGattCallback() {
        override fun onConnectionStateChange(g: BluetoothGatt, status: Int, state: Int) {
            main.post {
                if (g != gatt) return@post
                if (state == BluetoothProfile.STATE_CONNECTED) {
                    log("Connecté, préparation…")
                    g.discoverServices()
                } else if (state == BluetoothProfile.STATE_DISCONNECTED) {
                    try { g.close() } catch (_: Exception) {}
                    gatt = null; writeChar = null
                    retryLater()
                }
            }
        }

        override fun onServicesDiscovered(g: BluetoothGatt, status: Int) {
            main.post {
                if (g != gatt) return@post
                val services = g.services.sortedBy { s -> PREFERRED.indexOf(s.uuid).let { if (it < 0) 99 else it } }
                for (s in services) {
                    val n = s.characteristics.firstOrNull {
                        it.properties and (BluetoothGattCharacteristic.PROPERTY_NOTIFY or BluetoothGattCharacteristic.PROPERTY_INDICATE) != 0
                    }
                    val w = s.characteristics.firstOrNull {
                        it.properties and (BluetoothGattCharacteristic.PROPERTY_WRITE or BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE) != 0
                    }
                    if (n != null && w != null) {
                        writeChar = w
                        g.setCharacteristicNotification(n, true)
                        val desc = n.getDescriptor(CCCD)
                        if (desc != null) {
                            val indicate = n.properties and BluetoothGattCharacteristic.PROPERTY_NOTIFY == 0
                            @Suppress("DEPRECATION")
                            desc.value = if (indicate) BluetoothGattDescriptor.ENABLE_INDICATION_VALUE
                                         else BluetoothGattDescriptor.ENABLE_NOTIFICATION_VALUE
                            @Suppress("DEPRECATION")
                            g.writeDescriptor(desc)   // suite dans onDescriptorWrite
                        } else {
                            main.postDelayed({ initELM() }, 300)
                        }
                        return@post
                    }
                }
                log("Cet appareil ne ressemble pas à un ELM327.")
                disconnect(true)
            }
        }

        override fun onDescriptorWrite(g: BluetoothGatt, d: BluetoothGattDescriptor, status: Int) {
            main.postDelayed({ if (g == gatt) initELM() }, 300)
        }

        @Deprecated("Android < 13")
        override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic) {
            @Suppress("DEPRECATION")
            val v = c.value ?: return
            val str = String(v, Charsets.US_ASCII)
            main.post { if (g == gatt) received(str) }
        }

        override fun onCharacteristicChanged(g: BluetoothGatt, c: BluetoothGattCharacteristic, value: ByteArray) {
            val str = String(value, Charsets.US_ASCII)
            main.post { if (g == gatt) received(str) }
        }
    }

    /** Adaptateur éteint (contact coupé) ou hors de portée : on réessaie tout seul. */
    private fun retryLater() {
        val wasUser = userDisconnect
        resetProtocol()
        if (wasUser) return
        log("Adaptateur perdu : reconnexion automatique dès qu'il revient…")
        val type = prefs.getString("type", null)
        val my = session
        main.postDelayed({
            if (my != session || userDisconnect) return@postDelayed
            when (type) {
                "wifi" -> connectWifi()
                "classic" -> device?.let { connectClassic(it) }
                "ble" -> device?.let { connectBle(it, true) }   // auto = true : Android attend qu'il réapparaisse
            }
        }, 3000)
    }

    // ---------------------------------------------------------------- Protocole ELM327

    private fun received(s: String) {
        buffer.append(s)
        if (buffer.contains(">")) finish()
    }

    private fun send(cmd: String, timeoutMs: Long = 1000, done: (String) -> Unit) {
        val data = (cmd + "\r").toByteArray(Charsets.US_ASCII)
        val g = gatt; val w = writeChar; val out = stream
        when {
            out != null -> io.execute { try { out.write(data); out.flush() } catch (_: Exception) {} }
            g != null && w != null -> {
                @Suppress("DEPRECATION")
                w.writeType = if (w.properties and BluetoothGattCharacteristic.PROPERTY_WRITE_NO_RESPONSE != 0)
                    BluetoothGattCharacteristic.WRITE_TYPE_NO_RESPONSE else BluetoothGattCharacteristic.WRITE_TYPE_DEFAULT
                @Suppress("DEPRECATION")
                w.value = data
                @Suppress("DEPRECATION")
                g.writeCharacteristic(w)
            }
            else -> { done(""); return }
        }
        buffer.setLength(0)
        pending = done
        val t = Runnable { finish() }
        timeout = t
        main.postDelayed(t, timeoutMs)
    }

    private fun finish() {
        timeout?.let { main.removeCallbacks(it) }; timeout = null
        val cb = pending; pending = null
        val r = buffer.toString().replace("SEARCHING...", "").replace(Regex("[\r\n>]"), " ").trim()
        cb?.invoke(r)
    }

    private fun initELM() {
        val my = session
        val cmds = listOf("ATZ", "ATE0", "ATL0", "ATS1", "ATH0", "ATAT2", "ATSP6")   // ATSP6 = CAN 500 kb/s (Audi B9)
        fun step(i: Int) {
            if (my != session) return
            if (i == cmds.size) {
                send("0100", 5000) { r ->
                    if (r.contains("41")) readBaro()
                    else {
                        log("Pas de réponse de la voiture, détection automatique du protocole…")
                        send("ATSP0", 2000) { send("0100", 8000) { r2 ->
                            if (r2.contains("41")) readBaro() else log("La voiture ne répond pas (contact mis ?).")
                        } }
                    }
                }
                return
            }
            send(cmds[i], 2500) { r ->
                if (cmds[i] == "ATZ") log("Adaptateur : ${r.ifEmpty { "?" }}")
                step(i + 1)
            }
        }
        step(0)
    }

    private fun readBaro() {
        send("0133", 2000) { r ->
            bytes(r, "33")?.firstOrNull()?.let { baro = it.toDouble() }
            log("OBD prêt (pression atmo ${baro.toInt()} kPa). Données en direct.")
            send("ATSH7E0", 1000) { tryOil(0) }   // requêtes adressées au calculateur moteur
        }
    }

    private fun tryOil(i: Int) {
        if (i >= OIL_KNOWN.size) {
            log("Température d'huile Audi : pas de réponse aux adresses connues.")
            isLive = true; poll(); return
        }
        val did = OIL_KNOWN[i]
        send("22$did", 500) { r ->
            val v = oilFrom(r, did)
            if (v != null) {
                oilDid = did; values["oil"] = v
                log("Température d'huile Audi trouvée (adresse $did) : ${v.toInt()} °C.")
                isLive = true; poll()
            } else tryOil(i + 1)
        }
    }

    private fun oilFrom(r: String, did: String): Double? {
        val h = r.replace(" ", "").uppercase()
        val i = h.indexOf("62$did")
        if (i < 0 || h.length < i + 10) return null
        val raw = h.substring(i + 6, i + 10).toIntOrNull(16) ?: return null
        val v = raw / 10.0 - 273.1
        return if (v > -30 && v < 160) v else null
    }

    private fun poll() {
        if (!isLive) return
        if (queue.isEmpty()) {
            fastPids.filterNot { it in unsupported }.forEach { queue.addLast(it) }
            val slow = slowPids.filterNot { it in unsupported } + listOfNotNull(oilDid?.let { "HUILE" })
            if (slow.isNotEmpty()) queue.addLast(slow[slowIndex++ % slow.size])
            if (queue.isEmpty()) return
        }
        val pid = queue.removeFirst()
        val my = session
        val od = oilDid
        if (pid == "HUILE" && od != null) {
            send("22$od", 500) { r ->
                if (my != session || !isLive) return@send
                oilFrom(r, od)?.let { values["oil"] = it }
                poll()
            }
            return
        }
        send("01" + pid + if (fastReply) "1" else "", 800) { r ->
            if (my != session || !isLive) return@send
            val b = bytes(r, pid)
            when {
                b != null && b.isNotEmpty() -> apply(pid, b.map { it.toDouble() })
                fastReply && r.contains("?") -> { fastReply = false; queue.addFirst(pid) }
                r.contains("NO DATA") || r.contains("?") -> {
                    unsupported.add(pid); log("PID 01$pid non fourni par la voiture.")
                }
            }
            poll()
        }
    }

    private fun apply(pid: String, b: List<Double>) {
        when (pid) {
            "0C" -> if (b.size >= 2) values["rpm"] = (b[0] * 256 + b[1]) / 4
            "0D" -> values["speed"] = b[0]
            "05" -> values["water"] = b[0] - 40
            "0F" -> values["iat"] = b[0] - 40
            "11" -> values["thr"] = b[0] * 100 / 255
            "0B" -> values["boost"] = (b[0] - baro) / 100     // pression collecteur → bar relatif
            "04" -> values["load"] = b[0] * 100 / 255
        }
    }

    private fun resetProtocol() {
        timeout?.let { main.removeCallbacks(it) }; timeout = null
        pending = null
        isLive = false
        unsupported.clear(); queue.clear(); slowIndex = 0; fastReply = true; oilDid = null
    }

    /** "41 0C 1A F8" → [0x1A, 0xF8] */
    fun bytes(resp: String, pid: String): List<Int>? {
        val h = resp.replace(" ", "").uppercase()
        val i = h.indexOf("41$pid")
        if (i < 0) return null
        val out = ArrayList<Int>()
        var j = i + 4
        while (j + 2 <= h.length) {
            val v = h.substring(j, j + 2).toIntOrNull(16) ?: break
            out.add(v); j += 2
        }
        return out
    }

    fun looksLikeOBD(name: String?): Boolean {
        val n = (name ?: "").uppercase()
        return listOf("OBD", "ELM", "VGATE", "ICAR", "VLINK", "V-LINK", "VEEPEAK", "KONNWEI", "CARISTA").any { n.contains(it) }
    }

    private fun log(m: String) { main.post { onLog?.invoke(m) } }
}
