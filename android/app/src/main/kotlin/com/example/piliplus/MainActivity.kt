package com.example.piliplus

import android.content.pm.PackageManager
import android.content.res.Configuration
import android.graphics.PixelFormat
import android.os.Build
import android.os.Bundle
import android.view.WindowManager.LayoutParams
import com.ryanheise.audioservice.AudioServiceActivity
import io.flutter.embedding.android.FlutterSurfaceView
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : AudioServiceActivity() {
    private val isTv by lazy {
        (resources.configuration.uiMode and Configuration.UI_MODE_TYPE_MASK) ==
            Configuration.UI_MODE_TYPE_TELEVISION ||
            packageManager.hasSystemFeature(PackageManager.FEATURE_LEANBACK) ||
            packageManager.hasSystemFeature(PackageManager.FEATURE_TELEVISION)
    }
    private var videoUnderlay: VideoUnderlay? = null

    override fun onFlutterSurfaceViewCreated(view: FlutterSurfaceView) {
        super.onFlutterSurfaceViewCreated(view)
        if (isTv) {
            // Keep both surfaces below normal Android windows (dialogs, keyboards).
            view.holder.setFormat(PixelFormat.TRANSLUCENT)
            view.setZOrderMediaOverlay(true)
        }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        videoUnderlay?.close()
        videoUnderlay = null
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        if (!flutterEngine.plugins.has(CastDiscoveryPlugin::class.java)) {
            flutterEngine.plugins.add(CastDiscoveryPlugin())
        }
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        val surfaces = VideoSurfaceFactory(messenger)
        flutterEngine.platformViewsController.registry.registerViewFactory(
            VideoSurfaceFactory.TYPE, surfaces,
        )
        if (isTv) videoUnderlay = VideoUnderlay(this, surfaces.channel)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "com.example.piliplus/device",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "isTV" -> result.success(isTv)
                else -> result.notImplemented()
            }
        }
    }

    override fun onConfigurationChanged(newConfig: Configuration) {
        super.onConfigurationChanged(newConfig)
        if (AndroidHelper.isFoldable) {
            AndroidHelper.ToDart.onConfigurationChanged?.run()
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            window.attributes.layoutInDisplayCutoutMode =
                LayoutParams.LAYOUT_IN_DISPLAY_CUTOUT_MODE_SHORT_EDGES
        }
    }

    override fun onUserLeaveHint() {
        super.onUserLeaveHint()
        AndroidHelper.ToDart.onUserLeaveHint?.run()
    }

    override fun onPictureInPictureModeChanged(isInPictureInPictureMode: Boolean, newConfig: Configuration?) {
        super.onPictureInPictureModeChanged(isInPictureInPictureMode, newConfig)
        AndroidHelper.isPipMode = isInPictureInPictureMode
    }
}
