package com.vmpp.vmpp

import android.content.Context
import android.content.Intent
import android.net.wifi.WifiManager
import android.provider.Settings
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var multicastLock: WifiManager.MulticastLock? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "vmpp/system")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "openCast" -> result.success(
                        open(
                            listOf(
                                "android.settings.CAST_SETTINGS",
                                "android.settings.WIFI_DISPLAY_SETTINGS",
                                Settings.ACTION_WIRELESS_SETTINGS
                            )
                        )
                    )
                    "openBluetooth" -> result.success(open(listOf(Settings.ACTION_BLUETOOTH_SETTINGS)))
                    "multicastLock" -> {
                        try {
                            if (multicastLock == null) {
                                val wifi = applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager
                                multicastLock = wifi.createMulticastLock("vmpp-dlna").apply {
                                    setReferenceCounted(false)
                                    acquire()
                                }
                            }
                            result.success(true)
                        } catch (e: Exception) {
                            result.success(false)
                        }
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun open(actions: List<String>): Boolean {
        for (action in actions) {
            try {
                startActivity(Intent(action).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                return true
            } catch (e: Exception) {
                // try next
            }
        }
        return false
    }

    override fun onDestroy() {
        try { multicastLock?.release() } catch (e: Exception) {}
        super.onDestroy()
    }
}
