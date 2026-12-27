import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/book/10/",
  "routes": {
    "/book/10/": "<h1>样书</h1><div id=\"list\"><div class=\"book-info-main\"><a href=\"/book/10/12.html\">上篇</a></div></div>",
    "/book/10/12.html": "<div id=\"content\">甲段<br>乙段<script>广告</script></div>"
  }
});
