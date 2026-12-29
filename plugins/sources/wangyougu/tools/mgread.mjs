#!/usr/bin/env node
import { mkdir, rm, writeFile } from 'node:fs/promises';
import { resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { buildBundledEntryForProject, buildPluginArtifactForProject } from '../../aisishuwu/tools/mgread.mjs';

const root = fileURLToPath(new URL('../', import.meta.url));

export function buildPluginArtifact(options = {}) {
  return buildPluginArtifactForProject(root, options);
}

if (resolve(process.argv[1] ?? '') === fileURLToPath(import.meta.url)) {
  if (process.argv[2] === 'build' && process.argv.length === 3) {
    await mkdir(resolve(root, 'dist'), { recursive: true });
    await buildBundledEntryForProject(root);
    process.stdout.write('dist/index.mjs\n');
  } else if (process.argv[2] === 'pack' && process.argv.length === 3) {
    const artifact = await buildPluginArtifact();
    const target = resolve(root, 'artifacts', artifact.fileName);
    await mkdir(resolve(root, 'artifacts'), { recursive: true });
    await rm(target, { force: true });
    await writeFile(target, artifact.bytes, { mode: 0o444 });
    process.stdout.write(`artifacts/${artifact.fileName}\n`);
  } else {
    throw new Error('Usage: mgread build|pack');
  }
}
