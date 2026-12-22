import type {
  MgReadPluginContext,
  PluginPublicError,
  PluginJsonObject,
  PluginWebViewPage,
} from '@mgread/source-api';

export async function exercisePublicSourceApi(
  context: MgReadPluginContext,
): Promise<void> {
  const accessError: PluginPublicError = {
    code: 'source_access_blocked',
    message: '访问异常，请稍后再试。',
    annotation: '当前 IP 可能异常，请更换 IP 后重试。',
  };
  void accessError;
  const page: PluginWebViewPage = await context.webview.open({ visible: false });
  context.resource.proxy({
    kind: 'image',
    url: 'https://example.com/cover.png',
    headers: {},
    resourceTransform: 'sniff-image-content-type-v1',
  });
  await page.navigate('https://example.com');
  await page.executeJavaScript<string>('document.title');
  await page.cdp<PluginJsonObject>('Runtime.evaluate', {
    expression: 'document.title',
  });
  await page.click({ x: 1, y: 1 });
  await page.inputText('example');
  await page.key({ key: 'Enter', modifiers: ['control'] });
  await page.waitForText({ text: 'Example', timeoutMs: 1_000 });
  await page.getHtml();
  await page.getUrl();
  await page.show();
  await page.hide();
  await page.close();
  const html: string = await context.webview.withPage({ timeoutMs: 10000 }, async current => {
    await current.navigate('https://example.com');
    await current.waitForSelector('main');
    return current.getHtml();
  });
  void html;
  await context.webview.withPage(current => current.getUrl());
  await context.browser.session.fetch({ url: 'https://example.com' });
}
