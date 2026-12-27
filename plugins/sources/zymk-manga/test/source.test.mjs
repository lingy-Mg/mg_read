import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/10/",
  "routes": {
    "/10/": "<h1>样书</h1><ul class=\"chapterlist\"><li><a class=\"chapterBtn\" href=\"/10/12.html\">上篇</a></li></ul>",
    "/10/12.html": "<script>var chapter={price:0,chapter_addr_original:\"test/\",end_var:2}</script>"
  }
});
