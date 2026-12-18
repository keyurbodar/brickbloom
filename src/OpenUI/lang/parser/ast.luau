--!strict
-- AST node types for openui-lang

local Js = require("../js")

export type ASTNode = { [string]: any }

export type RuntimeExprNode = ASTNode

-- Tool/Query call shape extracted from Comp nodes
export type CallNode = { [string]: any }

-- Typed statement — kind known at parse time
export type Statement = { [string]: any }

-- Type guard for runtime expression nodes that survive parser lowering.
local function isRuntimeExpr(node: ASTNode): boolean
	local k = node.k
	return k == "StateRef"
		or k == "RuntimeRef"
		or k == "BinOp"
		or k == "UnaryOp"
		or k == "Ternary"
		or k == "Member"
		or k == "Index"
		or k == "Assign"
end

-- Valid AST discriminant values.
local AST_KINDS: { [string]: boolean } = {
	Comp = true,
	Ref = true,
	StateRef = true,
	RuntimeRef = true,
	BinOp = true,
	UnaryOp = true,
	Ternary = true,
	Member = true,
	Index = true,
	Assign = true,
	Str = true,
	Num = true,
	Bool = true,
	Null = true,
	Arr = true,
	Obj = true,
	Ph = true,
}

-- Check if a value is an AST node (has a valid `k` discriminant field).
local function isASTNode(value: any): boolean
	if not Js.truthy(value) or Js.typeof(value) ~= "object" or Js.isArray(value) then
		return false
	end
	local k = value.k
	return type(k) == "string" and AST_KINDS[k] == true
end

local function walkAST(node: ASTNode, visit: (ASTNode) -> ())
	local function walk(current: ASTNode)
		visit(current)

		local k = current.k
		if k == "Comp" then
			for _, arg in current.args do
				walk(arg)
			end
			if current.mappedProps then
				for _, key in Js.keys(current.mappedProps) do
					walk(current.mappedProps[key])
				end
			end
		elseif k == "Arr" then
			for _, el in current.els do
				walk(el)
			end
		elseif k == "Obj" then
			for _, entry in current.entries do
				walk(entry[2])
			end
		elseif k == "BinOp" then
			walk(current.left)
			walk(current.right)
		elseif k == "UnaryOp" then
			walk(current.operand)
		elseif k == "Ternary" then
			walk(current.cond)
			walk(current["then"])
			walk(current["else"])
		elseif k == "Member" then
			walk(current.obj)
		elseif k == "Index" then
			walk(current.obj)
			walk(current.index)
		elseif k == "Assign" then
			walk(current.value)
		end
	end

	walk(node)
end

-- ─── Typed Statement model ─────────────────────────────────────────────────
-- Classification determined at parse time from token type + expression shape.
-- Eliminates id.startsWith("$") and ast.name === "Query" hacks downstream.

local function toLiteralAST(value: any): ASTNode
	if Js.isNullish(value) then
		return { k = "Null" }
	end
	local t = Js.typeof(value)
	if t == "string" then
		return { k = "Str", v = value }
	end
	if t == "number" then
		return { k = "Num", v = value }
	end
	if t == "boolean" then
		return { k = "Bool", v = value }
	end
	if Js.isArray(value) then
		local els = Js.array({})
		for _, item in value do
			table.insert(els, toLiteralAST(item))
		end
		return { k = "Arr", els = els }
	end
	if Js.typeof(value) == "object" then
		local entries = Js.array({})
		for _, entry in Js.entries(value) do
			table.insert(entries, Js.array({ entry[1], toLiteralAST(entry[2]) }))
		end
		return { k = "Obj", entries = entries }
	end
	return { k = "Null" }
end

-- {k:"Arr", els:[Num 1]} -> {v: [1]}; a Ref or call -> undefined
local function literalValue(node: ASTNode): { v: any }?
	local k = node.k
	if k == "Str" or k == "Num" or k == "Bool" then
		return { v = node.v }
	elseif k == "Null" then
		return { v = Js.null }
	elseif k == "Arr" then
		local out = Js.array({})
		for _, e in node.els do
			local lit = literalValue(e)
			if not lit then
				return nil
			end
			table.insert(out, lit.v)
		end
		return { v = out }
	elseif k == "Obj" then
		local out = Js.object({})
		for _, entry in node.entries do
			local key = entry[1]
			local e = entry[2]
			local lit = literalValue(e)
			if not lit then
				return nil
			end
			Js.set(out, key, lit.v)
		end
		return { v = out }
	end
	return nil
end

return {
	isRuntimeExpr = isRuntimeExpr,
	isASTNode = isASTNode,
	walkAST = walkAST,
	toLiteralAST = toLiteralAST,
	literalValue = literalValue,
}
