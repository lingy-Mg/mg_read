# 源仓库小说与漫画迁移记录（2026-12-27）

从[源仓库](https://www.yck2027.vip/yuedu/shuyuan/index.html)的最新、下载、漫画和图源列表读取 1,000 条记录，按条目 ID 去重后共 772 条。
其中 81 条与本地站点或名称匹配，30 条已迁移，661 条跳过。查阅了 186 条规则，其余多为列表初筛。只参考公开地址、字段与页面结构，未执行下载规则中的脚本。

- 以近期更新和累计下载量筛选，再验证公开阅读能力。22 条的列表日期在近两个月内，另有 8 条为累计下载较高的较早条目。日期按采集时的列表原文保留。站点未提供近期下载增量和独立使用人数。
- 对比本地 73 个已有 Node 工程的插件 ID、名称和主机名，合并常用 www、m、wap 前缀，另核对已知别名与原生来源。30 个新源彼此及与本地均未发现重复。开心文学网和久久漫画采用实际跳转后的站点。
- 新插件版本均为 1.0.0，含 20 个小说源和 10 个漫画源。6 个带 R18 标记。支持发现、搜索、详情、目录和公开内容。各工程的类型检查、离线测试和确定性打包均通过。共享代码在构建时内联到单文件。
- 完整合集 SHA-256 为 `074f9d89987feefe85ec5d4182ed56b49d9aa6d63847faad93dc6ce918a60638`。两次打包一致，逐项核对了版本、类型、标记、字节数、SHA-256 和已构建的单文件。

## 阅读验证

Windows 正式版 0.15.40+564 的 `--source-check` 抽检通过 30/30，发现、搜索、详情与目录均有结果，抽查小说 57 章和漫画 30 话。
正式版资源检查按源汇总，29 个源封面通过，琦书屋跳过封面，10 个漫画源均取到页图。正式版未逐页面验证所有封面或逐张下载所有页图。

固定 Node 26.10.0 联网快测有 25 个通过、4 个部分通过、1 个失败。看小说网、琦书屋、VIP中文小说网和影书小说有部分页面没有可用封面，正文抽样通过。
吉米小说网中间章节曾返回空正文，正式版的三章均有内容。漫画库首次有两张页图请求失败，复测通过，加载较慢。漫画页图共通过 81 次分位置抽查。未测试 Android，音视频不适用。

表中“目录”为正式版所选作品的章节数。“正式版内容”按首、中、末去重列出正文字符数或漫画页数。封面为 Node 依次抽查发现首页、发现续页、搜索、详情的结果，✓ 表示抽到可用图片，缺表示该页未提供可用封面，– 表示无此项。页图列为通过数与抽查数。快测中断的项目标为未测。

## 小说

| 插件 | 源仓库 | 日期 | 累计下载 | 站点 | 目录 | 正式版内容 | Node | 封面 | 页图 |
| --- | --- | --- | ---: | --- | ---: | --- | --- | --- | --- |
| [墨坛文学网](./22mt-novel/src/index.mts) | [5607](https://www.yck2027.vip/yuedu/shuyuan/content/id/5607.html) | 2024/08/26 | 182,385 | www.22mt.net | 397 | 6419 / 1215 / 1211 | ✓ | ✓ ✓ ✓ ✓ | – |
| [顶点小说](./xsbook-novel/src/index.mts) | [8043](https://www.yck2027.vip/yuedu/shuyuan/content/id/8043.html) | 11/01 02:53 | 42,249 | www.xsbook.org | 2169 | 2307 / 4213 / 5215 | ✓ | ✓ ✓ ✓ ✓ | – |
| [搬山人小说网 R18](./banshanren-novel/src/index.mts) | [8050](https://www.yck2027.vip/yuedu/shuyuan/content/id/8050.html) | 11/04 14:23 | 40,480 | www.banshanren.com | 157 | 8339 / 15955 / 13735 | ✓ | ✓ ✓ ✓ ✓ | – |
| [格格党](./geged-novel/src/index.mts) | [8141](https://www.yck2027.vip/yuedu/shuyuan/content/id/8141.html) | 11/20 16:17 | 26,356 | www.geged.org | 125 | 3395 / 6290 / 21 | ✓ | ✓ ✓ ✓ ✓ | – |
| [去读书](./quduwx-novel/src/index.mts) | [8139](https://www.yck2027.vip/yuedu/shuyuan/content/id/8139.html) | 11/20 16:16 | 24,631 | www.quduwx.net | 6026 | 3433 / 2229 / 270 | ✓ | ✓ ✓ ✓ ✓ | – |
| [笔趣阁555](./biquge555-novel/src/index.mts) | [8351](https://www.yck2027.vip/yuedu/shuyuan/content/id/8351.html) | 12/10 07:02 | 17,135 | www.biquge555.net | 691 | 908 / 2880 / 8063 | ✓ | ✓ ✓ ✓ ✓ | – |
| [51小说网](./51ss-novel/src/index.mts) | [8349](https://www.yck2027.vip/yuedu/shuyuan/content/id/8349.html) | 12/10 06:57 | 15,524 | www.51ss.com | 1 | 1039 | ✓ | ✓ ✓ ✓ ✓ | – |
| [看小说网](./kanxiaoshuo-novel/src/index.mts) | [8348](https://www.yck2027.vip/yuedu/shuyuan/content/id/8348.html) | 12/10 06:54 | 15,115 | www.kanxiaoshuo.org | 423 | 2769 / 2901 / 3469 | 部分 | ✓ 缺 缺 缺 | – |
| [VIP中文小说网](./xvipxs-novel/src/index.mts) | [8378](https://www.yck2027.vip/yuedu/shuyuan/content/id/8378.html) | 12/11 01:24 | 14,654 | www.xvipxs.net | 1582 | 773 / 2258 / 284 | 部分 | ✓ ✓ ✓ 缺 | – |
| [红叶书斋](./hongye-novel/src/index.mts) | [8435](https://www.yck2027.vip/yuedu/shuyuan/content/id/8435.html) | 12/13 18:46 | 13,437 | hongyebookzhai.com | 1195 | 91 / 3205 / 3284 | ✓ | ✓ ✓ ✓ ✓ | – |
| [言情小说阁](./xianqi-novel/src/index.mts) | [8328](https://www.yck2027.vip/yuedu/shuyuan/content/id/8328.html) | 12/09 15:59 | 12,493 | m.xianqihaotianmi.org | 910 | 3206 / 6661 / 7047 | ✓ | ✓ ✓ ✓ ✓ | – |
| [开心文学网](./kxdu-novel/src/index.mts) | [8481](https://www.yck2027.vip/yuedu/shuyuan/content/id/8481.html) | 12/18 20:22 | 10,471 | www.kxdu.net | 12981 | 2817 / 2312 / 2028 | ✓ | ✓ ✓ ✓ ✓ | – |
| [经典书库](./jingdianbook-novel/src/index.mts) | [8287](https://www.yck2027.vip/yuedu/shuyuan/content/id/8287.html) | 12/08 05:08 | 8,041 | www.jingdianbook.com | 11 | 2405 / 2402 / 1908 | ✓ | ✓ ✓ ✓ ✓ | – |
| [努努书坊](./nunubook-novel/src/index.mts) | [8219](https://www.yck2027.vip/yuedu/shuyuan/content/id/8219.html) | 12/06 07:26 | 7,764 | www.nunubook.com | 755 | 801 / 3282 / 6352 | ✓ | ✓ ✓ ✓ ✓ | – |
| [吉米小说网 R18](./jimixs-novel/src/index.mts) | [8222](https://www.yck2027.vip/yuedu/shuyuan/content/id/8222.html) | 12/06 08:36 | 7,654 | www.jimixs2.com | 119 | 4572 / 4565 / 1076 | 失败 | 未测 | – |
| [88小说网](./88xiaoshuo-novel/src/index.mts) | [8245](https://www.yck2027.vip/yuedu/shuyuan/content/id/8245.html) | 12/07 06:44 | 7,327 | m.88xiaoshuo.net | 318 | 2089 / 2096 / 1479 | ✓ | ✓ ✓ ✓ ✓ | – |
| [追书网](./zhuishu-novel/src/index.mts) | [8248](https://www.yck2027.vip/yuedu/shuyuan/content/id/8248.html) | 12/07 07:57 | 7,235 | www.zhuishu.com | 244 | 3659 / 4662 / 2027 | ✓ | ✓ ✓ ✓ ✓ | – |
| [可阅文学](./kepub-novel/src/index.mts) | [8255](https://www.yck2027.vip/yuedu/shuyuan/content/id/8255.html) | 12/07 12:19 | 6,694 | www.kepub.net | 101 | 754 / 200 / 174 | ✓ | ✓ ✓ ✓ ✓ | – |
| [琦书屋 R18](./7shuwu-novel/src/index.mts) | [8485](https://www.yck2027.vip/yuedu/shuyuan/content/id/8485.html) | 5天前 | 6,277 | www.7shuwu.org | 2 | 1187 / 1181 | 部分 | 缺 缺 缺 缺 | – |
| [影书小说](./yingsx-novel/src/index.mts) | [8504](https://www.yck2027.vip/yuedu/shuyuan/content/id/8504.html) | 1天前 | 2,625 | wap.yingsx.com | 910 | 2583 / 6028 / 6422 | 部分 | ✓ ✓ ✓ 缺 | – |

## 漫画

| 插件 | 源仓库 | 日期 | 累计下载 | 站点 | 目录 | 正式版内容 | Node | 封面 | 页图 |
| --- | --- | --- | ---: | --- | ---: | --- | --- | --- | --- |
| [漫小肆（久久漫画） R18](./jjmhw-manga/src/index.mts) | [6923](https://www.yck2027.vip/yuedu/shuyuan/content/id/6923.html) | 02/05 13:41 | 119,372 | www.jjmhw14.com | 71 | 279 / 212 / 189 | ✓ | ✓ ✓ ✓ ✓ | 9/9 |
| [漫画屋](./mhua5-manga/src/index.mts) | [4446](https://www.yck2027.vip/yuedu/shuyuan/content/id/4446.html) | 2024/05/24 | 96,458 | www.mhua5.com | 1270 | 10 / 11 / 1 | ✓ | ✓ ✓ ✓ ✓ | 7/7 |
| [看漫画](./kanman-manga/src/index.mts) | [4704](https://www.yck2027.vip/yuedu/shuyuan/content/id/4704.html) | 2024/05/24 | 94,219 | m.kanman.com | 49 | 61 / 20 / 1 | ✓ | ✓ ✓ ✓ ✓ | 7/7 |
| [知音漫客](./zymk-manga/src/index.mts) | [2112](https://www.yck2027.vip/yuedu/shuyuan/content/id/2112.html) | 2023/09/04 | 79,220 | m.zymk.cn | 82 | 43 / 33 / 1 | ✓ | ✓ ✓ ✓ ✓ | 7/7 |
| [TIBIU漫画 R18](./tibiu-manga/src/index.mts) | [7267](https://www.yck2027.vip/yuedu/shuyuan/content/id/7267.html) | 05/18 16:49 | 69,106 | comic.tibiu.net | 69 | 62 / 55 / 56 | ✓ | ✓ – ✓ ✓ | 9/9 |
| [图库漫画](./tuku-manga/src/index.mts) | [7373](https://www.yck2027.vip/yuedu/shuyuan/content/id/7373.html) | 06/01 21:41 | 59,590 | www.tuku.cc | 523 | 193 / 20 / 20 | ✓ | ✓ ✓ ✓ ✓ | 9/9 |
| [再漫画](./zaimanhua-manga/src/index.mts) | [7777](https://www.yck2027.vip/yuedu/shuyuan/content/id/7777.html) | 09/01 10:06 | 45,739 | manhua.zaimanhua.com | 9 | 13 / 9 / 14 | ✓ | ✓ – ✓ ✓ | 9/9 |
| [快看漫画](./kuaikan-manga/src/index.mts) | [8356](https://www.yck2027.vip/yuedu/shuyuan/content/id/8356.html) | 12/10 08:57 | 15,965 | www.kuaikanmanhua.com | 113 | 2 / 2 / 2 | ✓ | ✓ ✓ ✓ ✓ | 6/6 |
| [漫画库 R18](./manhuaku-manga/src/index.mts) | [8344](https://www.yck2027.vip/yuedu/shuyuan/content/id/8344.html) | 12/10 06:43 | 15,444 | www.manhuaku.com.cn | 55 | 145 / 27 / 24 | ✓ | ✓ ✓ ✓ ✓ | 9/9 |
| [松子漫画](./songzi-manga/src/index.mts) | [8384](https://www.yck2027.vip/yuedu/shuyuan/content/id/8384.html) | 12/11 03:25 | 15,231 | songzimanhua.com | 600 | 159 / 52 / 69 | ✓ | ✓ ✓ ✓ ✓ | 9/9 |
