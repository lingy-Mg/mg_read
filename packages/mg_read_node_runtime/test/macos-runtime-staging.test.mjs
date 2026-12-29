import assert from "node:assert/strict";
import { access, readdir, readFile, stat } from "node:fs/promises";
import { dirname, resolve } from "node:path";
import { fileURLToPath } from "node:url";
import { execFile } from "node:child_process";
import { promisify } from "node:util";
import test from "node:test";

const executeFile = promisify(execFile);
const runtimeRoot = resolve(dirname(fileURLToPath(import.meta.url)), "..");

test("macOS staging uses the pinned Node executable and Runtime entrypoint", async () => {
  await executeFile(
    process.execPath,
    ["tools/stage-flutter-macos-runtime.mjs"],
    { cwd: runtimeRoot },
  );
  const source = resolve(
    runtimeRoot,
    "tools/node-v26.10.0-darwin-arm64/bin/node",
  );
  const staged = resolve(
    runtimeRoot,
    "../mgread_plugin_runtime/assets/runtime/macos-arm64/node/MgReadNode",
  );
  const entrypoint = resolve(
    runtimeRoot,
    "../mgread_plugin_runtime/assets/runtime/macos-arm64/dist/cli.js",
  );
  const stagedNpmPackage = resolve(
    runtimeRoot,
    "../mgread_plugin_runtime/assets/runtime/macos-arm64/node/node_modules/npm",
  );
  await Promise.all([
    access(staged),
    access(entrypoint),
  ]);
  const [sourceBytes, stagedBytes, stagedStat, sourceDist, stagedDist] = await Promise.all([
    readFile(source),
    readFile(staged),
    stat(staged),
    readFile(resolve(runtimeRoot, "dist/cli.js")),
    readFile(entrypoint),
  ]);
  assert.deepEqual(stagedBytes, sourceBytes);
  assert.deepEqual(stagedDist, sourceDist);
  const entries = await readdir(dirname(entrypoint), { recursive: true });
  assert.ok(entries.includes("desktop-runtime.js"));
  assert.ok(entries.includes("plugin-http-client.js"));
  assert.ok(!entries.some((name) =>
    name.endsWith(".map") || name.endsWith(".d.ts") || name === "windows-release"));
  // Windows can validate the staged macOS artifact bytes but neither preserves
  // POSIX execute bits nor can launch a Mach-O binary.
  if (process.platform === "darwin") {
    assert.notEqual(stagedStat.mode & 0o111, 0);
    const { stdout } = await executeFile(staged, ["--version"]);
    assert.equal(stdout.trim(), "v26.10.0");
  }
  await assert.rejects(access(stagedNpmPackage), { code: "ENOENT" });
  const bun = resolve(runtimeRoot, "../mgread_plugin_runtime/assets/runtime/macos-arm64/node/MgReadBun");
  const bunSource = resolve(runtimeRoot, "tools/bun-v1.4.4-macos-arm64/bun");
  assert.deepEqual(await readFile(bun), await readFile(bunSource));
  if (process.platform === "darwin") {
    const { stdout } = await executeFile(bun, ["--version"]);
    assert.equal(stdout.trim(), "1.4.4");
  }
});
