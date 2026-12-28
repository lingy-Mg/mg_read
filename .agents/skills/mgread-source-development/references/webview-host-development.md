# WebView Runtime 与平台宿主

## 事实入口

- Runtime 调度与传输见 `browser-work.ts`、`plugin-webview-page.ts`、`plugin-browser-session.ts`、`desktop-browser-session.ts`。
- Android 的 Javet 入口从 `AndroidBrowserJavetBridge.kt`、`AndroidBrowserResults.kt` 跟进，
  私有 Node 进程从 `AndroidNodeBrowserSessionHost` 跟进。共用的页面实现查 `AndroidBrowserSessionHost.kt`、
  `AndroidBrowserSessionContract.kt`、`AndroidWebViewPagePrimitives.kt`、`AndroidOffscreenPage.kt`。
  来源作者通常只需[公开接口](webview-api.md)和[场景验收](webview-recipes.md)。
- Windows Flutter：`windows_browser_session_host.dart`、`windows_webview_page.dart`
- Windows native：`windows/windows_browser_host.cpp` 与头文件
- Windows 插件按需启动 `windows/windows_browser_thread.h` 的独立 STA 和异步回包窗口。
  验证使用 `mgread_browser_thread_test` 从 MTA 调用，并覆盖视频播放后打开多个来源。
- 直接测试：`desktop-browser-session.test.mjs`、`windows_browser_session_host_test.dart`、
  `AndroidBrowserSessionContractTest.kt`

先定位目标平台和状态转换，不预加载另一平台实现。

## 共同状态机

| 状态 | 操作 | 结果 |
| --- | --- | --- |
| absent | `open(visible)` | 创建 hidden 或 visible |
| hidden/visible | `open(visible)` | 复用页面，保护调试固定和用户可见状态，拒绝后台抢占 |
| hidden | `show` | visible |
| visible | `hide` 或 Windows 用户关闭窗口 | hidden，页面保留 |
| hidden/visible | `close` | absent，取消任务并销毁 |
| 任务结束 | `page.release` | 仅撤销匹配的占用，通常保留文档，解除隐藏输入挂载 |
| Android 用户关闭 | 非调试固定 / 调试固定 | 销毁 / 隐藏，下一次使用前重新确认状态 |
| absent | 普通页面命令 | `unsupported`，不得隐式重建 |

同一 pluginId 共用一个调度队列。普通页面与 Android 独立阅读进程中的页面各有自己的生命周期，
不能混用句柄和占用标识。平台状态、Runtime cache 和真实窗口可见性必须一致。

## 调度、传输与原生边界

- 页面任务按来源调度，同级 FIFO，长时间等待自动提级。`withPage` 内使用独立命令队列，禁止嵌套申请外层调度。
  `show/hide` 走控制旁路。`close` 取消在途及排队工作。释放回调不等待宿主确认。
- `page.open` 携带的 reservation 在命令间隙也阻止回收。`page.release` 仅释放匹配的标识，丢失释放时以期限兜底。
  后台不可操作可见或调试固定页面。`debug.show` 仅显示，`enter` 固定，`exit` 取消固定并隐藏。
- 宿主会话 HTTP 可与页面并行，不导航或影响显隐。取消时只断开本次传输。
- deadline 包含排队与执行；timeout/cancel/navigation/close 都清理结果键，迟到 Promise 不能写入永久表。
- JSON 明确编码一次并在进入控制面前检查 UTF-8 大小；超限稳定失败或走专用数据面，不能靠 WS 断线限流。
- 常规输入限制在可见目标 WebView，原生换算 CSS 视口坐标。`input:'headless'` 仅限宿主确认的
  隐藏页面任务，各步携带同一 reservation，显示、释放或到期后不再接受。Windows 宿主检查 CSS 视口，
  尚未出队的输入可单独撤销。STA 复核窗口隐藏和截止时间，在按下完成回调中异步提交释放。
  Android 仅在占用期间挂载私有虚拟显示，直接派发
  MotionEvent、InputConnection 和 KeyEvent，禁止用页面 JS 模拟输入或发送全局按键。
- WebView 控件焦点和网页编辑框焦点可能不同。两端的隐藏页在原生点击前记录命中控件的弱引用，
  后续编辑或按键前核对焦点，不能依赖重排后的坐标。主动导航、Tab 或释放时清除跟踪。
  等待期间复核归属，IME 提交前核对取消和剩余期限。不能将文字或按键传给探测脚本或重放编辑。
  渲染器丢失时先移除会话，再结束任务，避免撤销脚本或导航时继续使用失效的 WebView。
- 宿主原生阻止新窗口、外部协议、下载、文件选择、权限、对话框和全屏；静音能力必须由真实平台证据证明。
- Windows 用户关闭窗口只隐藏；脚本 `close` 才销毁。Windows 支持用户主动 F12，来源也可通过公开的
  `page.cdp` 使用 CDP 能力。
- Android multi-profile 不可用时明确记录 `single_fallback`。
  多个来源可以各有页面，同一站点的 Cookie 仍可能共用。普通隐藏页通常没有挂到显示器，
  显式隐藏输入才在本次占用期内挂载。不得通过变更全应用代理或清理全局 Cookie 修复某个来源。

## 排查导航和交接

- 区分表单的 `ctx.dialog.openWebView` 和网站登录。前者在 Android 走非导出的
  `AndroidVerificationActivity` 和单独的 WebView 数据目录，只加载本次验证页面。若旧版在
  `multi_profile_unsupported` 后立即报 `page.open unsupported`，先核对宿主版本和 Android Runtime 资产。
  不要放开网站账号对独立浏览器资料的要求。用 `integration_test/android_source_dialog_test.dart`
  在独立包中测试回传、取消、失败、超时和再次打开。验证页加载成功与真实短信发送成功需分别取证。
- Android 依次确认 `browser_session_load_start`、`browser_session_navigation_api` 和
  `browser_session_complete_error` 中的操作及错误码。先标记旧文档，再发起导航。兼容分支
  `load_url_fallback` 表示使用 `loadUrl`，本身不代表失败。主文档就绪后，站点仍可能异步填充正文。
- 验证旧页面在超时、同 URL 重新打开、跨文档跳转、渲染器丢失后的回调不能完成新工作。
  分别检查等待期间取消、运行中取消、旧释放迟到、交接后重新导航和队列恢复。
  读者退出时可取消自己的订阅，其他订阅者仍需拿到同一正文并等待持久化。
- 分开观察插件 HTTP、宿主会话 HTTP、WebView 导航及页面内部请求。公开的
  `configurePluginHttpProxy` 配置来源 HTTP 等数据面，不更改普通 WebView。
  Android 仅在 `network: 'source'` 并且已配置来源代理时由 `AndroidReaderClient` 连接非导出
  `AndroidReaderService`。核对独立进程名、数据目录、异步回调、代理切换、取消和断开重连。
  AndroidX [ProxyController](https://developer.android.com/reference/androidx/webkit/ProxyController)
  的覆盖设置作用于同一应用进程的所有 WebView，禁止在主进程里按来源切换。网络对照实验只在独立测试进程中进行，
  等生效回调后再导航。保留用户原有设置。测试日志不得含代理凭据、页面正文或账户信息。

## 最小验证

- Runtime/broker：固定 Node typecheck、`desktop-browser-session` 和相关 contract。
- Windows Flutter：相邻 fake-platform/HTTP、browser host 和 reverse-wire 测试；native 变化再构建 Windows Debug。
- Android：目标 Kotlin 单测与 Gradle 编译；真实页面只在用户授权后通过允许设备的 Integration Test。
- 真实验收分别检查显隐/关闭、输入、导航、错误、禁用越界能力、静音和资源清理。Windows 证据不替代 Android。
- Android 的 `integration_test/android_browser_session_test.dart` 覆盖本地页面与输入守卫。
  在进入设备步骤时才读仓库 `.agents/references/android-testing.md`，确保独立测试包名经 APK 核验。
  Windows 的 `mgread_browser_thread_test` 与整书管道构建入口见 `packages/mgread_plugin_runtime/AGENTS.md`。
  站点实测、临时测试网络与正式配置分别记录。
