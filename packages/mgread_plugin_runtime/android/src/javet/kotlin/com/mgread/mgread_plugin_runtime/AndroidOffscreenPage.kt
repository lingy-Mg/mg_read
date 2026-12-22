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
import android.view.View
import android.view.ViewGroup
import android.view.WindowManager
import android.webkit.WebView
import kotlin.math.roundToInt

/** Owned and disposed on the browser host's main thread. */
internal class AndroidOffscreenPage(
    val reservation: String,
    private val view: WebView,
    private val handler: Handler,
    private val onLost: () -> Unit,
) {
    private var output: ImageReader? = null
    private var display: VirtualDisplay? = null
    private var window: Presentation? = null
    private val accessibility = view.importantForAccessibility
    private val expiry = Runnable { onLost() }

    fun attach(context: Context, wrapper: MutableContextWrapper, deadline: Long) {
        check(view.parent == null)
        val manager = context.getSystemService(DisplayManager::class.java)
        val density = context.resources.displayMetrics
        val width = (360 * density.density).roundToInt()
        val height = (640 * density.density).roundToInt()
        val sink = ImageReader.newInstance(width, height, PixelFormat.RGBA_8888, 2)
        output = sink
        sink.setOnImageAvailableListener({ reader ->
            if (output === reader) reader.acquireLatestImage()?.close()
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
        presentation.setOnDismissListener { if (window === presentation) onLost() }
        presentation.show()
        view.requestFocus()
        handler.postDelayed(expiry, (deadline - System.currentTimeMillis()).coerceAtLeast(0))
    }

    fun ready(): Boolean = window?.isShowing == true && view.isAttachedToWindow &&
        view.display?.displayId == display?.display?.displayId && view.width > 0 && view.height > 0

    fun close() {
        handler.removeCallbacks(expiry)
        val presentation = window
        window = null
        (view.parent as? ViewGroup)?.removeView(view)
        view.importantForAccessibility = accessibility
        presentation?.dismiss()
        display?.release()
        display = null
        output?.setOnImageAvailableListener(null, null)
        output?.close()
        output = null
    }
}
