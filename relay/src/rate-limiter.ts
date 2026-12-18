import { DurableObject } from "cloudflare:workers";
import type { Env } from "./answer-session";

const WINDOW_MS = 60_000;

interface BucketState {
  tokens: number;
  updatedAt: number;
}

/**
 * One Durable Object instance per caller key (via idFromName). Implements a
 * token bucket with capacity `limit` and a refill rate of `limit` tokens per
 * minute. The caller passes the limit so one class can serve both per-player
 * and per-server quotas.
 */
export class RateLimiter extends DurableObject<Env> {
  override async fetch(request: Request): Promise<Response> {
    const url = new URL(request.url);
    if (url.pathname !== "/consume" || request.method !== "POST") {
      return Response.json({ error: "not found" }, { status: 404 });
    }

    let payload: { limit?: unknown };
    try {
      payload = (await request.json()) as { limit?: unknown };
    } catch {
      return Response.json({ error: "invalid json" }, { status: 400 });
    }

    const limit = payload.limit;
    if (
      typeof limit !== "number" ||
      !Number.isFinite(limit) ||
      !Number.isInteger(limit) ||
      limit < 1
    ) {
      return Response.json(
        { error: "limit must be a positive integer" },
        { status: 400 },
      );
    }

    const now = Date.now();
    const stored = this.ctx.storage.kv.get<BucketState>("bucket");
    let tokens = limit;
    let updatedAt = now;

    if (
      stored &&
      typeof stored.tokens === "number" &&
      typeof stored.updatedAt === "number"
    ) {
      tokens = Math.min(limit, Math.max(0, stored.tokens));
      updatedAt = stored.updatedAt;
      if (now > updatedAt) {
        const refill = ((now - updatedAt) * limit) / WINDOW_MS;
        tokens = Math.min(limit, tokens + refill);
      }
    }

    updatedAt = now;

    if (tokens >= 1) {
      tokens -= 1;
      this.ctx.storage.kv.put("bucket", { tokens, updatedAt });
      return Response.json({ allowed: true, remaining: tokens });
    }

    this.ctx.storage.kv.put("bucket", { tokens, updatedAt });
    const retryAfterMs = Math.max(
      1,
      Math.ceil(((1 - tokens) * WINDOW_MS) / limit),
    );
    return Response.json(
      { error: "rate_limited", retryAfterMs },
      {
        status: 429,
        headers: {
          "Retry-After": String(Math.max(1, Math.ceil(retryAfterMs / 1000))),
        },
      },
    );
  }
}
