import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/1_10/",
  "routes": {
    "/1_10/": "<h1>样书</h1><div id=\"list\"><dl><a href=\"/1_10/12.html\">上篇</a><a href=\"/1_10/12.html\">上篇</a></dl></div>",
    "/1_10/12.html": "<div id=\"chaptercontent\">甲段<br>乙段<script>广告</script></div><a href=\"12_2.html\">下一页</a>",
    "/1_10/12_2.html": "<div id=\"chaptercontent\">丙段</div><a href=\"13.html\">下一章</a>"
  },
  "text": "甲段\n乙段\n丙段"
});
