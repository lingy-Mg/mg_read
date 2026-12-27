import assert from 'node:assert/strict';
import { createHash } from 'node:crypto';
import { readFile } from 'node:fs/promises';
import test from 'node:test';
import { assertStandardSourceContract, loadSourcePackage } from '@mgread/source-testkit';
import { splitPluginSingleFileV2 } from '../../../../packages/mg_read_node_runtime/src/plugin-single-file-layout.ts';
import * as plugin from '../dist/index.mjs';
import { buildPluginArtifact } from '../tools/mgread.mjs';

test('单文件包含可复现的插件入口、版本与原始图标', async () => {
  const packageJson = await loadSourcePackage(new URL('../package.json', import.meta.url));
  assertStandardSourceContract({
    plugin, packageJson, pluginId: 'org.mgread.ximalaya-audio',
    optionalExports: ['searchSuggestions', 'deferredGroups','audioUsage'], icon: 'assets/icon.png',
  });
  const artifact = await buildPluginArtifact();
  assert.deepEqual(artifact.bytes, (await buildPluginArtifact()).bytes);
  assert.equal(artifact.fileName, packageJson.mgread.id + '-' + packageJson.version + '.mgplugin.js');
  const { header, code, iconData } = splitPluginSingleFileV2(artifact.bytes);
  const icon = Buffer.from(iconData, 'base64');
  assert.deepEqual(code, await readFile(new URL('../dist/index.mjs', import.meta.url)));
  assert.deepEqual(icon, await readFile(new URL('../assets/icon.png', import.meta.url)));
  assert.equal(header.codeSha256, createHash('sha256').update(code).digest('hex'));
  assert.equal(header.icon.sha256, createHash('sha256').update(icon).digest('hex'));
  assert.equal(header.descriptor.mgread.id, packageJson.mgread.id);
  assert.equal(header.descriptor.version, packageJson.version);
  assert.deepEqual(header.descriptor.mgread.contentKinds, ['audio']);
  assert.equal(header.descriptor.mgread.sourceUrl, 'https://www.ximalaya.com/');
  assert.deepEqual(header.descriptor.mgread.account, {version:1,mode:'form'});
  assert.equal(header.descriptor.mgread.navigation.bottom[0].visibleWhen, 'signedIn');
  assert.equal(header.descriptor.devDependencies, undefined);
});
