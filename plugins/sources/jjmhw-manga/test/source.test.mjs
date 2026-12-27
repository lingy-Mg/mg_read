import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/book/10",
  "routes": {
    "/book/10": "<p class=\"detail-main-info-title\">样书</p><ul id=\"detail-list-select\"><li><a class=\"chapteritem\" href=\"/chapter/12\">上篇</a></li></ul>",
    "/chapter/12": "<div id=\"cp_img\"><img data-original=\"https://www.jjmhw14.com/static/upload/book/1.jpg\"><img data-original=\"https://www.jjmhw14.com/static/upload/book/2.jpg\"></div>"
  }
});
