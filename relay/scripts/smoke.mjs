#!/usr/bin/env node
// Smoke test against a running relay:
//   RELAY_URL=http://127.0.0.1:8787 RELAY_SECRET=... node scripts/smoke.mjs "question"
// Prints the streamed answer text and the model that answered.

const baseUrl = (process.env.RELAY_URL || "http://127.0.0.1:8787").replace(/\/+$/, "");
const secret = process.env.RELAY_SECRET;
if (!secret) {
  console.error("RELAY_SECRET is required");
  process.exit(1);
}

const question =
  process.argv.slice(2).join(" ") ||
  "Create a small welcome card titled 'Hello Roblox' with a heading, one short sentence, and a primary button. Use only the available OpenUI components.";

const authHeaders = { Authorization: `Bearer ${secret}` };

async function main() {
  const createResponse = await fetch(`${baseUrl}/v1/answers`, {
    method: "POST",
    headers: { ...authHeaders, "Content-Type": "application/json" },
    body: JSON.stringify({
      messages: [{ role: "user", content: question }],
    }),
  });
  if (!createResponse.ok) {
    throw new Error(
      `POST /v1/answers failed: ${createResponse.status} ${await createResponse.text()}`,
    );
  }
  const { id } = await createResponse.json();
  if (!id) throw new Error("POST /v1/answers returned no id");

  const streamResponse = await fetch(`${baseUrl}/v1/answers/${id}/stream`, {
    headers: { ...authHeaders, Accept: "text/event-stream" },
  });
  if (!streamResponse.ok) {
    throw new Error(
      `GET /v1/answers/${id}/stream failed: ${streamResponse.status} ${await streamResponse.text()}`,
    );
  }

  const reader = streamResponse.body?.getReader();
  if (!reader) throw new Error("stream response had no body");
  const decoder = new TextDecoder();
  let buffer = "";
  let text = "";
  let model;
  let done = false;
  let streamError;

  let currentEvent = "message";
  const handleBlockLine = (rawLine) => {
    const line = rawLine.replace(/\r$/, "");
    if (line.startsWith("event:")) {
      currentEvent = line.slice(6).trim();
      return;
    }
    if (!line.startsWith("data:")) return;
    const data = line.slice(5).trim();
    if (!data) return;
    const parsed = JSON.parse(data);
    if (currentEvent === "delta") {
      const delta = parsed.text ?? "";
      text += delta;
      process.stdout.write(delta);
    } else if (currentEvent === "done") {
      model = parsed.model;
      done = true;
    } else if (currentEvent === "error") {
      streamError = parsed.message || "unknown stream error";
    }
  };

  const consumeBlocks = (flush = false) => {
    while (true) {
      const boundary = buffer.indexOf("\n\n");
      if (boundary === -1) break;
      const block = buffer.slice(0, boundary);
      buffer = buffer.slice(boundary + 2);
      currentEvent = "message";
      for (const line of block.split("\n")) handleBlockLine(line);
    }
    if (flush && buffer.trim()) {
      currentEvent = "message";
      for (const line of buffer.split("\n")) handleBlockLine(line);
      buffer = "";
    }
  };

  while (true) {
    const { done: streamDone, value } = await reader.read();
    if (streamDone) break;
    buffer += decoder.decode(value, { stream: true });
    consumeBlocks();
  }
  buffer += decoder.decode();
  consumeBlocks(true);

  process.stdout.write("\n");
  if (streamError) {
    throw new Error(`stream error: ${streamError}`);
  }
  if (!done) {
    throw new Error("stream ended without a done event");
  }

  console.log(`Model: ${model ?? "(not reported)"}`);
  console.log(`Answer ID: ${id}`);
}

main().catch((error) => {
  console.error(`\nSmoke test failed: ${error instanceof Error ? error.message : String(error)}`);
  process.exit(1);
});
