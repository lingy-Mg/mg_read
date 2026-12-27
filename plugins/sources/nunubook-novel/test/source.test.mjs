import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/novel/demo/",
  "routes": {
    "/novel/demo/": "<h1>样书</h1><div id=\"bookDetails\" data-bookid=\"10\"></div>",
    "/e/extend/bookpage/pages.php?id=10&pageNum=0&dz=asc": {
      "totalPage": 1,
      "list": [
        {
          "title": "上篇",
          "pic": "/novel/demo/12.html"
        }
      ]
    },
    "/novel/demo/12.html": "<div id=\"text\">甲段<br>乙段</div>"
  }
});
