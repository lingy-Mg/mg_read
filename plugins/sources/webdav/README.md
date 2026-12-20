# WebDAV

在 MgRead 的数据源管理中导入 `org.mgread.webdav-1.0.0.mgplugin.js`，启用后进入「发现 → WebDAV」。

1. 点「连接 WebDAV」，填写要浏览的完整目录地址，例如 `https://nas.example.com/dav/书库/`。若服务提供网页地址和 WebDAV 地址，请使用后者。
2. 匿名目录可留空账号和密码。需登录时使用 [HTTP Basic](https://www.rfc-editor.org/rfc/rfc7617.html) 账号和密码，优先选择 HTTPS、只读账号和应用专用密码。
3. 点「测试并连接」。成功后关闭窗口，回到发现页点「打开书库」。在「连接设置 → 编辑或断开连接」可换号、换目录或清除已保存的连接。

默认仅在本次运行中使用连接。**勾选「在此设备记住连接」会把密码明文写入本机数据源目录下的 `webdav.json`。** 使用 HTTP 登录时，网络中的账号和密码也没有传输加密保护。

## 文件显示方式

| 文件 | 打开方式 |
| --- | --- |
| TXT、TEXT、MD、Markdown | 每个文件一本书，按中文章回、Chapter 或 Markdown 标题拆分。支持 UTF-8、带 BOM 的 UTF-16 和 GB18030。 |
| JPG、JPEG、PNG、WebP、GIF | 同目录图片按文件名自然排序组成图册，例如 2 排在 10 前面。 |
| MP3、M4A、M4B、FLAC、WAV、AAC、OGG、Opus、WMA | 每个文件一条音频。 |
| MP4、M4V、MOV、MKV、WebM、AVI、TS、FLV、WMV | 每个文件一条视频。能否拖动进度取决于服务端的分段读取支持。 |

同名图片优先用作封面，其次使用目录里的 `cover` 或 `folder` 图片。搜索按文件名和图册名逐层查找，翻页可继续搜索后续目录。压缩包、EPUB 和 PDF 不在当前支持范围内。

数据源使用 [PROPFIND](https://www.rfc-editor.org/rfc/rfc4918.html#section-9.1) 列目录，使用 GET 读取文件。若地址返回重定向，请改填最终目录地址。切换连接后，原书架条目需要重新连回对应的目录和账号才能从服务器读取。
