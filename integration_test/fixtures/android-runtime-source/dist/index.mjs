/**
 * Android integration fixture for the published Source API.
 *
 * It uses only the standard Node loader and a host-owned WebView. The host
 * test supplies no network dependency, so backend differences stay visible.
 */
import { createHash } from "node:crypto";

let context;

export function activate(nextContext) {
  context = nextContext;
  createHash("sha256").update(context.plugin.id).digest("hex");
}

function summary(title) {
  return {
    id: "fixture:one",
    title,
    contentKind: "novel",
    author: "MgRead",
    url: "https://example.invalid/android-runtime-fixture",
    coverUrl: null,
    description: "Android Runtime fixture",
    language: "zh-CN",
    status: "ongoing",
    access: "free",
    wordCount: 4,
    chapterCount: 1,
    publishedAt: null,
    updatedAt: null,
    latestChapter: null,
    categories: [],
    tags: [],
    attributes: [],
  };
}

export function discover() {
  return { kind: "document", document: { components: [] } };
}

export async function search(request) {
  let title = `fixture:${request.query}`;
  if (request.query === "android-native-input") {
    // Fixture DOM and observation only. The controls receive input exclusively
    // through the published native actions below, including an immediate commit.
    title = await context.webview.withPage({ input: "headless", timeoutMs: 15000 }, async page => {
      await page.executeJavaScript(`
        document.head.innerHTML='<meta name="viewport" content="width=device-width,initial-scale=1">';
        document.body.innerHTML='<input id="field" style="position:fixed;top:0;left:0;width:260px;height:84px;font-size:20px"><input id="other" style="position:fixed;top:124px;left:0;width:260px;height:84px;font-size:20px">';
        window.events=[];
        const field=document.querySelector('#field');
        for(const type of ['click','input','keydown','keyup']) {
          field.addEventListener(type, event => window.events.push([type,event.key||'',event.isTrusted]));
        }
        return true;
      `);
      await page.click({x:48, y:36});
      await page.inputText("中文📚Q");
      await page.key({key:"Backspace"});
      await page.key({key:"Enter"});
      await page.click({x:48, y:152});
      await page.inputText("第二栏");
      const result = await page.executeJavaScript(`
        const other = document.getElementById('other');
        for(let i=0; i<40 && !other.value; i++) {
          await new Promise(resolve => setTimeout(resolve, 25));
        }
        return {value:document.getElementById('field').value,second:other.value,events};
      `);
      const log = result.events.map(([type,key])=>type+key);
      return JSON.stringify({text:result.value,second:result.second,trusted:result.events.every(e=>e[2]),log});
    });
  }
  if (request.query === "android-input-expiry") {
    // A callback awaiting its own queue must fail promptly. Expire a second
    // lease between commands, then verify the next owner can use the page.
    let nested = "";
    let expired = "";
    let old;
    await context.webview.withPage({input:"headless"}, async page => {
      try { await context.webview.withPage({input:"headless"}, () => {}); }
      catch (error) { nested = error.code; }
      await page.getUrl();
    });
    try {
      await context.webview.withPage({input:"headless", timeoutMs:700}, async page => {
        old = page;
        await new Promise(resolve => setTimeout(resolve, 1000));
      });
    } catch (error) { expired = error.code; }
    let revoked = "";
    try { await old.inputText("late"); } catch (error) { revoked = error.code; }
    title = [nested, expired, revoked].join("/");
  }
  if (request.query === "android-http-proxy") {
    const response = await context.http.fetch("http://proxy-fixture.invalid/cover");
    title = await response.text();
  }
  if (request.query === "slow") {
    await new Promise((resolve) => setTimeout(resolve, 10_000));
  }
  if (request.query === "android-webview") {
    const page = await context.webview.open({ visible: false, timeoutMs: 10_000 });
    try {
      const result = await page.executeJavaScript("return 1 + 1;", { timeoutMs: 10_000 });
      title = `webview:${result}`;
    } finally {
      await page.close();
    }
  }
  return { items: [summary(title)], nextCursor: null, totalCount: 1 };
}

export function getDetail(request) {
  return { ...summary("fixture:detail"), id: request.id, aliases: [], catalogUrl: null };
}

export function getChapters() {
  return {
    items: [{
      id: "chapter:one", title: "Fixture chapter", order: 0,
      url: null, volumeTitle: null, wordCount: 4, updatedAt: null,
      isLocked: false, attributes: [],
    }],
  };
}

export function getContent() {
  return { contentKind: "novel", chapterId: "chapter:one", title: "Fixture chapter", updatedAt: null, text: "Fixture chapter body.", pages: [] };
}
