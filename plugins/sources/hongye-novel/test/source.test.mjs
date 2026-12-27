import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/shuzhai/10/",
  "routes": {
    "/shuzhai/10/": "<h1>样书</h1><div id=\"list\"><dl><dd><a href=\"/shuzhai/10/12.html\">上篇</a></dd></dl></div>",
    "/shuzhai/10/12.html": "<div id=\"content\">甲段<br>乙段<script>广告</script></div>"
  }
});
