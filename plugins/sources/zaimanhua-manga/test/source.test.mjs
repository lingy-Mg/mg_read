import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/info/demo.html",
  "routes": {
    "/api/v1/comic2/comic/detail?comic_py=demo&channel=pc&app_name=zmh&version=1.0.0&timestamp=0&uid=0": {
      "data": {
        "comicInfo": {
          "id": 10,
          "title": "样书",
          "chapterList": [
            {
              "title": "正篇",
              "data": [
                {
                  "chapter_id": 12,
                  "chapter_title": "上篇",
                  "chapter_order": 1,
                  "is_fee": false
                }
              ]
            }
          ]
        }
      }
    },
    "/api/v1/comic2/chapter/detail?comic_id=10&chapter_id=12&channel=pc&app_name=zmh&version=1.0.0&timestamp=0&uid=0": {
      "data": {
        "chapterInfo": {
          "page_url": [
            "https://images.zaimanhua.com/test/1.jpg",
            "https://images.zaimanhua.com/test/2.jpg"
          ]
        }
      }
    }
  }
});
