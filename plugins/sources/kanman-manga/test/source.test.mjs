import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/10/",
  "routes": {
    "/10/": "<h1>样书</h1><ul id=\"js_chapter_list\"><li><a class=\"chapter-name\" href=\"/10/12.html\">上篇</a></li></ul>",
    "/10/12.html": "<script>var chapter={chapter_img_list:[\"https://hw-chapter2.kaimanhua.com/test/1.jpg\",\"https://hw-chapter2.kaimanhua.com/test/2.jpg\"]}</script>"
  }
});
