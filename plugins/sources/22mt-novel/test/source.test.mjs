import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/demo/",
  "routes": {
    "/demo/": "<h1>样书</h1><div class=\"book_list2\"><a href=\"/demo/12/\">上篇</a></div>",
    "/demo/12/": "<article class=\"font_max\">甲段<br>乙段<script>广告</script></article>"
  }
});
