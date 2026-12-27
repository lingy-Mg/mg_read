import { sourceTools } from '../../../serial-reader/tools.mjs';
export const { buildPluginArtifact, buildPluginArtifactForProject } = await sourceTools(import.meta.url);
