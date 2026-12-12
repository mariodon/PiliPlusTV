package com.example.piliplus

import android.content.Context
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import com.alexmercerind.mediakitandroidhelper.MediaKitAndroidHelper
import io.flutter.plugin.common.BasicMessageChannel
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

internal class VideoSurfaceFactory(messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    private val channel = BasicMessageChannel(messenger, TYPE, StandardMessageCodec.INSTANCE)

    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        VideoSurface(context, channel, args as Int)

    companion object {
        const val TYPE = "com.example.piliplus/video-surface"
    }
}

private class VideoSurface(
    context: Context,
    private val channel: BasicMessageChannel<Any>,
    private val outputId: Int,
) : PlatformView, SurfaceHolder.Callback {
    private val view = SurfaceView(context).apply {
        isFocusable = false
        holder.addCallback(this@VideoSurface)
    }
    private var wid = 0L

    override fun getView() = view

    override fun surfaceCreated(holder: SurfaceHolder) {
        wid = MediaKitAndroidHelper.newGlobalObjectRef(holder.surface)
        channel.send(listOf(outputId, wid, true))
    }

    // Resizing the same holder must not restart MediaCodec.
    override fun surfaceChanged(holder: SurfaceHolder, format: Int, width: Int, height: Int) = Unit

    override fun surfaceDestroyed(holder: SurfaceHolder) = detach()

    private fun detach() {
        val ref = wid
        if (ref == 0L) return
        wid = 0L
        // The holder owns the Surface. Release only our JNI reference, after mpv unbinds.
        channel.send(listOf(outputId, ref, false)) {
            MediaKitAndroidHelper.deleteGlobalObjectRef(ref)
        }
    }

    override fun dispose() {
        // Hide the compositor layer before waiting for the decoder to detach.
        view.visibility = View.INVISIBLE
        view.holder.removeCallback(this)
        detach()
    }
}
