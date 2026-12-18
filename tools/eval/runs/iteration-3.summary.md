# OpenUI eval — hy4-flash

Ran at: 2026-12-18T08:28:14.395Z
Endpoint: `https://opencode.ai/zen/go/v1/chat/completions`
Game: tools/eval/game.blacksmith.json
Prompts: 30 (requests failed: 0)

| # | Prompt | TTFB ms | 1st stmt ms | Total ms | Chars | Stmts | Root | Parse err | Unknown comp | Unresolved | Notes |
|---:|---|---:|---:|---:|---:|---:|:---:|---:|---|---:|---|
| 1 | Show me everything in your shop. | 3008 | 3259 | 4292 | 798 | 8 | yes | 0 | 0 | 0 |  |
| 2 | What iron ore and copper ingots do you ... | 1792 | 2205 | 2441 | 227 | 2 | yes | 0 | 0 | 0 |  |
| 3 | Compare the Iron Longsword and the Stee... | 1670 | 2044 | 2805 | 518 | 5 | yes | 0 | 0 | 0 |  |
| 4 | I'm looking for a light blade under 40 ... | 1878 | 2200 | 2712 | 488 | 5 | yes | 0 | 0 | 0 |  |
| 5 | Show me my quest log. | 3780 | 3876 | 4996 | 782 | 11 | yes | 0 | 0 | 0 |  |
| 6 | What do I need to craft a Steel Warhamm... | 1765 | 1986 | 2515 | 346 | 4 | yes | 0 | 0 | 1 | unres:status; stream!=batch |
| 7 | Give me a quick overview of my blacksmi... | 2220 | 2428 | 2927 | 425 | 6 | yes | 0 | 0 | 0 |  |
| 8 | Chart my recent weapon sales over the l... | 1799 | 2180 | 2757 | 551 | 7 | yes | 0 | 0 | 0 |  |
| 9 | Let me change my blacksmith shop settings. | 1793 | 2021 | 3060 | 749 | 11 | yes | 0 | 0 | 0 |  |
| 10 | Open a dialogue with the wandering merc... | 1834 | 1937 | 3122 | 668 | 6 | yes | 0 | 0 | 0 |  |
| 11 | Show the guild leaderboard for the best... | 1656 | 2060 | 2453 | 437 | 4 | yes | 0 | 0 | 0 |  |
| 12 | Show me nothing. | 1939 | 2067 | 2067 | 62 | 1 | yes | 0 | 0 | 0 |  |
| 13 | What's in my inventory? | 1832 | 2012 | 3040 | 620 | 7 | yes | 0 | 0 | 0 |  |
| 14 | I need to place a bulk order for 50 iro... | 2912 | 3218 | 4671 | 987 | 11 | yes | 0 | 0 | 0 |  |
| 15 | Who is the best customer I've had this ... | 1943 | 2116 | 2821 | 438 | 5 | yes | 0 | 0 | 0 |  |
| 16 | Show my current equipped weapon and com... | 2882 | 3290 | 4279 | 716 | 7 | yes | 0 | 0 | 0 |  |
| 17 | I want to accept the 'Ember Forge' quest. | 1684 | 1867 | 2296 | 317 | 4 | yes | 0 | 0 | 0 |  |
| 18 | Give me a recipe for a healing potion..... | 3338 | 3780 | 4157 | 345 | 3 | yes | 0 | 0 | 0 |  |
| 19 | What items can I sell for the most gold... | 2170 | 2561 | 3255 | 616 | 6 | yes | 0 | 0 | 0 |  |
| 20 | Show a summary of my last 3 forging att... | 1921 | 2117 | 2566 | 280 | 3 | yes | 0 | 0 | 0 |  |
| 21 | Help me write a notice for the village ... | 1620 | 2159 | 2557 | 607 | 6 | yes | 0 | 0 | 0 |  |
| 22 | Change my display name to 'Bryn Ironhan... | 1672 | 1928 | 2487 | 471 | 7 | yes | 0 | 0 | 0 |  |
| 23 | What does the Blacksmith's Guild requir... | 1611 | 2059 | 2312 | 342 | 4 | yes | 0 | 0 | 0 |  |
| 24 | Show me the dialogue options for the gu... | 2049 | 2066 | 3432 | 756 | 7 | yes | 0 | 0 | 0 |  |
| 25 | I only have 15 gold. What can I afford? | 1672 | 2148 | 3027 | 619 | 6 | yes | 0 | 0 | 0 |  |
| 26 | List every material I need for the Drag... | 2203 | 2369 | 2980 | 324 | 3 | yes | 0 | 0 | 0 |  |
| 27 | Résume-moi mon inventaire et dis-moi ce... | 2876 | 3336 | 5166 | 910 | 10 | yes | 0 | 0 | 0 |  |
| 28 | I've been running my blacksmith shop in... | 1920 | 2293 | 4749 | 1694 | 19 | yes | 0 | 0 | 0 |  |
| 29 | Show me an error message if I try to fo... | 1576 | 1757 | 2157 | 222 | 2 | yes | 0 | 0 | 0 |  |
| 30 | Rank my weapons by damage, show their w... | 2686 | 3041 | 4302 | 1039 | 12 | yes | 0 | 0 | 0 |  |

## Aggregate

- Average TTFB: 2123 ms
- Average first complete statement: 2413 ms
- Average total time: 3213 ms
- Requests ok: 30/30
- Answers with root statement: 30/30
- Answers with parse errors: 0/30
- Answers with unknown components: 0/30
- Answers with unresolved references: 1/30
- Streaming/batch mismatches: 1
- Answers using declared game actions: 5/30 (14 calls; Buy (3), Equip (1), AcceptQuest (1))
- Answers using undeclared actions: 0/30 (0 calls)
- Answers using ToAssistant for game effects: 0/30
- Answers with forms: 1/30 (1 forms, 2 inputs)
- Answers with forms whose inputs lack $ bindings: 0/30 (0 forms, 0 unbound inputs)
- Answers using catalog ids: 4/30 (13 calls; iron_shortsword (4), steel_sword (3), oak_shield (2), iron_bulwark (2), emberblade (1), aegis_of_dawn (1))
- Answers using invented catalog ids: 0/30 (0 calls)
