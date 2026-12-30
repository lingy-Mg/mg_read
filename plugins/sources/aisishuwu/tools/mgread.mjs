#!/usr/bin/env node

/**
 * MgRead 插件确定性发布工具。
 *
 * 职责：
 * - build 将全部第三方依赖内联到单个 Node 24 ESM JS，并原子写回构建入口。
 * - pack 将该入口封装为单文件信封或确定性 ZIP，压缩包不带 npm 依赖树。
 * - 向 development sync 提供只读取已有入口、不写工作区的封装函数。
 *
 * 注意：
 * - esbuild 只在开发机运行，每次构建后必须停止 helper。
 * - single-file 只允许纯 JavaScript/JSON 和 Node builtin；图标是唯一声明式资源。
 */

import { createHash, randomUUID } from 'node:crypto';
import { lstat, mkdir, readFile, readdir, rename, rm, writeFile } from 'node:fs/promises';
import { builtinModules, createRequire } from 'node:module';
import { dirname, extname, relative, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { deflateRawSync } from 'node:zlib';
import { encodePluginSingleFileV2, MAX_PLUGIN_ICON_BYTES } from '../../../../packages/mg_read_node_runtime/src/plugin-single-file-layout.ts';

const projectRoot = resolve(dirname(fileURLToPath(import.meta.url)), '..');
const ARTIFACT_LIMIT = 32 * 1024 * 1024;
const NODE_BUILTINS = new Set(
  builtinModules.flatMap((name) => [name, name.startsWith('node:') ? name.slice(5) : `node:${name}`]),
);
const crcTable = createCrcTable();

if (isMainModule()) {
  if (process.argv[2] === 'build' && process.argv.length === 3) {
    await buildBundledEntryForProject(projectRoot);
    process.stdout.write('Bundled source entry.\n');
  } else if (process.argv[2] === 'pack' && process.argv.length === 3) {
    const artifact = await buildPluginArtifact();
    const artifactsRoot = resolve(projectRoot, 'artifacts');
    const target = resolve(artifactsRoot, artifact.fileName);
    assertInside(artifactsRoot, target);
    await mkdir(artifactsRoot, { recursive: true });
    await rm(target, { force: true });
    await writeFile(target, artifact.bytes, { mode: 0o444 });
    process.stdout.write(`${relative(projectRoot, target).replaceAll('\\', '/')}\n`);
  } else {
    throw new Error('Usage: mgread build|pack');
  }
}

/** Builds this project without writing either the workspace or an output path. */
export async function buildPluginArtifact({ versionOverride } = {}) {
  return buildPluginArtifactForProject(projectRoot, { versionOverride });
}

export async function buildBundledEntryForProject(root, toolingRoot = root) {
  const packageJson = JSON.parse(await readFile(resolve(root, 'package.json'), 'utf8'));
  const code = await buildBundledCode(root, toolingRoot, 'src/index.mts', packageJson.overrides?.domutils);
  const entry = resolve(root, packageJson.main);
  assertInside(root, entry);
  const temporary = `${entry}.${randomUUID()}.part`;
  try {
    // Publish atomically so readers keep a complete generation on Windows.
    await writeFile(temporary, code, { flag: 'wx' });
    await rename(temporary, entry);
  } finally {
    await rm(temporary, { force: true });
  }
}

/** Project-root variant used by deterministic offline contract tests. */
export async function buildPluginArtifactForProject(root, { versionOverride } = {}) {
  const originalPackage = JSON.parse(await readFile(resolve(root, 'package.json'), 'utf8'));
  const packageMode = originalPackage?.mgread?.packageMode ?? 'single-file';
  validatePackage(originalPackage, packageMode, versionOverride);
  const packageJson = structuredClone(originalPackage);
  if (versionOverride !== undefined) packageJson.version = versionOverride;

  if (packageMode === 'archive') {
    const code = await readFile(resolve(root, packageJson.main));
    const bytes = await buildArchive(root, packageJson, versionOverride, code);
    assertArtifactSize(bytes);
    return {
      bytes,
      fileName: `${packageJson.mgread.id}-${packageJson.version}.mgplugin`,
      format: 'archive',
    };
  }

  const bytes = await buildSingleFile(root, packageJson);
  assertArtifactSize(bytes);
  return {
    bytes,
    fileName: `${packageJson.mgread.id}-${packageJson.version}.mgplugin.js`,
    format: 'singleFile',
  };
}

async function buildSingleFile(root, packageJson) {
  await validateSingleFileAssets(root, packageJson.mgread.icon);
  const code = await readFile(resolve(root, packageJson.main));
  const descriptor = createDescriptor(packageJson);
  const icon = descriptor.mgread.icon === undefined ? undefined : await readIcon(root, descriptor.mgread.icon);
  return encodePluginSingleFileV2(code, descriptor, icon);
}

// css-select 5 and cheerio-select 2 still call DomUtils.isTag. domutils 4
// removed that re-export; use the same domhandler predicate as Cheerio.
// Resolve relative to the importing project, including when built by the publisher.
function setupSelectorAdapter(build) {
  build.onResolve({ filter: /^domutils$/, namespace: 'file' }, ({ importer, resolveDir }) => {
    const match = /[\\/]node_modules[\\/](cheerio-select|css-select)[\\/]/u.exec(importer);
    if (match) return { path: match[1], namespace: 'selector-domutils', pluginData: resolveDir };
  });
  build.onLoad({ filter: /.*/, namespace: 'selector-domutils' }, ({ pluginData }) => ({
    contents: "export * from 'domutils'; export { isTag } from 'domhandler';",
    resolveDir: pluginData,
  }));
}

async function buildBundledCode(root, toolingRoot, entry, domutilsVersion) {
  const { build, stop } = createRequire(resolve(toolingRoot, 'package.json'))('esbuild');
  let result;
  try {
    result = await build({
      absWorkingDir: root,
      entryPoints: [entry],
      bundle: true,
      banner: { js: "import { createRequire as __mgreadCreateRequire } from 'node:module'; const require = __mgreadCreateRequire(import.meta.url);" },
      charset: 'utf8',
      conditions: ['node', 'import', 'default'],
      external: [...NODE_BUILTINS],
      format: 'esm',
      legalComments: 'none',
      loader: { '.wasm': 'base64' },
      logLevel: 'silent',
      mainFields: ['module', 'main'],
      packages: 'bundle',
      plugins: domutilsVersion?.startsWith('4.') ? [{ name: 'selector-domutils', setup: setupSelectorAdapter }] : [],
      splitting: false,
      minify: false,
      platform: 'node',
      sourcemap: false,
      target: 'node24',
      treeShaking: true,
      write: false,
    });
  } catch (error) {
    throw new Error(`Single-file bundle failed: ${formatBuildError(error)}`);
  } finally {
    await stop();
  }
  if (result.outputFiles.length !== 1) {
    throw new Error('Single-file mode must produce exactly one JavaScript output.');
  }
  const code = Buffer.from(result.outputFiles[0].contents);
  return code;
}


async function validateSingleFileAssets(root, iconPath) {
  const assetsRoot = resolve(root, 'assets');
  let entries;
  try {
    entries = await collectRegularPaths(assetsRoot);
  } catch (error) {
    if (error?.code === 'ENOENT') return;
    throw error;
  }
  const allowedIcon = iconPath === undefined ? undefined : normalizeRelative(iconPath);
  const unsupported = entries.find((entry) => normalizeRelative(relative(root, entry)) !== allowedIcon);
  if (unsupported !== undefined) {
    throw new Error(
      `Single-file mode does not publish sidecar resources: ${normalizeRelative(relative(root, unsupported))}`,
    );
  }
}

async function collectRegularPaths(directory) {
  const files = [];
  for (const entry of await readdir(directory, { withFileTypes: true })) {
    const absolute = resolve(directory, entry.name);
    if (entry.isSymbolicLink()) throw new Error('Plugin artifacts cannot contain symbolic links.');
    if (entry.isDirectory()) files.push(...(await collectRegularPaths(absolute)));
    else if (entry.isFile()) files.push(absolute);
    else throw new Error('Plugin artifacts can contain regular files only.');
  }
  return files;
}

async function readIcon(root, iconPath) {
  const normalized = normalizeRelative(iconPath);
  if (!normalized.startsWith('assets/') || extname(normalized).toLowerCase() !== '.png') {
    throw new Error('mgread.icon must name a PNG below assets/.');
  }
  const absolute = resolve(root, ...normalized.split('/'));
  assertInside(root, absolute);
  const details = await lstat(absolute);
  if (!details.isFile() || details.isSymbolicLink()) throw new Error('mgread.icon must name a regular file.');
  const bytes = await readFile(absolute);
  if (bytes.length > MAX_PLUGIN_ICON_BYTES) throw new Error(`Plugin icon exceeds ${MAX_PLUGIN_ICON_BYTES} bytes.`);
  if (!bytes.subarray(0, 8).equals(Buffer.from([137, 80, 78, 71, 13, 10, 26, 10]))) {
    throw new Error('mgread.icon is not a valid PNG file.');
  }
  return { mediaType: 'image/png', bytes: bytes.length, sha256: sha256(bytes), data: bytes.toString('base64') };
}

function createDescriptor(packageJson) {
  return {
    name: packageJson.name,
    version: packageJson.version,
    type: 'module',
    main: 'dist/index.mjs',
    engines: { node: packageJson.engines.node },
    mgread: {
      schemaVersion: packageJson.mgread.schemaVersion,
      id: packageJson.mgread.id,
      displayName: packageJson.mgread.displayName,
      ...(packageJson.mgread.description === undefined ? {} : { description: packageJson.mgread.description }),
      ...(packageJson.mgread.account === undefined ? {} : { account: packageJson.mgread.account }),
      ...(packageJson.mgread.navigation === undefined ? {} : { navigation: packageJson.mgread.navigation }),
      ...(packageJson.mgread.sourceUrl === undefined ? {} : { sourceUrl: packageJson.mgread.sourceUrl }),
      ...(packageJson.mgread.sourceState === undefined ? {} : { sourceState: packageJson.mgread.sourceState }),
      ...(packageJson.mgread.sourceStateReason === undefined ? {} : { sourceStateReason: packageJson.mgread.sourceStateReason }),
      pluginApi: packageJson.mgread.pluginApi,
      contentKinds: [...packageJson.mgread.contentKinds],
      packageMode: 'single-file',
      ...(packageJson.mgread.icon === undefined ? {} : { icon: packageJson.mgread.icon }),
    },
  };
}

async function buildArchive(root, packageJson, versionOverride, code) {
  const files = [];
  const archivePackage = structuredClone(packageJson);
  for (const key of ['dependencies', 'devDependencies', 'optionalDependencies', 'peerDependencies', 'bundledDependencies', 'bundleDependencies', 'packageManager', 'scripts', 'bin']) delete archivePackage[key];
  files.push({ path: 'package.json', bytes: Buffer.from(`${JSON.stringify(archivePackage, null, 2)}\n`) });
  files.push({ path: packageJson.main, bytes: code });
  if (packageJson.mgread.icon !== undefined) files.push({ path: packageJson.mgread.icon, bytes: await readFile(resolve(root, packageJson.mgread.icon)) });
  files.sort((left, right) => left.path.localeCompare(right.path));
  return createZip(files);
}

async function collectArchiveDirectory(root, directory, files) {
  const absolute = resolve(root, directory);
  assertInside(root, absolute);
  let entries;
  try {
    entries = await readdir(absolute, { withFileTypes: true });
  } catch (error) {
    if (error?.code === 'ENOENT') return;
    throw error;
  }
  for (const entry of entries) {
    const child = `${directory}/${entry.name}`;
    const childAbsolute = resolve(root, ...child.split('/'));
    assertInside(root, childAbsolute);
    if (entry.isSymbolicLink() || entry.name === 'node_modules') {
      throw new Error('Plugin archives cannot contain links or node_modules.');
    }
    if (entry.isDirectory()) await collectArchiveDirectory(root, child, files);
    else if (entry.isFile()) files.push({ path: child, bytes: await readFile(childAbsolute) });
    else throw new Error('Plugin archives can contain regular files only.');
  }
}

function validatePackage(value, mode, versionOverride) {
  const version = versionOverride ?? value?.version;
  if (
    typeof value?.name !== 'string' || value.name.trim().length === 0 ||
    typeof version !== 'string' || !/^\d+\.\d+\.\d+(?:-[0-9A-Za-z.-]+)?$/u.test(version) ||
    value?.type !== 'module' || value?.main !== 'dist/index.mjs' ||
    value?.mgread?.schemaVersion !== 1 || value?.mgread?.pluginApi !== 1 ||
    typeof value?.mgread?.id !== 'string' || !/^[a-z0-9]+(?:[.-][a-z0-9]+)+$/u.test(value.mgread.id) ||
    typeof value?.mgread?.displayName !== 'string' || value.mgread.displayName.trim().length === 0 ||
    (value.mgread.description !== undefined &&
      (typeof value.mgread.description !== 'string' || value.mgread.description.trim().length === 0)) ||
    !Array.isArray(value?.mgread?.contentKinds) || value.mgread.contentKinds.length === 0 ||
    value.mgread.contentKinds.some(
      (kind) => !['novel', 'manga', 'audio', 'video'].includes(kind),
    ) ||
    (value.mgread.icon !== undefined && typeof value.mgread.icon !== 'string') ||
    !['single-file', 'archive'].includes(mode) || value.manifest !== undefined ||
    value.sharedDependencies !== undefined || value.bundledDependencies !== undefined
  ) {
    throw new Error('package.json is not a supported MgRead standard plugin project.');
  }
}

function createZip(files) {
  const local = [];
  const central = [];
  let offset = 0;
  for (const file of files) {
    const name = Buffer.from(file.path, 'utf8');
    const compressed = deflateRawSync(file.bytes, { level: 9 });
    const checksum = crc32(file.bytes);
    const localHeader = Buffer.alloc(30);
    localHeader.writeUInt32LE(0x04034b50, 0);
    localHeader.writeUInt16LE(20, 4);
    localHeader.writeUInt16LE(0x0800, 6);
    localHeader.writeUInt16LE(8, 8);
    localHeader.writeUInt16LE(33, 12);
    localHeader.writeUInt32LE(checksum, 14);
    localHeader.writeUInt32LE(compressed.length, 18);
    localHeader.writeUInt32LE(file.bytes.length, 22);
    localHeader.writeUInt16LE(name.length, 26);
    local.push(localHeader, name, compressed);
    const centralHeader = Buffer.alloc(46);
    centralHeader.writeUInt32LE(0x02014b50, 0);
    centralHeader.writeUInt16LE(0x0314, 4);
    centralHeader.writeUInt16LE(20, 6);
    centralHeader.writeUInt16LE(0x0800, 8);
    centralHeader.writeUInt16LE(8, 10);
    centralHeader.writeUInt16LE(33, 14);
    centralHeader.writeUInt32LE(checksum, 16);
    centralHeader.writeUInt32LE(compressed.length, 20);
    centralHeader.writeUInt32LE(file.bytes.length, 24);
    centralHeader.writeUInt16LE(name.length, 28);
    centralHeader.writeUInt32LE((0o100444 << 16) >>> 0, 38);
    centralHeader.writeUInt32LE(offset, 42);
    central.push(centralHeader, name);
    offset += localHeader.length + name.length + compressed.length;
  }
  const centralBytes = Buffer.concat(central);
  const end = Buffer.alloc(22);
  end.writeUInt32LE(0x06054b50, 0);
  end.writeUInt16LE(files.length, 8);
  end.writeUInt16LE(files.length, 10);
  end.writeUInt32LE(centralBytes.length, 12);
  end.writeUInt32LE(offset, 16);
  return Buffer.concat([...local, centralBytes, end]);
}

function createCrcTable() {
  const table = new Uint32Array(256);
  for (let index = 0; index < table.length; index += 1) {
    let value = index;
    for (let bit = 0; bit < 8; bit += 1) value = (value & 1) === 1 ? 0xedb88320 ^ (value >>> 1) : value >>> 1;
    table[index] = value >>> 0;
  }
  return table;
}

function crc32(bytes) {
  let value = 0xffffffff;
  for (const byte of bytes) value = crcTable[(value ^ byte) & 0xff] ^ (value >>> 8);
  return (value ^ 0xffffffff) >>> 0;
}

function sha256(bytes) { return createHash('sha256').update(bytes).digest('hex'); }
function assertArtifactSize(bytes) {
  if (bytes.length > ARTIFACT_LIMIT) throw new Error(`Plugin artifact exceeds ${ARTIFACT_LIMIT} bytes.`);
}
function assertInside(root, candidate) {
  const fromRoot = relative(root, candidate);
  if (fromRoot === '' || fromRoot.startsWith('..') || fromRoot.includes(':')) {
    throw new Error('Refusing a path outside the plugin project.');
  }
}
function normalizeRelative(value) {
  const normalized = value.replaceAll('\\', '/');
  if (normalized.startsWith('/') || normalized.includes('\0') || normalized.split('/').includes('..')) {
    throw new Error('Plugin paths must stay within the project.');
  }
  return normalized;
}
function formatBuildError(error) {
  if (Array.isArray(error?.errors) && error.errors[0]?.text !== undefined) return error.errors[0].text;
  return error instanceof Error ? error.message : String(error);
}
function isMainModule() {
  return process.argv[1] !== undefined && resolve(process.argv[1]) === fileURLToPath(import.meta.url);
}
