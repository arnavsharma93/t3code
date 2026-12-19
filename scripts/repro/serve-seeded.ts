// oxlint-disable -- Repro-only helper; this branch is never merged.
// Starts the seeded moonbase environment (with the html_render thread) and prints its URLs.
import * as NodeFSP from "node:fs/promises";
import * as NodeOS from "node:os";
import * as NodePath from "node:path";

import { SHOWCASE_ENVIRONMENTS } from "../mobile-showcase-environment.ts";
import {
  buildShowcasePairingUrl,
  issuePairingCredential,
  startShowcaseEnvironments,
} from "../mobile-showcase.ts";

process.env.T3_REPRO_HTML_THREAD = "1";
const root = await NodeFSP.mkdtemp(NodePath.join(NodeOS.tmpdir(), "t3-repro-"));
const environments = await startShowcaseEnvironments(
  root,
  () => {},
  SHOWCASE_ENVIRONMENTS.slice(0, 1),
);
const environment = environments[0]!;
const credential = await issuePairingCredential(environment.baseDir);
console.log(
  JSON.stringify({
    baseDir: environment.baseDir,
    port: environment.port,
    pairingUrl: buildShowcasePairingUrl("127.0.0.1", environment.port, credential),
  }),
);
