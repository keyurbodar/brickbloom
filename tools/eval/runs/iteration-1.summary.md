# OpenUI eval — hy4-flash

Ran at: 2026-12-18T08:25:39.490Z
Endpoint: `https://opencode.ai/zen/go/v1/chat/completions`
Game: tools/eval/game.blacksmith.json
Prompts: 30 (requests failed: 0)

| # | Prompt | TTFB ms | 1st stmt ms | Total ms | Chars | Stmts | Root | Parse err | Unknown comp | Unresolved | Notes |
|---:|---|---:|---:|---:|---:|---:|:---:|---:|---|---:|---|
| 1 | Show me everything in your shop. | 2589 | 2987 | 4091 | 883 | 9 | yes | 0 | 0 | 0 |  |
| 2 | What iron ore and copper ingots do you ... | 1788 | 2041 | 3269 | 945 | 9 | yes | 1 | 0 | 0 | type-mismatch:1 |
| 3 | Compare the Iron Longsword and the Stee... | 2848 | 3097 | 3824 | 300 | 3 | yes | 0 | 0 | 0 |  |
| 4 | I'm looking for a light blade under 40 ... | 1767 | 2051 | 2463 | 375 | 4 | yes | 1 | 0 | 0 | type-mismatch:1 |
| 5 | Show me my quest log. | 2238 | 2530 | 3487 | 634 | 10 | yes | 1 | 0 | 0 | type-mismatch:1 |
| 6 | What do I need to craft a Steel Warhamm... | 1626 | 2068 | 2659 | 461 | 4 | yes | 1 | 0 | 0 | type-mismatch:1 |
| 7 | Give me a quick overview of my blacksmi... | 2236 | 2484 | 2924 | 397 | 7 | yes | 0 | 0 | 0 |  |
| 8 | Chart my recent weapon sales over the l... | 1674 | 1833 | 2440 | 405 | 5 | yes | 0 | 0 | 0 |  |
| 9 | Let me change my blacksmith shop settings. | 2652 | 2816 | 3955 | 659 | 11 | yes | 0 | 0 | 0 |  |
| 10 | Open a dialogue with the wandering merc... | 1527 | 1696 | 2788 | 638 | 6 | yes | 0 | 0 | 0 |  |
| 11 | Show the guild leaderboard for the best... | 1764 | 2176 | 3486 | 636 | 5 | yes | 0 | 0 | 0 |  |
| 12 | Show me nothing. | 1683 | 1866 | 1866 | 52 | 1 | yes | 0 | 0 | 0 |  |
| 13 | What's in my inventory? | 1561 | 1837 | 2853 | 649 | 9 | yes | 0 | 0 | 0 |  |
| 14 | I need to place a bulk order for 50 iro... | 2003 | 2349 | 3333 | 489 | 6 | yes | 0 | 0 | 0 |  |
| 15 | Who is the best customer I've had this ... | 2181 | 2359 | 3276 | 469 | 5 | yes | 0 | 0 | 0 | stream!=batch |
| 16 | Show my current equipped weapon and com... | 1794 | 2077 | 3073 | 749 | 7 | yes | 0 | 0 | 0 |  |
| 17 | I want to accept the 'Ember Forge' quest. | 1541 | 1719 | 2402 | 382 | 5 | yes | 0 | 0 | 0 |  |
| 18 | Give me a recipe for a healing potion..... | 1731 | 1992 | 2414 | 275 | 2 | yes | 1 | 0 | 0 | type-mismatch:1 |
| 19 | What items can I sell for the most gold... | 1722 | 2009 | 3310 | 781 | 8 | yes | 0 | 0 | 0 |  |
| 20 | Show a summary of my last 3 forging att... | 2251 | 2444 | 3280 | 538 | 9 | yes | 0 | 0 | 0 |  |
| 21 | Help me write a notice for the village ... | 1699 | 2072 | 3494 | 962 | 10 | yes | 0 | 0 | 0 |  |
| 22 | Change my display name to 'Bryn Ironhan... | 1633 | 1815 | 2285 | 359 | 6 | yes | 0 | 0 | 0 |  |
| 23 | What does the Blacksmith's Guild requir... | 2463 | 2695 | 2963 | 254 | 3 | yes | 0 | 0 | 0 |  |
| 24 | Show me the dialogue options for the gu... | 1822 | 1980 | 2720 | 620 | 6 | yes | 0 | 0 | 0 |  |
| 25 | I only have 15 gold. What can I afford? | 1703 | 2134 | 3530 | 1015 | 10 | yes | 0 | 0 | 0 |  |
| 26 | List every material I need for the Drag... | 2206 | 2374 | 2910 | 300 | 2 | yes | 1 | 0 | 0 | type-mismatch:1 |
| 27 | Résume-moi mon inventaire et dis-moi ce... | 1849 | 2283 | 4069 | 822 | 9 | yes | 0 | 0 | 0 |  |
| 28 | I've been running my blacksmith shop in... | 2897 | 3212 | 8389 | 3556 | 33 | yes | 0 | 0 | 0 |  |
| 29 | Show me an error message if I try to fo... | 1766 | 2011 | 2424 | 293 | 3 | yes | 0 | 0 | 0 |  |
| 30 | Rank my weapons by damage, show their w... | 2394 | 2652 | 3808 | 784 | 10 | yes | 0 | 0 | 0 |  |

## Aggregate

- Average TTFB: 1987 ms
- Average first complete statement: 2255 ms
- Average total time: 3260 ms
- Requests ok: 30/30
- Answers with root statement: 30/30
- Answers with parse errors: 6/30
- Answers with unknown components: 0/30
- Answers with unresolved references: 0/30
- Streaming/batch mismatches: 1
- Answers using declared game actions: 7/30 (22 calls; Buy (4), Equip (2), AcceptQuest (1))
- Answers using undeclared actions: 0/30 (0 calls)
- Answers using ToAssistant for game effects: 0/30
- Answers with forms: 2/30 (2 forms, 6 inputs)
- Answers with forms whose inputs lack $ bindings: 0/30 (0 forms, 0 unbound inputs)
- Answers using catalog ids: 6/30 (21 calls; iron_shortsword (6), steel_sword (3), emberblade (3), oak_shield (3), iron_bulwark (3), aegis_of_dawn (3))
- Answers using invented catalog ids: 0/30 (0 calls)
