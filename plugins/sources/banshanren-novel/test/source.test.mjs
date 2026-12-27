import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/novel/demo",
  "routes": {
    "/novel/demo": "<h1>样书</h1><ul class=\"chapter_list\"><li><a href=\"/novel/demo/12\">上篇</a></li></ul>",
    "/novel/demo/12": "<div class=\"chapter_content_box\">甲段<br>乙段<script>广告</script></div>"
  }
});
