# OpenUI eval — hy4-flash

Ran at: 2026-12-18T08:29:05.866Z
Endpoint: `https://opencode.ai/zen/go/v1/chat/completions`
Game: tools/eval/game.blacksmith.json
Prompts: 30 (requests failed: 0)

| # | Prompt | TTFB ms | 1st stmt ms | Total ms | Chars | Stmts | Root | Parse err | Unknown comp | Unresolved | Notes |
|---:|---|---:|---:|---:|---:|---:|:---:|---:|---|---:|---|
| 1 | Show me everything in your shop. | 2592 | 2813 | 4102 | 874 | 9 | yes | 0 | 0 | 0 |  |
| 2 | What iron ore and copper ingots do you ... | 1669 | 2160 | 3796 | 1098 | 10 | yes | 0 | 0 | 0 |  |
| 3 | Compare the Iron Longsword and the Stee... | 1711 | 1969 | 2837 | 672 | 9 | yes | 0 | 0 | 0 |  |
| 4 | I'm looking for a light blade under 40 ... | 2292 | 2656 | 3937 | 742 | 7 | yes | 0 | 0 | 0 |  |
| 5 | Show me my quest log. | 2085 | 2391 | 3481 | 805 | 11 | yes | 0 | 0 | 0 |  |
| 6 | What do I need to craft a Steel Warhamm... | 2102 | 2462 | 2837 | 323 | 4 | yes | 0 | 0 | 0 |  |
| 7 | Give me a quick overview of my blacksmi... | 1746 | 2021 | 2624 | 497 | 7 | yes | 0 | 0 | 0 |  |
| 8 | Chart my recent weapon sales over the l... | 1806 | 2044 | 2626 | 399 | 4 | yes | 0 | 0 | 0 |  |
| 9 | Let me change my blacksmith shop settings. | 2620 | 2825 | 4404 | 1086 | 17 | yes | 0 | 0 | 0 |  |
| 10 | Open a dialogue with the wandering merc... | 1606 | 1774 | 2887 | 609 | 5 | yes | 0 | 0 | 0 |  |
| 11 | Show the guild leaderboard for the best... | 1844 | 2261 | 3101 | 507 | 4 | yes | 0 | 0 | 0 |  |
| 12 | Show me nothing. | 1947 | 2136 | 2136 | 51 | 1 | yes | 0 | 0 | 0 |  |
| 13 | What's in my inventory? | 2235 | 2600 | 3853 | 831 | 13 | yes | 0 | 0 | 0 |  |
| 14 | I need to place a bulk order for 50 iro... | 2827 | 3127 | 4960 | 1385 | 16 | yes | 0 | 0 | 0 |  |
| 15 | Who is the best customer I've had this ... | 2554 | 2735 | 3092 | 257 | 3 | yes | 0 | 0 | 0 |  |
| 16 | Show my current equipped weapon and com... | 4090 | 4335 | 5013 | 532 | 5 | yes | 0 | 0 | 0 |  |
| 17 | I want to accept the 'Ember Forge' quest. | 1614 | 1896 | 2114 | 243 | 3 | yes | 0 | 0 | 0 |  |
| 18 | Give me a recipe for a healing potion..... | 2581 | 2975 | 3367 | 344 | 3 | yes | 0 | 0 | 0 |  |
| 19 | What items can I sell for the most gold... | 1882 | 2311 | 3216 | 698 | 6 | yes | 0 | 0 | 0 |  |
| 20 | Show a summary of my last 3 forging att... | 1688 | 1879 | 2122 | 180 | 2 | yes | 0 | 0 | 0 |  |
| 21 | Help me write a notice for the village ... | 1809 | 2232 | 2752 | 547 | 5 | yes | 0 | 0 | 0 |  |
| 22 | Change my display name to 'Bryn Ironhan... | 2202 | 2393 | 2891 | 434 | 7 | yes | 0 | 0 | 0 |  |
| 23 | What does the Blacksmith's Guild requir... | 1751 | 1999 | 2641 | 490 | 5 | yes | 0 | 0 | 0 |  |
| 24 | Show me the dialogue options for the gu... | 2331 | 2613 | 3761 | 802 | 7 | yes | 0 | 0 | 0 |  |
| 25 | I only have 15 gold. What can I afford? | 2581 | 2786 | 3593 | 605 | 6 | yes | 0 | 0 | 0 |  |
| 26 | List every material I need for the Drag... | 1660 | 1895 | 2129 | 210 | 2 | yes | 0 | 0 | 0 |  |
| 27 | Résume-moi mon inventaire et dis-moi ce... | 1590 | 2081 | 3860 | 971 | 12 | yes | 0 | 0 | 0 |  |
| 28 | I've been running my blacksmith shop in... | 1717 | 2125 | 4818 | 2035 | 30 | yes | 0 | 0 | 0 |  |
| 29 | Show me an error message if I try to fo... | 1772 | 1953 | 2465 | 348 | 3 | yes | 0 | 0 | 0 |  |
| 30 | Rank my weapons by damage, show their w... | 2838 | 3093 | 4054 | 785 | 9 | yes | 0 | 0 | 0 |  |

## Aggregate

- Average TTFB: 2125 ms
- Average first complete statement: 2418 ms
- Average total time: 3316 ms
- Requests ok: 30/30
- Answers with root statement: 30/30
- Answers with parse errors: 0/30
- Answers with unknown components: 0/30
- Answers with unresolved references: 0/30
- Streaming/batch mismatches: 0
- Answers using declared game actions: 10/30 (30 calls; Buy (5), Equip (3), Teleport (1), AcceptQuest (1))
- Answers using undeclared actions: 0/30 (0 calls)
- Answers using ToAssistant for game effects: 0/30
- Answers with forms: 2/30 (2 forms, 6 inputs)
- Answers with forms whose inputs lack $ bindings: 0/30 (0 forms, 0 unbound inputs)
- Answers using catalog ids: 8/30 (27 calls; iron_shortsword (8), steel_sword (4), emberblade (4), oak_shield (4), iron_bulwark (4), aegis_of_dawn (3))
- Answers using invented catalog ids: 0/30 (0 calls)
