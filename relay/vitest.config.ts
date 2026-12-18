import { defineWorkersConfig } from "@cloudflare/vitest-pool-workers/config";

export default defineWorkersConfig({
  test: {
    poolOptions: {
      workers: {
        // Every test creates uniquely-named Durable Objects, so shared storage
        // is safe. Isolated storage snapshots SQLite WAL files while DOs are
        // still active in this pool-workers version.
        isolatedStorage: false,
        wrangler: { configPath: "./wrangler.jsonc" },
        miniflare: {
          bindings: {
            RELAY_SECRET: "test-relay-secret",
            LLM_API_KEY: "test-llm-key",
            LLM_BASE_URL: "https://llm.test/v1",
            LLM_MODELS: "model-a,model-b,model-c",
          },
        },
      },
    },
  },
});
