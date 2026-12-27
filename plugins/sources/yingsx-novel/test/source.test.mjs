import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/1_10/",
  "routes": {
    "/1_10/": "<h1>样书</h1><a href=\"/1_10_1/\">查看更多章节</a>",
    "/1_10/12.html": "<article id=\"nr\">甲段<br>乙段<script>广告</script></article>",
    "/1_10_1/": "<ul class=\"lb\"><li><a href=\"/1_10/12.html\">上篇</a></li></ul>"
  }
});
