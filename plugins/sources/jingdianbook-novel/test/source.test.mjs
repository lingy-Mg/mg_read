import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/book_10/",
  "routes": {
    "/book_10/": "<div id=\"pagename\"><h2>样书小说</h2></div><div id=\"book-index\"><dl><dt><a href=\"/book_10/12.html\">上篇</a></dt></dl></div>",
    "/book_10/12.html": "<div id=\"content\">甲段<br>乙段<script>广告</script></div>"
  }
});
