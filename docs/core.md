# MgRead 核心规范

本文件只保存跨多个文件或 package 的稳定边界。先读目标文件头、最近的 `AGENTS.md`、公开类型和直接测试，
再由[最小路由](development/README.md)只打开一个相关章节。文件局部事实不得复制到这里。

## 决策与范围

- 指令优先级：用户当前要求 → 本核心规范 → 最近的 `AGENTS.md` → 公开契约与测试。
- 架构变化只修改本文件的相关章节，并同步公开类型、测试和调用方；历史原因由 Git 保存，不建立实现快照、
  阶段规划或重复 README。
- `mg_read` 是唯一 Flutter 主应用。每个任务只完成用户指定切片，不顺手扩展未来能力。

## 仓库与所有权

```text
lib/                               Flutter 主应用
packages/mg_read_reader_ui/        小说/漫画阅读器
packages/mg_read_audio_player/     音频播放器
packages/mg_read_video_player/     视频播放器
packages/mg_read_node_runtime/      Node.js Runtime Core
packages/mgread_plugin_runtime/     Flutter Runtime Facade 与平台宿主
plugins/sources/aisishuwu/          默认 Node 数据源参考实现与 artifact 构建器
plugins/sources/                    真实数据源及其他能力参考实现
```

- 主应用依赖方向为 `app -> features -> core/shared`。Widget 不直接访问网络、数据库、文件或 Runtime
  transport，也不在 `build()` 中发请求或写状态。
- `app` 装配业务适配器和路由。启动资源、就绪信号和重启归 `core/lifecycle`，关闭后不得重新开库或安排维护。
  主题、页面转场和导航活动归 `shared/presentation`。功能页由装配方传入目标构造器或回调，禁止反向导入 `app`。
- `features/plugins/application` 统一提供 `SourceContentGateway`、来源列表和章节分组缓存。
  发现、书架、阅读和播放通过该端口获取内容。Runtime 调试面板由插件模块维护，诊断页复用。
- 主应用只消费 Runtime 的版本化强类型 Facade；不得创建 raw Client/DTO/WS/HTTP handler，也不得向
  Runtime 注入主应用数据库、路径、Cookie、文件服务、callback、端口或平台通道。
- package 公开入口是唯一跨边界入口；禁止深层导入其他 package 的 `src/`。

## 主应用持久化与 Content Library

- `AppPersistence` 是 metadata 权威；`app_metadata.sqlite` 固定包含 `metadata_records`、`library_items`、
  `catalog_chapters`、`reading_progress`、`bookmarks` 五张持久表，schema 和生命周期只由 core persistence 管理。
- `ContentLibrary` 拥有书架、目录、正文、受控文件、小说/漫画/音频/视频进度和书签；Runtime 不打开
  主应用数据库，也不取得内容路径。
- 在线小说和漫画按数据源与远程作品 ID 复用同一条 `library_items` 记录。从发现首次阅读时，`ensureReadingItem`
  直接创建 `retained` 记录，已有记录保留原书架状态与可见性。目录、正文、进度和书签始终按同一书籍 ID 持久化。
  入架时原地更新为 `active`，书架列表和书架同步仅包含 `active` 记录。
- 书架上限由 `bookshelfMaxItemCount` 统一管理（共享容量策略默认 10000 本）。首次入架与重新入架在 metadata 事务内校验，
  未入架阅读及已入架更新均不占新名额。
- 受控对象先写入并校验，再通过 metadata revision CAS 切换引用；已提交 metadata 是恢复权威，无引用对象
  由有界 maintenance/GC 清理。
- 远程书籍只有按远程章节身份去重的追加目录；同步只追加未见身份，不修订或删除旧章。阅读会话固定打开时的
  `catalog_count` 上界，目录通过内部连续位置和 keyset cursor 分页，不把页码或全量内存载入作为持久权威。
- 书架首屏只读取列化热字段并联查统一进度；完整详情 JSON 延迟读取。正文与文件存储由可重试共享 Future
  后台预热，不阻塞 metadata 和设置就绪后的书架首屏。
- Runtime 结果只有经公开 Facade 和强类型 adapter 校验后才能入库；没有公开协议时保持 `unsupported`。
- 宿主详情快照必须有界且 JSON 兼容。
- 漫画图片统一按书籍 ID 写入可清理的缓存。未命中时仍可按原数据源、作品身份读取旧版临时缓存中的同版本图片。
  图片地址按资源持久化策略处理，仅限会话的地址不落盘。
- 视频离线缓存由主应用媒体模块按数据源、内容、分组与选集管理。下载任务独立于播放器路由，
  只在文件写完后发布可播放缓存。播放地址和请求头仅用于当前下载，不写入缓存索引或备份。
- BT 提前缓存和边播边存共用 `SourceVideoCache` 队列。未完成任务的种子元数据、暂停标志和分片校验记录
  只存于应用私有下载目录，不进入备份。启动时先复核已落盘分片再联网续传。下载中播放复用任务会话，
  只有完整文件和离线清单一起发布后，才可脱离 BT 会话播放。
- 公共 Tracker 订阅和测速结果仅由媒体模块保存在本机，不进入通用设置、备份或续传计划。
  前台空闲时异步更新，导入和续传只读取内存快照；仅在已启用加速且资源没有自带 Tracker 时补充节点，已知私有种子除外。
- 本地 TXT/EPUB 由 `ContentLibrary` 受控导入，不使用虚构插件身份或 Runtime。导入先持久化任务、流式复制
  与摘要校验，在可取消 isolate 内解析，确认后发布不可变 generation 并事务切换目录、进度及书签；失败不生成半本书。
  原文件、解析资源、用户封面只由 core persistence 管理。阅读/导出持有 generation lease，GC 保留活动、上一版本及
  已租用内容；旧 generation 不能覆写新进度。重解析保留条目身份，语义锚点无法精确迁移时明确提示并保留上一版本。
  导入任务最多保留最近百条与七天终态，确认预览二十四小时后须重新选择文件。正文分段是内部读取边界，不是作者目录。
- EPUB 当前仅支持纯文字与纯图片正文，独立封面视为元数据，不计入图文混排。正文同时含文字与图片时明确
  拒绝导入，提示暂不支持图文混排；不得静默丢弃图片、文字或用另一套 EPUB UI 绕过支持边界。
  标准语义标记的附加出版说明保留在书籍介绍并提示迁移，不与正文混排，也不得静默删除。

## Runtime 与平台宿主

- 「发现」、个人页和底部导航共用 `activeSourceProvider` 解析出的唯一当前来源。只有当前源能贡献账号和底栏入口。
  切源时撤销旧调用，清空私有视图，重新激活后由网站复核身份。来源声明 `account` 和可选的 `navigation.bottom`，
  Flutter 通过 `InstalledPlugin.account` 与 `SourceAccountInvocation` 使用，私有页面复用发现文档与追加校验。
  `account.getState().entries` 独立于底栏。个人栏目和底栏项指向同一目标时共用路由与分页，其他栏目从「我的」进入子页。
  账号资料、菜单与站内入口由宿主统一布局。「我的」仅在显示本地资料卡时展示本机阅读统计。
  网页登录使用平台独立的浏览器资料。授权绑定来源 ID、安装或开发渠道、登录网址和同源 GET 范围。
  升级、重新构建和缩减权限沿用原资料，扩大权限或改换登录网址须重新授权。退出先撤销绑定，再清理本机资料，
  不影响本地书架。详细范围见[当前来源账号试点](planning/source-accounts.md)。
- 用户可在已适配来源的发现页手动迁移本人登录 Cookie。入口和固定 HTTPS 站点由应用指定，
  Runtime 在本机核对来源 ID 与安装地址，使用该来源的独立普通网页资料。此操作不适用于网站账号绑定、
  共享资料或匿名阅读进程。导出须经用户确认，导入后由站点复核登录，失败时恢复原会话并核对恢复结果。
  Cookie 不通过插件调用、脚本、诊断或传输协议传递。

- Windows x64/macOS arm64 的 JS 数据源宿主同包交付固定 Node 与 Bun，默认 Node。选择由 Runtime-owned
  启动偏好持久化，App 冷重启后生效；共享 JS 来源数据根，一次只启动所选宿主。开发构建仍用固定 Node/npm。
  Bun 启动禁用 dotenv 与自动依赖安装，代理传输使用打包的 Undici；ready/HTTP/hello 校验实际 Bun 版本，
  Node 兼容版本不得伪装成固定 Node 二进制版本。Windows 原生来源仍通过独立 Rust 宿主路由。

- Windows/Android 默认 App 并存 Node 与原生数据源引擎，Facade 按安装来源的引擎归属路由调用、管理和传输；
  两端使用独立宿主、安装根和资源服务。Android 正常包同时包含 Javet 与私有 Service 中的 Node 后端，
  ARMv7 进程仅启用 Node 私有进程后端；ARMv8 保留两种 Node 后端。选择按当前进程 ABI 校验，
  设置中保存选择并在 App 进程重启后启用；两者共享 Node 来源数据根，不在运行中替换 VM。
  JS 侧一次只启动一个所选 Runtime/VM，禁止来源创建 Worker、子进程、第二 VM、native addon 或自定义 loader。
- `MGREAD_NATIVE_RUNTIME=true` 保留为 Windows/Android 原生独立性验收构建；该构建不包含 Node/Javet/V8 和
  Runtime JS 资产。原生安装目录为空时，启动检查和全局管理查询不拉起 Windows EXE 或 Android 私有 Service，首次导入可以启动宿主。
  Rust 宿主仅为已启用来源按需加载初始化 ABI v3 DLL/SO；宿主拥有安装和调用生命周期，插件拥有上游 HTTP、专属缓存及动态回环服务，
  初始化后内容和资源均走插件 HTTP。原生可信插件按目标 ABI 发布；动态库更新和卸载经
  worker 冷重启完成。资源使用自包含描述，统一 Facade 在下载前按引擎与来源重建当前端口。macOS 当前只有 Node 引擎，不接收原生归档。
- Runtime 独立拥有 Node Core、Android Javet/进程后端、desktop Node launcher、Supervisor、内部控制/数据面、Plugin
  API、安装、私有数据根、瞬时诊断和 Flutter Facade。
- Windows Flutter Facade 通过子进程标准输入输出管道发送 Rust 宿主管理请求。Android 通过 Binder 引导
  Rust 宿主并使用认证回环 HTTP 管理。Flutter Facade 的 HTTP 就绪探测、WebSocket 和插件包下载共用回环传输层。
  该传输层使用独立客户端直连数字回环地址，隔离应用 HTTP 覆盖、环境代理和来源代理。
- `packages/mg_read_source_api` 拥有共享内容语义及 JS 宿主 Context/WebView 声明；来源不得复制 Context 子集。
  原生 C ABI 由 `packages/mg_read_native_runtime/abi` 唯一定义，使用相同内容投影和强类型 Flutter Facade；
  不用虚构 Node 版本或 JS 对象模拟原生上下文，未实现的 WebView 能力明确返回 `unsupported`。
- Runtime 数据只包含不可变安装版本、插件私有 data/cache、Cookie、临时资源和运行状态，不包含主应用
  业务权威。installed pending 版本只在冷启动激活并提交或回滚；已确认的 current 与 development 项目启动时
  只建立元数据快照，首次能力调用或传输时在唯一 VM 内单飞加载。development 构建变化先激活候选 generation，
  成功后才替换并回收旧 generation。
- 已安装来源的安装、启停、隔离、冷启动提交、计划卸载与立即卸载统一经过 Runtime 内部 catalog owner；它用
  dirty journal 和原子紧凑索引发布同一变更流。正常冷启动读取索引，只有旧数据、索引损坏或中断事务才有界
  重扫不可变版本树；索引元数据不能替代首次执行前的完整项目复核。
- Runtime 来源 HTTP 客户端默认继承系统代理，也可接收应用传入的瞬时上游 HTTP、HTTPS 或 SOCKS5 代理，
  覆盖 `ctx.http.fetch` 与 Runtime 代取的来源资源；不得增加 Flutter 回环转发服务器。关闭自定义覆盖后，新请求
  恢复系统代理，系统未配置代理时才直连。两类来源请求在未显式提供 `User-Agent` 时统一使用 Runtime 固定的
  reduced Windows 桌面 Chrome UA；数据源显式值优先。
- Windows Node Runtime 生产启动默认携带 `--use-env-proxy`，只传入 `HTTP_PROXY`、`HTTPS_PROXY`、
  `NO_PROXY`，缺失项由 Windows 手动代理补齐并始终排除 loopback。来源 HTTP 的显式 dispatcher 优先于系统
  代理；Android 由平台代理读取能力把当前网络代理应用到来源 HTTP。
- 视频和音频代理只控制 MediaKit 播放器到 Runtime 回环资源 URL 的本地一跳，并且只接受 HTTP 代理。
  Windows 可显式启用“强制代理本地 Runtime”：宿主临时从进程 `no_proxy` 删除 loopback 规则，同时更新 Win32
  环境和 Windows CRT，关闭后恢复原值；该开关不改变 Runtime 到外部媒体源的请求路由。
- 视频广告过滤偏好由主应用设置持久化，播放会话通过 typed resource resolve 传入；Node/Bun 对 HLS 描述
  保留有效来源策略或补充通用策略，显式关闭会清除该会话的过滤策略。仅过滤结构和 TS 时钟都支持删除的
  点播插片；不支持的资源、复杂状态及证据不足的区间保留，不在解码器或 Flutter 中另建媒体代理。
- Runtime 控制信息由 Runtime 内部管理；控制帧有界，大资源走 HTTP 数据面。页面请求世代失效时，Facade
  必须把调用方取消传到 desktop wire 或 Android embedded `AbortSignal`，使排队、来源 HTTP 与 WebView 等待
  尽快释放；只丢弃 Flutter 旧结果不算取消。
- macOS arm64 从 App bundle 启动固定 Node/npm，用父进程看门狗绑定子进程生命周期；已安装数据源的导入、启停、发现、搜索、详情、目录、内容、传输、缓存以及工作区开发目录构建属于 desktop 共同能力。
- 书架小说的阅读、下载和预存共享同章在途请求。读者加入可提升优先级，最后一个订阅者离开才取消底层请求。
  调度信息由 Facade 传给 JS Runtime，不进入插件业务参数或原生来源 ABI。
- `ctx.webview` 每个数据源只有一个页面调度队列。多步页面操作使用 `withPage` 独占整个回调，禁止回调重入和跨回调复用句柄。
  兼容入口 `open` 和会导航的 `sessionV1` 共用同源调度。显隐有独立控制通道，关闭会撤销在途和排队任务。
  截止时间包含排队和执行。后台任务不能抢占可见页面。`ctx.browser.session.fetch` 复用宿主会话，不导航或切换显隐。
- `ctx.dialog.openWebView` 在 Android 上由独立验证进程显示临时页面。宿主仅允许前台表单发起，
  只接收本次回环地址的一次性同源回传。结束或取消后回收验证窗口。普通网页、网站账号和阅读进程不共享验证资料。
- 当前来源的表单账号可在登录后声明前台检查间隔。应用管理调度和取消，Runtime 只传递当前调用的信号。
  进入后台、切换来源或销毁账号状态时停止调用。用户授权、跨账号范围、余额对账及未决请求恢复由来源管理。
- 匿名公开内容可显式选择 `withPage({network:'source'}, fn)`。仅 Android 配置来源 HTTP 代理时使用私有阅读进程，
  不复用主进程登录资料，不更改其他 WebView 路由。未配置代理或在桌面运行时沿用普通隐藏页网络。
  宿主拥有端点，插件不能传入端点。网络变更撤销旧任务。此模式不提供显隐、输入或 CDP。
- `click/inputText/key` 默认只操作可见的目标 WebView。Windows 和 Android 可通过 `withPage({input:'headless'}, fn)`
  显式申请本次隐藏页面的浏览器输入。宿主确认后才运行回调，用户接管即失效。Android 只在回调期间挂载私有虚拟显示。
  输入由目标浏览器或原生控件派发，不使用 DOM 脚本模拟或系统全局输入。
- `ctx.webview` 提供 Windows WebView2 专用的原始 `page.cdp(method, params)` 通道，Android 返回
  `unsupported`。

## 标准插件项目、artifact 与安装

- Node 数据源执行可信 ESM，各后端精确 Node 版本见 Runtime 版本矩阵。简单来源可直接开发 `.mgplugin.js`，
  首行 `/* @mgread-source-v1` 声明 JSON 元数据，文件末尾可选 `@mgread-source-icon` 图标注释。
  同一文件可直接导入和分享，Runtime 在读取时计算代码及图标摘要。完整项目用 `package.json.mgread` 和包版本声明元数据。
- 仓库不维护空白官方模板；新数据源默认参考 `plugins/sources/aisishuwu/`，漫画、WebView、音频或视频
  按能力参考现有同类真实数据源。公共契约仍以 Runtime 类型和直接测试为准，不以某个来源副本为权威。
- Node 数据源执行代码必须是一个自包含的兼容全部固定后端版本的 ESM JS 文件。`single-file` 发布 `.mgplugin.js`；
  `archive` 发布 `.mgplugin` 压缩容器，内部同样只有单个 JS 入口及元数据、图标，不是 npm 安装包。
- 工程打出的 `.mgplugin.js` 使用 `/* @mgread-plugin-v2` 文件头，注释内为可读的 UTF-8 JSON。正文是一个 ESM，图标可选，
  Base64 图标字节放在末尾的 `@mgread-plugin-icon` 注释。Runtime 按文件头识别格式，继续读取已有 v1，
  校验代码和图标的大小、SHA-256，并在安装时生成内部执行入口。发布格式版本独立于插件更新版本和 Source API 版本。
- 独立原生来源参考 `plugins/sources/aisishuwu-native/`；`.mgplugin` 归档的 `manifest.json` 使用
  `format=mgread-native`、`engine=native` 和 ABI/目标/SHA-256 元数据，承载预编译 DLL/SO。该格式与 Node
  archive 独立识别，不含 JS 外壳、源码或设备端编译，不能把 Node 验证记录当作原生引擎证据。
- npm 只用于开发和构建；构建必须将所有使用的第三方包内联到单个 JS，仅 Node.js 内置模块可外置。
  不发布源码、lock、本地依赖目录或 `node_modules`，也不支持发布后恢复、下载或安装外部 npm 依赖。
- 不增加依赖引用扫描、动态导入检查或自定义模块拦截器；由构建配置落实打包要求，模块执行交给 Node。
  开发加载也使用单文件构建结果，不链接项目的 `node_modules`。
- artifact 必须确定性、有界，并携带可复核的 descriptor、大小和 SHA-256；传输和安装两端都复核。
- 导入、安装、导出和局域网同步共用自包含 artifact 契约；安装写入不可变版本并原子切换，失败保留当前版本。
  安装不执行构建或任意脚本；删除和占用统计不再维护 npm 缓存、依赖图或共享依赖对象。
- Node 批量导入在各平台共用同一协调器并串行执行完整事务；Core 在修改安装状态前复核整批 artifact 的
  声明、大小、CRC 和包内身份。宿主一次发布完整批次目录，冷启动只消费已发布目录，不消费未完成的暂存。
- 自动发布的 Node 数据源合集使用独立的 `.mgplugins` ZIP 容器，不占用单来源 `.mgplugin` 格式。根目录
  `manifest.json` 的 `format=mgread-source-collection`、`schemaVersion=2`（仍兼容读取 1），`plugins` 数组逐项声明
  `id/name/version/format/path/bytes/sha256/contentKinds/r18`；每项仍是原始自包含的单来源 artifact。App 在安装前校验清单、
  条目、大小和 SHA-256，让用户选择新增及覆盖项，再交给 Runtime 批量安装。合集暂不包含原生来源。
  `plugins/sources` 根目录的直接开发 `.mgplugin.js` 使用文件头元数据加入清单，并按原始字节发布。
- 在线 Node 插件仓库直接托管在 GitHub Release。发布流程上传各自独立的 `.mgplugin.js` 和
  `catalog-v2.json`（`schemaVersion=2`），同时生成 `catalog.json`（`schemaVersion=1`，不含新增分类字段）。
  清单版本描述清单结构，v2 插件仍要求支持 v2 artifact 的 Runtime。清单固定声明版本、下载 URL、大小、CRC32
  与 SHA-256，以及 `contentKinds/r18`。在线列表默认隐藏 R18 和旧清单未分级项，用户每次明确开启后才显示；
  类型筛选和全选仅作用于可见项。App 只下载用户选择的插件，校验后沿用合集计划、覆盖确认和 Runtime 批量安装流程；
  `source-catalog` Release 是当前仓库目录。
- 在线数据源自动更新仅处理已安装 Node 来源的更高版本。检查更新时按 ID 跳过本机开发项目和当前或待生效的
  `-devsync.` 开发同步副本，开发项目未加载或构建失败时也不覆盖。主页面空闲时静默下载，校验成功的项目合为一批。
  Facade 在发布前再次确认空闲，仍空闲时自动安装并刷新目录，否则暂存到下次 App 启动，本次 Core 重启不消费暂存包。
  两种路径均复核 current/pending 与卸载标记，不降级、不恢复已卸载来源，激活失败保留旧版。
  手动检查和在线安装保留确认流程，分别展示实际下载进度、整批安装状态和逐项结果。
- 插件缓存使用来源声明的展示投影策略；stale 可离线读取，刷新异步单飞，缓存失败按 miss 处理。

## 插件内容 API

- Node/Bun/Javet 共用 10 MiB 通用内容响应预算（发现、搜索、详情等）；小说正文允许 10 MiB UTF-8 字节，
  小说 JSON 独立容纳最坏六倍转义及 1 MiB 元数据，控制帧另留 64 KiB RPC 信封空间。
  Flutter Facade 与 Runtime 的握手限制必须一致。目录和漫画清单各允许 10 MiB JSON；搜索每页和发现单集合各允许 1000 项。
  Windows/Android 浏览器会话响应允许 10 MiB UTF-8；独立原生 SDK 小说正文同为 10 MiB UTF-8。
  大小预算不取代组件数量、目录章数、漫画页数和字段长度校验；媒体与图片主体仍走资源数据面。
  容量的唯一配置是 `tools/content_limits.json`；`tools/generate_content_limits.mjs` 生成 Dart、TS/JS、Rust 和 Kotlin 常量，
  Runtime 构建和 Flutter 检查必须执行 `--check` 防止副本漂移。完整目录和漫画清单另允许 100000 项；
  标题 4096 字符、身份和游标 65536 字符、资源 token 262144 字符；生成、路由、解码、字段校验与 HTTP listener 必须同时支持。
  漫画单图/封面 50 MiB，下载、阅读、持久化、本地封面与同步入口使用同一预算；HLS 清单 10 MiB。
  来源私有缓存单条 64 MiB、总量 1 GiB，满时淘汰旧缓存。
  本地导入允许 2 GiB 文件、16 GiB 展开量和 200000 条目，EPUB 支持 ZIP64；单篇 XHTML 128 MiB、资源 100 MiB。
  插件 artifact 单文件 256 MiB、批次 2 GiB；正文单次尝试 90 秒、内容调用 300 秒、阅读器等待 330 秒，外层不得提前截断内层。

- 统一称“数据源”；只有项目、artifact、安装、启停和 Runtime 生命周期使用“数据源插件”。
- 调用链为 `discover/search -> contentId -> getDetail/getChapters -> chapterId -> getContent`。ID、cursor 和
  target 是插件内稳定不透明值，URL、标题、数组位置和页码不得作主键。
- BT 视频目录可用单一分组 `mgread.btih.v1`，每项代表一条候选磁链，ID 为 `btih:` 加 40 位小写十六进制哈希。
  详情页按资源名列出，不自动打开第一条。用户确认后宿主才从哈希构建磁链、解析目录、选择文件并启动本地播放器。
  该分组不调用普通视频 `getContent`，旧宿主应得到明确的媒体解析错误。来源不接触节点、视频分片或播放地址。
- 固定键必须存在；未知可空标量显式为 `null`，`0` 不等于未知，集合始终是数组。Runtime 不修补无效响应。
- 数据源只可通过 `ctx.errors.raise` 抛出白名单稳定错误码；Runtime 负责统一处理其他异常。外部媒体解析失败
  使用 `source_media_resolution_failed`；来源明确返回访问异常页时使用 `source_access_blocked`，并可传入有界的
  `message + annotation`，由 Runtime 原样组合为 App 可见的原文和注释。数据源不得通过此错误接口绕过站点限制。
- Node 数据源的 `package.json.mgread.sourceUrl` 和原生数据源 `manifest.json.sourceUrl` 用于展示来源主页。
  缺省时局域网传输、导入、索引、执行与 Facade 解码均须兼容，UI 显示“缺少”并禁用打开网址，不影响内容能力；
  仓库维护的新来源仍应提供主页。Runtime 只接收绝对 HTTP(S) URL，移除非根路径末尾斜线并规范化主机及默认端口；拒绝凭据、查询、
  片段和本机主机名。Flutter 展示完整 URL 并在用户点击时交给系统浏览器打开；来源不得使用内容 URL 或资源 CDN 冒充主页。
- 数据源元数据 `sourceState=available|disabled|invalid`（缺省 `available`）与可选 `sourceStateReason` 声明维护状态，独立于安装启停。
  `disabled/invalid` 禁止发现、搜索及搜索建议，并从发现和搜索来源列表排除；状态随 artifact 和安装索引保存，
  更新为 `available` 后恢复。标记不会删除主应用的详情、目录、正文或受控文件缓存，已缓存内容仍可查看。
- 发现 `filters` 表达来源拥有的筛选状态：最多 8 组、每组最多 64 个选项，选中 ID 必须属于该组；组合条件与
  重置使用来源提供的不透明 target。TV 将首组作为二级分类，其余组放入确认式筛选面板，不展开组合条件的笛卡尔积预加载。
- 数据源只返回允许的语义组件、布局和图标名。`contentKind` 表达小说、漫画、音频、视频等媒介能力；
  `coverOrientation=portrait|square|landscape` 独立表达真实封面的竖版、方形或横版构图，二者不得互相推断。Flutter 宿主按封面构图
  选择通用组件，并拥有主题、尺寸、断点、可访问性、导航和交互实现；横向组件不等同于视频播放器入口，
  不附加播放图标或视频标识。旧 Plugin API v1 输出缺少该键时只在 Runtime 边界执行兼容归一化，新来源必须声明。
- 账号资料以 `profileCard` 的真实名称、可选简介/头像和有界详情项表达，由宿主统一渲染；来源不得填造缺失的个人资料。
- 热门词必须来自来源；默认进入搜索页不触发搜索，只有用户提交或点击建议才执行。
- 发现 `formDialog` 由宿主收集临时输入，`SourceDialogInvocation` 以独立的 `dialog` 请求调用当前源
  `discover`，不复用搜索、翻页、历史或诊断。仅显式请求或提交可调用 `ctx.dialog.openWebView`，
  使用独立可见窗口和单次回调返回来源页面主动提交的 JSON。取消、超时或完成后回收窗口及回调。
  涉及会话的 HTTP 请求须使用 `sensitive: true` 关闭请求参数与响应预览。账号凭据不得进入媒体代理描述。
- `account: { version: 1, mode: "form" }` 使用来源管理的会话，不能声明网页读取权限。`account.getState`
  返回当前身份和一个表单入口，发现和个人页共用同一处理逻辑。状态和账号页面不能自动弹窗，登录成功后才能打开
  `account.getPage`。表单完成后刷新当前源、个人页与分组目录，登录前后的章节权限不得混用。
- 成功更换或退出当前身份的表单用 `accountChanged: true` 通知宿主停止同源旧音频。自管会话的来源
  仅接收用户主动提交的表单，不能读取浏览器凭据。单个无附加动作的密码字段可协商 `ctx.dialog.maxPasswordLength`。
- 按时计量音频由可选 `audioUsage` 导出协商。只有交互播放器在 `getContent` 传入 `playbackSession` 后，
  来源才能在会话级音频旁返回 `audioUsage` 确认信息。Flutter 在交付音频给后端前确认，使用单调时钟、
  实际播放状态和倍速累计毫秒。预取、暂停、缓冲和跳转距离不计时。专用 `SourceAudioUsageInvocation`
  经隔离控制参数传入 `open/sample/settle/close`，不进入导航、表单或诊断。插件按账号和会话串行对账，
  结果不明时不得重复上报。余额不足或校验失败时播放器暂停。旧宿主、下载及自检不申请计量会话。
- 发现输入组件 `searchInput` 声明 `label/placeholder/submitLabel`，只在用户提交时调用当前来源搜索；
  宿主就地展示结果并复用详情/阅读入口。链接解析属于来源，不添加站点专用的全局导航操作。
- 搜索页默认可在 Flutter 应用层并行调用全部启用来源，并按规范化标题与兼容作者聚合；每个聚合条目必须保留来源
  ID、内容 ID 和封面身份，详情、目录、阅读和书架操作始终回到被选中的单一来源。Runtime 与来源插件仍只处理单来源搜索。
- 默认目录完整、有序且 ID 唯一。视频源可显式声明 `deferredGroups = true`：Runtime 协商后允许非默认分组
  返回 `deferred: true` 与空 `episodes`；`getChapters({id, groupId})` 一次返回目标分组完整目录，不做组内分页。
  未声明的旧源请求和校验保持原样；扁平 `items` 只对应本次已加载分组，未加载分组不得当作删除或完整空目录。
  小说正文使用 `text`；漫画 `pages`、封面及音视频只登记由数据源校验过的
  `kind + url + headers` Runtime proxy 请求。loopback URL 以明文可逆 Base64URL JSON 自包含该请求，不依赖
  进程内 token 映射；此编码不提供加密或认证。普通资源由 Runtime 持有上游 HTTP 请求、取消和正文流；
  音视频主体不进入插件返回值或控制面。若上游图片响应头与有效字节签名不符，
  来源可显式登记 `sniff-image-content-type-v1`，Runtime 必须复用同一次响应的首块流式纠正 MIME，不得重新请求或
  整体缓冲图片。
- 来源可为 HLS proxy 描述提供可选 `hlsAdFilter` 声明式差异分析策略。Runtime 学习主分片族，通过差异投影直方图、闭合异类区间和有界 TS 时间戳复核后才过滤；普通切换、加密/复杂状态或证据不足的清单保留。策略只继承到子清单；媒体主体仍不进入来源或控制面，通用代理不包含站点黑名单。
- 封面或漫画页图需要来源专用解码、重排或拼接时，来源登记携带 `handler + params` 的图片代理描述。
  Flutter 仍只请求 Runtime loopback URL；Runtime 在当前来源租约和取消范围内调用可选 `getResource`，由来源
  再次校验描述、获取单张图片、完成有界处理并返回图片字节和 MIME。代理参数可逆，不能放入会话秘密；
  音视频不走该回调。
- fixture 只保留选择器、分页、null/0/空集合和错误分支需要的最小结构。
- 开发期由纯 Node.js `mg_read_source_testkit` 直接检查插件公开契约和 live 链路；正式 Windows App 内置自检
  经生产 `SourceContentGateway -> Runtime Facade -> Runtime -> 已启用插件` 验证发现、搜索、详情、完整目录、
  首/中/末内容和资源代理。App 页面与正式可执行文件 CLI 复用同一引擎；两层证据不得互相替代。
- 受保护来源的页面状态和响应内容由数据源根据实际业务自行判断和处理。

## 阅读器

- 小说/漫画阅读器、音频播放器和视频播放器互相独立，不共享媒体模型、Controller 或 UI。
- 本地纯文字 EPUB 通过既有小说契约进入 `TextReaderView`，纯图片 EPUB 通过既有漫画契约进入
  `ComicReaderView`；复用各自的正文交互、工具栏、目录、设置、进度与书签，不新增独立 EPUB 阅读 UI。
  图文混排暂不支持；漫画进度必须使用图片 ID 与图片内比例，不能伪装为文本段落和字符偏移。
- package 只拥有会话、交互和生命周期；宿主拥有数据、路由和授权资源。package 不接触账号、支付、DRM、
  主应用数据库或下载权威。
- 音频后台会话由主应用根层持有：返回时按持久化偏好询问、继续或停止，继续后以应用内播放条恢复，Android
  同时使用系统媒体通知；打开视频前必须先暂停并移除现有后台音频。不得为此申请系统悬浮窗权限。
- 音频 package 以 `AudioPlayerEngine` 持有播放会话，以 `AudioPlayerView.controlled` 连接宿主 Controller；
  主应用的 `SourceAudioPlaybackService` 独立于页面持有 Engine、Runtime 数据源、进度 Store 与 Android Handler。
  页面销毁、最小化和重建不得创建、关闭或替换播放器。
- 文本锚点为 `chapterId + paragraphId + characterOffset`，漫画为
  `chapterId + imageId + imageFraction`；视频分组使用中性的 `groupId + episodeId`。
- 漫画入架预取和书架启动以有效章节清单为打开条件，阅读页逐张加载网络图片，并优先请求续读位置的图片。
- 同一内容库的漫画进度按书排队写入，书架预热和阅读会话在读取续读位置前等候在途写入。
- 视频目录只保留安全的分组与选集元数据；签名或会话型播放资源由 `VideoEpisodeDataSource` 仅为当前选中集
  按需解析。宿主展示状态重建必须复用同一 DataSource 与进度 Store，不得触发整场播放器 reload。
- Observer 只请求宿主动作；未注册 capability 隐藏。异步域必须有世代/取消，资源成对释放。

## UI、状态与组件

- 日间与夜间主题分别由应用设置持有；夜间主题通过接近黑色的语义配色提供多种方案。
- 页面只组合布局和状态。复用顺序为 feature 内组件 → `shared/`；只有跨两个以上 feature 的无业务模式
  进入 shared。
- 全局视觉通过 `AppTheme`、`AppThemeTokens`、`TextTheme`、`AppSpacing`、`AppRadii` 和既有组件扩展，
  页面不建立平行 token 系统。
- 动效统一使用 `AppMotion`；无动画偏好与系统减少动态效果合并到 `MediaQuery`，独立阅读器/播放器只消费
  该公开策略，不反向依赖宿主。
- 组件接收不可变数据和显式回调。异步刷新保留稳定可见数据，过期或 dispose 后结果不得覆盖当前状态。
- 封面统一由 `AppCoverImage` / `AppCoverFeedback` 区分取图、解码等待、成功、缺图和失败；缺图不持续加载，
  无动画模式保留静态等待反馈。封面不能阻塞父页面或绕过既有请求缓存，失败与重试仍由调用方负责。
- 发现页的空文档和空列表必须显示明确状态；空结果不能伪装为加载，筛选、返回和分页入口保持可用。
- 来源字段缺失时显示 `--` 或隐藏，不伪造数据、热门词或能力。

### 清爽界面与存量修复

新增页面、调整交互或修复显示问题时，沿本次改动的入口检查相关子页、菜单、状态提示和弹层。
遇到旧样式时直接修复能确认的问题。若多个页面的问题来自同一控件，优先修复该控件并抽查代表性调用方。
保持业务语义、操作顺序和用户偏好，避免借机改动无关功能。

- **文字。** 宿主优先继承 `TextTheme`。正文和说明用 `body*`，操作用 `labelLarge`，条目与分区标题
  分别用 `titleMedium` 和 `titleLarge`。已有样式只需换色时保留字重。确需强调时复用
  `AppTypography.regular / medium / heading`，对应当前 MiSans VF 的 330、380、450。
  避免给整行、整屏或多个相邻层级统一套粗体。这些数值仅适用于该字族，独立包沿用自己的主题。
- **层次。** 先用留白、对齐和字号区分主次。表面、细分隔线、描边或阴影通常选一种即可，避免卡片套卡片。
  用主题次要文字色区分说明，保证日夜和封面背景上的清晰度。强调色集中在主操作和当前状态，
  选中、错误、禁用与遥控焦点还要能从图标、文案或轮廓中辨认。
- **操作。** 常用动作直接可达，低频项按用途分组进入二级面板。图标含义明确时可省略重复文字，
  同时保留语义标签和必要的提示。紧凑布局优先收起装饰、减少重复说明，保留触控区域和组间留白。
  小屏、横屏和大字号下优先让主操作完整可见，内容过长时允许滚动，避免固定高度裁字。
- **验证。** 先用真实字体在目标设备常规尺寸、默认字号下查看完整页面，手机可用 390 × 844 逻辑像素。
  从入口实际走到完成或取消，再返回核对状态。检查长按、侧滑、更多菜单、二级弹层等隐藏入口，
  留意键盘和浮条是否遮住操作。日夜主题、窄屏或放大字号按风险补测，不能替代常规尺寸验收。
  涉及 TV 时检查遥控焦点和按键可达性。对照截图确认原因后再更新
  受影响的视觉基线。保留系统加粗、字号缩放和阅读正文、歌词、字幕的自定义设置。

### 动画与过渡治理

- `shared/presentation/motion/app_motion.dart` 是宿主唯一动效 token 入口；业务超时、长按、网络等待与
  播放进度不属于动效，不为视觉效果推迟业务完成。
- 点击反馈 120ms，选中反馈 140ms，局部内容 220ms；顶层导航 180/140ms，二级页面和底部面板 260/200ms，
  主题变化 240ms。只支持单时长的框架对话框沿用 260ms。入场用 `navigationCurve`，离场用
  `navigationReverseCurve`，往返用 `standardCurve`。
  专用动效保留命名 token；iOS 常规二级页面保留原生交互式返回。
- 二级页面经 `AppPageTransitionsBuilder`；弹窗、底部面板与菜单显式传入 `AppMotion.overlayStyle(context)`。
  局部内容通过 `AppContentTransition` 与稳定 key 淡入，位移不超过 12px；同一内容刷新不重复入场，
  不给滚动列表逐行添加入场或长期控制器。
- 无动画入口为“我的 → 主题与外观 → 显示模式”；`AppSettingKeys.noAnimations` 默认关闭、持久化并即时生效。
  `AppMotionScope` 合并应用与系统偏好，应用不能覆盖系统减少动态效果。隐式过渡和程序滚动解析
  `effectiveDuration`；自有控制器在策略变化时同步落到目标值，Hero 随策略关闭。
- 不以整树 `TickerMode(false)` 实现无动画，避免动画冻结和状态丢失。播放、下载、加载与真实进度继续工作。
  package 只读取 `MediaQuery.disableAnimations`，弹层解析 `AnimationStyle.noAnimation`，不导入宿主类型。
- 宿主与阅读/播放 package 可复用 `mg_read_motion` 的加载、刷新、开关、复选、滑杆、下拉、提示条与悬停/滚动组件。
  未知进度使用静态等待反馈；真实进度即时更新，纵向翻页使用 `jumpTo`，标签页禁用滑动并即时切换。
  无动画不保留墨水、筛选标签、滚动条渐隐或松手惯性；通过行为回归验证，不限制具体控件或实现写法。
- Material/Scaffold/卡片/对话框表面、列表项及输入框同样经过共享适配，避免主题内置颜色/文字插值和光标闪烁；静态输入保留
  同一 EditableText、控制器、选择与焦点。无动画底部面板关闭拖动，内置悬停提示不启动淡入淡出。
- 退出内容不可点击、不可取焦点或产生重复语义播报；快速往返不残留遮罩。控制器、曲线、Timer 和监听
  成对释放；装饰循环同时遵守动效策略、TickerMode、路由可见性和前后台生命周期。
- 验证入口为 `test/app/app_no_animation_regression_test.dart`、`app_motion_policy_test.dart`、`app_top_level_navigation_test.dart`
  及设置、阅读器和播放器的直接 widget/golden 测试；不把 Flutter 测试当作设备帧率与物理遥控器验收。

## 诊断

- App 默认仅在内存保留近期警告与错误（最多 200 条 / 256 KiB），不写日志文件或镜像控制台。详细记录仅显式开启，跨页面持续，手动关闭或 15 分钟后恢复；文件保存独立选择，关闭立即停止接收新记录，已接收写入完成后返回。历史文件冷存储，只在用户选择后有界读取。
- 诊断字段和显式捕获字节按契约保存；错误终态可额外保存技术上下文。
- 一个用户操作或长任务只有一个 owner span 和一个终态；高频事件只做有界聚合。
- 日志、viewer、observer、磁盘或缓冲失败不得改变业务结果；生产代码不得自建日志通道。

## 前台局域网同步

- 支持 Windows、macOS 与 Android 前台、点对点、可信私有局域网；不提供后台或云端同步。首次用十分钟有效的配对二维码和双方
  六位码授权；双方完成本地保存与提交确认后才显示成功。稳定设备 ID 与策略进入 AppPersistence，二维码承载的
  预共享密钥在提交后作为逐设备长期密钥，进入独立的 AppPersistence 本地记录。Windows、macOS 与 Android
  均不为同步设备身份或配对密钥接入系统钥匙串、凭据存储、额外静态加密或签名 entitlement；这些值属于普通应用
  数据，但仍禁止进入日志、诊断、导出和设备间同步。更换到本地记录后不读取旧平台安全存储，历史配对需重新建立。
- 已配对会话使用 HTTP 业务接口和逐设备密钥 HMAC 请求认证；局域网传输不启用 TLS，所有局域网 HTTP 客户端必须强制
  `DIRECT`，不得继承应用的系统或自定义上游代理。广播只包含设备 ID、标签和本次端口，IP 取收到的数据包且不得持久化。应用首个请求与
  Runtime 就绪后启动前台宿主，两端在线时由稳定设备 ID 选出唯一自动发起方；广播只更新在线状态，上线边沿
  发起同步。桌面端/Android 组合固定由桌面端自动发起；桌面端每五分钟、Android 每十五分钟做一次
  持续在线校准且失败指数退避。任意一端可手动发起双向同步、仅拉取或仅推送，
  单次操作仍受双方持久方向与内容范围策略约束。Android 主动操作 Windows/macOS 时先发送逐设备密钥签名的 UDP
  唤醒，再由桌面端反向建立认证 HTTP 会话；反向会话交换拉取/推送方向，按钮语义始终以发起端为准。
- Android 设备标签静默读取系统公开的厂商与型号，不申请运行时权限；发现广播中的新标签必须替换并持久化历史
  `localhost`/通用占位标签。连接或传输失败按服务启动、发现、唤醒、连接、认证、清单、计划、接收、发送、
  结果保存和书架刷新分阶段报告；UI 展示阶段、稳定错误码和有界技术原因，原始失败设备的 Debug 控制台保留完整
  异常与堆栈。反向连接失败须用已配对密钥签名回报阶段、错误码与有界技术原因，不能只让发起端等待超时。
- Android 原有书架/进度/插件同步及唤醒只有系统确认已连接 Wi-Fi 时才允许；无 Wi-Fi 时保持低频状态探测。
  手机辅助 TV 可使用 Wi-Fi 或有私网 IPv4 的以太网，并可复用同一宿主与发现广播；没有同步设备且辅助服务未启用时不广播。
  TV 模式首帧后即可开始广播，无需等待 Runtime 或打开接收页。Android 通过 connectedDevice 前台服务保留后台接收。
  TV 在后台仅提供辅助服务，已配对同步及其唤醒仍限前台。
- 局域网同步总开关是本机持久设置，默认开启。关闭后停掉同步发现、广播、网络轮询和重试，拒绝新同步会话和唤醒，
  暂停配对及扫码数据传输，保留配对记录。已经建立的配对会话可以完成。独立辅助服务需要发现时使用专用广播。
  Windows/macOS 可使用 Wi-Fi 或带私有 IPv4 的有线局域网；macOS 还必须获得系统本地网络权限。桌面端在线广播间隔三秒，Android 六秒；Android
  开发书源变化合并四十五秒后再单向强制推送，桌面端开发变化可立即推动。显式拉取同样只允许发送端到接收端，
  已有书架、阅读进度或插件均由发送端覆盖；对端会话内部失败必须在关闭加密连接前回报
  原始阶段、稳定错误码和有界原因，HTTP 断连不得覆盖正在执行的真实阶段。
- 每台设备独立控制自动同步、方向以及插件/书架范围；解除配对同时删除本机 metadata 与共享密钥。未配对的
  临时传输仍要求发送端保持页面并逐次核对确认码。
- App 包传输与书架/进度/插件数据同步是两个独立入口和独立任务，只能由接收端用户确认后拉取；在线已配对设备
  公布目标平台、版本名和构建号，较新版本显示升级提示，同版本或较旧版本只能经显式“强制安装”触发。正常情况
  仅允许同平台传输；Windows Debug 可额外公布项目固定输出
  `build/app/outputs/flutter-apk/app-release.apk`，其版本必须读取对应 Android 构建 metadata，不能伪装成当前版本。
- Android 更新清单保留 ARM64 和通用包，增加可选 ARMv7 包。按当前进程 ABI 选择，缺少匹配项时使用通用包。
  局域网单架构 APK 只发给声明匹配 ABI 的接收方，通用包可发给旧端。强制安装仅跳过版本比较，安装前仍核对实际 APK 架构。
- App 包沿局域网直连 HTTP 传输并校验大小与 SHA-256。Android 交给系统安装器继续做用户确认、来源授权和签名
  校验；Windows 由独立更新进程在主进程退出后替换已声明的应用文件，禁止删除用户文件或 manifest 外的未知文件。
- 远程书籍同步只包含书架身份/展示元信息、阅读进度和插件；书架任务不得包含目录、正文、封面字节、缓存、设置、书签、
  删除操作或内部路径，接收端后续使用对应数据源插件自行拉取内容。书架元信息与阅读进度是两个独立控制任务，
  每个选中的插件制品是一个独立传输任务；插件制品准备、上传和下载最多三个任务并发。Android Runtime 每次最多
  校验并激活三十二个插件，更多插件按有界子批次依次完成并汇总为一次同步结果；失败时必须取消当前未完成子批次。
  推送/拉取是单向操作，接收端已有对应数据时按发送端内容覆盖，不做双端合并。
- 本地书籍是独立选择项：备份与局域网传输原 TXT/EPUB、受控用户封面、语义进度和书签，接收端校验大小、
  SHA-256 后调用同一导入事务重新解析，不传数据库、内部路径或解析缓存。QR 接收按用户选择保留本机或使用发送端；
  已配对自动同步遇同摘要或同 documentId 冲突默认保留本机，不静默替换正文。旧版备份仍可读取。
- 手机辅助 TV 在 TV 模式下自动提供私有局域网接收；同局域网手机选择 TV 后可直接播放和遥控，不要求配对、
  确认码或逐设备授权。此入口不授予书架、插件或本地文件同步权限，也不能远端确认安装、导入或删除。
  每次连接使用临时密钥协商建立双向 AES-GCM 会话，不持久化控制信任；TV 是播放状态权威。
  手机正常本机播放后，通过播放器右上角“在电视上播放”选择接收端；候选首帧准备和实际起播后才确认交接。
  视频历史的 CAS 分支冲突不能盲目覆盖本机，私密内容不出现在此入口。
- 活动开发书源以成功激活内容的 SHA-256 指纹和本机单调修订号判新旧；相同指纹不重复传输。强制推送/拉取时，
  发送端插件可覆盖接收端的普通安装、旧开发副本或不同的开发构建；构建失败继续保留旧代。成功激活开发代时从该
  不可变 generation 准备并持久复用一个同步制品；App 冷启动时比较源码输入指纹，只重建关闭期间实际修改的项目。
- 插件清单先交换不含制品字节的 offer；只有接收端计划明确选择某个缺失或升级插件后，发送端才按插件 ID
  读取已准备制品并发送真实大小与摘要，同步链路不得重复执行开发构建。书架-only 会话不得查询或准备插件制品。
- 原生来源保留可跨平台发送的完整归档；扫码接收端声明平台，已配对同步使用设备平台。发送端只传对应平台的
  DLL/SO 与裁剪后的 manifest，并按实际传输字节重算大小和摘要；Node 来源保持原制品。
- 数据提交成功后只刷新现有书架与书源投影，不得销毁 Runtime 或首页 Provider；刷新期间及失败后保留之前可见
  的书架。传输成功但首页刷新失败是独立的部分成功终态，必须明确提示数据已提交并允许首页下拉重试。
- 协议、JSON manifest、artifact、批次和会话均须版本化且有界；配对 HTTP v4 manifest 使用独立 `bookshelf`、
  `progress` 和 `plugins` 任务字段，插件制品使用独立 HTTP PUT/GET，下载遵循
  Range、ETag 和 If-Range，正确处理 200、206、416 与版本变化。超限、截断、未知版本和顺序错误必须稳定失败，
  禁止回退旧 TCP 帧协议。

## 验证与平台证据

- 日常只检查拥有文件，并按风险运行直接相关测试；不要求收尾全仓分析或重复跑整套测试。
  全仓分析、全量测试和跨平台矩阵仅按明确的回归或发布范围执行；子项目同样按受影响边界选择验证。
- 测试覆盖可观察行为、真实故障和数据契约；不通过全仓源码字符串扫描或固定实现断言限制普通重构。
- 页面、路由和跨层真实流程只用 Android `integration_test`，通过 Finder、语义和稳定 `Key` 交互；禁止
  坐标、桌面输入、`adb input` 和系统截图替代。
- 只有用户对当前任务明确授权后才使用已连接且 ready 的允许设备；Agent 不启动、唤醒、关闭或重置设备。
- 格式/静态、自动化、真实运行、平台/真机、发布和未执行项必须分别报告，不能互相替代。
- 主程序 `--source-check` 的视频实际检查必须使用生产 Runtime 播放资源、视频代理与 MediaKit 表面；只有取得首帧、
  进入播放并观察到进度前进才通过。HTTP/HLS 前缀探测属于前置资源证据，不能替代 `playback.video`。

## 文件、文档与版本治理

- 生命周期、IO、状态所有权等不明显的约定就近说明；package 增量写最近 `AGENTS.md`，稳定的跨模块规则
  写入本文件。文件按职责和可读性拆分，不设行数硬限制，不维护历史行数基线。
- 根应用版本只在根 Flutter 生产代码、用户可见资源或发布配置变化后更新；文档、测试、工具、package、
  模板和独立数据源插件不升级根版本。
- 文档按需维护，不限制目录或文件数量；避免重复描述代码已清晰表达的实现细节。
