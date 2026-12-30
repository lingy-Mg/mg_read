// Some tests import tsc output or Cheerio directly. Match the single-file
// builder's domutils 4 adapter for those imports, without editing node_modules.
import { registerHooks } from 'node:module';

registerHooks({
  load(url, context, nextLoad) {
    const entry = nextLoad(url, context);
    if (!url.endsWith('/node_modules/domutils/dist/index.js')) return entry;
    return { ...entry, source: entry.source + "\nexport { isTag } from 'domhandler';\n" };
  },
});
