// Some tests import tsc output or Cheerio directly. Match the single-file
// builder's domutils 4 adapter for those imports, without editing node_modules.
const adapter = "\nexport { isTag } from 'domhandler';\n";

if (globalThis.Bun) {
  // Bun's test loader does not implement node:module.registerHooks.
  Bun.plugin({
    name: 'domutils-selector-test',
    setup(build) {
      build.onLoad({ filter: /[/\\]node_modules[/\\]domutils[/\\]dist[/\\]index\.js$/ }, async ({ path }) => ({
        contents: await Bun.file(path).text() + adapter,
        loader: 'js',
      }));
    },
  });
} else {
  const { registerHooks } = await import('node:module');
  registerHooks({
    load(url, context, nextLoad) {
      const entry = nextLoad(url, context);
      if (!url.endsWith('/node_modules/domutils/dist/index.js')) return entry;
      return { ...entry, source: entry.source + adapter };
    },
  });
}
