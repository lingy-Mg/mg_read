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
  if (request.query === "android-input-layout") {
    title = await context.webview.withPage({ input:"headless" }, async page => {
      // Layout changes only. Native taps and label activation drive focus.
      await page.executeJavaScript(`
        document.head.innerHTML='<meta name="viewport" content="width=device-width,initial-scale=1"><style>input,label{position:fixed;left:0;width:220px;height:70px}#moving{top:0}#moving:focus{top:100px}</style>';
        document.body.innerHTML='<input id="moving">';
        return true;
      `);
      await page.click({x:40,y:30});
      await page.waitForSelector("#moving:focus");
      let moved = "accepted";
      try { await page.inputText("follow"); } catch (error) { moved = error.code; }
      await page.executeJavaScript("document.querySelector('#moving').readOnly=true;return true;");
      let locked = "accepted";
      try { await page.inputText("wrong"); } catch (error) { locked = error.code; }
      const text = await page.executeJavaScript(`
        const text = document.querySelector('#moving').value;
        document.body.innerHTML='<label id="label" for="first" style="top:0">First</label><input id="first" style="top:100px"><input id="second" style="top:200px">';
        const label = document.querySelector('#label');
        if(document.elementFromPoint(40,30)!==label || label.control.id!=='first') throw Error('invalid label layout');
        label.addEventListener('click',()=>{ label.htmlFor='second'; },{once:true});
        return text;
      `);
      await page.click({x:40,y:30});
      await page.waitForSelector("#second:focus", {timeoutMs:3000});
      let switched = "accepted";
      try { await page.inputText("wrong"); } catch (error) { switched = error.code; }
      const second = await page.executeJavaScript(`
        const hit=document.elementFromPoint(40,30);
        if(hit.id!=='label' || hit.control.id!=='second' || hit.control!==document.activeElement) {
          throw Error('label was not activated');
        }
        return document.querySelector('#second').value;
      `);
      // A deliberate native Tab may change editors. Wait for that focus
      // change before submitting text to the newly selected control.
      await page.click({x:40,y:130});
      await page.waitForSelector("#first:focus");
      await page.key({key:"Tab"});
      await page.waitForSelector("#second:focus", {timeoutMs:3000});
      await page.inputText("tab");
      const tab = await page.executeJavaScript("return document.querySelector('#second').value");
      return JSON.stringify({moved,text,locked,switched,second,tab});
    });
  }
  if (request.query === "android-input-owner") {
    title = await context.webview.withPage({input:"headless"}, async page => {
      await page.executeJavaScript(`
        document.head.innerHTML='<meta name="viewport" content="width=device-width,initial-scale=1">';
        document.body.innerHTML='<input style="position:fixed;top:0;left:0;width:260px;height:70px">';
        return true;
      `);
      const started = Date.now();
      await page.click({x:48,y:32});
      await page.inputText(context.plugin.id);
      await new Promise(resolve=>setTimeout(resolve,350));
      const owner = await page.executeJavaScript("return document.querySelector('input').value");
      return JSON.stringify({owner,started,ended:Date.now()});
    });
  }
  if (request.query === "android-native-input") {
    // Fixture DOM and observation only. The controls receive input exclusively
    // through the published native actions below, including an immediate commit.
    title = await context.webview.withPage({ input: "headless", timeoutMs: 15000 }, async page => {
      await page.executeJavaScript(`
        document.head.innerHTML='<meta name="viewport" content="width=device-width,initial-scale=1">';
        document.body.innerHTML='<input id="field" style="position:fixed;top:0;left:0;width:260px;height:84px;font-size:20px"><input id="other" style="position:fixed;top:124px;left:0;width:260px;height:84px;font-size:20px">';
        window.events=[];
        for(const field of document.querySelectorAll('input')) {
          for(const type of ['click','input','keydown','keyup']) {
            field.addEventListener(type, event => window.events.push([type,event.key||'',event.isTrusted,field.id]));
          }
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
      const log = id => result.events.filter(e=>e[3]===id).map(([type,key])=>type+key);
      return JSON.stringify({text:result.value,second:result.second,trusted:result.events.every(e=>e[2]),
        log:log('field'),secondLog:log('other')});
    });
  }
  if (request.query === "android-input-guards") {
    const codes = [];
    await context.webview.withPage({input:"headless"}, async page => {
      // A rejected click must not authorize input into a previous field.
      for (const operation of [
        () => page.click({x:9000, y:50}),
        () => page.inputText("blocked"),
      ]) {
        try { await operation(); codes.push("unexpected_success"); }
        catch (error) { codes.push(error.code); }
      }
    });
    await context.webview.withPage({input:"headless"}, async page => {
      // This document has no editor. A pending IME retry must never type in
      // the next task, even if the connection appears before its own wait ends.
      try { await page.inputText("expired", {timeoutMs:300}); codes.push("unexpected_success"); }
      catch (error) { codes.push(error.code); }
    });
    const running = [];
    const jobs = await Promise.all([0,1,2].map(i => context.webview.withPage({input:"headless"}, async page => {
      running.push("start"+i);
      if (i === 0) {
        await page.executeJavaScript(`
          document.body.innerHTML='<input id="after" style="position:fixed;top:0;left:0;width:200px;height:80px">';
          return true;
        `);
        await page.click({x:38,y:28});
        await page.inputText("new");
        await new Promise(resolve=>setTimeout(resolve,150));
        codes.push(await page.executeJavaScript("return document.getElementById('after').value"));
      } else await page.getUrl();
      running.push("end"+i);
      return i;
    })));
    title = JSON.stringify({codes,running,jobs});
  }
  if (request.query === "android-missed-focus") {
    title = await context.webview.withPage({input:"headless"}, async page => {
      await page.executeJavaScript(`
        document.body.innerHTML='<input id="ok" style="position:fixed;top:0;left:0;width:240px;height:70px"><input disabled style="position:fixed;top:100px;left:0;width:240px;height:70px">';
        return true;
      `);
      await page.click({x:30,y:30});
      await page.inputText("keep");
      await page.click({x:30,y:120});
      let code = "unexpected_success";
      try { await page.inputText("wrong-field"); } catch (error) { code = error.code; }
      return code + "/" + await page.executeJavaScript("return document.getElementById('ok').value");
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
