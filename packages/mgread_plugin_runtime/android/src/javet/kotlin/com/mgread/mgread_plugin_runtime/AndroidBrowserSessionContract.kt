/**
 * Android browser-session wire contract.
 *
 * This is a second validation layer for the private Javet bridge. It accepts
 * only reviewed v1 fields. The additive single-page API accepts script source
 * as data but never accepts Cookie, profile handles, or WebView settings.
 * Response bodies permit 10 MiB of UTF-8, matching the JS Core and Windows host.
 */
package com.mgread.mgread_plugin_runtime

import org.json.JSONObject
import java.net.URI

internal data class AndroidBrowserSessionRequest(
    val action: String,
    val body: String?,
    val headers: Map<String, String>,
    val interaction: String,
    val maxResponseBytes: Int,
    val method: String,
    val operation: String,
    val pluginId: String,
    val pluginName: String = pluginId,
    val presentation: String,
    val selector: String,
    val sessionKey: String,
    val text: String?,
    val timeoutMs: Long,
    val transport: String,
    val url: String,
    val pageParams: JSONObject? = null,
    val background: Boolean = false,
    val reservation: String? = null,
    val input: String? = null,
    val sourceNetwork: Boolean = false,
) {
    // Page navigation includes plugin-owned HTTP setup pages. Only the legacy
    // session transport enforces an HTTPS origin across every redirect.
    val origin: String = if (url.isEmpty() || operation.startsWith("page.")) "" else originOf(url)
    val profileHttp: Boolean get() = operation == "request" && transport == "http"
    val isControl: Boolean get() = operation == "page.close" || operation == "page.hide" ||
        operation == "page.show" || operation == "page.release" || operation == "debug"

    val headless: Boolean get() = input == "headless"
    val verification: Boolean get() = pluginId.startsWith("mgdialog_")

    // Selected by the host, never accepted as a WebView setting from a plugin.
    val mobileUserAgent: String? get() = if (pluginId == "org.mgread.hgeme") {
        "Mozilla/5.0 (Linux; Android 10; K) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/152.0.0.0 Mobile Safari/537.36"
    } else null

    fun acceptsDocument(previous: String?, current: String, marked: Boolean): Boolean {
        if (!current.startsWith("https://") && !current.startsWith("http://")) return false
        // A fragment-only navigation stays in the same document. Reloading the
        // exact URL still requires a fresh document, even if it is same-origin.
        if (marked && (previous == null || previous == current || current != url ||
                previous.substringBefore('#') != current.substringBefore('#'))
        ) return false
        return operation == "page.navigate" || runCatching { originOf(current) == origin }.getOrDefault(false)
    }

    fun admissionError(hasPage: Boolean, foreground: Boolean, pinned: Boolean): String? {
        if (operation == "page.release") return null
        // Discovery or a queued search must not replace an in-progress login.
        if (mobileUserAgent != null && foreground && !pinned && operation == "page.open" &&
            presentation == "hidden") return "interaction_required"
        if (!hasPage && operation.startsWith("page.") && operation != "page.open" && operation != "page.close") {
            return "unsupported"
        }
        if (background || headless) {
            if (presentation == "visible" || operation == "page.show" || operation == "debug") return "interaction_required"
            if (!profileHttp && (foreground || pinned)) return "interaction_required"
        }
        return null
    }

    companion object {
        private val allowedHeaders = setOf(
            "accept",
            "accept-language",
            "content-type",
            "origin",
            "referer",
        )

        fun parse(raw: String): AndroidBrowserSessionRequest {
            require(raw.toByteArray(Charsets.UTF_8).size <= MAX_REQUEST_BYTES)
            val value = JSONObject(raw)
            require(value.optInt("version", -1) == 1)
            val pluginId = value.requiredString("pluginId", 160)
            require(PLUGIN_ID.matches(pluginId))
            val operation = value.optString("operation", "request")
            if (pluginId.startsWith("mgdialog_") || value.has("dialogUrl")) {
                require(VERIFICATION_ID.matches(pluginId) && operation == "page.open")
                require(value.opt("visible") == true && !value.optBoolean("background"))
                require(!value.has("reservation") && !value.has("network") && !value.has("input"))
                require(isVerificationUrl(value.requiredString("dialogUrl", 100)))
            }
            require(!value.has("background") || value.opt("background") is Boolean)
            val background = value.optBoolean("background", false)
            if (operation.startsWith("page.") || operation == "debug") {
                return parsePage(value, pluginId, operation, background)
            }
            val sessionKey = value.requiredString("sessionKey", 64)
            require(SESSION_KEY.matches(sessionKey))
            val url = value.requiredString("url", ContentLimits.upstreamUrlCharacters)
            originOf(url)
            require(operation == "request" || operation == "interaction")
            if (operation == "interaction") {
                val action = value.requiredString("action", 16)
                require(action == "coordinates" || action == "native-input" || action == "control-click")
                val presentation = value.requiredString("presentation", 7)
                require(presentation == "hidden" || presentation == "visible")
                val timeoutMs = value.optLong("timeoutMs", -1L)
                require(timeoutMs in 1L..MAX_TIMEOUT_MILLIS)
                val selector = value.requiredString("selector", 512)
                val text = if (value.isNull("text")) null else value.optString("text", "")
                require(action != "native-input" || (text != null && text.length <= 16 * 1024))
                require(action == "native-input" || text == null)
                return AndroidBrowserSessionRequest(
                    action = action,
                    body = null,
                    headers = emptyMap(),
                    interaction = "allow",
                    maxResponseBytes = 1,
                    method = "GET",
                    operation = operation,
                    pluginId = pluginId,
                    pluginName = pluginId,
                    presentation = presentation,
                    selector = selector,
                    sessionKey = sessionKey,
                    text = text,
                    timeoutMs = timeoutMs,
                    transport = "webview",
                    url = url,
                    background = background,
                )
            }
            val method = value.requiredString("method", 4)
            require(method == "GET" || method == "POST")
            val interaction = value.requiredString("interaction", 8)
            require(interaction == "allow" || interaction == "silent")
            val presentation = value.requiredString("presentation", 7)
            require(presentation == "hidden" || presentation == "visible")
            val transport = value.requiredString("transport", 7)
            require(transport == "html" || transport == "http" || transport == "webview")
            val timeoutMs = value.optLong("timeoutMs", -1L)
            // The Runtime has already deducted time spent waiting in its queue.
            require(timeoutMs in 1L..MAX_TIMEOUT_MILLIS)
            val maxResponseBytes = value.optInt("maxResponseBytes", -1)
            require(isAllowedBrowserResponseSize(maxResponseBytes))
            val body = if (value.isNull("body")) null else value.getString("body")
            require(method != "GET" || body == null)
            val headers = parseHeaders(value.getJSONObject("headers"), url)
            return AndroidBrowserSessionRequest(
                action = "",
                body = body,
                headers = headers,
                interaction = interaction,
                maxResponseBytes = maxResponseBytes,
                method = method,
                operation = operation,
                pluginId = pluginId,
                pluginName = pluginId,
                presentation = presentation,
                selector = "",
                sessionKey = sessionKey,
                text = null,
                timeoutMs = timeoutMs,
                transport = transport,
                url = url,
                background = background,
            )
        }

        private fun parsePage(
            value: JSONObject,
            pluginId: String,
            operation: String,
            background: Boolean,
        ): AndroidBrowserSessionRequest {
            require(operation in PAGE_OPERATIONS)
            val timeoutMs = value.optLong("timeoutMs", -1L)
            val limit = if (value.has("dialogUrl")) 180_000L else MAX_TIMEOUT_MILLIS
            require(timeoutMs in 1L..limit)
            val pluginName = value.requiredString("pluginName", 128)
            val input = if (value.has("input")) {
                require(operation != "debug" && operation !in setOf("page.show", "page.hide", "page.close", "page.release"))
                require(!value.optBoolean("visible"))
                value.requiredString("input", 8).also { require(it == "headless") }
            } else null
            val sourceNetwork = value.has("network")
            if (sourceNetwork) {
                // A plugin may select the host's existing route, never an endpoint.
                require(value.opt("network") == "source" && input == null && !value.optBoolean("visible"))
                require(operation in SOURCE_READER_OPERATIONS)
            }
            val reservation = if (sourceNetwork || input != null || operation == "page.release" || (operation == "page.open" && value.has("reservation"))) {
                value.requiredString("reservation", 36).also { require(RESERVATION_ID.matches(it)) }
            } else null
            val url = when (operation) {
                "page.navigate", "page.fetch" -> value.requiredHttpUrl("url")
                "page.open" -> value.optString("dialogUrl", "")
                else -> ""
            }
            when (operation) {
                "debug" -> {
                    val action = value.requiredString("action", 8)
                    require(action == "enter" || action == "show" || action == "exit")
                }
                "page.open" -> require(value.opt("visible") is Boolean)
                "page.evaluate" -> value.requiredString("code", 512 * 1024)
                "page.cdp" -> {
                    value.requiredString("method", 256)
                    require(value.opt("params") is JSONObject)
                    require(value.getJSONObject("params").toString().toByteArray(Charsets.UTF_8).size <= 512 * 1024)
                }
                "page.fetch" -> {
                    val method = value.requiredString("method", 32)
                    require(METHOD.matches(method))
                    require(value.optString("responseType") in setOf("text", "json", "base64"))
                    require(value.opt("headers") is JSONObject)
                    value.getJSONObject("headers").keys().forEach { name ->
                        require(name.isNotBlank() && name.length <= 256)
                        require(value.getJSONObject("headers").getString(name).length <= 64 * 1024)
                    }
                    require(value.isNull("body") || value.opt("body") is String)
                }
                "page.click" -> {
                    require(value.optDouble("x", Double.NaN).let { it.isFinite() && it in 0.0..100_000.0 })
                    require(value.optDouble("y", Double.NaN).let { it.isFinite() && it in 0.0..100_000.0 })
                }
                "page.input" -> value.requiredString("text", 64 * 1024)
                "page.key" -> {
                    require(value.optString("key") in PAGE_KEYS)
                    val modifiers = value.optJSONArray("modifiers") ?: throw IllegalArgumentException()
                    require(modifiers.length() <= 3)
                    repeat(modifiers.length()) { require(modifiers.getString(it) in PAGE_MODIFIERS) }
                }
                "page.waitText" -> {
                    value.requiredString("text", 64 * 1024)
                    require(value.optString("scope") in setOf("text", "html"))
                }
            }
            return AndroidBrowserSessionRequest(
                action = "",
                body = null,
                headers = emptyMap(),
                interaction = "silent",
                maxResponseBytes = MAX_RESPONSE_BYTES,
                method = "GET",
                operation = operation,
                pluginId = pluginId,
                pluginName = pluginName,
                presentation = if (operation == "page.open" && value.optBoolean("visible")) "visible" else "hidden",
                selector = "",
                sessionKey = "",
                text = null,
                timeoutMs = timeoutMs,
                transport = "webview",
                url = url,
                pageParams = value,
                background = background || input == "headless" || sourceNetwork,
                reservation = reservation,
                input = input,
                sourceNetwork = sourceNetwork,
            )
        }

        private fun parseHeaders(value: JSONObject, url: String): Map<String, String> {
            require(value.length() <= 16)
            val requestOrigin = originOf(url)
            return buildMap {
                value.keys().forEach { name ->
                    val normalized = name.lowercase()
                    require(normalized in allowedHeaders)
                    val header = value.getString(name)
                    require(header.length <= 1024)
                    if (normalized == "origin" || normalized == "referer") {
                        require(originOf(URI(url).resolve(header).toString()) == requestOrigin)
                    }
                    put(normalized, header)
                }
            }
        }
    }
}

private val SOURCE_READER_OPERATIONS = setOf(
    "page.open", "page.release", "page.navigate", "page.getUrl", "page.evaluate",
    "page.html", "page.fetch", "page.waitText",
)

/** All changes are on Android's main thread. HTTP jobs retain the same profile
 * during the transfer without consuming the exclusive DOM/navigation slot. */
internal class AndroidBrowserSessionWork {
    var page: String? = null
        private set
    private val http = mutableSetOf<String>()
    private var reservation: String? = null
    private var reservedUntil = 0L
    private var headless = false

    // A withPage callback can be between commands while another plugin opens
    // its page. Only its matching release, expiry or close may end the hold.
    fun reserve(id: String, deadlineUnixMs: Long, hiddenInput: Boolean = false) {
        reservation = id
        reservedUntil = deadlineUnixMs
        headless = hiddenInput
    }

    fun hiddenError(id: String?, now: Long): String? = when {
        !headless -> "cancelled"
        else -> reservationError(id, now)
    }

    fun reservationError(id: String?, now: Long): String? = when {
        id == null || id != reservation -> "cancelled"
        now >= reservedUntil -> "timeout"
        else -> null
    }

    fun releaseReservation(id: String): Boolean {
        if (reservation != id) return false
        reservation = null
        headless = false
        return true
    }

    fun mayEvict(now: Long): Boolean = idle && (reservation == null || now >= reservedUntil)

    fun acquire(id: String, request: AndroidBrowserSessionRequest): Boolean {
        if (request.profileHttp) return http.add(id)
        if (page != null) return false
        page = id
        return true
    }

    fun owns(id: String): Boolean = id == page || id in http

    /** True only if caller owned the page and may stop navigation or expire scripts. */
    fun release(id: String): Boolean {
        if (page == id) {
            page = null
            return true
        }
        http.remove(id)
        return false
    }

    val idle: Boolean get() = page == null && http.isEmpty()

    fun drain(): List<String> {
        val ids = listOfNotNull(page) + http
        reservation = null
        headless = false
        http.clear()
        page = null
        return ids
    }
}

private fun JSONObject.requiredHttpUrl(name: String): String {
    val value = requiredString(name, ContentLimits.upstreamUrlCharacters)
    val uri = URI(value)
    require((uri.scheme == "https" || uri.scheme == "http") && uri.rawUserInfo == null && uri.host != null)
    return uri.toString()
}

internal fun originOf(value: String): String {
    val uri = URI(value)
    require(uri.scheme == "https" && uri.rawUserInfo == null && uri.host != null)
    val port = if (uri.port == -1 || uri.port == 443) "" else ":${uri.port}"
    return "https://${uri.host.lowercase()}$port"
}

private fun JSONObject.requiredString(name: String, maximumLength: Int): String {
    val value = getString(name)
    require(value.isNotBlank() && value.length <= maximumLength)
    return value
}

private val PLUGIN_ID = Regex("^[a-z0-9]+(?:[._-][a-z0-9]+)+$")
private val VERIFICATION_ID = Regex("mgdialog_[a-f0-9]{32}")
private val VERIFICATION_URL = Regex("http://127\\.0\\.0\\.1:([1-9][0-9]{0,4})/[a-f0-9]{48}")

internal fun isVerificationUrl(value: String): Boolean {
    val match = VERIFICATION_URL.matchEntire(value) ?: return false
    return match.groupValues[1].toInt() in 1..65535
}

private val SESSION_KEY = Regex("^[A-Za-z0-9._-]{1,64}$")
private val RESERVATION_ID = Regex("[0-9a-fA-F]{8}-(?:[0-9a-fA-F]{4}-){3}[0-9a-fA-F]{12}")
private val METHOD = Regex("^[A-Z]+$")
private val PAGE_OPERATIONS = setOf(
    "debug",
    "page.open", "page.show", "page.hide", "page.close", "page.release", "page.navigate",
    "page.evaluate", "page.html", "page.fetch", "page.click", "page.input",
    "page.key", "page.cdp", "page.waitText", "page.getUrl",
)
private val PAGE_KEYS = setOf(
    "Enter", "Tab", "Escape", "ArrowUp", "ArrowDown", "ArrowLeft", "ArrowRight",
    "PageUp", "PageDown", "Home", "End", "Backspace", "Delete",
)
private val PAGE_MODIFIERS = setOf("alt", "control", "shift")
private const val MAX_REQUEST_BYTES = 1024 * 1024
internal const val MAX_RESPONSE_BYTES = 10 * 1024 * 1024
internal fun isAllowedBrowserResponseSize(bytes: Int): Boolean = bytes in 1..MAX_RESPONSE_BYTES
private const val MAX_TIMEOUT_MILLIS = 120_000L
