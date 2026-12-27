import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/web/topic/10",
  "routes": {
    "/web/topic/10": "<div class=\"TopicHeader\"><h3 class=\"title\">样书</h3></div><script>window.__NUXT__=(function(a,b,c,d){return {comics:[{id:a,title:b,locked:c,label_info:{text:\"VIP\"}},{id:13,title:\"下篇\",locked:true}]}}(12,\"上篇\",false,Array(4)));</script>",
    "/web/comic/12/": "<script>window.__NUXT__=(function(a,b){return {comicImages:[{url:a},{url:b}]}}(\"https://hs1-p1.v3mh.com/test/1.jpg\",\"https://hs1-p1.v3mh.com/test/2.jpg\"));</script>"
  },
  "titles": [
    "上篇",
    "下篇"
  ],
  "locked": true
});
