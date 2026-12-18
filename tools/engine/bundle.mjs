// Bundle the Lune test suite into self-contained Luau scripts for Roblox Open Cloud
// Luau Execution tasks.
//
// Lune-only modules (@lune/fs, @lune/serde) are replaced with in-bundle shims, fixture and
// golden files are inlined into a virtual filesystem, and specs that require other Lune-only
// modules (such as @lune/roblox or @lune/luau) are skipped with a documented reason.
//
// Roblox documents the Luau Execution limits on
// https://create.roblox.com/docs/cloud/reference/LuauExecutionSessionTask:
// - "Scripts can be up to 4 MB in size and run for up to 5 minutes."
// - "The total size of the return values after JSON serialization must not exceed 4 MB."
// - "A maximum of 450 KB of logs are retained. If the amount of logs exceeds the limit,
//   older logs are discarded."

import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

export const REPO_ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");

// The docs say 4 MB, but the API rejects scripts over 1 MiB ("Script too large: was
// 2754927 bytes, limit is 1048576 bytes", 2026-12-18). Keep a margin under the real limit.
export const LUAU_EXECUTION_SCRIPT_LIMIT_BYTES = 1024 * 1024;
export const DEFAULT_MAX_BUNDLE_BYTES = 1_000_000;

export const SHIMMED_LUNE_MODULES = new Set(["fs", "serde"]);
export const ENGINE_SHIM_MODULE = "tools/engine/shims/roblox-engine.luau";
export const MOCK_ROBLOX_MODULE = "tests/mock/roblox.luau";

const SPEC_SUFFIX = ".spec.luau";

function toPosix(p) {
	return p.split(path.sep).join("/");
}

function listFiles(dir, root) {
	const out = [];
	if (!fs.existsSync(dir)) return out;
	const stack = [dir];
	while (stack.length > 0) {
		const current = stack.pop();
		for (const entry of fs.readdirSync(current, { withFileTypes: true })) {
			const full = path.join(current, entry.name);
			if (entry.isDirectory()) stack.push(full);
			else if (entry.isFile()) out.push(toPosix(path.relative(root, full)));
		}
	}
	out.sort();
	return out;
}

function normalizePath(p) {
	const parts = [];
	for (const segment of String(p).split("/")) {
		if (!segment || segment === ".") continue;
		if (segment === "..") {
			if (parts.length > 0) parts.pop();
		} else {
			parts.push(segment);
		}
	}
	return parts.join("/");
}

function dirname(p) {
	const idx = p.lastIndexOf("/");
	return idx === -1 ? "" : p.slice(0, idx);
}

function escapeRegExp(s) {
	return s.replace(/[.*+?^${}()|[\]\\]/g, "\\$&");
}

// Remove Luau line/block comments while leaving strings intact, so mentions of require()
// inside comments (e.g. docs in src/OpenUI/lang/task.luau) are not treated as imports.
function stripComments(source) {
	let out = "";
	let i = 0;
	const n = source.length;
	while (i < n) {
		const c = source[i];
		const next = source[i + 1];
		if (c === "-" && next === "-") {
			// Long comment --[=*[ ... ]=*]
			const rest = source.slice(i + 2);
			const longMatch = /^\[(=*)\[/.exec(rest);
			if (longMatch) {
				const close = `]${longMatch[1]}]`;
				const end = source.indexOf(close, i + 2 + longMatch[0].length);
				i = end === -1 ? n : end + close.length;
			} else {
				const end = source.indexOf("\n", i + 2);
				i = end === -1 ? n : end;
			}
			continue;
		}
		if (c === '"' || c === "'") {
			const quote = c;
			out += c;
			i++;
			while (i < n) {
				const ch = source[i];
				out += ch;
				i++;
				if (ch === "\\") {
					if (i < n) {
						out += source[i];
						i++;
					}
				} else if (ch === quote) {
					break;
				}
			}
			continue;
		}
		if (c === "[") {
			const longMatch = /^\[(=*)\[/.exec(source.slice(i));
			if (longMatch) {
				const close = `]${longMatch[1]}]`;
				const end = source.indexOf(close, i + longMatch[0].length);
				const stop = end === -1 ? n : end + close.length;
				out += source.slice(i, stop);
				i = stop;
				continue;
			}
		}
		out += c;
		i++;
	}
	return out;
}

function extractAliases(source) {
	const aliases = new Set(["require"]);
	const re = /\b([A-Za-z_]\w*)\s*(?::[^=\n]+)?=\s*require\b(?!\s*\()/g;
	for (const match of source.matchAll(re)) aliases.add(match[1]);
	return aliases;
}

function parseImports(rawSource) {
	const source = stripComments(rawSource);
	const specs = new Set();
	const aliases = extractAliases(source);
	const alt = [...aliases].map(escapeRegExp).join("|");
	const callRe = new RegExp(
		`(?:^|[^\\w.])(${alt})\\b[^"'\\n;{}]*?\\(\\s*["']([^"'\\n]+)["']`,
		"g",
	);
	for (const match of source.matchAll(callRe)) specs.add(match[2]);
	// Common optional-require pattern: pcall(require, "path")
	const pcallRe = new RegExp(
		`\\bpcall\\s*\\(\\s*(?:${alt})\\s*,\\s*["']([^"'\\n]+)["']`,
		"g",
	);
	for (const match of source.matchAll(pcallRe)) specs.add(match[1]);
	return [...specs];
}

function extractQuotedStrings(source) {
	const out = [];
	const re = /"((?:[^"\\\n]|\\.)*)"|'((?:[^'\\\n]|\\.)*)'/g;
	for (const match of source.matchAll(re)) {
		const raw = match[1] ?? match[2] ?? "";
		if (!raw.includes("\\")) out.push(raw);
		else {
			out.push(
				raw
					.replace(/\\n/g, "\n")
					.replace(/\\r/g, "\r")
					.replace(/\\t/g, "\t")
					.replace(/\\"/g, '"')
					.replace(/\\'/g, "'")
					.replace(/\\\\/g, "\\"),
			);
		}
	}
	return out;
}

function resolveModuleFile(root, fromPath, spec) {
	let base;
	if (spec.startsWith("@self/")) {
		const dir = dirname(fromPath);
		base = dir ? `${dir}/${spec.slice(6)}` : spec.slice(6);
	} else if (spec.startsWith(".")) {
		const dir = dirname(fromPath);
		base = dir ? `${dir}/${spec}` : spec;
	} else {
		return null;
	}
	base = normalizePath(base);
	const candidates = [`${base}.luau`, `${base}/init.luau`, base];
	for (const candidate of candidates) {
		const full = path.join(root, candidate);
		if (fs.existsSync(full) && fs.statSync(full).isFile()) return candidate;
	}
	return null;
}

function luaString(value) {
	return JSON.stringify(String(value));
}

function luauLongString(text) {
	let equalSigns = "";
	while (text.includes(`]${equalSigns}]`)) equalSigns += "=";
	// A newline immediately after the opening long bracket is ignored by Luau, so put one
	// there unconditionally; the content's own leading newline (if any) is preserved.
	return `[${equalSigns}[\n${text}]${equalSigns}]`;
}

function collectVirtualCandidates(root) {
	const candidates = new Map();
	const add = (rel) => {
		if (rel.endsWith(".luau")) return;
		candidates.set(rel, path.join(root, rel));
	};
	for (const rel of listFiles(path.join(root, "tests/fixtures"), root)) add(rel);
	for (const rel of listFiles(path.join(root, "tests/golden"), root)) add(rel);
	for (const rel of listFiles(path.join(root, "library"), root)) add(rel);
	for (const rel of listFiles(path.join(root, "examples"), root)) add(rel);
	if (fs.existsSync(path.join(root, "demo.project.json"))) add("demo.project.json");
	return candidates;
}

function createAnalyzer(root) {
	const sourceCache = new Map();
	const closureCache = new Map();
	const virtualCandidates = collectVirtualCandidates(root);
	const virtualFiles = new Set(virtualCandidates.keys());

	function readModule(rel) {
		if (!sourceCache.has(rel)) sourceCache.set(rel, fs.readFileSync(path.join(root, rel), "utf8"));
		return sourceCache.get(rel);
	}

	function analyzeClosure(startPath) {
		if (closureCache.has(startPath)) return closureCache.get(startPath);
		const modules = new Set();
		const forbidden = [];
		const unresolved = [];
		let usesRoblox = startPath === MOCK_ROBLOX_MODULE;
		const stack = [startPath];
		while (stack.length > 0) {
			const current = stack.pop();
			if (modules.has(current)) continue;
			modules.add(current);
			if (current === MOCK_ROBLOX_MODULE) usesRoblox = true;
			const source = readModule(current);
			for (const spec of parseImports(source)) {
				if (spec.startsWith("@lune/")) {
					const name = spec.slice("@lune/".length);
					if (name === "roblox") {
						usesRoblox = true;
						continue;
					}
					if (name !== "task" && !SHIMMED_LUNE_MODULES.has(name)) {
						forbidden.push({ module: current, spec });
					}
					// @lune/roblox and @lune/task are provided by the in-bundle shims;
					// @lune/task in src/OpenUI/lang/task.luau is also just a fallback.
					continue;
				}
				if (!spec.startsWith(".") && !spec.startsWith("@self/")) {
					unresolved.push({ module: current, spec });
					continue;
				}
				const resolved = resolveModuleFile(root, current, spec);
				if (resolved === null) {
					unresolved.push({ module: current, spec });
					continue;
				}
				stack.push(resolved);
			}
		}
		// Sort deterministically: spec first is not needed, generator sorts.
		const result = {
			modules: [...modules].sort(),
			forbidden,
			unresolved,
			usesRoblox,
		};
		closureCache.set(startPath, result);
		return result;
	}

	function requiredVirtualFiles(specPath, modules, specSources) {
		const required = new Set();
		for (const mod of modules) {
			const source = readModule(mod);
			for (const value of extractQuotedStrings(source)) {
				if (virtualFiles.has(value)) {
					required.add(value);
					continue;
				}
				// Expand fixture directory literals (e.g. FIXTURES = "tests/fixtures/1.0").
				// Golden files are loaded by name through support/golden.luau, so do not
				// expand the bare "tests/golden/" prefix here. A bare identifier like
				// "library" is an export name, not a directory literal, so only expand
				// path-like strings containing a slash.
				if (value.startsWith("tests/golden")) continue;
				if (value.length > 0 && value.includes("/")) {
					const prefix = `${value.replace(/\/+$/, "")}/`;
					for (const file of virtualFiles) {
						if (file === value || file.startsWith(prefix)) required.add(file);
					}
				}
			}
		}
		// Golden.load("name") calls in the spec (or its support modules).
		const loadRe = /\.\s*load\s*\(\s*["']([^"']+)["']\s*\)/g;
		for (const source of specSources) {
			for (const match of source.matchAll(loadRe)) {
				const name = match[1];
				const file = `tests/golden/${name}.json`;
				if (virtualFiles.has(file)) required.add(file);
			}
		}
		if (specPath.startsWith("tests/golden/") && specPath.endsWith(SPEC_SUFFIX)) {
			const name = path.posix.basename(specPath).slice(0, -SPEC_SUFFIX.length);
			const file = `tests/golden/${name}.json`;
			if (virtualFiles.has(file)) required.add(file);
		}
		return [...required].sort();
	}

	return {
		readModule,
		analyzeClosure,
		requiredVirtualFiles,
		readVirtual(rel) {
			return fs.readFileSync(virtualCandidates.get(rel), "utf8");
		},
		virtualFiles,
		virtualCandidates,
	};
}

function generateBundle({
	modules,
	virtualFiles,
	specs,
	skipped,
	analyzer,
	engine = true,
	virtualOverrides = null,
}) {
	const lines = [];
	lines.push("-- Generated by tools/engine/bundle.mjs. Do not edit.");
	lines.push("-- Self-contained OpenUI test suite bundle for Roblox OpenUI Luau Execution.");
	lines.push("");
	if (engine) {
		lines.push("if _G ~= nil then _G.OPENUI_ENGINE = true end");
	} else {
		lines.push("if _G ~= nil then _G.OPENUI_ENGINE = false end");
	}
	lines.push("");
	lines.push("local __specs = {");
	for (const spec of specs) lines.push(`\t${luaString(spec)},`);
	lines.push("}");
	lines.push("");
	lines.push("local __files = {");
	for (const file of virtualFiles) {
		const content =
			virtualOverrides && virtualOverrides.has(file)
				? virtualOverrides.get(file)
				: analyzer.readVirtual(file);
		lines.push(`\t[${luaString(file)}] = ${luauLongString(content)},`);
	}
	lines.push("}");
	lines.push("");
	lines.push("local __modules = {}");
	lines.push("local __cache = {}");
	lines.push("local __loaded = {}");
	lines.push("local __loading = {}");
	lines.push("local __luneFs");
	lines.push("local __luneSerde");
	lines.push("");
	lines.push("local function __normalize(p)");
	lines.push("\tlocal parts = {}");
	lines.push('\tfor segment in string.gmatch(p, "[^/]+") do');
	lines.push('\t\tif segment ~= "." then');
	lines.push('\t\t\tif segment == ".." then');
	lines.push("\t\t\t\tif #parts > 0 then table.remove(parts) end");
	lines.push("\t\t\telse");
	lines.push("\t\t\t\ttable.insert(parts, segment)");
	lines.push("\t\t\tend");
	lines.push("\t\tend");
	lines.push("\tend");
	lines.push('\treturn table.concat(parts, "/")');
	lines.push("end");
	lines.push("");
	lines.push("local function __dirname(p)");
	lines.push('\tlocal idx = string.match(p, "^(.*)/[^/]+$")');
	lines.push('\tif idx == nil then return "" end');
	lines.push("\treturn idx");
	lines.push("end");
	lines.push("");
	lines.push("local function __modulePath(fromPath, spec)");
	lines.push("\tlocal base");
	lines.push('\tif string.sub(spec, 1, 6) == "@self/" then');
	lines.push("\t\tlocal dir = __dirname(fromPath)");
	lines.push('\t\tlocal rest = string.sub(spec, 7)');
	lines.push('\t\tbase = if dir == "" then rest else dir .. "/" .. rest');
	lines.push('\telseif string.sub(spec, 1, 1) == "." then');
	lines.push("\t\tlocal dir = __dirname(fromPath)");
	lines.push('\t\tbase = if dir == "" then spec else dir .. "/" .. spec');
	lines.push("\telse");
	lines.push("\t\tbase = spec");
	lines.push("\tend");
	lines.push("\treturn __normalize(base)");
	lines.push("end");
	lines.push("");
	lines.push("local function __findModule(fromPath, spec)");
	lines.push("\tlocal base = __modulePath(fromPath, spec)");
	lines.push("\tlocal candidates = { base .. \".luau\", base .. \"/init.luau\", base }");
	lines.push("\tfor _, candidate in ipairs(candidates) do");
	lines.push("\t\tif __modules[candidate] ~= nil then");
	lines.push("\t\t\treturn candidate");
	lines.push("\t\tend");
	lines.push("\tend");
	lines.push("\treturn nil");
	lines.push("end");
	lines.push("");
	lines.push("local __loadModule");
	lines.push("local __engineRoblox");
	if (engine) {
		lines.push("local function __getRoblox()");
		lines.push("\tif __engineRoblox == nil then");
		lines.push(`\t\t__engineRoblox = __loadModule(${luaString(ENGINE_SHIM_MODULE)})`);
		lines.push("\tend");
		lines.push("\treturn __engineRoblox");
		lines.push("end");
	} else {
		lines.push("local function __getRoblox()");
		lines.push('\tlocal injected = rawget(_G, "__OPENUI_DRY_RUN_ROBLOX")');
		lines.push("\tif injected == nil then");
		lines.push('\t\terror("@lune/roblox was not injected by the dry-run harness", 2)');
		lines.push("\tend");
		lines.push("\treturn injected");
		lines.push("end");
	}
	lines.push("local function __getLuneTask()");
	lines.push("\treturn {");
	lines.push("\t\tspawn = function(...) return task.spawn(...) end,");
	lines.push("\t\tdefer = function(...) return task.defer(...) end,");
	lines.push("\t\tdelay = function(...) return task.delay(...) end,");
	lines.push("\t\twait = function(...) return task.wait(...) end,");
	lines.push("\t\tcancel = function(...) return task.cancel(...) end,");
	lines.push("\t}");
	lines.push("end");
	lines.push("local function __requireFrom(fromPath)");
	lines.push("\treturn function(spec)");
	lines.push('\t\tif spec == "@lune/fs" then return __luneFs end');
	lines.push('\t\tif spec == "@lune/serde" then return __luneSerde end');
	lines.push('\t\tif spec == "@lune/roblox" then return __getRoblox() end');
	lines.push('\t\tif spec == "@lune/task" then return __getLuneTask() end');
	lines.push('\t\tif string.sub(spec, 1, 1) == "@" and string.sub(spec, 1, 6) ~= "@self/" then');
	lines.push(
		'\t\t\terror("Lune module \'" .. tostring(spec) .. "\' is not available in the engine bundle (required by " .. fromPath .. ")", 2)',
	);
	lines.push("\t\tend");
	lines.push("\t\tlocal target = __findModule(fromPath, spec)");
	lines.push("\t\tif target == nil then");
	lines.push(
		'\t\t\terror("module \'" .. tostring(spec) .. "\' not found from " .. fromPath, 2)',
	);
	lines.push("\t\tend");
	lines.push("\t\treturn __loadModule(target)");
	lines.push("\tend");
	lines.push("end");
	lines.push("");
	lines.push("__loadModule = function(name)");
	lines.push("\tif __loaded[name] then return __cache[name] end");
	lines.push("\tif __loading[name] then error(\"circular require: \" .. name, 2) end");
	lines.push("\tlocal factory = __modules[name]");
	lines.push("\tif factory == nil then error(\"module not found: \" .. name, 2) end");
	lines.push("\t__loading[name] = true");
	lines.push("\tlocal ok, result = pcall(factory, __requireFrom(name))");
	lines.push("\t__loading[name] = false");
	lines.push("\tif not ok then error(result, 0) end");
	lines.push("\t__loaded[name] = true");
	lines.push("\t__cache[name] = result");
	lines.push("\treturn result");
	lines.push("end");
	lines.push("");
	lines.push("local function __stripPathPrefix(p)");
	lines.push("\twhile string.sub(p, 1, 2) == \"./\" do p = string.sub(p, 3) end");
	lines.push('\twhile #p > 1 and string.sub(p, -1) == "/" do p = string.sub(p, 1, -2) end');
	lines.push("\treturn p");
	lines.push("end");
	lines.push("");
	lines.push("__luneFs = {");
	lines.push("\treadFile = function(filePath)");
	lines.push("\t\tlocal key = __stripPathPrefix(tostring(filePath))");
	lines.push("\t\tlocal content = __files[key]");
	lines.push("\t\tif content == nil then");
	lines.push('\t\t\terror("No such file: " .. tostring(filePath), 2)');
	lines.push("\t\tend");
	lines.push("\t\treturn content");
	lines.push("\tend,");
	lines.push("\treadDir = function(dirPath)");
	lines.push("\t\tlocal key = __stripPathPrefix(tostring(dirPath))");
	lines.push('\t\tif key == "." then key = "" end');
	lines.push('\t\tlocal prefix = if key == "" then "" else key .. "/"');
	lines.push("\t\tlocal seen = {}");
	lines.push("\t\tlocal out = {}");
	lines.push("\t\tfor p in pairs(__files) do");
	lines.push("\t\t\tif string.sub(p, 1, #prefix) == prefix then");
	lines.push("\t\t\t\tlocal rest = string.sub(p, #prefix + 1)");
	lines.push('\t\t\t\tlocal segment = string.match(rest, "^[^/]+")');
	lines.push("\t\t\t\tif segment ~= nil and not seen[segment] then");
	lines.push("\t\t\t\t\tseen[segment] = true");
	lines.push("\t\t\t\t\ttable.insert(out, segment)");
	lines.push("\t\t\t\tend");
	lines.push("\t\t\tend");
	lines.push("\t\tend");
	lines.push("\t\ttable.sort(out)");
	lines.push("\t\treturn out");
	lines.push("\tend,");
	lines.push("\tisFile = function(filePath)");
	lines.push("\t\treturn __files[__stripPathPrefix(tostring(filePath))] ~= nil");
	lines.push("\tend,");
	lines.push("\tisDir = function(dirPath)");
	lines.push("\t\tlocal key = __stripPathPrefix(tostring(dirPath))");
	lines.push('\t\tif key == "." then key = "" end');
	lines.push('\t\tlocal prefix = if key == "" then "" else key .. "/"');
	lines.push("\t\tfor p in pairs(__files) do");
	lines.push("\t\t\tif string.sub(p, 1, #prefix) == prefix then return true end");
	lines.push("\t\tend");
	lines.push("\t\treturn false");
	lines.push("\tend,");
	lines.push("}");
	lines.push("");
	lines.push("__luneSerde = {");
	lines.push("\tdecode = function(format, text)");
	lines.push('\t\tif format ~= "json" then error("unsupported serde format: " .. tostring(format), 2) end');
	lines.push('\t\tlocal Json = __loadModule("src/OpenUI/lang/json.luau")');
	lines.push("\t\treturn Json.decode(text)");
	lines.push("\tend,");
	lines.push("\tencode = function(format, value)");
	lines.push('\t\tif format ~= "json" then error("unsupported serde format: " .. tostring(format), 2) end');
	lines.push('\t\tlocal Json = __loadModule("src/OpenUI/lang/json.luau")');
	lines.push("\t\treturn Json.encode(value)");
	lines.push("\tend,");
	lines.push("}");
	lines.push("");
	for (const mod of modules) {
		const source =
			engine && mod === MOCK_ROBLOX_MODULE
				? 'return require("@lune/roblox")\n'
				: analyzer.readModule(mod);
		lines.push(`__modules[${luaString(mod)}] = function(require)`);
		lines.push(source);
		if (!source.endsWith("\n")) lines.push("");
		lines.push("end");
		lines.push("");
	}
	lines.push("local __skipped = {");
	for (const item of skipped) {
		lines.push(
			`\t{ file = ${luaString(item.file)}, reason = ${luaString(item.reason)} },`,
		);
	}
	lines.push("}");
	lines.push("");
	lines.push("local __passed = 0");
	lines.push("local __failed = 0");
	lines.push("local __failures = {}");
	lines.push("");
	lines.push("local function __truncate(value)");
	lines.push("\tlocal text = tostring(value)");
	lines.push("\tif #text > 300 then return string.sub(text, 1, 300) end");
	lines.push("\treturn text");
	lines.push("end");
	lines.push("");
	lines.push("local function __jsonEscape(value)");
	lines.push('\tlocal text = tostring(value)');
	lines.push(
		"\ttext = string.gsub(text, '[%c\"\\\\]', function(c)",
	);
	lines.push("\t\tif c == '\"' then return '\\\\\"' end");
	lines.push("\t\tif c == \"\\\\\" then return \"\\\\\\\\\" end");
	lines.push("\t\tif c == \"\\n\" then return \"\\\\n\" end");
	lines.push("\t\tif c == \"\\r\" then return \"\\\\r\" end");
	lines.push("\t\tif c == \"\\t\" then return \"\\\\t\" end");
	lines.push("\t\treturn string.format(\"\\\\u%04x\", string.byte(c))");
	lines.push("\tend)");
	lines.push('\treturn \'"\' .. text .. \'"\'');
	lines.push("end");
	lines.push("");
	lines.push("local function __recordFailure(name, err)");
	lines.push("\t__failed += 1");
	lines.push("\ttable.insert(__failures, { name = name, error = __truncate(err) })");
	lines.push("end");
	lines.push("");
	lines.push("for _, spec in ipairs(__specs) do");
	lines.push("\tlocal okLoad, specFn = pcall(__loadModule, spec)");
	lines.push("\tif not okLoad then");
	lines.push('\t\t__recordFailure(spec .. " (load)", specFn)');
	lines.push("\telse");
	lines.push("\t\tlocal okRegister, registerErr = pcall(function()");
	lines.push("\t\t\tspecFn(function(name, fn)");
	lines.push("\t\t\t\tlocal okTest, errTest = xpcall(fn, debug.traceback)");
	lines.push("\t\t\t\tif okTest then");
	lines.push("\t\t\t\t\t__passed += 1");
	lines.push("\t\t\t\telse");
	lines.push('\t\t\t\t\t__recordFailure(spec .. " > " .. tostring(name), errTest)');
	lines.push("\t\t\t\tend");
	lines.push("\t\t\tend)");
	lines.push("\t\tend)");
	lines.push("\t\tif not okRegister then");
	lines.push('\t\t\t__recordFailure(spec .. " (register)", registerErr)');
	lines.push("\t\tend");
	lines.push("\tend");
	lines.push("end");
	lines.push("");
	lines.push("local __parts = { '{\"passed\":', tostring(__passed), ',\"failed\":', tostring(__failed), ',\"skipped\":[' }");
	lines.push("for i, item in ipairs(__skipped) do");
	lines.push('\tif i > 1 then table.insert(__parts, ",") end');
	lines.push(
		"\ttable.insert(__parts, '{\"file\":' .. __jsonEscape(item.file) .. ',\"reason\":' .. __jsonEscape(item.reason) .. '}')",
	);
	lines.push("end");
	lines.push("table.insert(__parts, '],\"failures\":[')");
	lines.push("for i, item in ipairs(__failures) do");
	lines.push('\tif i > 1 then table.insert(__parts, ",") end');
	lines.push(
		"\ttable.insert(__parts, '{\"name\":' .. __jsonEscape(item.name) .. ',\"error\":' .. __jsonEscape(item.error) .. '}')",
	);
	lines.push("end");
	lines.push("table.insert(__parts, ']}')");
	lines.push("print(table.concat(__parts))");
	if (!engine) {
		lines.push("if _G ~= nil then");
		lines.push('\tlocal __dryRunExit = rawget(_G, "__OPENUI_DRY_RUN_EXIT")');
		lines.push("\tif __dryRunExit ~= nil then");
		lines.push("\t\tif __failed == 0 then");
		lines.push("\t\t\t__dryRunExit(0)");
		lines.push("\t\telse");
		lines.push("\t\t\t__dryRunExit(1)");
		lines.push("\t\tend");
		lines.push("\tend");
		lines.push("end");
	}
	lines.push("");
	lines.push(
		"return { ok = __failed == 0, passed = __passed, failed = __failed, skipped = __skipped, failures = __failures }",
	);
	lines.push("");
	return lines.join("\n");
}

export function discoverSpecs(root = REPO_ROOT) {
	const specs = [];
	const walk = (dir) => {
		for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
			const full = path.join(dir, entry.name);
			if (entry.isDirectory()) walk(full);
			else if (entry.isFile() && entry.name.endsWith(SPEC_SUFFIX)) {
				specs.push(toPosix(path.relative(root, full)));
			}
		}
	};
	walk(path.join(root, "tests"));
	specs.sort();
	return specs;
}

// Splits a pretty-printed JSON array into its raw top-level element texts, preserving
// exact formatting and key order inside each element.
function splitJsonArrayElements(text) {
	let i = 0;
	while (i < text.length && /\s/.test(text[i])) i++;
	if (text[i] !== "[") return null;
	i++;
	const elements = [];
	while (i < text.length) {
		while (i < text.length && /\s/.test(text[i])) i++;
		if (i >= text.length) return null;
		if (text[i] === "]") return elements;
		const start = i;
		let depth = 0;
		let inString = false;
		let escaped = false;
		while (i < text.length) {
			const c = text[i];
			if (inString) {
				if (escaped) escaped = false;
				else if (c === "\\") escaped = true;
				else if (c === '"') inString = false;
				i++;
				continue;
			}
			if (c === '"') {
				inString = true;
				i++;
				continue;
			}
			if (c === "[" || c === "{") {
				depth++;
				i++;
				continue;
			}
			if (c === "]" || c === "}") {
				if (depth === 0 && c === "]") {
					elements.push(text.slice(start, i).trim());
					return elements;
				}
				depth--;
				i++;
				continue;
			}
			if (c === "," && depth === 0) {
				elements.push(text.slice(start, i).trim());
				i++;
				break;
			}
			i++;
		}
		if (i >= text.length) return null;
	}
	return null;
}

function formatJsonArray(elements) {
	return `[${elements.join(",")}]`;
}

export function buildBundles({
	root = REPO_ROOT,
	maxBytes = DEFAULT_MAX_BUNDLE_BYTES,
	engine = true,
} = {}) {
	const analyzer = createAnalyzer(root);
	const allSpecs = discoverSpecs(root);
	const skipped = [];
	let units = [];

	// Keep src/OpenUI/lang/json.luau available for the @lune/serde shim in every bundle.
	const serdeJsonClosure = analyzer.analyzeClosure("src/OpenUI/lang/json.luau");

	for (const spec of allSpecs) {
		const closure = analyzer.analyzeClosure(spec);
		const forbiddenSpecs = [...new Set(closure.forbidden.map((entry) => entry.spec))];
		if (forbiddenSpecs.length > 0) {
			const via = closure.forbidden[0].module;
			skipped.push({
				file: spec,
				reason: `Lune-only modules not available in the engine: ${forbiddenSpecs.join(", ")} (via ${via})`,
			});
			continue;
		}
		if (closure.unresolved.length > 0) {
			const list = closure.unresolved
				.map((entry) => `${entry.spec} in ${entry.module}`)
				.join(", ");
			skipped.push({
				file: spec,
				reason: `could not resolve module(s): ${list}`,
			});
			continue;
		}
		const writesFiles = closure.modules.some((mod) =>
			/\.\s*(?:writeFile|writeDir|createDir|removeFile|removeDir)\s*\(/.test(analyzer.readModule(mod)),
		);
		if (writesFiles) {
			skipped.push({
				file: spec,
				reason: "writes report files through @lune/fs (writeFile/writeDir), unavailable in Luau Execution",
			});
			continue;
		}
		const modules = new Set([...serdeJsonClosure.modules, ...closure.modules]);
		if (engine && closure.usesRoblox) modules.add(ENGINE_SHIM_MODULE);
		const virtual = new Set(
			analyzer.requiredVirtualFiles(spec, closure.modules, [
				analyzer.readModule(spec),
				...closure.modules.filter((m) => m !== spec).map((m) => analyzer.readModule(m)),
			]),
		);
		units.push({ spec, modules, virtual });
	}

	const generateUnit = (unit) => {
		const modules = [...unit.modules].sort();
		const virtualFiles = [...unit.virtual].sort();
		const specs = [unit.spec];
		const code = generateBundle({
			modules,
			virtualFiles,
			specs,
			skipped,
			analyzer,
			engine,
			virtualOverrides: unit.virtualOverrides ?? null,
		});
		return {
			code,
			bytes: Buffer.byteLength(code, "utf8"),
			specs,
			modules,
			virtualFiles,
		};
	};

	const SHARD_RESERVE_BYTES = 4096;

	// Large golden fixtures are JSON case arrays. Split the case array across bundles so every
	// shard fits; Lune still loads the original unsharded file and runs every case in one spec.
	const shardGoldenUnit = (unit) => {
		if (!unit.spec.startsWith("tests/golden/")) return null;
		const name = path.posix.basename(unit.spec).slice(0, -SPEC_SUFFIX.length);
		const goldenFile = `tests/golden/${name}.json`;
		if (!unit.virtual.has(goldenFile)) return null;
		const elements = splitJsonArrayElements(analyzer.readVirtual(goldenFile));
		if (elements === null || elements.length <= 1) return null;

		const modules = [...unit.modules].sort();
		const virtualFiles = [...unit.virtual].sort();
		const generateShard = (shardElements) =>
			generateBundle({
				modules,
				virtualFiles,
				specs: [unit.spec],
				skipped,
				analyzer,
				engine,
				virtualOverrides: new Map([[goldenFile, formatJsonArray(shardElements)]]),
			});

		const baseBytes = Buffer.byteLength(generateShard([]), "utf8");
		const limit = maxBytes - SHARD_RESERVE_BYTES;
		if (baseBytes > limit) return null;

		const groups = [];
		let current = [];
		let currentSize = 2;
		for (const element of elements) {
			const elementSize = Buffer.byteLength(element, "utf8");
			const added = current.length === 0 ? elementSize : elementSize + 1;
			// baseBytes was generated with "[]"; swapping those two bytes for the formatted
			// shard array changes the bundle size by exactly the array size difference.
			if (current.length > 0 && baseBytes - 2 + currentSize + added > limit) {
				groups.push(current);
				current = [element];
				currentSize = 2 + elementSize;
			} else {
				current.push(element);
				currentSize += added;
			}
		}
		if (current.length > 0) groups.push(current);

		const shardUnits = [];
		const stack = [...groups].reverse();
		while (stack.length > 0) {
			const group = stack.pop();
			const code = generateShard(group);
			if (Buffer.byteLength(code, "utf8") <= maxBytes) {
				shardUnits.push({
					...unit,
					virtualOverrides: new Map([[goldenFile, formatJsonArray(group)]]),
					solo: true,
					shard: { file: goldenFile, cases: group.length },
				});
			} else if (group.length <= 1) {
				return null;
			} else {
				const mid = Math.ceil(group.length / 2);
				stack.push(group.slice(mid), group.slice(0, mid));
			}
		}
		return shardUnits.length > 0 ? shardUnits : null;
	};

	// A spec that cannot fit even alone is sharded if it is a golden fixture spec, otherwise
	// skipped (not fatal).
	const orderedUnits = [];
	for (const unit of units) {
		const built = generateUnit(unit);
		if (built.bytes <= maxBytes) {
			orderedUnits.push(unit);
		} else if (unit.spec.startsWith("tests/golden/")) {
			orderedUnits.push({ shardCandidate: unit, bytes: built.bytes });
		} else {
			skipped.push({
				file: unit.spec,
				reason: `needs ${built.bytes} bytes alone, over the ${maxBytes}-byte bundle limit (Luau Execution scripts are capped at 1 MiB)`,
			});
		}
	}
	// Resolve golden shards after all non-shardable skip reasons are recorded so the embedded
	// skipped list is final before measuring shard sizes.
	units = [];
	for (const entry of orderedUnits) {
		if (entry.shardCandidate !== undefined) {
			const sharded = shardGoldenUnit(entry.shardCandidate);
			if (sharded !== null) {
				units.push(...sharded);
			} else {
				skipped.push({
					file: entry.shardCandidate.spec,
					reason: `needs ${entry.bytes} bytes alone, over the ${maxBytes}-byte bundle limit (Luau Execution scripts are capped at 1 MiB)`,
				});
			}
		} else {
			units.push(entry);
		}
	}

	const bundles = [];
	let group = { specs: [], modules: new Set(), virtual: new Set() };

	const generate = (g) => {
		const modules = [...g.modules].sort();
		const virtualFiles = [...g.virtual].sort();
		const specs = [...g.specs].sort();
		const code = generateBundle({
			modules,
			virtualFiles,
			specs,
			skipped,
			analyzer,
			engine,
			virtualOverrides: g.virtualOverrides ?? null,
		});
		return {
			code,
			bytes: Buffer.byteLength(code, "utf8"),
			specs,
			modules,
			virtualFiles,
		};
	};

	const commitGroup = () => {
		if (group.specs.length === 0) return;
		const built = generate(group);
		if (built.bytes > LUAU_EXECUTION_SCRIPT_LIMIT_BYTES) {
			throw new Error(
				`bundle for ${group.specs.join(", ")} is ${built.bytes} bytes, over the ${LUAU_EXECUTION_SCRIPT_LIMIT_BYTES}-byte Luau Execution script limit`,
			);
		}
		bundles.push(built);
		group = { specs: [], modules: new Set(), virtual: new Set() };
	};

	for (const unit of units) {
		if (unit.solo) {
			commitGroup();
			const built = generate({
				specs: [unit.spec],
				modules: new Set(unit.modules),
				virtual: new Set(unit.virtual),
				virtualOverrides: unit.virtualOverrides,
			});
			if (built.bytes > maxBytes) {
				throw new Error(
					`shard for ${unit.spec} needs ${built.bytes} bytes, over the configured bundle limit ${maxBytes}`,
				);
			}
			bundles.push(built);
			continue;
		}
		const trial = {
			specs: [...group.specs, unit.spec],
			modules: new Set([...group.modules, ...unit.modules]),
			virtual: new Set([...group.virtual, ...unit.virtual]),
		};
		const trialBuilt = generate(trial);
		const over =
			trialBuilt.bytes > maxBytes &&
			group.specs.length > 0;
		const overSafeLimit = trialBuilt.bytes > maxBytes && group.specs.length === 0;
		if (over || overSafeLimit) {
			if (group.specs.length === 0) {
				throw new Error(
					`spec ${unit.spec} needs ${trialBuilt.bytes} bytes, over the configured bundle limit ${maxBytes}`,
				);
			}
			commitGroup();
			group = {
				specs: [unit.spec],
				modules: new Set(unit.modules),
				virtual: new Set(unit.virtual),
			};
			const single = generate(group);
			if (single.bytes > maxBytes) {
				throw new Error(
					`spec ${unit.spec} needs ${single.bytes} bytes, over the configured bundle limit ${maxBytes}`,
				);
			}
		} else {
			group = trial;
		}
	}
	commitGroup();

	return {
		bundles: bundles.map((bundle, index) => ({ index, ...bundle })),
		skipped,
		allSpecs,
		activeSpecs: [...new Set(units.map((u) => u.spec))],
	};
}

function main() {
	const result = buildBundles();
	console.log(
		`${result.bundles.length} bundle(s), ${result.activeSpecs.length} active spec(s), ${result.skipped.length} skipped spec(s)`,
	);
	for (const bundle of result.bundles) {
		console.log(
			`  bundle ${bundle.index}: ${bundle.bytes} bytes (${bundle.specs.length} specs, ${bundle.modules.length} modules, ${bundle.virtualFiles.length} files)`,
		);
	}
	for (const item of result.skipped) {
		console.log(`  skip ${item.file}: ${item.reason}`);
	}
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) {
	main();
}
