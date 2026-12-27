import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/index.php/comic/demo",
  "routes": {
    "/index.php/comic/demo": "<p class=\"j-comic-title\">样书</p><a class=\"j-chapter-link\" href=\"/index.php/chapter/12\">上篇</a>",
    "/index.php/chapter/12": "<img class=\"lazy-read\" data-original=\"https://oss.mkzcdn.com/comic/page/1.jpg\"><img class=\"lazy-read\" data-original=\"https://oss.mkzcdn.com/comic/page/2.jpg\">"
  }
});
