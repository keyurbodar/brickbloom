import { Hono } from "hono";
import { AnswerSession, type Env } from "./answer-session";

export { AnswerSession };

const app = new Hono<{ Bindings: Env }>();

function constantTimeEqual(a: string, b: string): boolean {
  const encoder = new TextEncoder();
  const left = encoder.encode(a);
  const right = encoder.encode(b);
  let diff = left.byteLength ^ right.byteLength;
  const length = Math.max(left.byteLength, right.byteLength);
  for (let i = 0; i < length; i++) {
    diff |= (left[i] ?? 0) ^ (right[i] ?? 0);
  }
  return diff === 0;
}

app.get("/healthz", (c) => c.json({ ok: true }));

app.use("/v1/*", async (c, next) => {
  const header = c.req.header("Authorization") ?? "";
  const secret = c.env.RELAY_SECRET;
  const expected = secret ? `Bearer ${secret}` : "";
  if (!secret || !constantTimeEqual(header, expected)) {
    return c.json({ error: "unauthorized" }, 401);
  }
  await next();
});

app.post("/v1/answers", async (c) => {
  let payload: { messages?: unknown };
  try {
    payload = (await c.req.json()) as { messages?: unknown };
  } catch {
    return c.json({ error: "invalid json" }, 400);
  }

  const messages = payload.messages;
  if (
    !Array.isArray(messages) ||
    messages.length === 0 ||
    !messages.every(
      (message) =>
        message !== null &&
        typeof message === "object" &&
        typeof (message as { role?: unknown }).role === "string" &&
        typeof (message as { content?: unknown }).content === "string",
    )
  ) {
    return c.json(
      { error: "messages must be a non-empty array of {role, content} strings" },
      400,
    );
  }

  const id = crypto.randomUUID();
  const stub = c.env.ANSWER_SESSION.get(
    c.env.ANSWER_SESSION.idFromName(id),
  );
  const startResponse = await stub.fetch("https://answer-session/start", {
    method: "POST",
    headers: { "Content-Type": "application/json" },
    body: JSON.stringify({ messages }),
  });
  if (!startResponse.ok) {
    return c.json({ error: "failed to start answer" }, 502);
  }

  return c.json({ id });
});

app.get("/v1/answers/:id/stream", async (c) => {
  const id = c.req.param("id");
  const stub = c.env.ANSWER_SESSION.get(
    c.env.ANSWER_SESSION.idFromName(id),
  );
  return stub.fetch("https://answer-session/stream");
});

app.get("/v1/answers/:id/poll", async (c) => {
  const afterRaw = c.req.query("after") ?? "0";
  if (!/^\d+$/.test(afterRaw)) {
    return c.json({ error: "after must be a non-negative integer" }, 400);
  }
  const id = c.req.param("id");
  const stub = c.env.ANSWER_SESSION.get(
    c.env.ANSWER_SESSION.idFromName(id),
  );
  return stub.fetch(`https://answer-session/poll?after=${afterRaw}`);
});

app.notFound((c) => c.json({ error: "not found" }, 404));

app.onError((error, c) => {
  console.error("[relay] request failed", error);
  return c.json({ error: "internal error" }, 500);
});

export default app;
