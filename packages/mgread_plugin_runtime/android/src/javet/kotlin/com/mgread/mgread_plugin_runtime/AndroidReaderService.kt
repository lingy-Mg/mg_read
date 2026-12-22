/** Private bound service for a source's explicit anonymous reader page.
 * No Activity, default browser profile or Flutter engine crosses this boundary.
 */
package com.mgread.mgread_plugin_runtime

import android.app.ActivityManager
import android.app.Application
import android.app.Service
import android.content.Intent
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.ParcelFileDescriptor
import android.os.Process
import android.os.SystemClock
import androidx.webkit.ProcessGlobalConfig
import androidx.webkit.ProxyConfig
import androidx.webkit.ProxyController
import androidx.webkit.WebViewFeature
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.concurrent.ArrayBlockingQueue
import java.util.concurrent.Executor
import java.util.concurrent.RejectedExecutionException
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

internal class AndroidReaderService : Service() {
    private class Job(val id: String, val socket: ParcelFileDescriptor) {
        var request: AndroidBrowserSessionRequest? = null
        var deadline = 0L
        var nativeId: String? = null
        var expiry: Runnable? = null
    }

    private val main = Handler(Looper.getMainLooper())
    private val receiver = Messenger(object : Handler(Looper.getMainLooper()) {
        override fun handleMessage(msg: Message) = receive(msg)
    })
    // Preserve the caller's command order. Replies have a separate worker so
    // a pending read never prevents an earlier command from returning.
    private val reads = worker()
    private val writes = worker()
    private val jobs = linkedMapOf<String, Job>()
    private var client: IBinder? = null
    private var route: String? = null
    private var routeGeneration = 0L
    private var host: AndroidBrowserSessionHost? = null
    private var destroyed = false

    override fun onBind(intent: Intent?): IBinder = receiver.binder

    @Suppress("DEPRECATION")
    private fun receive(message: Message) {
        val data = message.data
        val caller = data.getBinder("client") ?: return
        val id = data.getString("id").orEmpty()
        when (message.what) {
            AndroidReaderProtocol.DISPOSE -> if (client == caller) reset()
            AndroidReaderProtocol.CANCEL -> if (client == caller) jobs[id]?.let(::cancel)
            AndroidReaderProtocol.START -> {
                val socket = data.getParcelable<ParcelFileDescriptor>("socket") ?: return
                if (destroyed || id.isEmpty() || id in jobs || jobs.size >= AndroidReaderProtocol.MAX_JOBS ||
                    (client != null && client != caller)
                ) {
                    socket.closeReaderSocket()
                    return
                }
                client = caller
                val plugin = data.getString("plugin").orEmpty()
                val proxy = data.getString("proxy").orEmpty()
                val started = data.getLong("started")
                val job = Job(id, socket)
                jobs[id] = job
                job.expiry = Runnable { cancel(job) }.also { main.postDelayed(it, AndroidReaderProtocol.MAX_TIMEOUT) }
                enqueue(reads, job) {
                    val input = runCatching {
                        val raw = AndroidReaderProtocol.read(FileInputStream(socket.fileDescriptor), AndroidReaderProtocol.REQUEST_LIMIT)
                        val request = AndroidBrowserSessionRequest.parse(raw)
                        require(request.pluginId == plugin && request.sourceNetwork && request.reservation != null)
                        require(request.presentation == "hidden" && !request.headless)
                        Triple(request, AndroidReaderProtocol.proxyRule(proxy), started + request.timeoutMs)
                    }.getOrNull()
                    main.post {
                        if (jobs[id] !== job) return@post
                        if (input == null) reply(job, AndroidReaderProtocol.error("unsupported"))
                        else accept(job, plugin, input.first, input.second, input.third)
                    }
                }
            }
        }
    }

    private fun worker() = ThreadPoolExecutor(
        1, 1, 0L, TimeUnit.MILLISECONDS, ArrayBlockingQueue(AndroidReaderProtocol.MAX_JOBS),
    )

    private fun enqueue(worker: Executor, job: Job, action: () -> Unit) {
        try {
            worker.execute { action() }
        } catch (_: RejectedExecutionException) {
            cancel(job)
        }
    }

    private fun accept(job: Job, plugin: String, request: AndroidBrowserSessionRequest, proxy: String, deadline: Long) {
        val remaining = deadline - SystemClock.elapsedRealtime()
        if (remaining <= 0L) {
            reply(job, AndroidReaderProtocol.error("timeout"))
            return
        }
        job.expiry?.let { main.removeCallbacks(it); main.postDelayed(it, remaining) }
        var configuring = false
        runCatching {
            ensureDirectory(plugin)
            require(route == null || route == proxy)
            job.request = request
            job.deadline = deadline
            if (route == null) {
                require(WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE))
                val config = ProxyConfig.Builder().addProxyRule(proxy).removeImplicitRules().build()
                val generation = ++routeGeneration
                route = proxy
                configuring = true
                ProxyController.getInstance().setProxyOverride(config, Executor { main.post(it) }) {
                    if (generation != routeGeneration || route != proxy || destroyed) return@setProxyOverride
                    host = AndroidBrowserSessionHost(this, readerProcess = true)
                    jobs.values.toList().forEach(::submit)
                }
            } else submit(job)
        }.onFailure {
            job.request = null
            if (configuring) route = null
            reply(job, AndroidReaderProtocol.error("unsupported"))
        }
    }

    private fun submit(job: Job) {
        val page = host ?: return
        val request = job.request ?: return
        job.request = null
        val remaining = job.deadline - SystemClock.elapsedRealtime()
        if (remaining <= 0) {
            reply(job, AndroidReaderProtocol.error("timeout"))
            return
        }
        val nativeId = page.startReader(request.copy(timeoutMs = remaining))
        job.nativeId = nativeId
        page.awaitResult(nativeId) { result ->
            if (jobs[job.id] === job) {
                job.nativeId = null
                reply(job, result)
            }
        }
    }

    private fun reply(job: Job, result: String) {
        enqueue(writes, job) {
            runCatching {
                AndroidReaderProtocol.write(FileOutputStream(job.socket.fileDescriptor), result, AndroidReaderProtocol.REPLY_LIMIT)
            }
            main.post { cancel(job) }
        }
    }

    private fun cancel(job: Job) {
        if (jobs[job.id] !== job) return
        jobs.remove(job.id)
        // If configuration never acknowledged, allow the next lease to try
        // again. A late callback for the same endpoint no longer owns the page.
        if (jobs.isEmpty() && host == null && route != null) {
            routeGeneration++
            route = null
        }
        job.expiry?.let { main.removeCallbacks(it) }
        job.nativeId?.let { host?.cancel(it); host?.forgetResult(it) }
        job.socket.closeReaderSocket()
    }

    private fun reset() {
        routeGeneration++
        client = null
        route = null
        jobs.values.toList().forEach(::cancel)
        host?.dispose()
        host = null
    }

    override fun onDestroy() {
        destroyed = true
        reset()
        reads.shutdownNow()
        writes.shutdownNow()
        super.onDestroy()
    }

    private fun ensureDirectory(plugin: String) {
        if (directoryOwner == null) {
            // Fail closed even if a future manifest merge drops android:process.
            val process = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) Application.getProcessName()
            else getSystemService(ActivityManager::class.java)?.runningAppProcesses
                ?.firstOrNull { it.pid == Process.myPid() }?.processName
            require(process == "$packageName:mgread_reader")
            require(WebViewFeature.isStartupFeatureSupported(this, WebViewFeature.STARTUP_FEATURE_SET_DATA_DIRECTORY_SUFFIX))
            ProcessGlobalConfig.apply(ProcessGlobalConfig().setDataDirectorySuffix(this, AndroidReaderProtocol.directory(plugin)))
            directoryOwner = plugin
        }
        require(androidReaderAcceptsPlugin(requireNotNull(directoryOwner), plugin,
            WebViewFeature.isFeatureSupported(WebViewFeature.MULTI_PROFILE)))
    }

    private companion object {
        // WebView initialization outlives a bound Service in a cached process.
        var directoryOwner: String? = null
    }
}
