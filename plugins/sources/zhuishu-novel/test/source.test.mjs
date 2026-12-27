import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/id10/",
  "routes": {
    "/id10/": "<h1>样书</h1><div class=\"book_list2\"><a href=\"/id10/12.html\">上篇</a></div><div class=\"pagination\"><a class=\"page-link\">1/2</a></div>",
    "/id10/12.html": "<article class=\"font_max\">甲段<br>乙段<script>广告</script></article>",
    "/id10/index_2.html": "<div class=\"book_list2\"><a href=\"13.html\">下篇</a></div>"
  },
  "titles": [
    "上篇",
    "下篇"
  ]
});
