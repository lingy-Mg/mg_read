/** Main-process owner of an opt-in anonymous reader service. All state changes
 * and callbacks run on the UI thread. Socket IO never runs on that thread.
 */
package com.mgread.mgread_plugin_runtime

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.os.Binder
import android.os.Bundle
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.Message
import android.os.Messenger
import android.os.ParcelFileDescriptor
import android.os.SystemClock
import android.system.Os
import android.system.OsConstants
import java.io.FileInputStream
import java.io.FileOutputStream
import java.util.concurrent.SynchronousQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

internal class AndroidReaderClient(context: Context) {
    private val app = context.applicationContext
    private val main = Handler(Looper.getMainLooper())
    private val token = Binder()
    private val pending = linkedMapOf<String, Call>()
    private val idle = Runnable { if (pending.isEmpty()) disconnect() }
    private val io = ThreadPoolExecutor(
        0, AndroidReaderProtocol.MAX_JOBS, 15L, TimeUnit.SECONDS, SynchronousQueue(),
    )
    private var connection: ServiceConnection? = null
    private var remote: Messenger? = null
    private var disposed = false

    private class Call(val id: String, val raw: String, val proxy: String, val pluginId: String, val reply: (String) -> Unit) {
        val started = SystemClock.elapsedRealtime()
        var socket: ParcelFileDescriptor? = null
        var expiry: Runnable? = null
    }

    fun start(id: String, raw: String, proxy: String, pluginId: String, onResult: (String) -> Unit) {
        if (disposed || id in pending || pending.size >= AndroidReaderProtocol.MAX_JOBS) {
            onResult(AndroidReaderProtocol.error(if (disposed) "cancelled" else "overloaded"))
            return
        }
        if (runCatching { AndroidReaderProtocol.proxyRule(proxy) }.isFailure) {
            onResult(AndroidReaderProtocol.error("unsupported"))
            return
        }
        main.removeCallbacks(idle)
        val call = Call(id, raw, proxy, pluginId, onResult)
        pending[id] = call
        call.expiry = Runnable { abort(call, "timeout") }.also {
            main.postDelayed(it, AndroidReaderProtocol.MAX_TIMEOUT)
        }
        if (remote != null) send(call) else if (connection == null) connect()
    }

    fun cancel(id: String) {
        pending[id]?.let { abort(it, "cancelled") }
    }

    fun dispose() {
        if (disposed) return
        disposed = true
        disconnect()
        pending.values.toList().forEach { finish(it, AndroidReaderProtocol.error("cancelled")) }
        io.shutdownNow()
    }

    private fun connect() {
        val candidate = object : ServiceConnection {
            override fun onServiceConnected(name: ComponentName, binder: IBinder) {
                if (connection !== this) return
                remote = Messenger(binder)
                pending.values.toList().forEach { send(it) }
            }
            override fun onServiceDisconnected(name: ComponentName) = lost(this)
            override fun onBindingDied(name: ComponentName) = lost(this)
            override fun onNullBinding(name: ComponentName) = lost(this)
        }
        connection = candidate
        val bound = runCatching {
            app.bindService(Intent(app, AndroidReaderService::class.java), candidate, Context.BIND_AUTO_CREATE)
        }.getOrDefault(false)
        if (!bound) lost(candidate)
    }

    private fun lost(candidate: ServiceConnection) {
        if (connection !== candidate) return
        disconnect()
        pending.values.toList().forEach { finish(it, AndroidReaderProtocol.error("unsupported")) }
    }

    private fun disconnect() {
        main.removeCallbacks(idle)
        runCatching { remote?.send(message(AndroidReaderProtocol.DISPOSE)) }
        remote = null
        connection?.let { runCatching { app.unbindService(it) } }
        connection = null
    }

    private fun message(kind: Int, id: String? = null): Message = Message.obtain(null, kind).apply {
        data = Bundle().apply {
            putBinder("client", token)
            putString("id", id)
        }
    }

    private fun send(call: Call) {
        val service = remote ?: return
        if (pending[call.id] !== call || call.socket != null) return
        try {
            val (local, peer) = ParcelFileDescriptor.createSocketPair()
            call.socket = local
            peer.use {
                val request = message(AndroidReaderProtocol.START, call.id)
                request.data.apply {
                    putParcelable("socket", peer)
                    putString("proxy", call.proxy)
                    putString("plugin", call.pluginId)
                    putLong("started", call.started)
                }
                service.send(request)
            }
            io.execute {
                val result = runCatching {
                    AndroidReaderProtocol.write(FileOutputStream(local.fileDescriptor), call.raw, AndroidReaderProtocol.REQUEST_LIMIT)
                    AndroidReaderProtocol.read(FileInputStream(local.fileDescriptor), AndroidReaderProtocol.REPLY_LIMIT)
                }.getOrElse { AndroidReaderProtocol.error("plugin_execution_failed") }
                main.post { finish(call, result) }
            }
        } catch (_: Exception) {
            abort(call, "overloaded")
        }
    }

    private fun abort(call: Call, code: String) {
        if (pending[call.id] !== call) return
        if (call.socket != null) runCatching { remote?.send(message(AndroidReaderProtocol.CANCEL, call.id)) }
        finish(call, AndroidReaderProtocol.error(code))
    }

    private fun finish(call: Call, result: String) {
        if (pending[call.id] !== call) return
        pending.remove(call.id)
        call.expiry?.let { main.removeCallbacks(it) }
        call.socket?.closeReaderSocket()
        // A withPage callback may be between commands until its 120s deadline.
        if (!disposed && pending.isEmpty() && connection != null) {
            // A timed-out bind must not strand the next open behind it.
            if (remote == null) disconnect()
            else main.postDelayed(idle, AndroidReaderProtocol.MAX_TIMEOUT + 5000)
        }
        call.reply(result)
    }
}

internal fun ParcelFileDescriptor.closeReaderSocket() {
    // close() alone need not wake a thread already blocked on a duplicated fd.
    runCatching { Os.shutdown(fileDescriptor, OsConstants.SHUT_RDWR) }
    runCatching { close() }
}
