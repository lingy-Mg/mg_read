#!/usr/bin/env node

import { mkdir, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { buildBundledEntryForProject, buildPluginArtifactForProject } from '../../aisishuwu/tools/mgread.mjs';

const root = fileURLToPath(new URL('..', import.meta.url));
export const buildPluginArtifact = (options = {}) => buildPluginArtifactForProject(root, options);

if (resolve(process.argv[1] ?? '') === fileURLToPath(import.meta.url)) {
  if (process.argv[2] === 'build') {
    await mkdir(resolve(root, 'dist'), { recursive: true });
    await buildBundledEntryForProject(root);
  } else if (process.argv[2] === 'pack') {
    const artifact = await buildPluginArtifact();
    await mkdir(resolve(root, 'artifacts'), { recursive: true });
    await writeFile(resolve(root, 'artifacts', artifact.fileName), artifact.bytes);
    console.log(`artifacts/${artifact.fileName}`);
  } else {
    throw new Error('Usage: mgread build | pack');
  }
}
