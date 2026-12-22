/** Bounded, length-prefixed UTF-8 transport for the private WebView process.
 * Binder only carries control records and a connected file descriptor.
 */
package com.mgread.mgread_plugin_runtime

import java.io.DataInputStream
import java.io.DataOutputStream
import java.io.InputStream
import java.io.OutputStream
import java.net.URI
import java.security.MessageDigest

internal object AndroidReaderProtocol {
    const val START = 1
    const val CANCEL = 2
    const val DISPOSE = 3
    const val MAX_JOBS = 8
    const val REQUEST_LIMIT = 1024 * 1024
    // A control character in a legal 10 MiB string can occupy six JSON bytes.
    const val REPLY_LIMIT = 6 * MAX_RESPONSE_BYTES + REQUEST_LIMIT
    const val MAX_TIMEOUT = 120_000L

    fun error(code: String) = """{"state":"error","code":"$code"}"""

    fun read(input: InputStream, limit: Int): String {
        val source = DataInputStream(input)
        val length = source.readInt()
        require(length in 1..limit)
        val bytes = ByteArray(length)
        source.readFully(bytes)
        return String(bytes, Charsets.UTF_8)
    }

    fun write(output: OutputStream, value: String, limit: Int) {
        require(value.length in 1..limit)
        val bytes = value.toByteArray(Charsets.UTF_8)
        require(bytes.size <= limit)
        DataOutputStream(output).apply {
            writeInt(bytes.size)
            write(bytes)
            flush()
        }
    }

    fun proxyRule(raw: String): String {
        require(raw.length in 1..2048)
        val endpoint = URI(raw)
        require(endpoint.scheme in setOf("http", "https", "socks5"))
        require(!endpoint.host.isNullOrBlank() && endpoint.port in 1..65535)
        require(endpoint.userInfo == null && endpoint.query == null && endpoint.fragment == null)
        require(endpoint.rawPath.isNullOrEmpty() || endpoint.rawPath == "/")
        return endpoint.scheme + "://" + endpoint.rawAuthority
    }

    // Devices without MULTI_PROFILE must never reuse a different plugin's
    // default profile, including after Android reclaims and recreates the process.
    fun directory(pluginId: String): String = "mgread_reader_" +
        MessageDigest.getInstance("SHA-256").digest(pluginId.toByteArray(Charsets.UTF_8))
            .take(16).joinToString("") { "%02x".format(it) }
}

/** A single-profile process cannot change owners, even after the Service unbinds. */
internal fun androidReaderAcceptsPlugin(owner: String, plugin: String, multiProfile: Boolean): Boolean =
    owner == plugin || multiProfile
