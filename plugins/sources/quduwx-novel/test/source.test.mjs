import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/html/1/10/",
  "routes": {
    "/html/1/10/": "<h1>《样书》作者：甲</h1><ul class=\"chapters\"><li><a href=\"/html/1/10/12.html\">上篇</a></li></ul>",
    "/html/1/10/12.html": "<div id=\"acontent\">甲段<br>乙段<script>广告</script></div>"
  }
});
