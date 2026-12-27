import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/book/10/",
  "routes": {
    "/book/10/": "<div class=\"cataloginfo\"><h3>样书</h3></div><ul class=\"infolink\"><li><a href=\"/1/10/\">章节目录</a></li></ul>",
    "/1/10/12.html": "<div id=\"content\">甲段<br>乙段<script>广告</script></div>",
    "/1/10/": "<ul class=\"chapters\"><li><a href=\"/1/10/12.html\">上篇</a></li></ul>"
  }
});
