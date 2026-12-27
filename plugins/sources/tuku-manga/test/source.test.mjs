import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/manga-10/",
  "routes": {
    "/manga-10/": "<h1>样书</h1><div class=\"manga-chapter-wrap\"><a href=\"/chapter12/\">上篇</a></div>",
    "/chapter12/": "<div class=\"content\"><img  data-original=\"https://image101.tuku.cc/test/1.jpg\"><img  data-original=\"https://image101.tuku.cc/test/2.jpg\"></div>"
  }
});
