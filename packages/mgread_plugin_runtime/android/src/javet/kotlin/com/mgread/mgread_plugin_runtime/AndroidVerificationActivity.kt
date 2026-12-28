/** One-shot verification window. Only its lifetime crosses Binder. The answer
 * goes to the Runtime's single-use loopback endpoint, never through an Intent.
 */
package com.mgread.mgread_plugin_runtime

import android.app.Activity
import android.app.ActivityManager
import android.app.Application
import android.content.Intent
import android.graphics.Color
import android.os.Build
import android.os.Bundle
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.Message
import android.os.Messenger
import android.view.Gravity
import android.view.ViewGroup
import android.view.WindowInsets
import android.view.WindowManager
import android.webkit.CookieManager
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.Button
import android.widget.LinearLayout
import android.widget.TextView
import androidx.webkit.ProcessGlobalConfig
import androidx.webkit.WebViewFeature

private const val READY = 1
private const val DISMISSED = 2
private const val FAILED = 3

/** The owner may cancel while Android is still starting the private process.
 * In that case the first handshake closes the late window immediately. */
internal class AndroidVerificationWindow(private var completed: ((Boolean) -> Unit)?) {
    private var control: Messenger? = null
    // Only framework Messenger handles cross the process boundary. In
    // particular, no app-defined Parcelable is resolved by the boot loader.
    private val reply = Messenger(object : Handler(Looper.getMainLooper()) {
        override fun handleMessage(message: Message) {
            if (message.what == READY) {
                val receiver = message.replyTo ?: return
                if (completed == null) receiver.dismissWindow() else control = receiver
            } else {
                control = null
                completed?.invoke(message.what != DISMISSED)
            }
        }
    })

    fun show(owner: Activity, request: AndroidBrowserSessionRequest, deadline: Long) {
        require(request.verification && isVerificationUrl(request.url))
        owner.startActivity(Intent(owner, AndroidVerificationActivity::class.java)
            .putExtra("reply", reply).putExtra("name", request.pluginName)
            .putExtra("url", request.url).putExtra("deadline", deadline))
    }

    private fun Messenger.dismissWindow() = runCatching { send(Message.obtain(null, DISMISSED)) }

    fun close() {
        completed = null
        control?.dismissWindow()
        control = null
    }
}

/** Separate browser storage even on Android System WebView without MULTI_PROFILE.
 * No account page, profile HTTP, JS evaluation or browser handle is available here. */
internal class AndroidVerificationActivity : Activity() {
    private val main = Handler(Looper.getMainLooper())
    private var web: WebView? = null
    private var reply: Messenger? = null
    private var failed = false
    private val control = Messenger(object : Handler(Looper.getMainLooper()) {
        override fun handleMessage(message: Message) { finish() }
    })

    @Suppress("DEPRECATION")
    override fun onCreate(state: Bundle?) {
        super.onCreate(state)
        reply = intent.getParcelableExtra("reply")
        val url = intent.getStringExtra("url").orEmpty()
        val remaining = intent.getLongExtra("deadline", 0) - System.currentTimeMillis()
        if (state != null || reply == null || remaining !in 1..180_000L || !isVerificationUrl(url)) {
            finish()
            return
        }
        main.postDelayed({ finish() }, remaining)
        runCatching {
            reply?.send(Message.obtain(null, READY).apply { replyTo = control })
            ensurePrivateDirectory()
            window.addFlags(WindowManager.LayoutParams.FLAG_SECURE)
            val view = WebView(this)
            web = view
            // A verification page doesn't need persistent credentials. Never
            // change the cookie policy in the main process or reader process.
            CookieManager.getInstance().apply {
                setAcceptCookie(false)
                setAcceptThirdPartyCookies(view, false)
            }
            view.settings.apply {
                javaScriptEnabled = true
                domStorageEnabled = false
                cacheMode = WebSettings.LOAD_NO_CACHE
                allowFileAccess = false
                allowContentAccess = false
                mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
                javaScriptCanOpenWindowsAutomatically = false
                setSupportMultipleWindows(false)
                mediaPlaybackRequiresUserGesture = true
            }
            view.isSaveEnabled = false
            view.webChromeClient = androidBlockingChromeClient()
            view.setDownloadListener { _, _, _, _, _ -> }
            view.webViewClient = object : WebViewClient() {
                override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean =
                    if (request.isForMainFrame) request.url.toString() != url else request.url.scheme != "https"

                override fun onReceivedError(view: WebView, request: WebResourceRequest, error: WebResourceError) {
                    if (request.isForMainFrame) fail()
                }

                override fun onReceivedHttpError(view: WebView, request: WebResourceRequest, error: WebResourceResponse) {
                    if (request.isForMainFrame) fail()
                }

                override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
                    destroyView()
                    fail()
                    return true
                }
            }
            showPage(view)
            view.loadUrl(url)
        }.onFailure { fail() }
    }

    private fun showPage(view: WebView) {
        val root = LinearLayout(this).apply {
            orientation = LinearLayout.VERTICAL
            setBackgroundColor(Color.WHITE)
        }
        val title = TextView(this).apply {
            text = intent.getStringExtra("name")
            textSize = 16f
            setTextColor(Color.rgb(30, 41, 59))
            maxLines = 2
        }
        val toolbar = LinearLayout(this).apply {
            gravity = Gravity.CENTER_VERTICAL
            val gap = (16 * resources.displayMetrics.density).toInt()
            setPadding(gap, 0, gap / 2, 0)
            addView(title, LinearLayout.LayoutParams(0, ViewGroup.LayoutParams.WRAP_CONTENT, 1f))
            addView(Button(this@AndroidVerificationActivity).apply {
                text = "取消"
                setOnClickListener { finish() }
            })
        }
        root.addView(toolbar)
        root.addView(view, LinearLayout.LayoutParams(ViewGroup.LayoutParams.MATCH_PARENT, 0, 1f))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
            window.setDecorFitsSystemWindows(false)
            root.setOnApplyWindowInsetsListener { content, insets ->
                val safe = insets.getInsets(WindowInsets.Type.systemBars() or WindowInsets.Type.displayCutout() or WindowInsets.Type.ime())
                content.setPadding(safe.left, safe.top, safe.right, safe.bottom)
                WindowInsets.CONSUMED
            }
        } else root.fitsSystemWindows = true
        setContentView(root)
    }

    private fun fail() {
        failed = true
        finish()
    }

    private fun destroyView() {
        val view = web ?: return
        web = null
        (view.parent as? ViewGroup)?.removeView(view)
        view.destroy()
    }

    override fun onDestroy() {
        main.removeCallbacksAndMessages(null)
        destroyView()
        runCatching { reply?.send(Message.obtain(null, if (failed) FAILED else DISMISSED)) }
        reply = null
        super.onDestroy()
    }

    @Suppress("DEPRECATION")
    private fun ensurePrivateDirectory() {
        if (configured) return
        val process = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) Application.getProcessName()
        else getSystemService(ActivityManager::class.java)?.runningAppProcesses?.firstOrNull { it.pid == Process.myPid() }?.processName
        require(process == "$packageName:mgread_verification")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            WebView.setDataDirectorySuffix("mgread_verification")
        } else {
            require(WebViewFeature.isStartupFeatureSupported(this, WebViewFeature.STARTUP_FEATURE_SET_DATA_DIRECTORY_SUFFIX))
            ProcessGlobalConfig.apply(ProcessGlobalConfig().setDataDirectorySuffix(this, "mgread_verification"))
        }
        configured = true
    }

    private companion object {
        var configured = false
    }
}
