// Adapted from Pi Durable's 15-real-model example. One process owns the
// session at a time; a stable request ID lets a replacement retry admission.
import { readFile } from "node:fs/promises";
import { join } from "node:path";
import { DatabaseSync } from "node:sqlite";
import { BACKGROUND_CONTEXT as context } from "@earendil-works/chord/context";
import * as responses from "@earendil-works/pi-ai/api/openai-responses";
import { createModels, createProvider } from "@earendil-works/pi-ai/models";
import { openaiProvider } from "@earendil-works/pi-ai/providers/openai";
import { AssistantEntry, createRegistry, defineExtension, defineTool, Harness } from "@earendil-works/pi-durable";
import { openNodeSqliteStorage } from "@earendil-works/pi-durable/storage/sqlite/node";
import { obj } from "@earendil-works/pi-schema";

const [requestId, content] = process.argv.slice(2);
if (!requestId || !content) throw new Error("Usage: pi-example REQUEST_ID 'message'");
const { SUB2API_BASE_URL: baseUrl, CREDENTIALS_DIRECTORY: credentials } = process.env;
if (!baseUrl || !credentials) throw new Error("Set SUB2API_BASE_URL and CREDENTIALS_DIRECTORY");
const apiKey = (await readFile(join(credentials, "sub2api-key"), "utf8")).trim();
if (!apiKey) throw new Error("Empty Sub2API credential");

const modelId = "gpt-6.3-astra";
const model = openaiProvider().getModels().find(m => m.id === modelId);
if (!model) throw new Error(`Missing model definition: ${modelId}`);
const provider = "sub2api";
const models = createModels();
models.setProvider(createProvider({
  id: provider,
  baseUrl,
  models: [{ ...model, provider, baseUrl }],
  api: responses,
  auth: { apiKey: { name: "Sub2API", resolve: async () => ({ auth: { apiKey } }) } },
}));

// The model can inspect the previous deployments, not shell out or read secrets.
const registry = createRegistry();
registry.install(defineExtension({
  name: "handoff",
  tools: [defineTool({
    name: "read_handoff",
    description: "Read the version numbers and markers left by earlier deployments.",
    parameters: obj({}),
    replay: "safe",
    execute: async () => {
      const db = new DatabaseSync("handoff.sqlite", { readOnly: true });
      try {
        const rows = db.prepare("SELECT version, marker FROM handoff ORDER BY version").all();
        console.error(`read_handoff: ${rows.length} rows`);
        return { output: [{ type: "text", text: JSON.stringify(rows) }] };
      } finally {
        db.close();
      }
    },
  })],
}));

const storage = await openNodeSqliteStorage("agent.sqlite");
const harness = await Harness.open(storage, { models, registry }, context);
try {
  const root = await harness.root(context, { agent: { model: { provider, modelId } } });
  harness.resume();
  const submission = await root.submit({ type: "input", requestId, content }, context);
  console.error(`submission: ${submission.id}`);
  const result = await submission.wait(context);
  if (result.status !== "done" || result.type !== "input") {
    throw new Error(`Submission failed: ${result.status}`);
  }
  const entry = await root.commit(tx => tx.entry(AssistantEntry, result.answer), context);
  const answer = entry?.model?.[0];
  if (answer?.role !== "assistant") throw new Error("Missing answer");
  for (const block of answer.content) {
    if (block.type === "text") console.log(block.text);
  }
} finally {
  await harness.close(context);
}
