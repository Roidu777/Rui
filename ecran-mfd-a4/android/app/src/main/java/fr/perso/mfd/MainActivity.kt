package fr.perso.mfd

import android.Manifest
import android.annotation.TargetApi
import android.app.Activity
import android.app.ActivityManager
import android.app.AlertDialog
import android.app.ApplicationExitInfo
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.Color
import android.graphics.Rect
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.provider.Settings
import android.speech.tts.TextToSpeech
import android.view.View
import android.view.WindowInsets
import android.view.WindowInsetsController
import android.view.WindowManager
import android.webkit.JavascriptInterface
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebChromeClient
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.FrameLayout
import org.json.JSONObject
import java.util.Locale

/**
 * Affiche index.html en plein écran. La page dialogue elle-même avec l'adaptateur ELM327 (comme la version web) :
 * l'app lui fournit seulement la liaison (Bluetooth LE, Bluetooth classique ou Wi-Fi) via l'objet « MFDAndroid ».
 *
 * Page → app : MFDAndroid.postMessage("ready" | "connect" | "connectWifi" | "disconnect" | "reconnect" | "tx:<commande>"
 *              | "share:<rapport>" | "say:<annonce vocale>" | "autostart")
 * App → page : MFD.scan(en cours, raison), MFD.connecting(), MFD.linkUp(nom), MFD.linkDown(raison), MFD.rx(octets reçus),
 *              MFD.autoStart(possible), MFD.light(), MFD.log(message)
 */
class MainActivity : Activity() {
    private lateinit var web: WebView
    private val main = Handler(Looper.getMainLooper())
    private var ready = false              // la page a fini de démarrer (window.MFD existe)
    private var afterPermission: (() -> Unit)? = null
    private var byUser = false             // autorisation demandée après un appui sur « connecter », pas au lancement
    private var blocked = false            // autorisation refusée pour de bon : Android ne redemandera plus
    private var explained = false          // … et l'écran l'a expliqué : l'appui suivant (RÉESSAYER) ouvre la fiche de l'app
    private var tts: TextToSpeech? = null
    private var rescued = false            // affichage de secours : page dessinée sans la puce graphique
    private val prefs by lazy { getSharedPreferences("mfd", Context.MODE_PRIVATE) }
    private val drawn = Runnable { prefs.edit().remove("drawing").apply() }   // la page s'affiche depuis 15 s : pas de plantage

    /** Bluetooth activé après le lancement (démarrage du boîtier) ou coupé puis remis : la liaison suit. */
    private val bluetoothState = object : BroadcastReceiver() {
        override fun onReceive(c: Context, i: Intent) {
            if (missingPermissions().isNotEmpty()) return
            when (i.getIntExtra(BluetoothAdapter.EXTRA_STATE, -1)) {
                BluetoothAdapter.STATE_ON -> OBD.bluetoothChanged(true)
                BluetoothAdapter.STATE_TURNING_OFF -> OBD.bluetoothChanged(false)
            }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)

        // Version d'essai seulement (jamais dans l'APK livré) : la page peut être pilotée par les tests automatiques.
        if (applicationInfo.flags and ApplicationInfo.FLAG_DEBUGGABLE != 0) WebView.setWebContentsDebuggingEnabled(true)
        web = WebView(this)
        web.setBackgroundColor(Color.BLACK)
        web.settings.javaScriptEnabled = true
        web.settings.domStorageEnabled = true      // réglages, records, seuils d'alerte…
        web.settings.allowFileAccess = true
        web.settings.mediaPlaybackRequiresUserGesture = false   // bip des alertes
        web.settings.textZoom = 100                             // la taille de texte d'Android ne déforme pas l'écran
        web.addJavascriptInterface(Bridge(), "MFDAndroid")
        web.webChromeClient = WebChromeClient()
        web.webViewClient = object : WebViewClient() {
            override fun onPageStarted(view: WebView, url: String, favicon: android.graphics.Bitmap?) { ready = false }

            /** Page arrêtée par Android (mémoire insuffisante) : relancée ; la liaison avec l'adaptateur est gardée. */
            @TargetApi(26)
            override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                ready = false
                main.post { if (!isFinishing) recreate() }
                return true
            }
        }
        setContentView(fullScreen(web))
        hideSystemBars()
        rescueDisplay()
        web.loadUrl("file:///android_asset/index.html")

        OBD.init(this)
        OBD.onData = { s -> js("MFD.rx(${JSONObject.quote(s)})") }
        OBD.onLink = { up, info -> js(if (up) "MFD.linkUp(${JSONObject.quote(info)})" else "MFD.linkDown(${JSONObject.quote(info)})") }
        OBD.onConnecting = { js("MFD.connecting()") }
        OBD.onLog = { m -> js("MFD.log(${JSONObject.quote(m)})") }
        OBD.onScan = { on, why -> js("MFD.scan($on${if (why == null) "" else "," + JSONObject.quote(why)})") }
        OBD.onDevices = { list, sure -> chooseDevice(list, sure) }

        registerReceiver(bluetoothState, IntentFilter(BluetoothAdapter.ACTION_STATE_CHANGED))
        // Au lancement : demande les autorisations Bluetooth (inutiles en Wi-Fi) puis se reconnecte au dernier adaptateur.
        if (OBD.usesWifi) OBD.autoConnect() else withPermissions(false) { OBD.autoConnect() }
    }

    override fun onResume() {
        super.onResume()
        if (ready) sendAutoStart()                 // retour des paramètres Android : réglage peut-être changé
        if (blocked && missingPermissions().isEmpty()) { blocked = false; if (!OBD.isUp && !OBD.isConnecting) search() }
    }

    override fun onStop() {
        super.onStop()
        main.removeCallbacks(drawn); drawn.run()   // app quittée normalement
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) hideSystemBars()
    }

    override fun onDestroy() {
        OBD.onData = null; OBD.onLink = null; OBD.onConnecting = null; OBD.onLog = null; OBD.onScan = null; OBD.onDevices = null
        unregisterReceiver(bluetoothState)
        if (isFinishing) OBD.disconnect(false)   // app fermée : libère l'adaptateur (il reste mémorisé)
        tts?.shutdown(); tts = null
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
                        if (rescued) js("MFD.light()")
                        if (OBD.isUp) js("MFD.linkUp(${JSONObject.quote(OBD.name)})")
                        else if (OBD.isConnecting) js("MFD.connecting()")
                        sendAutoStart()
                    }
                    m == "connect" -> search()
                    m == "connectWifi" -> OBD.connectWifi()
                    m == "disconnect" -> OBD.disconnect(true)
                    m == "reconnect" -> OBD.reconnect()
                    m.startsWith("share:") -> share(m.substring(6))
                    m.startsWith("say:") -> say(m.substring(4))
                    m == "autostart" -> open(Settings.ACTION_MANAGE_OVERLAY_PERMISSION)
                }
            }
        }
    }

    // ---------------------------------------------------------------- Recherche d'un adaptateur

    /** Bouton « connecter » : autorisations, Bluetooth allumé (Android le propose), puis recherche. */
    private fun search() = withPermissions(true) {
        when (OBD.bluetoothOn) {
            true -> OBD.startScan()
            false -> try { @Suppress("DEPRECATION") startActivityForResult(Intent(BluetoothAdapter.ACTION_REQUEST_ENABLE), 2) }
                     catch (e: Exception) { notFound(BT_OFF) }
            null -> notFound("Cet appareil n'a pas de Bluetooth utilisable.\n\nAvec un adaptateur OBD Wi-Fi : rejoignez son Wi-Fi " +
                "dans les paramètres Android, puis RÉGLAGES → CONNEXION WI-FI.")
        }
    }

    @Deprecated("Réponse à la demande d'allumer le Bluetooth")
    override fun onActivityResult(code: Int, result: Int, data: Intent?) {
        @Suppress("DEPRECATION")
        super.onActivityResult(code, result, data)
        if (code == 2) { if (result == RESULT_OK) OBD.startScan() else notFound(BT_OFF) }
    }

    private fun notFound(why: String) { OBD.onScan?.invoke(false, why) }

    // ---------------------------------------------------------------- Ouverture au démarrage du boîtier

    /** Android 10 et plus : une app ne s'ouvre toute seule que si elle peut s'afficher par-dessus les autres. */
    private fun sendAutoStart() = js("MFD.autoStart(${Build.VERSION.SDK_INT < 29 || Settings.canDrawOverlays(this)})")

    /** Page des paramètres Android qui concerne MFD (la page demandée, sinon la fiche de l'app). */
    private fun open(page: String) {
        for (p in listOf(page, Settings.ACTION_APPLICATION_DETAILS_SETTINGS))
            try { startActivity(Intent(p, Uri.parse("package:$packageName"))); return } catch (_: Exception) {}
    }

    /** Envoi du rapport technique par e-mail, messagerie… */
    private fun share(text: String) {
        val i = Intent(Intent.ACTION_SEND).setType("text/plain")
            .putExtra(Intent.EXTRA_SUBJECT, "Rapport MFD A4").putExtra(Intent.EXTRA_TEXT, text)
        try { startActivity(Intent.createChooser(i, "Envoyer le rapport")) }
        catch (e: Exception) { js("MFD.log(${JSONObject.quote("Partage impossible : ${e.message}")})") }
    }

    /** Annonce vocale d'une alerte de température (la page web n'a pas de voix dans une app Android). */
    private fun say(text: String) {
        val voice = tts
        if (voice != null) { voice.speak(text, TextToSpeech.QUEUE_FLUSH, null, "mfd"); return }
        tts = TextToSpeech(this) { status ->
            if (status == TextToSpeech.SUCCESS) { tts?.language = Locale.FRENCH; tts?.speak(text, TextToSpeech.QUEUE_FLUSH, null, "mfd") }
            else { tts = null; js("MFD.log(${JSONObject.quote("Aucune voix installée sur cet appareil Android.")})") }
        }
    }

    /** sure = false : rien ne ressemble à un adaptateur OBD, on montre donc tous les appareils en vue, en le disant. */
    private fun chooseDevice(list: List<BluetoothDevice>, sure: Boolean) {
        if (isFinishing) return
        AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Dialog_Alert)
            .setTitle(if (sure) "Adaptateur OBD" else "Aucun adaptateur OBD reconnu. Est-il dans cette liste, sous un autre nom ?")
            .setItems(list.map { OBD.label(it) }.toTypedArray()) { _, i -> OBD.connect(list[i]) }
            .setNegativeButton(if (sure) "Annuler" else "Non") { _, _ -> if (!sure) notFound(OBD.whyNotFound()) }
            .show()
    }

    // ---------------------------------------------------------------- Autorisations Bluetooth

    private fun neededPermissions(): Array<String> =
        if (Build.VERSION.SDK_INT >= 31) arrayOf(Manifest.permission.BLUETOOTH_SCAN, Manifest.permission.BLUETOOTH_CONNECT)
        else arrayOf(Manifest.permission.ACCESS_FINE_LOCATION)

    private fun missingPermissions() = neededPermissions().filter { checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }

    /** user : demandé par un appui sur « connecter » ; un refus est alors expliqué à l'écran, pas seulement dans le journal. */
    private fun withPermissions(user: Boolean, action: () -> Unit) {
        val missing = missingPermissions()
        if (missing.isEmpty()) { action(); return }
        if (user && blocked) {
            if (explained) { explained = false; open(Settings.ACTION_APPLICATION_DETAILS_SETTINGS) } else refused(true)
            return
        }
        afterPermission = action; byUser = user
        requestPermissions(missing.toTypedArray(), 1)
    }

    override fun onRequestPermissionsResult(code: Int, perms: Array<out String>, results: IntArray) {
        super.onRequestPermissionsResult(code, perms, results)
        val action = afterPermission; afterPermission = null
        if (results.isNotEmpty() && results.all { it == PackageManager.PERMISSION_GRANTED }) { action?.invoke(); return }
        blocked = results.isNotEmpty() && missingPermissions().any { !shouldShowRequestPermissionRationale(it) }
        refused(byUser)
    }

    private fun refused(user: Boolean) {
        val what = if (Build.VERSION.SDK_INT >= 31) "Appareils à proximité" else "Position"
        val m = "Autorisation « $what » refusée : sans elle, Android ne laisse pas MFD chercher l'adaptateur." +
            if (blocked) "\n\nRÉESSAYER ouvre la fiche de l'app : Autorisations → $what → Autoriser." else ""
        if (user) { explained = blocked; notFound(m) } else main.postDelayed({ js("MFD.log(${JSONObject.quote(m)})") }, 500)
    }

    // ---------------------------------------------------------------- Affichage de secours

    /**
     * Un composant web jamais mis à jour (constaté : la version 74 d'Android 10) peut faire planter l'app en dessinant la page
     * avec la puce graphique. Si le lancement précédent a fini ainsi, la page est dessinée sans elle : moins fluide, mais stable.
     * Une mise à jour du composant web redonne sa chance à l'affichage normal.
     */
    private fun rescueDisplay() {
        val version = web.settings.userAgentString.substringAfter("Chrome/", "?").substringBefore(' ')
        val last = (prefs.getString("drawing", null) ?: "").split('/')     // resté là : le lancement précédent n'a pas tenu 15 s
        if (last.size == 2 && last[0] == version && crashed(last[1].toInt()))
            prefs.edit().putString("rescue", version).remove("drawing").commit()
        rescued = prefs.getString("rescue", null) == version
        if (rescued) web.setLayerType(View.LAYER_TYPE_SOFTWARE, null)
        else { prefs.edit().putString("drawing", "$version/${Process.myPid()}").commit(); main.postDelayed(drawn, 15000) }
    }

    /** Ce lancement a-t-il planté, ou a-t-il été coupé autrement (boîtier éteint avec le contact, arrêt demandé) ? */
    private fun crashed(pid: Int): Boolean = try {
        if (Build.VERSION.SDK_INT >= 30) (getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager)
            .getHistoricalProcessExitReasons(null, pid, 1).any {
                it.reason == ApplicationExitInfo.REASON_CRASH_NATIVE || (it.reason == ApplicationExitInfo.REASON_SIGNALED && it.status != 9) }
        else Runtime.getRuntime().exec(arrayOf("logcat", "-d", "-s", "libc:F"))      // journal d'Android, limité à celui de l'app
            .inputStream.bufferedReader().useLines { l -> l.any { " $pid " in it && "Fatal signal" in it } }
    } catch (_: Exception) { false }

    // ---------------------------------------------------------------- Plein écran

    /** La page occupe tout l'écran, sauf ce qu'Android y garde : encoche, barre impossible à cacher, clavier. */
    private fun fullScreen(page: View): View {
        if (Build.VERSION.SDK_INT >= 28) window.attributes = window.attributes.apply {
            layoutInDisplayCutoutMode = WindowManager.LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
        if (Build.VERSION.SDK_INT >= 30) window.setDecorFitsSystemWindows(false)
        return FrameLayout(this).apply {
            setBackgroundColor(Color.BLACK)
            addView(page)
            setOnApplyWindowInsetsListener { v, i ->
                val r = kept(i)
                v.setPadding(r.left, r.top, r.right, r.bottom)
                @Suppress("DEPRECATION")
                if (Build.VERSION.SDK_INT >= 30) WindowInsets.CONSUMED else i.consumeSystemWindowInsets()
            }
        }
    }

    private fun kept(i: WindowInsets): Rect {
        if (Build.VERSION.SDK_INT >= 30) {
            val k = i.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout() or WindowInsets.Type.ime())
            return Rect(k.left, k.top, k.right, k.bottom)
        }
        @Suppress("DEPRECATION")
        val r = Rect(i.systemWindowInsetLeft, i.systemWindowInsetTop, i.systemWindowInsetRight, i.systemWindowInsetBottom)
        if (Build.VERSION.SDK_INT >= 28) i.displayCutout?.let {
            r.set(maxOf(r.left, it.safeInsetLeft), maxOf(r.top, it.safeInsetTop), maxOf(r.right, it.safeInsetRight), maxOf(r.bottom, it.safeInsetBottom))
        }
        return r
    }

    private fun hideSystemBars() {
        if (Build.VERSION.SDK_INT >= 30) {
            window.insetsController?.let {
                it.hide(WindowInsets.Type.systemBars())
                it.systemBarsBehavior = WindowInsetsController.BEHAVIOR_SHOW_TRANSIENT_BARS_BY_SWIPE
            }
        } else {
            @Suppress("DEPRECATION")
            window.decorView.systemUiVisibility = (View.SYSTEM_UI_FLAG_IMMERSIVE_STICKY or View.SYSTEM_UI_FLAG_FULLSCREEN
                or View.SYSTEM_UI_FLAG_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_LAYOUT_HIDE_NAVIGATION or View.SYSTEM_UI_FLAG_LAYOUT_FULLSCREEN)
        }
    }
}

private const val BT_OFF = "Le Bluetooth est éteint. Allumez-le dans les paramètres Android, puis réessayez."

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
