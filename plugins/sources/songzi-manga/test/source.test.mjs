import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/book/10/",
  "routes": {
    "/book/10/": "<h1>样书</h1><div id=\"all-chapters\"><a class=\"locked\" href=\"/read/13/\">下篇</a><a href=\"/read/12/\">上篇</a></div>",
    "/read/12/": "<img class=\"reader-page-image\" data-original=\"https://img.songzimanhua.com/test/1.jpg\"><img class=\"reader-page-image\" data-original=\"https://img.songzimanhua.com/test/2.jpg\">"
  },
  "titles": [
    "上篇",
    "下篇"
  ],
  "locked": true
});
