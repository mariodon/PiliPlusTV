package com.example.piliplus

import android.app.Activity
import android.content.Context
import android.graphics.Region
import android.view.SurfaceHolder
import android.view.SurfaceView
import android.view.View
import android.widget.FrameLayout
import com.alexmercerind.mediakitandroidhelper.MediaKitAndroidHelper
import io.flutter.plugin.common.BasicMessageChannel
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory

internal class VideoSurfaceFactory(messenger: BinaryMessenger) :
    PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    val channel = BasicMessageChannel(messenger, TYPE, StandardMessageCodec.INSTANCE)

    override fun create(context: Context, viewId: Int, args: Any?): PlatformView =
        VideoSurface(context, channel, args as Int)

    companion object {
        const val TYPE = "com.example.piliplus/video-surface"
    }
}

// A TV player owns a real video surface, not a Flutter platform view. Only
// geometry and lifetime cross this channel; scrolling never submits a layout.
internal class VideoUnderlay(
    private val activity: Activity,
    private val channel: BasicMessageChannel<Any>,
) {
    private val surfaces = mutableMapOf<Int, VideoSurface>()

    init {
        channel.setMessageHandler { message, reply ->
            val rect = message as IntArray
            val token = rect[0]
            if (rect.size == 1) {
                surfaces.remove(token)?.remove()
            } else {
                val video = surfaces.getOrPut(token) {
                    VideoSurface(activity, channel, rect[1], UnderlaySurface(activity))
                }
                val layout = FrameLayout.LayoutParams(rect[4], rect[5])
                layout.leftMargin = rect[2]
                layout.topMargin = rect[3]
                val view = video.getView()
                if (view.parent == null) {
                    val content = activity.findViewById<FrameLayout>(android.R.id.content)
                    content.addView(view, layout)
                } else {
                    view.layoutParams = layout
                }
            }
            reply.reply(null)
        }
    }

    private fun VideoSurface.remove() {
        dispose()
        (getView().parent as FrameLayout).removeView(getView())
    }

    fun close() {
        channel.setMessageHandler(null)
        surfaces.values.forEach { it.remove() }
        surfaces.clear()
    }
}

// FlutterSurfaceView subtracts its bounds from the transparent region of
// the activity window. With two surfaces below the window the entire Flutter
// viewport is a hole, including its letterbox bars. Report it last so SF
// need not blend a third, empty, full-screen buffer over every frame.
private class UnderlaySurface(context: Context) : SurfaceView(context) {
    private val origin = IntArray(2)

    override fun gatherTransparentRegion(region: Region?): Boolean {
        val opaque = super.gatherTransparentRegion(region)
        val content = parent as? FrameLayout ?: return opaque
        if (region != null && isShown) {
            content.getLocationInWindow(origin)
            region.op(
                origin[0], origin[1],
                origin[0] + content.width, origin[1] + content.height,
                Region.Op.UNION,
            )
        }
        return opaque
    }
}

private class VideoSurface(
    context: Context,
    private val channel: BasicMessageChannel<Any>,
    private val outputId: Int,
    private val view: SurfaceView = SurfaceView(context),
) : PlatformView, SurfaceHolder.Callback {
    init {
        view.isFocusable = false
        view.holder.addCallback(this)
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
