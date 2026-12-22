// Opt-in live book regression. Read just this book's catalog and chapters.
const url = "https://standardebooks.org/ebooks/lewis-carroll/alices-adventures-in-wonderland/john-tenniel/text";
let context;
export function activate(value) { context = value; }

const summary = {
  id: "alice", title: "Alice’s Adventures in Wonderland", author: "Lewis Carroll",
  contentKind: "novel", url, coverUrl: null, description: null, language: "en",
  status: "completed", access: "free", wordCount: null, chapterCount: 12,
  publishedAt: null, updatedAt: null, latestChapter: null,
  categories: [], tags: [], attributes: [],
};
export async function discover() { return { kind: "document", document: { components: [] } }; }
export async function search() { return { items: [summary], nextCursor: null, totalCount: 1 }; }
export async function getDetail() { return { ...summary, aliases: [], catalogUrl: url }; }
export async function getChapters() {
  return context.webview.withPage({visible:false, timeoutMs:30000}, async page => {
    await page.navigate(url);
    const chapters = await page.executeJavaScript(`
      return [...document.querySelectorAll('#toc a[href^="text/chapter-"]')].map(a => ({
        id: a.getAttribute('href').slice(5), title: a.textContent.trim()
      }));
    `);
    if (chapters.length !== 12 || chapters.some((ch,i) => ch.id !== 'chapter-'+(i+1))) {
      throw new Error('Unexpected catalog');
    }
    return { items: chapters.map(({id,title},order) => ({
      id, title, order, url: url+'/'+id, volumeTitle:null, wordCount:null,
      updatedAt:null, isLocked:false, attributes:[],
    }))};
  });
}
export async function getContent({chapterId}) {
  if (!/^chapter-([1-9]|1[012])$/.test(chapterId)) throw new Error('Unexpected chapter');
  return context.webview.withPage({input:"headless", timeoutMs:30000}, async page => {
    await page.navigate(url+'/'+chapterId);
    const body = await page.executeJavaScript(`
      const section = document.querySelector('section[id^="chapter-"]');
      if (!section) return null;
      const paragraphs = [...section.querySelectorAll('p')].filter(p=>!p.closest('hgroup,figure'));
      return { chapterId: section.id, title: document.title,
        text: paragraphs.map(p => p.innerText.trim()).filter(Boolean).join('\\n\\n') };
    `);
    if (body?.chapterId !== chapterId || body.text.length < 1000) throw new Error('Wrong chapter');
    return {contentKind:"novel", chapterId, title:body.title, text:body.text, updatedAt:null, pages:[]};
  });
}
