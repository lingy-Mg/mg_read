import { mkdir, writeFile } from 'node:fs/promises';
import { dirname, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { buildBundledEntryForProject, buildPluginArtifactForProject } from '../sources/aisishuwu/tools/mgread.mjs';

// The CLI and the repository publisher use the same bundler. Importing a
// project's tools module must never start a build or touch its dist folder.
export async function sourceTools(moduleUrl) {
  const entry = fileURLToPath(moduleUrl);
  const root = dirname(dirname(entry));
  const buildPluginArtifact = options => buildPluginArtifactForProject(root, options);
  if (resolve(process.argv[1] ?? '') === entry) {
    await mkdir(join(root, 'dist'), { recursive: true });
    if (!['build', 'pack'].includes(process.argv[2])) throw Error('Expected build or pack');
    await buildBundledEntryForProject(root);
    if (process.argv[2] === 'pack') {
      const artifact = await buildPluginArtifact();
      await mkdir(join(root, 'artifacts'), { recursive: true });
      await writeFile(join(root, 'artifacts', artifact.fileName), artifact.bytes);
      console.log(artifact.fileName);
    }
  }
  return { buildPluginArtifact, buildPluginArtifactForProject };
}
