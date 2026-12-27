import { verifyReader } from '../../../serial-reader/contract.mjs';

verifyReader(import.meta.url, {
  "work": "/comic/10",
  "routes": {
    "/index.php/api/data/comicinfo?cid=10": {
      "data": {
        "id": "10",
        "name": "样书"
      }
    },
    "/index.php/api/data/chapter?mid=10": {
      "data": [
        {
          "id": "12",
          "name": "上篇",
          "xid": "1",
          "vip": "0",
          "cion": "0"
        }
      ]
    },
    "/index.php/api/data/pic?cid=12": {
      "data": [
        {
          "xid": "1",
          "img": "https://s3-aws.tibiu.xyz/test/2.jpg"
        },
        {
          "xid": "0",
          "img": "https://s3-aws.tibiu.xyz/test/1.jpg"
        }
      ]
    }
  }
});
