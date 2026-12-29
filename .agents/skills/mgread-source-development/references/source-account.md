# 当前数据源的账号、个人栏目与底栏

只为当前激活的来源展示账号。切源立即撤下旧入口和私有视图，切回后重新核实身份。
站内书架、收藏、会员中心都属于来源，不能把站内数据当成本地书架或本机统计。

## 先选会话归属

先核实匿名访问、站点登录、账号专属内容和单项授权。把来源已有的登录入口、会话归属、登录后可见的身份标志、个人栏目和退出方式逐项对上。来源当前没有 `account` 声明时，尤其要检查发现页的登录按钮、受限详情与播放提示。

- 对需要登录的来源，在插件声明和模块导出两处接通账号。用户从「我的」能登录、核实当前身份和退出，发现页的旧入口复用同一份会话。登录失效时给出能执行的重新登录路径。
- 只有游客验证的站点不自行添加账号。涉及多个独立网盘或第三方授权时逐个核实归属，避免把其中一个外站的会话标成当前来源已登录。
- 私人栏目和会员等级分别需要证据。确认登录不代表有 VIP、余额、永久授权或可播放所有单集。无稳定身份标志时报告未确认，列出还缺哪个站点信号。

| 站点提供的能力 | 来源声明与实现 | 参考 |
| --- | --- | --- |
| 用户在官网完成登录，资料和栏目可由固定同源 GET 读取 | `PluginWebsiteAccount`，宿主打开登录页、隔离浏览器资料并执行获准的请求 | [番茄清单](../../../../plugins/sources/fanqie-novel/package.json)和[账号与书架](../../../../plugins/sources/fanqie-novel/src/index.mts) |
| 来源有自己的登录接口，需要提交表单并保存会话 | `PluginFormAccount`，发现页和「我的」共用一套验证、恢复与退出逻辑 | [喜马拉雅会话](../../../../plugins/sources/ximalaya-audio/src/member.mts)和[会员中心](../../../../plugins/sources/ximalaya-audio/src/member-center.mts) |
| 现有发现、详情和个人栏目都必须在同一站点 WebView 中渲染，网页本身可核实身份和退出 | `PluginFormAccount` 的空字段操作打开现有网页。登录信息留在该网页会话，账号模块只读取站点展示的资料 | [无名小站](../../../../plugins/sources/hgeme.mgplugin.js) |

固定同源 GET 能满足需求时优先网页授权，即使官网需要短信或验证码。普通网页渲染和访客验证见 [WebView 选型](webview-recipes.md)。
按[公开类型](../../../../packages/mg_read_source_api/index.d.ts)导出 `account`，实现 `PluginAccountModule.getState()` 和 `getPage(request)`。
直接编写 `.mgplugin.js` 时在 `@mgread-source-v1` 头声明，工程插件把对应扩展写进 `package.json.mgread`，插件版本仍在包顶层。

## 网页模式

下面是单文件头内的 JSON 示例。换成已核实的站点与接口，只申请实际要用的读取范围。

```json
{
  "id": "org.example.reader", "displayName": "阅读站", "version": "1.0.0",
  "pluginApi": 1, "sourceUrl": "https://reader.example/", "contentKinds": ["novel"],
  "account": {
    "version": 1, "loginUrl": "https://reader.example/",
    "reads": [
      { "id": "me", "method": "GET", "url": "https://reader.example/api/me" },
      { "id": "books", "method": "GET", "url": "https://reader.example/api/books" }
    ]
  },
  "navigation": {
    "bottom": [{
      "id": "shelf", "label": "站内书架", "icon": "books", "insertBefore": "profile",
      "visibleWhen": "active", "page": { "kind": "account", "target": "bookshelf" }
    }]
  }
}
```

- 省略 `mode`。`loginUrl` 和 1 至 16 项 `reads` 都与 `sourceUrl` 同源，使用绝对 HTTPS 地址，不带凭据或片段。登录网址不带查询参数。每项 ID 唯一。
- 在 `getState` 中用 `await ctx.account.session.fetch({ id: "me" })`，在 `getPage` 中按需读取 `books`。返回 `{ status, body }`，其中 `body` 是文本。只传清单 ID，不能动态拼 URL、追加参数或替换请求头。
- `ctx.account` 存在只表示接口可用，登录状态需要向网站核实。只有本来源正在执行的这两个账号回调能读取授权资料。不要在 `activate`、普通发现、搜索、正文或后台任务中调用。
- 普通 `ctx.browser.session.fetch` 和 `page.fetch` 不共享这份授权。兼容旧宿主时仅在能力缺失时走原有入口，不能在授权失败后换通道重试。
- 没有有效绑定时宿主可以直接返回未登录。关闭登录窗口保留浏览器资料，是否登录成功仍取决于站点。退出由宿主撤销绑定并清理该资料。插件不读写绑定文件、浏览器资料标识或 Cookie。

## 来源自管的表单模式

- 将上例的整个 `account` 替换为 `{"version":1,"mode":"form"}`。不声明 `loginUrl`、`reads`，也不使用 `ctx.account`。
- 支持 `ctx.dialog` 时，`getState().components` 始终放**一个**当前可用的 `formDialog`，未登录时登录，已登录时确认退出。状态查询不得发码、弹窗或提交。只有用户操作才进入 `discover({ dialog })`，按[表单契约](discovery-contract.md)处理 `request`、`submit` 和 `cancel`。需要人工验证时在请求或提交中调用 `ctx.dialog.openWebView`。
- 发码动作只收到首字段，手机号放第一位。处理重发冷却、取消、过期和重复提交。成功后用空文档和同级 `dialogReply` 返回 `done`，让宿主刷新账号和相关内容。登录不等于每项内容都已获权。
- 只将恢复所需的最小会话写入 `ctx.dataDir` 的稳定位置，原子替换，升级时兼容原格式。勿放入 `cacheDir`、构建目录或按插件版本命名。退出或确定失效时清除旧会话，防止迟到的请求写回。敏感 HTTP 使用 `sensitive: true`，不保存表单输入，不在日志、资源描述或导航参数中传递凭据。

### 手动登录和多个本机账号

- 需要前台检查时，先确认 `ctx.dialog?.accountForeground`。只有已登录的表单来源在用户开启后，
  才从 `account.getState()` 返回 `foregroundIntervalSeconds`（300 到 86400 的整数），并实现
  `account.onForeground({signal})`。关闭时省略间隔。旧宿主仍可提供手动操作。
- 宿主在当前来源处于前台时启动一次，再按间隔调用。进入后台、切源或重建账号时撤销调用。
  来源每次都要检查本机开关、当前账号和 `signal.aborted`，避免重复任务。不要自行启动常驻计时器。
- 涉及余额的操作按账号串行。上次扣款尚未对账时不变更余额。发送领取请求前先原子写入未决状态，
  收到明确成功结果并查到新余额后清除。结果不明时暂停对应账号，待用户核对后再恢复，不自动重发。

- 用户指定来源支持手动 Cookie 时，使用表单模式的单个 `password` 字段。仅接受用户主动粘贴的本人凭据，按来源协议提取必要字段，拒绝混合多个账号的输入。禁止从 WebView 或浏览器资料提取 Cookie。原始输入、令牌、设备标识不得出现在表单回复、日志或目录。
- 使用只读账号接口验证通过后才提交本地身份。短信已完成快捷登录但本地保存失败时，允许同一弹窗短期重试。换号、取消和到期清理临时材料，重发冷却独立保留。
- 发现页或 `getPage` 提供添加、切换及移除表单。展示可辨认的脱敏信息，用不透明标识关联本地账号。切换失败保留旧身份，移除非当前账号不影响当前播放。旧格式恢复和多账号列表可以参考 [MemberStore](../../../../plugins/sources/ximalaya-audio/src/member-store.mts)。
- 登录、切换和退出成功时返回 `state: "done", accountChanged: true`。宿主关闭该源旧音频，旧会话结算仍使用原账号。检查过期或迟到的旧响应不会清掉新账号。按听时收听另见[音频契约](media-source-contract.md#按听时收听)。

### 已有站点 WebView 的表单入口

- 仅当内容链路本身依赖这个站点 WebView 时复用它。不可从普通浏览器读取或迁移宿主网页授权，也不从页面提取 Cookie 或令牌。网页账号的清单读取范围仍然生效。
- `getState` 只做有界、静默的同源核实。使用站点个人菜单、专属资料等明确证据，排除登录重定向、验证页、空壳和加载失败。首页有推荐、用户点过登录或网页已打开都不够。网页核实失败时保留重试入口，不抢占前台页面。
- 用户点按后才显示官网。只打开人工登录页时，空字段 `direct` 操作可返回 `stay` 并提示完成后关闭网页、刷新账号，避免立即触发隐藏刷新。用户确认退出后核实站点已退出，再清掉私有快照，拒绝旧请求迟到写回。

## 组织会员中心

用宿主内置的发现组件表达操作关系。来源保持稳定 ID，宿主按组件形状排版，不根据文案或来源 ID 识别按钮。

- 身份摘要用 `profileCard`。单项 `details` 后紧接一个无字段、无开关的 `direct` 查询时，按钮跟随数值展示。零余额与查询失败分别表示。
- 同一组动作放进一个 `section`，用连续的 `formDialog`。首项状态提示用 `subtitle`，如「领取已暂停，请先在官方 App 核对余额」。最后一个 `text` 用于点开查看的说明。必须立即看到的风险、错误和处理步骤放在可见状态或确认框里。
- 开关用 `toggleValue` 表达已生效的值。需要确认时，`description` 首行写摘要，后续行写范围、频率和副作用。开启、领取、移除和退出均保留明确确认。仅查询或改设置不返回 `accountChanged`。
- 账号管理可以用 `icon: "system"` 的操作组，包含添加账号的输入表单和切换、移除、退出等确认操作。宿主允许展开这类管理组。独立登录入口保持直接可用。

## 「我的」与站内页面

- `getState()` 返回 `{ status, components, entries? }`。已证实登录用 `signedIn`，明确无会话用 `signedOut`，网络错误或响应含义不明用 `unknown` 或向上报告请求错误，不能据此清空登录。不要为了渲染头像预取整个书架。
- `profileCard` 按 `PluginAccountProfile` 提供稳定 `id` 和真实的 `name`、`avatarUrl`、`subtitle`、`badge`、`details`，可空字段缺失时填 `null`。宿主负责布局、详情菜单和退出操作。
- 登录后按 `PluginAccountEntry` 顺序提供 `entries`。上例可返回 `[{ id: "shelf", label: "我的书架", icon: "books", target: "bookshelf" }]`。每项有稳定 ID、标题和唯一目标，`icon`、`count` 可选。显式 `[]` 隐藏个人快捷入口，省略时保留旧入口回退。旧 `categoryCollection` 与 `entries` 互斥。
- `navigation.bottom` 可省略，非 TV 底栏最多插入两个 `PluginBottomItem`。标签最多 8 个字符，图标为 `books/star/history`，`insertBefore` 填 `discover` 或 `profile`。`visibleWhen: "active"` 在激活后显示，未登录时由宿主引导登录。`"signedIn"` 仅在登录后显示。可见性不能代替权限校验。
- 个人栏目与底栏通过 `target` 匹配。上例的「我的书架」和「站内书架」共用 `bookshelf` 页面、分页与滚动位置。其余个人栏目打开独立子页。
- 打开栏目才按 `target` 分发 `getPage({ target, cursor, collectionId, pageSize })`。首屏返回发现 `document`，追加时按成对的 `cursor`、`collectionId` 返回 `append`。拒绝未知目标，区分已确认空列表和请求失败，会话过期用 `ctx.errors.raise("interaction_required")`。

## 升级与登录丢失排查

先区分上面两种模式。网页授权按[宿主绑定规则](../../../../packages/mg_read_node_runtime/src/plugin-account-binding.ts)复用，表单会话检查来源自己的恢复逻辑。

| 网页来源发生的变化 | 预期 |
| --- | --- |
| 插件升版、重构、同版本重新构建、改界面、调整读取项 ID 或顺序 | 沿用原资料。同步调用处的读取 ID，按正常发布流程升插件版本，保持 `account.version` 为 1 |
| 缩减同源 GET 范围 | 沿用资料并收窄授权。之后加回已移除的地址也要重新授权 |
| 更换插件 ID、开发加载与正式安装互换、更换登录网址、增加或更改 GET 地址（包括固定查询参数） | 不复用原授权。核对规范化后的完整网址，仅域名相同不够 |
| 旧版授权首次迁移 | 宿主用当前包或保留的同来源旧安装包核对原指纹，再检查权限范围。无法核验时重新授权，不执行旧代码或手工改写授权 |

升级后显示未登录，先用测试替身区分「未发出账号请求」与「站点明确判定失效」。前者核对生效包、渠道、声明和旧授权迁移，后者按站点结果处理。不要先清缓存、删资料或让用户重新发码。

## 按改动验证

- 用[番茄测试](../../../../plugins/sources/fanqie-novel/test/source.test.mjs)验证状态、书架分页和过期，用[喜马拉雅测试](../../../../plugins/sources/ximalaya-audio/test/member.test.mjs)验证表单、取消、重启恢复、单集授权和退出。使用临时数据和模拟响应，不向真实号码自动发码。
- 涉及授权时参考 [Runtime 账号测试](../../../../packages/mg_read_node_runtime/test/plugin-account.test.mjs)。保留同一临时数据根，旧包登录后关闭宿主，升级再冷启动。校验权限不变时复用原会话并向网站复核，扩权时不发送旧授权请求，退出后重启不能恢复。
- 涉及入口时参考[应用交互测试](../../../../test/features/source_account/source_account_test.dart)。检查未登录、登录、个人栏目与底栏共用目标、切源撤下旧视图和迟到响应、退出。单列真实登录和设备验证范围，匿名 CLI 结果仅证明已检查的公开链路。
- 会员页参考[组件交互测试](../../../../test/features/discovery/presentation/runtime_discovery_composite_components_test.dart)。检查查询时保留旧值且不重复提交、暂停提示与确认、展开说明和账号管理、窄屏放大后最后一项仍可点。网页型来源补测验证与登录分离、关闭窗口后刷新、会话过期、退出后私有内容不可见。
