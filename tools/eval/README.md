# OpenUI eval

Measure how well the relay LLM chain writes valid OpenUI Lang for `relay/library.spec.json`.

Run with Node from `/home/ubuntu/.local/node/bin`:
`node tools/eval/run.mjs [--model <name>] [--limit N] [--only <index>]`

- Models: `iceman-contributor-free` (default), `subq-savant-1.4-free`, `hy4-flash`.
- `--limit N` runs the first N prompts; `--only 5` runs prompt 5 (1-based, comma list allowed).
- Mirrors a real relay request by appending the `## This game` section from `tools/eval/game.blacksmith.json` using the same assembly as `relay/src/game-prompt.ts`; `--game none` disables it, `--game <path>` loads another `game.<name>.json` plus `library/games/<name>.actions.json`.
- Parses answers against the spec merged with the game's declared actions (`mergeGameActions`), so declared actions are valid and undeclared actions/ids are flagged.
- Uses `OPENCODE_API_KEY` or parses `~/.config/openui-roblox/secrets.env`; key is never logged.
- Streams with concurrency 4, retries 429/5xx twice, always exits 0, and prints the summary table.
- Writes `build/eval/<model>/<n>.txt` and `summary.{json,md}`; no build step beyond existing lang-core dist.
