# 视频播放规划 · 磁力链接与 BT 种子

## 已接入的前台播放

Windows 与 Android 从「我的 → 视频下载 → ＋」粘贴磁力链接或选择本机 `.torrent`，选中视频即可边下边播、拖动和切集。首次解析磁链需要联网，种子文件可先离线解析。退出后保存观看进度，关闭连接并删除分片临时文件。保留完整下载、重启续传和离线导出仍在规划中。

- [原生模块](../../native/torrent/CMakeLists.txt)固定 [libtorrent 2.1.3](https://github.com/arvidn/libtorrent/releases/tag/v2.1.3) 和 [Boost 1.88.0](https://www.boost.org/releases/1.88.0/)，首次构建下载并校验 SHA-256。Windows 打包 DLL，Android 通过 CMake 3.22.1 打包 SO。当前可用 DHT、PEX 和 HTTP / UDP Tracker，尚未启用 HTTPS Tracker 和 Web Seed。启用视频代理时拒绝发起 BT 连接。
- [后台 isolate](../../lib/features/media/data/torrent_worker.dart) 通过 C ABI 管理会话，提供仅回环可访问的 [HTTP Range 服务](../../lib/features/media/data/torrent_range_server.dart)，每次最多读取 128 KiB。多个节点并行请求分片，优先获取播放器当前读取位置附近的片段，其他节点可并发填充前方窗口。每个会话最多连接 48 或 160 个节点，实际速度取决于可用节点和网络。
- 磁链查找节点最多等待 90 秒，连上节点后获取文件列表的总时限放宽到 150 秒。选集后优先下载首片，在预算允许时并行取尾片索引。首片校验后立即向播放器交付临时地址，最多等待 90 秒，期间可取消或切集。单次 HTTP 读取等待分片的上限为 75 秒，BT 播放器首帧超时为两分钟。
- [缓存预算](../../lib/features/media/application/torrent_cache_budget.dart)根据可用内存、位数和剩余磁盘空间决定。热数据占用 8–256 MiB，预取按码率和倍速估算约两分钟，低内存设备上限 48 MiB，设备资源充足时上限 192 MiB。系统报告内存压力时缩小窗口。预取窗口限制前方下载量，之前看过的分片仍可占用临时空间。已知磁盘余量时预留 128 MiB。
- [缓存实现](../../native/torrent/storage.cpp)在独立线程顺序处理写入与校验，按 256 KiB 分页淘汰，合并页内连续修改的 16 KiB 块写入临时文件。命中旧数据时不重写。拖动时先撤销旧分片的时限，再取消不需要的下载，最新 Range 获得预取带宽。
- [重复打开](../../native/torrent/bridge.cpp)时按资源哈希匹配。内存预算至少 64 MiB 的设备能在退出后两分钟内复用上一部视频已校验且完整驻留的首尾及最近读取分片，总量最多为内存预算的一半且不超过 64 MiB。收到内存压力时释放。已校验数据量包含复用的分片。
- [节点发现](../../native/torrent/discovery.hpp)在进程内最多复用三份公开资源的目录和出站连接地址，十分钟后失效，同时保留少量 DHT 引导地址。不保存旧 Tracker 地址和凭据，私有种子不参与复用。应用重启后这些信息和视频分片均失效。

### 可重复验证

在仓库根目录用 Windows Release 构建本机测试端。测试脚本在回环网络中创建独立做种端，覆盖 v1、v2、混合格式的磁链和种子，以及三节点并发预取、跨文件分片、跳转和回读。

```powershell
cmake -S native/torrent -B build/torrent-win -A x64
cmake --build build/torrent-win --config Release --target mg_torrent mg_torrent_seed mg_torrent_replay_test
./build/torrent-win/Release/mg_torrent_replay_test.exe
dart run tools/test_torrent_playback.dart
dart run tools/test_torrent_playback.dart parallel
dart run tools/test_torrent_playback.dart large
```

`large` 用三个本机节点传输 16 MiB 分片，记录目录、首次读取、尾部索引、跳到未缓存的 70% 处和原地回读的耗时，计时截止到字节读取验证完成。首帧和拖动恢复需要另测实际解码。

用 `dart run tools/test_torrent_playback.dart serve <自制视频的绝对路径.mp4>` 启动播放器测试。Android 将脚本打印的 Tracker 与做种端口分别通过 `adb reverse` 映射到模拟器的同号端口，再用独立测试包执行[真实解码与拖动测试](../../integration_test/torrent_video_playback_test.dart)。结束后移除本次端口映射与测试包。

## 设计与后续规划

沿用 Flutter、Riverpod 和现有 `mg_read_video_player`（media_kit / mpv）。独立 BT 模块采用 **libtorrent-rasterbar 2.1.x + C++ + 本机 HTTP Range**。当前已验证 Windows x64 和 Android x86_64 模拟器，Android ARM 真机和电视还需要实测。

| 候选方案 | 对 MgRead 的价值 | 验证重点 |
| --- | --- | --- |
| [libtorrent-rasterbar](https://github.com/arvidn/libtorrent) | 支持 [v1、v2 和混合种子](https://libtorrent.org/upgrade_to_2.0-ref.html)，可以直接控制文件优先级和每个分片的下载时限 | 自行处理 HTTP 读取、跨文件分片、取消，需维护 C++、Boost 和各平台构建 |
| [Rust librqbit](https://github.com/ikatson/rqbit#streaming-support) | 已提供可跳转的文件流和 HTTP Range，仓库已有 Windows / Android 的 [Rust 构建经验](../../tools/build_native_runtime.ps1) | 如果前者的打包或维护成本过高，用同一组 v2、混合种子、弱网拖动与断点恢复用例比较，再决定是否切换 |

当前通过 [Dart FFI](https://docs.flutter.dev/platform-integration/bind-native-code) 创建任务、选文件、订阅状态和释放会话。若实测字节拷贝成为瓶颈，可评估将回环 HTTP 移到原生层。

## 从导入到播放

建议在「我的 → [视频下载](../../lib/features/media/presentation/source_video_downloads_page.dart) → ＋」提供两个入口。首次联网前提示 P2P 会向其他节点暴露连接地址，下载期间可能上传已取得的分片，移动网络单独确认。用户应能在解析、找节点、缓冲阶段取消或重试。

| 入口 | 取得文件列表 | 异常反馈 |
| --- | --- | --- |
| 粘贴磁力链接 | 用 `parse_magnet_uri` 解析 [btih / btmh](https://www.bittorrent.org/beps/bep_0009.html)，优先用已有元数据，缺失时通过 Tracker、DHT 等发现节点并获取元数据 | 区分格式错误、未找到节点、元数据获取超时 |
| 打开 BT 种子 | Windows 用文件选择器，Android 用系统文档选择器读取有大小限制的字节，交给 [load_torrent_buffer](https://libtorrent.org/reference-Add_Torrent.html)。离线即可选文件 | 区分无读取权限、种子损坏、没有视频文件 |

1. 建立任务时清空外部指定的预选项，并用 [default_dont_download](https://libtorrent.org/reference-Core.html) 让未选文件默认跳过。文件列表就绪后只展示视频候选，隐藏填充文件，按文件名自然排序。单视频直接进入缓冲，多视频显示相对目录、文件名和大小，用户可选集或多选下载。
2. 同一份内容的磁链和种子复用任务。用本地稳定任务 ID 作 `contentId`，用已核验的 v1 / v2 infohash 建立别名，混合种子取得元数据后合并匹配项。使用固定 `groupId` 和原始文件索引作 `episodeId`，显示排序、同名文件和入口变化都不影响续播。未校验的混合磁链不能直接合并两项已有任务。
3. 宿主实现 [VideoEpisodeDataSource 和 VideoPlaybackStateStore](../../packages/mg_read_video_player/lib/src/api/contracts.dart)。`load()` 返回纯目录，`loadEpisode()` 仅给选中集创建短期播放地址。进度按任务、分组、文件索引保存在本机，重启重新签发地址。用户主动选集优先于上次观看位置所属的集。
4. 参照[本地缓存播放入口](../../lib/features/media/application/source_video_player_launcher.dart)，复用音频让渡、全屏、解码偏好、TV 遥控与路由释放。BT 模块由宿主持有，独立于数据源插件的启停。下载速度变化只更新状态显示，避免重建播放会话。

## 为什么能拖到未下载的位置

以一部只下载了前 5% 的影片为例。用户拖到 70% 时，mpv 根据媒体索引请求目标关键帧附近的字节。HTTP 服务将文件内偏移映射到对应的 BT 分片，优先取回这些分片，通过校验后按顺序送出。若没有节点提供目标分片，显示等待和重试。**不能用播放时间百分比直接推算文件偏移，也不能把总下载百分比当作可播放缓冲。**

| 时机 | 调度与读取规则 |
| --- | --- |
| 打开文件 | 优先取文件头和少量尾部分片，兼顾 [MP4 尾部索引](https://ffmpeg.org/ffmpeg-formats.html)。首帧以必要字节可读为准，无需等到固定下载百分比。磁链元数据等待独立计时。 |
| 连续播放 | 用 [map_file](https://libtorrent.org/reference-Storage.html) 处理文件起始偏移、跨文件及末片边界。为当前读取点和前方有限窗口设置 [set_piece_deadline](https://libtorrent.org/reference-Torrent_Handle.html)，按实测速率、倍速和内存上限调整预取。[时限调度](https://libtorrent.org/streaming.html)可优先把紧急分片分配给较快的节点。用引擎异步读片，只返回校验通过且可读的目标字节。 |
| 拖动或切集 | 以实际 Range 请求为准，区分短暂的头尾探测和持续读取。合并相同分片的并发需求，连接断开撤销该请求独占的时限。切集先调整文件优先级，再重建分片优先级和时限，丢弃过期结果。 |
| 下载与播放并行 | 当前播放请求优先，剩余带宽补齐用户选择下载的文件。首版按所选文件最终可能占用的完整空间做预算，保留磁盘余量。滚动预取只控制先后顺序，不承诺恒定磁盘用量。 |

[HTTP 服务](https://www.rfc-editor.org/rfc/rfc9110.html#section-14) 仅绑定 `127.0.0.1` 随机端口，每次播放使用不可猜测且可撤销的凭据，只读指定文件。支持 HEAD、整文件 GET 和单段 Range（含开放结尾及后缀），正确返回 200、206、416、长度和范围。未下载的合法区间需等待并设置超时，不能返回 416、零填充或伪造 EOF。响应已经开始后超时则中断连接，交由播放会话恢复。限制并发和在途数据，按客户端读取速度发送。

本机流使用[现有回环直连逻辑](../../packages/mg_read_video_player/lib/src/backend/media_kit_video_playback_backend.dart)，不传外部播放代理。BT 对外连接单独评估代理覆盖范围，用户要求强制代理而引擎无法覆盖时阻止联网并提示。首版不把回环地址发送给电视或其他设备。

## 缓存、退出与隐私

- 选择**边下边播**时只开启当前文件。退出播放器后关闭播放连接，停止无其他使用者的传输。临时分片可限额保留，空间不足时先清理未占用的临时任务。删除正在使用的任务要等播放器和引擎释放文件。
- 选择**保留下载**时复用已有分片。退出播放器后按用户选择在应用前台继续，暂停或切后台时保存状态，重启后可续传。完成后默认停止做种。Android 首版不承诺后台常驻，独立评估后台服务和耗电。
- [现有视频缓存](../../lib/features/media/application/source_video_cache.dart)启动会清理 `.partial-*`。BT 使用单独的应用私有目录，定期原子保存元数据与 [resume data](https://libtorrent.org/reference-Resume_Data.html)，异常退出后复核缺失或变化的文件。下载页聚合两类任务，避免把本机 URL 再下载一遍。所选文件覆盖的分片全部校验完、[写盘完成](https://libtorrent.org/reference-Alerts.html#piece-finished-alert)且文件可读后，才开放离线播放与导出。
- 导入时限制元数据大小、文件数、路径深度和总长度。拒绝绝对路径、越界路径、符号链接及平台文件名冲突。禁止外部种子决定保存目录，限制 Tracker 和 Web Seed 网络目标，启用[引擎的 SSRF 防护](https://libtorrent.org/reference-Settings.html)。[私有种子](https://www.bittorrent.org/beps/bep_0027.html)只使用指定 Tracker，禁用 DHT、PEX 和本地发现。日志与历史排除原始磁链、Tracker 凭据、节点地址和临时 URL。

## 落地顺序与验收

1. **先验证引擎和播放器。** 用自制视频建立可控做种端，测试磁链与种子、v1 / v2 / 混合、尾部索引 MP4、多文件 MKV。Windows 和 Android 真机要在文件未完成时显示真实首帧，连续跳转到未下载区域、回拖和切集后画面及音频正确。记录元数据耗时、选集到首帧、拖动到恢复、内存和安装包增量，按相同网络条件比较。公网冷门资源单独评估。
2. **交付双入口前台播放。** 接入文件选择、选集、进度恢复、错误反馈和清理。对照[按需解析测试](../../packages/mg_read_video_player/test/video_player_lazy_resource_test.dart)与[缓存测试](../../test/features/media/application/source_video_cache_test.dart)，验证跨文件边界字节一致、代理隔离、断连取消、无节点、磁盘不足、旧请求不污染新集、退出后停止传输。Android TV 验证遥控跳转和返回。
3. **完善下载管理。** 加入保留下载、暂停续传、重启恢复、离线与导出。断网复播完整文件，删除或截断数据后不得继续标为完成。发布前核对 Android 各目标 ABI、16 KiB 对齐和 Windows 原生库打包。系统打开方式、外部数据源返回磁链、跨设备投播和后台下载可分别评估。
