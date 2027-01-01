package com.motomaps.motomaps_mobile

import android.content.Intent
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private val channelName = "com.motomaps/intents"
    private var methodChannel: MethodChannel? = null
    private var pendingLink: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        pendingLink = extractMapLink(intent)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val channel = MethodChannel(flutterEngine.dartExecutor.binaryMessenger, channelName)
        channel.setMethodCallHandler { call, result ->
            if (call.method == "getInitialLink") {
                val link = pendingLink
                pendingLink = null
                result.success(link)
            } else {
                result.notImplemented()
            }
        }
        methodChannel = channel
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        val link = extractMapLink(intent) ?: return
        val channel = methodChannel
        if (channel != null) {
            channel.invokeMethod("onMapLink", link)
        } else {
            pendingLink = link
        }
    }

    private fun extractMapLink(intent: Intent?): String? {
        if (intent == null) return null
        return when (intent.action) {
            Intent.ACTION_VIEW -> intent.dataString
            Intent.ACTION_SEND -> {
                val type = intent.type
                if (type == null || type.startsWith("text/")) {
                    intent.getStringExtra(Intent.EXTRA_TEXT)
                        ?: intent.clipData?.let { clip ->
                            if (clip.itemCount > 0) clip.getItemAt(0).text?.toString() else null
                        }
                } else {
                    null
                }
            }
            else -> null
        }
    }
}
