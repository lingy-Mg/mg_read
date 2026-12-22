/** Temporary private display for one hidden WebView input reservation.
 * The window never joins the user's display or receives system keys/touches.
 * Frames are discarded. No screen capture, overlay or global input permission.
 */
package com.mgread.mgread_plugin_runtime

import android.app.Presentation
import android.content.Context
import android.content.MutableContextWrapper
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.os.Handler
import android.util.Log
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.webkit.WebView
import kotlin.math.roundToInt

/** Owned and disposed on the browser host's main thread. */
internal class AndroidOffscreenPage(
    val reservation: String,
    val deadlineUnixMs: Long,
    private val view: WebView,
    private val handler: Handler,
    private val onLost: (String) -> Unit,
) {
    var tapNonce: String? = null
        private set
    var tapDelivered = false
        private set

    fun beginTap(nonce: String) {
        tapNonce = nonce
        tapDelivered = false
    }

    fun markTapDelivered() {
        tapDelivered = true
    }

    fun forgetTap() {
        val nonce = tapNonce ?: return
        tapNonce = null
        tapDelivered = false
        // A delayed cleanup cannot remove a newer tap in the same document.
        release("tap") { view.evaluateJavascript(androidForgetTapTarget(nonce), null) }
    }

    private var closed = false
    private var output: ImageReader? = null
    private var display: VirtualDisplay? = null
    private var window: Presentation? = null
    private val accessibility = view.importantForAccessibility
    private val expiry = Runnable { onLost("timeout") }

    fun attach(context: Context, wrapper: MutableContextWrapper) {
        check(view.parent == null)
        val manager = context.getSystemService(DisplayManager::class.java)
        val density = context.resources.displayMetrics
        val width = (360 * density.density).roundToInt()
        val height = (640 * density.density).roundToInt()
        val sink = ImageReader.newInstance(width, height, PixelFormat.RGBA_8888, 2)
        output = sink
        sink.setOnImageAvailableListener({ reader ->
            if (output !== reader || closed) return@setOnImageAvailableListener
            try {
                reader.acquireLatestImage()?.close()
            } catch (error: RuntimeException) {
                // Some producers negotiate a different format. Until API 37
                // even discarding that buffer can throw on the UI thread.
                Log.w(TAG, "offscreen_frame_failed kind=${error.javaClass.simpleName}")
                onLost("unsupported")
            }
        }, handler)
        val target = checkNotNull(manager.createVirtualDisplay(
            "MgRead WebView", width, height, density.densityDpi, sink.surface,
            DisplayManager.VIRTUAL_DISPLAY_FLAG_OWN_CONTENT_ONLY or DisplayManager.VIRTUAL_DISPLAY_FLAG_PRESENTATION,
        ))
        display = target
        val presentation = Presentation(context, target.display)
        window = presentation
        wrapper.baseContext = presentation.context
        presentation.window!!.apply {
            addFlags(WindowManager.LayoutParams.FLAG_NOT_FOCUSABLE or WindowManager.LayoutParams.FLAG_NOT_TOUCHABLE)
            setSoftInputMode(WindowManager.LayoutParams.SOFT_INPUT_STATE_ALWAYS_HIDDEN)
        }
        view.importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
        presentation.setContentView(view)
        presentation.setOnDismissListener { if (window === presentation) onLost("cancelled") }
        presentation.show()
        view.requestFocus()
        handler.postDelayed(expiry, (deadlineUnixMs - System.currentTimeMillis()).coerceAtLeast(0))
    }

    fun ready(): Boolean {
        val target = display?.display ?: return false
        return !closed && target.isValid && window?.isShowing == true && view.isAttachedToWindow &&
            view.display?.displayId == target.displayId && view.width > 0 && view.height > 0
    }

    fun close(rendererGone: Boolean = false) {
        if (closed) return
        closed = true
        handler.removeCallbacks(expiry)
        val presentation = window
        window = null
        val target = display
        display = null
        val sink = output
        output = null
        if (!rendererGone) forgetTap()
        // A failed attach can leave only some resources allocated. A window
        // already gone must not prevent the surface and buffers being freed.
        if (presentation != null) {
            release("view") { (view.parent as? ViewGroup)?.removeView(view) }
            if (!rendererGone) release("accessibility") { view.importantForAccessibility = accessibility }
            release("window") { presentation.dismiss() }
        }
        release("display") { target?.release() }
        release("listener") { sink?.setOnImageAvailableListener(null, null) }
        release("buffers") { sink?.close() }
    }

    private inline fun release(resource: String, action: () -> Unit) {
        try {
            action()
        } catch (error: RuntimeException) {
            Log.w(TAG, "offscreen_release_failed resource=$resource kind=${error.javaClass.simpleName}")
        }
    }

    private companion object {
        const val TAG = "MgReadAndroidBrowser"
    }
}
