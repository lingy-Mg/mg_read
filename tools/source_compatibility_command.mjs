/** Translate a declared offline test to argument arrays, never shell commands.
 * The build runs separately. Only the shared selector adapter may be preloaded.
 */
export function offlineTestCommand(name, script = '') {
  const match = /^(?:npm run build\s+&&\s+)?node\s+(?:--import\s+(\S+)\s+)?--test\s+(.+)$/.exec(script.trim());
  if (!match) throw Error('No declared offline Node test entry for ' + name);
  const [, preload, paths] = match;
  const selectorAdapter = name === 'aisishuwu' ? './tools/selector-test.mjs' : '../aisishuwu/tools/selector-test.mjs';
  if (preload && preload !== selectorAdapter) {
    throw Error('Unsupported test preload in ' + name);
  }
  const files = paths.split(/\s+/);
  if (files.some(file => !/^test\/[\w./-]+\.mjs$/.test(file) || file.includes('..') || /live/i.test(file))) {
    throw Error('Unsupported test path in ' + name);
  }
  return {
    files,
    node: [...(preload ? ['--import', preload] : []), '--test', ...files],
    bun: ['test', '--timeout', '120000', ...(preload ? ['--preload', preload] : []), ...files],
  };
}
