# `@mgread/source-api`

这是 MgRead 数据源唯一的编译期公开接口声明包。Runtime 负责实现、校验和平台差异；数据源只引用类型，
不导入 Runtime 内部模块，也不在自己的 `src/` 中复制 `MgReadPluginContext`、`PluginWebViewPage` 或
`PluginWebViewApi`。

在数据源 `package.json` 的开发依赖中引用本包。

```json
{
  "devDependencies": {
    "@mgread/source-api": "file:../../../packages/mg_read_source_api"
  }
}
```

在插件调用期间通过上下文读取页面。

```ts
import type { MgReadPluginContext } from '@mgread/source-api';

async function readPage(context: MgReadPluginContext, url: string): Promise<string> {
  return context.webview.withPage({ timeoutMs: 20_000 }, async page => {
    await page.navigate(url);
    await page.waitForSelector('main');
    return page.getHtml();
  });
}
```

`withPage` 在等待和执行期间共用一次期限。回调内只使用传入的页面，等待命令完成，不嵌套申请页面或调用
`close`。回调退出后自动释放，不能保存句柄。兼容旧宿主时先判断方法是否存在，缺失时使用已有的 `open`
和来源队列。只需要登录态的 HTTPS 文本请求可用 `context.browser.session.fetch({ url })`，不会导航。

WebView 全部公开方法和参数以 `PluginWebViewPage` 为准。Windows WebView2 支持原始命令通道
`page.cdp`，Android 当前返回 `unsupported`。

### Android 匿名阅读跟随来源 HTTP 网络

只有依赖页面脚本且无需登录的公开内容，才考虑 `withPage({ network: 'source' }, …)`。
Android 在主程序配置了显式来源 HTTP 代理时按该设置读取，未配置时使用普通页面网络。
Windows 仍使用普通隐藏页的默认网络。省略 `network` 保持所有平台原有行为。
插件不能指定代理地址，也不能从选项推断某次请求实际经过了代理。

```ts
async function readPublicChapter(context: MgReadPluginContext, url: string) {
  return context.webview.withPage({ network: 'source', timeoutMs: 20_000 }, async page => {
    await page.navigate(url);
    await page.waitForSelector('main[data-ready="true"]');
    if (await page.getUrl() !== new URL(url).href) throw new Error('章节地址已改变');
    return page.getHtml();
  });
}
```

示例假定站点原地址不变且用 `data-ready` 标记渲染完成。请按真实站点核对章节身份与正文。
该选项仅对本次独占回调的页面命令生效，不能传给 `open`，不改变 `ctx.http.fetch` 或
`ctx.browser.session.fetch`。不要依赖跨任务的登录状态或把它当作无痕保证。
不能与 `visible: true`、`input: 'headless'`、显隐、关闭、点击、输入、按键或原始 CDP 混用。
当前 Runtime 会要求 Android 宿主确认支持。收到 `unsupported`、`interaction_required`、超时
或取消后应结束本次请求，不切换网络重新执行。旧 Runtime 可能忽略未知选项。

### 点击、输入和按键

默认只允许在可见的目标 WebView 中操作。Windows 和 Android 可在一次独占回调中显式申请隐藏输入。
下面假定来源已经确认搜索框位于视口左上角的指定位置，坐标单位为 CSS 像素。

```ts
await context.webview.withPage({ input: 'headless', timeoutMs: 15_000 }, async page => {
  await page.navigate(url);
  await page.waitForSelector('input[type=search]');
  await page.click({ x: 80, y: 32 });
  await page.inputText(query);
  await page.key({ key: 'Enter' });
});
```

Windows 使用 WebView2 的浏览器输入通道。Android 为该页面临时创建私有虚拟显示，使用原生触摸、
输入连接和按键。两端都不会用页面脚本合成事件或移动系统鼠标。移动端视口布局可能与桌面不同。
Windows 和 Android 的隐藏页在原生点击前用脚本记录命中控件的弱引用，在后续每次输入或按键前核对焦点。
脚本不接收待输入的文字或按键。控件移动后仍能识别，控件被替换、标签改绑或焦点位于无法核实的
框架中时，可能返回 `interaction_required`。此时应重新核对目标并点击，避免直接重试输入。
再次点击会更新目标，主动导航或发送 Tab 会结束此次跟踪。使用 Tab 切换时应等待新控件获得焦点。
`waitForSelector` 只等待元素出现，不保证坐标命中。文本提交到当前焦点，按键单独发送。
已经交给浏览器的操作无法通过取消撤回。来源应核对焦点和提交后的结果，不要盲目重放有副作用的操作。
浏览器派发事件无法保证站点放行。

只有 `withPage` 可申请 `input: 'headless'`，不可同时要求显示页面，也不可在回调中切换显隐。
无法创建私有显示或无法确认支持的宿主返回 `unsupported`。页面已显示或被调试固定时返回
`interaction_required`。用户接管、任务结束、取消或超时后权限失效。需要登录或人工验证时结束回调，
交由用户在前台操作。

需要用户操作时可调用 `context.errors.raise("interaction_required")`。已识别的访问受限可单独报告给 App。

```ts
context.errors.raise({
  code: 'source_access_blocked',
  message: '访问异常，请稍后再试。',
  annotation: '当前 IP 可能异常，请更换 IP 后重试。',
});
```

`message` 和 `annotation` 由 Runtime 有界校验后透传；它们只用于说明已发生的来源状态，不用于绕过验证或访问限制。
