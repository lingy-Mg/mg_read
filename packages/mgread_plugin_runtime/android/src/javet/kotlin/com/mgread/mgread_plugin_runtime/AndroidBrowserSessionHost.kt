/**
 * Android WebView owner for browser.session.v1 and ctx.webview.
 *
 * One plugin ID owns at most one resident WebView. When the installed WebView
 * supports multi-profile, that WebView receives an isolated profile; older
 * WebViews use the app's single default WebView profile and emit an explicit
 * fallback warning. Hidden sessions stay detached unless withPage explicitly
 * reserves a private display for native input. Visible requests use
 * one global foreground dialog. Pinned sessions keep their WebView until
 * debug exit. Profile HTTP never takes the page slot or moves the dialog.
 * Supporting JavaScript is host-authored; ctx.webview's explicit script body is
 * JSON encoded into a revocable async wrapper and returns only JSON values.
 * Timeout and cancellation delete both the job token and any completed result.
 */
package com.mgread.mgread_plugin_runtime

import android.app.Activity
import android.app.Dialog
import android.content.Context
import android.content.MutableContextWrapper
import android.graphics.Rect
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.util.Log
import android.view.InputDevice
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.view.inputmethod.EditorInfo
import android.webkit.CookieManager
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import android.widget.TextView
import androidx.webkit.NavigationParameters
import androidx.webkit.CookieManagerCompat
import androidx.webkit.ProfileStore
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import androidx.webkit.WebViewCompat
import androidx.webkit.WebViewFeature
import org.json.JSONObject
import org.json.JSONTokener
import java.net.HttpURLConnection
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

private enum class ProfileMode {
    ISOLATED,
    SINGLE_FALLBACK,
}

internal class AndroidBrowserSessionHost(private val context: Context, private val readerProcess: Boolean = false) {
    private class Job(
        val cancelled: AtomicBoolean,
        val deadlineUnixMs: Long,
        val id: String,
        val request: AndroidBrowserSessionRequest,
        @Volatile var connection: HttpURLConnection? = null,
        var expiry: Runnable? = null,
        var openedDialog: Dialog? = null,
        var remote: AndroidReaderClient? = null,
    )

    private class Session(
        val contextWrapper: MutableContextWrapper,
        val cookieManager: CookieManager,
        val pluginId: String,
        var pluginName: String,
        val profileMode: ProfileMode,
        val webView: WebView,
        val work: AndroidBrowserSessionWork = AndroidBrowserSessionWork(),
        var pageOpened: Boolean = false,
        var viewportScale: Float? = null,
        var offscreen: AndroidOffscreenPage? = null,
        var lastUsedAt: Long = System.currentTimeMillis(),
        var statusView: TextView? = null,
        var urlView: TextView? = null,
    )

    private val mainHandler = Handler(Looper.getMainLooper())
    private val network = Executors.newFixedThreadPool(2) { runnable ->
        Thread(runnable, "mgread-browser-http").apply { isDaemon = true }
    }
    private val completed = AndroidBrowserResults()
    private val jobs = ConcurrentHashMap<String, Job>()
    private val sessions = mutableMapOf<String, Session>()
    private val debugPinnedPlugins = mutableSetOf<String>()
    private val cookieEditors = mutableSetOf<String>()
    private val disposed = AtomicBoolean(false)
    private var activity: Activity? = null
    private var foregroundDialog: Dialog? = null
    private var verification: Pair<String, AndroidVerificationWindow>? = null
    private var foregroundPluginId: String? = null
    // Only the main thread owns the connection and page grants. Never install a
    // process-wide WebView proxy in the app hosting ordinary source pages.
    private var readerProxy: String? = null
    private var readerClient: AndroidReaderClient? = null
    private val readerGrants = mutableMapOf<String, AndroidBrowserSessionWork>()

    fun configureReaderProxy(proxy: String?) {
        check(!readerProcess && Looper.myLooper() == Looper.getMainLooper())
        if (readerProxy == proxy) return
        readerProxy = proxy
        readerGrants.clear()
        jobs.values.filter { it.request.sourceNetwork }.forEach { completeError(it, "cancelled") }
        readerClient?.dispose()
        readerClient = null
    }

    fun attachActivity(value: Activity?) {
        mainHandler.post {
            activity = value
            if (value == null) hideForeground()
        }
    }

    fun start(raw: String): String {
        val id = UUID.randomUUID().toString()
        if (disposed.get()) {
            completed.complete(id, errorResult("unsupported"))
            return id
        }
        val request = runCatching { AndroidBrowserSessionRequest.parse(raw) }.getOrElse {
            completed.complete(id, errorResult("plugin_execution_failed"))
            return id
        }
        return enqueue(id, request, raw)
    }

    // The isolated reader has already validated the frame on its IO worker.
    fun startReader(request: AndroidBrowserSessionRequest): String {
        check(readerProcess && request.sourceNetwork)
        return enqueue(UUID.randomUUID().toString(), request, null)
    }

    private fun enqueue(id: String, request: AndroidBrowserSessionRequest, raw: String?): String {
        Log.i(TAG, "browser_session_start transport=${request.transport} presentation=${request.presentation}")
        val job = Job(
            cancelled = AtomicBoolean(false),
            deadlineUnixMs = System.currentTimeMillis() + request.timeoutMs,
            id = id,
            request = request,
        )
        // Never leave a saturated normal queue unable to receive close/cancel.
        synchronized(jobs) {
            val capacity = if (request.isControl) MAX_PENDING_REQUESTS + CONTROL_RESERVE else MAX_PENDING_REQUESTS
            if (disposed.get() || jobs.size >= capacity) {
                completed.complete(id, errorResult(if (disposed.get()) "unsupported" else "overloaded"))
                return id
            }
            jobs[id] = job
        }
        mainHandler.post {
            if (disposed.get() || job.cancelled.get()) {
                completeError(job, "cancelled")
                return@post
            }
            if (!isCurrent(job)) return@post
            val expiry = Runnable { completeError(job, "timeout") }
            job.expiry = expiry
            mainHandler.postDelayed(expiry, (job.deadlineUnixMs - System.currentTimeMillis()).coerceAtLeast(0))
            runCatching {
                if (readerProcess && !request.sourceNetwork) {
                    completeError(job, "invalid_request")
                } else if (!readerProcess && request.sourceNetwork) {
                    beginReader(job, requireNotNull(raw))
                } else {
                    begin(job)
                }
            }.onFailure { completeError(job, "plugin_execution_failed") }
        }
        return id
    }

    /** Compatibility read for the independent Node adapter; never blocks. */
    @Suppress("UNUSED_PARAMETER")
    fun poll(id: String, waitMillis: Long = 0L): String = completed.take(id) ?: PENDING_RESULT

    /** A single completion handoff for the in-process asynchronous Javet bridge. */
    fun awaitResult(id: String, listener: (String) -> Unit) = completed.listen(id, listener)

    fun forgetResult(id: String) = completed.forget(id)

    fun cancel(id: String) {
        jobs[id]?.let { job ->
            job.cancelled.set(true)
            mainHandler.post { completeError(job, "cancelled") }
        }
    }

    /** The independent Node adapter stops polling after browserCancel. Javet
     * instead needs the terminal cancellation to settle its Promise. */
    fun stopPolling(id: String) {
        cancel(id)
        mainHandler.post { completed.take(id) }
    }

    fun dispose() {
        if (!disposed.compareAndSet(false, true)) return
        jobs.values.forEach { it.cancelled.set(true); it.connection?.disconnect() }
        network.shutdownNow()
        mainHandler.post {
            jobs.values.toList().forEach { completeError(it, "cancelled") }
            readerGrants.clear()
            readerClient?.dispose()
            readerClient = null
            hideForeground()
            sessions.values.forEach { session ->
                detachOffscreen(session)
                (session.webView.parent as? ViewGroup)?.removeView(session.webView)
                session.webView.stopLoading()
                session.webView.destroy()
            }
            sessions.clear()
        }
    }

    // Bind the entire callback to one route. After a proxy change, timeout or
    // foreground takeover an old command cannot resume on a different page.
    private fun beginReader(job: Job, raw: String) {
        val request = job.request
        val id = request.pluginId
        val token = requireNotNull(request.reservation)
        val now = System.currentTimeMillis()
        readerGrants.entries.removeAll { it.value.mayEvict(now) }
        if (request.operation == "page.release") {
            if (readerGrants[id]?.releaseReservation(token) != true) {
                completePageSuccess(job, JSONObject())
                return
            }
            readerGrants.remove(id)
        } else if (foregroundPluginId == id || id in debugPinnedPlugins) {
            completeError(job, "interaction_required")
            return
        } else if (request.operation == "page.open") {
            if (id !in readerGrants && readerGrants.size >= MAX_RESIDENT_WEBVIEWS) {
                completeError(job, "overloaded")
                return
            }
            readerGrants.getOrPut(id) { AndroidBrowserSessionWork() }.reserve(token, job.deadlineUnixMs)
        } else {
            val grant = readerGrants[id]
            if (grant == null || grant.reservationError(token, now) != null) {
                completeError(job, "cancelled")
                return
            }
        }
        val route = readerProxy
        if (route == null) {
            begin(job)
            return
        }
        val client = readerClient ?: AndroidReaderClient(context).also { readerClient = it }
        job.remote = client
        client.start(job.id, raw, route, id) { result ->
            if (job.remote !== client || jobs[job.id] !== job) return@start
            job.remote = null
            if (!isCurrent(job) || jobs.remove(job.id) == null) return@start
            job.expiry?.let { mainHandler.removeCallbacks(it) }
            completed.complete(job.id, result)
        }
    }

    private fun begin(job: Job) {
        if (!isCurrent(job)) return
        Log.i(TAG, "browser_session_begin transport=${job.request.transport}")
        val request = job.request
        val id = request.pluginId
        if (id in cookieEditors) {
            completeError(job, "interaction_required")
            return
        }
        if (request.verification) {
            val owner = activity
            if (readerProcess || request.background || owner == null || owner.isFinishing || owner.isDestroyed) {
                completeError(job, "interaction_required")
                return
            }
            if (verification != null) {
                completeError(job, "overloaded")
                return
            }
            val window = AndroidVerificationWindow { failed ->
                if (failed) completeError(job, "plugin_execution_failed")
                else completePageSuccess(job, JSONObject().put("dismissed", true))
            }
            verification = job.id to window
            window.show(owner, request, job.deadlineUnixMs)
            return
        }
        val existing = sessions[id]
        // A resident WebView may exist solely for legacy profile HTTP. It
        // cannot silently turn an expired page handle into an open page.
        request.admissionError(existing?.pageOpened == true, foregroundPluginId == id, id in debugPinnedPlugins)?.let {
            completeError(job, it)
            return
        }
        if (request.operation == "page.release") {
            if (existing != null && existing.work.releaseReservation(requireNotNull(request.reservation))) {
                detachOffscreen(existing)
            }
            completePageSuccess(job, JSONObject())
            return
        }
        if (job.request.operation == "page.close") {
            debugPinnedPlugins.remove(id)
            if (existing != null) closePage(existing, "cancelled")
            if (request.pageParams?.optBoolean("clearAccount") == true &&
                id.matches(Regex("mgaccount_[a-f0-9]{32}")) &&
                WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)
            ) {
                // The binding was already revoked. Never clear the app-default profile.
                runCatching {
                    val store = ProfileStore.getInstance()
                    val name = profileName(id)
                    store.getProfile(name)?.let { profile ->
                        profile.webStorage.deleteAllData()
                        profile.cookieManager.removeAllCookies(null)
                        profile.cookieManager.flush()
                    }
                    store.deleteProfile(name)
                }.onFailure { Log.w(TAG, "account_profile_cleanup_incomplete") }
            }
            completePageSuccess(job, JSONObject())
            return
        }
        if (request.operation == "debug" && request.pageParams?.optString("action") == "exit") {
            existing?.let { detachOffscreen(it) }
            debugPinnedPlugins.remove(id)
            if (foregroundPluginId == id) hideForeground()
            completePageSuccess(job, JSONObject().put("accepted", true).put("action", "exit").put("version", 1))
            return
        }
        if (job.request.operation == "page.show" || job.request.operation == "page.hide") {
            if (existing == null) {
                completeError(job, "unsupported")
            } else if (job.request.operation == "page.show") {
                updateStatus(existing, "已显示")
                if (showForeground(existing, job)) completePageSuccess(job, JSONObject())
                else completeError(job, "interaction_required")
            } else {
                detachOffscreen(existing)
                if (existing.pluginId !in debugPinnedPlugins && foregroundPluginId == existing.pluginId) hideForeground()
                completePageSuccess(job, JSONObject())
            }
            return
        }
        val profileMode = if (WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)) {
            Log.i(TAG, "browser_session_profile_mode=isolated plugin_id=${logId(job.request.pluginId)}")
            ProfileMode.ISOLATED
        } else {
            Log.w(
                TAG,
                "browser_session_profile_mode=single_fallback " +
                    "reason=multi_profile_unsupported " +
                    "plugin_id=${logId(job.request.pluginId)} cookie_scope=app_default_webview",
            )
            ProfileMode.SINGLE_FALLBACK
        }
        // Account pages must never share the app-default cookie store.
        if (profileMode == ProfileMode.SINGLE_FALLBACK && request.pluginId.startsWith("mgaccount_")) {
            completeError(job, "unsupported")
            return
        }
        val session = runCatching { sessionFor(job, profileMode) }.getOrElse {
            completeError(job, "unsupported")
            return
        } ?: return
        if (!isCurrent(job)) return
        if (session.profileMode != profileMode) {
            Log.w(
                TAG,
                "browser_session_profile_mode_changed " +
                    "plugin_id=${logId(job.request.pluginId)} expected=$profileMode actual=${session.profileMode}",
            )
            completeError(job, "unsupported")
            return
        }
        if (job.request.operation == "debug") {
            beginDebug(job, session)
            return
        }
        if (job.request.operation.startsWith("page.")) {
            beginPage(job, session)
            return
        }
        if (!session.work.acquire(job.id, request)) {
            completeError(job, "overloaded")
            return
        }
        if (request.profileHttp) {
            performHttp(job, session)
            return
        }
        session.lastUsedAt = System.currentTimeMillis()
        if (job.request.presentation == "visible" && foregroundPluginId != id) {
            if (!showForeground(session, job)) {
                completeError(job, "interaction_required")
                return
            }
            job.openedDialog = foregroundDialog
        }
        loadPage(job, session)
    }

    private fun sessionFor(job: Job, profileMode: ProfileMode): Session? {
        sessions[job.request.pluginId]?.let {
            if (job.request.pageParams != null) it.pluginName = job.request.pluginName
            Log.i(TAG, "browser_session_reuse plugin_id=${logId(job.request.pluginId)}")
            return it
        }
        if (sessions.size >= MAX_RESIDENT_WEBVIEWS) {
            val now = System.currentTimeMillis()
            val evicted = sessions.values
                .filter {
                    it.work.mayEvict(now) &&
                        foregroundPluginId != it.pluginId && it.pluginId !in debugPinnedPlugins
                }
                .minByOrNull { it.lastUsedAt }
            if (evicted == null) {
                completeError(job, "overloaded")
                return null
            }
            closePage(evicted, "cancelled")
        }
        val wrapper = MutableContextWrapper(context.applicationContext)
        val webView = WebView(wrapper)
        if (profileMode == ProfileMode.ISOLATED) {
            WebViewCompat.setProfile(webView, profileName(job.request.pluginId))
        }
        configure(webView)
        job.request.mobileUserAgent?.let { agent ->
            // Configure once before the first navigation. Changing UA mid-page
            // can reload an active verification prompt and discard user input.
            webView.settings.userAgentString = agent
            webView.settings.useWideViewPort = false
            // Detached discovery pages have no parent to lay them out. Give
            // them a phone viewport until the dialog measures the real screen.
            val metrics = webView.resources.displayMetrics
            val width = minOf(metrics.widthPixels, (390 * metrics.density).toInt())
            val height = metrics.heightPixels
            webView.measure(
                View.MeasureSpec.makeMeasureSpec(width, View.MeasureSpec.EXACTLY),
                View.MeasureSpec.makeMeasureSpec(height, View.MeasureSpec.EXACTLY),
            )
            webView.layout(0, 0, width, height)
        }
        val session = Session(
            contextWrapper = wrapper,
            cookieManager = if (profileMode == ProfileMode.ISOLATED) {
                WebViewCompat.getProfile(webView).cookieManager
            } else {
                CookieManager.getInstance()
            },
            pluginId = job.request.pluginId,
            pluginName = job.request.pluginName,
            profileMode = profileMode,
            webView = webView,
        )
        webView.webViewClient = clientFor(session)
        webView.webChromeClient = androidBlockingChromeClient()
        session.cookieManager.setAcceptCookie(true)
        session.cookieManager.setAcceptThirdPartyCookies(webView, true)
        sessions[job.request.pluginId] = session
        return session
    }

    private fun configure(webView: WebView) {
        webView.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            allowFileAccess = false
            allowContentAccess = false
            javaScriptCanOpenWindowsAutomatically = false
            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
            setSupportMultipleWindows(false)
            mediaPlaybackRequiresUserGesture = true
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) safeBrowsingEnabled = true
        }
        webView.isHorizontalScrollBarEnabled = false
        webView.setDownloadListener { _, _, _, _, _ ->
            Log.i(TAG, "browser_download_blocked")
        }
    }

    private fun clientFor(session: Session): WebViewClient = object : WebViewClient() {
        override fun onScaleChanged(view: WebView, oldScale: Float, newScale: Float) {
            // Android reports the CSS-to-view scale including device density.
            if (view === session.webView) session.viewportScale = newScale
        }

        override fun shouldOverrideUrlLoading(view: WebView, request: WebResourceRequest): Boolean {
            if (session.work.page?.let { jobs[it] }?.request?.operation?.startsWith("page.") == true) {
                return request.url.scheme != "https" && request.url.scheme != "http"
            }
            val job = session.work.page?.let { jobs[it] } ?: return request.url.scheme != "https" && request.url.scheme != "http"
            return runCatching { originOf(request.url.toString()) != job.request.origin }
                .getOrDefault(true)
        }

        override fun onPageFinished(view: WebView, url: String) {
            if (sessions[session.pluginId] === session) session.urlView?.text = url
        }

        override fun onReceivedError(
            view: WebView,
            request: WebResourceRequest,
            error: WebResourceError,
        ) {
            if (!request.isForMainFrame || sessions[session.pluginId] !== session) return
            val job = session.work.page?.let { jobs[it] } ?: return
            val failed = request.url.toString()
            if (failed == job.request.url || failed == view.url) completeError(job, "plugin_execution_failed")
        }

        override fun onRenderProcessGone(view: WebView, detail: RenderProcessGoneDetail): Boolean {
            if (sessions[session.pluginId] === session) closePage(session, "plugin_execution_failed", rendererGone = true)
            return true
        }
    }

    private fun beginPage(job: Job, session: Session) {
        val request = job.request
        if (request.operation == "page.open") {
            detachOffscreen(session)
            if (request.headless) {
                openOffscreen(job, session)
                return
            }
            val visible = request.presentation == "visible" || request.pluginId in debugPinnedPlugins
            if (visible && !showForeground(session, job)) {
                completeError(job, "interaction_required")
            } else {
                if (!visible && foregroundPluginId == session.pluginId) hideForeground()
                session.pageOpened = true
                request.reservation?.let { session.work.reserve(it, job.deadlineUnixMs) }
                updateStatus(session, "已打开")
                val response = JSONObject()
                if (request.sourceNetwork) response.put("network", "source")
                completePageSuccess(job, response)
            }
            return
        }
        if (request.sourceNetwork) {
            session.work.reservationError(request.reservation, System.currentTimeMillis())?.let {
                completeError(job, it)
                return
            }
        }
        if (request.headless) {
            val error = session.work.hiddenError(request.reservation, System.currentTimeMillis())
            if (error != null || session.offscreen?.ready() != true) {
                completeError(job, error ?: "cancelled")
                return
            }
        } else if (session.offscreen != null) {
            completeError(job, "overloaded")
            return
        }
        if (!session.work.acquire(job.id, request)) {
            completeError(job, "overloaded")
            return
        }
        session.lastUsedAt = System.currentTimeMillis()
        updateStatus(session, androidPageActionLabel(request.operation))
        when (request.operation) {
            "page.navigate" -> {
                session.offscreen?.forgetTap()
                loadPage(job, session)
            }
            "page.evaluate" -> startPageAsyncScript(
                job,
                session,
                "const AsyncFunction=Object.getPrototypeOf(async function(){}).constructor;" +
                    "const value=await new AsyncFunction(${JSONObject.quote(request.pageParams!!.getString("code"))}).call(window);" +
                    "return {value};",
            )
            "page.html" -> startPageAsyncScript(
                job,
                session,
                "return {html:document.documentElement?.outerHTML??''};",
            )
            "page.fetch" -> startPageAsyncScript(job, session, androidPageFetchBody(request.pageParams!!))
            "page.cdp" -> completeError(job, "unsupported")
            "page.click", "page.input", "page.key" -> performPageInput(job, session)
            "page.waitText" -> pollPageText(job, session)
            "page.getUrl" -> completePageSuccess(job, JSONObject().put("url", session.webView.url.orEmpty()))
            else -> completeError(job, "unsupported")
        }
    }

    private fun openOffscreen(job: Job, session: Session) {
        if (!session.work.acquire(job.id, job.request)) {
            completeError(job, "overloaded")
            return
        }
        val id = requireNotNull(job.request.reservation)
        val page = AndroidOffscreenPage(id, job.deadlineUnixMs, session.webView, mainHandler) { reason ->
            if (session.offscreen?.reservation == id) detachOffscreen(session, reason)
        }
        session.offscreen = page
        session.work.reserve(id, job.deadlineUnixMs, hiddenInput = true)
        try {
            page.attach(context, session.contextWrapper)
        } catch (error: RuntimeException) {
            Log.w(TAG, "browser_offscreen_attach_failed kind=${error.javaClass.simpleName}")
            detachOffscreen(session, "unsupported")
            return
        }
        // Window attachment and layout are asynchronous. Never block the UI
        // thread or report a usable viewport before layout has completed.
        fun ready() {
            if (!isCurrent(job, session) || session.offscreen !== page) return
            if (!page.ready()) {
                mainHandler.postDelayed({ ready() }, 16)
                return
            }
            session.pageOpened = true
            completePageSuccess(job, JSONObject().put("input", "headless"))
        }
        mainHandler.post { ready() }
    }

    private fun detachOffscreen(session: Session, reason: String = "cancelled", rendererGone: Boolean = false) {
        val page = session.offscreen ?: return
        session.offscreen = null
        session.work.releaseReservation(page.reservation)
        session.work.page?.let { jobs[it] }?.takeIf { it.request.headless }?.let { completeError(it, reason) }
        page.close(rendererGone)
        session.contextWrapper.baseContext = context.applicationContext
    }

    private fun beginDebug(job: Job, session: Session) {
        val action = job.request.pageParams?.optString("action").orEmpty()
        if (action != "enter" && action != "show") { completeError(job, "plugin_execution_failed"); return }
        val newlyPinned = action == "enter" && debugPinnedPlugins.add(session.pluginId)
        if (newlyPinned && foregroundPluginId == session.pluginId) hideForeground()
        updateStatus(session, if (action == "enter") "WebView 调试" else "已显示")
        if (!showForeground(session, job)) {
            if (newlyPinned) debugPinnedPlugins.remove(session.pluginId)
            completeError(job, "interaction_required")
            return
        }
        session.pageOpened = true
        completePageSuccess(job, JSONObject().put("accepted", true).put("action", action).put("version", 1))
    }

    private fun startPageAsyncScript(job: Job, session: Session, body: String) {
        session.webView.evaluateJavascript(androidStartPageAsyncScript(job.id, body, job.request.maxResponseBytes)) { raw ->
            if (!isCurrent(job, session)) return@evaluateJavascript
            if (raw != "true") completeError(job, "plugin_execution_failed")
            else mainHandler.postDelayed({ pollPageAsyncScript(job, session) }, PAGE_OPERATION_POLL_MILLIS)
        }
    }

    private fun pollPageAsyncScript(job: Job, session: Session) {
        if (!isCurrent(job, session)) return
        session.webView.evaluateJavascript(androidPollPageAsyncScript(job.id)) { raw ->
            if (!isCurrent(job, session)) return@evaluateJavascript
            val encoded = decodeEvaluation(raw)
            if (encoded == null) {
                mainHandler.postDelayed({ pollPageAsyncScript(job, session) }, PAGE_OPERATION_POLL_MILLIS)
                return@evaluateJavascript
            }
            if (encoded.length > 6 * job.request.maxResponseBytes + MAX_WRAPPER_BYTES) {
                completeError(job, "overloaded")
                return@evaluateJavascript
            }
            val result = runCatching { JSONObject(encoded) }.getOrNull()
            if (result?.optBoolean("ok", false) != true) {
                completeError(job, result?.optString("code") ?: "plugin_execution_failed")
                return@evaluateJavascript
            }
            val response = result.optJSONObject("response")
            if (response == null) completeError(job, "plugin_execution_failed")
            else if (job.request.operation == "request") completeSuccess(job, response)
            else completePageSuccess(job, response)
        }
    }

    private fun pollPageText(job: Job, session: Session) {
        if (!isCurrent(job, session)) return
        val value = job.request.pageParams!!
        val expression = if (value.getString("scope") == "html") {
            "document.documentElement?.outerHTML??''"
        } else {
            "document.documentElement?.innerText??''"
        }
        val script = "(() => ($expression).includes(${JSONObject.quote(value.getString("text"))}))()"
        session.webView.evaluateJavascript(script) { raw ->
            if (!isCurrent(job, session)) return@evaluateJavascript
            if (raw == "true") {
                completePageSuccess(job, JSONObject().put("url", session.webView.url.orEmpty()))
            } else {
                mainHandler.postDelayed({ pollPageText(job, session) }, PAGE_OPERATION_POLL_MILLIS)
            }
        }
    }

    private fun performPageInput(job: Job, session: Session) {
        if (!isCurrent(job, session)) return
        val operation = job.request.operation
        val view = session.webView
        val hidden = job.request.headless
        val attached = if (hidden) session.offscreen?.ready() == true else isPageVisible(session)
        if (!androidPageInputAllowed(operation, attached, view.hasFocus())) {
            completeError(job, "interaction_required")
            return
        }
        val value = requireNotNull(job.request.pageParams)
        if (hidden) {
            if (operation == "page.click") {
                dispatchOffscreenTap(job, session, value.getDouble("x"), value.getDouble("y"))
            } else {
                awaitOffscreenEditor(job, session, android.os.SystemClock.uptimeMillis() + 1500)
            }
            return
        }
        val accepted = when (operation) {
            "page.click" -> dispatchWebViewTap(session, value.getDouble("x"), value.getDouble("y"))
            "page.input" -> commitNativeText(view, value.getString("text"))
            "page.key" -> androidDispatchNativeKey(view, value)
            else -> false
        }
        if (accepted) completePageSuccess(job, JSONObject()) else completeError(job, "plugin_execution_failed")
    }

    private fun dispatchOffscreenTap(job: Job, session: Session, x: Double, y: Double) {
        val page = session.offscreen ?: return completeError(job, "interaction_required")
        val nonce = UUID.randomUUID().toString()
        // Invalidate the previous target even if capture fails or times out.
        page.beginTap(nonce)
        session.webView.evaluateJavascript(androidCaptureTapTarget(x, y, nonce)) { captured ->
            if (!isCurrent(job, session) || session.offscreen !== page || page.tapNonce != nonce) return@evaluateJavascript
            val error = session.work.hiddenError(job.request.reservation, System.currentTimeMillis())
            if (error != null || !page.ready()) {
                completeError(job, error ?: "interaction_required")
                return@evaluateJavascript
            }
            val accepted = captured == "true" && runCatching {
                dispatchWebViewTap(session, x, y, hidden = true)
            }.getOrDefault(false)
            if (accepted) {
                page.markTapDelivered()
                completePageSuccess(job, JSONObject())
            } else completeError(job, "plugin_execution_failed")
        }
    }

    /** Only retry observation. Never replay a touch, text commit or key. */
    private fun awaitOffscreenEditor(job: Job, session: Session, waitUntil: Long) {
        if (!isCurrent(job, session)) return
        val page = session.offscreen
        val error = session.work.hiddenError(job.request.reservation, System.currentTimeMillis())
        val view = session.webView
        if (error != null || page?.ready() != true || !view.hasFocus() ||
            android.os.SystemClock.uptimeMillis() >= waitUntil) {
            completeError(job, error ?: "interaction_required")
            return
        }
        val tap = page.tapNonce
        if (tap == null) {
            dispatchOffscreenEdit(job, session, page, waitUntil)
            return
        }
        if (!page.tapDelivered) {
            completeError(job, "interaction_required")
            return
        }
        val probe = androidTapFocusProbe(tap, job.request.operation == "page.input")
        try {
            view.evaluateJavascript(probe) { matched ->
                if (!isCurrent(job, session) || session.offscreen !== page) return@evaluateJavascript
                if (matched == "true") dispatchOffscreenEdit(job, session, page, waitUntil)
                else mainHandler.postDelayed({ awaitOffscreenEditor(job, session, waitUntil) }, 32)
            }
        } catch (_: RuntimeException) {
            completeError(job, "plugin_execution_failed")
        }
    }

    private fun dispatchOffscreenEdit(job: Job, session: Session, page: AndroidOffscreenPage, waitUntil: Long) {
        val view = session.webView
        if (!isCurrent(job, session)) return
        val error = session.work.hiddenError(job.request.reservation, System.currentTimeMillis())
        if (error != null || !page.ready() || !view.hasFocus() || android.os.SystemClock.uptimeMillis() >= waitUntil) {
            completeError(job, error ?: "interaction_required")
            return
        }
        val params = requireNotNull(job.request.pageParams)
        try {
            if (job.request.operation == "page.key") {
                if (androidDispatchNativeKey(view, params)) {
                    // Tab explicitly asks the browser to choose the next control.
                    if (params.getString("key") == "Tab") page.forgetTap()
                    completePageSuccess(job, JSONObject())
                } else completeError(job, "plugin_execution_failed")
                return
            }
            val connection = view.onCreateInputConnection(EditorInfo())
            if (connection == null) {
                mainHandler.postDelayed({ awaitOffscreenEditor(job, session, waitUntil) }, 32)
                return
            }
            // Chromium may use a dedicated IME looper. Never block either
            // thread or touch the view hierarchy from the connection handler.
            val text = params.getString("text")
            val handler = connection.handler ?: mainHandler
            val submitted = handler.post {
                val failure = androidCommitPendingInput(
                    job.cancelled.get() || disposed.get(), job.deadlineUnixMs, page.deadlineUnixMs,
                    System.currentTimeMillis(), waitUntil, android.os.SystemClock.uptimeMillis(),
                ) { connection.commitText(text, 1) }
                mainHandler.post {
                    if (isCurrent(job, session) && session.offscreen === page) {
                        if (failure != null) completeError(job, failure)
                        else completePageSuccess(job, JSONObject())
                    }
                }
            }
            if (!submitted) completeError(job, "cancelled")
        } catch (_: RuntimeException) {
            completeError(job, "plugin_execution_failed")
        }
    }

    private fun completePageSuccess(job: Job, response: JSONObject) {
        if (!isCurrent(job)) return
        val text = when (job.request.operation) {
            "page.html" -> response.opt("html")
            "page.fetch", "request" -> response.opt("body")
            "page.evaluate" -> response.opt("value")
            else -> null
        }
        if (text != null && text.toString().toByteArray(Charsets.UTF_8).size > job.request.maxResponseBytes) {
            completeError(job, "overloaded")
            return
        }
        val encoded = JSONObject().put("state", "done").put("response", response).toString()
        if (!isCurrent(job) || jobs.remove(job.id) == null) return
        release(job, failed = false)
        completed.complete(job.id, encoded)
    }

    private fun isPageVisible(session: Session): Boolean =
        foregroundPluginId == session.pluginId && foregroundDialog?.isShowing == true &&
            session.webView.isAttachedToWindow && session.webView.isShown && session.webView.hasWindowFocus()

    private fun updateStatus(session: Session, action: String) {
        session.statusView?.text = session.pluginName
        session.statusView?.contentDescription = "${session.pluginName}：$action"
        session.urlView?.text = session.webView.url.orEmpty()
    }

    private fun loadPage(job: Job, session: Session) {
        if (!isCurrent(job, session)) return
        Log.i(TAG, "browser_session_load_start")
        // loadUrl queues work. Mark the outgoing document before navigation so
        // an already-complete previous chapter cannot satisfy the new request.
        session.webView.evaluateJavascript(
            "(() => {document.__mgreadNavigationNonce=${JSONObject.quote(job.id)};return location.href;})()",
        ) { raw ->
            if (!isCurrent(job, session)) return@evaluateJavascript
            val previous = decodeEvaluation(raw)
            if (previous == null && session.webView.url?.startsWith("http") == true) {
                completeError(job, "plugin_execution_failed")
                return@evaluateJavascript
            }
            runCatching {
                navigate(session.webView, job.request.url, job.request.headers)
                waitForPage(job, session, previous)
            }.onFailure { completeError(job, "plugin_execution_failed") }
        }
    }

    private fun navigate(webView: WebView, url: String, headers: Map<String, String>) {
        val usedModernApi = runCatching {
            if (!WebViewFeature.isFeatureSupported(WebViewFeature.WEBVIEW_NAVIGATE_EXPERIMENTAL_V1)) {
                false
            } else {
                WebViewCompat.navigate(
                    webView,
                    url,
                    NavigationParameters.Builder()
                        .addAdditionalHeaders(headers)
                        .build(),
                )
                true
            }
        }.getOrElse {
            Log.w(TAG, "browser_session_navigation_api=webkit_navigate_failed_fallback")
            false
        }
        if (!usedModernApi) {
            Log.w(TAG, "browser_session_navigation_api=load_url_fallback reason=webkit_navigate_unsupported")
            webView.loadUrl(url, headers)
        } else {
            Log.i(TAG, "browser_session_navigation_api=webkit_navigate")
        }
    }

    private fun waitForPage(job: Job, session: Session, previous: String?) {
        if (!isCurrent(job, session)) return
        session.webView.evaluateJavascript(
            "JSON.stringify({href:location.href,ready:document.readyState!=='loading',nonce:document.__mgreadNavigationNonce})",
        ) { raw ->
            if (!isCurrent(job, session)) return@evaluateJavascript
            val value = decodeEvaluation(raw)?.let { runCatching { JSONObject(it) }.getOrNull() }
            if (value?.optBoolean("ready") == true && job.request.acceptsDocument(
                    previous, value.optString("href"), value.optString("nonce") == job.id,
                )
            ) {
                if (job.request.operation == "page.navigate") completePageSuccess(job, JSONObject())
                else perform(job, session)
                return@evaluateJavascript
            }
            mainHandler.postDelayed({ waitForPage(job, session, previous) }, PAGE_OPERATION_POLL_MILLIS)
        }
    }

    private fun perform(job: Job, session: Session) {
        Log.i(TAG, "browser_session_perform transport=${job.request.transport}")
        if (job.request.operation == "interaction") {
            performInteraction(job, session)
        } else if (job.request.transport == "webview") {
            startPageAsyncScript(job, session, webViewFetchBody(job))
        } else if (job.request.transport == "html") {
            startPageAsyncScript(job, session, pageHtmlBody(job))
        } else completeError(job, "unsupported")
    }

    private fun performInteraction(job: Job, session: Session) {
        if (!isCurrent(job, session)) return
        session.webView.evaluateJavascript(interactionTargetScript(job.request)) { raw ->
            if (!isCurrent(job, session)) return@evaluateJavascript
            val response = decodeEvaluation(raw)?.let { runCatching { JSONObject(it) }.getOrNull() }
            if (response?.optBoolean("accepted", false) != true ||
                response.optString("action") != job.request.action
            ) {
                completeError(job, "plugin_execution_failed")
                return@evaluateJavascript
            }
            if (job.request.action != "coordinates") {
                if (!isPageVisible(session)) {
                    completeError(job, "interaction_required")
                    return@evaluateJavascript
                }
                val x = response.optDouble("x", Double.NaN)
                val y = response.optDouble("y", Double.NaN)
                if (!dispatchWebViewTap(session, x, y)) {
                    completeError(job, "unsupported")
                    return@evaluateJavascript
                }
                if (job.request.action == "native-input" &&
                    !commitNativeText(session.webView, job.request.text.orEmpty())
                ) {
                    completeError(job, "plugin_execution_failed")
                    return@evaluateJavascript
                }
            }
            response.put("version", 1)
            if (job.request.action != "coordinates") {
                response.remove("x")
                response.remove("y")
                response.remove("width")
                response.remove("height")
            }
            completePageSuccess(job, response)
        }
    }

    private fun performHttp(job: Job, session: Session) {
        val remaining = job.deadlineUnixMs - System.currentTimeMillis()
        if (remaining <= 0L) {
            completeError(job, "timeout")
            return
        }
        val cookie = session.cookieManager.getCookie(job.request.url)
        val userAgent = session.webView.settings.userAgentString
        network.execute {
            try {
                val budget = job.deadlineUnixMs - System.currentTimeMillis()
                if (budget <= 0L) throw java.net.SocketTimeoutException()
                val response = AndroidBrowserHttpTransport.execute(
                    job.request.copy(timeoutMs = budget),
                    cookie,
                    userAgent,
                    job.cancelled,
                ) { job.connection = it }
                mainHandler.post {
                    if (!isCurrent(job, session)) return@post
                    response.setCookies.forEach { session.cookieManager.setCookie(response.finalUrl, it) }
                    session.cookieManager.flush()
                    completeSuccess(job, responseObject(response).put("sessionUserAgent", userAgent))
                }
            } catch (_: AndroidBrowserResponseTooLarge) {
                mainHandler.post { completeError(job, "overloaded") }
            } catch (_: InterruptedException) {
                mainHandler.post { completeError(job, "cancelled") }
            } catch (_: java.net.SocketTimeoutException) {
                mainHandler.post { completeError(job, "timeout") }
            } catch (_: Throwable) {
                mainHandler.post {
                    completeError(job, if (job.cancelled.get()) "cancelled" else "plugin_execution_failed")
                }
            }
        }
    }

    private fun completeSuccess(job: Job, response: JSONObject) {
        response.put("version", 1)
        completePageSuccess(job, response)
    }

    /** Release the owning slot before resolving a caller that can immediately
     * enqueue the next command. Terminal paths are serialized on the UI thread. */
    private fun completeError(job: Job, code: String) {
        if (jobs.remove(job.id) == null) return
        val reason = if (job.cancelled.get()) "cancelled" else code
        job.cancelled.set(true)
        job.connection?.disconnect()
        release(job, failed = true)
        Log.i(TAG, "browser_session_complete_error operation=${job.request.operation} code=$reason")
        completed.complete(job.id, errorResult(reason))
    }

    private fun release(job: Job, failed: Boolean) {
        job.expiry?.let { mainHandler.removeCallbacks(it) }
        verification?.takeIf { it.first == job.id }?.let {
            verification = null
            it.second.close()
        }
        job.remote?.let { client ->
            job.remote = null
            client.cancel(job.id)
            return
        }
        val session = sessions[job.request.pluginId] ?: return
        if (session.work.release(job.id) && failed) {
            if (job.request.operation == "page.open" && job.request.headless &&
                session.offscreen?.reservation == job.request.reservation) {
                detachOffscreen(session)
            }
            if (job.request.operation in PAGE_ASYNC_OPERATIONS || job.request.operation == "request") {
                runCatching { session.webView.evaluateJavascript(androidExpirePageAsyncScript(job.id), null) }
            }
            if (job.request.operation == "page.navigate" || !job.request.operation.startsWith("page.")) {
                runCatching { session.webView.stopLoading() }
            }
        }
        session.lastUsedAt = System.currentTimeMillis()
        // Never let a background reply dismiss a user-opened login or debug window.
        if (job.openedDialog != null && job.openedDialog === foregroundDialog && session.pluginId !in debugPinnedPlugins) {
            hideForeground()
        }
    }

    private fun isCurrent(job: Job, session: Session? = null): Boolean {
        if (disposed.get() || job.cancelled.get() || jobs[job.id] !== job) return false
        if (session != null && (sessions[session.pluginId] !== session || !session.work.owns(job.id))) return false
        if (System.currentTimeMillis() >= job.deadlineUnixMs) {
            completeError(job, "timeout")
            return false
        }
        return true
    }

    private fun showForeground(session: Session, job: Job): Boolean {
        val currentActivity = activity ?: return false
        if (job.request.background || currentActivity.isFinishing || currentActivity.isDestroyed) return false
        if (readerGrants.remove(session.pluginId) != null) {
            jobs.values.filter { it.request.pluginId == session.pluginId && it.request.sourceNetwork }
                .forEach { completeError(it, "interaction_required") }
        }
        detachOffscreen(session, "interaction_required")
        // An explicit user takeover wins over an in-flight background DOM
        // task. In particular, no delayed navigation may replace the login.
        session.work.page?.let { jobs[it] }?.let { active ->
            if (active.request.background) completeError(active, "interaction_required")
            else if (active !== job) active.openedDialog = null
        }
        if (foregroundPluginId != null && foregroundPluginId != session.pluginId) hideForeground()
        if (foregroundDialog?.isShowing == true) return true
        session.contextWrapper.baseContext = currentActivity
        (session.webView.parent as? ViewGroup)?.removeView(session.webView)
        val dialog = runCatching {
            AndroidBrowserDialog(
                currentActivity, session.pluginName, session.webView,
                pinned = session.pluginId in debugPinnedPlugins,
                onHide = { hideForeground() },
                onClose = { closeForeground(session) },
            ).apply {
                setOnCancelListener { if (foregroundDialog === this) closeForeground(session) }
                setOnDismissListener {
                    if (foregroundDialog === this) {
                        detachView(session)
                        foregroundDialog = null
                        foregroundPluginId = null
                    }
                }
                show()
                window?.setLayout(ViewGroup.LayoutParams.MATCH_PARENT, ViewGroup.LayoutParams.MATCH_PARENT)
            }
        }.getOrElse {
            detachView(session)
            return false
        }
        foregroundDialog = dialog
        foregroundPluginId = job.request.pluginId
        session.statusView = dialog.titleView
        session.urlView = dialog.addressView
        Log.i(TAG, "browser_session_window_shown plugin_id=${logId(job.request.pluginId)}")
        return true
    }

    private fun hideForeground() {
        val dialog = foregroundDialog
        foregroundPluginId?.let { sessions[it] }?.let(::detachView)
        foregroundDialog = null
        foregroundPluginId = null
        dialog?.dismiss()
    }

    private fun detachView(session: Session) {
        (session.webView.parent as? ViewGroup)?.removeView(session.webView)
        session.contextWrapper.baseContext = context.applicationContext
        session.statusView = null
        session.urlView = null
    }

    private fun closeForeground(session: Session) {
        if (sessions[session.pluginId] !== session || foregroundPluginId != session.pluginId) return
        if (session.pluginId in debugPinnedPlugins) { hideForeground(); return }
        closePage(session, "interaction_required")
    }

    private fun closePage(session: Session, reason: String, rendererGone: Boolean = false) {
        if (sessions[session.pluginId] !== session) return
        if (foregroundPluginId == session.pluginId) hideForeground()
        // Forget the owner before settling jobs. After renderer loss their
        // normal cancellation path must not evaluate scripts or stop loading.
        sessions.remove(session.pluginId)
        debugPinnedPlugins.remove(session.pluginId)
        session.work.drain().forEach { id -> jobs[id]?.let { completeError(it, reason) } }
        detachOffscreen(session, reason, rendererGone)
        if (!rendererGone) session.webView.stopLoading()
        session.webView.destroy()
        Log.i(TAG, "browser_session_closed plugin_id=${logId(session.pluginId)} reason=$reason")
    }

    private fun webViewFetchBody(job: Job): String {
        val request = job.request
        val headersJson = JSONObject(request.headers).toString()
        val body = request.body?.let(JSONObject::quote) ?: "null"
        return """
            const response = await fetch(${JSONObject.quote(request.url)}, {
              method: ${JSONObject.quote(request.method)},
              headers: JSON.parse(${JSONObject.quote(headersJson)}),
              body: $body,
              credentials: 'include',
              redirect: 'follow',
              signal: token.signal
            });
            const finalUrl = new URL(response.url);
            if (finalUrl.origin !== ${JSONObject.quote(request.origin)}) throw new Error('cross_origin');
            const headers = {};
            for (const name of ['cache-control','content-type','etag','expires','last-modified']) {
              const value = response.headers.get(name); if (value !== null) headers[name] = value.slice(0,1024);
            }
            return {status:response.status,finalUrl:response.url,headers,body:await response.text()};
        """.trimIndent()
    }

    private fun pageHtmlBody(job: Job): String = """
        const finalUrl = location.href;
        if (new URL(finalUrl).origin !== ${JSONObject.quote(job.request.origin)}) throw new Error('cross_origin');
        return {status:200,finalUrl,headers:{'content-type':'text/html'},
                body:document.documentElement?.outerHTML ?? ''};
    """.trimIndent()

    private fun interactionTargetScript(request: AndroidBrowserSessionRequest): String {
        val selector = JSONObject.quote(request.selector)
        return """
            (() => { try { const e=document.querySelector($selector); if(!e) return JSON.stringify({accepted:false,action:'${request.action}'}); const r=e.getBoundingClientRect(); if(!Number.isFinite(r.x)||!Number.isFinite(r.y)||r.width<=0||r.height<=0) return JSON.stringify({accepted:false,action:'${request.action}'}); return JSON.stringify({accepted:true,action:'${request.action}',x:r.x+r.width/2,y:r.y+r.height/2,width:r.width,height:r.height}); } catch (_) { return JSON.stringify({accepted:false,action:'${request.action}'}); } })()
        """.trimIndent()
    }

    private fun dispatchWebViewTap(session: Session, cssX: Double, cssY: Double, hidden: Boolean = false): Boolean {
        val webView = session.webView
        val visible = Rect()
        if (hidden) {
            if (session.offscreen?.ready() != true) return false
        } else if (!isPageVisible(session)) return false
        if (!webView.getLocalVisibleRect(visible)) return false
        // getLocalVisibleRect uses scrolled content coordinates, MotionEvent
        // and the source API both target the viewport.
        visible.offset(-webView.scrollX, -webView.scrollY)
        if (!visible.intersect(0, 0, webView.width, webView.height)) return false
        val (x, y) = androidWebViewTapPoint(
            cssX, cssY, session.viewportScale ?: webView.resources.displayMetrics.density,
            visible.left, visible.top, visible.right, visible.bottom,
        ) ?: return false
        val now = android.os.SystemClock.uptimeMillis()
        val down = MotionEvent.obtain(now, now, MotionEvent.ACTION_DOWN, x, y, 0)
        val up = MotionEvent.obtain(now, now + 16L, MotionEvent.ACTION_UP, x, y, 0)
        down.source = InputDevice.SOURCE_TOUCHSCREEN
        up.source = InputDevice.SOURCE_TOUCHSCREEN
        return try {
            val downAccepted = webView.dispatchTouchEvent(down)
            val upAccepted = webView.dispatchTouchEvent(up)
            downAccepted && upAccepted
        } finally {
            down.recycle()
            up.recycle()
        }
    }

    private fun commitNativeText(webView: WebView, text: String): Boolean {
        if (!webView.isAttachedToWindow || !webView.hasFocus()) return false
        val editorInfo = EditorInfo()
        val inputConnection = webView.onCreateInputConnection(editorInfo) ?: return false
        return try {
            inputConnection.commitText(text, 1)
        } finally {
            inputConnection.closeConnection()
        }
    }

    private fun responseObject(value: AndroidBrowserHttpResponse): JSONObject = JSONObject()
        .put("status", value.status)
        .put("finalUrl", value.finalUrl)
        .put("headers", JSONObject(value.headers))
        .put("body", value.body)

    private fun decodeEvaluation(raw: String?): String? =
        runCatching { JSONTokener(raw ?: return null).nextValue() as? String }.getOrNull()

    private fun logId(id: String) = if (id.startsWith("mgaccount_")) "account" else id

    // Flutter-only foreground operation. Never register these methods as
    // browser jobs and never substitute the app-wide default cookie store.
    fun siteCookies(call: MethodCall, result: MethodChannel.Result) {
        val id = call.argument<String>("pluginId")
        val url = call.argument<String>("url")
        if (id.isNullOrEmpty() || id.startsWith("mgaccount_") || url == null ||
            !url.matches(Regex("https://[a-z0-9.-]+/")) || readerProcess || disposed.get() || activity == null ||
            !WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE) ||
            !WebViewFeature.isFeatureSupported(WebViewFeature.GET_COOKIE_INFO)) {
            result.error("unsupported", "Isolated website profile unavailable.", null)
            return
        }
        if (id == foregroundPluginId || id in debugPinnedPlugins || id in cookieEditors ||
            jobs.values.any { it.request.pluginId == id } ||
            sessions[id]?.work?.mayEvict(System.currentTimeMillis()) == false) {
            result.error("busy", "Close the source page and retry.", null)
            return
        }
        cookieEditors.add(id)
        fun fail() {
            cookieEditors.remove(id)
            result.error("unavailable", "Could not update website session.", null)
        }
        try {
            val manager = ProfileStore.getInstance().getOrCreateProfile(profileName(id)).cookieManager
            if (call.method == "siteCookieInfo") {
                val entries = CookieManagerCompat.getCookieInfo(manager, url)
                if (entries.size > 512) return fail()
                cookieEditors.remove(id)
                result.success(entries)
                return
            }
            val entries = call.argument<List<String>>("updates") ?: return fail()
            if (entries.size > 1024 || entries.any { it.length > 8192 || '\r' in it || '\n' in it }) return fail()
            fun put(index: Int) {
                if (disposed.get()) return fail()
                if (index == entries.size) {
                    cookieEditors.remove(id)
                    result.success(true)
                    return
                }
                try {
                    manager.setCookie(url, entries[index]) { ok ->
                        if (ok) put(index + 1) else fail()
                    }
                } catch (_: Exception) { fail() }
            }
            put(0)
        } catch (_: Exception) { fail() }
    }

    private fun profileName(pluginId: String): String {
        val digest = MessageDigest.getInstance("SHA-256")
            .digest(pluginId.toByteArray(Charsets.UTF_8))
            .take(12)
            .joinToString("") { "%02x".format(it) }
        return "mgread-$digest"
    }

    private fun errorResult(code: String): String = JSONObject()
        .put("state", "error")
        .put("code", code)
        .toString()

    private companion object {
        const val MAX_WRAPPER_BYTES = 1024 * 1024
        const val CONTROL_RESERVE = 4
        const val MAX_PENDING_REQUESTS = 16
        const val MAX_RESIDENT_WEBVIEWS = 8
        const val PAGE_OPERATION_POLL_MILLIS = 50L
        const val TAG = "MgReadAndroidBrowser"
        const val PENDING_RESULT = "{\"state\":\"pending\"}"
        val PAGE_ASYNC_OPERATIONS = setOf("page.evaluate", "page.html", "page.fetch")
    }
}
