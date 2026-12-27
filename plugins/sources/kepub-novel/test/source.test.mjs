import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/book/10",
  "routes": {
    "/book/10": "<h1>样书</h1><ul class=\"chapter-list\"><li><a href=\"/book/10/12\">上篇</a></li></ul>",
    "/book/10/12": "<div id=\"content\">甲段<br>乙段<script>广告</script></div>"
  }
});
