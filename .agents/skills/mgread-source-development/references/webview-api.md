# ctx.webview 公开 API

## 事实入口

- Runtime API 与校验：`packages/mg_read_node_runtime/src/plugin-webview-page.ts`
- 数据源唯一编译期声明：`packages/mg_read_source_api/index.d.ts`
- Provider 公共类型：`packages/mg_read_node_runtime/src/plugin-browser-session.ts`
- 引用示例：`packages/mg_read_source_api/README.md`
- 直接测试见 `packages/mg_read_node_runtime/test/` 下的 `browser-work.test.mjs`、
  `webview-page.test.mjs` 与 `browser-session.test.mjs`。

字段、参数、返回类型、错误码和上限以共享声明、Runtime 实现与测试为准；本参考只保留使用语义。

## 数据源引用方式

数据源在 `package.json` 的 `devDependencies` 中引用本地 `@mgread/source-api`，在 `.ts`/`.mts` 中只做
类型导入：

```ts
import type {
  MgReadPluginContext,
  PluginWebViewPage,
} from '@mgread/source-api';

async function readDocument(context: MgReadPluginContext, url: string) {
  return context.webview.withPage({ timeoutMs: 20_000 }, async (page: PluginWebViewPage) => {
    await page.navigate(url);
    await page.waitForSelector('main');
    return page.getHtml();
  });
}
```

不要从 `packages/mg_read_node_runtime/src` 深层导入，也不要保留来源自己的 Context/WebView 子集；否则新增
能力（例如 `cdp`、`click`、`inputText`、`key`、`close`）不会在来源编译期可见。

## 页面与生命周期

- 每个 pluginId 由宿主持有一个页面。导航、等待、核对章节身份、提取内容放入同一次 `withPage`。
  排队和执行共用期限，默认 30 秒，最多 120 秒，受外层调用期限限制。等待选择器只表示元素存在。
- 回调内只用参数中的页面，逐步 `await`。不要再调用 `open`、`withPage`、`close` 或会导航、输入的
  `sessionV1`，重入返回 `invalid_request`。退出自动释放，未完成的页面命令被撤销，保留的句柄返回 `cancelled`。
- 旧宿主通过 `typeof context.webview.withPage === 'function'` 判断支持情况，缺失时沿用来源的整段队列与
  `open`。不能捕获新接口错误后再跑第二遍。`open` 只保证单条命令串行，不提供跨命令独占。
- `show/hide` 只改变可见性。旧句柄 `close` 取消活动和排队任务并销毁页面。后台调用需要显示或用户操作时
  返回 `interaction_required`。不要在页面回调中无限等待人工操作。
- `evaluate` 执行来源脚本；HTML、fetch、等待和 URL 查询由宿主固定实现。JSON 结果必须保留合法类型并
  稳定拒绝不可序列化或超限值，不能静默丢字段或改成 null。
- `fetch` 在当前页面上下文执行、遵守 CORS 并携带浏览器凭据；来源只能看到浏览器公开的响应信息。
- 只需浏览器登录态时使用 `context.browser.session.fetch({ url })`，支持 HTTPS GET/POST，返回
  `status/finalUrl/headers/body`，正文是文本。宿主管理会话，不导航，不改变可见性。普通请求仍用 `context.http.fetch`。

## 人工交互

- 新接口不提供 `sessionKey`、原生对象、窗口句柄、内部 job ID 或 wire envelope。
- `click/inputText/key` 默认只作用于可见目标 WebView。Windows 和 Android 需要隐藏输入时显式调用
  `withPage({ input: 'headless' }, async page => { ... })`，按 CSS 视口坐标点击，向当前焦点输入或发送按键。
  不支持的平台返回 `unsupported`。禁止和 `visible:true`、`show/hide` 混用，不得退化为 DOM 伪造事件或 OS 全局输入。
  只有本次回调获得权限。用户接管即失效。需要人工验证时退出回调，通知用户在前台完成。
- 日志记录 WebView 操作阶段和结果。

## 最小验证

使用固定 Node 运行 Runtime typecheck 和 `webview-page`、`browser-session` 直接测试。覆盖单页复用、状态
转换、FIFO/控制旁路、取消/超时/close、合法 JSON、非法值、大小边界、CORS fetch 和稳定错误。
只有 provider 或原生宿主变化时才增加平台参考和平台测试。
