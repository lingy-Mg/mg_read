import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/book/10/index.html",
  "routes": {
    "/book/10/index.html": "<h1>样书</h1><div class=\"action\"><a href=\"/Partlist/10/\">阅读</a></div>",
    "/Partlist/10/12.shtml": "<div class=\"content\">甲段<br>乙段<script>广告</script></div>",
    "/Partlist/10/": "<ul class=\"read\"><li><a href=\"/Partlist/10/12.shtml\">上篇</a></li></ul>"
  }
});
