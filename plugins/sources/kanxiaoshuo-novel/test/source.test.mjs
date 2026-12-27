import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/novel/demo",
  "routes": {
    "/novel/demo": "<h1 class=\"text-2xl\">样书</h1><a href=\"/novel/demo/chapters\">目录</a>",
    "/novel/demo/chapter/12": "<article id=\"reading-container\">甲段<br>乙段<script>广告</script></article>",
    "/novel/demo/chapters": "<ul id=\"chapter-ul\"><li><a href=\"/novel/demo/chapter/12\">上篇</a></li></ul>"
  }
});
