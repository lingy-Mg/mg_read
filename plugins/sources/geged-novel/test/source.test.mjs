import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/shu/10/",
  "routes": {
    "/shu/10/": "<h1>样书</h1><ul id=\"ul_all_chapters\"><li><a href=\"/read/10/12.html\">上篇</a></li></ul>",
    "/read/10/12.html": "<article id=\"article\">甲段<br>乙段<script>广告</script></article>"
  }
});
