// oxlint-disable -- Repro-only helper; this branch is never merged.
// Starts the seeded server (the thread of four html_render pages) and keeps it running.
// Writes {baseDir, port} to the file given as the first argument. Issues no pairing code.
import * as NodeFS from "node:fs";
import * as NodeFSP from "node:fs/promises";
import * as NodeOS from "node:os";
import * as NodePath from "node:path";

import { SHOWCASE_ENVIRONMENTS } from "../../mobile-showcase-environment.ts";
import { startShowcaseEnvironments } from "../../mobile-showcase.ts";

process.env.T3_REPRO_HTML_THREAD = "1";
const infoFile = process.argv[2];
if (!infoFile) throw new Error("usage: serve.ts <info-file>");
const root = await NodeFSP.mkdtemp(NodePath.join(NodeOS.tmpdir(), "t3-repro-"));
const environments = await startShowcaseEnvironments(root, () => {}, SHOWCASE_ENVIRONMENTS.slice(0, 1));
const environment = environments[0]!;
NodeFS.writeFileSync(infoFile, JSON.stringify({ baseDir: environment.baseDir, port: environment.port }));
console.log(`seeded server ready on port ${environment.port}`);
