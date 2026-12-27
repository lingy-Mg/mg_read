/**
 * 数据源项目的纯 Node.js 单源/全源驱动。
 *
 * 职责：发现工程和直接导入的单文件来源，加载执行入口并运行有界 live 链路。
 */
import { spawn } from 'node:child_process';
import { access, mkdir, mkdtemp, readFile, readdir, rm, writeFile } from 'node:fs/promises';
import { tmpdir } from 'node:os';
import { basename, delimiter, dirname, isAbsolute, join, resolve } from 'node:path';
import { pathToFileURL } from 'node:url';

import { splitPluginSourceFile } from '../../mg_read_node_runtime/src/plugin-single-file-layout.ts';
import { assertStandardSourceContract, loadSourcePackage } from './contract.js';
import { SourceTestFailure, failureFromCause } from './diagnostics.js';
import {
  collectDiscoveryContent,
  collectDiscoveryInputs,
  collectDiscoveryContinuations,
  collectDiscoveryTargets,
  runReadingSourceFlow,
} from './flow.js';
import { createSourceTestHarness } from './harness.js';
import { probeResourceGroups } from './resource.js';

const maximumBuildOutputCharacters = 2400;
const defaultStageTimeoutMs = 90000;
const maximumDiscoveryTargets = 6;
const maximumDiscoveryContinuations = 6;
const testkitWebViewCapabilities = new Map([
  ['source_webview_script_unsupported', 'javascriptEvaluation'],
  ['source_webview_cdp_unsupported', 'cdp'],
  ['source_webview_wait_unsupported', 'dynamicWait'],
  ['source_webview_interaction_required', 'visibleInteraction'],
]);

export function parseSourceTestArguments(arguments_, { cwd = process.cwd() } = {}) {
  let all = false;
  let source = null;
  let sourceFile = null;
  let searchQuery = null;
  let reportPath = null;
  let skipBuild = false;
  let repositoryRoot = resolve(cwd);
  for (let index = 0; index < arguments_.length; index += 1) {
    const argument = arguments_[index];
    if (argument === '--all') {
      all = true;
    } else if (argument === '--skip-build') {
      skipBuild = true;
    } else if (argument === '--source') {
      source = requireValue(arguments_, ++index, '--source');
    } else if (argument.startsWith('--source=')) {
      source = requireInlineValue(argument, '--source');
    } else if (argument === '--source-file') {
      sourceFile = resolve(cwd, requireValue(arguments_, ++index, '--source-file'));
    } else if (argument === '--search-query') {
      searchQuery = requireValue(arguments_, ++index, '--search-query');
    } else if (argument === '--report') {
      reportPath = resolve(cwd, requireValue(arguments_, ++index, '--report'));
    } else if (argument.startsWith('--report=')) {
      reportPath = resolve(cwd, requireInlineValue(argument, '--report'));
    } else if (argument === '--repository-root') {
      repositoryRoot = resolve(cwd, requireValue(arguments_, ++index, '--repository-root'));
    } else if (argument.startsWith('--repository-root=')) {
      repositoryRoot = resolve(cwd, requireInlineValue(argument, '--repository-root'));
    } else {
      throw new SourceTestFailure('source_cli_argument_unknown', 'cli.arguments', {});
    }
  }
  const selectors = [all, source !== null, sourceFile !== null].filter(Boolean);
  if (selectors.length !== 1 || (searchQuery !== null && sourceFile === null)) {
    throw new SourceTestFailure('source_cli_selection_invalid', 'cli.arguments', {
      all,
      hasSource: source !== null,
    });
  }
  return Object.freeze({ all, source, repositoryRoot, reportPath, skipBuild,
    ...(sourceFile === null ? {} : { sourceFile }),
    ...(searchQuery === null ? {} : { searchQuery }),
  });
}

export async function discoverSourceProjects(repositoryRoot) {
  const sourcesRoot = join(repositoryRoot, 'plugins', 'sources');
  let entries;
  try {
    entries = await readdir(sourcesRoot, { withFileTypes: true });
  } catch (error) {
    throw failureFromCause('source_projects_unavailable', 'projects.discover', error);
  }
  const projects = [];
  for (const entry of entries.sort((left, right) => left.name.localeCompare(right.name))) {
    const root = join(sourcesRoot, entry.name);
    if (entry.isFile() && entry.name.endsWith('.mgplugin.js')) {
      const source = await readDirectSource(root).catch(() => null);
      projects.push(directProject(root, source?.packageJson));
      continue;
    }
    if (!entry.isDirectory()) continue;
    const packagePath = join(root, 'package.json');
    try {
      await access(packagePath);
    } catch (_) {
      continue;
    }
    const packageJson = await loadSourcePackage(pathToFileURL(packagePath));
    if (!Array.isArray(packageJson?.mgread?.contentKinds) || packageJson.mgread.contentKinds.length === 0) continue;
    projects.push(Object.freeze({
      directory: entry.name,
      pluginId: packageJson.mgread.id,
      root,
      packageJson,
    }));
  }
  return Object.freeze(projects);
}

export async function runSourceProjects(options) {
  const startedAt = new Date();
  const available = options.sourceFile === undefined ? await discoverSourceProjects(options.repositoryRoot) : [directProject(options.sourceFile)];
  const selected = options.all || options.sourceFile !== undefined
    ? available
    : available.filter((project) =>
        project.directory === options.source
        || project.pluginId === options.source
        || project.packageJson.name === options.source);
  if (selected.length === 0) {
    throw new SourceTestFailure('source_project_not_found', 'projects.select', {});
  }
  const results = [];
  for (const project of selected) {
    results.push(await runProject(project, options));
  }
  const passed = results.filter((result) => result.status === 'passed').length;
  const partial = results.filter((result) => result.status === 'partial').length;
  const failed = results.length - passed - partial;
  const report = Object.freeze({
    schemaVersion: 1,
    mode: options.all ? 'all' : 'single',
    status: passed === results.length ? 'passed' : 'failed',
    startedAt: startedAt.toISOString(),
    durationMs: Date.now() - startedAt.getTime(),
    totals: Object.freeze({ sources: results.length, passed, partial, failed }),
    sources: Object.freeze(results),
  });
  if (options.reportPath !== null) await writeReport(options.reportPath, report);
  return report;
}

function directProject(file, packageJson = {}) {
  return Object.freeze({
    directory: basename(file, '.mgplugin.js'),
    pluginId: packageJson.mgread?.id ?? null,
    sourceFile: file,
    packageJson,
  });
}

async function readDirectSource(file) {
  if (!file.endsWith('.mgplugin.js')) {
    throw new SourceTestFailure('source_file_extension_invalid', 'projects.discover', {});
  }
  try {
    return splitPluginSourceFile(await readFile(file));
  } catch (error) {
    throw failureFromCause('source_file_invalid', 'projects.discover', error);
  }
}

async function runProject(project, options) {
  const started = Date.now();
  let harness;
  let temporaryRoot;
  const temporaryParent = resolve(tmpdir());
  try {
    if (project.sourceFile !== undefined) {
      const { packageJson, code } = await readDirectSource(project.sourceFile);
      temporaryRoot = await mkdtemp(join(temporaryParent, 'mgread-source-file-'));
      const main = join(temporaryRoot, packageJson.main);
      await mkdir(dirname(main), { recursive: true });
      await writeFile(main, code);
      project = { ...directProject(project.sourceFile, packageJson), root: temporaryRoot };
    } else if (!options.skipBuild) await runBuild(project);
    const mainPath = resolve(project.root, project.packageJson.main);
    await access(mainPath);
    const plugin = await import(`${pathToFileURL(mainPath).href}?source-test=${Date.now()}`);
    const optionalExports = [
      ...(plugin.deferredGroups === true ? ['deferredGroups'] : []),
      ...(typeof plugin.audioUsage === 'function' ? ['audioUsage'] : []),
      ...(typeof plugin.searchSuggestions === 'function' ? ['searchSuggestions'] : []),
      ...(typeof plugin.getResource === 'function' ? ['getResource'] : []),
    ];
    assertStandardSourceContract({
      plugin,
      packageJson: project.packageJson,
      pluginId: project.pluginId,
      optionalExports,
      packageMode: project.packageJson.mgread.packageMode,
      icon: project.packageJson.mgread.icon,
    });
    harness = await createSourceTestHarness({
      plugin,
      pluginId: project.pluginId,
      version: project.packageJson.version,
      fetch: globalThis.fetch,
      prefix: 'mgread-source-cli-',
      runtimeVersion: 'source-testkit-cli',
    });
    const acceptance = await readAcceptance(project.root);
    const discovery = await runProjectStage(
      'discover.root',
      () => plugin.discover({ target: null, cursor: null, collectionId: null, pageSize: 20 }),
    );
    const discoverySurfaces = [{ name: 'discover.root', items: collectDiscoveryContent(discovery) }];
    const continuations = collectDiscoveryContinuations(discovery).slice(0, maximumDiscoveryContinuations);
    const targets = collectDiscoveryTargets(discovery).slice(0, maximumDiscoveryTargets);
    for (let index = 0; index < targets.length; index += 1) {
      const target = targets[index];
      const child = await runProjectStage(
        `discover.target.${index + 1}`,
        () => plugin.discover({ target, cursor: null, collectionId: null, pageSize: 20 }),
      );
      discoverySurfaces.push({ name: `discover.target.${index + 1}`, items: collectDiscoveryContent(child) });
      for (const continuation of collectDiscoveryContinuations(child)) {
        if (continuations.length >= maximumDiscoveryContinuations) break;
        continuations.push(continuation);
      }
    }
    for (let index = 0; index < continuations.length; index += 1) {
      const continuation = continuations[index];
      const append = await runProjectStage(
        `discover.append.${index + 1}`,
        () => plugin.discover({
          target: continuation.target,
          cursor: continuation.cursor,
          collectionId: continuation.collectionId,
          pageSize: 20,
        }),
      );
      if (append?.kind !== 'append' || append.collectionId !== continuation.collectionId) {
        throw new SourceTestFailure('source_discovery_append_invalid', 'discover.append', {
          expectedCollectionId: continuation.collectionId,
          actualCollectionId: append?.collectionId ?? null,
          kind: append?.kind ?? null,
        });
      }
      discoverySurfaces.push({ name: `discover.append.${index + 1}`, items: collectDiscoveryContent(append) });
    }
    const discoveryItems = uniqueContent(discoverySurfaces.flatMap((surface) => surface.items));
    if (discoveryItems.length === 0 && collectDiscoveryInputs(discovery).length === 0) {
      throw new SourceTestFailure('source_discovery_empty', 'discover', {});
    }
    let suggestionItems = [];
    if (typeof plugin.searchSuggestions === 'function') {
      const suggestions = await runProjectStage(
        'searchSuggestions',
        () => plugin.searchSuggestions({ cursor: null, pageSize: 8 }),
      );
      suggestionItems = Array.isArray(suggestions?.items) ? suggestions.items : [];
    }
    const discoveryCandidate = discoveryItems.find((item) => nonBlank(item?.id) !== null && nonBlank(item?.title) !== null);
    const searchQueries = buildSearchQueries({
      title: discoveryCandidate?.title,
      suggestionItems,
      fallback: options.searchQuery ?? acceptance.searchQuery,
    });
    if (searchQueries.length === 0) throw new SourceTestFailure('source_search_query_missing', 'search', {});
    const flow = await withTimeout(
      runReadingSourceFlow({
        plugin,
        contentId: nonBlank(discoveryCandidate?.id),
        searchRequest: searchQueries.map((query) => ({ query, cursor: null, pageSize: 8 })),
      }),
      'flow',
      defaultStageTimeoutMs * 4,
    );
    const resourceGroups = await probeResourceGroups({
      requests: harness.resourceRequests,
      detail: flow.detail,
      discoveryItems,
      discoverySurfaces,
      searchItems: flow.searchItems,
      contents: flow.contents,
      contentKind: flow.summary.contentKind,
      fetch: globalThis.fetch,
      plugin,
    });
    const resourceStatus = aggregateResourceStatus(resourceGroups);
    const resourceFailure = resourceGroupFailure(resourceGroups);
    const status = resourceFailure === null
      ? resourceStatus === 'reachable' ? 'passed' : 'partial'
      : 'failed';
    return Object.freeze({
      pluginId: project.pluginId,
      source: project.directory,
      version: project.packageJson.version,
      status,
      durationMs: Date.now() - started,
      summary: Object.freeze({
        discoveryItems: discoveryItems.length,
        discoverySurfaces: discoverySurfaces.length,
        discoveryTargets: targets.length,
        discoveryContinuations: continuations.length,
        searchItems: flow.summary.searchItems,
        suggestionItems: suggestionItems.length,
        chapterItems: flow.summary.chapterItems,
        contentKind: flow.summary.contentKind,
        contentSamples: flow.summary.contentSamples,
        contentUnits: flow.summary.contentUnits,
        resources: harness.resourceRequests.length,
        resourceStatus,
        resourceGroups,
      }),
      ...(resourceFailure === null ? {} : { failure: resourceFailure }),
    });
  } catch (error) {
    const limitation = testkitCapabilityLimitation(error);
    if (limitation !== null) {
      return Object.freeze({
        pluginId: project.pluginId,
        source: project.directory,
        version: project.packageJson.version,
        status: 'partial',
        durationMs: Date.now() - started,
        limitation,
      });
    }
    const failure = error instanceof SourceTestFailure
      ? error
      : failureFromCause('source_project_failed', 'project', error);
    return Object.freeze({
      pluginId: project.pluginId,
      source: project.directory,
      version: project.packageJson.version,
      status: 'failed',
      durationMs: Date.now() - started,
      failure: failure.toJSON(),
    });
  } finally {
    await harness?.cleanup().catch(() => {});
    if (temporaryRoot !== undefined && dirname(resolve(temporaryRoot)) === temporaryParent) {
      await rm(temporaryRoot, { recursive: true, force: true });
    }
  }
}

function testkitCapabilityLimitation(error) {
  if (!(error instanceof SourceTestFailure)) return null;
  const capability = testkitWebViewCapabilities.get(error.code);
  if (capability === undefined) return null;
  return Object.freeze({
    kind: 'testkitWebViewCapability',
    capability,
    code: error.code,
    stage: error.stage,
    summary: error.summary,
  });
}

async function runBuild(project) {
  if (typeof project.packageJson?.scripts?.build !== 'string') {
    throw new SourceTestFailure('source_build_script_missing', 'build', {});
  }
  const npmCli = await findBundledNpmCli();
  const result = await spawnBounded(process.execPath, [npmCli, 'run', 'build'], project.root);
  if (result.exitCode !== 0) {
    throw new SourceTestFailure('source_build_failed', 'build', {
      exitCode: result.exitCode,
      outputCharacters: result.output.length,
    });
  }
}

async function findBundledNpmCli() {
  const executableDirectory = dirname(process.execPath);
  const candidates = [
    resolve(executableDirectory, 'node_modules', 'npm', 'bin', 'npm-cli.js'),
    resolve(executableDirectory, '..', 'lib', 'node_modules', 'npm', 'bin', 'npm-cli.js'),
  ];
  for (const candidate of candidates) {
    try {
      await access(candidate);
      return candidate;
    } catch (_) {
      // Try the next bundled Node layout.
    }
  }
  throw new SourceTestFailure('source_npm_cli_missing', 'build', {
    executable: process.execPath,
  });
}

async function readAcceptance(projectRoot) {
  try {
    return JSON.parse(await readFile(join(projectRoot, 'test', 'acceptance.json'), 'utf8'));
  } catch (error) {
    if (error?.code === 'ENOENT') return Object.freeze({});
    throw failureFromCause('source_acceptance_config_invalid', 'config', error);
  }
}

function aggregateResourceStatus(groups) {
  const values = Object.values(groups);
  if (values.some((group) => group.status === 'failed')) return 'failed';
  if (values.some((group) => group.applicable && group.status !== 'passed')) return 'unverified';
  return 'reachable';
}

function resourceGroupFailure(groups) {
  const failed = Object.entries(groups)
    .filter(([, group]) => group.status === 'failed')
    .map(([name, group]) => ({ name, failureCode: group.failureCode ?? 'source_resource_unreachable' }));
  if (failed.length === 0) return null;
  return new SourceTestFailure('source_resource_groups_failed', 'resource', { groups: failed }).toJSON();
}

function withTimeout(future, stage, timeoutMs = defaultStageTimeoutMs) {
  let timer;
  return Promise.race([
    future,
    new Promise((_, reject) => {
      timer = setTimeout(
        () => reject(new SourceTestFailure('source_stage_timeout', stage, { timeoutMs })),
        timeoutMs,
      );
    }),
  ]).finally(() => clearTimeout(timer));
}

async function runProjectStage(stage, action) {
  try {
    return await withTimeout(Promise.resolve().then(action), stage);
  } catch (error) {
    if (error instanceof SourceTestFailure) throw error;
    throw failureFromCause(`source_${stage.replaceAll('.', '_')}_failed`, stage, error);
  }
}

function spawnBounded(command, arguments_, cwd) {
  return new Promise((resolvePromise, reject) => {
    const executableDirectory = dirname(process.execPath);
    const path = [executableDirectory, process.env.PATH].filter(Boolean).join(delimiter);
    const child = spawn(command, arguments_, {
      cwd,
      env: { ...process.env, PATH: path },
      stdio: ['ignore', 'pipe', 'pipe'],
      windowsHide: true,
    });
    let output = '';
    const append = (chunk) => {
      if (output.length >= maximumBuildOutputCharacters) return;
      output += chunk.toString('utf8').slice(0, maximumBuildOutputCharacters - output.length);
    };
    child.stdout.on('data', append);
    child.stderr.on('data', append);
    child.once('error', (error) => reject(failureFromCause('source_build_start_failed', 'build', error)));
    child.once('close', (exitCode) => resolvePromise({ exitCode: exitCode ?? -1, output }));
  });
}

async function writeReport(path, report) {
  const resolvedPath = isAbsolute(path) ? path : resolve(path);
  await mkdir(dirname(resolvedPath), { recursive: true });
  await writeFile(resolvedPath, `${JSON.stringify(report, null, 2)}\n`, 'utf8');
}

function requireValue(arguments_, index, option) {
  const value = arguments_[index];
  if (typeof value !== 'string' || value.length === 0 || value.startsWith('--')) {
    throw new SourceTestFailure('source_cli_value_missing', 'cli.arguments', { option });
  }
  return value;
}

function requireInlineValue(argument, option) {
  const value = argument.slice(option.length + 1);
  if (value.length === 0) throw new SourceTestFailure('source_cli_value_missing', 'cli.arguments', { option });
  return value;
}

function nonBlank(value) {
  if (typeof value !== 'string') return null;
  const normalized = value.trim();
  return normalized.length === 0 ? null : normalized;
}

function uniqueContent(items) {
  const seen = new Set();
  const values = [];
  for (const item of items) {
    const id = nonBlank(item?.id);
    if (id === null || seen.has(id)) continue;
    seen.add(id);
    values.push(item);
  }
  return Object.freeze(values);
}

function buildSearchQueries({ title, suggestionItems, fallback }) {
  const queries = [];
  const add = (value) => {
    const normalized = nonBlank(value);
    if (normalized !== null && !queries.includes(normalized) && queries.length < 4) queries.push(normalized);
  };
  const normalizedTitle = nonBlank(title);
  add(normalizedTitle);
  if (normalizedTitle !== null) {
    add(normalizedTitle.replace(/^[《「『【](.*)[》」』】]$/u, '$1'));
    add(normalizedTitle.split(/[：:（(]/u, 1)[0]);
  }
  for (const item of suggestionItems) add(item?.query);
  add(fallback);
  return Object.freeze(queries);
}
