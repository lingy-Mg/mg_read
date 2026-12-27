import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/info/10.html",
  "routes": {
    "/info/10.html": "<span style=\"font-size:20px\">样书</span><a class=\"btnlink\" href=\"/book/10/\">阅读</a>",
    "/book/10/12.html": "<div id=\"acontent\">甲段<br>乙段<script>广告</script></div>",
    "/book/10/": "<dl class=\"index\"><dd><a href=\"/book/10/12.html\">上篇</a></dd></dl>"
  }
});
