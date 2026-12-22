/** Host-only UI and native input primitives shared by the Android page host. */
package com.mgread.mgread_plugin_runtime

import android.net.Uri
import android.view.KeyEvent
import android.view.View
import android.webkit.GeolocationPermissions
import android.webkit.JsPromptResult
import android.webkit.JsResult
import android.webkit.PermissionRequest
import android.webkit.ValueCallback
import android.webkit.WebChromeClient
import android.webkit.WebView
import org.json.JSONObject

internal fun androidBlockingChromeClient(): WebChromeClient = object : WebChromeClient() {
    override fun onJsAlert(view: WebView?, url: String?, message: String?, result: JsResult?): Boolean {
        result?.cancel(); return true
    }
    override fun onJsConfirm(view: WebView?, url: String?, message: String?, result: JsResult?): Boolean {
        result?.cancel(); return true
    }
    override fun onJsPrompt(view: WebView?, url: String?, message: String?, defaultValue: String?, result: JsPromptResult?): Boolean {
        result?.cancel(); return true
    }
    override fun onPermissionRequest(request: PermissionRequest?) { request?.deny() }
    override fun onGeolocationPermissionsShowPrompt(origin: String?, callback: GeolocationPermissions.Callback?) {
        callback?.invoke(origin, false, false)
    }
    override fun onShowFileChooser(webView: WebView?, filePathCallback: ValueCallback<Array<Uri>>?, fileChooserParams: FileChooserParams?): Boolean {
        filePathCallback?.onReceiveValue(null); return true
    }
    override fun onCreateWindow(view: WebView?, isDialog: Boolean, isUserGesture: Boolean, resultMsg: android.os.Message?): Boolean = false
    override fun onShowCustomView(view: View?, callback: CustomViewCallback?) { callback?.onCustomViewHidden() }
}

internal fun androidPageFetchBody(value: JSONObject): String {
    val headers = value.getJSONObject("headers").toString()
    val body = if (value.isNull("body")) "null" else JSONObject.quote(value.getString("body"))
    val readBody = when (value.getString("responseType")) {
        "json" -> "JSON.parse(checkSize(await response.text()))"
        "base64" -> """
            await (async () => {
              const bytes = new Uint8Array(await response.arrayBuffer());
              if (Math.ceil(bytes.length / 3) * 4 > $MAX_RESPONSE_BYTES) throw overloaded;
              let binary = '';
              for (let i = 0; i < bytes.length; i += 16384) {
                binary += String.fromCharCode(...bytes.subarray(i, i + 16384));
              }
              return btoa(binary);
            })()
        """.trimIndent()
        else -> "await response.text()"
    }
    return """
        const response=await fetch(${JSONObject.quote(value.getString("url"))},{
          method:${JSONObject.quote(value.getString("method"))},
          headers:JSON.parse(${JSONObject.quote(headers)}),body:$body,
          credentials:'include',redirect:'follow',signal:token.signal
        });
        const headers={}; response.headers.forEach((v,k)=>headers[k]=v);
        const responseBody=$readBody;
        return {status:response.status,url:response.url,headers,body:responseBody};
    """.trimIndent()
}

internal fun androidStartPageAsyncScript(
    jobId: String,
    body: String,
    maximumBytes: Int = MAX_RESPONSE_BYTES,
): String {
    val key = androidQuoteJavaScriptString(jobId)
    return """
        (() => {
          globalThis.__mgreadPageResults ??= Object.create(null);
          globalThis.__mgreadPageJobs ??= Object.create(null);
          const key = $key;
          const token = new AbortController();
          globalThis.__mgreadPageJobs[key] = token;
          (async () => {
            let json;
            const overloaded = {};
            const checkSize = value => {
              if (value.length > $maximumBytes || new TextEncoder().encode(value).length > $maximumBytes) throw overloaded;
              return value;
            };
            // Validate before stringify can turn non-finite numbers into null,
            // drop members or invoke custom serializers.
            const ancestors = new WeakSet();
            const validate = (value, depth = 0) => {
              if (value === null || typeof value === 'string' || typeof value === 'boolean' || Number.isFinite(value)) return;
              if (typeof value !== 'object' || ancestors.has(value) || depth > 128) throw new Error('not_json');
              const array = Array.isArray(value);
              const proto = Object.getPrototypeOf(value);
              if (array ? proto !== Array.prototype : proto !== Object.prototype && proto !== null) throw new Error('not_json');
              const keys = Reflect.ownKeys(value);
              if (array && keys.length !== value.length + 1) throw new Error('not_json');
              ancestors.add(value);
              for (let i = 0; i < keys.length; ++i) {
                const name = keys[i];
                if (array && name === 'length') continue;
                if (typeof name !== 'string' || (array && name !== String(i))) throw new Error('not_json');
                const field = Object.getOwnPropertyDescriptor(value, name);
                if (!field.enumerable || !('value' in field)) throw new Error('not_json');
                validate(field.value, depth + 1);
              }
              ancestors.delete(value);
            };
            try {
              const response = await (async () => { $body })();
              validate(response);
              const evaluating = Object.prototype.hasOwnProperty.call(response, 'value');
              const data = evaluating ? response.value : response.html ?? response.body;
              checkSize(!evaluating && typeof data === 'string' ? data : JSON.stringify(data));
              json = JSON.stringify({ok:true,response});
            } catch (error) {
              json = JSON.stringify({ok:false,code:error === overloaded ? 'overloaded' : 'plugin_execution_failed'});
            }
            if (globalThis.__mgreadPageJobs?.[key] === token) {
              globalThis.__mgreadPageResults[key] = json;
            }
          })();
          return true;
        })()
    """.trimIndent()
}

internal fun androidPollPageAsyncScript(jobId: String): String {
    val key = androidQuoteJavaScriptString(jobId)
    return "(() => {const r=globalThis.__mgreadPageResults?.[$key];" +
        "if(r===undefined)return globalThis.__mgreadPageJobs?.[$key] ? null : " +
        "JSON.stringify({ok:false,code:'cancelled'});delete globalThis.__mgreadPageResults[$key];" +
        "delete globalThis.__mgreadPageJobs?.[$key];return r;})()"
}

internal fun androidExpirePageAsyncScript(jobId: String): String {
    val key = androidQuoteJavaScriptString(jobId)
    return "(() => {const token=globalThis.__mgreadPageJobs?.[$key];" +
        "delete globalThis.__mgreadPageJobs?.[$key];" +
        "delete globalThis.__mgreadPageResults?.[$key];token?.abort();return true;})()"
}

private fun androidQuoteJavaScriptString(value: String): String = buildString(value.length + 2) {
    append('"')
    value.forEach { character ->
        when (character) {
            '"' -> append("\\\"")
            '\\' -> append("\\\\")
            '\b' -> append("\\b")
            '\u000C' -> append("\\f")
            '\n' -> append("\\n")
            '\r' -> append("\\r")
            '\t' -> append("\\t")
            else -> if (character.code < 0x20) {
                append("\\u")
                append(character.code.toString(16).padStart(4, '0'))
            } else {
                append(character)
            }
        }
    }
    append('"')
}

/** A click can give the target focus. Text and keys require existing focus. */
internal fun androidPageInputAllowed(operation: String, visible: Boolean, focused: Boolean): Boolean =
    visible && when (operation) {
        "page.click" -> true
        "page.input", "page.key" -> focused
        else -> false
    }

/** Check on the IME looper itself. The reservation can expire in its queue
 * before the UI thread has processed the expiry callback. Never retry a commit. */
internal inline fun androidCommitPendingInput(
    cancelled: Boolean,
    jobDeadline: Long,
    reservationDeadline: Long,
    nowUnixMs: Long,
    focusDeadline: Long,
    uptimeMs: Long,
    commit: () -> Boolean,
): String? = when {
    cancelled -> "cancelled"
    nowUnixMs >= minOf(jobDeadline, reservationDeadline) -> "timeout"
    uptimeMs >= focusDeadline -> "interaction_required"
    runCatching { commit() }.getOrDefault(false) -> null
    else -> "plugin_execution_failed"
}

/** Reject out-of-bounds coordinates instead of snapping them to a different
 * control. Recheck after Float conversion, the precision used by MotionEvent. */
internal fun androidWebViewTapPoint(
    cssX: Double,
    cssY: Double,
    scale: Float,
    left: Int,
    top: Int,
    right: Int,
    bottom: Int,
): Pair<Float, Float>? {
    if (!scale.isFinite() || scale <= 0f || !cssX.isFinite() || !cssY.isFinite() || cssX < 0 || cssY < 0) return null
    val x = cssX * scale
    val y = cssY * scale
    if (x < left || y < top || x >= right || y >= bottom || x.toFloat() >= right || y.toFloat() >= bottom) return null
    return x.toFloat() to y.toFloat()
}

/** Observe the element before the native touch. Focus can move the element,
 * or a label can change its control without changing its own position. Keep
 * one weak identity per document, without editing the DOM or reading text.
 * The nonce is local to this observation, unrelated to any job or session.
 */
internal fun androidCaptureTapTarget(x: Double, y: Double, nonce: String): String {
    require(x.isFinite() && y.isFinite() && x >= 0 && y >= 0)
    return """
        (() => {
          const key=Symbol.for('mgread.webview.tap');
          delete globalThis[key];
          let hit=document.elementFromPoint($x,$y);
          while(hit && hit.shadowRoot) {
            const child=hit.shadowRoot.elementFromPoint($x,$y);
            if(child===hit) return false;
            hit=child;
          }
          if(!hit) return false;
          let target=hit.closest('label')?.control || hit;
          while(target.isContentEditable && target.parentElement?.isContentEditable) target=target.parentElement;
          const editor=target.isContentEditable || target.tagName==='INPUT' || target.tagName==='TEXTAREA';
          if(!editor) target=target.closest('button,a[href],[tabindex]') || target;
          globalThis[key]={nonce:${androidQuoteJavaScriptString(nonce)},
            nodes:new WeakSet([target]),allowBody:!editor};
          return true;
        })()
    """.trimIndent()
}

/** Input stays native. This check has no access to the supplied text or keys. */
internal fun androidTapFocusProbe(nonce: String, requireEditor: Boolean): String =
    """
        (() => {
          const saved=globalThis[Symbol.for('mgread.webview.tap')];
          if(!saved || saved.nonce!==${androidQuoteJavaScriptString(nonce)}) return false;
          let active=document.activeElement;
          while(active?.shadowRoot?.activeElement) active=active.shadowRoot.activeElement;
          if(!active || active.tagName==='IFRAME' || active.tagName==='FRAME') return false;
          if(!$requireEditor && active===document.body && !active.isContentEditable) return saved.allowBody;
          if(!saved.nodes.has(active)) return false;
          const editor=active.isContentEditable || active.tagName==='INPUT' || active.tagName==='TEXTAREA';
          return !$requireEditor || (editor && !active.disabled && !active.readOnly);
        })()
    """.trimIndent()

internal fun androidForgetTapTarget(nonce: String): String =
    """
        (() => {
          const key=Symbol.for('mgread.webview.tap');
          if(globalThis[key]?.nonce===${androidQuoteJavaScriptString(nonce)}) delete globalThis[key];
        })()
    """.trimIndent()

internal fun androidDispatchNativeKey(webView: WebView, value: JSONObject): Boolean {
    val code = androidKeyCode(value.getString("key")) ?: return false
    var meta = 0
    val modifiers = value.getJSONArray("modifiers")
    repeat(modifiers.length()) {
        meta = meta or when (modifiers.getString(it)) {
            "alt" -> KeyEvent.META_ALT_ON
            "control" -> KeyEvent.META_CTRL_ON
            "shift" -> KeyEvent.META_SHIFT_ON
            else -> 0
        }
    }
    val now = android.os.SystemClock.uptimeMillis()
    val down = KeyEvent(now, now, KeyEvent.ACTION_DOWN, code, 0, meta)
    val up = KeyEvent(now, now + 16L, KeyEvent.ACTION_UP, code, 0, meta)
    if (!webView.hasFocus()) return false
    val accepted = webView.dispatchKeyEvent(down)
    return webView.dispatchKeyEvent(up) && accepted
}

private fun androidKeyCode(key: String): Int? = when (key) {
    "Enter" -> KeyEvent.KEYCODE_ENTER
    "Tab" -> KeyEvent.KEYCODE_TAB
    "Escape" -> KeyEvent.KEYCODE_ESCAPE
    "ArrowUp" -> KeyEvent.KEYCODE_DPAD_UP
    "ArrowDown" -> KeyEvent.KEYCODE_DPAD_DOWN
    "ArrowLeft" -> KeyEvent.KEYCODE_DPAD_LEFT
    "ArrowRight" -> KeyEvent.KEYCODE_DPAD_RIGHT
    "PageUp" -> KeyEvent.KEYCODE_PAGE_UP
    "PageDown" -> KeyEvent.KEYCODE_PAGE_DOWN
    "Home" -> KeyEvent.KEYCODE_MOVE_HOME
    "End" -> KeyEvent.KEYCODE_MOVE_END
    "Backspace" -> KeyEvent.KEYCODE_DEL
    "Delete" -> KeyEvent.KEYCODE_FORWARD_DEL
    else -> null
}

internal fun androidPageActionLabel(operation: String): String = when (operation) {
    "page.navigate" -> "正在导航"
    "page.evaluate" -> "正在执行脚本"
    "page.html" -> "正在获取 HTML"
    "page.fetch" -> "正在发送请求"
    "page.click" -> "正在点击页面"
    "page.input" -> "正在输入文本"
    "page.key" -> "正在发送按键"
    "page.waitText" -> "正在等待页面内容"
    "page.getUrl" -> "正在读取地址"
    else -> "正在探测"
}
