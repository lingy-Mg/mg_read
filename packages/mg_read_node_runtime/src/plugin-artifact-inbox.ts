/**
 * Runtime 冷启动 artifact inbox 与内置种子协调器。
 *
 * 职责：
 * - 从 Runtime 私有 inbox 安装 `.mgplugin.js` 和兼容 `.mgplugin`。
 * - 按已安装 marker 对内置 artifact 执行幂等冷启动协调。
 *
 * 注意：
 * - 按单 artifact 与整批字节限制接收；不把一次传输拆成多个冷启动。
 * - 处理结果由 Runtime 统一返回。
 * - 自动更新批次只升级仍然安装的旧版本，不恢复卸载项或覆盖更高 pending。
 *
 */
import { importBatchDirectory, verifyPluginImportBatch } from "./plugin-import-batch.js";
import { mkdir, readFile, readdir, rm, stat } from "node:fs/promises";
import { resolve } from "node:path";

import type { DesktopRuntimeProgressSink } from "./desktop-runtime.js";
import { InstalledPluginCatalog } from "./plugin-catalog.js";
import { PluginInstaller } from "./plugin-installer.js";
import { MAX_PLUGIN_ARTIFACT_BYTES } from "./plugin-single-file.js";
import { MAX_PLUGIN_ARTIFACT_TRANSFER_BATCH_BYTES, parseDevelopmentVersion, PluginArtifactTransferManager } from "./plugin-artifact-transfer.js";
import type { PluginImportBatchEntry } from "./plugin-import-batch.js";

interface BundledPluginArtifact {
  readonly path: string;
  readonly pluginId: string;
  readonly version: string;
}

interface BundledPluginMarkers {
  readonly currentVersion: string | null;
  readonly disabled: boolean;
  readonly pendingVersion: string | null;
  readonly uninstallPending: boolean;
}

export interface PluginArtifactInboxSummary {
  readonly discoveredCount: number;
  readonly installedCount: number;
}

/** Installs new immutable bundled artifacts without overriding user markers. */
export async function seedBundledPluginArtifacts(
  dataRoot: string,
  bundledPluginRoot: string | undefined,
  onProgress: DesktopRuntimeProgressSink,
  catalog = new InstalledPluginCatalog(dataRoot),
): Promise<PluginArtifactInboxSummary> {
  if (bundledPluginRoot === undefined) return Object.freeze({ discoveredCount: 0, installedCount: 0 });
  const pluginsRoot = resolve(dataRoot, "plugins");
  await mkdir(pluginsRoot, { recursive: true });
  const artifacts = (await readdir(bundledPluginRoot, { withFileTypes: true }))
    .filter((entry) => entry.isFile() && isArtifactFileName(entry.name))
    .map((entry) => parseBundledPluginArtifact(entry.name, bundledPluginRoot))
    .sort((left, right) => left.path.localeCompare(right.path));
  if (artifacts.length === 0) throw new Error("Runtime bundled plugin assets are unavailable.");
  const installer = new PluginInstaller(dataRoot, { catalog, onProgress });
  let installedCount = 0;
  for (const artifact of artifacts) {
    const markers = await readBundledPluginMarkers(resolve(pluginsRoot, artifact.pluginId));
    if (markers.disabled || markers.uninstallPending ||
        markers.currentVersion === artifact.version || markers.pendingVersion === artifact.version) continue;
    await installer.installArtifact(artifact.path);
    installedCount += 1;
  }
  return Object.freeze({ discoveredCount: artifacts.length, installedCount });
}

/** Installs and consumes every bounded artifact handed off by a platform adapter. */
export async function installPluginArtifactInbox(
  dataRoot: string,
  inboxRoot: string | undefined,
  onProgress: DesktopRuntimeProgressSink,
  catalog = new InstalledPluginCatalog(dataRoot),
  isDevelopment?: (pluginId: string) => boolean,
): Promise<PluginArtifactInboxSummary> {
  if (inboxRoot === undefined) return Object.freeze({ discoveredCount: 0, installedCount: 0 });
  await mkdir(inboxRoot, { recursive: true });
  const artifacts = (await readdir(inboxRoot, { withFileTypes: true }))
    .filter((entry) => entry.isFile() && /^[a-zA-Z0-9._-]+\.mgplugin(?:\.js)?$/.test(entry.name))
    .sort((left, right) => left.name.localeCompare(right.name));
  // Validate the whole byte budget before committing the first artifact.
  let totalBytes = 0;
  for (const artifact of artifacts) {
    const metadata = await stat(resolve(inboxRoot, artifact.name));
    if (!metadata.isFile() || metadata.size <= 0 || metadata.size > MAX_PLUGIN_ARTIFACT_BYTES) {
      throw new Error("Runtime plugin import artifact is over budget.");
    }
    totalBytes += metadata.size;
    if (totalBytes > MAX_PLUGIN_ARTIFACT_TRANSFER_BATCH_BYTES) {
      throw new Error("Runtime plugin import inbox is over budget.");
    }
  }
  const installer = new PluginInstaller(dataRoot, { catalog, onProgress });
  let installedCount = 0;
  for (const artifact of artifacts) {
    const path = resolve(inboxRoot, artifact.name);
    try {
      await installer.installArtifact(path, { replaceExistingVersion: true });
      installedCount += 1;
      await rm(path, { force: true });
    } catch (error) {
      await rm(path, { force: true }).catch(() => {});
      throw error;
    }
  }
  let discoveredCount = artifacts.length;
  const batches = (await readdir(inboxRoot, {withFileTypes: true}))
    .filter((entry) => entry.isDirectory() && /^batch-[a-f0-9]{32}$/.test(entry.name))
    .sort((a, b) => a.name.localeCompare(b.name));
  for (const batch of batches) {
    const id = batch.name.slice("batch-".length);
    const root = importBatchDirectory(inboxRoot, id, false);
    try {
      const entries = await verifyPluginImportBatch(inboxRoot, id, false);
      discoveredCount += entries.length;
      for (const entry of entries) {
        if (entry.updatesOnly && (isDevelopment?.(entry.artifact.id) || !await shouldApplyUpdate(dataRoot, entry))) continue;
        await installer.installArtifact(entry.path, {replaceExistingVersion: true});
        installedCount++;
      }
    } finally {
      // Malformed batches cannot poison every future cold start. A killed
      // process leaves the complete directory for idempotent recovery.
      await rm(root, {force: true, recursive: true});
    }
  }
  return Object.freeze({discoveredCount, installedCount});
}

/** A queued automatic upgrade cannot reinstall a removed source or undo a manual upgrade. */
async function shouldApplyUpdate(dataRoot: string, entry: PluginImportBatchEntry): Promise<boolean> {
  const artifact = entry.artifact;
  const markers = await readBundledPluginMarkers(resolve(dataRoot, "plugins", artifact.id));
  if (markers.uninstallPending) return false;
  const versions = [markers.currentVersion, markers.pendingVersion].filter((version): version is string => version !== null);
  if (versions.length === 0 || versions.some(version => parseDevelopmentVersion(version) !== undefined)) return false;
  const transfer = new PluginArtifactTransferManager(dataRoot);
  return versions.every(version => transfer.plan([artifact], [{ id: artifact.id, activeVersion: version, pendingVersion: null }])[0]?.action === "upgrade");
}

function parseBundledPluginArtifact(name: string, root: string): BundledPluginArtifact {
  const match = /^([a-z0-9][a-z0-9.-]*)-(\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?)\.mgplugin(?:\.js)?$/.exec(name);
  if (match === null) throw new Error("Runtime bundled plugin artifact name is invalid.");
  return Object.freeze({ path: resolve(root, name), pluginId: match[1]!, version: match[2]! });
}

async function readBundledPluginMarkers(pluginRoot: string): Promise<BundledPluginMarkers> {
  let names: ReadonlySet<string>;
  try {
    names = new Set((await readdir(pluginRoot, { withFileTypes: true })).map((entry) => entry.name));
  } catch (error) {
    if (isMissingFile(error)) return Object.freeze({
      currentVersion: null,
      disabled: false,
      pendingVersion: null,
      uninstallPending: false,
    });
    throw error;
  }
  return Object.freeze({
    currentVersion: await readVersionMarker(pluginRoot, "current", names),
    disabled: names.has("disabled"),
    pendingVersion: await readVersionMarker(pluginRoot, "pending", names),
    uninstallPending: names.has("uninstall-pending"),
  });
}

async function readVersionMarker(pluginRoot: string, name: string, names: ReadonlySet<string>): Promise<string | null> {
  if (!names.has(name)) return null;
  const value = (await readFile(resolve(pluginRoot, name), "utf8")).trim();
  return value.length === 0 ? null : value;
}

function isArtifactFileName(name: string): boolean {
  return name.endsWith(".mgplugin") || name.endsWith(".mgplugin.js");
}

function isMissingFile(error: unknown): error is NodeJS.ErrnoException {
  return typeof error === "object" && error !== null && "code" in error &&
    (error as NodeJS.ErrnoException).code === "ENOENT";
}
