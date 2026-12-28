/** Optional live fixture for integration_test/android_source_dialog_test.dart.
 * Build the source first, then run this script with the repository's Node.
 * Copy the output to the xmverify sandbox and set MGREAD_DIALOG_PROBE to its
 * device path. Never install this diagnostic source in the regular app.
 */
import { build } from 'esbuild';
import { fileURLToPath } from 'node:url';

const meta = {
  id: 'org.mgread.dialog-form-preview',
  displayName: '喜马拉雅登录表单验证测试',
  version: '1.0.0',
  pluginApi: 1,
  sourceUrl: 'https://www.ximalaya.com/',
  contentKinds: ['audio'],
};
const output = new URL('../../../../artifacts/source-tests/ximalaya/form-preview.mgplugin.js', import.meta.url);

await build({
  platform: 'node',
  format: 'esm',
  bundle: true,
  outfile: fileURLToPath(output),
  banner: { js: '/* @mgread-source-v1\n' + JSON.stringify(meta) + '\n*/' },
  stdin: {
    resolveDir: fileURLToPath(new URL('..', import.meta.url)),
    contents: String.raw`
      import { activate as start, account, discover as realDialog } from './dist/index.mjs';
      let ready = false, requests = 0;

      export async function activate(ctx) {
        await start({
          ...ctx,
          http: { fetch() { requests++; throw Error("no account requests"); } },
          dialog: {
            ...ctx.dialog,
            async openWebView(options) {
              // Observe the vendor's onReady callback plus a short display interval.
              // Always return a cancellation to the source. No proof is submitted.
              let html = options.html.replace("c.showCaptcha();\n",
                "c.showCaptcha(); setTimeout(function(){if(!failed)mgreadDialog.complete({ready:true})},4000);\n");
              if (!html.includes('ready:true')) throw Error('unexpected template');
              const reply = await ctx.dialog.openWebView({ ...options, html, timeoutMs: 30000 });
              ready = reply?.ready === true;
              return null;
            }
          }
        });
      }

      export function search() {}
      export function getDetail() {}
      export function getChapters() {}
      export function getContent() {}

      export async function discover(input) {
        if (!input.dialog) return { kind: 'document', document: { components: (await account.getState()).components } };
        const result = await realDialog(input);
        if (input.dialog.action === 'request' && (!ready || requests || result.dialogReply.message !== '已取消安全验证。')) {
          throw Error("Preview did not load");
        }
        return result;
      }
    `,
  },
});
