import { splitPluginSingleFileV2 } from '../../../../packages/mg_read_node_runtime/src/plugin-single-file-layout.ts';
import assert from 'node:assert/strict'; import { createHash } from 'node:crypto'; import test from 'node:test';
import { buildPluginArtifact } from '../tools/mgread.mjs';
test('single-file artifact is deterministic and hashed', async()=>{const a=await buildPluginArtifact();const b=await buildPluginArtifact();assert.equal(a.format,'singleFile');assert.deepEqual(a.bytes,b.bytes);const {header:e,code:c}=splitPluginSingleFileV2(a.bytes);assert.equal(e.descriptor.mgread.id,'org.mgread.manhuagui-com');assert.equal(e.codeSha256,createHash('sha256').update(c).digest('hex'));});

