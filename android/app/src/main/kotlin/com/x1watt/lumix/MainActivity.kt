package com.x1watt.lumix

import android.Manifest
import android.content.BroadcastReceiver
import android.content.ContentValues
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.location.LocationManager
import android.net.ConnectivityManager
import android.net.Uri
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiManager
import android.net.wifi.WifiNetworkSpecifier
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.os.storage.StorageManager
import android.provider.DocumentsContract
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/**
 * The `lumix/device` channel: joining the camera's hotspot, keeping this
 * app's traffic on it (it has no internet, so Android would otherwise send
 * it over mobile data), and putting downloaded files in the gallery.
 */
class MainActivity : FlutterActivity() {
    private val main = Handler(Looper.getMainLooper())
    private val io = Executors.newSingleThreadExecutor()
    private var callback: ConnectivityManager.NetworkCallback? = null
    private lateinit var direct: Direct
    private lateinit var updater: Updater

    private val cm get() = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        direct = Direct(this)
        updater = Updater(this, io)
        EventChannel(flutterEngine.dartExecutor.binaryMessenger, "lumix/direct")
            .setStreamHandler(direct)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "lumix/device")
            .setMethodCallHandler { call, result ->
                if (direct.handle(call, result)) return@setMethodCallHandler
                when (call.method) {
                    "appVersion" -> result.success(updater.version)
                    "installApk" -> updater.install(call.argument<String>("path") ?: "", result)
                    "scanWifi" -> scanWifi(result)
                    "joinCamera" -> joinCamera(call, result)
                    "useCurrentWifi" -> result.success(useCurrentWifi())
                    "leaveCamera" -> { leaveCamera(); result.success(null) }
                    "keep" -> keep(call, result)
                    "pickFolder" -> pickFolder(result)
                    "folderLabel" -> result.success(
                        runCatching { folderLabel(Uri.parse(call.argument<String>("folder"))) }.getOrNull())
                    else -> result.notImplemented()
                }
            }
    }

    override fun onDestroy() {
        if (::direct.isInitialized) direct.stop()
        if (::updater.isInitialized) updater.stop()
        leaveCamera()
        super.onDestroy()
    }

    // ---- the list of nearby Wi-Fi networks ----

    private var scanResult: MethodChannel.Result? = null
    private val scanPermissionCode = 7

    // Scan results need the location permission on every Android version.
    private val scanPermission = Manifest.permission.ACCESS_FINE_LOCATION

    /**
     * Nearby networks: [{ssid, level, secure, freq}], strongest first, one per
     * name. Asks for the permission first if needed. A fresh scan is started;
     * Android limits how often, so the last results are used when it refuses.
     * Errors: "denied" (permission refused), "location_off" (no results
     * with Location switched off).
     */
    private fun scanWifi(result: MethodChannel.Result) {
        if (scanResult != null) return result.error("busy", "a scan is running", null)
        scanResult = result
        if (checkSelfPermission(scanPermission) != PackageManager.PERMISSION_GRANTED) {
            requestPermissions(arrayOf(scanPermission, Manifest.permission.ACCESS_COARSE_LOCATION), scanPermissionCode)
            return
        }
        startScan()
    }

    override fun onRequestPermissionsResult(code: Int, perms: Array<out String>, grants: IntArray) {
        super.onRequestPermissionsResult(code, perms, grants)
        if (code == direct.permissionCode) return direct.onPermissions()
        if (code != scanPermissionCode) return
        // Only "approximate" granted is not enough for scan results.
        if (checkSelfPermission(scanPermission) == PackageManager.PERMISSION_GRANTED) startScan()
        else finishScan(error = "denied")
    }

    private fun startScan() {
        // With Location switched off Android returns an empty list, silently.
        val lm = getSystemService(Context.LOCATION_SERVICE) as LocationManager
        if (!lm.isLocationEnabled) return finishScan(error = "location_off")
        val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
        val receiver = object : BroadcastReceiver() {
            override fun onReceive(c: Context, i: Intent) {
                runCatching { unregisterReceiver(this) }
                finishScan()
            }
        }
        registerReceiver(receiver, IntentFilter(WifiManager.SCAN_RESULTS_AVAILABLE_ACTION))
        @Suppress("DEPRECATION")
        val started = wifi.startScan()
        if (!started) {
            // Throttled (four scans in two minutes): the last results stand.
            runCatching { unregisterReceiver(receiver) }
            finishScan()
            return
        }
        // A scan normally answers within a few seconds; never wait longer.
        main.postDelayed({
            if (scanResult != null) {
                runCatching { unregisterReceiver(receiver) }
                finishScan()
            }
        }, 10_000)
    }

    private fun finishScan(error: String? = null) {
        val result = scanResult ?: return
        scanResult = null
        if (error != null) return result.error(error, error, null)
        try {
            val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
            val best = HashMap<String, android.net.wifi.ScanResult>()
            for (r in wifi.scanResults) {
                @Suppress("DEPRECATION")
                val name = r.SSID ?: continue
                if (name.isEmpty()) continue
                val prev = best[name]
                if (prev == null || r.level > prev.level) best[name] = r
            }
            val list = best.values.sortedByDescending { it.level }.map {
                @Suppress("DEPRECATION")
                mapOf(
                    "ssid" to it.SSID,
                    "level" to it.level,
                    "freq" to it.frequency,
                    "secure" to listOf("WPA", "WEP", "SAE", "PSK").any { k -> it.capabilities.contains(k) },
                )
            }
            result.success(list)
        } catch (e: SecurityException) {
            result.error("denied", e.message, null)
        }
    }

    // ---- joining the camera ----

    /** Asks Android for the camera's Wi-Fi; it shows its own dialog the first time. */
    private fun joinCamera(call: MethodCall, result: MethodChannel.Result) {
        val ssid = call.argument<String>("ssid") ?: ""
        val password = call.argument<String>("password") ?: ""
        leaveCamera()
        val spec = WifiNetworkSpecifier.Builder().setSsid(ssid).apply {
            if (password.isNotEmpty()) setWpa2Passphrase(password)
        }.build()
        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .removeCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET)
            .setNetworkSpecifier(spec)
            .build()
        var answered = false
        val cb = object : ConnectivityManager.NetworkCallback() {
            override fun onAvailable(network: Network) {
                cm.bindProcessToNetwork(network)
                main.post { if (!answered) { answered = true; result.success(true) } }
            }
            override fun onUnavailable() {
                main.post { if (!answered) { answered = true; result.success(false) } }
            }
            override fun onLost(network: Network) {
                cm.bindProcessToNetwork(null)
            }
        }
        callback = cb
        // Android gives up by itself after the timeout and calls onUnavailable.
        cm.requestNetwork(request, cb, 60_000)
    }

    /** The phone already joined the camera in the system settings: use that Wi-Fi. */
    private fun useCurrentWifi(): Boolean {
        for (n in cm.allNetworks) {
            val caps = cm.getNetworkCapabilities(n) ?: continue
            if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI)) {
                return cm.bindProcessToNetwork(n)
            }
        }
        return false
    }

    private fun leaveCamera() {
        cm.bindProcessToNetwork(null)
        callback?.let { runCatching { cm.unregisterNetworkCallback(it) } }
        callback = null
    }

    // ---- the folder photos go to ----

    private var folderResult: MethodChannel.Result? = null
    private val folderCode = 8

    /**
     * Android's own folder chooser (phone storage, memory cards, USB
     * drives). The app keeps the right to write there across restarts.
     * Answers {uri, label}, or null when the person backed out.
     */
    private fun pickFolder(result: MethodChannel.Result) {
        if (folderResult != null) return result.error("busy", "the chooser is open", null)
        folderResult = result
        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT_TREE).addFlags(
            Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION or
                Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION)
        try {
            startActivityForResult(intent, folderCode)
        } catch (e: Exception) {
            folderResult = null
            result.error("picker", e.message, null)
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != folderCode) return
        val result = folderResult ?: return
        folderResult = null
        val uri = data?.data
        if (resultCode != RESULT_OK || uri == null) return result.success(null)
        try {
            contentResolver.takePersistableUriPermission(
                uri, Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION)
            result.success(mapOf("uri" to uri.toString(), "label" to folderLabel(uri)))
        } catch (e: Exception) {
            result.error("picker", e.message, null)
        }
    }

    /** "Memory card/DCIM/Lumix" from a chosen folder's address. */
    private fun folderLabel(tree: Uri): String {
        val id = DocumentsContract.getTreeDocumentId(tree) // primary:DCIM/Lumix, 1A2B-3C4D:Photos
        val volume = id.substringBefore(':')
        val path = id.substringAfter(':', "")
        val sm = getSystemService(Context.STORAGE_SERVICE) as StorageManager
        val name = if (volume == "primary") "Phone storage" else
            sm.storageVolumes.firstOrNull { it.uuid.equals(volume, ignoreCase = true) }
                ?.getDescription(this) ?: "Memory card"
        return if (path.isEmpty()) name else "$name/$path"
    }

    /** Writes a downloaded file into the chosen folder. */
    private fun keepInFolder(folder: String, path: String, name: String): String {
        val tree = Uri.parse(folder)
        val label = folderLabel(tree)
        try {
            val dir = DocumentsContract.buildDocumentUriUsingTree(tree, DocumentsContract.getTreeDocumentId(tree))
            // The type that goes with the name's ending, so Android keeps the
            // name as it is (it appends an ending when the two disagree).
            val ext = name.substringAfterLast('.', "").lowercase()
            val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "application/octet-stream"
            val doc = DocumentsContract.createDocument(contentResolver, dir, mime, name)
                ?: throw IllegalStateException("no file")
            val out = contentResolver.openOutputStream(doc) ?: throw IllegalStateException("no file")
            out.use { o -> File(path).inputStream().use { it.copyTo(o) } }
            val saved = DocumentsContract.getDocumentId(doc).substringAfterLast('/').substringAfterLast(':')
            return "$label/$saved"
        } catch (e: Exception) {
            throw IllegalStateException(
                "Could not write to $label. Is the memory card in? Choose the folder again in Settings.", e)
        }
    }

    /**
     * Copies a downloaded file to where photos are kept, off the main
     * thread: the chosen folder, or the gallery when none was chosen.
     */
    private fun keep(call: MethodCall, result: MethodChannel.Result) {
        val path = call.argument<String>("path") ?: return result.error("args", "no path", null)
        val name = call.argument<String>("name") ?: File(path).name
        val mime = call.argument<String>("mime") ?: "image/jpeg"
        val video = call.argument<Boolean>("video") ?: false
        val taken = call.argument<Number>("taken")?.toLong()
        val chosen = call.argument<String>("folder")
        io.execute {
            try {
                if (!chosen.isNullOrEmpty()) {
                    val where = keepInFolder(chosen, path, name)
                    main.post { result.success(where) }
                    return@execute
                }
                val collection = if (video) MediaStore.Video.Media.EXTERNAL_CONTENT_URI
                                 else MediaStore.Images.Media.EXTERNAL_CONTENT_URI
                val folder = (if (video) Environment.DIRECTORY_MOVIES else Environment.DIRECTORY_PICTURES) + "/Lumix"
                val values = ContentValues().apply {
                    put(MediaStore.MediaColumns.DISPLAY_NAME, name)
                    put(MediaStore.MediaColumns.MIME_TYPE, mime)
                    put(MediaStore.MediaColumns.RELATIVE_PATH, folder)
                    put(MediaStore.MediaColumns.IS_PENDING, 1)
                    if (taken != null) put(MediaStore.MediaColumns.DATE_TAKEN, taken)
                }
                val uri = contentResolver.insert(collection, values)
                    ?: throw IllegalStateException("the gallery refused $name")
                contentResolver.openOutputStream(uri).use { out ->
                    File(path).inputStream().use { it.copyTo(out!!) }
                }
                values.clear()
                values.put(MediaStore.MediaColumns.IS_PENDING, 0)
                contentResolver.update(uri, values, null, null)
                main.post { result.success("$folder/$name") }
            } catch (e: Exception) {
                main.post { result.error("keep", e.message, null) }
            }
        }
    }
}
