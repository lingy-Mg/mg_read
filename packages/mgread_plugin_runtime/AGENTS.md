# mgread_plugin_runtime 增量规则

根 `AGENTS.md` 始终适用。本文件只补充 Flutter Runtime Facade 与平台宿主的所有权和验证入口。

## 按任务读取

- Facade 与 Supervisor 从[公开入口](lib/mgread_plugin_runtime.dart)、目标 part 和相邻测试开始。
- Android Javet 或私有 Node 进程/WebView：读所选后端的 Kotlin、Dart Supervisor、公开 provider 类型和直接 contract。
- Windows WebView2/Job：读目标 C++ 或 Dart host、reverse-wire fixture 和直接测试。
- Node.js Core、安装、artifact 或内部协议变化时，按 [Node Runtime 指引](../mg_read_node_runtime/AGENTS.md)查公开类型与直接测试。
- 本文 `test/` 默认相对本 package。主应用测试、`integration_test/`、`tools/` 和 Windows 构建命令以仓库根目录为起点。

## Package 所有权

- 本 package 独立拥有唯一 Flutter Facade、Node/原生双 Supervisor、Android 组合后端和桌面平台宿主；Node.js Core
  位于同级 `mg_read_node_runtime`，构建后只以 package asset 形式进入本 package。
  各平台 Runtime 资产在 pubspec 中按目标平台声明，正式包只携带本平台运行时，桌面仍同时保留 Node 和 Bun。
- 主应用只调用版本化 `PluginRuntime.invoke`；不得获得 executable、PID、端口、ready、bootId、内部 URL、
  wire envelope、Runtime 数据根或平台对象。

- 区分宿主打包与来源装载：正常 App 预置两套宿主，来源 artifact 可在安装后导入，由归属引擎按需装载；
  不为 Node 和原生来源分别发布正常 App 版本。Node 单文件和原生 DLL/SO 的 artifact、加载与更新规则分别由
  [Node Runtime](../mg_read_node_runtime/AGENTS.md) 和[原生 Runtime](../mg_read_native_runtime/AGENTS.md) 拥有。

## 运行后端与资源归属

- Windows x64/macOS arm64 同包包含固定 Node 26.10.0 和 Bun 1.4.4；默认 Node，
  `DesktopRuntimeSettings` 在组合根读取选择，App 冷重启后生效，两个 JS 后端共用数据根且一次只启动一个。
  ready/HTTP/hello 必须校验实际引擎及版本，Bun 的 `nodeVersion` 只表示兼容层；不得伪造 Node 版本。
  Windows Rust 来源仍独立并存。桌面重启继任进程先等待旧进程退出，再打开业务数据库和 Runtime。
  设置回归见 `test/desktop_runtime_settings_test.dart`，Bun 用例由 `test/desktop_runtime_facade_test.dart` 加载，
  另查根应用桌面设置和重启测试。

- Android 正常包同时包含 Javet 与 arm64-v8a 私有 Service 中的 Node 24.21.0；设置页保存所选 Node 后端，
  重启 App 进程后生效，默认 Javet。启动组合根必须先初始化 `AndroidNodeRuntimeSettings` 再创建 Facade；
  ARMv7 自动使用 Node 24.21.0 私有进程，禁止选择或创建 Javet；x86_64 无 Node 库时仅可选择 Javet。Rust 原生后端与所选 Node 后端并存，WebView 仍由主进程持有。Runtime 私有数据
  不得承载主应用持久化权威。
- Windows/Android 默认同时交付 Node 和 Rust 宿主，Facade 按来源引擎归属路由；两种来源 ID 必须全局唯一。
  `MGREAD_NATIVE_RUNTIME=true` 只用于原生独立性验收，该包不提供 Node 切换设置。Windows 按该 define
  裁剪 Node Runtime 资产；Android 正常包用 hybrid source set，独立性验收包用 nativeRuntime source set。
  私有 Service 只经 Binder 引导 Rust 服务；控制 HTTP 属于 worker，资源流属于已初始化插件，不能在 Dart 内新增回环代理。
  Windows App 与 Rust worker 的管理请求走私有标准输入输出管道，来源内容和资源仍使用插件的回环 HTTP。Dart 或
  Android 主进程仅读取安装目录是否为空，待卸载和损坏目录仍交给 Rust 处理。代理设置在实际启动时应用，卸载最后一项后确认 worker 退出。
  资源归属统一由 `source_resource_url.dart` 解析；原生结果还需验证认证 worker 登记的插件和端口，响应属于当前世代。
  `SourceResourceResolveInvocation` 在获取资源前重建当前端口，原始 payload 跨重启保留。内容直接 HTTP 请求插件，取消关闭本连接。
  原生启停、更新、卸载、清缓存、代理变更共用确认退出后的 worker 冷重启；未启用来源禁止加载。
  原生测试先构建 `tools/build_native_runtime.ps1` 的产物，再执行 native Facade/Android integration；修改
  Kotlin 停止语义必须验证 worker 真正退出后才允许下一次启动。

- 来源主页 `sourceUrl` 缺省或为 null 时解码为 null，只影响网址展示，不影响来源安装、启用或内容调用。
- `SourceResourceResolveInvocation.filterVideoAds` 是可缺省的宿主单次播放偏好，随 resolve 传给支持 HLS 变换的资源所有者。开启时 Node/Bun 提供通用策略兜底，关闭时清除该播放描述的来源过滤策略，缺省及不支持变换的资源所有者保留原语义；主应用不解析或改写资源 token，不把设置持久化进 Runtime。

## 导入与延迟更新

- Windows/macOS、Android Javet 与 Node 进程后端共用 `plugin_artifact_importer.dart` 的整次导入排队、
  大小限制、分块文件写入、manifest、失败清理及目录结果确认；本地选择导入也必须进入同一队列。
- `PluginRuntime.stagePluginUpdates` 只暂存已安装 Node 来源的升级，沿用同一串行校验事务；已校验的 `update-*`
  目录在新宿主首次准备时才转为 Core 可见的 `batch-*`，当前宿主的任意 Core 重启不得提前生效。
  直接回归为 `plugin_batch_import_test.dart`、`android_plugin_batch_test.dart` 与 Kotlin `AndroidPluginArtifactTransferTest`；
  根 `integration_test/android_deferred_source_update_test.dart` 在隔离包中跨两次 App 进程启动验收。
- Android 通过 `beginPluginTransferBatch` 一次分配整批私有 `.part` 路径。Dart 直接写文件，Core 统一校验
  manifest 与包内 ID/版本，Kotlin 复核长度/CRC 并一次 rename 批次目录，再刷新 Core/Service。禁止逐块传字节。
  两个 Android 后端共享 `data/import-inbox`；旧 Javet inbox 在宿主创建时迁移。宿主只在创建时回收未发布暂存，
  不得在 Core 重启时删除正在写入的批次。

- Node 局域网导入按根目录 `tools/content_limits.json` 生成的 `pluginArtifactBytes` 和 `pluginBatchBytes`
  限制单文件与整批大小，完整暂存并校验后只重启一次；Android 不按文件数
  分批重启。Javet 重建 Core 并清理来源模块，进程后端重启私有 Service。返回结果须核对重启后的实际目录状态，
  不能把隔离或回滚报为安装成功。回归入口为 `plugin_batch_import_test.dart`、`android_plugin_batch_test.dart`
  与 Kotlin `AndroidPluginArtifactTransferTest`。

## 账号、表单与音频计量

- 网站账号的公开入口为 `SourceAccountInvocation` 和 `InstalledPlugin.account`。Windows 与支持独立资料的
  Android WebView 使用专属资料，关窗保留登录，本机退出只清理被撤销的账号资料。禁止回退到共享 Cookie。
  桌面回归见 `test/website_account_test.dart`，Android 覆盖 Hybrid、Javet 两种宿主。

- 普通来源的登录 Cookie 手动迁移由 `SourceCookieTransfer` 在 Flutter 宿主本地处理。仅允许已启用、
  安装网址匹配的独立网页资料，拒绝可见窗口、调试固定和占用中的网页。两个 Android 后端都使用主进程
  对应 Profile，不回退到默认 CookieManager。导出只在用户确认后写剪贴板，导入失败要核对回滚。
  无名小站的表单账号复用发现网页，仅当 ID 为 `org.mgread.hgeme` 且安装网址和目标均为
  `https://www.hgeme.com/` 时保留原普通网页的手动迁移。其他表单账号和所有专属网页登录资料不开放迁移。
  回归见 `test/webview_cookie_transfer_test.dart`，只用合成数据，不读用户会话。
- 无名小站的普通网页由宿主在首次导航前配置手机 UA 与布局，Android 两种后端共用 WebView 配置。
  登录或验证窗口可见期间拒绝同源隐藏打开，用户返回后才允许刷新。调整时核对 Windows、Android
  与该来源封面请求使用同一 UA，回归见 `windows_browser_session_host_test.dart` 和 `AndroidBrowserSessionContractTest`。

- 表单账号的前台间隔由 `PluginAccountResult.foregroundInterval` 传给应用，生命周期由当前来源的
  `SourceAccountController` 管理。零字段按钮和开关沿用 `SourceDialogInvocation`，表单必须由用户操作。
  对应行为测试见主应用 `test/features/source_account/source_account_test.dart`。

- Android 表单验证由非导出的 `AndroidVerificationActivity` 在 `:mgread_verification` 进程中显示。
  先确认进程与独立 WebView 目录，再初始化控件。只接受 Runtime 生成的一次性回环地址。进程间消息只控制窗口生命周期。
  不把网站账号降级到单用户资料。回归见 `AndroidBrowserSessionContractTest` 和
  `integration_test/android_source_dialog_test.dart`，后者使用隔离后缀 `xmverify` 与 `MGREAD_TEST_DIRECT_IMPORTS=true`。

- `SourceContentInvocation.playbackSession` 仅用于前台播放器发起的音频会话。带计量确认信息的资源仅限
  会话级音频。宿主使用 `SourceAudioUsageInvocation` 发送累计毫秒，禁止将临时会话标识持久化。
  表单成功切换身份可返回 `PluginDialogReply.accountChanged`。直接回归见 `test/discovery_search_input_test.dart`。

## WebView 页面调度与隐藏输入

- `PluginInvocationCancellation` 在 JS 内容调用上携带浏览器排队优先级，提级只调整等待顺序。
  平台在 `page.open` 与匹配的 `page.release` 之间保留页面，过期可回收。可见或调试固定的页面拒绝后台操作。
  会话 HTTP 不占页面操作槽，取消 HTTP 不得停止导航或隐藏窗口。
- Windows 在等待创建之前记录请求携带的占用标识。释放只撤销同一来源、同一标识的未完成调用。
  隐藏页被接管时同时撤销旧导航和脚本。页面池已满且有任务在等待时，释放和到期都要唤醒等待者，
  重新检查候选页面归属与可见性。交接回归见 `windows_browser_session_host_test.dart` 和
  `desktop_browser_bridge_test.dart`。
- Android 的 `network:'source'` 仅允许显式选择的隐藏匿名阅读。Javet 和私有 Node 后端在来源 HTTP 配置成功后
  同步代理给原生宿主。未配置时仍走普通宿主页，配置后只在非导出的 `:mgread_reader` 进程设置 WebView 代理。
  该进程初始化独立数据目录并等代理回调后再导航。主进程和阅读进程均校验占用，取消、到期、代理变更或用户接管
  后不能复用旧标识。旧版单 Profile 进程拒绝第二个请求此能力的来源，不回退到直连或共享登录态。
  Binder 仅传控制信息和文件描述符，请求与结果通过有大小和时间上限的套接字异步传输，主线程不得等待 IO。
  回归见 `AndroidReaderProtocolTest` 和 `AndroidBrowserSessionContractTest`。

- Windows 的 WebView2、窗口与 COM 回调由独立 STA 消息循环持有。Flutter 平台线程的 COM 模式可能在播放视频后改变。
  隐藏输入仅限当前页面任务。Dart 校验占用标识和视口，Windows 以独立输入编号撤销尚未出队的命令。
  STA 复核窗口和最早截止时间。WebView2 不保证 CDP 完成顺序，按下回调异步派发释放，停止、超时和关闭
  只结算一次。不能等待回调或嵌套运行消息循环。
  Android 默认隐藏页面不挂载，显式申请输入的页面只在占用期内挂载到私有虚拟显示。
  两端的隐藏页都在原生点击前记录控件弱引用，后续编辑或按键前核对焦点，不以重排后的坐标推断原目标。
  IME 线程实际提交前检查取消、命令期限、页面占用期限和焦点等待期限，禁止阻塞等待主线程。
  `integration_test/android_browser_session_test.dart` 验证重排、换绑、按键和过期恢复。并发测试可给
  `tools/build_android_runtime_fixture.mjs` 的输出路径追加参数 `--peer`，同时导入两个测试包，并指定
  `--dart-define=MGREAD_TEST_BROWSER_PEER=org.mgread.android-input-peer`。
  两端的常规点击使用原生缩放信息。
  两端通过队列异步传递调用和结果，不能让 STA 同步回调 Flutter 或跨线程建立窗口所有权。
  原生回归用 `cmake --build build/windows/x64 --config Release --target mgread_browser_thread_test` 单独构建。
  将 `build/windows/x64/runner/Release` 加入进程 PATH，运行 `build/windows/x64/plugins/mgread_plugin_runtime/Release/mgread_browser_thread_test.exe`
  并传入独立的测试配置目录绝对路径。测试进程以 MTA 发起真实 WebView2 页面请求，不使用用户浏览器配置。

## WebView 联网验收

- 爱丽丝联网诊断位于 `integration_test/android_aisishuwu_reading_test.dart`。仅在已授权设备上使用隔离后缀
  `alicereadqa` 和 `MGREAD_LIVE_ALICE=true`，按 Android 手册核对 APK 并将单文件插件放入所选后端的导入目录。
  可用 `MGREAD_TEST_ANDROID_NODE_PROCESS=true` 切换独立 Node，增加 `MGREAD_TEST_ALICE_PEER=true` 时同时放入
  `tools/build_android_runtime_fixture.mjs` 生成的插件。可选的应用私有 `files/test-proxy` 只接受回环测试端点。
  同一套隔离配置可运行 `integration_test/android_aisishuwu_book_concurrency_test.dart`。用
  `MGREAD_ALICE_WORKERS` 选择整书下载并发数（默认 3，重叠验证至少 2），`MGREAD_ALICE_REFERENCE=true`
  额外串行读取一遍全集比对摘要。Android 由原生桥持有运行时，`debugDispose()` 不能证明进程退出。
  需要冷启动验证时增加 `MGREAD_ALICE_COLD_REPLAY=true`，首轮成功后移除本次测试的转发，停止已核验的
  测试包并确认其进程退出。保留测试包私有数据，用同一 APK 再跑一次，仅从书库回读。核对报告中
  `coldReplay` 为真、进程号变化和逐章摘要一致，回读成功后用例会清理保留的测试书库。

- 整书下载与书架预存的联网回归位于根应用 `test/features/reader/data/windows_webview_book_concurrency_test.dart`。
  先构建上述 Release 测试程序，仅在本次测试进程中设置 `MGREAD_LIVE_WEBVIEW_BOOK=1` 访问 Standard Ebooks，
  或设置 `MGREAD_LIVE_WEBVIEW_BOOK=aisishuwu` 使用本地构建好的爱丽丝书屋单文件插件访问官网。
  后者在临时目录校验入口文件摘要，要求样本目录完整且访客可读，按章对比 WebView2 正文和离线书库。
  测试自动使用 `--book-pipe` 转发 Flutter 消息并等待原生释放，临时书库和配置随测试清理。
  默认离线测试跳过该用例，正式插件不包含管道入口。

## 发现与响应预算

- `wire_connection.dart` 与 Node Core 共用根 `tools/content_limits.json` 生成的容量：普通内联结果 10 MiB，小说允许最坏六倍转义及 1 MiB 元数据，控制帧另加 64 KiB RPC 信封，写队列容纳两个最大帧；
  变更时同步 Core `runtime-payload-limits.ts`、协议 fixture 和 `discovery_payload_budget_test.dart`。

- 发现 `filters` 的不可变模型和解码归 `plugin_discovery_filters.dart`；直接回归为 `test/discovery_filters_test.dart`，
  经真实 Node 校验到 Dart 解码验证组合 target 与选中状态。

- 发现 `formDialog` 的不可变模型和专用 `SourceDialogInvocation` 属于 `plugin_discovery_dialog.dart`。
  表单值只用于一次动作，不能作为发现目标。真实 Node 和模拟窗口的联调覆盖在 `test/discovery_search_input_test.dart`。
- 发现 `searchInput` 的公开模型和解码属于 `plugin_discovery_input.dart`，输入请求和结果状态由主应用拥有。

## Android Javet 生命周期与回归

- Javet 模块解析在 JNI 编译前记录模块名和引用者；异常只记录 Java 类型，禁止读取或格式化原始
  Javet Throwable 的 message/toString/stackTrace，也不得作为 cause 继续跨 JNI 传播。
- 已安装插件的入口编译也由 `AndroidJavetEngine` 记录 compile/instantiate/evaluate 阶段与 Java 异常类型；
  编译失败必须在回调内转换为稳定错误。真实 artifact 升级回归为根 `integration_test/android_source_update_activation_test.dart`，
  用独立包名和测试私有输入路径运行，避免长 Base64 define 超过 Windows 命令行限制。
- Javet 零参数直接回调经 JNI 传入 null 参数数组；唤醒/失败信号使用 `AndroidJavetSignalCallback` 接受
  nullable array，禁止使用非空 Kotlin vararg，否则未捕获 Node 异常会退出整个 App。回归入口为
  `AndroidJavetSignalCallbackTest` 和可选真实 JNI `AndroidJavetCallbacksNativeTest`，发布前另验 release 冷启动。
- Javet 的唯一 VM 由 `AndroidRuntimeEventLoop` 单线程拥有，能力调用、模块求值和 Core 生命周期通过
  Promise 回调完成；禁止在 JNI 模块加载回调内再次运行 libuv。先用 `RunNoWait` 消化就绪任务，再用
  `RunOnce` 等待内核事件；Android 私有管道把新任务、取消、单次期限和 WebView 完成通知唤醒到该线程，
  不使用 sleep 或周期性 Handler pump。Core 重启使旧调用失效，关闭时停止接单并有界释放同一 VM。
- 回归入口为 `AndroidRuntimeEventLoopTest`、`AndroidBrowserResultsTest`、Node 包的
  `test/android-javet-async.test.mjs`。Windows 可追加 `-PmgreadJavetNativeTests=true` 运行
  `AndroidJavetCallbacksNativeTest`；仅测试运行时加载固定 Javet 6.0.1 桌面 JNI，不能算 Android 真机证据。

## 验证

- 在本 package 内用 `flutter test` 运行目标测试。Node 桌面 transport 变化时追加 Node package 的 `test:flutter-desktop`。
- 原生 transport 使用 `test/native_supervisor_test.dart` 和真实原生宿主验收，共享类型需覆盖旧 decoder 测试。
- 双引擎并存或按来源路由变化：运行 `test/hybrid_runtime_test.dart`；Android 正常包的实际内容调用另用根目录
  `integration_test/android_hybrid_source_test.dart` 验证，不把单宿主或 native-only 结果当作并存证据。

- Android 正常包的 `preBuild` 必须通过 `verifyNodeRuntimeLibrary`：校验固定 Node arm64 ELF 的长度与 SHA-256，
  禁止将 Git LFS 指针打入 APK。GitHub Android 构建先精确拉取该 LFS 文件；ARMv7 本地/CI 构建另执行
  `python3 tools/stage_android_node_runtime.py`，该脚本验证固定 ZIP 与 ARMv7 ELF 哈希；原生独立包不需要 Node 库。

- Android：执行目标 Gradle 编译；原生 Service 的启动、退出与重启需 Integration Test 验证真实进程生命周期，
  不能只用 Kotlin mock 代替。真实流程仍需用户明确授权。
- Windows：增加 reverse-broker、Dart fake-platform/HTTP 和 Facade reverse-wire fixture；原生修改再构建
  Windows Debug，且不得结束用户正在运行的 `mg_read.exe`。
