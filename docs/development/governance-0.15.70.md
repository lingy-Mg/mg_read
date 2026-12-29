# MgRead 0.15.70 工程治理与验收

基线 `987cdc6b`，版本从 `0.15.69+593` 更新到 `0.15.70+594`。基线工作区无未提交变更。期间独立提交 `71abcbbb` 仅涉及原生 BT 的 CMake 和回放测试，保留原提交，未计入本次修复。工作在同一工作区完成，未创建分支、额外检出、远程发布或推送。

[问题、负责人、修复和删除明细](governance-issues-0.15.70.md) · [数据源逐项验收](governance-sources-0.15.70.md) · [长期所有权约定](../core.md#仓库与所有权)

## 结论

- 本轮记录并处理 45 组问题，按修复前影响分为 P0 三组、P1 二十三组、P2 十六组、P3 三组。运行时提交为 `db59bb46`，测试工具与配对宿主为 `1d00cd6b`，应用、动效和回归为 `747ae94a`。状态按验证范围分别记录。
- 修复了导出中断损坏既有文件、原生插件目录保存失败后意外生效、测试运行器误装 APK 的风险。另处理了超过 1000 条文档时的冲突漏判、设置重置后缓存残留、播放进度回退、迟到任务和预览串位。
- 手写 Dart 范围的文件依赖环从 6 组降到 0，业务、核心和共享层反向导入 app 的边从 139 条降到 0。四对功能目录仍直接互相引用。不同粒度的图分开统计。
- 代码、测试和文档已在本地验证。Android 设备、跨机配对、真实站点及其他操作系统的验收仍缺环境或外部输入。未声称覆盖每一行代码、任一站点当前可用或所有债务已清零。

## 覆盖清单和分工

基线 Git 清单 7460 个文件。遍历目录、入口、包清单、依赖、构建脚本、测试和生成边界，再按用户路径检查关键实现。人工审查针对下表列出的逻辑。来源逐个核对声明、入口和离线执行，第三方、工具链、生成代码与资源按边界核查。扫描不等于逐行人工证明。

| 范围与基线数量 | 入口、数据流与重点 | 证据和边界 |
| --- | --- | --- |
| lib/main.dart、app 34、shared 31 | 主入口和桌面启动、引导重试、路由装配、后台任务、主题与 TV 焦点 | G1–G8、G13，启动测试、导航及像素回归 |
| core 78 | persistence 的元数据、受控文件和打开器，content_library 的目录、原件、书签和进度，settings 事务，diagnostics 持久化，local_documents 的解析，errors 与生成容量配置 | S1、S7–S12、C6，SQL、故障注入与恢复 |
| features 396，15 个子模块 | discovery 搜索、发现和详情，library 书架与私密阅读入口，source_account 账户跳转，reader 小说和漫画，media 音视频、下载与 BT | M1–M5、C1、G1、G12，阅读与播放回归 |
| 同上 | local_import 文件接收和待确认任务，import_export 备份，lan_sync 临时及配对传输，tv_companion 远端控制和进度投影 | S1–S12、C2、C3、C7、G9，本机双端、旧包和恢复测试 |
| 同上 | plugins 来源管理和运行时连接，cache 清理，diagnostics 查看器，profile 设置，network_proxy 代理配置，app_update 平台更新 | C4–C6、G3、G7、G10–G12，应用套件 |
| packages 4803，11 个目录 | mg_read_motion、mg_read_reader_ui、mg_read_audio_player、mg_read_video_player、mgread_plugin_runtime 的导出、会话、进度及宿主桥 | 五包各自分析与测试，Windows 原生管道及 libmpv |
| 同上 | mg_read_node_runtime（含固定工具链）、mg_read_native_runtime（Rust 宿主和 SDK）、mg_read_source_api、mg_read_source_testkit、mg_read_plugin_cache | R1–R5，导出、缓存策略、安装事务、Node/Bun、类型和 Rust 测试。第三方 mobile_scanner 单列，未改供应商代码 |
| plugins 1396 | sources 下 104 个工程、1 个直接维护的 JS 文件和 1 个原生参考，serial-reader 公用逻辑、examples 与 shujuyuan 归档 | 见来源清单，未采集线上样本。示例及归档只验解析 |
| android 35、windows 21、macos 33、native/torrent 10、assets 19 | 平台项目、Runtime 资产、原生桥、字体与图标发布边界，BT C++ 回放路径 | Windows 和 Android 构建，BT 本机回环。macOS 仅静态检查 |
| test 463、integration_test 52、test_driver 4、tools 28、.github 13 | 测试发现、手动宿主、APK 身份、基准脚本、打包、版本更新和 CI 输入 | E1–E3、G8–G13，未触发远程工作流 |
| docs 11、.agents 19、.vscode 4、根文件 9 | 文档入口、开发约束、工程设置、依赖锁和忽略边界 | 旧审计快照不回写。构建输出、开发缓存、本地探针及生成注册文件不手改 |

并发上限为主负责人加三个工作线程。六名子 Agent 分批承担角色。存储、播放、运行时三线先做 A1–A12 的遗留、静态引用、重复、模块、复杂度、状态、资源、工程和测试审计。确认后按文件领取 B1–B8，主负责人负责装配、公共边界和整合。独立复核、反向审计及最终验收分别检查失败场景、迁移遗漏、删除依据、CI 和指标。接手修复后交其他人复查。S、M、R、E、G、C 编号及状态见明细。并发发现的启动维护、导入预览、过期请求、诊断重入和测试包校验均已返修。

## 架构变化

治理前的关键依赖如下。箭头表示消费方指向提供方，虚线标出反向引用。

```mermaid
flowchart LR
  A[app 装配及主题和生命周期] --> F[功能层]
  F -.-> A
  H[shared] -.-> A
  F --> K[core 数据与设置]
  P[插件管理] <--> D[发现和内容网关]
  D <--> M[媒体]
  D <--> L[书架及确认框]
  P <--> X[诊断及调试面板]
  T[同步 transport] <--> B[各制品分别处理范围与租约]
  I[导出入口] --> W[直接写目标或固定临时路径]
```

治理后按资源所有者和使用入口组织。

```mermaid
flowchart LR
  A[app 装配与路由] --> F[功能页和适配器]
  A --> K[core 生命周期和持久化]
  F --> K
  F --> H[shared 主题、导航和确认框]
  D[发现] --> P[plugins 内容网关与分组缓存]
  M[媒体、阅读和书架] --> P
  P --> R[Runtime Facade]
  X[诊断和插件帮助] --> Y[plugins 调试面板]
  T[同步与制品适配器] --> B[单一 HTTP 文件服务与下载租约]
  I[备份和原件导出] --> W[受控同卷暂存与发布]
```

- **装配与生命周期** 将可复用的类型移出 app，重启、资源就绪和关闭由 core 处理。装配方仍持有业务适配器，避免把业务入口暴露给下层。主要风险是关闭顺序及路由回调丢失，用迟到回调、门控、四类内容跳转和 TV 导航回归约束。
- **来源内容** 网关与章节组缓存归集到 Runtime 连接所在的插件模块。发现页、播放器、书架、阅读器和 TV 使用同一端口与失效代次。调试面板靠近插件状态，移除确认框只采集意愿。保留原有类型和测试，避免平行 Provider。
- **存储与传输** 备份和原件共享发布流程。协议适配器负责鉴权及语义，文件层负责范围请求、限量写、续传验证和清理。高风险点是偏移、取消、旧包上限与同名输出，分别覆盖局部失败和完整往返。保留历史迁移、generation 租约和原有摘要方案。
- **运行时目录** 在目录锁内准备变更，写入成功才让下一请求看见。故障时旧快照仍有效。代价是提交期间需要候选目录副本，未测大目录下的峰值分配。

## 前后指标

数据来自同一套扫描脚本和命令。数字仅代表“口径”列限定的样本，未给出无法复测的混合语言总体估计。

| 指标 | 治理前 | 治理后 | 变化 | 口径 |
| --- | ---: | ---: | ---: | --- |
| 有效代码行 | 165080 | 164795 | −285 | 手写生产 Dart，含仅有分隔符的 token 行 |
| 源文件 | 740 | 743 | +3 | 同上 |
| 重复行占比 | 1.4763% | 1.4375% | −0.0388 个百分点 | 匹配窗口行取并集，2437 → 2369 |
| 重复窗口种类 | 375 | 363 | −12 | 包含文件内部重复，多个窗口可来自同一实现 |
| 语义重复实现总数 | 无法可靠统计 | 无法可靠统计 | — | 已确认的文件范围响应 3 → 1，其他合并见明细 |
| 未使用代码总量 | 无法可靠统计 | 无法可靠统计 | — | 动态入口、平台和测试复用需人工排除 |
| 遗留代码总量 | 无法可靠统计 | 无法可靠统计 | — | 已核实的失效页面 2 → 0，历史数据兼容仍保留 |
| 孤立模块候选 | 3 | 1 | −2 | 去掉 main 后的生产文件零入边，含仍有测试的页面 |
| 文件循环依赖组 | 6 | 0 | −6 | 强连通分量，至少两个文件 |
| 反向导入 app | 139 | 0 | −139 | core、shared、features 指向 app 的文件边 |
| 功能目录直接互引 | 8 | 4 | −4 | 仅两两双向依赖，不代表所有多步环 |
| 文件图内部边数 | 2596 | 2608 | +12 | 新的直接依赖替代跨层访问 |
| 超大文件 | 2 | 2 | 0 | 超过 1000 个有效行 |
| 高复杂度函数体 | 329 | 325 | −4 | 分支计数大于 15 |
| 平均圈复杂度代理值 | 3.0944 | 3.0883 | −0.0061 | 非空函数体 12900 → 12893，包括闭包 |
| 第三方依赖 | 181 | 181 | 0 | 根 pubspec.lock 来源为 hosted 的解析条目，含间接依赖。未新增第三方依赖 |
| 类型检查错误 | 采样 1 | 0 | 见下 | 首次分析混入正在编写的回归测试，无法独立给出干净基线值 |
| 静态警告 / 提示 | 0 / 4 | 0 / 0 | 提示 −4 | 根应用、工具与测试，不含忽略目录的探针 |
| 根测试通过率 | 1923/1935，99.38% | 1970/1970，100% | +0.62 个百分点 | 两轮各跳过 3 项。新增用例及独立宿主迁移改变了分母 |
| 根 LCOV 行覆盖率 | 46014/56017，82.14% | 46043/55849，82.44% | +0.30 个百分点 | 仅报告中实际出现的 SF 和 DA，含生成路由 |
| Windows debug 构建 | 109.132 秒 | 30.527 秒 | −78.605 秒 | 同一工作区，包含增量缓存和并发负载差异 |
| Windows debug 产物 | 529227150 B | 529854836 B | +627686 B | runner/Debug 所有文件大小之和，含原生库与调试符号 |

- 用仓库 analyzer 的 AST 解析根 lib 和五个自研 Flutter 包的 lib，排除 `.g.dart`、`.freezed.dart`、生成的 `content_limits.dart`、供应商、工具链和测试。两次解析错误均为 0。按实际行号收集 token，忽略注释、空行及 token 间排版。连续 12 个有效行、合计至少 240 字符的规范化文本相同才算重复。比较未进行标识符改名。
- 每个非空函数体从 1 起计，if、for（含集合元素）、while、do、三元、switch 的 case 及 when、catch、`&&`、`||`、`??` 各加 1，嵌套函数独立计数。文件图取范围内解析出的 import、export 和 part 单向边，排除 part of。图未覆盖运行时注册、条件加载的所有平台分支或跨语言调用。
- 初次 `flutter analyze --no-pub` 共 4007 条。tmp 有 3972 条、artifacts 有 30 条，均为未跟踪的本地材料。其余为四条 BT 提示和并行编写测试时的 getSystemTemp 参数错误。已核对基线版本没有该参数。修正测试和实际 lint，仅排除 Git 已忽略的两个根目录，保留全部源码和有效测试的检查。最终显式目录分析无输出。
- 工程扫描和构建的原始记录留在本机 `tmp/governance/`，包括 metrics.dart、summary.py、before 和 boundary 的 paths、graph.json、info、构建 time、bytes 及日志。可用 `metrics-evidence.zip` 中的快照离线复算指标。目录不进入产品仓库。工作区可能有其他任务的原生构建产物，耗时和体积变化不作为性能因果证据。

## 验证记录

| 运行入口 | 结果与判定 |
| --- | --- |
| 根应用 | `flutter test --no-pub --concurrency=8 --reporter expanded --coverage`，基线失败 12 项，最终 0 项。基线有一项亮屏用例被框架报错两次，按用例去重。3 个跨设备宿主、4 个像素用例和 5 个契约或交互用例逐一处理 |
| 静态检查 | `flutter analyze --no-pub` 通过。最终归属调整后，421 个改动 Dart 文件按批格式检查无差异，`dart analyze --format machine lib test integration_test test_driver tools` 成功，五个 Flutter 包分别分析通过。CI 启动脚本的 10 个输入均存在，PowerShell 语法通过 |
| 存储和导入 | 分批 77、57、60 项通过，范围重叠不合计。强制中断准备进程按预期未正常结束，检查标记后恢复与相关回归 10 项通过。覆盖 1001 条 SQL、失败流、旧包、保留副本和断点续传 |
| 播放与反向审计 | 媒体 91 项、导入预览 12 项、插件与诊断 48 项、启动 14 项、TV 导航 9 项通过。Windows 实际加载 libmpv 的进度刷新与续播测试另行通过 |
| Flutter 包 | motion 22、audio 93、video 120、reader 216、Facade 134 项通过。Facade 默认跳过的原生用例另启实际 Windows 管道，生命周期测试 2/2 通过 |
| Node 与源工程 | 仓库固定 Node 26.10.0、npm 11.19.1、Bun 1.4.4。Runtime verify 268/268，容量检查 27 个目标，无原生扩展检查通过。Bun 专项 8 项、调度器 3 项、测试库 40 项、单文件 15 项通过。104 个工程构建与类型检查通过，Node 和 Bun 分别通过同一批 569 项离线测试 |
| Rust 和 BT | `cargo test --locked` 宿主 7 项、SDK 13 项、原生参考 8 项。构建 mgread-native-host。已有的独立 Windows BT 回放程序在沙箱外支持 NTFS 硬链接的环境下通过本机发现、驻留回放、分片恢复和发布。未连接外部资源 |
| 构建和打包 | Windows x64 debug 串行构建成功。并行首轮曾报 MSB8066，未获得足够证据锁定原因。ARM64 debug 使用 governqa 隔离包名，33.890 秒生成 204755372 B 的 APK，aapt2 验证通过。Python 工具 23 项通过，Windows 测试归档的重复打包、校验和与失败保留通过。未构建用户正式签名发布包 |

### 有条件的检查

根测试默认跳过冷崩溃夹具、原生音频、Windows 整书 WebView 三项。前两项已有独立运行证据。整书检查依赖外部站点与显式环境配置，未执行。配对宿主由 `flutter test --no-pub -r expanded test_driver/lan_sync/<宿主>_test.dart` 单独运行。下表中的 Android 名称补上 `integration_test/` 前缀与 `_test.dart` 后缀，传给 `tools/run_android_integration_tests.ps1` 的 `-Target`。指定获准的 `-DeviceId`、Windows 的 `-CrossDeviceAddress` 和宿主打印的 `-CrossDevicePort`。

| Windows 宿主 | Android 目标 |
| --- | --- |
| paired_sync_cross_device_host | android_paired_sync_cross_device |
| paired_sync_cross_device_runtime_host | android_paired_sync_runtime_receive |
| paired_sync_many_development_plugins_host | android_paired_sync_many_development_plugins |

批量场景启动 Windows 宿主时先传 `--dart-define=MGREAD_EXPECTED_PLUGIN_COUNT=<数量>` 与 `--dart-define=MGREAD_EXPECTED_PLUGIN_IDS=<逗号分隔列表>`，来自预期激活开发包清单的至少 50 个不同 mgread.id。把宿主输出的 MGREAD_MANY_DEVELOPMENT_IDS 传给 Android 的 `-ExpectedPluginIds`。主机与设备的脚本参数均已核查。

## 剩余债务与验收边界

| 状态和风险 | 依据 | 决策或下次验证 |
| --- | --- | --- |
| 暂未修复，P2 | plugins/presentation/plugin_cache_management_page.dart 在生产图中没有入边，但两套直接测试仍覆盖专门的 TV 布局及交互 | 保留页面与有效断言，待确认产品入口及替代页具备同等行为后再合并 |
| 暂未修复，P2 | Facade 的 windows_browser_session_host.dart 有 1157 个有效行，plugin_content_invocation.dart 有 1016 行。EPUB 解析、Windows WebView、配对传输的最高分支计数分别为 128、80、77 | 前两者涉及平台请求和会话所有权。需要真实页面及取消、恢复、并发场景约束。未为降低行数强拆 |
| 暂未修复，P2 | discovery 与 reader、source_account、tv_companion 仍互用，library 与 reader 也直接互用。目录聚合还存在 media → local_import → profile → media 等多步关系 | 分别涉及正文调度、账户投影、聚合搜索和远端输入、阅读启动与书架回写。聚合搜索含发现排序和页面投影，保留在发现模块。变更这些流程时先隔离真正跨域的状态，不增加转发接口 |
| 无法验证，平台风险 | ADB 无在线设备，缺 macOS 构建环境。Android 真机、后台与 TV、真实双机、平台特定 WebView、其余 ABI、签名发布及 CI 云任务未执行 | 本机回环、脚本模拟与 APK 身份检查仅证明各自范围，跨设备和发布验收仍待执行 |
| 无法验证，外部依赖 | 未启动真实站点、整书抓取、来源登录或升级会话，未采集在线可用率 | 来源逐项标记 partial。没有推断在线状态 |
| 无需修改 | 六个多实例回归场景各触发两类 Drift debug 警告。已核对使用 source/target、sender/receiver、windows/android、独立旧库或手机/电视目录 | 保留警告及隔离测试，不全局关闭检查。后续如复用同一执行器，需重新审查 |
| 无需修改 | 旧数据库迁移、v1 容器与 v2 manifest、旧封面方向、保留副本及插件独立上限仍有兼容职责 | 保留现有读写约束和兼容用例。Windows CMake 的依赖开发警告及 Android Gradle 的 JVM 提示留在构建日志 |

## 后续维护和回退

1. 路由负责组装，模块负责自己的状态。共享组件不写业务数据，业务模块不反向依赖 app。入口变化同时检查生成路由、脚本、文档和手动宿主。
2. 异步读写明确绑定任务、内容和生命周期。在关键 await 后核对失效条件，验证迟到回调、失效代次、关闭、取消和再次尝试。
3. 对外发布文件和目录前完成验证。保持旧数据可读，测试中注入写入失败并验证二次保存、重新打开及原文件完整性。协议上限与本地查询分开维护。
4. 删除前复查动态加载、外部导出、序列化、注册和历史样本。对有实际调用或专门回归的分支，先证明替代行为再移除。
5. 复核变动以直接行为与可重放故障为主。按运行时、应用及工具的提交边界回退，保留既有用户资料与其他提交。没有新增数据库迁移。回退运行时需同步恢复其生成的 Android 版本标记。
