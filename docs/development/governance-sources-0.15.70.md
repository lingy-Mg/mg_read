# 0.15.70 数据源离线验收明细

基于 Git 跟踪的 `plugins/sources` 清单，用修改后的 Node Runtime 公开 `readPluginProject` / `parsePluginSingleFile` 复核元数据、入口或单文件容器。104 个工程都有锁文件、构建入口和本地开发依赖，产物模式均为 `single-file`，入口均为 `dist/index.mjs`。另有 1 个直接编辑的 `source-v1` 单文件。105 个 JavaScript 来源的 ID 互不重复，均有有效的简介与主页声明，维护状态显式或缺省为 `available`。表中的 origin 仅保留协议和主机，取自来源声明，未联网确认。

按声明拆分为单一小说 41、漫画 23、视频 30、音频 9，混合类型 2。表中目录相对于 `plugins/sources/`。离线列为各引擎通过的测试数量，两列验证同一批行为。

- 使用仓库固定 Node 26.10.0、npm 11.19.1 与 Bun 1.4.4。仓库根执行 `node tools/check_source_runtime_compatibility.mjs --engine=both --concurrency=4 --report=tmp/governance/sources`。按每个工程声明先构建，再分别执行 `scripts.test` 中的离线测试文件。104/104 个工程构建、Node 和 Bun 离线测试均退出 0，Node 通过 569 项，Bun 通过 569 项。调度器实测耗时 208.929 秒。另用固定 Node 调用各工程本地 TypeScript 的 `tsc -p tsconfig.json --noEmit`，104/104 个通过。
- 单文件执行 `node --test plugins/sources/test/hgeme.test.mjs`，通过 15 项。Source API 的 `tsc -p packages/mg_read_source_api/tsconfig.json` 及测试库的 `npm.cmd test` 通过，测试库 40/40。
- 全部来源的在线状态均为 `partial`。未执行快速检查、主程序 EXE 实际检查或真实站点测试。线上取样为 0。发现根页、子列表、搜索及详情的封面，目录、正文、漫画图、音频、视频/HLS、播放器首帧，登录、重启与升级后的会话、退出等适用项均未在线验证。该表记录离线用例和声明，不承诺站点可用或平台全链路。

| 目录或文件 | pluginId | 版本 | 类型 | origin | Node | Bun |
| --- | --- | --- | --- | --- | ---: | ---: |
| `22mt-novel` | `org.mgread.22mt-novel` | 1.0.1 | novel | `http://www.22mt.net` | 2 | 2 |
| `35ge-info` | `org.mgread.35ge-info` | 1.0.7 | novel | `http://www.35ge.info` | 4 | 4 |
| `4khd-photo` | `org.mgread.4khd-photo` | 1.0.6 | manga | `https://feza.uuss.uk` | 6 | 6 |
| `51ss-novel` | `org.mgread.51ss-novel` | 1.0.1 | novel | `https://www.51ss.com` | 2 | 2 |
| `66manhua-cc` | `org.mgread.66manhua-cc` | 1.0.11 | manga | `https://66manhua.ua` | 3 | 3 |
| `7shuwu-novel` | `org.mgread.7shuwu-novel` | 1.0.1 | novel | `https://www.7shuwu.org` | 2 | 2 |
| `88xiaoshuo-novel` | `org.mgread.88xiaoshuo-novel` | 1.0.1 | novel | `https://m.88xiaoshuo.net` | 2 | 2 |
| `ai-duanju` | `org.mgread.ai-duanju` | 1.0.5 | video | `https://www.mrds.com` | 3 | 3 |
| `aijjxs-novel` | `org.mgread.aijjxs-novel` | 1.0.2 | novel | `https://www.aijjxs.com` | 13 | 13 |
| `aisishuwu` | `org.mgread.aisishuwu` | 0.2.26 | novel | `https://www.alicesw.com` | 52 | 52 |
| `banshanren-novel` | `org.mgread.banshanren-novel` | 1.0.2 | novel | `https://www.banshanren.com` | 2 | 2 |
| `baozimh-com` | `org.mgread.baozimh-com` | 1.0.12 | manga | `https://www.baozimh.com` | 7 | 7 |
| `bilibili-audio` | `org.mgread.bilibili-audio` | 1.0.4 | audio | `https://www.bilibili.com` | 5 | 5 |
| `bilibili-video` | `org.mgread.bilibili-video` | 1.0.0 | video | `https://www.bilibili.com` | 7 | 7 |
| `biquge555-novel` | `org.mgread.biquge555-novel` | 1.0.1 | novel | `https://www.biquge555.net` | 2 | 2 |
| `bz777777777-comv3` | `org.mgread.bz777777777-comv3` | 3.0.7 | novel | `https://www.bz777777777.com` | 3 | 3 |
| `comicbox-comic` | `org.mgread.comicbox-comic` | 1.0.3 | manga | `https://www.comicbox.xyz` | 3 | 3 |
| `cupfox-video` | `org.mgread.cupfox-video` | 1.0.3 | video | `https://www.cupfox.in` | 2 | 2 |
| `deqi-novel` | `org.mgread.deqi-novel` | 1.0.4 | novel | `https://www.deqixss.com` | 2 | 2 |
| `diyibanzhu-me` | `org.mgread.diyibanzhu-me` | 2.0.11 | novel | `https://m.diyibanzhu.me` | 7 | 7 |
| `douyinxiaoshuo-biquge` | `org.mgread.douyinxiaoshuo-biquge` | 1.0.6 | novel | `https://m.douyinxs.com` | 4 | 4 |
| `elkoparts-net` | `org.mgread.elkoparts-net` | 0.1.6 | novel | `http://www.elkoparts.net` | 4 | 4 |
| `fanqie-novel` | `org.mgread.fanqie-novel` | 1.0.11 | novel | `https://fanqienovel.com` | 12 | 12 |
| `fanshu-anime` | `org.mgread.fanshu-anime` | 1.0.9 | video | `https://yoapp.bytegooty.com` | 3 | 3 |
| `gdpm-10k-video` | `org.mgread.gdpm-10k-video` | 1.0.6 | video | `https://gdpm.kpyaqxe.com` | 3 | 3 |
| `geged-novel` | `org.mgread.geged-novel` | 1.0.1 | novel | `https://www.geged.org` | 2 | 2 |
| `haohao-audio` | `org.mgread.haohao-audio` | 1.0.2 | audio | `https://api-preview.toulaopao.cc` | 8 | 8 |
| `hongye-novel` | `org.mgread.hongye-novel` | 1.0.1 | novel | `https://hongyebookzhai.com` | 2 | 2 |
| `hsck-video-2` | `org.mgread.hsck-video-2` | 1.0.4 | video | `https://hsck123.25img.com` | 4 | 4 |
| `hsck-video-3` | `org.mgread.hsck-video-3` | 1.0.4 | video | `https://hsck4.26img.com` | 4 | 4 |
| `hsck-video` | `org.mgread.hsck-video` | 1.0.5 | video | `https://hsck.la` | 3 | 3 |
| `huangdou-duanju` | `org.mgread.huangdou-duanju` | 1.0.4 | video | `https://xqjzvcvt.top` | 2 | 2 |
| `i275-audio` | `org.mgread.i275-audio` | 1.0.7 | audio | `https://m.i275.com` | 6 | 6 |
| `ixdzs-novel` | `org.mgread.ixdzs-novel` | 1.0.1 | novel | `https://ixdzs8.com` | 7 | 7 |
| `jimixs-novel` | `org.mgread.jimixs-novel` | 1.0.1 | novel | `http://www.jimixs2.com` | 2 | 2 |
| `jingdianbook-novel` | `org.mgread.jingdianbook-novel` | 1.0.1 | novel | `https://www.jingdianbook.com` | 2 | 2 |
| `jinpai-video` | `org.mgread.jinpai-video` | 1.1.5 | video | `https://www.vv3nwjk.com` | 3 | 3 |
| `jjmhw-manga` | `org.mgread.jjmhw-manga` | 1.0.1 | manga | `https://www.jjmhw14.com` | 2 | 2 |
| `jjwxc-novel` | `org.mgread.jjwxc-novel` | 1.0.1 | novel | `https://m.jjwxc.net` | 10 | 10 |
| `jmcomic` | `org.mgread.jmcomic` | 1.0.5 | manga | `https://18comic.vip` | 3 | 3 |
| `juzi-tv` | `org.mgread.juzi-tv` | 1.1.6 | video | `https://55.app` | 8 | 8 |
| `kanman-manga` | `org.mgread.kanman-manga` | 1.0.1 | manga | `https://m.kanman.com` | 2 | 2 |
| `kanxiaoshuo-novel` | `org.mgread.kanxiaoshuo-novel` | 1.0.1 | novel | `https://www.kanxiaoshuo.org` | 2 | 2 |
| `kepub-novel` | `org.mgread.kepub-novel` | 1.0.1 | novel | `https://www.kepub.net` | 2 | 2 |
| `kuaikan-manga` | `org.mgread.kuaikan-manga` | 1.0.1 | manga | `https://www.kuaikanmanhua.com` | 2 | 2 |
| `kxdu-novel` | `org.mgread.kxdu-novel` | 1.0.1 | novel | `https://www.kxdu.net` | 2 | 2 |
| `maitian-video` | `org.mgread.maitian-video` | 1.0.3 | video | `https://www.mtyy7.com` | 3 | 3 |
| `manhuagui-com` | `org.mgread.manhuagui-com` | 0.1.5 | manga | `https://www.manhuagui.com` | 4 | 4 |
| `manhuaku-manga` | `org.mgread.manhuaku-manga` | 1.0.1 | manga | `https://www.manhuaku.com.cn` | 2 | 2 |
| `manju-huolong` | `org.mgread.manju-huolong` | 1.0.2 | video | `https://api.999888456.xyz` | 3 | 3 |
| `manju-qimao` | `org.mgread.manju-qimao` | 1.0.3 | video | `https://api.999888456.xyz` | 3 | 3 |
| `manwa-comic` | `org.mgread.manwa-comic` | 1.0.6 | manga | `https://manwamu.cc` | 7 | 7 |
| `md-video` | `org.mgread.md-video` | 1.0.3 | video | `http://mdav.pw` | 3 | 3 |
| `md18-video` | `org.mgread.md18-video` | 1.0.5 | video | `https://18md.me` | 2 | 2 |
| `mhua5-manga` | `org.mgread.mhua5-manga` | 1.0.1 | manga | `https://www.mhua5.com` | 2 | 2 |
| `midu-novel` | `org.mgread.midu-novel` | 1.0.4 | novel | `https://m.midukanshu.com` | 3 | 3 |
| `mifun-video` | `org.mgread.mifun-video` | 1.0.10 | video | `https://getcf.mymifun.com` | 5 | 5 |
| `ncat-video` | `org.mgread.ncat-video` | 1.0.4 | video | `https://www.ncat21.com` | 3 | 3 |
| `nunubook-novel` | `org.mgread.nunubook-novel` | 1.0.1 | novel | `https://www.nunubook.com` | 2 | 2 |
| `p5hanman` | `org.mgread.p5hanman` | 1.0.8 | manga | `https://www.4p5mha.work` | 5 | 5 |
| `qimao-novel` | `org.mgread.qimao-novel` | 1.0.1 | novel | `https://www.qimao.com` | 6 | 6 |
| `qingting-radio` | `org.mgread.qingting-radio` | 1.0.4 | audio | `https://www.qtfm.cn` | 3 | 3 |
| `quanben-novel` | `org.mgread.quanben-novel` | 1.0.1 | novel | `https://www.quanben.io` | 9 | 9 |
| `quduwx-novel` | `org.mgread.quduwx-novel` | 1.0.1 | novel | `http://www.quduwx.net` | 2 | 2 |
| `rehanman-com` | `org.mgread.rehanman` | 1.0.9 | manga | `https://rehanman.com` | 4 | 4 |
| `sebo-live` | `org.mgread.sebo-live` | 1.0.3 | video | `http://api.hclyz.com` | 2 | 2 |
| `shiyin-audio` | `org.mgread.shiyin-audio` | 1.0.2 | audio | `https://api.365ting.com` | 11 | 11 |
| `shudugu` | `org.mgread.shudugu` | 0.1.13 | novel | `https://www.suduguu.com` | 8 | 8 |
| `shukuge-365` | `org.mgread.shukuge-365` | 1.0.9 | novel | `http://www.shukuge.com` | 4 | 4 |
| `shuqi-novel` | `org.mgread.shuqi-novel` | 1.0.2 | novel | `https://www.shuqi.com` | 9 | 9 |
| `snxsw-novel` | `org.mgread.snxsw-novel` | 1.0.1 | novel | `https://www.snxsw.com` | 9 | 9 |
| `songzi-manga` | `org.mgread.songzi-manga` | 1.0.1 | manga | `https://songzimanhua.com` | 2 | 2 |
| `tatays-novel` | `org.mgread.tatays-novel` | 1.0.5 | novel | `https://www.tatays.com` | 2 | 2 |
| `tibiu-manga` | `org.mgread.tibiu-manga` | 1.0.1 | manga | `https://comic.tibiu.net` | 2 | 2 |
| `tingchina-audio` | `org.mgread.tingchina-audio` | 1.1.1 | audio | `https://www.i275.com` | 4 | 4 |
| `tuku-manga` | `org.mgread.tuku-manga` | 1.0.1 | manga | `https://www.tuku.cc` | 2 | 2 |
| `uaa-audio` | `org.mgread.uaa-audio` | 1.0.5 | audio | `https://www.uaa.com` | 5 | 5 |
| `uaa-comic` | `org.mgread.uaa-comic` | 1.0.5 | manga | `https://www.uaa.com` | 5 | 5 |
| `uaa-novel` | `org.mgread.uaa-novel` | 1.0.2 | novel | `https://www.uaa.com` | 8 | 8 |
| `uaa-video` | `org.mgread.uaa-video` | 1.0.4 | video | `https://www.uaa.com` | 3 | 3 |
| `wangyougu` | `org.mgread.wangyougu` | 1.0.6 | video | `https://wangyougu.net` | 10 | 10 |
| `wanou-wangpan` | `org.mgread.wanou-wangpan` | 1.0.7 | video | `https://www.wogg.net` | 3 | 3 |
| `webdav` | `org.mgread.webdav` | 1.0.3 | novel、manga、audio、video | `https://www.webdav.org` | 12 | 12 |
| `wnacg-comic` | `org.mgread.wnacg-comic` | 1.0.2 | manga | `https://www.wnacg.com` | 10 | 10 |
| `wooyun-video` | `org.mgread.wooyun-video` | 1.0.5 | video | `https://wooyun.tv` | 2 | 2 |
| `xchina-photo` | `org.mgread.xchina-photo` | 1.0.7 | manga、novel、video | `https://xchina01.com` | 11 | 11 |
| `xianqi-novel` | `org.mgread.xianqi-novel` | 1.0.1 | novel | `http://m.xianqihaotianmi.org` | 2 | 2 |
| `xiaowei-duanju` | `org.mgread.xiaowei-duanju` | 1.0.4 | video | `https://api.drama.9ddm.com` | 2 | 2 |
| `xiezhenji` | `org.mgread.xiezhenji` | 1.0.9 | manga | `https://xx.knit.bid` | 2 | 2 |
| `xiezhenji2` | `org.mgread.xiezhenji2` | 1.0.10 | manga | `https://cosplaytele.com` | 2 | 2 |
| `ximalaya-audio` | `org.mgread.ximalaya-audio` | 1.3.1 | audio | `https://www.ximalaya.com` | 42 | 42 |
| `xingya-duanju` | `org.mgread.xingya-duanju` | 1.0.3 | video | `https://app.whjzjx.cn` | 3 | 3 |
| `xsbook-novel` | `org.mgread.xsbook-novel` | 1.0.1 | novel | `http://www.xsbook.org` | 2 | 2 |
| `xtyxsw-org` | `org.mgread.xtyxsw-org` | 1.0.7 | novel | `https://www.xtyxsw.org` | 8 | 8 |
| `xvipxs-novel` | `org.mgread.xvipxs-novel` | 1.0.1 | novel | `http://www.xvipxs.net` | 2 | 2 |
| `yelive-live` | `org.mgread.yelive-live` | 1.0.5 | video | `https://zh.yelive.tv` | 5 | 5 |
| `yinghuadongman` | `org.mgread.yinghuadongman` | 0.1.16 | video | `https://www.yinhuadm.xyz` | 16 | 16 |
| `yingsx-novel` | `org.mgread.yingsx-novel` | 1.0.1 | novel | `https://wap.yingsx.com` | 2 | 2 |
| `yongle-video` | `org.mgread.yongle-video` | 1.0.4 | video | `https://ylsp.tv` | 2 | 2 |
| `yueting-audio` | `org.mgread.yueting-audio` | 1.0.13 | audio | `https://tingyoufm.com` | 10 | 10 |
| `zaimanhua-manga` | `org.mgread.zaimanhua-manga` | 1.0.1 | manga | `https://manhua.zaimanhua.com` | 2 | 2 |
| `zhi35-iptv` | `org.mgread.zhi35-iptv` | 1.0.3 | video | `https://github.com` | 35 | 35 |
| `zhuishu-novel` | `org.mgread.zhuishu-novel` | 1.0.1 | novel | `https://www.zhuishu.com` | 2 | 2 |
| `zymk-manga` | `org.mgread.zymk-manga` | 1.0.1 | manga | `https://m.zymk.cn` | 2 | 2 |
| `hgeme.mgplugin.js` | `org.mgread.hgeme` | 1.0.13 | video | `https://www.hgeme.com` | 15 | 未测 |

## 独立原生参考、示例及发布副本

- `plugins/sources/aisishuwu-native` 的本地规则将其标作测试参考。按 `tools/package.ps1` 的生成定义，`org.mgread.aisishuwu.native` 0.3.3 为 ABI 3 的小说归档，origin 为 `https://www.alicesw.com`。在该目录执行 `cargo test --locked`，8/8 通过。另用现有 0.3.3 包和实际 Windows 管道验证首次安装、状态变更和卸载。未重新打包，未执行原生站点内容调用或验证 Android SO 加载。
- `plugins/examples/bilibili-audio.mgplugin.js` 的 `org.mgread.example.bilibili-audio` 0.1.1 是音频示例，origin 为 `https://www.bilibili.com`，单文件解析通过，未调用示例。
- `plugins/shujuyuan/org.mgread.baozimh-com-1.0.11.mgplugin.js` 是 `org.mgread.baozimh-com` 1.0.11 的 v2 既有漫画归档，单文件解析通过。该副本单列，不计入源码来源数。
- `plugins/serial-reader` 提供构建期共用阅读逻辑与契约夹具，作为相应工程的依赖随离线用例验证。遗留未跟踪的 `node_modules` 和 `artifacts` 目录不纳入来源数，也未清理。
