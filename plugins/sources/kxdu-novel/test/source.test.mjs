import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/book/10/",
  "routes": {
    "/book/10/": "<h1>样书</h1><a name=\"chapters\"></a><ul><li><a href=\"/reader/10/12.html\">上篇</a></li></ul>",
    "/reader/10/12.html": "<div id=\"content\">甲段<br>乙段<script>广告</script></div>"
  }
});
