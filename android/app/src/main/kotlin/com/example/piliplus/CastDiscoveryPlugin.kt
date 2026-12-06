package com.example.piliplus

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.LinkProperties
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import android.net.wifi.WifiManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.EventChannel
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.PluginRegistry
import java.net.Inet4Address
import java.net.NetworkInterface
import java.net.SocketException
import java.security.MessageDigest

class CastDiscoveryPlugin : FlutterPlugin, MethodChannel.MethodCallHandler,
    EventChannel.StreamHandler, ActivityAware, PluginRegistry.RequestPermissionsResultListener {
    private val mainHandler = Handler(Looper.getMainLooper())
    private var applicationContext: Context? = null
    private var methodChannel: MethodChannel? = null
    private var eventChannel: EventChannel? = null
    private var eventSink: EventChannel.EventSink? = null
    private var multicastLock: WifiManager.MulticastLock? = null
    private var networkRegistration: NetworkRegistration? = null
    private var activityBinding: ActivityPluginBinding? = null
    private var pendingPermissionResult: MethodChannel.Result? = null

    private class NetworkRegistration(
        val manager: ConnectivityManager,
        val callback: ConnectivityManager.NetworkCallback,
    )

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        applicationContext = binding.applicationContext
        methodChannel = MethodChannel(binding.binaryMessenger, METHOD_CHANNEL).also {
            it.setMethodCallHandler(this)
        }
        eventChannel = EventChannel(binding.binaryMessenger, EVENT_CHANNEL).also {
            it.setStreamHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        detachActivity()
        cancelPendingPermissionRequest("Flutter engine detached during permission request")
        methodChannel?.setMethodCallHandler(null)
        eventChannel?.setStreamHandler(null)
        methodChannel = null
        eventChannel = null
        eventSink = null
        try {
            unregisterNetworkCallback()
        } catch (error: RuntimeException) {
            Log.w(TAG, "Unable to unregister discovery network callback", error)
        }
        try {
            releaseMulticastLock()
        } catch (error: RuntimeException) {
            Log.w(TAG, "Unable to release discovery multicast lock", error)
        }
        multicastLock = null
        applicationContext = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activityBinding = binding
        binding.addRequestPermissionsResultListener(this)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        detachActivity()
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        onAttachedToActivity(binding)
    }

    override fun onDetachedFromActivity() {
        detachActivity()
        cancelPendingPermissionRequest("Activity detached during permission request")
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ): Boolean {
        if (requestCode != LOCAL_NETWORK_PERMISSION_REQUEST) return false
        val result = pendingPermissionResult ?: return false
        pendingPermissionResult = null
        val index = permissions.indexOf(Manifest.permission.ACCESS_LOCAL_NETWORK)
        result.success(grantResults.getOrNull(index) == PackageManager.PERMISSION_GRANTED)
        return true
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val response = try {
            when (call.method) {
                "acquireMulticastLock" -> {
                    acquireMulticastLock()
                    null
                }
                "releaseMulticastLock" -> {
                    releaseMulticastLock()
                    null
                }
                "getNetworkInterfaces" -> getNetworkInterfaces()
                "getDeviceInfo" -> getDeviceInfo()
                "requestLocalNetworkPermission" -> {
                    requestLocalNetworkPermission(call.argument<Boolean>("request") ?: true, result)
                    return
                }
                else -> {
                    result.notImplemented()
                    return
                }
            }
        } catch (error: RuntimeException) {
            result.error(ERROR_CODE, error.message, error.javaClass.simpleName)
            return
        } catch (error: SocketException) {
            result.error(ERROR_CODE, error.message, error.javaClass.simpleName)
            return
        }
        result.success(response)
    }

    private fun getDeviceInfo(): Map<String, Any> {
        val context = checkNotNull(applicationContext)
        return mapOf(
            "androidVersion" to Build.VERSION.SDK_INT,
            "modelName" to Build.MODEL,
            "brandName" to Build.BRAND,
            "manufacturer" to Build.MANUFACTURER,
            "appSignature" to getAppSignature(context),
        )
    }

    @Suppress("DEPRECATION")
    private fun getAppSignature(context: Context): String {
        // Match NirvanaControl's legacy first-certificate semantics, including key rotation.
        val signatures = try {
            context.packageManager.getPackageInfo(
                context.packageName,
                PackageManager.GET_SIGNATURES,
            ).signatures
        } catch (error: PackageManager.NameNotFoundException) {
            Log.w(TAG, "Unable to read installed application signature", error)
            return ""
        }
        val certificate = signatures?.firstOrNull() ?: return ""
        val digest = MessageDigest.getInstance("MD5").digest(certificate.toByteArray())
        val hex = "0123456789abcdef"
        val encoded = CharArray(digest.size * 2)
        for (index in digest.indices) {
            val value = digest[index].toInt() and 0xff
            encoded[index * 2] = hex[value ushr 4]
            encoded[index * 2 + 1] = hex[value and 0x0f]
        }
        return String(encoded)
    }

    override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
        eventSink = events
        try {
            val manager = connectivityManager()
            // Transport types are alternatives; LAN-only networks need no Internet capability.
            val request = NetworkRequest.Builder()
                .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
                .addTransportType(NetworkCapabilities.TRANSPORT_ETHERNET)
                .addCapability(NetworkCapabilities.NET_CAPABILITY_NOT_VPN)
                .build()
            val callback = object : ConnectivityManager.NetworkCallback() {
                override fun onAvailable(network: Network) = signalNetworkChange(this)

                override fun onLost(network: Network) = signalNetworkChange(this)

                override fun onLinkPropertiesChanged(
                    network: Network,
                    linkProperties: LinkProperties,
                ) = signalNetworkChange(this)

                override fun onCapabilitiesChanged(
                    network: Network,
                    networkCapabilities: NetworkCapabilities,
                ) = signalNetworkChange(this)
            }
            manager.registerNetworkCallback(request, callback)
            networkRegistration = NetworkRegistration(manager, callback)
        } catch (error: RuntimeException) {
            events.error(ERROR_CODE, error.message, error.javaClass.simpleName)
            events.endOfStream()
            eventSink = null
        }
    }

    override fun onCancel(arguments: Any?) {
        eventSink = null
        // EventChannel converts cancellation exceptions into a channel error reply.
        unregisterNetworkCallback()
    }

    private fun signalNetworkChange(callback: ConnectivityManager.NetworkCallback) {
        mainHandler.post {
            // Ignore queued callbacks from a cancelled stream, including after a new listen.
            if (networkRegistration?.callback === callback) {
                eventSink?.success(null)
            }
        }
    }

    private fun unregisterNetworkCallback() {
        val registration = networkRegistration ?: return
        networkRegistration = null
        registration.manager.unregisterNetworkCallback(registration.callback)
    }

    private fun detachActivity() {
        activityBinding?.removeRequestPermissionsResultListener(this)
        activityBinding = null
    }

    private fun cancelPendingPermissionRequest(message: String) {
        val result = pendingPermissionResult ?: return
        pendingPermissionResult = null
        result.error("cast_discovery_activity_unavailable", message, null)
    }

    private fun requestLocalNetworkPermission(request: Boolean, result: MethodChannel.Result) {
        val context = checkNotNull(applicationContext)
        if (Build.VERSION.SDK_INT < LOCAL_NETWORK_PERMISSION_API ||
            context.applicationInfo.targetSdkVersion < LOCAL_NETWORK_PERMISSION_API ||
            context.checkSelfPermission(Manifest.permission.ACCESS_LOCAL_NETWORK) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        if (!request) {
            result.success(false)
            return
        }
        if (pendingPermissionResult != null) {
            result.error(
                "cast_discovery_permission_pending",
                "A local network permission request is already pending",
                null,
            )
            return
        }
        val activity = activityBinding?.activity
        if (activity == null) {
            result.error(
                "cast_discovery_activity_unavailable",
                "An attached activity is required to request local network permission",
                null,
            )
            return
        }
        pendingPermissionResult = result
        try {
            activity.requestPermissions(
                arrayOf(Manifest.permission.ACCESS_LOCAL_NETWORK),
                LOCAL_NETWORK_PERMISSION_REQUEST,
            )
        } catch (error: RuntimeException) {
            pendingPermissionResult = null
            throw error
        }
    }

    private fun acquireMulticastLock() {
        if (multicastLock?.isHeld == true) return
        val context = checkNotNull(applicationContext)
        // Wi-Fi services and multicast filtering may not exist on Ethernet-only TVs.
        if (!context.packageManager.hasSystemFeature(PackageManager.FEATURE_WIFI)) return
        val manager = context.getSystemService(Context.WIFI_SERVICE) as? WifiManager ?: return
        val lock = multicastLock ?: manager.createMulticastLock(TAG).also {
            it.setReferenceCounted(false)
            multicastLock = it
        }
        lock.acquire()
    }

    private fun releaseMulticastLock() {
        multicastLock?.let { lock ->
            if (lock.isHeld) lock.release()
        }
    }

    private fun connectivityManager(): ConnectivityManager {
        val context = checkNotNull(applicationContext)
        return checkNotNull(
            context.getSystemService(Context.CONNECTIVITY_SERVICE) as? ConnectivityManager,
        ) { "Connectivity service is unavailable" }
    }

    private fun getNetworkInterfaces(): List<Map<String, Any>> {
        val manager = connectivityManager()
        val addresses = HashSet<String>()
        val interfaces = ArrayList<Map<String, Any>>()
        for (network in manager.allNetworks) {
            val capabilities = manager.getNetworkCapabilities(network) ?: continue
            if (capabilities.hasTransport(NetworkCapabilities.TRANSPORT_VPN) ||
                capabilities.hasTransport(NetworkCapabilities.TRANSPORT_CELLULAR) ||
                (!capabilities.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) &&
                    !capabilities.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET))
            ) continue
            val properties = manager.getLinkProperties(network) ?: continue
            val name = properties.interfaceName ?: continue
            val networkInterface = NetworkInterface.getByName(name) ?: continue
            for (linkAddress in properties.linkAddresses) {
                val address = linkAddress.address
                if (address !is Inet4Address || address.isLoopbackAddress ||
                    address.isLinkLocalAddress
                ) continue
                val addressText: String = address.hostAddress
                if (!addresses.add(addressText)) continue
                interfaces.add(
                    mapOf(
                        "address" to addressText,
                        "prefixLength" to linkAddress.prefixLength,
                        "name" to name,
                        "index" to networkInterface.index,
                    ),
                )
            }
        }
        return interfaces
    }

    private companion object {
        const val TAG = "CastDiscoveryPlugin"
        const val METHOD_CHANNEL = "com.example.piliplus/cast_discovery"
        const val EVENT_CHANNEL = "com.example.piliplus/cast_discovery/network"
        const val ERROR_CODE = "cast_discovery_error"
        const val LOCAL_NETWORK_PERMISSION_API = 37
        const val LOCAL_NETWORK_PERMISSION_REQUEST = 0x5044
    }
}
