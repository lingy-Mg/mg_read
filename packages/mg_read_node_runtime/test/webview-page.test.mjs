/** Contract tests for the single-page ctx.webview boundary. */
import assert from "node:assert/strict";
import test from "node:test";

import { createPluginWebViewApi } from "../dist/plugin-webview-page.js";

function fixture(respond) {
  const calls = [];
  const api = createPluginWebViewApi({
    pluginId: "org.mgread.fixture",
    pluginName: "Fixture Source",
    provider: {
      async request(value) {
        calls.push(value);
        return respond(value);
      },
    },
    withScope: operation => operation({
      signal: new AbortController().signal,
      deadlineUnixMs: String(Date.now() + 60_000),
    }),
  });
  return { api, calls };
}

test("open reuses one handle and sends no session key", async () => {
  const { api, calls } = fixture(() => ({}));
  const first = await api.open({ visible: true });
  const second = await api.open();
  assert.equal(first, second);
  assert.deepEqual(calls.map(call => ({ operation: call.operation, visible: call.visible })), [
    { operation: "page.open", visible: true },
    { operation: "page.open", visible: false },
  ]);
  assert.equal(calls[0].pluginId, "org.mgread.fixture");
  assert.equal(calls[0].pluginName, "Fixture Source");
  assert.equal("sessionKey" in calls[0], false);
});

test("the source network is opt-in, scoped to hidden reads, and never accepts a proxy endpoint", async () => {
  const { api, calls } = fixture(() => ({}));
  const unexpected = () => assert.fail("invalid network task ran");
  await assert.rejects(api.open({ network: "source" }), { code: "invalid_request" });
  for (const options of [
    { network: "source", input: "headless" },
    { network: "source", visible: true },
    { network: "http://proxy.invalid:8123" },
    { network: { source: true } },
    { network: null },
  ]) {
    await assert.rejects(api.withPage(options, unexpected), { code: "invalid_request" });
  }
  assert.equal(calls.length, 0);
  await api.withPage({ network: "source", visible: false }, async page => {
    for (const action of [
      () => page.show(), () => page.hide(), () => page.click({ x: 1, y: 1 }),
      () => page.inputText("text"), () => page.key({ key: "Enter" }),
    ]) await assert.rejects(action(), { code: "interaction_required" });
    await assert.rejects(page.close(), { code: "invalid_request" });
    await assert.rejects(page.cdp("Page.getLayoutMetrics"), { code: "unsupported" });
  });
  assert.deepEqual(calls.map(r => r.operation), ["page.open", "page.release"]);
});

test("headless input is scoped, ordered, and never synthesized inside the document", async () => {
  const { api, calls } = fixture(r => r.operation === "page.open" ? { input: "headless" } : {});
  let expired;
  await api.withPage({ input: "headless" }, async page => {
    expired = page;
    await assert.rejects(page.show(), { code: "interaction_required" });
    await assert.rejects(page.hide(), { code: "interaction_required" });
    await assert.rejects(api.withPage({ input: "headless" }, () => 0), { code: "invalid_request" });
    await Promise.all([
      page.click({ x: 2.5, y: 12 }),
      page.inputText("中文 '📝'"),
      page.key({ key: "Enter", modifiers: ["shift"] }),
    ]);
  });
  await assert.rejects(expired.inputText("late"), { code: "cancelled" });
  assert.deepEqual(calls.map(r => r.operation), ["page.open", "page.click", "page.input", "page.key", "page.release"]);
  assert.equal(calls[0].visible, false);
  assert.ok(calls[0].reservation);
  assert.ok(calls.every(r => r.reservation === calls[0].reservation && !("code" in r)));
  assert.ok(calls.slice(0, -1).every(r => r.input === "headless" && r.background === true));
  assert.equal(calls[2].text, "中文 '📝'");
  assert.deepEqual(calls[3].modifiers, ["shift"]);
  await api.withPage(page => page.key({ key: "Tab" }));
  assert.equal(calls.at(-2).input, undefined);
  assert.equal(calls.at(-2).reservation, undefined);
});

test("hidden input fails closed before the callback if the host cannot grant it", async () => {
  const { api, calls } = fixture(() => ({}));
  const unexpected = () => assert.fail("action ran without input permission");
  await assert.rejects(api.open({ input: "headless" }), { code: "invalid_request" });
  await assert.rejects(api.withPage({ input: "global" }, unexpected), { code: "invalid_request" });
  await assert.rejects(api.withPage({ input: "headless", visible: true }, unexpected), { code: "invalid_request" });
  assert.equal(calls.length, 0);
  await assert.rejects(api.withPage({ input: "headless" }, unexpected), { code: "unsupported" });
  assert.deepEqual(calls.map(r => r.operation), ["page.open", "page.release"]);
  assert.equal(await api.withPage(() => 42), 42);
});

test("timed out hidden input frees the page without replaying the next command", async () => {
  const { api, calls } = fixture(r => r.operation === "page.input" ? new Promise(() => {}) : { input: "headless" });
  await assert.rejects(api.withPage({ input: "headless", timeoutMs: 100 }, async page => {
    await page.inputText("slow");
    await page.key({ key: "Enter" });
  }), { code: "timeout" });
  await api.withPage({ input: "headless" }, page => page.click({ x: 1, y: 1 }));
  assert.equal(calls.find(r => r.operation === "page.input").signal.aborted, true);
  assert.ok(!calls.some(r => r.operation === "page.key"));
  const releases = calls.filter(r => r.operation === "page.release");
  assert.equal(releases.length, 2);
  assert.notEqual(releases[0].reservation, releases[1].reservation);
});

test("ordinary page operations run FIFO while controls bypass the queue", async () => {
  let markStarted;
  let releaseFirst;
  const started = new Promise(resolve => { markStarted = resolve; });
  const blocked = new Promise(resolve => { releaseFirst = resolve; });
  const { api, calls } = fixture(request => {
    if (request.operation === "page.navigate" && request.url.endsWith("/first")) {
      markStarted();
      return blocked;
    }
    return {};
  });
  const page = await api.open();
  calls.length = 0;

  const first = page.navigate("https://example.com/first");
  await started;
  const second = page.navigate("https://example.com/second");
  await new Promise(resolve => setImmediate(resolve));
  assert.deepEqual(calls.map(call => call.operation), ["page.navigate"]);

  await page.hide();
  assert.deepEqual(calls.map(call => call.operation), ["page.navigate", "page.hide"]);
  releaseFirst({});
  await Promise.all([first, second]);
  assert.deepEqual(calls.map(call => `${call.operation}:${call.url ?? ""}`), [
    "page.navigate:https://example.com/first",
    "page.hide:",
    "page.navigate:https://example.com/second",
  ]);
});

test("page forwards all operations and arbitrary JSON values", async () => {
  const values = [null, true, 42, "text", [1, "two"], { nested: { ok: true } }];
  let index = 0;
  const { api, calls } = fixture(request => {
    switch (request.operation) {
      case "page.evaluate": return { value: values[index++] };
      case "page.html": return { html: "<html><body>live</body></html>" };
      case "page.fetch": return { status: 200, url: request.url, headers: { "content-type": "application/json" }, body: { ok: true } };
      case "page.cdp": return { value: { echoedMethod: request.method, echoedParams: request.params } };
      case "page.waitText": return { url: "https://example.com/done" };
      case "page.getUrl": return { url: "https://example.com/current" };
      default: return {};
    }
  });
  const page = await api.open({ visible: true });
  for (const expected of values) {
    assert.deepEqual(await page.executeJavaScript("await Promise.resolve(); return 1;"), expected);
  }
  await page.navigate("https://example.com/start");
  assert.deepEqual(await page.cdp("Input.dispatchKeyEvent", {
    type: "keyDown",
    key: "Enter",
    nested: { preserved: true },
  }), {
    echoedMethod: "Input.dispatchKeyEvent",
    echoedParams: { type: "keyDown", key: "Enter", nested: { preserved: true } },
  });
  assert.match(await page.getHtml(), /live/);
  assert.deepEqual(await page.fetch({ url: "https://api.example.com/data", responseType: "json" }), {
    status: 200,
    url: "https://api.example.com/data",
    headers: { "content-type": "application/json" },
    body: { ok: true },
  });
  await page.click({ x: 20, y: 40 });
  await page.inputText("hello");
  await page.key({ key: "Enter", modifiers: ["control"] });
  assert.equal((await page.waitForText({ text: "ready", scope: "text", timeoutMs: 5_000 })).url, "https://example.com/done");
  assert.equal(await page.getUrl(), "https://example.com/current");
  await page.hide();
  await page.show();
  await page.close();
  assert.deepEqual(calls.slice(7).map(call => call.operation), [
    "page.navigate", "page.cdp", "page.html", "page.fetch", "page.click", "page.input",
    "page.key", "page.waitText", "page.getUrl", "page.hide", "page.show",
    "page.close",
  ]);
  assert.equal(calls.at(-1).operation, "page.close");
});

test("page rejects invalid requests and non-JSON script results", async () => {
  const { api } = fixture(request => request.operation === "page.evaluate" ? { value: Number.NaN } : {});
  const page = await api.open();
  await assert.rejects(page.executeJavaScript("return NaN;"), error => error?.code === "plugin_invalid_response");
  await assert.rejects(async () => page.navigate("file:///secret"), error => error?.code === "invalid_request");
  await assert.rejects(async () => page.click({ x: -1, y: 0 }), error => error?.code === "invalid_request");
  await assert.rejects(async () => page.waitForText({ text: "ready", timeoutMs: 0 }), error => error?.code === "invalid_request");
});

test("Android return-value error envelopes reject every page operation with the stable code", async () => {
  let response = {};
  const { api } = fixture(() => response);
  const page = await api.open();
  const operations = [
    ["open", () => api.open({ visible: true })],
    ["navigate", () => page.navigate("https://example.com/")],
    ["executeJavaScript", () => page.executeJavaScript("return true;")],
    ["cdp", () => page.cdp("Page.enable")],
    ["getHtml", () => page.getHtml()],
    ["fetch", () => page.fetch({ url: "https://example.com/data" })],
    ["click", () => page.click({ x: 1, y: 1 })],
    ["inputText", () => page.inputText("text")],
    ["key", () => page.key({ key: "Enter" })],
    ["waitForText", () => page.waitForText({ text: "ready", timeoutMs: 1_000 })],
    ["getUrl", () => page.getUrl()],
    ["show", () => page.show()],
    ["hide", () => page.hide()],
    ["close", () => page.close()],
  ];
  const codes = [
    "cancelled",
    "interaction_required",
    "overloaded",
    "plugin_execution_failed",
    "timeout",
    "unsupported",
  ];

  for (const code of codes) {
    response = { __mgreadBrowserSessionError: code };
    for (const [name, operation] of operations) {
      await assert.rejects(operation, error => {
        assert.equal(error?.code, code, `${name} must preserve ${code}`);
        return true;
      });
    }
  }
});
