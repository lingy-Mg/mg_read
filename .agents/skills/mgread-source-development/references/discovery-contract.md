# 跨层发现契约

只在修改公开组件形状、布局枚举、图标、Runtime 校验、Flutter Facade 或宿主渲染时读取本文件。

## 所有权边界

- 来源拥有真实数据、稳定 `id/target/cursor`、组件树和内容语义。
- `contentKind` 拥有媒介/打开能力语义，`coverOrientation` 拥有竖版、方形或横版封面语义；两者正交，来源必须分别声明。
- Runtime 拒绝未知组件、布局、图标、重复 ID、越界深度/数量和非法 nullable 值，并把兼容输入归一化为稳定 wire 结果。
- Flutter Facade 把 wire 解码成不可变强类型；主应用只消费公开 package 类型。
- Flutter UI 决定 Material 图标、颜色、间距、列数、断点、滚动和交互。插件不能传 UI 代码或样式。

## 当前组件与布局

- 筛选：`filters` 包含来源命名的 `groups`、各组 `options/selectedOptionId` 与 `resetTarget`；最多 8 组、每组 64 个选项。
  选项沿用 tab 的 `id/label/target/icon` 形状。首组表达二级分类，其余条件由 TV 确认面板或手机筛选行应用。

- 容器：`tabs`、`section`、`group`、`text`、`divider`。
- 输入：`searchInput` 提供必填有界 `label/placeholder/submitLabel`；宿主在内容区收集文本，仅提交时调用
  当前来源 `source.search.v1`，就地显示结果并复用详情入口。来源负责链接/BV/关键词解析；不得在宿主硬编码站点入口。
- 接入「我的」时按[当前源账号](source-account.md)选择网页登录或来源自管表单。`getState().entries` 与
  `navigation.bottom` 独立声明，相同 `target` 共用账号页。`active` 允许先显示登录引导，`signedIn` 仅登录后显示。
  来源自管账号在状态中保留一个登录或退出表单，状态查询不能打开验证页。
- 通用弹窗使用 `formDialog`，仅在有 `ctx.dialog` 时声明。字段为 `id/label/title/description/fields/requestLabel/submitLabel`。
  最多 8 个字段，每个用 `id/label/kind/maxLength` 指定，支持 `text/phone/code/password`，通常长度 1 到 1024。
  仅一个 `password` 字段且 `requestLabel: null` 时可用 `ctx.dialog.maxPasswordLength ?? 1024`，新宿主上限 16384。
  空字段表用于确认，`requestLabel: null` 隐藏附加动作。来源在 `discover({dialog})` 中单独处理
  `{id,action,values}`，request 仅收到第一个字段，submit 收到全部，cancel 收到空对象。返回空 document 和同级
  `dialogReply: {state,message,retryAfterSeconds}`，stay 保留弹窗，error 就地提示，done 关闭并刷新。
  只有成功改变当前账号时在 done 回复中加 `accountChanged: true`，让宿主停止同源旧音频会话。
  空字段动作可设置 `toggleValue: boolean` 展示当前开关值，点按后默认仍需确认。
  查询余额等无需确认的动作可设置 `direct: true`，仅用户点击时提交，返回 done 或 error。
  领取、开启自动操作等需要确认的动作保留弹窗，旧宿主会沿用确认按钮。将动作绑定到当前身份，切换账号后拒绝过期操作。
- 请求或提交中可调用 `await ctx.dialog.openWebView({title,html,timeoutMs})` 加载来源自带 HTML（最多 256 KiB）。
  页面通过 `window.mgreadDialog.complete(object)` 回传最多 32 KiB 的 JSON 对象，`cancel()` 返回 null，`fail()` 抛错。
  如有 CSP 需允许 `connect-src 'self'`。默认等待 120 秒，上限 180 秒且不超过外层调用期限。关闭或取消会回收窗口。
  浏览器资料不可传给来源。只处理用户亲自完成的验证，敏感 HTTP 声明 `sensitive: true`，禁止记录输入和凭据。
- 内容集合：`featured`、`carousel`、`coverGrid`、`shelf`、`compact`、`ranking`、`list`。`ranking` 是旧
  插件兼容别名，宿主必须与带 rank 的 `compact` 使用同一标准榜单；新来源只输出 `compact`。
- 分类集合：`grid`、`chips`、`list`。
- 组合：`vertical`、`horizontal`、`grid`。group 只负责排列，不为已有 surface 的子组件重复套面板；
  横向组合与轮播、书架共用支持鼠标直接拖动的宿主策略。

语义图标类型为 `PluginDiscoveryIcon`/`DiscoveryIcon`，包含小说/书籍、漫画、音频与视频等媒介语义。tab、section、category 可选声明 `icon`；Runtime 接受缺省或 `null` 并归一化为 `null`，非白名单字符串必须失败。图标的 Material 映射只由 `lib/features/discovery/presentation/discovery_semantic_icons.dart` 持有。

## 跨层修改清单

按实际边界检查，不要盲目全读：

- Runtime 类型：`packages/mg_read_node_runtime/src/plugin-content-types.ts`
- 递归校验：`packages/mg_read_node_runtime/src/plugin-content-discovery.ts`
- 通用读取器：`packages/mg_read_node_runtime/src/plugin-content-validation.ts`
- 公开导出：`packages/mg_read_node_runtime/src/plugin-content.ts`、`src/index.ts`
- Flutter 摘要类型：`packages/mgread_plugin_runtime/lib/src/plugin_content_summary.dart`
- Flutter 调用类型：`packages/mgread_plugin_runtime/lib/src/plugin_content_invocation.dart`
- Flutter 解码：`packages/mgread_plugin_runtime/lib/src/plugin_content_decoder.dart`
- [主应用路由](../../../../lib/features/discovery/presentation/runtime_discovery_page.dart)
- [竖向集合](../../../../lib/features/discovery/presentation/discovery_composite_components.dart)与
  [竖向列表](../../../../lib/features/discovery/presentation/widgets/discovery_portrait_content_list_item.dart)
- [横向集合](../../../../lib/features/discovery/presentation/widgets/discovery_landscape_cover_collection.dart)与
  [横向列表](../../../../lib/features/discovery/presentation/widgets/discovery_landscape_content_list_item.dart)
- 横竖详情头见[详情弹层](../../../../lib/features/discovery/presentation/source_content_detail_sheet.dart)与
  [详情区块](../../../../lib/features/discovery/presentation/source_content_detail_sections.dart)
- 数据源宿主上下文唯一声明：`packages/mg_read_source_api/index.d.ts`
- 来源内容结果类型：各来源自己的内容类型文件；不得复制宿主 Context/WebView 声明
- 稳定规范：`docs/core.md` 的“插件内容 API”章节

`coverOrientation=portrait|square|landscape` 选择独立的通用封面构图。横向组件不表示视频，不添加播放图标或
“视频”标识；视频也可以声明竖向封面。新增 nullable 字段时优先保持旧插件兼容：允许旧输入缺省，在 Runtime
输出中显式归一化；不要让 Flutter 猜测缺键含义。新增枚举时 Runtime、Facade、宿主映射和受影响参考来源必须同一轮完成。

## 最小验证

- Runtime 类型或校验：固定 Node typecheck 和直接 content-tree/validation 测试。
- Facade/decoder：相邻 Dart 测试；触及 desktop reverse wire 时再增加 desktop fixture。
- 主应用渲染：只格式化拥有文件，运行目标 widget/golden 和任务收尾 analyze。
- 参考来源与其他真实来源：各自运行声明的 verify；只有请求或解析变化才增加 live smoke。
- 根 Flutter 生产 UI 变化按根规则更新一次版本；纯 Runtime、技能或独立来源变化不升级根版本。
