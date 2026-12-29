# 0.15.70 审计问题与修复明细

[返回治理报告](governance-0.15.70.md) · [逐来源清单](governance-sources-0.15.70.md)

编号对应同一根因下的一组调用点。旧行号按 `987cdc6b` 定位，新文件标“新”。文件名唯一时省略上层路径，默认后缀为 `.dart`。负责人按批次列出。优先级衡量原故障影响，风险衡量修改行为的可能性。表中“已验”表示已修复并通过所列本地检查，跨设备、在线或平台限制单列。所有权按文件交接，反向审计发现的问题沿用 C 编号。

## 数据、导入与传输

S1、S7 的集成由主负责人负责，其余 S 项由存储组负责，复核组检查失败路径和真实 SQL 恢复。

| 编号 / 优先级 | 模块与位置 | 类型、依据、根因与影响 | 处理与风险 | 验证与状态 |
| --- | --- | --- | --- | --- |
| S1 P0 | import_export/application/import_export_service:277、local_import/presentation/local_document_detail_page:302 | 写入前清理同名 .part 会删除无关文件，直接导出原件会在流失败前截断旧文件 | 两个入口改用 core/persistence/export_file:7 的同卷私有目录，写完关闭才发布，退出只删自有文件。中，依赖文件系统重命名语义 | 失败流、已有目标、旁路文件、备份往返已验 |
| S2 P1 | local_import/application/local_import_controller:137–164、local_document_detail_page:208、243 | 后发刷新被先发结果覆盖，异步初始化结束后可在销毁对象上订阅或持有输入 | 关联本次加载与控制器存活状态，统一预览、重试及输入释放，选择器在 finally 释放句柄。中 | 控制器重叠刷新、销毁、批量失败已验 |
| S3 P1 | import_export_service:389–449 | 原件与封面各维护一段长度和摘要校验，更新上限易漂移 | 统一校验路径，保留封面专有限制与旧包读取。中 | 旧版容器、破损摘要、原件和封面往返已验 |
| S4 P2 | local_import_ingress:21、91，local_import_controller:56、85–89、105、202 | 只写 token 长度表、已打开的请求列表和无消费的批次索引增加持有量 | 去掉冗余记录，保留活动输入及失败重试所需所有权。低 | 批量导入、释放和重试已验 |
| S5 P1 | lan_sync/data/lan_sync_http_artifact:180、local_document_http_artifact:84、app_transfer_transport:298 | 三套范围响应处理，异常定义使制品反向依赖 transport | 统一至新 lan_sync_http_file:12，异常放 HTTP 客户端并由原入口导出。中 | GET、HEAD、If-Range、416 及静态依赖图已验 |
| S6 P1 | lan_sync_http_artifact:241、local_document_http_artifact:161、lan_sync_transport:422、paired_sync_transport:791 | 续传前缀、摘要校验和文件租约有多种实现。已消费流再次订阅可掩盖导入错误 | 新 lan_sync_http_file:85、205 管理限长、重试、落盘偏移和单消费租约。保留两种摘要、认证和超时差异。高 | 短读、错误 ETag、进度、取消、重复释放、消费后抛错和双端回环已验，真机未验 |
| S7 P1 | core/settings/src/app_settings_transaction_queue:35 | 单键重置用短路或，原值移除成功时跳过解码视图，当前值和重启后值分离 | 单键与分组共用 reset，区分 null 与键不存在，统一发布。低 | 两条新增回归用例先失败再通过、事务与重启已验 |
| S8 P2 | content_library/src/local_document_models:23、content_library_local_journal:11、content_library_local_tasks:42 | 日志、队列与界面分别维护终态集合，有漂移风险 | 快照转调 LocalImportStatus.isTerminalCode，未知值保留待处理语义。低 | 持久化任务、终态及未知值已验 |
| S9 P2 | content_library/src/content_library_catalog:48、152–185 | 两个入口重复准备参数和诊断，单次同步两次校验小说目录 | 共用写入与校验，去掉私有中转及重复扫描，保留诊断语义。中 | 目录读写、替换、阅读会话已验 |
| S10 P1 | core/persistence/src/local_document_metadata:35、import_export_service:135、import_export_page:394 | SQL 默认截取前 1000 条，导致后续原件不能参与本地冲突判断或备份选择 | 分离本地完整查询和协议上限，超出旧包能力提示分批，防止静默截断。中 | 1001 条真实 SQL、末项冲突、超限拒绝已验 |
| S11 P2 | lan_sync/data/mg_read_lan_sync_gateway:401、content_library_local_sessions:131、core/content_library/src/models:182–205 | 每项反复检索全量原件和别名，列表大时读库成本倍增 | 一次建立主 ID、别名及摘要索引，保留首个匹配顺序，按活动文档点查。中 | 查询次数、别名、原件和封面读取已验 |
| S12 P2 | core/local_documents/epub_local_document_parser:136、176、404 | 无消费的 ZIP 模式、属性转发及重复字体节点扫描 | 删除私有字段与转发，共用单次扫描，保留脚本降级、字体提示和加密内容拒绝。低 | EPUB 解析与兼容样例已验 |

## 播放、阅读与缓存

M 项由播放组负责，反向审计与主负责人交叉检查。C1 由主负责人修复，C2 由存储组修复，C3、C7 由导入复核组修复，C4–C6 由反向审计组修复。

| 编号 / 优先级 | 模块与位置 | 类型、依据、根因与影响 | 处理与风险 | 验证与状态 |
| --- | --- | --- | --- | --- |
| M1 P1 | media/application/transient_source_audio_playback_state_store:41、transient_source_video_playback_state_store:67 | 较慢的首次读取覆盖已保存进度，视频另有无效条件和重复代次 | 只在读期间未产生更新时接收旧快照，精简分支。中 | 延迟读取、先存后读、切换内容及真实音频续播已验 |
| M2 P2 | reader/data/content_library_source_comic_reader:66、258–299 | 同一目录维护快照、加载标志和递归同步路径，失败重试难跟踪 | 用一个共享 Future 表达空目录和会话，失败或显式刷新再打开，删除 _CatalogSnapshot 与冗余检查。中 | 多调用者、空目录、失败重试、释放后访问已验 |
| M3 P2 | reader/data/comic_image_transport:129 | 已是 Uint8List 的整张图片再次复制，增大瞬时分配 | 返回已拥有的缓冲区。低 | 图片读取和错误处理已验，未测堆峰值 |
| M4 P1 | media/application/source_video_data_source:81–112 | 组数据在集数上限检查前写入缓存，超限响应会污染后续请求 | 保留组 ID 检查，校验集数后再发布，去掉重复过滤。中 | 错组、重试及跨内容请求已验 |
| M5 P1 | source_audio_playlist_data_source:64、source_video_data_source:183–218 | 两套详情与目录缓存分别处理预置值、并发与失败，可能复用另一内容数据 | 新 source_media_metadata:10 按内容绑定元数据，失败清除对应 Future，播放器保留各自异常语义。中 | 初始内容不匹配、重复请求及失败后恢复已验 |
| C1 P1 | source_audio_playlist_data_source:53 | 等待元数据期间取消仍会进入后续加载 | 异步返回后核对取消代次。低 | 受控延迟红测与修复后回归已验 |
| C2 P1 | local_import_controller:228–246 | 批次失败完成晚于 dispose，重新填入已清空的输入 | 在等待后再次检查生命周期，释放过期资源。低 | 销毁后失败注入已验 |
| C3 P1 | local_import/presentation/local_import_page:124、183、192–193 | 队头插入复用旧卡片 State，导致预览资料错位 | 卡片绑定任务键，由控制器按任务返回元数据。中 | 队头插入、点击和切换已验 |
| C4 P1 | plugins/application/plugin_cache_manager:75 | 在枚举来源完成后才取代次，较早的慢请求可能成为最新结果 | 从请求发起时确定次序。低 | 两次逆序完成已验 |
| C5 P2 | plugins/application/source_collection_import:372、489，plugin_import_error_dialog:36 | 提示硬编码 32/512 MiB，与导入时 256/2048 MiB 限额不一致 | 从生效常量生成提示，单列压缩包和清单限制，保留发布工具的独立约束。低 | 边界、拒绝信息和容量生成检查已验 |
| C6 P1 | core/diagnostics/src/persistent_diagnostics_service:168、400，diagnostics_viewer_gateway:422，diagnostics_persistence:315 | 诊断重入可重复捕获，迟到的内存附件延长资源生命周期 | 拒绝并发捕获，关闭时等待在途启动完成并清理附件。中 | 并发启动、迟到附件和诊断查看器已验 |
| C7 P1 | local_import_page:183、local_import_controller:161–164 | 冷启动恢复待确认任务后只有日志，没有驻留预览 | 按需恢复当前预览，切换时释放上一个按需加载的预览，保留各任务草稿。中 | 数据库重开、预览切换及 12 项回归已验 |

## 运行时与工程入口

R 项由运行时组负责，E 项由播放组与反向审计组分时修复，主负责人验证构建、真实管道及离线来源。路径以 packages 或根目录为基准。

| 编号 / 优先级 | 模块与位置 | 类型、依据、根因与影响 | 处理与风险 | 验证与状态 |
| --- | --- | --- | --- | --- |
| R1 P1 | mg_read_source_testkit/src/http.js:37–68 | HTTP 无正文响应仍构造带 body 的 Response，异常重定向可在回调内逃逸并终止进程 | HEAD、204、205、304 使用空正文，错误归并至请求并释放响应。低 | 本地 HTTP 服务、错误地址、测试库 40 项已验 |
| R2 P3 | mgread_plugin_runtime/AGENTS.md:145 | 手写容量说明与生成策略漂移 | 对齐容量契约，注明约束来源。低 | 27 个生成目标一致性已验 |
| R3 P0 | mg_read_native_runtime/src/dispatch.rs:76、89，catalog.rs:382–406 | 保存失败仍污染内存目录，下一次成功写入和重启会带回失败操作 | 锁内准备候选目录，持久化成功再发布，失败不发布内存目录，尽力清理本次新建的暂存或版本目录。高，涉及安装、启用和卸载原子性 | 先注入保存失败复现，再次保存和重启、真实命名管道安装卸载已验 |
| R4 P2 | mg_read_node_runtime/src/plugin-package.ts:95、253，plugin-icon-resources.ts:51、68、75 | 图标类型和文件校验两处维护，淘汰再扫描整个路径表 | 复用包校验，按已存路径清除反向映射，保留不可用时降级。低 | 图标资源、淘汰和 Runtime 验证已验 |
| R5 P2 | mg_read_node_runtime/test/development-plugin-hot-reload.test.mjs:31、130 | 计时轮询在高负载下超过 3 秒，基线 1 项失败 | 同步到真实执行阶段，保留热替换前后断言。低 | verify 从 266/267 至 268/268，已验 |
| E1 P1 | tools/run_android_integration_tests.ps1:108–113 | 目录通配混入辅助文件、专属后端和必须配对的脚本 | 分类入口，单独传入配对参数，保留所有显式目标。中 | 脚本解析、目标清单及模拟执行已验，实机未验 |
| E2 P1 | integration_test/android_native_source_test.dart、tools/run_android_integration_tests.ps1 | 原生夹具版本和进程约定过时，包刷新后路径不一致 | 以对应 Cargo 声明解析归档版本，按实际宿主识别进程。低 | 0.3.3 制品、静态分析和运行器模拟已验，Android 加载未验 |
| E3 P0 | tools/run_android_runtime_benchmark.py:56、75，run_android_integration_tests.ps1，新 verify_android_test_apk.py:24 | 跳过构建或复用路径可能误装另一包，校验后路径可被新构建覆盖 | 测试包使用独立标识，aapt2 核对实际包名，锁定或复制已验证文件再安装。中 | 真实 APK、错误后缀、生产包拒绝和 Python 回归已验，设备安装未验 |

## 分层、入口与回归

G 项由主负责人整合，独立验收组复核迁移、删除、生命周期、测试证据和 CI 输入。

| 编号 / 优先级 | 模块与位置 | 类型、依据、根因与影响 | 处理与风险 | 验证与状态 |
| --- | --- | --- | --- | --- |
| G1 P1 | lib/app/app_theme:1、app_navigation_activity:1、app_restart:1、app_startup:57、app_router:103、781，account_destination:31 | 业务页为复用基础类型反向导入装配层，账户页直接依赖路由 | 主题与导航下移 shared，资源和重启下移 core，四类目标由路由装配回调，启动适配器保留在 app。中 | 139 条反向边清零，应用启动、路由、TV、账户回归已验 |
| G2 P1 | app_startup:57 起，新 core/lifecycle/app_startup:205 | 关闭后回调仍可打开资源、等待首帧或在异步诊断预热结束后执行维护 | 关闭后阻止重新打开和新建帧等待，在异步前后检查关闭状态，CI 同时分析装配与控制器。中 | 首轮红测、反向审计新增延迟预热回归、启动和门控 14 项已验 |
| G3 P1 | app_update_service:14、platform_app_update_service:21，local_document_detail_page:199、254、local_import_page:124 | 接口反向引入实现，详情和列表互建页面 | Provider 放到实现装配侧，详情接收返回页构造器。中 | 升级、导入导航及依赖图已验 |
| G4 P2 | data_source_management_row:100、data_source_management_tv_row:22，mg_read_motion/lib/src/motion_policy:5、motion_scroll:2 | 行组件与 TV 实现、动效策略与滚动实现分别相互导入 | 两组各自作为同一 Dart 库内的 part，维持管理行和动效包统一入口，TV 行收为库内私有。低 | 来源管理、TV、动效 22 项与包分析已验 |
| G5 P1 | shared/presentation/widgets/tv_destination_action:81、tv_focus_traversal:39、tv_focus_region:67 | 导航动作、可聚焦项和遍历策略形成三个文件环 | 聚合区域遍历策略，明确传入导航标签身份。中 | 遥控移动、触屏、焦点恢复、缩放和安全区已验 |
| G6 P2 | library/presentation/widgets/library_source_manager_card:1、shared/presentation/widgets/app_destination_placeholder_page:1 | 两个占位组件失去路由，间距只供旧卡片使用 | 删除两文件和两个间距值。低，删除依据见下 | 路由、书架、插件入口和全量测试已验 |
| G7 P2 | cache_management_page:589、source_video_downloads_page:625、plugin_runtime_health_page:370、lan_sync_page:797 等 | 10 处字节显示重复维护，GB 精度及传输单位有差异 | 新 shared/presentation/byte_size:9、17 聚合两种明确格式。低 | 单位边界、GB 一位和两位、MiB、页面回归已验 |
| G8 P2 | analysis_options.yaml:8、torrent_tracker_service:54、214、torrent_video_session:124、torrent_network_settings:80 | 忽略目录中的旧探针干扰应用分析，另有 4 条真实 lint 含异步使用 context | 排除已被 Git 忽略且无跟踪文件的根 tmp、artifacts，修正构造器、分支和异步边界。低 | 根分析、显式目录机器分析和 BT 设置回归已验 |
| G9 P2 | test/features/lan_sync/data/paired_sync_*host_test.dart、paired_sync_cross_device_support.dart | 常规单测直接等待外部主机、失效示例包和未提供的预期 ID，导致 3 项失败 | 共享双向流程，增加本机双端，三个外部入口放 test_driver/lan_sync，补可安装的独立夹具。中 | 回环双向断言、夹具实际安装已验，Windows 与 Android 联测未验 |
| G10 P2 | test/app/deferred_library_reader_launcher_test、profile_settings_flow_test，app_persistence_startup_test、lan_sync_screen_awake_test、plugin_runtime_connection_test | 漫画加载时序、宽屏焦点、坏表首个异常、亮屏参数与插件数量文案五处预期滞后 | 按当前行为检查，保留文件句柄释放、焦点往返、亮屏所有权等关键断言。低 | 五项原失败在根测试通过 |
| G11 P3 | test/features 下 source_content_detail_groups_test、data_source_management_actions_test、profile_general_setting_page_golden_test | 四项用例的五个参考图与治理前实际渲染不一致 | 在同一机器重建，逐图比对治理前实际失败截图，防止吸收本次界面变动。中 | 五张 SHA-256 全部一致，像素测试通过 |
| G12 P1 | discovery/application/source_content_gateway:21、source_chapter_group_cache:1、diagnostics/presentation/widgets/runtime_debug_panel:18、library/presentation/widgets/bookshelf_removal_confirmation:1 | 跨功能共用的来源投影、分组缓存、调试控件和纯确认框归属不清，造成四对功能目录双向引用 | 网关和分组缓存与 Runtime 连接一起归 plugins/application，调试面板归 plugins/presentation，纯确认框归 shared/presentation/widgets。中，需同步全部导入 | 逐路径检查、依赖图和根测试已验 |
| G13 P3 | test/shared/presentation/widgets/tv_top_navigation_test:37、54 | 对空 SizedBox 拖动不能命中指定的内容组件，只命中祖先 | 使用可命中的透明内容面，保留手势断言。低 | 9 项通过，无未命中警告 |

## 删除与合并核对

- **物理删除** 仅 G6 的两个旧应用页面文件。复核静态类型和构造、生成路由及真实目标、插件及事件注册、资源与构建清单、字符串动态加载、公开导出、序列化和历史数据路径。这两个纯展示控件没有持久标识、外部插件入口、动态注册或活动测试。路由已使用实际页面，删除专用 `AppSpacing.sourceManagerHeight` 和 `sourceManagerGap`。历史界面快照保留。
- **移动和拆分** 原 `lib/app/` 的 `app_theme`、`app_component_theme`、`app_tv_theme`、`app_theme_mode_scope`、`app_page_transitions` 移至 `shared/presentation/theme/`，`app_navigation_activity` 移至 `shared/presentation/`，`app_restart`、`desktop_restart` 移至 `core/lifecycle/`。原 `app_startup` 保留装配和再导出。三个配对宿主测试完整保留对端断言，原双向宿主路径用于本机自动测试。
- **功能归属调整** G12 将 `source_content_gateway` 和 `source_chapter_group_cache` 连同同名测试由 `discovery/application/` 移至 `plugins/application/`，将 `diagnostics/presentation/widgets/runtime_debug_panel` 移至 `plugins/presentation/`，将 `library/presentation/widgets/bookshelf_removal_confirmation` 移至 `shared/presentation/widgets/`。活动文档同步改链。
- **删减的私有实现** S4 的 `_tokenSizes`、存输入的 `_openRequests` 和计划 index，S6 的 `_CleanupSubscription`、`_DeletingFileStream`、`_LocalFileLease`，S9 的重复目录路径，S12 的 `_manifestAttribute`、`_ZipRecord.mode`，M1 的重复代次与无效条件，M2 的递归同步分支与冗余包装，M3 的图片副本。均有对应调用路径或失败测试验证。
- **合并清单** S1 两条导出流，S3 两类备份校验，S5 三套文件响应，S6 两类下载与租约，S7 两类重置，S8 终态判断，S9 目录校验与保存，M5 两套媒体元数据，R4 两套图标检查，G7 字节显示，G9 本机与真机共用同步情景。不同摘要、协议上限、播放器错误、压缩包限制、本地导入和 APK 取整仍各自维护。
