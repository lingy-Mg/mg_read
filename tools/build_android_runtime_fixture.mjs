/** Build the deterministic Android Source fixture into a caller-owned path. */
import { copyFile, mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { dirname, join, resolve } from "node:path";
import { createPluginSingleFile } from "../packages/mg_read_node_runtime/dist/index.js";

const output = process.argv[2];
if (!output) throw new Error("Missing fixture artifact path.");
const project = resolve("integration_test/fixtures/android-runtime-source");
await createPluginSingleFile(project, resolve(output));

// Optional second identity for concurrent WebView calls. Leave the normal
// fixture and the installed-source set of unrelated integration tests alone.
if (process.argv.includes("--peer")) {
  const destination = dirname(resolve(output));
  const peer = await mkdtemp(join(destination, "input-peer-"));
  try {
    const manifest = JSON.parse(await readFile(join(project, "package.json"), "utf8"));
    manifest.name = "@mgread-plugin/android-input-peer";
    manifest.mgread.id = "org.mgread.android-input-peer";
    manifest.mgread.displayName = "Android WebView 并发测试数据源";
    await mkdir(join(peer, "dist"));
    await copyFile(join(project, manifest.main), join(peer, manifest.main));
    await writeFile(join(peer, "package.json"), JSON.stringify(manifest));
    const filename = `${manifest.mgread.id}-${manifest.version}.mgplugin.js`;
    await createPluginSingleFile(peer, join(destination, filename));
  } finally {
    await rm(peer, { recursive: true, force: true });
  }
}
