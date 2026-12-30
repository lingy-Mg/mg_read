/** Shared import contract: staged visibility, identity, path bounds and replacement exports. */
import assert from "node:assert/strict";
import { chmod, copyFile, mkdir, mkdtemp, readFile, readdir, rename, rm, writeFile } from "node:fs/promises";
import { join } from "node:path";
import { tmpdir } from "node:os";
import test from "node:test";
import { createTransferBatch } from "./fixtures/transfer-batch.mjs";
import { createInitializedPluginManager } from "../dist/desktop-runtime-startup.js";
import { importBatchDirectory, verifyPluginImportBatch } from "../dist/plugin-import-batch.js";
import { installPluginArtifactInbox } from "../dist/plugin-artifact-inbox.js";
import { PluginArtifactTransferManager } from "../dist/plugin-artifact-transfer.js";
import { PluginInstaller } from "../dist/plugin-installer.js";
import { PluginManager } from "../dist/plugin-manager.js";

async function fixture(t, count = 2, version = "1.0.0") {
  const root = await mkdtemp(join(tmpdir(), "mgread-import-contract-"));
  t.after(() => rm(root, {recursive: true, force: true}));
  const records = await createTransferBatch(join(root, "fixture"), count, "", version);
  const data = join(root, "data");
  const inbox = join(data, "import-inbox");
  const id = "a".repeat(32);
  const staging = importBatchDirectory(inbox, id, true);
  await mkdir(staging, {recursive: true});
  const artifacts = records.map((record, index) => ({...record.artifact, file: `${index}.mgplugin.js`}));
  for (let index = 0; index < records.length; index++) await copyFile(records[index].path, join(staging, `${index}.mgplugin.js.part`));
  await writeFile(join(staging, "manifest.json"), JSON.stringify({schemaVersion: 1, artifacts}));
  return {root, data, inbox, id, staging, records, artifacts};
}

for (const state of ["older", "newer", "pending-newer", "removed", "uninstall-pending", "devsync", "pending-devsync"]) {
  test(`automatic batches recheck installed markers before applying: ${state}`, async t => {
    const f = await fixture(t, 1, "1.1.0");
    const installer = new PluginInstaller(f.data);
    const id = f.records[0].artifact.id;
    if (state !== "removed") {
      const replica = `1.0.1-devsync.2.${"a".repeat(64)}`;
      const version = state === "devsync" ? replica : state === "newer" ? "1.2.0" : "1.0.0";
      const [original] = await createTransferBatch(join(f.root, "original"), 1, "", version);
      await installer.installArtifact(original.path);
      const manager = new PluginManager(f.data);
      await manager.initialize();
      await manager.close();
      if (state === "pending-newer" || state === "pending-devsync") {
        const [next] = await createTransferBatch(join(f.root, "manual"), 1, "", state === "pending-devsync" ? replica : "1.2.0");
        await installer.installArtifact(next.path);
      }
      if (state === "uninstall-pending") await installer.scheduleUninstall(id);
    }
    await writeFile(join(f.staging, "manifest.json"), JSON.stringify({schemaVersion: 1, updatesOnly: true, artifacts: f.artifacts}));
    await publish(f);
    const result = await installPluginArtifactInbox(f.data, f.inbox, () => {});
    assert.equal(result.installedCount, state === "older" ? 1 : 0);
    if (state === "older") assert.equal((await readFile(join(f.data, "plugins", id, "pending"), "utf8")).trim(), "1.1.0");
    if (state === "pending-newer") assert.equal((await readFile(join(f.data, "plugins", id, "pending"), "utf8")).trim(), "1.2.0");
    if (state === "pending-devsync") assert.match(await readFile(join(f.data, "plugins", id, "pending"), "utf8"), /-devsync\./);
    if (state === "removed") await assert.rejects(readdir(join(f.data, "plugins")), {code: "ENOENT"});
    assert.deepEqual(await readdir(f.inbox), []);
  });
}

test("a new development directory protects a staged source without blocking unrelated upgrades", async t => {
  const f = await fixture(t, 2, "1.1.0");
  const installer = new PluginInstaller(f.data);
  for (const original of await createTransferBatch(join(f.root, "original"), 2)) {
    await installer.installArtifact(original.path);
  }
  const initial = new PluginManager(f.data);
  await initial.initialize();
  await initial.close();
  await writeFile(join(f.staging, "manifest.json"), JSON.stringify({schemaVersion: 1, updatesOnly: true, artifacts: f.artifacts}));
  await publish(f);

  const developmentPluginRoot = join(f.root, "development");
  await createTransferBatch(developmentPluginRoot, 1, 'throw new Error("cannot activate")', "0.1.0");
  const manager = await createInitializedPluginManager(f.data, {
    developmentPluginRoot,
    pluginImportInboxRoot: f.inbox,
    onProgress: () => {},
  });
  t.after(() => manager.close());
  const [local, regular] = f.records.map(item => item.artifact.id);
  assert.deepEqual((await manager.listInstalled()).map(item => [item.id, item.status, item.activeVersion]), [
    [local, "development", "0.1.0"], [regular, "active", "1.1.0"],
  ]);
  assert.deepEqual(await readdir(join(f.data, "plugins", local, "versions")), ["1.0.0"]);
  await assert.rejects(readFile(join(f.data, "plugins", local, "pending")), {code: "ENOENT"});
  assert.deepEqual(await readdir(f.inbox), []);
});

test("catalog planning leaves development projects unloaded and protects failed candidates", async t => {
  const f = await fixture(t);
  const developmentPluginRoot = join(f.root, "development");
  await createTransferBatch(developmentPluginRoot, 1, 'throw new Error("cannot activate")', "0.1.0");
  const events = [];
  const manager = new PluginManager(f.data, {developmentPluginRoot, events: event => events.push(event)});
  t.after(() => manager.close());
  const [local, other] = f.records.map(item => item.artifact);
  const {bytes, checksum, ...offer} = local;
  assert.equal((await manager.planPluginTransfer([other]))[0].action, "missing");
  assert.equal((await manager.planPluginTransfer([local]))[0].action, "developmentConflict");
  assert.equal((await manager.planPluginTransferOffers([offer]))[0].action, "developmentConflict");
  assert.equal((await manager.planPluginTransfer([local], new Set([local.id])))[0].action, "upgrade");
  assert.equal(events.some(event => event.code === "plugin_load_started"), false);
  await assert.rejects(readdir(join(f.data, "development-generations")), {code: "ENOENT"});
  await assert.rejects(manager.createPluginTransferResource(local.id, local.version));
  assert.equal((await manager.planPluginTransfer([local]))[0].action, "developmentConflict");
  assert.equal(events.filter(event => event.code === "development_plugin_activation_failed").length, 1);
});

async function publish(f) {
  for (let index = 0; index < f.records.length; index++) await rename(join(f.staging, `${index}.mgplugin.js.part`), join(f.staging, `${index}.mgplugin.js`));
  await rename(f.staging, importBatchDirectory(f.inbox, f.id, false));
}

test("unpublished directories are invisible, a published batch recovers on cold startup", async (t) => {
  const f = await fixture(t, 40);
  assert.equal((await installPluginArtifactInbox(f.data, f.inbox, () => {})).installedCount, 0);
  const transfer = new PluginArtifactTransferManager(f.data);
  await transfer.verifyInbox(f.records.map((record) => record.artifact), f.id);
  await publish(f);
  const result = await installPluginArtifactInbox(f.data, f.inbox, () => {});
  assert.deepEqual(result, {discoveredCount: 40, installedCount: 40});
  assert.deepEqual(await readdir(f.inbox), []);
});

test("wrong embedded identity rejects the entire batch before installing earlier entries", async (t) => {
  const f = await fixture(t);
  f.artifacts[1].id = "org.test.advertised";
  f.artifacts[1].version = "9.0.0";
  await writeFile(join(f.staging, "manifest.json"), JSON.stringify({schemaVersion: 1, artifacts: f.artifacts}));
  await assert.rejects(verifyPluginImportBatch(f.inbox, f.id, true), {code: "plugin_transfer_checksum_mismatch"});
  await publish(f);
  await assert.rejects(installPluginArtifactInbox(f.data, f.inbox, () => {}), {code: "plugin_transfer_checksum_mismatch"});
  assert.deepEqual(await readdir(f.inbox), []);
  await assert.rejects(readdir(join(f.data, "plugins")), {code: "ENOENT"});
});

test("corrupt last file and path traversal cannot publish or install an earlier entry", async (t) => {
  const f = await fixture(t);
  await chmod(join(f.staging, "1.mgplugin.js.part"), 0o644);
  await writeFile(join(f.staging, "1.mgplugin.js.part"), Buffer.alloc(f.artifacts[1].bytes));
  await assert.rejects(verifyPluginImportBatch(f.inbox, f.id, true), {code: "plugin_transfer_checksum_mismatch"});
  assert.throws(() => importBatchDirectory(f.inbox, "../escape", true), {code: "invalid_request"});
  f.artifacts[0].file = "../escape.mgplugin.js";
  await writeFile(join(f.staging, "manifest.json"), JSON.stringify({schemaVersion: 1, artifacts: f.artifacts}));
  await assert.rejects(verifyPluginImportBatch(f.inbox, f.id, true), {code: "invalid_request"});
});

test("verification binds the manifest to the caller's approved descriptors", async (t) => {
  const f = await fixture(t);
  const incoming = f.records.map((record) => record.artifact);
  incoming[0] = {...incoming[0], id: "org.test.other"};
  await assert.rejects(verifyPluginImportBatch(f.inbox, f.id, true, incoming), {code: "plugin_transfer_checksum_mismatch"});
});

test("forced same-version replacement retains and exports the replacement bytes", async (t) => {
  const f = await fixture(t, 1);
  await publish(f);
  await installPluginArtifactInbox(f.data, f.inbox, () => {});
  const [replacement] = await createTransferBatch(join(f.root, "replacement"), 1, "/* replacement */");
  await copyFile(replacement.path, join(f.inbox, "replacement.mgplugin.js"));
  await installPluginArtifactInbox(f.data, f.inbox, () => {});
  const retained = await readFile(join(f.data, "plugin-archives", replacement.artifact.id, "1.0.0.mgplugin.js"));
  assert.deepEqual(retained, await readFile(replacement.path));
  const transfer = new PluginArtifactTransferManager(f.data);
  const offered = await transfer.listExportable([{id: replacement.artifact.id, activeVersion: "1.0.0", pendingVersion: null}]);
  assert.equal(offered[0].checksum, replacement.artifact.checksum);
});
