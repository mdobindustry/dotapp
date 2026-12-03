package com.mdobindustry.remote.mdob_remote_native

import io.flutter.embedding.engine.plugins.FlutterPlugin

/** Registers the MDOB native Android module with the Flutter engine. */
class MdobRemoteNativePlugin : FlutterPlugin {
    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        val ctx = binding.applicationContext
        DeviceKeyApi.setUp(binding.binaryMessenger, DeviceKeyStore(ctx))
        RemoteHostApi.setUp(binding.binaryMessenger, RemoteHost(ctx))
        SessionBridge.events = RemoteHostEvents(binding.binaryMessenger)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        DeviceKeyApi.setUp(binding.binaryMessenger, null)
        RemoteHostApi.setUp(binding.binaryMessenger, null)
        SessionBridge.events = null
    }
}
