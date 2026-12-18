-- Load check for a built OpenUI .rbxm.
--
-- Opens the model with @lune/roblox, walks every ModuleScript, parses every
-- string `require(...)` call, and verifies the target exists as a ModuleScript
-- in the built tree using Roblox's require-by-string rules (`./`, `../`,
-- `@self/`). It also reports references to Lune-only APIs (`@lune/`) that are
-- not guarded behind a Roblox-availability check.
--
-- Usage: lune run tools/package/load-check.luau [build/OpenUI.rbxm]

local fs = require("@lune/fs")
local process = require("@lune/process")
local roblox = require("@lune/roblox")

local rbxmPath = process.args[1] or "build/OpenUI.rbxm"

if not fs.isFile(rbxmPath) then
	io.stderr:write(string.format("[load-check] error: %s does not exist\n", rbxmPath))
	process.exit(2)
end

local bytes = fs.readFile(rbxmPath)
local roots = roblox.deserializeModel(bytes)

-- Source scanner

local function isIdentStart(c: string): boolean
	return c:match("[A-Za-z_]") ~= nil
end

local function isIdentChar(c: string): boolean
	return c:match("[A-Za-z0-9_]") ~= nil
end

local function lineAt(source: string, pos: number): number
	local _, newlines = source:sub(1, pos - 1):gsub("\n", "")
	return newlines + 1
end

-- Returns eqString, contentStart if a long-bracket opener (`[[`, `[=[`, ...)
-- begins at `pos`. Returns nil otherwise.
local function longBracketOpen(source: string, pos: number): (string?, number?)
	if source:sub(pos, pos) ~= "[" then
		return nil, nil
	end
	local j = pos + 1
	local eq = ""
	while source:sub(j, j) == "=" do
		eq = eq .. "="
		j += 1
	end
	if source:sub(j, j) == "[" then
		return eq, j + 1
	end
	return nil, nil
end

local function readQuotedString(source: string, pos: number): (string, number)
	local quote = source:sub(pos, pos)
	local j = pos + 1
	local n = #source
	local out = table.create and table.create(16) or {}
	while j <= n do
		local c = source:sub(j, j)
		if c == "\\" then
			local nxt = source:sub(j + 1, j + 1)
			if nxt == "n" then
				table.insert(out, "\n")
			elseif nxt == "t" then
				table.insert(out, "\t")
			elseif nxt == "r" then
				table.insert(out, "\r")
			elseif nxt ~= "" then
				table.insert(out, nxt)
			end
			j += 2
		elseif c == quote then
			return table.concat(out), j + 1
		else
			table.insert(out, c)
			j += 1
		end
	end
	return table.concat(out), j
end

local function findLongClose(source: string, from: number, eq: string): (number?, number?)
	local closer = "]" .. eq .. "]"
	local s, e = source:find(closer, from, true)
	if s then
		return s, e + 1
	end
	return nil, nil
end

local function skipTrivia(source: string, pos: number): number
	local n = #source
	local j = pos
	while j <= n do
		local c = source:sub(j, j)
		if c:match("%s") then
			j += 1
		elseif c == "-" and source:sub(j + 1, j + 1) == "-" then
			local eq, contentStart = longBracketOpen(source, j + 2)
			if eq and contentStart then
				local _, nextPos = findLongClose(source, contentStart, eq)
				j = nextPos or (n + 1)
			else
				local nl = source:find("\n", j + 2, true)
				j = (nl and (nl + 1)) or (n + 1)
			end
		else
			break
		end
	end
	return j
end

local function insidePcall(stack: { string }): boolean
	for _, name in stack do
		if name == "pcall" or name == "xpcall" then
			return true
		end
	end
	return false
end

type RequireRef = {
	path: string,
	line: number,
	pos: number,
	insidePcall: boolean,
}

type LuneRef = {
	path: string,
	line: number,
	pos: number,
	insidePcall: boolean,
}

local function scanSource(source: string): ({ RequireRef }, { LuneRef })
	local requires: { RequireRef } = {}
	local luneRefs: { LuneRef } = {}
	local n = #source
	local i = 1
	local parenStack: { string } = {}
	local lastIdent = ""

	local function recordLuneString(value: string, pos: number, inPcall: boolean)
		local searchFrom = 1
		while true do
			local at = value:find("@lune/", searchFrom, true)
			if not at then
				break
			end
			-- Position of the string literal is `pos`; line is where the literal starts.
			luneRefs[#luneRefs + 1] = {
				path = value,
				line = lineAt(source, pos),
				pos = pos,
				insidePcall = inPcall or insidePcall(parenStack),
			}
			searchFrom = at + 6
		end
	end

	while i <= n do
		local c = source:sub(i, i)

		-- Comments (line and long-bracket).
		if c == "-" and source:sub(i + 1, i + 1) == "-" then
			local eq, contentStart = longBracketOpen(source, i + 2)
			if eq and contentStart then
				local _, nextPos = findLongClose(source, contentStart, eq)
				i = nextPos or (n + 1)
			else
				local nl = source:find("\n", i + 2, true)
				i = (nl and (nl + 1)) or (n + 1)
			end

		-- Long string.
		elseif c == "[" then
			local eq, contentStart = longBracketOpen(source, i)
			if eq and contentStart then
				local closeStart, nextPos = findLongClose(source, contentStart, eq)
				local value = source:sub(contentStart, (closeStart or (n + 1)) - 1)
				recordLuneString(value, i, false)
				i = nextPos or (n + 1)
			else
				lastIdent = ""
				i += 1
			end

		-- Quoted string.
		elseif c == '"' or c == "'" then
			local value, nextPos = readQuotedString(source, i)
			recordLuneString(value, i, false)
			i = nextPos

		-- Interpolated string: skip literal chunks (good enough for this tree).
		elseif c == "`" then
			local j = i + 1
			local chunk = {}
			while j <= n do
				local ch = source:sub(j, j)
				if ch == "\\" then
					table.insert(chunk, ch)
					table.insert(chunk, source:sub(j + 1, j + 1))
					j += 2
				elseif ch == "`" then
					break
				else
					table.insert(chunk, ch)
					j += 1
				end
			end
			recordLuneString(table.concat(chunk), i, false)
			i = j + 1

		-- Track parens so a @lune reference inside pcall/xpcall can be recognized.
		elseif c == "(" then
			table.insert(parenStack, lastIdent)
			lastIdent = ""
			i += 1
		elseif c == ")" then
			local top = table.remove(parenStack)
			if top == nil then
				-- tolerate unbalanced input
			end
			lastIdent = ""
			i += 1

		-- Identifiers / require calls.
		elseif isIdentStart(c) then
			local start = i
			local j = i + 1
			while j <= n and isIdentChar(source:sub(j, j)) do
				j += 1
			end
			local word = source:sub(start, j - 1)
			local prevChar = source:sub(start - 1, start - 1)

			if word == "require" and prevChar ~= "." and prevChar ~= ":" then
				local p = skipTrivia(source, j)

				-- Handle `(require :: any)("...")` type-cast form.
				if source:sub(p, p + 1) == "::" then
					local close = source:find(")", p + 2, true)
					if close then
						p = skipTrivia(source, close + 1)
					end
				end

				if source:sub(p, p) == "(" then
					local argPos = skipTrivia(source, p + 1)
					local ac = source:sub(argPos, argPos)
					local argValue: string? = nil
					local argNext: number? = nil

					if ac == '"' or ac == "'" then
						local value, nextPos = readQuotedString(source, argPos)
						argValue = value
						argNext = nextPos
					elseif ac == "[" then
						local eq, contentStart = longBracketOpen(source, argPos)
						if eq and contentStart then
							local closeStart, nextPos = findLongClose(source, contentStart, eq)
							argValue = source:sub(contentStart, (closeStart or (n + 1)) - 1)
							argNext = nextPos
						end
					end

					if argValue ~= nil then
						if argValue:sub(1, 6) == "@lune/" then
							recordLuneString(argValue, argPos, insidePcall(parenStack))
						elseif argValue:sub(1, 7) == "@lune" then
							recordLuneString(argValue, argPos, insidePcall(parenStack))
						else
							requires[#requires + 1] = {
								path = argValue,
								line = lineAt(source, start),
								pos = start,
								insidePcall = insidePcall(parenStack),
							}
						end
						-- Keep paren stack balanced: push the require call paren and
						-- let the following `)` pop it.
						table.insert(parenStack, "require")
						lastIdent = ""
						i = argNext or j
					else
						lastIdent = word
						i = j
					end
				else
					lastIdent = word
					i = j
				end
			else
				lastIdent = word
				i = j
			end

		else
			if not c:match("%s") then
				lastIdent = ""
			end
			i += 1
		end
	end

	return requires, luneRefs
end

-- Guard detection for @lune references: a preceding availability check that
-- returns a Roblox fallback before the reference, or an enclosing pcall/xpcall.
local function isLuneGuarded(source: string, ref: LuneRef): boolean
	if ref.insidePcall then
		return true
	end
	local lines = {}
	for line in (source .. "\n"):gmatch("([^\n]*)\n") do
		table.insert(lines, line)
	end
	local lineNo = ref.line
	for idx = 1, lineNo - 1 do
		local l = lines[idx] or ""
		if l:match("^%s*if%s+.-%~=.-nil%s+then") or l:match("^%s*if%s+.-==%s*nil%s+then") then
			for k = idx + 1, lineNo - 1 do
				local bodyLine = lines[k] or ""
				if bodyLine:match("^%s*return%s+") then
					return true
				end
				if bodyLine:match("^%s*end%s*$") then
					break
				end
			end
			if l:match("==%s*nil%s+then") then
				local ended = false
				for k = idx + 1, lineNo - 1 do
					if (lines[k] or ""):match("^%s*end%s*$") then
						ended = true
						break
					end
				end
				if not ended then
					return true
				end
			end
		end
	end
	local sameLine = lines[lineNo] or ""
	if sameLine:match("pcall") or sameLine:match("xpcall") then
		return true
	end
	return false
end

-- Build module inventory

type ModuleRecord = {
	instance: any,
	instancePath: string,
	sourcePath: string,
	source: string,
	requires: { RequireRef },
	luneRefs: { LuneRef },
}

local modules: { ModuleRecord } = {}
local pathByInstance: { [any]: string } = {}
local parentByInstance: { [any]: any } = {}

local function joinPath(prefix: string, name: string): string
	if prefix == "" then
		return name
	end
	return prefix .. "/" .. name
end

local function inferSourcePath(instance: any, instancePath: string, isRoot: boolean): string
	if isRoot then
		return "src/" .. instance.Name .. "/init.luau"
	end
	local rel = instancePath:gsub("^[^/]+/", "")
	if instance.ClassName == "ModuleScript" and #instance:GetChildren() > 0 then
		return "src/OpenUI/" .. rel .. "/init.luau"
	end
	return "src/OpenUI/" .. rel .. ".luau"
end

local function walk(instance: any, parent: any, instancePath: string, isRoot: boolean)
	pathByInstance[instance] = instancePath
	parentByInstance[instance] = parent

	if instance.ClassName == "ModuleScript" then
		local source = instance.Source
		if type(source) ~= "string" then
			source = ""
		end
		local requires, luneRefs = scanSource(source)
		modules[#modules + 1] = {
			instance = instance,
			instancePath = instancePath,
			sourcePath = inferSourcePath(instance, instancePath, isRoot),
			source = source,
			requires = requires,
			luneRefs = luneRefs,
		}
	end

	for _, child in instance:GetChildren() do
		walk(child, instance, joinPath(instancePath, child.Name), false)
	end
end

for _, root in roots do
	walk(root, nil, root.Name, true)
end

table.sort(modules, function(a: ModuleRecord, b: ModuleRecord)
	return a.sourcePath < b.sourcePath
end)

-- Require resolution (Roblox require-by-string)

local function findChild(parent: any, name: string): (any?, string?)
	if parent == nil then
		return nil, "path escapes above the built tree root"
	end
	for _, child in parent:GetChildren() do
		if child.Name == name then
			return child, nil
		end
	end
	return nil, string.format("missing child %q under %s", name, pathByInstance[parent] or "<root>")
end

local function resolveRequire(module: ModuleRecord, reqPath: string): (any?, string?)
	local base: any = nil
	local rest = reqPath

	if rest:sub(1, 6) == "@self/" then
		base = module.instance
		rest = rest:sub(7)
	elseif rest == "@self" then
		base = module.instance
		rest = ""
	elseif rest:sub(1, 2) == "./" then
		base = parentByInstance[module.instance]
		rest = rest:sub(3)
	elseif rest:sub(1, 3) == "../" then
		base = parentByInstance[module.instance]
		while rest:sub(1, 3) == "../" do
			if base == nil then
				return nil, "path escapes above the built tree root"
			end
			base = parentByInstance[base]
			rest = rest:sub(4)
		end
	elseif rest:sub(1, 5) == "@game" then
		return nil, "cannot resolve @game path inside a standalone model"
	elseif rest:sub(1, 1) == "@" then
		return nil, "unsupported require alias in built model"
	else
		return nil, "not a relative ./ ../ or @self require path"
	end

	if base == nil then
		return nil, "path escapes above the built tree root"
	end

	if rest == "" then
		return base, nil
	end

	local current = base
	local segments = string.split(rest, "/")
	for _, segment in segments do
		if segment == "" then
			return nil, string.format("invalid empty segment in require(%q)", reqPath)
		elseif segment == "." then
			-- no-op
		elseif segment == ".." then
			current = parentByInstance[current]
			if current == nil then
				return nil, "path escapes above the built tree root"
			end
		else
			local child, err = findChild(current, segment)
			if child == nil then
				return nil, err
			end
			current = child
		end
	end

	if current.ClassName ~= "ModuleScript" then
		return nil,
			string.format(
				"resolves to %s %s, which is not a ModuleScript",
				current.ClassName,
				pathByInstance[current] or "<unknown>"
			)
	end

	return current, nil
end

type Issue = {
	module: ModuleRecord,
	require: RequireRef,
	reason: string,
	target: string?,
}

local unresolved: { Issue } = {}
local totalRequires = 0
local resolvedCount = 0

for _, module in modules do
	for _, req in module.requires do
		totalRequires += 1
		local target, err = resolveRequire(module, req.path)
		if target ~= nil then
			resolvedCount += 1
		else
			unresolved[#unresolved + 1] = {
				module = module,
				require = req,
				reason = err or "unknown error",
				target = nil,
			}
		end
	end
end

local unguardedLune: { { module: ModuleRecord, ref: LuneRef } } = {}
local guardedLune: { { module: ModuleRecord, ref: LuneRef } } = {}

for _, module in modules do
	for _, ref in module.luneRefs do
		local entry = { module = module, ref = ref }
		if isLuneGuarded(module.source, ref) then
			guardedLune[#guardedLune + 1] = entry
		else
			unguardedLune[#unguardedLune + 1] = entry
		end
	end
end

-- Report

print(string.format("[load-check] model: %s (%d bytes)", rbxmPath, #bytes))
print(string.format("[load-check] roots: %d", #roots))
for _, root in roots do
	print(string.format("[load-check] root instance: %s %q", root.ClassName, root.Name))
end
print(string.format("[load-check] modules: %d", #modules))
print(
	string.format(
		"[load-check] require calls: %d resolved, %d unresolved",
		resolvedCount,
		#unresolved
	)
)

print(string.format("[load-check] unresolved requires: %d", #unresolved))
for _, issue in unresolved do
	print(
		string.format(
			"  %s:%d [%s] require(%q) -> %s",
			issue.module.sourcePath,
			issue.require.line,
			issue.module.instancePath,
			issue.require.path,
			issue.reason
		)
	)
end

print(string.format("[load-check] Lune-only references outside guarded code: %d", #unguardedLune))
for _, entry in unguardedLune do
	print(
		string.format(
			"  %s:%d [%s] %s",
			entry.module.sourcePath,
			entry.ref.line,
			entry.module.instancePath,
			entry.ref.path
		)
	)
end
if #guardedLune > 0 then
	print(string.format("[load-check] guarded Lune-only references: %d", #guardedLune))
	for _, entry in guardedLune do
		print(
			string.format(
				"  %s:%d [%s] %s",
				entry.module.sourcePath,
				entry.ref.line,
				entry.module.instancePath,
				entry.ref.path
			)
		)
	end
end

local issueCount = #unresolved + #unguardedLune
if issueCount > 0 then
	print(string.format("[load-check] RESULT: ISSUES (%d)", issueCount))
	process.exit(1)
else
	print("[load-check] RESULT: PASS")
end
