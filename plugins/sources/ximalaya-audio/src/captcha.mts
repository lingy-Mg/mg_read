/** 来自原包 rawfile/captcha.html，使用通用网页弹窗回传极验结果。 */
export const captchaHtml = String.raw`<!doctype html>
<html lang="zh-CN">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="referrer" content="no-referrer">
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'unsafe-inline' https://*.geetest.com https://*.geevisit.com https://*.gsensebot.com; connect-src 'self' https://*.geetest.com https://*.geevisit.com https://*.gsensebot.com; img-src data: blob: https://*.geetest.com https://*.geevisit.com https://*.gsensebot.com; style-src 'unsafe-inline' https://*.geetest.com; font-src data: https://*.geetest.com; frame-src https://*.geetest.com https://*.geevisit.com https://*.gsensebot.com; object-src 'none'; base-uri 'none'; form-action 'none'">
<style>
body{font:16px sans-serif;text-align:center;padding:20px;color:#555;background:#fafafa}
button{font:inherit;padding:12px 24px;border:0;border-radius:24px;color:white;background:#2675c8}
@media(prefers-color-scheme:dark){body{color:#eee;background:#292a2d}}
</style>
</head>
<body>
<p id="status" role="status">正在加载安全验证…</p><button id="verify" hidden>开始验证</button>
<script>
(function(){
  var status=document.getElementById('status'), button=document.getElementById('verify');
  var id='3723312ce42a04b5c0b40e605a882037', failed=false, ready=false;
  function fail(){
    if(failed)return;
    failed=true; status.textContent='安全验证加载失败，请关闭后重试'; button.hidden=true;
    if(window===window.top)mgreadDialog.fail();
  }
  function start(){
    if(typeof initGeetest4!=='function'){fail();return;}
    try {
      initGeetest4({captchaId:id,product:'bind',language:'zho',protocol:'https://',offlineCb:fail,onError:fail},function(c){
        c.onReady(function(){
          ready=true; status.textContent='请完成安全验证'; button.hidden=false;
          button.onclick=function(){c.showCaptcha();}; c.showCaptcha();
        }).onSuccess(function(){
          var v=c.getValidate(); if(!v){fail();return;}
          var result={captcha_id:id};
          ['lot_number','pass_token','gen_time','captcha_output'].forEach(function(k){result[k]=v[k];});
          if(window===window.top)mgreadDialog.complete(result);
        }).onError(fail).onClose(function(){if(ready && window===window.top)mgreadDialog.cancel();});
      });
    } catch(e){fail();}
  }
  var script=document.createElement('script');
  script.src='https://static.geetest.com/v4/gt4.js';
  script.onload=start; script.onerror=fail; document.head.appendChild(script);
  setTimeout(function(){if(!ready)fail();},20000);
})();
</script>
</body>
</html>`;
