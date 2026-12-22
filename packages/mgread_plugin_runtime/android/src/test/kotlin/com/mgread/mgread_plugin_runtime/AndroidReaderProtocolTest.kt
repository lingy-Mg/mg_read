package com.mgread.mgread_plugin_runtime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.io.EOFException

class AndroidReaderProtocolTest {
    @Test
    fun acceptsOnlyCredentialFreeProxyEndpoints() {
        for (scheme in listOf("http", "https", "socks5")) {
            val route = "$scheme://127.0.0.1:8890"
            assertEquals(route, AndroidReaderProtocol.proxyRule("$route/"))
        }
        assertEquals("https://[::1]:8443", AndroidReaderProtocol.proxyRule("https://[::1]:8443"))
        for (invalid in listOf(
            "direct://host:80", "http://host", "http://user:pass@host:123",
            "http://host:65536", "http://host:0", "https://host:8080/data",
            "http://host:8080?fallback=direct", "http://host:8080#direct",
        )) assertTrue(runCatching { AndroidReaderProtocol.proxyRule(invalid) }.isFailure)
    }

    @Test
    fun processDirectorySurvivesRebindWithoutMixingSingleProfileSources() {
        val first = "org.mgread.one"
        val second = "org.mgread.two"
        val directory = AndroidReaderProtocol.directory(first)
        assertEquals(directory, AndroidReaderProtocol.directory(first))
        assertNotEquals(directory, AndroidReaderProtocol.directory(second))
        assertTrue(directory.matches(Regex("mgread_reader_[0-9a-f]{32}")))
        assertTrue(androidReaderAcceptsPlugin(first, first, multiProfile = false))
        assertFalse(androidReaderAcceptsPlugin(first, second, multiProfile = false))
        assertTrue(androidReaderAcceptsPlugin(first, second, multiProfile = true))
    }

    @Test
    fun requestAndTenMiBReplyRoundTripAsUtf8WithoutBinderSizedChunks() {
        fun verify(value: String, limit: Int) {
            val out = ByteArrayOutputStream()
            AndroidReaderProtocol.write(out, value, limit)
            assertEquals(value, AndroidReaderProtocol.read(out.toByteArray().inputStream(), limit))
        }
        verify("读".repeat(AndroidReaderProtocol.REQUEST_LIMIT / 3) + "!", AndroidReaderProtocol.REQUEST_LIMIT)
        val body = "📖".repeat(MAX_RESPONSE_BYTES / 4)
        verify("""{"state":"done","response":{"value":"$body"}}""", AndroidReaderProtocol.REPLY_LIMIT)
        assertTrue(AndroidReaderProtocol.REPLY_LIMIT > MAX_RESPONSE_BYTES * 6)
    }

    @Test
    fun rejectsOversizedEmptyAndTruncatedFramesBeforeHandlingTheResult() {
        for (bytes in listOf(byteArrayOf(0, 0, 0, 0), byteArrayOf(127, -1, -1, -1), byteArrayOf(-1, -1, -1, -1))) {
            assertThrows(IllegalArgumentException::class.java) { AndroidReaderProtocol.read(bytes.inputStream(), 100) }
        }
        assertThrows(EOFException::class.java) {
            AndroidReaderProtocol.read(byteArrayOf(0, 0, 0, 2, 1).inputStream(), 100)
        }
        assertThrows(IllegalArgumentException::class.java) {
            AndroidReaderProtocol.write(ByteArrayOutputStream(), "读", 2)
        }
    }
}
