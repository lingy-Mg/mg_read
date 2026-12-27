import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/comic/10.html",
  "routes": {
    "/comic/10.html": "<h1>样书</h1><div class=\"chapters\"><a href=\"/chapter/10-13.html\">下篇</a></div>",
    "/chapter/10-13.html": "<div class=\"drawer-list\"><a href=\"/chapter/10-12.html\">上篇</a><a href=\"/chapter/10-13.html\">下篇</a></div>",
    "/chapter/10-12.html": "<img class=\"chapter-image\" data-src=\"https://image1.manhuaku.com.cn/mh/1.webp\"><img class=\"chapter-image\" data-src=\"https://image1.manhuaku.com.cn/mh/2.webp\">"
  },
  "titles": [
    "上篇",
    "下篇"
  ]
});
