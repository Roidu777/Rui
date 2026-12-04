package fr.perso.mfd

import android.Manifest
import android.app.Activity
import android.app.AlertDialog
import android.bluetooth.BluetoothDevice
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.webkit.JavascriptInterface
import android.webkit.WebView
import android.webkit.WebViewClient
import org.json.JSONObject

/**
 * Affiche index.html en plein écran. La page dialogue elle-même avec l'adaptateur ELM327 (comme la version web) :
 * l'app lui fournit seulement la liaison (Bluetooth LE, Bluetooth classique ou Wi-Fi) via l'objet « MFDAndroid ».
 *
 * Page → app : MFDAndroid.postMessage("ready" | "connect" | "connectWifi" | "disconnect" | "reconnect" | "tx:<commande>")
 * App → page : MFD.connecting(), MFD.linkUp(nom), MFD.linkDown(raison), MFD.rx(octets reçus), MFD.log(message)
 */
class MainActivity : Activity() {
    private lateinit var web: WebView
    private val main = Handler(Looper.getMainLooper())
    private var ready = false              // la page a fini de démarrer (window.MFD existe)
    private var afterPermission: (() -> Unit)? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        web = WebView(this)
        web.setBackgroundColor(Color.BLACK)
        web.settings.javaScriptEnabled = true
        web.settings.domStorageEnabled = true      // réglages, records, seuils d'alerte…
        web.settings.allowFileAccess = true
        web.settings.mediaPlaybackRequiresUserGesture = false   // bip des alertes
        web.addJavascriptInterface(Bridge(), "MFDAndroid")
        web.webViewClient = object : WebViewClient() {
            override fun onPageStarted(view: WebView, url: String, favicon: android.graphics.Bitmap?) { ready = false }
        }
        setContentView(web)
        web.loadUrl("file:///android_asset/index.html")

        OBD.init(this)
        OBD.onData = { s -> js("MFD.rx(${JSONObject.quote(s)})") }
        OBD.onLink = { up, info -> js(if (up) "MFD.linkUp(${JSONObject.quote(info)})" else "MFD.linkDown(${JSONObject.quote(info)})") }
        OBD.onConnecting = { js("MFD.connecting()") }
        OBD.onLog = { m -> js("MFD.log(${JSONObject.quote(m)})") }
        OBD.onDevices = { list -> chooseDevice(list) }

        // Au lancement : demande les autorisations Bluetooth puis se reconnecte au dernier adaptateur.
        withPermissions { OBD.autoConnect() }
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) hideSystemBars()
    }

    override fun onDestroy() {
        OBD.onData = null; OBD.onLink = null; OBD.onConnecting = null; OBD.onLog = null; OBD.onDevices = null
        if (isFinishing) OBD.disconnect(false)   // app fermée : libère l'adaptateur (il reste mémorisé)
        web.destroy()
        super.onDestroy()
    }

    @Deprecated("Bouton retour : on reste sur le tableau de bord")
    override fun onBackPressed() { moveTaskToBack(true) }

    private fun js(code: String) {
        if (ready) web.evaluateJavascript(code, null)
    }

    /** Messages envoyés par la page. */
    inner class Bridge {
        @JavascriptInterface
        fun postMessage(m: String) {
            main.post {
                when {
                    m.startsWith("tx:") -> OBD.write(m.substring(3))
                    m == "ready" -> {           // page (re)chargée : on lui redonne l'état de la liaison
                        ready = true
                        if (OBD.isUp) js("MFD.linkUp(${JSONObject.quote(OBD.name)})")
                        else if (OBD.isConnecting) js("MFD.connecting()")
                    }
                    m == "connect" -> withPermissions { OBD.startScan() }
                    m == "connectWifi" -> OBD.connectWifi()
                    m == "disconnect" -> OBD.disconnect(true)
                    m == "reconnect" -> OBD.reconnect()
                }
            }
        }
    }

    private fun chooseDevice(list: List<BluetoothDevice>) {
        if (list.isEmpty() || isFinishing) return
        val names = list.map {
            @Suppress("MissingPermission")
            (it.name ?: it.address)
        }.toTypedArray()
        AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
            .setTitle("Adaptateur OBD")
            .setItems(names) { _, i -> OBD.connect(list[i]) }
            .setNegativeButton("Annuler", null)
            .show()
    }

    // ---------------------------------------------------------------- Autorisations Bluetooth

    private fun neededPermissions(): Array<String> =
        if (Build.VERSION.SDK_INT >= 31) arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
        else arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)

    private fun withPermissions(action: () -> Unit) {
        if (Build.VERSION.SDK_INT < 23) { action(); return }
        val missing = neededPermissions().filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }
        if (missing.isEmpty()) { action(); return }
        afterPermission = action
        requestPermissions(missing.toTypedArray(), 1)
    }

    override fun onRequestPermissionsResult(code: Int, perms: Array<out String>, results: IntArray) {
        super.onRequestPermissionsResult(code, perms, results)
        val action = afterPermission; afterPermission = null
        if (results.isNotEmpty() && results.all { it == PackageManager.PERMISSION_GRANTED }) action?.invoke()
        else {
            val m = "Autorisation Bluetooth refusée : autorisez « Appareils à proximité » pour MFD dans les paramètres Android."
            main.postDelayed({ js("MFD.log(${JSONObject.quote(m)})") }, 500)
        }
    }

    // ---------------------------------------------------------------- Plein écran

    private fun hideSystemBars() {
        if (Build.VERSION.SDK_INT >= 30) {
            window.insetsController?.let {
                it.hide(WindowInsets.Type.statusBars() or WindowInsets.Type.navigationBars())
                it.systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            }
        } else {
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility = (View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or View.SYSTEM_UI_FLAG_FULLSCREEN
                or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_LAYOUT_STABLE
                or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN)
        }
    }
}

/** Lance le tableau de bord au démarrage du boîtier. */
class BootReceiver : BroadcastReceiver() {
    override fun onReceive(c: Context, i: Intent) {
        if (i.action != Intent.ACTION_BOOT_COMPLETED) return
        try {
            c.startActivity(Intent(c, MainActivity::class.java).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        } catch (_: Exception) {
            // Android 10+ peut bloquer : autoriser « Afficher par-dessus les autres applis » pour MFD.
        }
    }
}
