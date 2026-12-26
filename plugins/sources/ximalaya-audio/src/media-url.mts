/** Accept only official media hosts and the documented free redirect path. */
export function mediaUrl(value: string): string {
  if (value.length > 16384 || /[\u0000-\u001f\s#]/.test(value) || /_preview_/i.test(value)) return '';
  const cdn = /^(https?):\/\/((?:[a-z0-9-]+\.)*xmcdn\.com)(?::(?:80|443))?(\/[^\s]*)$/i.exec(value);
  if (cdn) return 'https://' + cdn[2] + cdn[3];
  const redirect = /^https?:\/\/mobile\.ximalaya\.com(?::(?:80|443))?(\/mobile\/redirect\/free\/play\/[1-9][0-9]{0,18}(?:\/[01])?)$/i.exec(value);
  return redirect ? 'https://mobile.ximalaya.com' + redirect[1] : '';
}
