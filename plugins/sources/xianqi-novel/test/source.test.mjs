import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/book/10/",
  "routes": {
    "/book/10/": "<h1>样书</h1><a href=\"/book_10/all.html\">查看完整目录</a>",
    "/book_10/12.html": "<div id=\"chaptercontent\">甲段<br>乙段<script>广告</script><div id=\"content_tip\">广告</div></div>",
    "/book_10/all.html": "<div id=\"chapterlist\"><p><a href=\"/book_10/12.html\">上篇</a></p></div>"
  }
});
