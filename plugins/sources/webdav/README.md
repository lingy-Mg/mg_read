# WebDAV

在 MgRead 的数据源管理中导入 `org.mgread.webdav-1.0.1.mgplugin.js`，启用后进入「发现 → WebDAV」。

1. 点「连接 WebDAV」，填写要浏览的完整目录地址，例如 `https://nas.example.com/dav/书库/`。若服务提供网页地址和 WebDAV 地址，请使用后者。
2. 匿名目录可留空账号和密码。需登录时使用 [HTTP Basic](https://www.rfc-editor.org/rfc/rfc7617.html) 账号和密码，优先选择 HTTPS、只读账号和应用专用密码。
3. 点「测试并保存」。成功后关闭窗口，回到发现页点「打开书库」。连接会自动保存，重启后无需重填密码。

## 修改或清除密码

在「连接设置 → 编辑或断开连接」中，密码框始终留空。目录地址和账号不变时，留空可沿用原密码，输入新密码并通过连接测试后才会替换。换账号或目录时请重新输入密码。点「断开并清除本机连接」会删除本地配置和密钥。

首次读取 1.0.0 已保存的连接时会自动迁移。新版本用 AES-256-GCM 加密 `webdav.json`，自动登录所需的随机密钥保存在同一数据源目录的 `webdav.key` 中。**能同时读取这两个文件的人仍能还原密码**，请勿分享整个数据源目录。使用 HTTP 登录时，网络传输仍未加密。

## 文件显示方式

| 文件 | 打开方式 |
| --- | --- |
| TXT、TEXT、MD、Markdown | 每个文件一本书，按中文章回、Chapter 或 Markdown 标题拆分。支持 UTF-8、带 BOM 的 UTF-16 和 GB18030。 |
| JPG、JPEG、PNG、WebP、GIF | 同目录图片按文件名自然排序组成图册，例如 2 排在 10 前面。 |
| MP3、M4A、M4B、FLAC、WAV、AAC、OGG、Opus、WMA | 每个文件一条音频。 |
| MP4、M4V、MOV、MKV、WebM、AVI、TS、FLV、WMV | 每个文件一条视频。能否拖动进度取决于服务端的分段读取支持。 |

同名图片优先用作封面，其次使用目录里的 `cover` 或 `folder` 图片。搜索按文件名和图册名逐层查找，翻页可继续搜索后续目录。压缩包、EPUB 和 PDF 不在当前支持范围内。

数据源使用 [PROPFIND](https://www.rfc-editor.org/rfc/rfc4918.html#section-9.1) 列目录，使用 GET 读取文件。若地址返回重定向，请改填最终目录地址。切换连接后，原书架条目需要重新连回对应的目录和账号才能从服务器读取。
