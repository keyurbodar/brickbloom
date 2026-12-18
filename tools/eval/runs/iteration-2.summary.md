# OpenUI eval — hy4-flash

Ran at: 2026-12-18T08:26:46.589Z
Endpoint: `https://opencode.ai/zen/go/v1/chat/completions`
Game: tools/eval/game.blacksmith.json
Prompts: 30 (requests failed: 0)

| # | Prompt | TTFB ms | 1st stmt ms | Total ms | Chars | Stmts | Root | Parse err | Unknown comp | Unresolved | Notes |
|---:|---|---:|---:|---:|---:|---:|:---:|---:|---|---:|---|
| 1 | Show me everything in your shop. | 3007 | 3354 | 4496 | 949 | 9 | yes | 0 | 0 | 0 |  |
| 2 | What iron ore and copper ingots do you ... | 2496 | 2622 | 2823 | 232 | 2 | yes | 0 | 0 | 0 |  |
| 3 | Compare the Iron Longsword and the Stee... | 3080 | 3511 | 3674 | 317 | 2 | yes | 0 | 0 | 0 |  |
| 4 | I'm looking for a light blade under 40 ... | 2259 | 2498 | 3027 | 468 | 4 | yes | 0 | 0 | 0 | stream!=batch |
| 5 | Show me my quest log. | 1668 | 1896 | 3322 | 725 | 10 | yes | 3 | 0 | 0 | excess-args:3 |
| 6 | What do I need to craft a Steel Warhamm... | 2354 | 2551 | 3136 | 279 | 4 | yes | 0 | 0 | 0 |  |
| 7 | Give me a quick overview of my blacksmi... | 2148 | 2456 | 3136 | 493 | 8 | yes | 0 | 0 | 0 |  |
| 8 | Chart my recent weapon sales over the l... | 1796 | 1984 | 2589 | 377 | 6 | yes | 0 | 0 | 0 |  |
| 9 | Let me change my blacksmith shop settings. | 1672 | 1908 | 3432 | 1139 | 14 | yes | 0 | 0 | 0 |  |
| 10 | Open a dialogue with the wandering merc... | 2734 | 2878 | 3814 | 585 | 5 | yes | 0 | 0 | 0 |  |
| 11 | Show the guild leaderboard for the best... | 2203 | 2652 | 3114 | 453 | 5 | yes | 0 | 0 | 0 |  |
| 12 | Show me nothing. | 2107 | 2308 | 2308 | 66 | 1 | yes | 0 | 0 | 0 |  |
| 13 | What's in my inventory? | 2402 | 2741 | 3454 | 558 | 8 | yes | 0 | 0 | 0 |  |
| 14 | I need to place a bulk order for 50 iro... | 2469 | 2911 | 3430 | 516 | 6 | yes | 0 | 0 | 0 |  |
| 15 | Who is the best customer I've had this ... | 3162 | 3443 | 3799 | 338 | 3 | yes | 0 | 0 | 0 |  |
| 16 | Show my current equipped weapon and com... | 2075 | 2424 | 3467 | 697 | 7 | yes | 0 | 0 | 0 |  |
| 17 | I want to accept the 'Ember Forge' quest. | 1834 | 2005 | 2247 | 231 | 2 | yes | 0 | 0 | 0 |  |
| 18 | Give me a recipe for a healing potion..... | 2493 | 2734 | 3235 | 246 | 2 | yes | 0 | 0 | 0 |  |
| 19 | What items can I sell for the most gold... | 1705 | 2016 | 3719 | 1289 | 14 | yes | 0 | 0 | 0 |  |
| 20 | Show a summary of my last 3 forging att... | 1775 | 2005 | 2345 | 267 | 3 | yes | 0 | 0 | 0 |  |
| 21 | Help me write a notice for the village ... | 1798 | 1953 | 2500 | 392 | 3 | yes | 0 | 0 | 0 |  |
| 22 | Change my display name to 'Bryn Ironhan... | 2805 | 2926 | 3453 | 488 | 7 | yes | 0 | 0 | 0 |  |
| 23 | What does the Blacksmith's Guild requir... | 1681 | 1883 | 2167 | 260 | 3 | yes | 0 | 0 | 0 |  |
| 24 | Show me the dialogue options for the gu... | 1577 | 1762 | 3073 | 658 | 6 | yes | 0 | 0 | 0 |  |
| 25 | I only have 15 gold. What can I afford? | 1776 | 2200 | 2705 | 397 | 4 | yes | 0 | 0 | 0 |  |
| 26 | List every material I need for the Drag... | 1924 | 2069 | 2306 | 201 | 2 | yes | 0 | 0 | 0 |  |
| 27 | Résume-moi mon inventaire et dis-moi ce... | 1759 | 2113 | 4498 | 1272 | 15 | yes | 0 | 0 | 0 |  |
| 28 | I've been running my blacksmith shop in... | 1884 | 2293 | 4610 | 1867 | 25 | yes | 0 | 0 | 0 |  |
| 29 | Show me an error message if I try to fo... | 2657 | 2857 | 3632 | 479 | 5 | yes | 0 | 0 | 0 | stream!=batch |
| 30 | Rank my weapons by damage, show their w... | 1769 | 2250 | 3299 | 969 | 12 | yes | 0 | 0 | 0 |  |

## Aggregate

- Average TTFB: 2169 ms
- Average first complete statement: 2440 ms
- Average total time: 3227 ms
- Requests ok: 30/30
- Answers with root statement: 30/30
- Answers with parse errors: 1/30
- Answers with unknown components: 0/30
- Answers with unresolved references: 0/30
- Streaming/batch mismatches: 2
- Answers using declared game actions: 4/30 (9 calls; Equip (2), Buy (1), AcceptQuest (1))
- Answers using undeclared actions: 0/30 (0 calls)
- Answers using ToAssistant for game effects: 0/30
- Answers with forms: 3/30 (3 forms, 7 inputs)
- Answers with forms whose inputs lack $ bindings: 0/30 (0 forms, 0 unbound inputs)
- Answers using catalog ids: 3/30 (8 calls; iron_shortsword (3), steel_sword (1), emberblade (1), oak_shield (1), iron_bulwark (1), aegis_of_dawn (1))
- Answers using invented catalog ids: 0/30 (0 calls)
