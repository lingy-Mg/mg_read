/** Cover both offline script forms without executing a plugin's shell script. */
import assert from 'node:assert/strict';
import test from 'node:test';
import { offlineTestCommand } from './source_compatibility_command.mjs';

const files = ['test/contract.test.mjs', 'test/source.test.mjs'];

test('plain offline entries keep file order and Bun timeout', () => {
  const command = offlineTestCommand('plain', 'npm run build && node --test ' + files.join(' '));
  assert.deepEqual(command.files, files);
  assert.deepEqual(command.node, ['--test', ...files]);
  assert.deepEqual(command.bun, ['test', '--timeout', '120000', ...files]);
});

test('both runtimes preload the same selector adapter from each source directory', () => {
  for (const [name, path] of [
    ['aisishuwu', './tools/selector-test.mjs'],
    ['66manhua-cc', '../aisishuwu/tools/selector-test.mjs'],
  ]) {
    const command = offlineTestCommand(name, `npm run build && node --import ${path} --test ${files.join(' ')}`);
    assert.deepEqual(command.node, ['--import', path, '--test', ...files]);
    assert.deepEqual(command.bun, ['test', '--timeout', '120000', '--preload', path, ...files]);
  }
});

test('reject undeclared hooks, live tests, path escapes and additional commands', () => {
  for (const script of [
    'node --import ./tools/other.mjs --test test/source.test.mjs',
    'node --import ../aisishuwu/tools/selector-test.mjs --test test/live-source.test.mjs',
    'node --test test/../other.mjs',
    'node --test test/*.mjs',
    'node --test test/source.test.mjs && npm run test:live',
  ]) {
    assert.throws(() => offlineTestCommand('sample', script), /Unsupported test/);
  }
});
