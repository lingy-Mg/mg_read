/** Exercise the host-authored Javet adapter and the Android Node reverse broker.
 * Only the platform identity and the native callbacks are simulated here.
 */
import assert from "node:assert/strict";
import { readFile } from "node:fs/promises";
import test from "node:test";
import { runInNewContext } from "node:vm";
import { DesktopBrowserSessionBroker } from "../dist/desktop-browser-session.js";
import { createPluginWebViewApi } from "../dist/plugin-webview-page.js";
import { nodeVersionByBackend, runtimeNodeVersion } from "../dist/runtime-version.js";

const source = await readFile(new URL(
  "../../mgread_plugin_runtime/android/src/javet/kotlin/com/mgread/mgread_plugin_runtime/AndroidBrowserBootstrap.kt",
  import.meta.url,
), "utf8");
const script = source.match(/androidBrowserProviderBootstrap\(\): String = """([\s\S]*?)"""\.trimIndent\(\)/)?.[1];
assert.ok(script);

function fixture(t, embedded, reply) {
  const platform = Object.getOwnPropertyDescriptor(process, "platform");
  t.after(() => Object.defineProperty(process, "platform", platform));
  Object.defineProperty(process, "platform", { value: "android" });
  assert.equal(runtimeNodeVersion(embedded), embedded ? nodeVersionByBackend.androidJavet : nodeVersionByBackend.androidProcess);
  const calls = [], cancelled = [];
  const receive = request => {
    calls.push(request);
    return Promise.resolve(reply(request));
  };
  let provider;
  if (embedded) {
    provider = runInNewContext(script + "\nbrowserSession", {
      __mgreadBrowserRequest(payload) {
        const result = receive(JSON.parse(payload));
        return { id: String(calls.length), promise: result.then(response => JSON.stringify({ state: "done", response })) };
      },
      __mgreadBrowserCancel: id => cancelled.push(id),
    });
  } else {
    const broker = new DesktopBrowserSessionBroker("boot:android");
    const host = {
      isClosed: false,
      sendText(raw) {
        const frame = JSON.parse(raw);
        if (frame.type === "host_cancel") return cancelled.push(frame.targetId);
        receive(frame.params).then(result => broker.handleIncoming(host, { ...frame, type: "host_response", result }));
      },
      close() { assert.fail("broker rejected the browser response"); },
    };
    broker.attach(host);
    provider = broker;
  }
  const owner = new AbortController();
  const api = createPluginWebViewApi({
    pluginId: "org.fixture.network", pluginName: "Fixture", provider,
    withScope: action => action({ signal: owner.signal, deadlineUnixMs: String(Date.now() + 5000) }),
  });
  return { api, calls, cancelled, owner };
}

const url = "https://fixture.invalid/read";
for (const embedded of [true, false]) {
  const name = embedded ? "Javet" : "Android Node";
  test(name + " sends the source selection and one reservation through open, every read and release", async t => {
    const { api, calls } = fixture(t, embedded, r => {
      if (r.operation === "page.open") return r.network ? { network: r.network } : {};
      return { html: "content", value: url, url, status: 200, headers: {}, body: "text" };
    });
    await api.withPage({ network: "source", proxy: "http://proxy.invalid:8123" }, async page => {
      await page.navigate(url);
      assert.equal(await page.getUrl(), url);
      assert.equal((await page.waitForSelector("main")).url, url);
      assert.equal((await page.waitForText({ text: "ready", timeoutMs: 1000 })).url, url);
      assert.equal(await page.getHtml(), "content");
      assert.equal(await page.executeJavaScript("return location.href"), url);
      assert.equal((await page.fetch({ url })).body, "text");
    });
    assert.deepEqual(calls.map(r => r.operation), [
      "page.open", "page.navigate", "page.getUrl", "page.evaluate", "page.waitText",
      "page.html", "page.evaluate", "page.fetch", "page.release",
    ]);
    const { reservation } = calls[0];
    assert.ok(reservation);
    assert.equal(calls[0].visible, false);
    assert.ok(calls.every(r => r.network === "source" && r.reservation === reservation && r.background === true));
    assert.ok(calls.every(r => !("signal" in r) && !("input" in r)));
    assert.ok(!JSON.stringify(calls).includes("proxy.invalid"));
    calls.length = 0;
    await api.withPage(page => page.getHtml());
    assert.ok(calls.every(r => !("network" in r) && !("background" in r)));
    assert.notEqual(calls[0].reservation, reservation);
    assert.equal("reservation" in calls[1], false);
  });

  test(name + " refuses an unconfirmed network and never retries on the default page", async t => {
    const { api, calls } = fixture(t, embedded, () => ({}));
    await assert.rejects(api.withPage({ network: "source" }, () => assert.fail("callback ran")), { code: "unsupported" });
    assert.deepEqual(calls.map(r => r.operation), ["page.open", "page.release"]);
    assert.equal(calls[1].network, "source");
    assert.equal(calls[1].reservation, calls[0].reservation);
  });

  test(name + " cancels the in-flight read and releases its network reservation exactly once", async t => {
    const reading = Promise.withResolvers(), late = Promise.withResolvers();
    const { api, calls, owner, cancelled } = fixture(t, embedded, request => {
      if (request.operation === "page.html") {
        reading.resolve();
        return late.promise;
      }
      return { network: "source" };
    });
    const result = api.withPage({ network: "source" }, async page => {
      await page.getHtml();
      await page.navigate(url);
    });
    await reading.promise;
    owner.abort();
    await assert.rejects(result, { code: "cancelled" });
    late.resolve({ html: "late" });
    await new Promise(resolve => setImmediate(resolve));
    assert.equal(cancelled.length, 1);
    assert.deepEqual(calls.map(r => r.operation), ["page.open", "page.html", "page.release"]);
    assert.ok(calls.every(r => r.network === "source" && r.reservation === calls[0].reservation));
  });
}
