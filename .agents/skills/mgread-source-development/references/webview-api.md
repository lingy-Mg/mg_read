# 数据源作者手册 · ctx.webview 与浏览器会话

按任务查阅「先选最小能力」「一次读完一章」「独占、并发与取消」「页面方法速查」「会话 HTTP 和页面请求」
「原生点击、中文输入和按键」「旧宿主和 sessionV1」「失败处理和验证」。
排查间歇性正文错误或验证整书并发时，使用[场景验收](webview-recipes.md)。

适用于 MgRead 的 JS 数据源。Windows 使用 WebView2，Android 使用系统 WebView。
单文件 `.mgplugin.js` 直接使用插件收到的 `ctx`。例如下面的帮助函数读取已确认会在当前路径
渲染书名的详情页。请先按来源规则校验传入的网址，并换成实际选择器。

```js
async function readBookTitle(ctx, url) {
  const expected = new URL(url)
  return ctx.webview.withPage({ timeoutMs: 15_000 }, async page => {
    await page.navigate(expected.href)
    await page.waitForSelector('main h1')
    const book = await page.executeJavaScript(`
      return { href: location.href, title: document.querySelector('main h1')?.innerText.trim() ?? '' }
    `)
    if (book.href !== expected.href || !book.title) throw new Error('详情页未通过核对')
    return book.title
  })
}
```

项目型来源把本地 `@mgread/source-api` 放进开发依赖，TypeScript 仅导入类型。
后面的 TypeScript 示例共用这行导入，JS 可删除类型标注和泛型。

```ts
import type { MgReadPluginContext, PluginWebViewPage } from '@mgread/source-api'
```

## 先选最小能力

| 需要什么 | 首选 | 关键差异 |
| --- | --- | --- |
| 普通网页、JSON 接口、无需浏览器登录态 | `ctx.http.fetch(url, init?)` | 返回标准 `Response`，无需占用页面 |
| [当前源账号](source-account.md)的网页登录资料或站内栏目 | `ctx.account.session.fetch({ id })` | 独立授权，仅限 `getState/getPage` 内的清单 GET |
| 沿用普通浏览器会话的 HTTPS 文本请求 | `ctx.browser.session.fetch({ url })` | 宿主 HTTP，不导航、不改变显隐，可与页面任务并行 |
| 依赖文档上下文、浏览器凭据和 CORS 的请求 | `page.fetch({ url })` | 先导航到可信页面，在该文档中请求 |
| 动态 DOM、SPA、等待页面渲染或运行页面脚本 | `ctx.webview.withPage(async page => …)` | 同一来源在整个回调内独占一个页面 |
| 访客可读内容在 Android 上需跟随来源 HTTP 网络 | `ctx.webview.withPage({ network: 'source' }, …)` | 有来源代理时用独立进程，不沿用主页面的登录资料 |
| 网页必须接收真实浏览器输入 | 可见任务或显式 `withPage({ input: 'headless' }, …)` | 两端均有原生输入，默认隐藏页面没有输入权限 |
| 登录、人工验证、需要用户接管 | 结束任务并报告 `interaction_required` | 用户在前台处理后，下一次调用重新核实状态 |
| 维护原有来源 | `ctx.webview.open()`、`ctx.browser.sessionV1` | 保留原入口和原有队列，按下文逐段迁移 |

宿主管理 Profile。不得读取、导出、手写或记录 Cookie、验证令牌，不伪造 UA。
不要通过脚本、CDP、日志或缓存转运凭据。封面、漫画页图和音视频仍走来源资源描述与 Runtime 数据面。
不导入 Runtime 私有模块，不自建 Context/WebView 类型，不依赖窗口句柄、会话文件、内部请求标识或传输协议。

## 一次读完一章

下载、相邻章节预存、阅读器和搜索可以同时调用同一来源。把一次读取的导航、等待、身份检查与提取
放进同一个 `withPage`。先取得少量数据，退出回调后再做长时间解析、缓存或其他网络请求。

```ts
async function readChapter(ctx: MgReadPluginContext, url: string, chapterId: string) {
  const expected = new URL(url)
  return ctx.webview.withPage({ timeoutMs: 25_000 }, async page => {
    await page.navigate(expected.href, { timeoutMs: 12_000 })
    const end = Date.now() + 8_000
    do {
      const doc = await page.executeJavaScript<{
        href: string
        id: string
        text: string
      }>(`
        const visible = el => el && el.getClientRects().length > 0 &&
          getComputedStyle(el).visibility === 'visible'
        const blocked = [...document.querySelectorAll('dialog[open], [aria-modal="true"]')].some(visible)
        const node = [...document.querySelectorAll('main[data-chapter-id][data-ready="true"]')].find(visible)
        return { href: location.href, id: node?.dataset.chapterId ?? '',
          text: node && !blocked ? node.innerText.trim() : '' }
      `, { timeoutMs: Math.max(1, end - Date.now()) })
      if (new URL(doc.href).origin !== expected.origin) throw new Error('阅读页跳转到未知站点')
      if (doc.href === expected.href && doc.id === chapterId && doc.text) return doc.text
      await new Promise(resolve => setTimeout(resolve, 200))
    } while (Date.now() < end)
    throw new Error('未在期限内取得指定章节的可见正文')
  })
}
```

示例假定来源已校验传入 URL，站点以 `data-chapter-id` 标识章节并用 `data-ready` 标记渲染完成。
按真实站点改写选择器、重定向白名单与身份规则。可用正文 ID、章节路径、查询参数等做交叉检查。
页面能自行跳转或重绘。将最终 URL、身份和正文放在同一次脚本读取中，可减少读到错章的机会。
发现登录页或错误页时单独处理，不缓存空正文，不用上一章补齐。

## 独占、并发与取消

- `withPage(action)` 与 `withPage({ visible?, timeoutMs?, input?, network? }, action)` 都返回 `Promise<T>`。
  回调可返回值或 Promise。默认 `visible: false`，不自动导航，可能复用同来源之前的文档。
  调用必须发生在有效的来源请求中。每次工作都重新取得页面，不在模块初始化或定时器里持有它。
- 同一宿主按 `pluginId` 调度，同一来源的多个上下文和热重载后的实例共用队列。其他来源各自排队，
  仍共享宿主容量。一次回调从打开页面到返回、抛错或取消保持独占，命令间隙也受回收保护。
  回调退出自动释放使用权，页面及登录态可以保留，不承诺保留当前文档或自动恢复原显隐。
- 当前调度级别从高到低为前台、相邻章节、下载、预取。同级先进先出，等待每满 10 秒可提升一级。
  阅读器可提高已等待工作的优先级，无需重复发送。调度提级不会中断正在执行的普通页面回调。
  插件不传优先级或后台标志。不要对整本书无界 `Promise.all`，按章申请，限制并发并合并重复请求。
- 一般页面调用的 `timeoutMs` 是 1 到 120000 的整数，默认 30000。总预算包含排队、打开、回调和命令，
  同时受外层来源请求剩余时间约束。单条命令可再设较短期限，不能延长总预算。
  等待超时或取消的任务会出队。执行中的任务被撤销后释放队列，迟到回调不能用旧页面继续导航。
- 只用本次回调的 `page`，每步 `await`。下层函数直接接收 `PluginWebViewPage` 并返回数据。
  同一来源回调里再次调用 `withPage`、`open`、旧页面句柄、`page.close()` 或会占用页面的
  `sessionV1`，会得到 `invalid_request`。即使换了 Context 或包装成 thenable 也不能重入。
  不要在持有页面时等待另一个需要此页的任务、来源互斥锁或无限期人工操作。
- 回调返回时未完成的页面命令会撤销，泄漏的作用域句柄会报 `cancelled`。不要用脱离回调的
  Promise、定时器或自行 `Promise.race` 模拟取消。使用接口的 `timeoutMs`，让外层取消自然传播。
  撤销不回滚已发送的点击、输入、表单提交或 HTTP 请求。重试前先读取结果确认是否已生效。
- 当前 Runtime 单个队列最多等待 128 项。Windows 和 Android 宿主各最多驻留 8 个页面，普通请求有
  16 项容量限制，控制操作另行处理。空闲隐藏页可能被回收，前台、调试固定、工作中及有效独占期的
  页面受保护。容量或响应超限可能报 `overloaded`。这些数字用于排查问题，不作为插件并发目标。

### 显隐、前台和关闭

普通 `open` 或 `withPage` 可用 `visible: true` 请求显示。普通页面的 `show()`、`hide()`
走独立控制队列，无需等长时间运行的页面命令完成。它们不会释放独占权、关闭页面或完成登录。
后台请求不能显示窗口、操作已显示或调试固定的页面，也不能通过 `close()` 抢回所有权。
隐藏的会话 HTTP 可继续。用户在调试界面临时显示与固定页面的效果不同，固定期间普通隐藏请求
不能解除固定，退出调试会解除固定并隐藏。调试控制属于主程序。

`open({ visible?, timeoutMs? })` 取得兼容句柄，同一上下文可复用。只有单条普通命令串行，
多步之间可能被其他任务导航。旧调用发现自己对应的文档已被另一调用替换时可能收到 `cancelled`。
只有兼容句柄可在独占回调外调用 `close()`。它取消同来源活动与排队的页面工作，可能同时中断
该来源宿主会话 HTTP，并销毁页面。成功关闭后旧句柄失效，新的 `open` 或 `withPage` 才能重建。
不要在逐章读取的 `finally` 中关闭共享页面，也不要把关闭当作清除登录态。

## 页面方法速查

表中 `options?` 为可选的 `{ timeoutMs?: number }`。带请求对象的方法直接在对象中传 `timeoutMs`。
所有方法均异步，表中列出 `await` 后的返回值。

| 方法 | 返回值与用法 |
| --- | --- |
| `navigate(url, options?)` | `void`。主文档导航，可发生重定向。仍需等待业务状态，核验最终页面 |
| `getUrl(options?)` | 当前 URL 字符串。首次打开后可能还没有业务地址 |
| `waitForSelector(css, options?)` | `{ url }`。当前文档中 `querySelector` 匹配即成功。只保证存在，不保证可见、可点、已加载或有内容 |
| `waitForText({ text, scope?, timeoutMs })` | `{ url }`。必传期限。默认 `scope: 'text'` 检查 `innerText`，`'html'` 检查 `outerHTML`，按大小写匹配子串 |
| `getHtml(options?)` | 当前 `document.documentElement.outerHTML` 字符串，适合需要整份渲染 DOM 的解析器 |
| `executeJavaScript<T>(code, options?)` | 以异步函数体在页面中运行，允许 `await`，必须显式 `return` 一个 JSON 值，泛型只提供类型提示 |
| `fetch(request)` | `{ status, url, headers, body }`，参数见下节 |
| `cdp<T>(method, params?, options?)` | Windows WebView2 单条 CDP 命令的 JSON 结果，参数默认 `{}`。Android 返回 `unsupported` |
| `click({ x, y, timeoutMs? })` | `void`。按 CSS 视口坐标点击 |
| `inputText(text, options?)` | `void`。向当前焦点编辑器提交文字，不选择字段、不清空现值、不自动提交表单 |
| `key({ key, modifiers?, timeoutMs? })` | `void`。发送一次按键及释放，支持的键见下文 |
| `show(options?)` | `void`。在用户发起的普通前台任务中显示已有页面，隐藏输入任务不可用 |
| `hide(options?)` | `void`。隐藏已有页面，保留页面供复用。不能用于解除调试固定，隐藏输入任务不可用 |
| `close(options?)` | `void`。仅兼容句柄可用于明确的页面销毁 |

等待方法不会导航。无效 CSS 可能导致脚本错误，合法但未命中通常报 `timeout`。
跨文档跳转期间旧文档的异步脚本可能报 `cancelled`。按真实站点区分同页更新与整页跳转。
页面脚本和插件运行在不同上下文，脚本不能直接引用插件闭包或 `ctx`。动态值先用
`JSON.stringify` 生成合法字面量，禁止拼接未转义文本。脚本返回普通对象、稠密数组、字符串、
有限数值、布尔值或 `null`。不要返回 DOM 节点、`undefined`、函数、`BigInt`、非有限数字、
循环引用、稀疏数组、访问器、类实例或自定义序列化对象。无结果时写 `return null`。
例如只需页面标题时用 `await page.executeJavaScript<string>('return document.title')`。
Windows 特有诊断可用 `await page.cdp('Page.getLayoutMetrics')`。跨端功能使用上表的通用方法，
不要用原始 CDP 绕开输入、用户接管或凭据保护。

## 会话 HTTP 和页面请求

### Android 匿名阅读网络

只有已确认无需登录的章节，才考虑将读章示例的选项改成 `{ network: 'source', timeoutMs: 25_000 }`。
Android 配置了来源 HTTP 代理时，整个任务在单独的 WebView 进程使用这个网络，和主页面的登录资料分开。
没有配置时仍走普通隐藏页。桌面继续使用默认网页网络。插件不能提供代理地址，也不能把此选项当成清除 Cookie 的手段。

- 只能用于 `withPage`，不能与可见、原生输入、`show/hide`、CDP 或显式关闭混用。
  仍可导航、等待、读 DOM、执行脚本和用 `page.fetch`。宿主会话 HTTP 是单独的能力，不能假定登录状态相同。
- 同一来源依旧只有一条调度队列。代理切换会使旧任务失效。Android 新 Runtime 要求原生宿主确认，
  不支持时结束请求，不能自动改用直连或可见页面重新执行。旧 Runtime 可能忽略未知选项。
  在单 Profile 设备上，若独立阅读进程已由另一来源占用，该能力可能返回 `unsupported`。
- 有登录态依赖、用户已购买的章节或交互表单继续用原页面能力。不能给所有书源统一开启匿名网络。

### 只需要浏览器会话

`ctx.browser.session.fetch` 由宿主使用同一来源的浏览器 Profile 发起 HTTPS 请求。无需先开页，
不依赖当前 DOM，不占用页面操作队列。可以在 `withPage` 内等待它，但会消耗回调预算，
无依赖时放在回调外。它不会自动执行页面脚本、处理人机验证或把 HTTP 错误状态变成业务成功。

```ts
async function readSessionText(ctx: MgReadPluginContext, url: string) {
  const result = await ctx.browser.session.fetch({
    url,
    headers: { accept: 'text/plain' },
    timeoutMs: 8_000,
    maxResponseBytes: 512 * 1024,
  })
  // 假定此站的 401 确实指向用户登录。
  if (result.status === 401) ctx.errors.raise('interaction_required')
  if (result.status < 200 || result.status >= 300) {
    throw new Error('会话接口请求失败')
  }
  return { url: result.finalUrl, text: result.body }
}
```

- 必传绝对 HTTPS `url`，禁止 URL 用户名和密码，最终地址必须同源。可选 `method` 为大写
  `GET` 或 `POST`，默认 `GET`。可选 `body` 为字符串或 `null`，GET 省略或传 `null`。
- `headers` 只接受 `accept`、`accept-language`、`content-type`、`origin`、`referer`。
  后两项须与目标同源。最多 16 项，每个值不超过 1024 字符。请求对象连同会话参数最多 64 KiB。
- `timeoutMs` 默认 30000，范围 1000 到 120000 毫秒。可选 `maxResponseBytes` 为 1 到
  10485760 的整数，默认 10 MiB。返回 `{ status, finalUrl, headers, body }`，正文总是文本。
  响应头仅允许 `cache-control`、`content-type`、`etag`、`expires`、`last-modified`。
  解析 JSON 前核对状态、最终路径、内容类型与数据结构。
- Windows 按来源分配 Profile。Android 在 WebView 支持多 Profile 时隔离来源，旧 WebView 可能
  共用应用默认 Profile。不要假设不同来源在旧设备上一定有独立的登录身份，始终校验数据归属。

### 需要当前文档

`page.fetch` 在当前网页内使用浏览器 `fetch`，带 `credentials: 'include'`、跟随重定向，
受浏览器跨域、凭据与站点策略约束。只能看到浏览器公开的响应信息。请求和响应均为普通数据对象，
不调用 `response.text()` 或 `response.json()`。

```ts
async function readInPage(ctx: MgReadPluginContext, url: string) {
  const expected = new URL(url)
  return ctx.webview.withPage(async page => {
    await page.navigate(expected.href)
    const current = new URL(await page.getUrl())
    if (current.origin !== expected.origin) throw new Error('页面跳转到未知站点')
    const result = await page.fetch({
      url: new URL('/api/list', current).href,
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ page: 1 }),
      responseType: 'json',
      timeoutMs: 8_000,
    })
    if (result.status !== 200 || new URL(result.url).origin !== current.origin ||
        !Array.isArray(result.body)) throw new Error('列表响应不符合预期')
    return result.body
  })
}
```

按站点替换示例的接口路径、请求体和数组校验。必传绝对 HTTP(S) `url`。可选 `method` 默认 GET，
最多 32 个英文字母，Runtime 转为大写，浏览器仍可拒绝禁用方法。可选 `headers` 是字符串映射，
名称 1 到 256 字符、值最多 65536 字符。可选 `body` 为字符串或 `null`，GET/HEAD 不带正文。
`responseType` 默认 `text`，还可选 `json` 或 `base64`。返回的 `url` 是响应地址。
`body` 分别是字符串、解析后的 JSON 值或 Base64 字符串。若错误页可能返回 HTML，可先取
`text` 并检查状态再解析，避免直接选 `json` 时解析失败。普通请求继续用 `ctx.http.fetch`。

### 页面传输上限

| 项目 | 当前约束 |
| --- | --- |
| 地址 | 绝对 HTTP(S)，禁止内嵌用户名密码。Runtime 上限 65536 字符，Windows 的 `page.navigate` 和 `page.fetch` 目前仅接受 4096 字符。跨端按更小值控制规范化后的地址 |
| 选择器、等待文本、输入文本 | CSS 最多 16384 字符，等待与输入文本各最多 65536 字符。传非空内容，Android 会拒绝纯空白 |
| 脚本与 CDP | 代码最多 524288 字符，CDP 方法名最多 256 字符，参数必须是 JSON 对象，编码后最多 512 KiB |
| 整条页面命令 | 含封装与转义的 UTF-8 JSON 最多 1 MiB，中文或转义符较多时要留余量 |
| HTML、页面请求正文、脚本与 CDP 返回值 | 上限 10 MiB。文本按 UTF-8 字节计，脚本按 JSON 编码后计，JSON 请求响应还受解析前文本大小限制。Base64 按编码后大小计 |

## 原生点击、中文输入和按键

### 如何选择输入模式

| 模式 | 入口 | 生效条件 |
| --- | --- | --- |
| 普通隐藏页面 | `ctx.webview.withPage(async page => …)` | 可读页面、运行脚本、请求接口。未显示时不能直接用输入方法 |
| 用户明确触发的前台输入 | `ctx.webview.withPage({ visible: true }, async page => …)` | 页面须实际可见并能接收输入，编辑器需要焦点。普通回调也可先 `await page.show()` |
| 隐藏输入 | `ctx.webview.withPage({ input: 'headless' }, async page => …)` | 仅本次回调有权限。窗口必须隐藏且未被调试固定。不能与 `visible: true`、`show()`、`hide()` 或 `open()` 混用 |

当前 Runtime 会在隐藏输入回调开始前确认宿主支持。未确认时返回 `unsupported`，不会执行该回调。
无论请求优先级如何，隐藏输入都不能接管已有前台页面。用户接管、超时、取消或回调退出后权限失效，
即使稍后窗口又隐藏，旧回调也不能恢复权限。不要自动转为弹窗，也不要降级成脚本合成事件。

- Windows 可见输入定向到前台 WebView2，坐标换算由原生 DPI 和缩放处理。隐藏输入通过 WebView2
  的浏览器输入通道提交。Android 隐藏输入临时使用私有虚拟显示，原生触摸、输入连接和按键均发给
  该 WebView。两端均不要求插件移动鼠标、操作系统剪贴板或向其他应用发键。
- `click` 接受 CSS 视口坐标，`x` 和 `y` 必须是 0 到 100000 范围内的有限数值，并落在实际视口内。
  先滚动目标，再用 `getBoundingClientRect()` 和 `elementFromPoint` 实测。不要叠加页面滚动量、
  乘 `devicePixelRatio` 或把桌面常量照搬到手机。
- 隐藏点击时宿主记录命中的控件，输入和按键前有界复核焦点。控件移动后仍可识别，被替换、
  关联标签改绑、焦点转移或跨框架无法确认时可能报 `interaction_required`。重新点击会更新目标，
  主动导航或发出 Tab 后结束上一次跟踪。切换目标后要再核实焦点。宿主只重试焦点观察，
  不会自动重复文字提交。原生事件到达不保证站点接受，必须验证字段值和业务结果。
- `key` 支持 `Enter`、`Tab`、`Escape`、`ArrowUp`、`ArrowDown`、`ArrowLeft`、`ArrowRight`、
  `PageUp`、`PageDown`、`Home`、`End`、`Backspace`、`Delete`。可选 `modifiers` 是不重复的
  `'alt'`、`'control'`、`'shift'` 数组，例如 `await page.key({ key: 'Tab', modifiers: ['shift'] })`。
  输入中文或普通字符用 `inputText`。

### 示例 · 隐藏输入搜索词并核对结果

假定已确认站点初始输入框为空，Enter 后在同一文档渲染结果，完成时结果区有
`data-ready="true"` 和对应的 `data-query`。对全文档刷新、搜索框预填或实时联想的站点，
按实际页面调整等待条件。脚本只负责滚动、测量和读取，不写字段值或伪造事件。

```ts
async function waitForEditor(page: PluginWebViewPage, href: string, value: string) {
  const end = Date.now() + 1_500
  do {
    const state = await page.executeJavaScript<{ href: string, value: string | null }>(`
      const box = document.querySelector('input[type="search"]')
      const focused = box && !box.disabled && !box.readOnly && box === document.activeElement
      return { href: location.href, value: focused ? box.value : null }
    `)
    if (state.href !== href) throw new Error('搜索页面已改变')
    if (state.value === value) return
    if (state.value && !value) throw new Error('搜索框已有内容')
    await new Promise(resolve => setTimeout(resolve, 80))
  } while (Date.now() < end)
  throw new Error('未确认搜索框焦点或完整输入')
}

async function enterSearch(page: PluginWebViewPage, href: string, query: string) {
  await page.waitForSelector('input[type="search"]', { timeoutMs: 5_000 })
  const point = await page.executeJavaScript<{ href: string, x: number, y: number } | null>(`
    const box = document.querySelector('input[type="search"]')
    if (!box || box.disabled || box.readOnly || box.value) return null
    box.scrollIntoView({ block: 'center', inline: 'nearest', behavior: 'instant' })
    const r = box.getBoundingClientRect()
    const x = r.left + r.width / 2, y = r.top + r.height / 2
    if (!r.width || !r.height || document.elementFromPoint(x, y) !== box) return null
    return { href: location.href, x, y }
  `)
  if (!point || point.href !== href) throw new Error('无法确认搜索框位置或初始状态')
  await page.click({ x: point.x, y: point.y })
  await waitForEditor(page, href, '')
  await page.inputText(query)
  // 输入法提交和 DOM 更新可能不同步。只重查结果，不重放输入。
  await waitForEditor(page, href, query)
  await page.key({ key: 'Enter' })
}

async function searchHidden(ctx: MgReadPluginContext, url: string, query: string) {
  if (!query.trim()) throw new Error('搜索词为空')
  const expected = new URL(url)
  return ctx.webview.withPage({ input: 'headless', timeoutMs: 20_000 }, async page => {
    await page.navigate(expected.href)
    if (new URL(await page.getUrl()).origin !== expected.origin) {
      throw new Error('搜索页跳转到未知站点')
    }
    await enterSearch(page, expected.href, query)
    const end = Date.now() + 6_000
    do {
      const result = await page.executeJavaScript<{ href: string, query: string, html: string }>(`
        const list = document.querySelector('#results[data-ready="true"]')
        return { href: location.href, query: list?.dataset.query ?? '', html: list?.outerHTML ?? '' }
      `, { timeoutMs: Math.max(1, end - Date.now()) })
      if (result.href !== expected.href) throw new Error('结果页地址已改变')
      if (result.query === query && result.html) return result.html
      await new Promise(resolve => setTimeout(resolve, 150))
    } while (Date.now() < end)
    throw new Error('未取得匹配的搜索结果')
  })
}
```

如果确实需要前台输入，在用户明确发起的路径选择 `{ visible: true, timeoutMs: 20_000 }`，
同样把 `page` 传给 `enterSearch`。若需要真人登录或验证，先结束回调，向主程序报告
`interaction_required`，由用户处理后重新发起。不要在回调里等待另一个调用打开登录页。

## 旧宿主和 sessionV1

### 保持老来源可用

- 新来源使用公开声明。兼容历史运行环境时，调用前检查
  `typeof ctx.webview?.withPage === 'function'`。仅当方法缺失时沿用原来源的整段串行队列
  和 `open`。同样按需检查 `ctx.browser?.session?.fetch`、`page.waitForSelector` 等方法。
  老环境没有隐藏输入保障时停用该能力。不能凭有 `open` 或 `click` 推断支持隐藏输入。
- 不要捕获新版调用的失败再走旧版重放。检查方法存在性只解决 API 版本差异，宿主仍可能缺少
  浏览器或特定能力。缺少会话支持时，普通 `ctx.http.fetch` 不会自动获得浏览器登录态。
- 迁移时把原来从 `open` 到最终读取的整个临界区换成一次 `withPage`。共用函数只接收页面，
  避免它们另开页面。若一个来源混用多个旧调用路径，要共用同一个老队列，避免各自加锁。

```ts
// serializeLegacy 是旧来源已有的整段队列，必须覆盖打开、导航、等待和读取。
async function readCompatible(
  ctx: MgReadPluginContext,
  url: string,
  serializeLegacy: (task: () => Promise<string>) => Promise<string>,
) {
  const read = async (page: PluginWebViewPage) => {
    await page.navigate(url)
    await page.waitForText({ scope: 'text', text: '目录', timeoutMs: 6_000 })
    if (new URL(await page.getUrl()).href !== new URL(url).href) {
      throw new Error('目录页面已改变')
    }
    return page.getHtml()
  }
  if (typeof ctx.webview?.withPage === 'function') {
    return ctx.webview.withPage({ timeoutMs: 20_000 }, read)
  }
  if (typeof ctx.webview?.open !== 'function') throw new Error('当前宿主没有页面能力')
  return serializeLegacy(async () => read(await ctx.webview.open()))
}
```

### 维护 `ctx.browser.sessionV1`

这里的入参和返回值在公开类型中为 `unknown`。按实际契约构造并校验，不从 Runtime 导入接口。
`sessionKey` 是旧协议字段，不会为同一来源创建第二个并行页面。

- `request` 必传 `version: 1`、`sessionKey`、`url`、`method`、`headers`、`body`、`interaction`
  （`'silent'` 或 `'allow'`）、`presentation`（`'hidden'` 或 `'visible'`）、`transport`、
  `timeoutMs` 和 `maxResponseBytes`。GET 也要传 `body: null`，无请求头传 `headers: {}`。
  `sessionKey` 为 1 到 64 个英文字母、数字、点、下划线或短横线。HTTPS、同源、头白名单、
  方法、超时和体积限制同会话 HTTP。响应校验 `version: 1`、`status`、`finalUrl`、`headers`、`body`。
  旧响应如包含 `sessionUserAgent`，仅供旧媒体代理原样转发，不记录、持久化或自行伪造。
- `transport: 'http'` 由宿主使用 Profile 直接请求。只有搭配 `presentation: 'hidden'`
  才绕开页面调度。新代码用 `ctx.browser.session.fetch` 即可。`'html'` 导航并读取渲染后的 HTML，
  `'webview'` 走页面内同源请求。两者都会使用页面，不能在独占回调里再调用。
- `requestCoordinates`、`nativeInput`、`controlClick` 都传 `version: 1`、`sessionKey`、
  HTTPS `url`、`presentation`、`selector`（1 到 512 字符）、`timeoutMs`。
  只给 `nativeInput` 额外传 `text`（最多 16384 字符）。返回要核对 `version`、`accepted: true`
  和对应的 `action`（`coordinates`、`native-input`、`control-click`）。坐标结果另有
  `x`、`y`、`width`、`height`。这些方法可能导航，旧版实际点击和输入需前台可见。
  `presentation: 'hidden'` 不等于新版隐藏输入授权。

## 失败处理和验证

| 错误码 | 来源应如何处理 |
| --- | --- |
| `invalid_request` | 检查参数、协议、长度、超时、重入和调用作用域。修复调用方式 |
| `interaction_required` | 页面已由用户接管、焦点不可信、后台请求显示或需要人工处理。停止当前任务，必要时提示前台处理 |
| `unsupported` | 宿主或方法不可用、隐藏能力未获确认，亦可能是旧页面已被回收。下次从新任务开始，只选择已确认能力 |
| `cancelled` | 用户取消、页面关闭、文档切换或句柄过期。停止后续工作，原样抛出，不写缓存、不重试 |
| `timeout` | 排队、文档等待或执行超过预算。区分排队延迟与站点条件不成立。仅在新的有效调用中考虑重试幂等读取 |
| `overloaded` | 队列、宿主容量或结果过大。降低并发、缩小提取范围、改为分页，避免原样循环重试 |
| `plugin_execution_failed` | 检查脚本语法和显式返回、非法 JSON、跨域、页面加载、视口越界及平台输入错误 |
| `plugin_invalid_response` | Runtime 收到不符合契约的结果，检查宿主版本和结果结构，不用默认值掩盖错误 |

只对能辨明的分支做转换。跨运行环境用 `error.code`，不依赖私有错误类或提示文本。
`ctx.errors.raise` 只接受公开的 `interaction_required`、`source_access_blocked`、
`source_media_resolution_failed`，不要把其他 Runtime 错误码直接传给它。
已明确识别访问受限时可用 `source_access_blocked`，不能把任意 403、空结果或超时都解释成登录失效。

```ts
async function runSearch(ctx: MgReadPluginContext, url: string, query: string) {
  try {
    return await searchHidden(ctx, url, query)
  } catch (error) {
    if (error && typeof error === 'object' && 'code' in error &&
        error.code === 'interaction_required') {
      ctx.errors.raise({
        code: 'interaction_required',
        message: '请在前台确认来源页面状态后重新搜索。',
      })
    }
    throw error
  }
}
```

排查时只记录操作阶段、时长、稳定错误码和非敏感结果摘要。不要记录脚本正文、输入内容、完整地址、
页面正文、请求头或会话凭据。Runtime 的 WebView 调试日志可用于区分操作开始、完成与失败。
按[来源测试流程](source-testing-workflow.md)区分模拟、快速检查、实际主程序检查和实机结果。

1. 用可区分的 A、B 两章同时触发阅读、预存与下载，核对每次返回的章节身份，确认另一来源仍可运行。
2. 覆盖排队取消、等待超时、任务抛错后再读、旧句柄失效。验证失败结果未缓存且下一次任务能开始。
3. 两端分别验证页面显示与隐藏、前台接管、中文输入、Enter、Tab、控件重建、错误焦点及失败后无重复提交。
   检查真实字段和站点结果。命令成功或脚本模拟成功不能替代原生验证。
4. 覆盖会话 HTTP 并行、登录重定向、错误状态、CORS、非 JSON、超限正文和无浏览器宿主。
   不能用 Node mock 的结果推断设备实际支持。

## 契约和测试入口

- 唯一公开声明在 `packages/mg_read_source_api/index.d.ts`。类型引用见同目录 `README.md`。
- Runtime 的 `packages/mg_read_node_runtime/src/` 下，`plugin-manager-context.ts` 注入会话与错误接口，
  `plugin-webview-page.ts` 校验页面调用，`browser-work.ts` 管理排队与撤销，`plugin-browser-session.ts`
  校验会话与兼容请求。直接测试见同包 `test/browser-work.test.mjs`、`test/webview-page.test.mjs`、
  `test/browser-session.test.mjs` 和 `test/desktop-browser-session.test.mjs`。
- 只有改动平台行为时再看[WebView 宿主开发](webview-host-development.md)及
  `packages/mgread_plugin_runtime` 的 `desktop_browser_bridge_test.dart`、
  `windows_browser_session_host_test.dart`、`windows_browser_thread_test.cpp`、
  `AndroidBrowserSessionContractTest.kt`、`AndroidWebViewScriptTest.kt`、`AndroidBrowserResultsTest.kt`。
