# Porting lang-core to Luau

The parser and runtime under `src/OpenUI/lang/` are a line-by-line port of
`@openuidev/lang-core` 1.3.1 (`openui/packages/lang-core/src/`). Each Luau file mirrors one
TypeScript file at the same relative path, with the same exported names.

| TypeScript | Luau |
|---|---|
| `openui/packages/lang-core/src/parser/lexer.ts` | `src/OpenUI/lang/parser/lexer.luau` |
| `openui/packages/lang-core/src/runtime/evaluator.ts` | `src/OpenUI/lang/runtime/evaluator.luau` |
| `.../src/library.ts` | `src/OpenUI/lang/library.luau` |

Not ported: `telemetry/`, `cloud.ts`, `parser/cloud-config.ts`, `parser/prompt.ts`,
`parser/validate-library.ts`, `postinstall.ts`, `extend.ts`. The relay builds the system prompt in
TypeScript, so the Luau side never needs prompt generation.

## Rules

1. **Mirror, don't redesign.** Same functions, same order, same branches, same error codes and
   messages. When you are unsure, do what the TypeScript does. Keep the TS doc comments that
   explain *why*; drop the rest.
2. **Header.** Every file starts with `--!strict`. Use `any` at JS-value boundaries instead of
   fighting the type checker.
3. **Requires** are relative strings: `local Js = require("../js")`,
   `local Lexer = require("./lexer")`. They work in Lune and in Roblox.
4. **Exports.** The module returns a table of the TS exports with the same names:
   `return { tokenize = tokenize }`. Types use `export type`.
5. **Your files only.** Edit only the files your task lists. If a module you depend on is missing
   or wrong, do not create or patch it: report it.

## JavaScript values (`src/OpenUI/lang/js.luau`)

| JS | Luau |
|---|---|
| `undefined` | `nil` |
| `null` | `Js.null` (sentinel). Never store `nil` in an array. |
| `[]` | `Js.array({})`. Always mark arrays you create, especially ones that may stay empty. |
| `{}` | `Js.object({})` for objects that reach output. Plain tables are fine internally. |
| `a ?? b` | `Js.coalesce(a, b)` |
| `x == null` | `Js.isNullish(x)` |
| `x === null` | `Js.isNull(x)` |
| `Array.isArray(x)` | `Js.isArray(x)` |
| `typeof x === "object" && x !== null && !Array.isArray(x)` | `Js.isObject(x)` |
| `typeof x` | `Js.typeof(x)` |
| `if (x)`, `!x`, `a && b`, `a \|\| b` | `Js.truthy(x)`. Luau `and`/`or` treat `0` and `""` as true, so translate every JS truthiness test through `Js.truthy`. `a \|\| b` → `if Js.truthy(a) then a else b`. |
| `String(x)`, template literals | `Js.String(x)` |
| `Number(x)` | `Js.Number(x)` |
| `n.toString()` | `Js.numberToString(n)` |
| `isNaN`, `Number.isFinite`, `Number.isInteger` | `Js.isNaN`, `Js.isFinite`, `Js.isInteger` |
| `Object.keys/entries/fromEntries` | `Js.keys`, `Js.entries`, `Js.fromEntries` (keep insertion order) |
| `obj[k] = v` on an object whose key order matters | `Js.set(obj, k, v)` |
| `{...o}`, `[...a]` | `Js.clone(o)` |
| `JSON.parse` / `JSON.stringify` | `Json.decode` / `Json.encode` (`src/OpenUI/lang/json.luau`) |
| `a === b` | `Js.strictEquals(a, b)` |
| `a == b` | `Js.looseEquals(a, b)` |
| `s.localeCompare(t)` | `Js.localeCompare(s, t)` |
| `new Error(msg)` / `throw` | `error(Js.Error(msg), 0)`; read a caught value with `Js.errorMessage(e)` |
| `try/catch` | `local ok, e = pcall(fn)` |
| `new Map()` | a plain table, plus an order array if iteration order is observable |
| `new Set()` | `{ [key] = true }`, plus an order array if iteration order is observable |
| `WeakMap`/`WeakSet` | `setmetatable({}, { __mode = "k" })` |
| `Symbol(...)` sentinel | `newproxy()` or a unique table |
| `async`/`await`, `Promise` | Yielding functions. Start concurrent work with `task.spawn`; a call that awaits simply yields. `task` exists in Lune and Roblox. |
| regex | Luau patterns or a hand-written scanner. Check the regex's exact semantics. |

**Indices.** JS arrays are 0-based, Luau 1-based. Keep JS index arithmetic in comments when it
helps; test the off-by-one cases. **Source offsets** (`start`/`end` on tokens and statements) are
0-based **byte** offsets, so `src.slice(a, b)` → `string.sub(src, a + 1, b)`.

**Strings.** Luau strings are bytes. `s.length` → `#s`, `s[i]` → `string.sub(s, i + 1, i + 1)`,
`s.charCodeAt(i)` → `string.byte(s, i + 1)`. Use `utf8` functions only where the TS deals in
characters the user sees.

## Verify

Run from the repository root:

```sh
lune run tests/run <filter>     # e.g. lune run tests/run lexer
```

`tests/golden/<module>.json` holds the reference implementation's output for ~240 real programs
(regenerate with `node tools/oracle/gen.mjs`). `tests/golden/<module>.spec.luau` replays it
against your port. Your module is done when its golden spec passes, `luau-lsp analyze` reports no
errors in your files, and `stylua --check` passes:

```sh
~/.rokit/bin/luau-lsp analyze --platform standard <your files>
~/.rokit/bin/stylua --check <your files>
```

Never edit a golden file or a spec to make it pass.
