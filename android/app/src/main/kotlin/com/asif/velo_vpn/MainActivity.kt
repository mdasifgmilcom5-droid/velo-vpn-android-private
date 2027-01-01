package com.asif.velo_vpn

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.net.VpnService
import android.provider.Settings
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.Base64
import com.wireguard.android.backend.GoBackend
import com.wireguard.android.backend.Tunnel
import com.wireguard.config.Config
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.BufferedReader
import java.io.File
import java.io.StringReader
import java.security.KeyStore
import java.security.MessageDigest
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec
import kotlin.concurrent.thread

// VeloVPN: real WireGuard tunnel. A server config must exist for the chosen
// country (owner provisioning URL or one-time .conf import); never fakes connected.
class MainActivity : FlutterActivity() {
    private val backend by lazy { GoBackend(applicationContext) }
    @Volatile private var tunnelState: Tunnel.State = Tunnel.State.DOWN
    private val tunnel = object : Tunnel {
        override fun getName(): String = "velo"
        override fun onStateChange(newState: Tunnel.State) { tunnelState = newState }
    }
    private var pendingImport: MethodChannel.Result? = null
    private var pendingImportAccount: String = "SG"
    private var pendingConnect: MethodChannel.Result? = null
    private var pendingConnectAccount: String = "SG"

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "velo/vpn")
            .setMethodCallHandler { call, result ->
                val account = call.argument<String>("account") ?: "SG"
                when (call.method) {
                    "status" -> result.success(statusMap(account))
                    "connect" -> connect(account, result)
                    "disconnect" -> thread {
                        try {
                            backend.setState(tunnel, Tunnel.State.DOWN, null)
                            tunnelState = Tunnel.State.DOWN
                            runOnUiThread { result.success(statusMap(account)) }
                        } catch (e: Exception) {
                            runOnUiThread { result.error("VPN_ERROR", e.message ?: "Disconnect failed", null) }
                        }
                    }
                    "importConfig" -> {
                        pendingImport = result; pendingImportAccount = account
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE); type = "*/*"
                        }
                        startActivityForResult(intent, REQ_IMPORT)
                    }
                    "saveConfig" -> {
                        val text = call.argument<String>("config") ?: ""
                        thread {
                            try {
                                Config.parse(BufferedReader(StringReader(text)))
                                saveConfig(account, text)
                                runOnUiThread { result.success(statusMap(account)) }
                            } catch (e: Exception) {
                                runOnUiThread { result.error("BAD_CONFIG", "Invalid WireGuard config: ${e.message}", null) }
                            }
                        }
                    }
                    "deleteConfig" -> { configFile(account).delete(); result.success(statusMap(account)) }
                    "openSettings" -> {
                        try { startActivity(Intent(Settings.ACTION_VPN_SETTINGS)) }
                        catch (e: Exception) { startActivity(Intent(Settings.ACTION_SETTINGS)) }
                        result.success(true)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun connect(account: String, result: MethodChannel.Result) {
        val text = try { loadConfig(account) } catch (e: Exception) {
            result.error("VPN_ERROR", "Saved config could not be read", null); return
        }
        if (text == null) { result.error("NO_CONFIG", "No server config for this country yet", null); return }
        val intent = VpnService.prepare(this)
        if (intent != null) {
            pendingConnect = result; pendingConnectAccount = account
            startActivityForResult(intent, REQ_CONNECT); return
        }
        doConnect(text, account, result)
    }

    private fun doConnect(text: String, account: String, result: MethodChannel.Result) {
        thread {
            try {
                val config = Config.parse(BufferedReader(StringReader(text)))
                tunnelState = backend.setState(tunnel, Tunnel.State.UP, config)
                runOnUiThread { result.success(statusMap(account)) }
            } catch (e: Exception) {
                tunnelState = Tunnel.State.DOWN
                runOnUiThread { result.error("VPN_ERROR", e.message ?: "VPN connect failed", null) }
            }
        }
    }

    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        when (requestCode) {
            REQ_CONNECT -> {
                val result = pendingConnect; pendingConnect = null
                if (result == null) return
                if (resultCode != Activity.RESULT_OK) {
                    result.error("VPN_DENIED", "VPN permission was not granted", null); return
                }
                val text = loadConfig(pendingConnectAccount)
                if (text == null) result.error("NO_CONFIG", "No server config for this country yet", null)
                else doConnect(text, pendingConnectAccount, result)
            }
            REQ_IMPORT -> {
                val result = pendingImport; pendingImport = null
                if (result == null) return
                val uri: Uri? = data?.data
                if (resultCode != Activity.RESULT_OK || uri == null) {
                    result.success(statusMap(pendingImportAccount) + mapOf("cancelled" to true)); return
                }
                thread {
                    try {
                        val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() }
                            ?: throw IllegalStateException("Could not open the file")
                        if (bytes.size > 65536) throw IllegalStateException("Config file is too large")
                        val text = String(bytes, Charsets.UTF_8)
                        Config.parse(BufferedReader(StringReader(text)))
                        saveConfig(pendingImportAccount, text)
                        runOnUiThread { result.success(statusMap(pendingImportAccount)) }
                    } catch (e: Exception) {
                        runOnUiThread { result.error("BAD_CONFIG", "Not a valid WireGuard .conf file: ${e.message}", null) }
                    }
                }
            }
        }
    }

    private fun statusMap(account: String): Map<String, Any?> {
        val text = try { loadConfig(account) } catch (e: Exception) { null }
        var endpoint: String? = null
        if (text != null) endpoint =
            Regex("(?im)^\\s*Endpoint\\s*=\\s*(.+)$").find(text)?.groupValues?.get(1)?.trim()
        val state = try { backend.getState(tunnel) } catch (e: Exception) { tunnelState }
        tunnelState = state
        return mapOf(
            "hasConfig" to (text != null),
            "connected" to (state == Tunnel.State.UP),
            "state" to state.name.lowercase(),
            "endpoint" to endpoint,
            "rxBytes" to android.net.TrafficStats.getTotalRxBytes(),
            "txBytes" to android.net.TrafficStats.getTotalTxBytes(),
        )
    }

    private fun configFile(account: String): File {
        val hash = MessageDigest.getInstance("SHA-256")
            .digest(account.lowercase().toByteArray(Charsets.UTF_8))
            .joinToString("") { "%02x".format(it) }
        val dir = File(filesDir, "vpn").apply { mkdirs() }
        return File(dir, "$hash.bin")
    }

    private fun secretKey(): SecretKey {
        val ks = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        (ks.getEntry("velo_vpn_key", null) as? KeyStore.SecretKeyEntry)?.let { return it.secretKey }
        val gen = KeyGenerator.getInstance(KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore")
        gen.init(KeyGenParameterSpec.Builder("velo_vpn_key",
            KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
            .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
            .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        return gen.generateKey()
    }

    private fun saveConfig(account: String, text: String) {
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.ENCRYPT_MODE, secretKey())
        val stored = Base64.encodeToString(cipher.iv, Base64.NO_WRAP) + "\n" +
            Base64.encodeToString(cipher.doFinal(text.toByteArray(Charsets.UTF_8)), Base64.NO_WRAP)
        configFile(account).writeText(stored)
    }

    private fun loadConfig(account: String): String? {
        val f = configFile(account)
        if (!f.exists()) return null
        val parts = f.readText().trim().split("\n")
        if (parts.size != 2) return null
        val cipher = Cipher.getInstance("AES/GCM/NoPadding")
        cipher.init(Cipher.DECRYPT_MODE, secretKey(),
            GCMParameterSpec(128, Base64.decode(parts[0], Base64.NO_WRAP)))
        return String(cipher.doFinal(Base64.decode(parts[1], Base64.NO_WRAP)), Charsets.UTF_8)
    }

    companion object { private const val REQ_IMPORT = 2002; private const val REQ_CONNECT = 2003 }
}
