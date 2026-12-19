// oxlint-disable -- Repro-only seed script; this branch is never merged.
/**
 * Adds one thread of html_render pages to a stopped server's database, the way a
 * provider turn would: a user message, then one `mcp__t3-code__html_render` tool item
 * per page. The events go through the server's own event store, projections and
 * event sink; the page files are written like HtmlRender.publish does (bootstrap
 * injected, stored as `<attachmentId>.html` so the asset route serves the real
 * `Content-Security-Policy: sandbox ...` header).
 *
 * usage: node apps/server/repro/seedHtmlThread.ts <baseDir> <projectId> <threadId> <pagesDir>
 */
import * as NodeFS from "node:fs";
import * as NodePath from "node:path";

import * as NodeCrypto from "@effect/platform-node/NodeCrypto";
import * as NodeServices from "@effect/platform-node/NodeServices";
import {
  EventId,
  MessageId,
  ProjectId,
  RunId,
  ThreadId,
  TurnItemId,
} from "@t3tools/contracts";
import { injectHtmlRenderBootstrap } from "@t3tools/shared/htmlRender";
import * as DateTime from "effect/DateTime";
import * as Effect from "effect/Effect";
import * as Layer from "effect/Layer";

import { createAttachmentId } from "../src/attachmentStore.ts";
import * as EventSink from "../src/orchestration-v2/EventSink.ts";
import * as EventStore from "../src/orchestration-v2/EventStore.ts";
import * as ProjectionStore from "../src/orchestration-v2/ProjectionStore.ts";
import * as SqlitePersistence from "../src/persistence/Sqlite.ts";
import {
  TEST_MODEL_SELECTION,
  makeDynamicToolItem,
  makeMessage,
  makeRun,
  makeThread,
  messageUpdatedEvent,
  runEvent,
  threadCreatedEvent,
  turnItemUpdatedEvent,
} from "../testkit/PersistenceFixtures.ts";

const [baseDir, projectIdArg, threadIdArg, pagesDir] = process.argv.slice(2);
if (!baseDir || !projectIdArg || !threadIdArg || !pagesDir) {
  throw new Error("usage: seedHtmlThread.ts <baseDir> <projectId> <threadId> <pagesDir>");
}

const PAGES = [
  { file: "01-srcdoc.html", title: "1 srcdoc iframe in the page", height: 150 },
  { file: "02-script-srcdoc.html", title: "2 script sets iframe.srcdoc", height: 150 },
  { file: "03-blank.html", title: "3 script writes into about:blank (server sandbox)", height: 150 },
  { file: "04-control.html", title: "4 control, no iframe", height: 100 },
] as const;

const dbPath = NodePath.join(baseDir, "userdata", "statev2.sqlite");
const attachmentsDir = NodePath.join(baseDir, "userdata", "attachments");
const threadId = ThreadId.make(threadIdArg);

const layerDatabase = SqlitePersistence.layerFromPath(dbPath);
const layerEventStore = EventStore.layer.pipe(Layer.provideMerge(layerDatabase));
const layerProjectionStore = ProjectionStore.layer.pipe(
  Layer.provide(NodeCrypto.layerDigest),
  Layer.provideMerge(layerDatabase),
);
const layerStores = Layer.mergeAll(layerDatabase, layerEventStore, layerProjectionStore);
const layerSink = EventSink.layer.pipe(Layer.provide(layerStores));

const program = Effect.gen(function* () {
  const sink = yield* EventSink.EventSinkV2;
  const base = yield* DateTime.now;
  const at = (seconds: number) => DateTime.add(base, { seconds });
  NodeFS.mkdirSync(attachmentsDir, { recursive: true });

  const thread = makeThread(threadId, at(0), {
    projectId: ProjectId.make(projectIdArg),
    title: "Pages with iframes",
    branch: "main",
    modelSelection: TEST_MODEL_SELECTION,
  });
  const runId = RunId.make(`${threadId}-run`);
  const userMessageId = MessageId.make(`${threadId}-request`);
  const run = makeRun(threadId, runId, at(1), { userMessageId, ordinal: 1 });
  const userMessage = makeMessage(threadId, userMessageId, at(1), {
    role: "user",
    runId,
    text: "Show the four test pages",
  });
  const answerId = MessageId.make(`${threadId}-answer`);
  const answer = makeMessage(threadId, answerId, at(10), {
    role: "assistant",
    runId,
    text: "Those are the four pages.",
  });

  const items = PAGES.map((page, index) => {
    const attachmentId = createAttachmentId(threadId, "html")!;
    const html = injectHtmlRenderBootstrap(
      NodeFS.readFileSync(NodePath.join(pagesDir, page.file), "utf8"),
    );
    NodeFS.writeFileSync(NodePath.join(attachmentsDir, `${attachmentId}.html`), html);
    const reference = { attachmentId, title: page.title, height: page.height };
    return makeDynamicToolItem(threadId, TurnItemId.make(`${threadId}-item-${index}`), at(2 + index), {
      runId,
      ordinal: index,
      toolName: "mcp__t3-code__html_render",
      input: { title: page.title, height: page.height },
      output: [{ type: "text", text: JSON.stringify({ htmlRender: reference }) }],
    });
  });

  yield* sink.write({
    events: [
      threadCreatedEvent(`${threadId}:created`, thread),
      runEvent(`${threadId}:run`, "run.created", run),
      messageUpdatedEvent(`${threadId}:request`, userMessage),
      ...items.map((item, index) => turnItemUpdatedEvent(`${threadId}:item-${index}`, item)),
      messageUpdatedEvent(`${threadId}:answer`, answer),
    ],
  });
  console.log(`seeded thread ${threadId} with ${items.length} html_render pages`);
});

await Effect.runPromise(
  program.pipe(Effect.provide(layerSink), Effect.provide(NodeServices.layer)),
);
