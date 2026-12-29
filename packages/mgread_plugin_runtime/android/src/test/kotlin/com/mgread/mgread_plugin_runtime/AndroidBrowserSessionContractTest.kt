package com.mgread.mgread_plugin_runtime

import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test

class AndroidBrowserSessionContractTest {
    @Test
    fun mobileLoginCannotBeReplacedBySilentRefreshUntilDismissed() {
        val normal = htmlRequest().copy(operation = "page.open")
        val mobile = normal.copy(pluginId = "org.mgread.hgeme")
        assertNull(normal.mobileUserAgent)
        assertTrue(mobile.mobileUserAgent!!.contains("Mobile Safari"))
        assertEquals(mobile.mobileUserAgent, mobile.copy(presentation = "visible").mobileUserAgent)
        assertEquals("interaction_required", mobile.admissionError(true, true, false))
        assertNull(mobile.admissionError(true, false, false))
        assertNull(mobile.copy(operation = "page.release").admissionError(true, true, false))
        assertNull(mobile.copy(presentation = "visible").admissionError(true, true, false))
        assertNull(normal.admissionError(true, true, false))
    }

    @Test
    fun verificationOnlyAcceptsTheOneShotLoopbackRoute() {
        val path = "b".repeat(48)
        val url = "http://127.0.0.1:42001/$path"
        assertTrue(isVerificationUrl(url))
        for (invalid in listOf(
            "http://localhost:42001/$path", "https://example.com:42001/$path",
            "http://127.0.0.1:65536/$path", "http://127.0.0.1:0/$path",
            "http://127.0.0.1:42001/", "$url?redirect=true", "$url#secret", "${url}a",
        )) assertFalse(isVerificationUrl(invalid))
        assertFalse(htmlRequest().copy(pluginId = "mgaccount_" + "b".repeat(32)).verification)
        assertFalse(htmlRequest().verification)
    }

    @Test
    fun queuedInputChecksBothDeadlinesAndCancellationBeforeCommittingOnce() {
        var commits = 0
        fun run(cancelled: Boolean = false, job: Long = 110, lease: Long = 120, uptime: Long = 19) =
            androidCommitPendingInput(cancelled, job, lease, 100, 20, uptime) { commits++; true }
        assertEquals("cancelled", run(cancelled = true))
        assertEquals("timeout", run(job = 100))
        assertEquals("timeout", run(lease = 100))
        assertEquals("interaction_required", run(uptime = 20))
        assertEquals(0, commits)
        assertNull(run())
        assertEquals(1, commits)
        assertEquals("plugin_execution_failed", androidCommitPendingInput(false, 110, 120, 100, 20, 19) {
            commits++
            throw IllegalStateException("lost connection")
        })
        assertEquals(2, commits)
    }

    @Test
    fun browserResponseBudgetAllowsTenMiBAndRejectsOneByteMore() {
        assertTrue(isAllowedBrowserResponseSize(10 * 1024 * 1024))
        assertTrue(!isAllowedBrowserResponseSize(10 * 1024 * 1024 + 1))
        assertTrue(!isAllowedBrowserResponseSize(0))
    }
    @Test
    fun normalizesSecureOriginsWithoutLosingNonDefaultPorts() {
        assertEquals("https://example.com", originOf("https://EXAMPLE.com/protected"))
        assertEquals("https://example.com:8443", originOf("https://example.com:8443/"))
    }

    private fun htmlRequest() = AndroidBrowserSessionRequest(
        action = "",
        body = null,
        headers = mapOf("accept" to "text/html"),
        interaction = "silent",
        maxResponseBytes = 4096,
        method = "GET",
        operation = "request",
        pluginId = "org.mgread.fixture",
        presentation = "hidden",
        selector = "",
        sessionKey = "fixture",
        text = null,
        timeoutMs = 5000L,
        transport = "html",
        url = "https://example.com/",
    )

    @Test
    fun acceptsRenderedHtmlTransport() {
        assertEquals("html", htmlRequest().transport)
    }

    @Test
    fun pluginHttpConfigurationAndHttpsSessionHaveSeparateUrlPolicies() {
        val local = "http://127.0.0.1:1234/configure"
        val page = htmlRequest().copy(operation = "page.navigate", url = local)
        assertTrue(page.acceptsDocument("about:blank", local, marked = false))
        assertFalse(page.acceptsDocument(null, "about:blank", marked = false))
        assertThrows(IllegalArgumentException::class.java) { htmlRequest().copy(url = local) }
        assertThrows(IllegalArgumentException::class.java) { originOf("https://name:secret@example.com/") }
    }

    @Test
    fun previousCompleteDocumentDoesNotCountAsNavigationEvenOnSameUrl() {
        val next = "https://example.com/chapter/2"
        val previous = "https://example.com/chapter/1"
        val request = htmlRequest().copy(url = next)
        assertFalse(request.acceptsDocument(previous, previous, marked = true))
        assertFalse(request.acceptsDocument(next, next, marked = true))
        assertTrue(request.acceptsDocument(next, next, marked = false))
        assertTrue(request.copy(url = "$next#body").acceptsDocument(next, "$next#body", marked = true))
        assertFalse(request.acceptsDocument(previous, "https://another.example/", marked = false))
        val page = request.copy(operation = "page.navigate")
        assertFalse(page.acceptsDocument(previous, previous, marked = true))
        assertTrue(page.acceptsDocument(previous, "https://another.example/", marked = false))
    }

    @Test
    fun closedPageOnlyOpensExplicitlyAndBackgroundRequestsDoNotTouchTheForeground() {
        val read = htmlRequest().copy(operation = "page.evaluate")
        assertEquals("unsupported", read.admissionError(false, false, false))
        assertNull(read.copy(operation = "page.open").admissionError(false, false, false))
        assertNull(read.copy(operation = "page.close").admissionError(false, false, false))
        for (operation in listOf("page.open", "page.show", "page.hide", "page.close", "page.input", "page.evaluate", "request")) {
            val background = read.copy(operation = operation, background = true)
            assertEquals("interaction_required", background.admissionError(true, true, false))
            assertEquals("interaction_required", background.admissionError(true, false, true))
        }
        val background = read.copy(background = true)
        assertNull(background.admissionError(true, false, false))
        assertEquals("interaction_required", background.copy(operation = "page.show").admissionError(true, false, false))
        assertEquals("interaction_required", background.copy(operation = "page.open", presentation = "visible")
            .admissionError(false, false, false))
        assertNull(htmlRequest().copy(transport = "http", background = true).admissionError(true, true, true))
    }

    @Test
    fun headlessRequiresAHiddenPageEvenIfCallerOmitsBackground() {
        val reservation = "55555555-5555-4555-8555-555555555555"
        for (operation in listOf("page.open", "page.click", "page.input", "page.key", "page.evaluate", "page.navigate")) {
            val request = htmlRequest().copy(operation = operation, reservation = reservation, input = "headless")
            assertNull(request.admissionError(true, false, false))
            assertEquals("interaction_required", request.admissionError(true, true, false))
            assertEquals("interaction_required", request.admissionError(true, false, true))
            assertEquals("interaction_required", request.copy(presentation = "visible").admissionError(true, false, false))
        }
    }

    @Test
    fun onlyTheCurrentExplicitReservationCanUseOffscreenInput() {
        val work = AndroidBrowserSessionWork()
        work.reserve("legacy", 50)
        assertEquals("cancelled", work.hiddenError("legacy", 10))
        work.reserve("new", 100, hiddenInput = true)
        assertFalse(work.releaseReservation("legacy"))
        assertEquals("cancelled", work.hiddenError("legacy", 10))
        assertEquals("cancelled", work.hiddenError(null, 10))
        assertNull(work.hiddenError("new", 99))
        assertEquals("timeout", work.hiddenError("new", 100))
        assertTrue(work.releaseReservation("new"))
        assertEquals("cancelled", work.hiddenError("new", 10))
        work.reserve("other", 100, hiddenInput = true)
        work.drain()
        assertEquals("cancelled", work.hiddenError("other", 10))
    }

    @Test
    fun visibleInputCanTapToFocusButKeysAndTextCannotStealFocus() {
        for (operation in listOf("page.click", "page.input", "page.key")) {
            assertFalse(androidPageInputAllowed(operation, visible = false, focused = true))
            assertTrue(androidPageInputAllowed(operation, visible = true, focused = true))
            assertEquals(operation == "page.click", androidPageInputAllowed(operation, visible = true, focused = false))
        }
    }

    @Test
    fun nativeTapUsesTheZoomedViewportAndRejectsClippedOrInvalidCoordinates() {
        fun point(x: Double, y: Double, scale: Float = 2.5f) =
            androidWebViewTapPoint(x, y, scale, left = 10, top = 5, right = 300, bottom = 200)

        assertEquals(10f to 5f, point(4.0, 2.0))
        assertEquals(20f to 10f, point(4.0, 2.0, 5f))
        assertNull(point(3.999, 2.0))
        assertNull(point(4.0, 1.999))
        assertNull(point(120.0, 2.0))
        assertNull(point(4.0, 80.0))
        assertNull(point(119.99999999, 2.0))
        assertNull(point(Double.NaN, 2.0))
        assertNull(point(4.0, Double.POSITIVE_INFINITY))
        assertNull(point(4.0, 2.0, 0f))
        assertNull(point(4.0, 2.0, Float.NaN))
        assertNull(point(4.0, 2.0, Float.POSITIVE_INFINITY))
    }

    @Test
    fun profileHttpCanRunBesideOneExclusivePageWithoutReleasingIt() {
        val work = AndroidBrowserSessionWork()
        val page = htmlRequest().copy(operation = "page.navigate")
        val http = htmlRequest().copy(transport = "http")
        assertTrue(work.acquire("navigation", page))
        assertFalse(work.acquire("conflict", htmlRequest()))
        assertTrue(work.acquire("one", http))
        assertTrue(work.acquire("two", http))
        assertFalse(work.release("one"))
        assertEquals("navigation", work.page)
        assertTrue(work.release("navigation"))
        assertFalse(work.idle)
        assertTrue(work.acquire("new", page))
        assertFalse(work.release("navigation"))
        assertTrue(work.owns("new"))
        assertEquals(setOf("new", "two"), work.drain().toSet())
        assertTrue(work.idle)
        assertFalse(work.owns("two"))
        assertTrue(work.acquire("reopened", page))
        assertFalse(work.release("new"))
        assertEquals("reopened", work.page)
    }

    @Test
    fun reservationProtectsIdleGapsUntilMatchingReleaseExpiryOrClose() {
        val first = "55555555-5555-4555-8555-555555555555"
        val second = "11111111-1111-4111-8111-111111111111"
        val work = AndroidBrowserSessionWork()
        assertTrue(work.mayEvict(0))
        work.reserve(first, 500)
        assertFalse(work.mayEvict(499))
        assertTrue(work.mayEvict(500))
        work.reserve(second, 1000)
        work.releaseReservation(first)
        assertFalse(work.mayEvict(501))
        work.releaseReservation(second)
        assertTrue(work.mayEvict(501))
        work.reserve(first, 1000)
        work.drain()
        assertTrue(work.mayEvict(502))
        val release = htmlRequest().copy(operation = "page.release", reservation = first, background = true)
        assertTrue(release.isControl)
        assertNull(release.admissionError(false, false, false))
        assertNull(release.admissionError(true, true, true))
    }

    @Test
    fun readerReservationsNeverGrantInputOrLetOldWorkFollowARebind() {
        val work = AndroidBrowserSessionWork()
        work.reserve("reader-1", 500)
        assertNull(work.reservationError("reader-1", 499))
        assertEquals("cancelled", work.hiddenError("reader-1", 499))
        assertEquals("timeout", work.reservationError("reader-1", 500))
        work.reserve("reader-2", 900)
        assertFalse(work.releaseReservation("reader-1"))
        assertEquals("cancelled", work.reservationError("reader-1", 501))
        assertEquals("cancelled", work.reservationError(null, 501))
        assertNull(work.reservationError("reader-2", 501))
        assertTrue(work.releaseReservation("reader-2"))
        assertEquals("cancelled", work.reservationError("reader-2", 502))
    }

    @Test
    fun asyncPageScriptsUseRevocableJobTokensAndDeleteBothSlots() {
        val jobId = "job-\"quoted"
        val start = androidStartPageAsyncScript(jobId, "return {value:true};")
        val poll = androidPollPageAsyncScript(jobId)
        val expire = androidExpirePageAsyncScript(jobId)

        assertTrue(start.contains("globalThis.__mgreadPageJobs[key] = token"))
        assertTrue(start.contains("globalThis.__mgreadPageJobs?.[key] === token"))
        assertTrue(start.contains("const key = \"job-\\\"quoted\";"))
        assertTrue(poll.contains("delete globalThis.__mgreadPageResults"))
        assertTrue(poll.contains("delete globalThis.__mgreadPageJobs"))
        assertTrue(expire.contains("delete globalThis.__mgreadPageJobs"))
        assertTrue(expire.contains("delete globalThis.__mgreadPageResults"))
    }
}
