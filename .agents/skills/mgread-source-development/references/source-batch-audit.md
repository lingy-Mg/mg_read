# 批量检测与整顿

## 建立可复核清单

用于同类来源健康检查、全源回归、批量修复和 descriptor 简介整顿。通过 Git 跟踪的来源目录、根目录单文件与 Runtime 当前
项目读取/校验入口建立清单，记录路径、引擎、pluginId、版本、contentKinds、artifact 模式、origin、测试命令和初始
状态。按元数据、当前站点能力和解析入口界定分组，不能只凭 `contentKind`、目录名或展示名推断类别。

在统计健康率前先把真实生产来源与 fixture/demo 分组；全源驱动可能枚举所有带 `contentKinds` 的项目，测试夹具
失败不能混入生产来源故障，但其直接契约测试仍必须单独报告。再检查每个 Node 工程的 lock、本地依赖和构建工具是否
就绪；缺开发依赖导致的 `127` 先在源码项目中用固定 Node/npm 按 lock 恢复，无法恢复则记为环境阻塞，
不能记成来源代码失败。此步骤仅修复构建环境；发布产物和 Runtime 不恢复 npm 依赖。

先冻结基线与文件归属。每个来源只记录首个失败阶段和稳定错误码；批量任务不能在首错后停止，也不能先统一
改模板再判断各来源是否同因。

## 分层执行

1. 校验元数据、入口、公开导出和产物。Node 工程按声明运行构建、类型检查和离线测试，单文件直接检查源码。
   原生来源按[原生公开契约](../../../../packages/mg_read_source_api/native-source-contract.md)单独验收。
2. 内容链路：根发现、有限 target、搜索、详情、完整目录、按 `contentKind` 选择的有界内容样本。
3. 资源链路：封面按根发现、发现子列表、搜索、详情分表面探测；漫画页图、音频、视频/HLS 再分组独立探测。
4. 宿主链路：Node 来源先用固定 Node 直接跑“快速检查”，再用真实 MgRead 主程序 EXE CLI 跑“实际检查”；
   WebView/人工交互来源单列能力边界。

具体样本和通过标准读取 [content-validation-matrix.md](content-validation-matrix.md)，命令和报告语义读取
[source-testing-workflow.md](source-testing-workflow.md)。批量运行输出结构化报告，至少包含总数、通过/失败/跳过、
每来源阶段、contentKind、样本数、各资源组状态、耗时和未验证平台。

严格验证时重新归一化工具结果：内容链路、各封面表面和所有适用资源组都通过才是 `verified`；工具返回 `passed`
但适用项为 `unverified/notRegistered/notTested`、只在任意候选成功后就停止，或没有覆盖发现子列表时都是 `partial`；
Node 临时宿主缺少 WebView 交互或脚本能力时，保留单源 `partial` 和 `limitation.kind=testkitWebViewCapability`，
另列待主程序 EXE CLI 验证的能力。按单源结果统计，不能把报告顶层的 `failed` 直接归为来源解析缺陷。
生产来源与 fixture/demo 分别给出总数和状态。

长批量任务需要每来源进度或可恢复的中间报告。当前工具若只在全部结束后输出，监控真实进程并等待最终报告，
不能虚构逐源进度；若任务本身修改 testkit，应补充增量进度/检查点且保持最终报告和退出码语义不变。

## 简介整顿

把两种简介分开：

- 单文件头的 `description` 或工程的 `package.json.mgread.description` 描述来源覆盖的真实内容和能力；
- discover/search/detail 的作品简介只能来自来源内容，不能拿站点说明或 descriptor 填充。

通过 Runtime 公开项目读取器校验所有 descriptor 的非空值、当前长度限制和预期总数；不要用手写 JSON 读取器
替代公开校验。简介应简洁、事实化，不写暂时可达性、未经证实的分类或营销语。元数据改动仍按来源版本和
artifact 规则处理。

## 判定与收尾

结果分为：稳定通过、单次有界复跑后判定的瞬时波动、可复现代码缺陷、外部站点阻塞、环境缺失、平台未验证。
批量修复只合并证实为同因的最小改动；共享 testkit、公开契约或跨来源逻辑变化时，运行 testkit 自测、所有
受影响来源和全源模式。

提交前核对生产来源数、fixture/demo 数、报告总数和 staged 文件列表一致。最终逐项列出仍失败来源和原因，
不能把“批处理完成”、CLI `passed` 或某个资源可达写成“所有来源完整验证通过”。
