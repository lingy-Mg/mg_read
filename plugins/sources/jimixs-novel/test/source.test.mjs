import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/ebook/10.html",
  "routes": {
    "/ebook/10.html": "<h1>样书</h1><div id=\"ml\"><div class=\"list-item\"><a href=\"/chapter/10_12.html\">上篇</a></div></div>",
    "/chapter/10_12.html": "<div class=\"content\">甲段<br>乙段<script>广告</script></div><a href=\"/chapter/10_13.html\">下一章</a>"
  }
});
