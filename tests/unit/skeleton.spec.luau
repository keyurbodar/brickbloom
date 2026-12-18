--!strict
-- Streaming skeletons: hint families, pulse/reduced motion, and render selection using the real
-- parser/evaluator on partially streamed programs.

local fs: any = (require :: any)("@lune/fs")
local rb: any = (require :: any)("@lune/roblox")
local TweenInfoShim = {
	new = function(
		time: number?,
		easingStyle: any?,
		easingDirection: any?,
		repeatCount: number?,
		reverses: boolean?,
		delayTime: number?
	): any
		return {
			Time = time or 0,
			EasingStyle = easingStyle,
			EasingDirection = easingDirection,
			RepeatCount = repeatCount or 0,
			Reverses = reverses or false,
			DelayTime = delayTime or 0,
		}
	end,
}

local env: any = getfenv()
env.Color3 = rb.Color3
env.UDim = rb.UDim
env.UDim2 = rb.UDim2
env.Enum = rb.Enum
env.TweenInfo = TweenInfoShim

local T = require("../t")
local Js = require("../../src/OpenUI/lang/js")
local Json = require("../../src/OpenUI/lang/json")
local Parser = require("../../src/OpenUI/lang/parser/parser")
local EvaluateTree = require("../../src/OpenUI/lang/runtime/evaluate-tree")
local Skeleton = require("../../src/OpenUI/render/skeleton")
local V = require("../../src/OpenUI/render/vnode")

local spec = Json.decode(fs.readFile("library/brickbloom.spec.json"))

local function makeTheme(): any
	local C = rb.Color3
	return {
		name = "test",
		color = {
			surface = C.fromRGB(27, 31, 42),
			surfaceAlt = C.fromRGB(37, 43, 58),
			surfaceSunken = C.fromRGB(18, 22, 32),
			text = C.fromRGB(255, 255, 255),
			textMuted = C.fromRGB(184, 192, 212),
		},
		radius = { sm = 8, md = 14, lg = 18 },
	}
end

-- Parse a partial stream with Brickbloom's real schema and evaluate it with the real evaluator.
local function parsePartial(text: string, complete: boolean?): (any, any)
	local parser = Parser.createStreamingParser(spec.schema, spec.root)
	local result = parser.push(text, complete or false)
	local evalCtx = {
		ctx = {
			getState = function(_name: string)
				return Js.null
			end,
			resolveRef = function(_name: string)
				return Js.null
			end,
		},
		library = { components = {} },
		store = {},
	}
	local root = EvaluateTree.evaluateRoot(result, evalCtx)
	return result, root
end

local function makeCtx(streaming: boolean, typeName: string?)
	local calls: { any } = {}
	local real = V.h("Frame", { Name = "RealChild" })
	local ctx: any = {
		isStreaming = streaming,
		typeName = typeName,
		theme = makeTheme(),
		render = function(child: any)
			table.insert(calls, child)
			return real
		end,
	}
	return ctx, calls, real
end

local function assertLine(hint: any, label: string)
	T.eq(hint.kind, "line", label .. " kind")
	T.eq(hint.height, 14, label .. " height")
	T.ok(hint.width ~= nil, label .. " width")
	T.ok(math.abs(hint.width.Scale - 0.7) < 1e-6, label .. " width scale")
	T.eq(hint.width.Offset, 0, label .. " width offset")
end

return function(it)
	it("hintFor maps Brickbloom component families to placeholder sizes", function()
		for _, name in { "Text", "Title", "Tag" } do
			assertLine(Skeleton.hintFor(name), name)
		end

		for _, name in { "Button", "Buttons", "Choice" } do
			local hint = Skeleton.hintFor(name)
			T.eq(hint.kind, "block", name .. " kind")
			T.eq(hint.height, 36, name .. " height")
		end

		for _, name in { "ItemTile", "Card", "Shop", "Grid" } do
			local hint = Skeleton.hintFor(name)
			T.eq(hint.kind, "tile", name .. " kind")
			T.eq(hint.height, 120, name .. " height")
		end

		for _, name in { "Table", "Col", "Leaderboard" } do
			local hint = Skeleton.hintFor(name)
			T.eq(hint.kind, "row", name .. " kind")
			T.eq(hint.height, 28, name .. " height")
		end

		local unknown = Skeleton.hintFor("MysteryWidget")
		T.eq(unknown.kind, "block", "unknown kind")
		T.eq(unknown.height, 48, "unknown height")

		local missing = Skeleton.hintFor(nil)
		T.eq(missing.kind, "block", "missing kind")
		T.eq(missing.height, 48, "missing height")

		local rowParent = Skeleton.hintFor(nil, "Table")
		T.eq(rowParent.kind, "row", "parent Table kind")
		T.eq(rowParent.height, 28, "parent Table height")

		local tileParent = Skeleton.hintFor(nil, "Grid")
		T.eq(tileParent.kind, "tile", "parent Grid kind")
		T.eq(tileParent.height, 120, "parent Grid height")
	end)

	it("vnode draws a muted rounded block with a repeating 1.2s Sine InOut pulse", function()
		local theme = makeTheme()
		local vnode = Skeleton.vnode(theme, Skeleton.hintFor("Text"))
		T.eq(vnode.kind, "host", "host vnode")
		T.eq(vnode.class, "Frame", "Frame class")
		local props = vnode.props :: any
		T.eq(props.Name, "Skeleton")
		T.eq(props.Size.Y.Offset, 14, "height")
		T.ok(math.abs(props.Size.X.Scale - 0.7) < 1e-6, "width scale")
		T.eq(props.BackgroundTransparency, 0.75, "pulse high goal")
		T.ok(props.BackgroundColor3 ~= theme.color.surface, "tinted from surface")
		T.ok(props.BackgroundColor3 ~= theme.color.text, "not full text colour")

		local enter = props.Enter
		T.ok(enter ~= nil, "pulse tween present")
		T.eq(enter.from.BackgroundTransparency, 0.55, "pulse low start")
		T.eq(enter.info.Time, 1.2, "pulse duration")
		T.eq(enter.info.EasingStyle, env.Enum.EasingStyle.Sine, "sine easing")
		T.eq(enter.info.EasingDirection, env.Enum.EasingDirection.InOut, "in-out direction")
		T.eq(enter.info.RepeatCount, -1, "repeating")
		T.eq(enter.info.Reverses, true, "reverses")

		local children = vnode.children :: any
		T.eq(#children, 1, "one child")
		T.eq(children[1].class, "UICorner", "corner")
		T.eq(children[1].props.CornerRadius.Offset, 14, "theme radius")
	end)

	it("reduced motion has no pulse tween", function()
		local theme = makeTheme()
		local vnode = Skeleton.vnode(theme, {
			kind = "block",
			height = 36,
			reduced = true,
		})
		local props = vnode.props :: any
		T.eq(props.Enter, nil, "no tween when reduced")
		T.eq(props.BackgroundTransparency, 0.65, "steady transparency")
		T.eq(props.Size.Y.Offset, 36, "height")

		-- GuiService.ReducedMotionEnabled is also respected when hint.reduced is absent.
		local oldGui = env.GuiService
		env.GuiService = { ReducedMotionEnabled = true }
		local detected = Skeleton.vnode(theme, Skeleton.hintFor("Button"))
		env.GuiService = oldGui
		T.eq((detected.props :: any).Enter, nil, "no tween when GuiService reduces motion")
	end)

	it("uses the true parser/evaluator representations for real, partial and unresolved children", function()
		-- Cut before b: a is a real element, b is an unresolved reference omitted from children.
		local result, root = parsePartial('root = Panel("Shop", [a, b])\na = Text("hi")')
		T.eq(#result.meta.unresolved, 1, "one unresolved name")
		T.eq(result.meta.unresolved[1], "b", "unresolved b")
		local children = root.props.children
		T.eq(#children, 1, "unresolved b omitted from children")
		T.eq(children[1].type, "element", "a is a real element")
		T.eq(children[1].typeName, "Text", "a type")
		T.eq(children[1].props.text, "hi", "a text")
		T.eq(children[1].partial, false, "a finished")

		-- Cut mid-argument: auto-close yields a real partial element, not an unresolved ref.
		local partialResult, partialRoot = parsePartial('root = Panel("Shop", [a])\na = Text("he')
		T.eq(partialResult.meta.incomplete, true, "stream incomplete")
		local partialChild = partialRoot.props.children[1]
		T.eq(partialChild.type, "element", "partial is a real element")
		T.eq(partialChild.typeName, "Text", "partial type")
		T.eq(partialChild.props.text, "he", "partial arg kept")
		T.eq(partialChild.partial, true, "partial flag")

		local ctx, calls, real = makeCtx(true, "Panel")
		local hint = Skeleton.hintFor("Text")

		-- Finished element: forwarded to ctx.render.
		local rendered = Skeleton.render(makeTheme(), ctx, children[1], hint)
		T.ok(rendered == real, "finished child forwarded")
		T.eq(#calls, 1, "ctx.render called for real element")
		T.ok(calls[1] == children[1], "ctx.render got the element")

		-- Partial element: also real, forwarded rather than replaced with a skeleton.
		local renderedPartial = Skeleton.render(makeTheme(), ctx, partialChild, hint)
		T.ok(renderedPartial == real, "partial child forwarded")
		T.eq(#calls, 2, "ctx.render called for partial element")

		-- Unresolved child: omitted slot is nil; skeleton only while streaming.
		local missing = children[2]
		T.eq(missing, nil, "unresolved slot is nil")
		local skeleton = Skeleton.render(makeTheme(), ctx, missing, Skeleton.hintFor("ItemTile"))
		T.ok(skeleton ~= nil, "skeleton while streaming")
		T.eq((skeleton :: any).kind, "host", "skeleton is host vnode")
		T.eq((skeleton :: any).props.Name, "Skeleton", "skeleton frame")
		T.eq((skeleton :: any).props.Size.Y.Offset, 120, "hint applied")
		T.eq(#calls, 2, "ctx.render not called for unresolved")

		-- Direct unresolved reference representation from the evaluator is Js.null.
		local nullSkeleton = Skeleton.render(makeTheme(), ctx, Js.null, hint)
		T.ok(nullSkeleton ~= nil, "Js.null unresolved gets skeleton while streaming")
		T.eq(#calls, 2, "ctx.render not called for Js.null")

		-- Primitives are not unresolved references.
		T.eq(Skeleton.render(makeTheme(), ctx, "hi", hint), nil, "string renders nothing")
		T.eq(Skeleton.render(makeTheme(), ctx, 0, hint), nil, "number renders nothing")

		-- After streaming ends unresolved refs render nothing.
		local doneCtx, doneCalls = makeCtx(false, "Panel")
		T.eq(Skeleton.render(makeTheme(), doneCtx, missing, hint), nil, "nil after stream end")
		T.eq(Skeleton.render(makeTheme(), doneCtx, Js.null, hint), nil, "Js.null after stream end")
		T.eq(#doneCalls, 0, "ctx.render not called after stream end")
	end)

	it("render derives a hint from the parent context when none is passed", function()
		local ctx, calls = makeCtx(true, "Table")
		local skeleton = Skeleton.render(makeTheme(), ctx, nil, nil)
		T.ok(skeleton ~= nil, "skeleton with derived hint")
		T.eq((skeleton :: any).props.Size.Y.Offset, 28, "Table parent row height")
		T.eq(#calls, 0, "render not called")

		local gridCtx = makeCtx(true, "Grid")
		local gridSkeleton = Skeleton.render(makeTheme(), gridCtx, nil, nil)
		T.eq((gridSkeleton :: any).props.Size.Y.Offset, 120, "Grid parent tile height")
	end)
end
