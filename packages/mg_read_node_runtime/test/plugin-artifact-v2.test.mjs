/**
 * Runtime 双 artifact、v2 传输与 icon loopback 投影测试。
 * 职责：覆盖单文件完整性、安装事务、传输格式和失败隐私 canary。
 * 注意：fixture 仅在临时目录内创建，不执行 npm 或插件构建子进程。
 */
import assert from "node:assert/strict";
import { access, copyFile, mkdir, mkdtemp, readFile, rm, writeFile } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import test from "node:test";

import {
  createPluginSingleFile,
  MAX_PLUGIN_ICON_BYTES,
  parsePluginSingleFile,
  PluginInstaller,
  PluginManager,
  PluginSingleFileError,
  readPluginProject,
} from "../dist/index.js";
import { PluginIconResources } from "../dist/plugin-icon-resources.js";
import {
  isPluginTransferArtifact,
  PluginArtifactTransferManager,
} from "../dist/plugin-artifact-transfer.js";
import { crc32 } from "../dist/lan-sync-checksum.js";
import { installPluginArtifactInbox } from "../dist/plugin-artifact-inbox.js";

async function temporaryDirectory(t, prefix) {
  const root = await mkdtemp(join(tmpdir(), prefix));
  t.after(() => rm(root, { force: true, recursive: true }));
  return root;
}

async function createSingleFileProject(root) {
  await Promise.all([
    mkdir(join(root, "dist"), { recursive: true }),
    mkdir(join(root, "assets"), { recursive: true }),
  ]);
  const packageJson = {
    name: "@mgread-plugin/single-file-fixture",
    version: "2.1.0",
    type: "module",
    main: "dist/index.mjs",
    engines: { node: ">=24" },
    mgread: {
      schemaVersion: 1,
      id: "org.mgread.single-file-fixture",
      displayName: "Single file fixture",
      description: "可读说明 */ 继续显示",
      sourceUrl: "https://fixture.example/",
      pluginApi: 1,
      contentKinds: ["novel"],
      icon: "assets/icon.png",
    },
  };
  const lock = {
    name: packageJson.name,
    version: packageJson.version,
    lockfileVersion: 3,
    requires: true,
    packages: { "": { name: packageJson.name, version: packageJson.version } },
  };
  const code = `/** @type {import("../../types/dispatcher").DispatcherOptions} */
import { createHash } from "node:crypto";
export function activate() { createHash("sha256"); }
export function discover() { return { kind: "document", document: { components: [] } }; }
export function search() { return { items: [], nextCursor: null, totalCount: 0 }; }
export function getDetail() { throw new Error("unused"); }
export function getChapters() { return { items: [] }; }
export function getContent() { throw new Error("unused"); }
`;
  await Promise.all([
    writeFile(join(root, "package.json"), `${JSON.stringify(packageJson, null, 2)}\n`),
    writeFile(join(root, "package-lock.json"), `${JSON.stringify(lock, null, 2)}\n`),
    writeFile(join(root, "dist", "index.mjs"), code),
    writeFile(join(root, "assets", "icon.png"), Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a])),
  ]);
  return { code, packageJson };
}

test("icon tokens honor project size limits at read time and expire in issuance order", async (t) => {
  const root = await temporaryDirectory(t, "mgread-icon-");
  await createSingleFileProject(root);
  const icons = new PluginIconResources(root);
  const { descriptor } = await readPluginProject(root);
  const issue = async (icon) => {
    const result = await icons.project({ id: descriptor.id }, new Map(), "http://127.0.0.1", { ...descriptor, icon });
    return new URL(result.iconUrl).pathname.split("/").at(-1);
  };
  const first = await issue(descriptor.icon);
  const path = join(root, descriptor.icon);
  await writeFile(path, Buffer.alloc(MAX_PLUGIN_ICON_BYTES));
  assert.equal((await readPluginProject(root)).descriptor.id, descriptor.id);
  assert.equal((await icons.consume(first)).body.byteLength, MAX_PLUGIN_ICON_BYTES);
  for (const size of [MAX_PLUGIN_ICON_BYTES + 1, 0]) {
    await writeFile(path, Buffer.alloc(size));
    await assert.rejects(readPluginProject(root), { code: "plugin_package_invalid" });
    assert.equal(await icons.consume(first), undefined);
  }
  await writeFile(path, Buffer.from("fixture"));
  for (let i = 1; i < 1024; i++) await issue(`assets/icon-${i}.png`);
  assert.equal(await issue(descriptor.icon), first);
  await issue("assets/overflow.webp");
  assert.equal(await icons.consume(first), undefined);
  const replacement = await issue(descriptor.icon);
  assert.notEqual(replacement, first);
  assert.equal((await icons.consume(replacement)).mediaType, "image/png");
});

test("readable single-file v2 verifies code and icon and installs into the cold-activation tree", async (t) => {
  const root = await temporaryDirectory(t, "mgread-single-file-");
  const projectRoot = join(root, "project");
  const { code, packageJson } = await createSingleFileProject(projectRoot);
  const artifact = join(root, "fixture.mgplugin.js");
  await createPluginSingleFile(projectRoot, artifact);
  const parsed = await parsePluginSingleFile(artifact);
  const artifactBytes = await readFile(artifact);
  const header = artifactBytes.subarray(0, artifactBytes.indexOf("\n*/\n\n")).toString("utf8");
  assert.ok(header.startsWith("/* @mgread-plugin-v2\n{"));
  assert.match(header, /可读说明 \*\\\/ 继续显示/u);
  assert.doesNotMatch(header, /"data"|"main"/u);
  assert.equal(parsed.envelope.formatVersion, 2);
  assert.equal(parsed.descriptor.mgread.description, packageJson.mgread.description);
  assert.equal(parsed.descriptor.mgread.packageMode, "single-file");
  assert.equal(parsed.descriptor.mgread.id, packageJson.mgread.id);
  assert.equal(parsed.envelope.codeBytes, Buffer.byteLength(code));
  assert.equal(parsed.icon.bytes.byteLength, 8);
  const corruptIcon = Buffer.from(artifactBytes);
  const footerStart = "\n\n/* @mgread-plugin-icon\n";
  const iconOffset = corruptIcon.lastIndexOf(footerStart) + footerStart.length;
  assert.ok(iconOffset > footerStart.length);
  corruptIcon[iconOffset] = corruptIcon[iconOffset] === 65 ? 66 : 65;
  const corruptIconFile = join(root, "corrupt-icon.mgplugin.js");
  await writeFile(corruptIconFile, corruptIcon);
  await assert.rejects(parsePluginSingleFile(corruptIconFile), PluginSingleFileError);

  const dataRoot = join(root, "runtime-data");
  const installProgress = [];
  const installed = await new PluginInstaller(dataRoot, {
    onProgress: (progress) => installProgress.push(progress.detail),
  }).installArtifact(artifact);
  assert.equal(installed.descriptor.packageMode, "single-file");
  assert.equal(installed.descriptor.entry, "dist/index.mjs");
  const retained = join(dataRoot, "plugin-archives", packageJson.mgread.id, "2.1.0.mgplugin.js");
  assert.deepEqual(await readFile(retained), await readFile(artifact));
  await assert.rejects(access(join(dataRoot, "plugins", packageJson.mgread.id, "versions", "2.1.0", "package-lock.json")));
  await assert.rejects(access(join(dataRoot, "plugins", packageJson.mgread.id, "versions", "2.1.0", "node_modules")));
  assert.ok(installProgress.includes("已验证数据源插件包"));
  assert.ok(installProgress.includes("自包含数据源插件安装完成"));

  const inboxRoot = join(root, "sync-inbox");
  await mkdir(inboxRoot, { recursive: true });
  await copyFile(artifact, join(inboxRoot, "synced.mgplugin.js"));
  const syncProgress = [];
  await installPluginArtifactInbox(dataRoot, inboxRoot, (progress) => syncProgress.push(progress.detail));
  assert.ok(syncProgress.includes("自包含数据源插件安装完成"));
  await assert.rejects(access(join(inboxRoot, "synced.mgplugin.js")));

  const manager = new PluginManager(dataRoot);
  t.after(() => manager.close());
  await manager.initialize();
  const snapshot = (await manager.listInstalled())[0];
  assert.equal(typeof snapshot.iconUrl, "string");
  assert.match(snapshot.iconUrl, /^http:\/\/127\.0\.0\.1\/v1\/plugin-icon\//);
  const token = new URL(snapshot.iconUrl).pathname.split("/").at(-1);
  const icon = await manager.consumePluginIconResource(token);
  assert.equal(icon.mediaType, "image/png");
  assert.equal(icon.body.byteLength, 8);

  const secretCanary = "Authorization: Bearer mgread-secret-canary novel-content-canary";
  const tampered = Buffer.concat([await readFile(artifact), Buffer.from(secretCanary)]);
  const tamperedPath = join(root, "tampered.mgplugin.js");
  await writeFile(tamperedPath, tampered);
  await assert.rejects(parsePluginSingleFile(tamperedPath), PluginSingleFileError);

  const events = [];
  const failingInstaller = new PluginInstaller(dataRoot, { events: (event) => events.push(event) });
  let failure;
  try {
    await failingInstaller.installArtifact(tamperedPath);
    assert.fail("tampered artifact must fail installation");
  } catch (error) {
    failure = error;
  }
  assert.deepEqual(events.map(({ code, outcome }) => ({ code, outcome })), [
    { code: "plugin_install_started", outcome: "started" },
    { code: "plugin_install_failed", outcome: "error" },
  ]);
  assert.doesNotMatch(JSON.stringify({ events, message: failure?.message }), /mgread-secret-canary|novel-content-canary/u);
  assert.deepEqual(await readFile(retained), await readFile(artifact));

  await manager.uninstall(packageJson.mgread.id);
  assert.deepEqual(await manager.listInstalled(), []);
  const restartedManager = new PluginManager(dataRoot);
  t.after(() => restartedManager.close());
  await restartedManager.initialize();
  assert.deepEqual(await restartedManager.listInstalled(), []);
  await assert.rejects(access(retained));
  await assert.rejects(access(join(dataRoot, "plugin-data", packageJson.mgread.id)));
  await assert.rejects(access(join(dataRoot, "plugin-cache", packageJson.mgread.id)));

  await writeFile(join(projectRoot, "dist", "index.mjs"), 'const moduleName = "external-package"; await import(moduleName);\n');
  const directStartArtifact = join(root, "direct-start.mgplugin.js");
  await createPluginSingleFile(projectRoot, directStartArtifact);
  assert.equal((await parsePluginSingleFile(directStartArtifact)).code.toString("utf8"), 'const moduleName = "external-package"; await import(moduleName);\n');
});

test("a retained v1 plugin upgrades to v2, exports the new bytes, and uninstalls", async (t) => {
  const root = await temporaryDirectory(t, "mgread-single-file-upgrade-");
  const projectRoot = join(root, "project");
  const { packageJson } = await createSingleFileProject(projectRoot);
  const id = packageJson.mgread.id;
  const currentFile = join(root, "current.mgplugin.js");
  await createPluginSingleFile(projectRoot, currentFile);
  const current = await parsePluginSingleFile(currentFile);
  const previousVersion = "2.0.0";
  const previousEnvelope = JSON.stringify({
    ...current.envelope,
    formatVersion: 1,
    descriptor: { ...current.descriptor, version: previousVersion },
  }, (_key, value) => value && typeof value === "object" && !Array.isArray(value)
    ? Object.fromEntries(Object.keys(value).sort().map((key) => [key, value[key]]))
    : value);
  const previousFile = join(root, "previous.mgplugin.js");
  const previousBytes = Buffer.concat([
    Buffer.from(`// @mgread-plugin-v1 ${Buffer.from(previousEnvelope).toString("base64url")}\n`),
    current.code,
  ]);
  await writeFile(previousFile, previousBytes);
  const previous = await parsePluginSingleFile(previousFile);
  assert.equal(previous.envelope.formatVersion, 1);
  assert.deepEqual(previous.icon.bytes, current.icon.bytes);

  const dataRoot = join(root, "runtime-data");
  const installer = new PluginInstaller(dataRoot);
  await installer.installArtifact(previousFile);
  let manager = new PluginManager(dataRoot);
  try {
    await manager.initialize();
    assert.equal((await manager.listInstalled())[0].activeVersion, previousVersion);
    const legacyOffer = (await manager.listExportableArtifacts())[0];
    assert.equal(legacyOffer.checksum, crc32(previousBytes));
    await installer.installArtifact(currentFile);
    assert.equal((await manager.listInstalled())[0].activeVersion, previousVersion);
    await manager.close();

    manager = new PluginManager(dataRoot);
    await manager.initialize();
    assert.equal((await manager.listInstalled())[0].activeVersion, packageJson.version);
    const [currentOffer] = await manager.listExportableArtifacts();
    assert.equal(currentOffer.checksum, crc32(await readFile(currentFile)));
    const retained = join(dataRoot, "plugin-archives", id, `${packageJson.version}.mgplugin.js`);
    assert.deepEqual(await readFile(retained), await readFile(currentFile));
    await manager.uninstall(id);
    assert.deepEqual(await manager.listInstalled(), []);
    await assert.rejects(access(retained));
  } finally {
    await manager.close();
  }
});

test("an editable JS source installs and upgrades directly and retains its original file bytes", async (t) => {
  const root = await temporaryDirectory(t, "mgread-editable-source-");
  const { code } = await createSingleFileProject(join(root, "fixture"));
  const id = "org.mgread.editable-source";
  const icon = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  const artifact = join(root, "editable.mgplugin.js");
  const writeSource = async (version, title, footer) => {
    const metadata = {
      id, version, displayName: title, sourceUrl: "https://fixture.example/", pluginApi: 1,
      contentKinds: ["novel"], r18: true, icon: { mediaType: "image/png", encoding: "base64" },
    };
    const file = ["/* @mgread-source-v1", JSON.stringify(metadata, null, 2), "*/", code,
      "/* @mgread-source-icon", footer, "*/", ""].join("\n").replaceAll("\n", "\r\n");
    await writeFile(artifact, file);
    return Buffer.from(file);
  };
  await writeSource("1.0.0", "Single file", Buffer.from("invalid icon").toString("base64"));
  await assert.rejects(parsePluginSingleFile(artifact), PluginSingleFileError);
  const previous = await writeSource("1.0.0", "Single file", icon.toString("base64"));
  const parsed = await parsePluginSingleFile(artifact);
  assert.equal(parsed.envelope.formatVersion, "source-v1");
  assert.equal(parsed.descriptor.mgread.r18, true);
  assert.deepEqual(parsed.icon.bytes, icon);
  const dataRoot = join(root, "runtime-data");
  const installer = new PluginInstaller(dataRoot);
  await installer.installArtifact(artifact);

  let manager = new PluginManager(dataRoot);
  try {
    await manager.initialize();
    assert.equal((await manager.listInstalled())[0].activeVersion, "1.0.0");
    assert.equal((await manager.listExportableArtifacts())[0].checksum, crc32(previous));
    const current = await writeSource("1.0.1", "Edited single file", icon.toString("base64"));
    await installer.installArtifact(artifact);
    await manager.close();
    manager = new PluginManager(dataRoot);
    await manager.initialize();
    assert.equal((await manager.listInstalled())[0].activeVersion, "1.0.1");
    const retained = join(dataRoot, "plugin-archives", id, "1.0.1.mgplugin.js");
    assert.deepEqual(await readFile(retained), current);
    await manager.uninstall(id);
    await assert.rejects(access(retained));
  } finally {
    await manager.close();
  }
});

test("artifact transfer v2 lists both retained formats and rejects v1-shaped items", async (t) => {
  const root = await temporaryDirectory(t, "mgread-artifact-transfer-");
  const archive = Buffer.from("legacy archive bytes");
  const single = Buffer.from("single file bytes");
  const archiveRoot = join(root, "plugin-archives", "org.example.source");
  const singleRoot = join(root, "plugin-archives", "org.example.single");
  await Promise.all([mkdir(archiveRoot, { recursive: true }), mkdir(singleRoot, { recursive: true })]);
  await Promise.all([
    writeFile(join(archiveRoot, "1.2.0.mgplugin"), archive),
    writeFile(join(singleRoot, "1.0.0.mgplugin.js"), single),
  ]);
  const manager = new PluginArtifactTransferManager(root);
  t.after(() => manager.dispose());
  const listed = await manager.listExportable([
    { id: "org.example.source", activeVersion: "1.2.0", pendingVersion: null },
    { id: "org.example.single", activeVersion: "1.0.0", pendingVersion: null },
  ]);
  assert.deepEqual(listed, [
    { bytes: single.length, developmentFingerprint: null, developmentRevision: null, format: "singleFile", id: "org.example.single", provenance: "installed", checksum: crc32(single), version: "1.0.0" },
    { bytes: archive.length, developmentFingerprint: null, developmentRevision: null, format: "archive", id: "org.example.source", provenance: "installed", checksum: crc32(archive), version: "1.2.0" },
  ]);
  assert.equal(isPluginTransferArtifact({ bytes: 1, id: "org.example.old", checksum: "0".repeat(8), version: "1.0.0" }), false);
});

test("development planning updates replicas and forced sync overwrites conflicts", async (t) => {
  const root = await temporaryDirectory(t, "mgread-development-plan-");
  const manager = new PluginArtifactTransferManager(root);
  t.after(() => manager.dispose());
  const incoming = {
    bytes: 16,
    developmentFingerprint: "a".repeat(64),
    developmentRevision: 11,
    format: "archive",
    id: "org.example.development",
    provenance: "development",
    checksum: "b".repeat(8),
    version: `0.1.1-devsync.11.${"a".repeat(64)}`,
  };

  assert.equal(manager.plan([incoming], [])[0].action, "missing");
  assert.equal(manager.plan([incoming], [{ id: incoming.id, activeVersion: `0.1.1-devsync.10.${"c".repeat(64)}`, pendingVersion: null }])[0].action, "upgrade");
  assert.equal(manager.plan([{ ...incoming, developmentRevision: 9, version: `0.1.1-devsync.9.${"a".repeat(64)}` }], [
    { id: incoming.id, activeVersion: `0.1.1-devsync.10.${"c".repeat(64)}`, pendingVersion: null },
  ])[0].action, "receiverNewer");
  assert.equal(manager.plan([incoming], [{ id: incoming.id, activeVersion: incoming.version, pendingVersion: null }])[0].action, "same");
  assert.equal(manager.plan([{ ...incoming, developmentFingerprint: null, developmentRevision: null, provenance: "installed" }], [{ id: incoming.id, activeVersion: incoming.version, pendingVersion: null }], [], new Set([incoming.id]))[0].action, "upgrade");
  assert.equal(manager.plan([incoming], [{ id: incoming.id, activeVersion: "0.1.0", pendingVersion: null }], [
    { id: incoming.id, fingerprint: "c".repeat(64), syncRevision: 12 },
  ])[0].action, "developmentConflict");
  assert.equal(manager.plan([incoming], [{ id: incoming.id, activeVersion: incoming.version, pendingVersion: null }], [], new Set([incoming.id]))[0].action, "upgrade");
  assert.equal(manager.plan([incoming], [{ id: incoming.id, activeVersion: "0.1.0", pendingVersion: null }], [
    { id: incoming.id, fingerprint: "c".repeat(64), syncRevision: 12 },
  ], new Set([incoming.id]))[0].action, "upgrade");
  assert.equal(manager.plan([{ ...incoming, developmentFingerprint: null, developmentRevision: null, provenance: "installed" }], [{ id: incoming.id, activeVersion: "0.1.0", pendingVersion: null }], [
    { id: incoming.id, fingerprint: "c".repeat(64), syncRevision: 12 },
  ], new Set([incoming.id]))[0].action, "upgrade");
});
