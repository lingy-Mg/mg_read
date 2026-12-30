# 爱丽丝书屋数据源插件增量规则

状态：开发规范。根契约和上级真实数据源插件共享规则适用；本目录拥有爱丽丝书屋的请求、选择器、分页、
字段投影，以及供其他数据源复用的标准 artifact 构建器；不修改 Runtime、Flutter 或其他数据源行为。

- 请求、选择器、分类、搜索、详情、目录、正文或热门词解析变化后必须运行 `npm.cmd run test:live`。
- capability 日志记录阶段、稳定分支、计数/字节投影和唯一终态。
- 发现根页、子列表和追加在封面代理后按 UTF-8 JSON 字节压缩展示投影；保留作品、稳定身份、分页和封面，
  不修改详情缓存。预算测试使用有实际长度的 opaque 代理地址，不能只依赖短占位 URL。
- 新版官网使用 `/api/v1` 的访客接口。公开书号和章节号分别生成 `novel:book:` 与 `chapter:read:` 身份，内部
  `book_id` 只参与官网请求。分类用 `legacy-*` 的真实映射保留旧 target；新版稳定 ID 与旧站书号分离。
  旧书架作品只通过官网同源详情重定向定位新版作品，并保留请求中的作品 ID。刷新旧作品目录后使用新版章节号。
- 正文接口返回 `READER_TICKET_REQUIRED` 时，先核对作品目录中的章节身份及访客权限，再用共享 WebView
  正常打开官网阅读页。仅明确免费的章节可选择 `network:'source'` 匿名路由。串行导航与读取，只提取当前章节
  路由下官网已渲染的可见正文。仅规范化本站完整的 262 字符不可见标记，保留普通字符与未完整匹配的序列。
  导航超时、取消和能力不可用保留原始错误，不能统一报成无权访问。
- 分类与更新/字数/人气排序经 `filters` 组合 target 联动；先追加站点当前页的剩余作品，再按站点分页信息前进。
- Windows Debug 工作区直载只证明 development Runtime 行为，不能替代 Node 门禁或 Android
  packaged-plugin 安装验收。
- 使用 Cheerio 的工程把 css-what、domutils 和 parse5 的安全版本精确锁在 overrides。
  css-select 5 和 cheerio-select 2 仍从 domutils 读取 isTag。共享打包器从 domhandler 补回这一导出。
  测试若直接导入未打包的解析模块，需与现有 test 脚本一样预载 tools/selector-test.mjs。
  上游适配 domutils 4 后一起复查覆盖、打包器适配和测试预载。
