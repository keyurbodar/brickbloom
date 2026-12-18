# Streaming quality

Run: `~/.rokit/bin/lune run tools/bench/streaming-quality`

## Method

Every `.oui` answer in `library/examples` (15 files) is streamed into a fresh `Session` with the real `Components.library` (`src/OpenUI/components/init.luau`), `Themes.clean`, and the mock Roblox instances from `tests/mock/roblox.luau`.
Each run splits the answer into fixed-size chunks of 1, 8, or 32 UTF-8 characters, calls `session:append(chunk)` and flushes the deferred frame callback so each chunk produces one render, then calls `session:finish()` for the final non-streaming render.
The harness is deterministic: the session host receives an injected `clock` that advances 0.5 ms per call (below `Session`'s 4 ms slow-render budget, so the delayed-render path never triggers) and an injected `task` table whose `defer`/`delay`/`spawn` callbacks are only queued; matching fake `os.clock`/`task` globals are installed before modules load, `host.defer` is flushed explicitly once per chunk, and no randomness is used.

Definitions:

- **First-visible chunk**: 1-based chunk index whose render first leaves at least one mounted instance under the session parent.
- **Renders**: number of `Session.render` calls during the streamed run (one per chunk that scheduled a frame plus the final `finish()` render).
- **Churn**: instances destroyed and then recreated at the same logical reconciler key (element `typeName`/`statementId`/`componentId`, explicit `Key`, or child index). Instances are tracked by identity; destroyed-only placeholders (for example the root panel's streaming skeleton) are not churn. Created and destroyed totals are recorded per run alongside this count.
- **Layout shifts**: count of change events where a previously mounted instance's `LayoutOrder` or `Parent` differs from its previous observation after it first appeared (observed after every render).
- **Final instances**: descendant instances mounted under the session parent after `finish()`.
- **Matches oneshot**: the final streamed tree equals a fresh one-shot `setResponse(fullAnswer, false)` render, comparing each node's `ClassName`, `Name`, `Text`, and ordered child hierarchy.

## 1-character chunks

| Example | First-visible chunk | Renders | Churn | Layout shifts | Final instances | Matches oneshot |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| 01-blacksmith-shop.oui | 32 | 500 | 0 | 2 | 197 | yes |
| 02-npc-dialogue.oui | 29 | 426 | 0 | 2 | 88 | yes |
| 03-quest-offer.oui | 29 | 431 | 0 | 2 | 100 | yes |
| 04-daily-rewards.oui | 31 | 775 | 0 | 2 | 221 | yes |
| 05-leaderboard.oui | 28 | 463 | 0 | 2 | 100 | yes |
| 06-settings-form.oui | 85 | 531 | 0 | 2 | 92 | yes |
| 07-trade-confirm.oui | 31 | 463 | 0 | 2 | 121 | yes |
| 08-crafting-recipe.oui | 42 | 778 | 0 | 2 | 245 | yes |
| 09-pet-stats.oui | 27 | 528 | 0 | 2 | 104 | yes |
| 10-event-countdown.oui | 36 | 507 | 0 | 2 | 76 | yes |
| 11-inventory-grid.oui | 27 | 796 | 0 | 2 | 293 | yes |
| 12-team-vote.oui | 34 | 562 | 0 | 2 | 76 | yes |
| 13-bug-report-form.oui | 30 | 656 | 0 | 2 | 73 | yes |
| 14-damage-chart.oui | 31 | 415 | 0 | 8 | 104 | yes |
| 15-shop-tabs.oui | 36 | 1028 | 0 | 2 | 179 | yes |

## 8-character chunks

| Example | First-visible chunk | Renders | Churn | Layout shifts | Final instances | Matches oneshot |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| 01-blacksmith-shop.oui | 4 | 64 | 0 | 2 | 197 | yes |
| 02-npc-dialogue.oui | 4 | 55 | 0 | 1 | 88 | yes |
| 03-quest-offer.oui | 4 | 55 | 0 | 1 | 100 | yes |
| 04-daily-rewards.oui | 4 | 98 | 0 | 1 | 221 | yes |
| 05-leaderboard.oui | 4 | 59 | 0 | 1 | 100 | yes |
| 06-settings-form.oui | 11 | 72 | 0 | 2 | 92 | yes |
| 07-trade-confirm.oui | 4 | 59 | 0 | 1 | 121 | yes |
| 08-crafting-recipe.oui | 6 | 99 | 0 | 2 | 245 | yes |
| 09-pet-stats.oui | 4 | 67 | 0 | 1 | 104 | yes |
| 10-event-countdown.oui | 5 | 65 | 0 | 2 | 76 | yes |
| 11-inventory-grid.oui | 4 | 101 | 0 | 1 | 293 | yes |
| 12-team-vote.oui | 5 | 72 | 0 | 1 | 76 | yes |
| 13-bug-report-form.oui | 4 | 83 | 0 | 2 | 73 | yes |
| 14-damage-chart.oui | 4 | 53 | 0 | 4 | 104 | yes |
| 15-shop-tabs.oui | 5 | 130 | 0 | 1 | 179 | yes |

## 32-character chunks

| Example | First-visible chunk | Renders | Churn | Layout shifts | Final instances | Matches oneshot |
| --- | ---: | ---: | ---: | ---: | ---: | --- |
| 01-blacksmith-shop.oui | 1 | 17 | 0 | 0 | 197 | yes |
| 02-npc-dialogue.oui | 1 | 16 | 0 | 0 | 88 | yes |
| 03-quest-offer.oui | 1 | 15 | 0 | 0 | 100 | yes |
| 04-daily-rewards.oui | 1 | 26 | 0 | 0 | 221 | yes |
| 05-leaderboard.oui | 1 | 16 | 0 | 0 | 100 | yes |
| 06-settings-form.oui | 3 | 20 | 0 | 1 | 92 | yes |
| 07-trade-confirm.oui | 1 | 16 | 0 | 0 | 121 | yes |
| 08-crafting-recipe.oui | 2 | 26 | 0 | 1 | 245 | yes |
| 09-pet-stats.oui | 1 | 18 | 0 | 0 | 104 | yes |
| 10-event-countdown.oui | 2 | 17 | 0 | 0 | 76 | yes |
| 11-inventory-grid.oui | 1 | 26 | 0 | 0 | 293 | yes |
| 12-team-vote.oui | 2 | 19 | 0 | 0 | 76 | yes |
| 13-bug-report-form.oui | 1 | 22 | 0 | 1 | 73 | yes |
| 14-damage-chart.oui | 1 | 14 | 0 | 0 | 104 | yes |
| 15-shop-tabs.oui | 2 | 34 | 0 | 0 | 179 | yes |
