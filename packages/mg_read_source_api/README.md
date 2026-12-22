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

需要用户操作时可调用 `context.errors.raise("interaction_required")`。已识别的访问受限可单独报告给 App。

```ts
context.errors.raise({
  code: 'source_access_blocked',
  message: '访问异常，请稍后再试。',
  annotation: '当前 IP 可能异常，请更换 IP 后重试。',
});
```

`message` 和 `annotation` 由 Runtime 有界校验后透传；它们只用于说明已发生的来源状态，不用于绕过验证或访问限制。
