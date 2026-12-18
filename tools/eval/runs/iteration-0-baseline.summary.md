# OpenUI eval — hy4-flash

Ran at: 2026-12-18T08:23:02.351Z
Endpoint: `https://opencode.ai/zen/go/v1/chat/completions`
Game: tools/eval/game.blacksmith.json
Prompts: 30 (requests failed: 0)

| # | Prompt | TTFB ms | 1st stmt ms | Total ms | Chars | Stmts | Root | Parse err | Unknown comp | Unresolved | Notes |
|---:|---|---:|---:|---:|---:|---:|:---:|---:|---|---:|---|
| 1 | Show me everything in your shop. | 1767 | 2079 | 3237 | 829 | 9 | yes | 0 | 0 | 0 |  |
| 2 | What iron ore and copper ingots do you ... | 2328 | 2656 | 3330 | 408 | 5 | yes | 1 | 0 | 0 | type-mismatch:1; invented:iron_ore+copper_ingot |
| 3 | Compare the Iron Longsword and the Stee... | 1729 | 1925 | 3195 | 596 | 9 | yes | 0 | 0 | 0 |  |
| 4 | I'm looking for a light blade under 40 ... | 1819 | 2191 | 2882 | 492 | 6 | yes | 0 | 0 | 0 |  |
| 5 | Show me my quest log. | 2475 | 2814 | 3963 | 749 | 10 | yes | 0 | 0 | 0 |  |
| 6 | What do I need to craft a Steel Warhamm... | 1590 | 1965 | 3346 | 819 | 13 | yes | 2 | 0 | 0 | excess-args:2 |
| 7 | Give me a quick overview of my blacksmi... | 1657 | 1831 | 2437 | 362 | 7 | yes | 0 | 0 | 0 |  |
| 8 | Chart my recent weapon sales over the l... | 2115 | 2446 | 2875 | 326 | 4 | yes | 0 | 0 | 0 |  |
| 9 | Let me change my blacksmith shop settings. | 2254 | 2261 | 3446 | 702 | 11 | yes | 0 | 0 | 0 |  |
| 10 | Open a dialogue with the wandering merc... | 1687 | 1940 | 2648 | 457 | 5 | yes | 0 | 0 | 0 |  |
| 11 | Show the guild leaderboard for the best... | 1759 | 2055 | 3227 | 570 | 5 | yes | 0 | 0 | 0 |  |
| 12 | Show me nothing. | 1627 | 2036 | 2036 | 62 | 1 | yes | 0 | 0 | 0 |  |
| 13 | What's in my inventory? | 2568 | 2832 | 3623 | 549 | 9 | yes | 0 | 0 | 0 |  |
| 14 | I need to place a bulk order for 50 iro... | 1660 | 1931 | 3447 | 976 | 11 | yes | 0 | 0 | 0 |  |
| 15 | Who is the best customer I've had this ... | 1776 | 2269 | 2459 | 211 | 2 | yes | 0 | 0 | 0 |  |
| 16 | Show my current equipped weapon and com... | 2613 | 2908 | 4753 | 1063 | 11 | yes | 0 | 0 | 0 |  |
| 17 | I want to accept the 'Ember Forge' quest. | 2124 | 2285 | 2963 | 497 | 7 | yes | 0 | 0 | 0 |  |
| 18 | Give me a recipe for a healing potion..... | 1549 | 1890 | 4051 | 1136 | 16 | yes | 0 | 0 | 0 |  |
| 19 | What items can I sell for the most gold... | 2490 | 2893 | 3930 | 785 | 10 | yes | 0 | 0 | 0 |  |
| 20 | Show a summary of my last 3 forging att... | 2323 | 2771 | 4628 | 1187 | 17 | yes | 0 | 0 | 0 |  |
| 21 | Help me write a notice for the village ... | 2655 | 2929 | 3888 | 506 | 5 | yes | 0 | 0 | 0 |  |
| 22 | Change my display name to 'Bryn Ironhan... | 2008 | 2375 | 2807 | 340 | 5 | yes | 0 | 0 | 0 |  |
| 23 | What does the Blacksmith's Guild requir... | 1676 | 1847 | 3165 | 701 | 8 | yes | 0 | 0 | 0 |  |
| 24 | Show me the dialogue options for the gu... | 2412 | 2632 | 3525 | 636 | 6 | yes | 0 | 0 | 0 |  |
| 25 | I only have 15 gold. What can I afford? | 1644 | 1855 | 3290 | 925 | 9 | yes | 0 | 0 | 0 |  |
| 26 | List every material I need for the Drag... | 2747 | 2948 | 3268 | 209 | 2 | yes | 0 | 0 | 0 |  |
| 27 | Résume-moi mon inventaire et dis-moi ce... | 1776 | 2191 | 4090 | 829 | 8 | yes | 2 | 0 | 0 | excess-args:2 |
| 28 | I've been running my blacksmith shop in... | 1818 | 2221 | 5564 | 2215 | 36 | yes | 0 | 0 | 0 |  |
| 29 | Show me an error message if I try to fo... | 2057 | 2277 | 3472 | 659 | 8 | yes | 0 | 0 | 0 |  |
| 30 | Rank my weapons by damage, show their w... | 1777 | 2090 | 3582 | 966 | 12 | yes | 0 | 0 | 0 |  |

## Aggregate

- Average TTFB: 2016 ms
- Average first complete statement: 2311 ms
- Average total time: 3438 ms
- Requests ok: 30/30
- Answers with root statement: 30/30
- Answers with parse errors: 3/30
- Answers with unknown components: 0/30
- Answers with unresolved references: 0/30
- Streaming/batch mismatches: 0
- Answers using declared game actions: 12/30 (25 calls; Buy (6), Craft (3), Equip (2), AcceptQuest (1), Teleport (1))
- Answers using undeclared actions: 0/30 (0 calls)
- Answers using ToAssistant for game effects: 0/30
- Answers with forms: 0/30 (0 forms, 0 inputs)
- Answers with forms whose inputs lack $ bindings: 0/30 (0 forms, 0 unbound inputs)
- Answers using catalog ids: 6/30 (15 calls; iron_shortsword (6), steel_sword (3), emberblade (2), aegis_of_dawn (2), oak_shield (1), iron_bulwark (1))
- Answers using invented catalog ids: 1/30 (2 calls; iron_ore (1), copper_ingot (1))
