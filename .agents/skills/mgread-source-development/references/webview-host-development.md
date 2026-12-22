# WebView Runtime 与平台宿主

## 事实入口

- Runtime 调度与传输见 `browser-work.ts`、`plugin-webview-page.ts`、`plugin-browser-session.ts`、`desktop-browser-session.ts`。
- Android：`AndroidBrowserBootstrap.kt`、`AndroidBrowserSessionContract.kt`、
  `AndroidBrowserSessionHost.kt`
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
| absent | 普通页面命令 | `unsupported`，不得隐式重建 |

同一 pluginId 不能有多个 session/page。平台状态、Runtime cache 和真实窗口可见性必须一致。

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

## 最小验证

- Runtime/broker：固定 Node typecheck、`desktop-browser-session` 和相关 contract。
- Windows Flutter：相邻 fake-platform/HTTP、browser host 和 reverse-wire 测试；native 变化再构建 Windows Debug。
- Android：目标 Kotlin 单测与 Gradle 编译；真实页面只在用户授权后通过允许设备的 Integration Test。
- 真实验收分别检查显隐/关闭、输入、导航、错误、禁用越界能力、静音和资源清理。Windows 证据不替代 Android。
