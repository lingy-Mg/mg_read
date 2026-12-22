package com.mgread.mgread_plugin_runtime

import java.io.File
import java.util.concurrent.TimeUnit
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test

/** Runs the host's actual JavaScript wrapper, independent of the Android UI.
 * This is an offline serialization and cancellation test, not device evidence. */
class AndroidWebViewScriptTest {
    @Test
    fun asyncScriptPreservesJsonRejectsInvalidAndOversizeValuesAndRevokesLateResults() {
        val tool = when {
            System.getProperty("os.name").orEmpty().startsWith("Windows") -> "node-v26.10.0-win-x64/node.exe"
            System.getProperty("os.name") == "Mac OS X" && System.getProperty("os.arch") == "aarch64" ->
                "node-v26.10.0-darwin-arm64/bin/node"
            else -> ""
        }
        assumeTrue("Requires a repository-pinned Node host", tool.isNotEmpty())
        val node = generateSequence(File(".").absoluteFile) { it.parentFile }
            .map { File(it, "packages/mg_read_node_runtime/tools/$tool") }
            .first { it.isFile }
        val start = androidStartPageAsyncScript("test", "return {value: globalThis.fixture};", 64)
        val pending = androidStartPageAsyncScript("pending", """
            token.signal.addEventListener('abort', () => globalThis.aborted = true);
            return await new Promise(resolve => { globalThis.resume = resolve; });
        """.trimIndent())
        val script = """
            import assert from 'node:assert/strict';
            const tick = () => new Promise(resolve => setImmediate(resolve));
            async function run(value) {
              globalThis.fixture = value;
              $start;
              await tick();
              const result = JSON.parse(${androidPollPageAsyncScript("test")});
              assert.equal(Object.keys(globalThis.__mgreadPageJobs).length, 0);
              return result;
            }
            const good = [null, false, 3.14, "文本", {nested:["a", 2]}];
            assert.deepEqual((await run(good)).response.value, good);
            const cycle = {}; cycle.back = cycle;
            for (const value of [NaN, Infinity, 1n, cycle, {field:undefined}, [new Set()], Array(1)]) {
              assert.equal((await run(value)).code, 'plugin_execution_failed');
            }
            // The JSON string literal includes two quote bytes, HTML/text does not.
            assert.equal((await run('字'.repeat(20) + 'ab')).ok, true);
            assert.equal((await run('字'.repeat(21))).code, 'overloaded');
            ${androidStartPageAsyncScript("html", "return {html:'字a'};", 4)};
            await tick();
            assert.equal(JSON.parse(${androidPollPageAsyncScript("html")}).response.html, '字a');
            ${androidStartPageAsyncScript("html", "return {html:'字ab'};", 4)};
            await tick();
            assert.equal(JSON.parse(${androidPollPageAsyncScript("html")}).code, 'overloaded');
            $pending;
            assert.equal(${androidPollPageAsyncScript("pending")}, null);
            ${androidExpirePageAsyncScript("pending")};
            assert.equal(globalThis.aborted, true);
            globalThis.resume({value:'late'});
            await tick();
            assert.equal(JSON.parse(${androidPollPageAsyncScript("pending")}).code, 'cancelled');
            assert.equal(Object.keys(globalThis.__mgreadPageJobs).length, 0);
            assert.equal(Object.keys(globalThis.__mgreadPageResults).length, 0);
        """.trimIndent()
        val process = ProcessBuilder(node.absolutePath, "--input-type=module", "-")
            .redirectErrorStream(true).start()
        try {
            process.outputStream.bufferedWriter(Charsets.UTF_8).use { it.write(script) }
            assertTrue("Script test timed out", process.waitFor(15, TimeUnit.SECONDS))
            assertEquals(process.inputStream.bufferedReader().use { it.readText().take(2048) }, 0, process.exitValue())
        } finally {
            if (process.isAlive) process.destroyForcibly()
        }
    }
}
