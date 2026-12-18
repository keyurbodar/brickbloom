--!strict
-- Shared building blocks: every library component composes these host vnode trees.
--
-- Props are semantic; all colours, fonts, sizes, radii and sounds come from the theme.

local Contrast = require("../themes/contrast")
local V = require("../render/vnode")
local Icon = require("./icon")
local Theme = require("../themes")

local P = {}

type PanelProps = {
	name: string?,
	fill: Color3?,
	stroke: Color3?,
	tone: string?,
	radius: number?,
	padding: number?,
	transparency: number?,
	strokeThickness: number?,
	size: UDim2?,
	automaticSize: any,
	gradient: any?,
	shadow: boolean?,
	clipsDescendants: boolean?,
	zIndex: number?,
	layoutOrder: number?,
	animated: boolean?,
	enter: boolean?,
	surfaceName: string?,
	[any]: any,
}

type StackProps = {
	name: string?,
	direction: string?,
	gap: number?,
	align: string?,
	justify: string?,
	wrap: boolean?,
	padding: number?,
	size: UDim2?,
	automaticSize: any,
	clipsDescendants: boolean?,
	zIndex: number?,
	layoutOrder: number?,
	[any]: any,
}

type TextProps = {
	name: string?,
	text: string?,
	size: string | number?,
	weight: any?,
	color: Color3?,
	role: string?,
	rich: boolean?,
	align: string?,
	wrap: boolean?,
	stroke: boolean | number?,
	strokeColor: Color3?,
	automaticSize: any,
	layoutSize: UDim2?,
	size2: UDim2?,
	zIndex: number?,
	layoutOrder: number?,
	animated: boolean?,
	enter: boolean?,
	[any]: any,
}

type ButtonProps = {
	name: string?,
	label: string?,
	icon: string?,
	variant: string?,
	size: string?,
	disabled: boolean?,
	onPress: (() -> ())?,
	-- The label this button passes to ctx.trigger. While its game action is in flight the
	-- button holds still; then it shows a short verdict ("Done" / "Failed") in place.
	actionKey: string?,
	width: UDim2 | number?,
	radius: number?,
	zIndex: number?,
	layoutOrder: number?,
	animated: boolean?,
	enter: boolean?,
	[any]: any,
}

type BadgeProps = {
	name: string?,
	text: string?,
	glyph: string?,
	tone: string?,
	zIndex: number?,
	layoutOrder: number?,
	animated: boolean?,
	enter: boolean?,
	[any]: any,
}

type IconProps = {
	name: string?,
	glyph: string?,
	icon: string?,
	size: string | number?,
	color: Color3?,
	zIndex: number?,
	layoutOrder: number?,
	animated: boolean?,
	enter: boolean?,
	[any]: any,
}

type ShadowProps = {
	name: string?,
	radius: number?,
	offset: number?,
	transparency: number?,
	size: UDim2?,
	position: UDim2?,
	zIndex: number?,
	visible: boolean?,
	[any]: any,
}

local WEIGHT_NAMES: { [string]: string } = {
	thin = "Thin",
	light = "Light",
	regular = "Regular",
	medium = "Medium",
	semibold = "SemiBold",
	bold = "Bold",
	heavy = "Heavy",
	extrabold = "ExtraBold",
}

local function resolveWeight(weight: any): any?
	if type(weight) == "string" then
		local name = WEIGHT_NAMES[string.lower(weight)]
		if name == nil then
			return nil
		end
		local ok, value = pcall(function()
			return (Enum.FontWeight :: any)[name]
		end)
		return if ok then value else nil
	end
	return weight
end

local function withWeight(font: Font, weight: any): Font
	local resolved = resolveWeight(weight)
	if resolved == nil then
		return font
	end
	local ok, result = pcall(function()
		return Font.new(font.Family, resolved, font.Style)
	end)
	if ok then
		return result
	end
	return font
end

-- The standard Enter tween props: fade in and rise slightly over Quad Out.
-- Gamepad focus: the theme's focus colour, else its text colour. Text is chosen to read on
-- every surface of its theme, so the ring shows on panels and on tinted buttons alike
-- (an accent colour vanishes on buttons filled with that same accent).
function P.focusColor(theme: Theme.Theme): Color3
	local color: any = theme.color
	return color.focus or color.text
end

-- A tone's colour for text or icons drawn on `background` (default: the theme surface): the
-- first of glow, fill, stroke that reads there, else its fill nudged until it does. `large` is for
-- icons, bold and >=18px text (3:1); body text needs 4.5:1.
function P.ink(theme: Theme.Theme, tone: any, background: Color3?, large: boolean?): Color3
	local bg = background or theme.color.surface
	local candidates: { Color3 } = {}
	if type(tone) == "table" then
		for _, key in { "glow", "fill", "stroke" } do
			if typeof(tone[key]) == "Color3" then
				table.insert(candidates, tone[key])
			end
		end
	end
	local minimum = if large then 3 else 4.5
	for _, color in candidates do
		if Contrast.ratio(color, bg) >= minimum then
			return color
		end
	end
	-- None reads as is: lighten or darken the tone's main colour just enough, keeping its hue
	-- so "success" still looks green.
	local base = if type(tone) == "table" and typeof(tone.fill) == "Color3" then tone.fill else candidates[1]
	if base == nil then
		return theme.color.text
	end
	return Contrast.ensure(base, bg, minimum)
end

function P.enter(theme: Theme.Theme): { [string]: any }
	return {
		Enter = {
			from = {
				BackgroundTransparency = 1,
				Position = UDim2.fromOffset(0, theme.space.sm),
			},
			info = theme.motion.base,
		},
	}
end

local function enterFor(theme: Theme.Theme, extraFrom: { [string]: any }?): any
	local standard = P.enter(theme).Enter
	local from: { [string]: any } = {}
	for key, value in standard.from do
		from[key] = value
	end
	if extraFrom ~= nil then
		for key, value in extraFrom do
			from[key] = value
		end
	end
	return { from = from, info = standard.info }
end

local function wantsEnter(opts: { [string]: any }): boolean
	return opts.animated ~= false and opts.enter ~= false
end

local function chooseTextSize(theme: Theme.Theme, role: string, size: string | number?): number
	local fallback = if role == "display"
		then "xl"
		elseif role == "heading" then "lg"
		elseif role == "mono" then "sm"
		else "md"
	if type(size) == "number" then
		return size
	end
	if type(size) == "string" then
		local token = (theme.text :: any)[size]
		if type(token) == "number" then
			return token
		end
	end
	return (theme.text :: any)[fallback]
end

--------------------------------------------------------------------------------
-- Building blocks
--------------------------------------------------------------------------------

function P.shadow(theme: Theme.Theme, props: ShadowProps?): any
	local opts: any = props or {}
	local radius = opts.radius or theme.radius.md
	local offset = if opts.offset ~= nil then opts.offset else theme.space.xs
	local frameProps: { [string]: any } = {
		Name = opts.name or "Shadow",
		BackgroundColor3 = theme.color.shadow,
		BackgroundTransparency = if opts.transparency ~= nil then opts.transparency else 0.5,
		BorderSizePixel = 0,
		Size = opts.size or UDim2.new(1, 0, 1, 0),
		Position = opts.position or UDim2.fromOffset(0, offset),
		ZIndex = if opts.zIndex ~= nil then opts.zIndex else 0,
		Active = false,
		Visible = if opts.visible ~= nil then opts.visible else true,
	}
	return V.h("Frame", frameProps, {
		V.h("UICorner", { CornerRadius = UDim.new(0, radius) }),
	})
end

function P.panel(theme: Theme.Theme, props: PanelProps?, children: any?): any
	local opts: any = props or {}
	local radius = opts.radius or theme.radius.md
	local padding = if opts.padding ~= nil then opts.padding else theme.space.lg
	local fill = opts.fill or theme.color.surface
	local tone = if opts.tone ~= nil then theme.tone[opts.tone] else nil
	local strokeColor = opts.stroke or (if tone ~= nil then tone.stroke else theme.color.border)
	local strokeThickness = opts.strokeThickness or theme.stroke.thin
	local gradient = if opts.gradient ~= nil then opts.gradient else theme.gradient.surface
	local transparent = opts.transparency or 0

	local rootAuto = if opts.automaticSize ~= nil then opts.automaticSize else Enum.AutomaticSize.Y
	local rootProps: { [string]: any } = {
		Name = opts.name or "Panel",
		BackgroundColor3 = fill,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = opts.size or UDim2.new(1, 0, 0, 0),
		AutomaticSize = rootAuto,
		ClipsDescendants = opts.clipsDescendants == true,
		ZIndex = if opts.zIndex ~= nil then opts.zIndex else 1,
		Active = false,
	}

	local surfaceChildren: { any } = {
		V.h("UICorner", { CornerRadius = UDim.new(0, radius) }),
		V.h("UIStroke", {
			Color = strokeColor,
			Thickness = strokeThickness,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	}
	if gradient ~= nil and gradient ~= false then
		table.insert(surfaceChildren, V.h("UIGradient", { Color = gradient, Rotation = 90 }))
	end
	if padding ~= 0 then
		table.insert(
			surfaceChildren,
			V.h("UIPadding", {
				PaddingTop = UDim.new(0, padding),
				PaddingBottom = UDim.new(0, padding),
				PaddingLeft = UDim.new(0, padding),
				PaddingRight = UDim.new(0, padding),
			})
		)
	end
	table.insert(surfaceChildren, children)

	local fixed = rootAuto == Enum.AutomaticSize.None
	local surfaceProps: { [string]: any } = {
		Name = opts.surfaceName or "Surface",
		BackgroundColor3 = fill,
		BackgroundTransparency = transparent,
		BorderSizePixel = 0,
		Size = if fixed then UDim2.fromScale(1, 1) else UDim2.new(1, 0, 0, 0),
		AutomaticSize = if fixed then Enum.AutomaticSize.None else Enum.AutomaticSize.Y,
		ZIndex = (if opts.zIndex ~= nil then opts.zIndex else 1) + 1,
		ClipsDescendants = opts.clipsDescendants == true,
	}
	if wantsEnter(opts) then
		surfaceProps.Enter = enterFor(theme, nil)
	end

	local rootChildren: { any } = {}
	if opts.shadow ~= false then
		table.insert(
			rootChildren,
			P.shadow(theme, {
				radius = radius,
				zIndex = if opts.zIndex ~= nil then opts.zIndex else 1,
			})
		)
	end
	table.insert(rootChildren, V.h("Frame", surfaceProps, surfaceChildren))

	return V.h("Frame", rootProps, rootChildren)
end

function P.stack(theme: Theme.Theme, opts: StackProps?, children: any?): any
	local options: any = opts or {}
	local horizontal = options.direction == "horizontal" or options.direction == "row"
	local gap = if options.gap ~= nil then options.gap else theme.space.sm
	local align = options.align
	local justify = options.justify

	local layoutProps: { [string]: any } = {
		Name = "Layout",
		FillDirection = if horizontal then Enum.FillDirection.Horizontal else Enum.FillDirection.Vertical,
		Padding = UDim.new(0, gap),
		SortOrder = Enum.SortOrder.LayoutOrder,
	}
	if horizontal then
		layoutProps.HorizontalAlignment = if justify == "center"
			then Enum.HorizontalAlignment.Center
			elseif justify == "end" or justify == "right" then Enum.HorizontalAlignment.Right
			else Enum.HorizontalAlignment.Left
		layoutProps.VerticalAlignment = if align == "center"
			then Enum.VerticalAlignment.Center
			elseif align == "end" or align == "bottom" then Enum.VerticalAlignment.Bottom
			else Enum.VerticalAlignment.Top
	else
		layoutProps.HorizontalAlignment = if align == "center"
			then Enum.HorizontalAlignment.Center
			elseif align == "end" or align == "right" then Enum.HorizontalAlignment.Right
			else Enum.HorizontalAlignment.Left
		layoutProps.VerticalAlignment = if justify == "center"
			then Enum.VerticalAlignment.Center
			elseif justify == "end" then Enum.VerticalAlignment.Bottom
			else Enum.VerticalAlignment.Top
	end
	if options.wrap == true then
		layoutProps.Wraps = true
	end

	local frameProps: { [string]: any } = {
		Name = options.name or "Stack",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Size = options.size or UDim2.new(1, 0, 0, 0),
		AutomaticSize = if options.automaticSize ~= nil then options.automaticSize else Enum.AutomaticSize.Y,
		ClipsDescendants = options.clipsDescendants == true,
		ZIndex = options.zIndex,
		LayoutOrder = options.layoutOrder,
	}

	local nodes: { any } = {}
	if options.padding ~= nil then
		local pad = options.padding
		local top, bottom, left, right
		if type(pad) == "table" then
			top = (pad :: any).top or (pad :: any).y or 0
			bottom = (pad :: any).bottom or (pad :: any).y or top
			left = (pad :: any).left or (pad :: any).x or 0
			right = (pad :: any).right or (pad :: any).x or left
		else
			top, bottom, left, right = pad, pad, pad, pad
		end
		table.insert(
			nodes,
			V.h("UIPadding", {
				PaddingTop = UDim.new(0, top),
				PaddingBottom = UDim.new(0, bottom),
				PaddingLeft = UDim.new(0, left),
				PaddingRight = UDim.new(0, right),
			})
		)
	end
	table.insert(nodes, V.h("UIListLayout", layoutProps))
	table.insert(nodes, children)

	return V.h("Frame", frameProps, nodes)
end

function P.text(theme: Theme.Theme, opts: TextProps?): any
	local options: any = opts or {}
	local role = options.role or "body"
	local font = if role == "display"
		then theme.font.display
		elseif role == "heading" then theme.font.heading
		elseif role == "mono" then theme.font.mono
		else theme.font.body
	if options.weight ~= nil then
		font = withWeight(font, options.weight)
	end

	local stroke = options.stroke
	local strokeTransparency = if stroke == true then 0.6 elseif type(stroke) == "number" then stroke else 1

	local textProps: { [string]: any } = {
		Name = options.name or "Text",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Text = if options.text ~= nil then tostring(options.text) else "",
		RichText = options.rich == true,
		FontFace = font,
		TextSize = chooseTextSize(theme, role, options.size),
		TextColor3 = options.color or theme.color.text,
		TextWrapped = options.wrap ~= false,
		TextXAlignment = if options.align == "center"
			then Enum.TextXAlignment.Center
			elseif options.align == "right" or options.align == "end" then Enum.TextXAlignment.Right
			else Enum.TextXAlignment.Left,
		Size = options.layoutSize or options.size2 or UDim2.new(1, 0, 0, 0),
		AutomaticSize = if options.automaticSize ~= nil then options.automaticSize else Enum.AutomaticSize.Y,
		TextStrokeTransparency = strokeTransparency,
		TextStrokeColor3 = options.strokeColor or theme.color.shadow,
		ZIndex = options.zIndex,
		LayoutOrder = options.layoutOrder,
	}
	if wantsEnter(options) then
		textProps.Enter = enterFor(theme, { TextTransparency = 1 })
	end
	return V.h("TextLabel", textProps)
end

function P.icon(theme: Theme.Theme, opts: IconProps?): any
	local options: any = opts or {}
	local size = options.size
	local textSize
	if type(size) == "number" then
		textSize = size
	elseif type(size) == "string" then
		local token = (theme.text :: any)[size]
		textSize = if type(token) == "number" then token else theme.text.xl
	else
		textSize = theme.text.xl
	end

	-- Interface marks (close, chevrons, check...) use the built-in vector icons so they look the
	-- same on every device; `glyph` stays for content emoji supplied by the AI or the game.
	if type(options.icon) == "string" then
		local iconOptions: Icon.VNodeOptions = {
			name = options.name,
			layoutOrder = options.layoutOrder,
			zIndex = options.zIndex,
		}
		local vector = Icon.vnode(options.icon, textSize, options.color or theme.color.text, iconOptions)
		if vector ~= nil then
			return vector
		end
	end

	local iconProps: { [string]: any } = {
		Name = options.name or "Icon",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Text = options.glyph or "",
		FontFace = theme.font.body,
		TextSize = textSize,
		TextColor3 = options.color or theme.color.text,
		TextWrapped = false,
		TextXAlignment = Enum.TextXAlignment.Center,
		TextYAlignment = Enum.TextYAlignment.Center,
		-- A fixed square, like the vector icons: an emoji sits in it at full size, and anything
		-- longer than one glyph scales down to fit instead of pushing the layout around.
		Size = UDim2.fromOffset(math.ceil(textSize * 1.2), math.ceil(textSize * 1.2)),
		TextScaled = true,
		TextStrokeTransparency = 1,
		ZIndex = options.zIndex,
		LayoutOrder = options.layoutOrder,
	}
	if wantsEnter(options) then
		iconProps.Enter = enterFor(theme, { TextTransparency = 1 })
	end
	return V.h("TextLabel", iconProps, {
		V.h("UITextSizeConstraint", { MaxTextSize = textSize, MinTextSize = 1 }),
	})
end

local BADGE_MAX_WIDTH = 240

local function truncateAtEnd(): any
	local ok, value = pcall(function()
		return (Enum :: any).TextTruncate.AtEnd
	end)
	return if ok then value else nil
end

function P.badge(theme: Theme.Theme, opts: BadgeProps?): any
	local options: any = opts or {}
	local tone = theme.tone[options.tone or "neutral"] or theme.tone.neutral
	local label = if options.text ~= nil then tostring(options.text) else ""

	local rootProps: { [string]: any } = {
		Name = options.name or "Badge",
		BackgroundColor3 = tone.fill,
		BackgroundTransparency = 0,
		BorderSizePixel = 0,
		Size = UDim2.fromOffset(0, 0),
		AutomaticSize = Enum.AutomaticSize.XY,
		Active = false,
		ZIndex = options.zIndex,
		LayoutOrder = options.layoutOrder,
	}
	if wantsEnter(options) then
		rootProps.Enter = enterFor(theme, nil)
	end

	local labelProps: { [string]: any } = {
		Name = "Label",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Text = label,
		FontFace = theme.font.heading,
		TextSize = theme.text.sm,
		TextColor3 = tone.text,
		TextStrokeTransparency = 0.6,
		TextStrokeColor3 = tone.stroke,
		TextWrapped = false,
		TextTruncate = truncateAtEnd(),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextYAlignment = Enum.TextYAlignment.Center,
		Size = UDim2.fromOffset(0, 0),
		AutomaticSize = Enum.AutomaticSize.XY,
		ZIndex = (if options.zIndex ~= nil then options.zIndex else 1) + 1,
	}
	if wantsEnter(options) then
		labelProps.Enter = enterFor(theme, { TextTransparency = 1 })
	end

	-- A badge is a short tag: past BADGE_MAX_WIDTH its label ends in "…".
	local maxWidth = options.maxWidth or BADGE_MAX_WIDTH
	local labelMax = math.max(theme.space.xl, maxWidth - theme.space.md * 2)

	local labelNode = V.h("TextLabel", labelProps, {
		V.h("UISizeConstraint", { MaxSize = Vector2.new(labelMax, math.huge) }),
	})
	local content: { any } = { labelNode }
	-- An emoji lead (a currency coin) sits in its own fixed square, so its width
	-- never depends on how the label's font measures emoji.
	if type(options.glyph) == "string" and options.glyph ~= "" then
		labelProps.LayoutOrder = 2
		content = {
			V.h("UIListLayout", {
				FillDirection = Enum.FillDirection.Horizontal,
				VerticalAlignment = Enum.VerticalAlignment.Center,
				Padding = UDim.new(0, theme.space.xs),
				SortOrder = Enum.SortOrder.LayoutOrder,
			}),
			P.icon(theme, {
				name = "Glyph",
				glyph = options.glyph,
				size = theme.text.sm,
				color = tone.text,
				layoutOrder = 1,
				zIndex = labelProps.ZIndex,
				animated = false,
			}),
			labelNode,
		}
	end

	return V.h("Frame", rootProps, {
		V.h("UISizeConstraint", { MaxSize = Vector2.new(maxWidth, math.huge) }),
		V.h("UICorner", { CornerRadius = UDim.new(0, theme.radius.pill) }),
		V.h("UIStroke", {
			Color = tone.stroke,
			Thickness = theme.stroke.thin,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
		V.h("UIPadding", {
			PaddingLeft = UDim.new(0, theme.space.md),
			PaddingRight = UDim.new(0, theme.space.md),
			PaddingTop = UDim.new(0, theme.space.sm),
			PaddingBottom = UDim.new(0, theme.space.sm),
		}),
		content,
	})
end

local function attachPress(inst: any, theme: Theme.Theme)
	local okTween, tweenService = pcall(function()
		return game:GetService("TweenService")
	end)
	local scale = inst:FindFirstChildOfClass("UIScale")
	local sound = inst:FindFirstChild("Click")

	local function tweenScale(target: number)
		if not okTween or scale == nil then
			return
		end
		local tween = tweenService:Create(scale, theme.motion.fast, { Scale = target })
		tween:Play()
	end

	inst.MouseButton1Down:Connect(function()
		if not inst.Active then
			return
		end
		tweenScale(0.96)
	end)
	inst.MouseButton1Up:Connect(function()
		tweenScale(1)
	end)
	inst.MouseLeave:Connect(function()
		tweenScale(1)
	end)
	inst.Activated:Connect(function()
		if not inst.Active or sound == nil then
			return
		end
		sound:Play()
	end)
end

-- Gamepad and keyboard focus: thickens the control's UIStroke in the focus colour while it
-- is the selected object. Disabled controls are left unselectable.
function P.focusRing(theme: any, node: any, disabled: boolean): any
	if disabled then
		return node
	end
	local strokeInst: any = nil
	local originalColor: any = nil
	local originalThickness: any = nil
	for _, child in node.children or {} do
		if child.kind == "host" and child.class == "UIStroke" then
			local childProps = child.props or {}
			originalColor = childProps.Color
			originalThickness = childProps.Thickness
			local oldBind = childProps.Bind
			childProps.Bind = function(inst: any)
				strokeInst = inst
				if oldBind ~= nil then
					oldBind(inst)
				end
			end
			break
		end
	end
	node.props.Selectable = true
	node.props["@SelectionGained"] = function()
		if strokeInst == nil then
			return
		end
		strokeInst.Color = P.focusColor(theme)
		strokeInst.Thickness = theme.stroke.thick
	end
	node.props["@SelectionLost"] = function()
		if strokeInst == nil then
			return
		end
		if originalColor ~= nil then
			strokeInst.Color = originalColor
		end
		if originalThickness ~= nil then
			strokeInst.Thickness = originalThickness
		end
	end
	return node
end

function P.button(theme: Theme.Theme, ctx: any, opts: ButtonProps?): any
	local options: any = opts or {}
	local touch = ctx ~= nil and ctx.platform ~= nil and ctx.platform.touch == true
	local streaming = ctx ~= nil and ctx.isStreaming == true
	local disabled = options.disabled == true or streaming

	local baseHeight = if touch then 48 else 44
	local height = if options.size == "lg" then baseHeight + 6 else baseHeight
	local width = options.width
	local size = if width == nil
		then UDim2.new(1, 0, 0, height)
		elseif type(width) == "number" then UDim2.fromOffset(width :: number, height)
		else width :: UDim2

	local variant = options.variant or "primary"
	local label = if options.label ~= nil then tostring(options.label) else ""
	local actionKey = options.actionKey
	local actionState: any = nil
	if actionKey ~= nil and ctx ~= nil then
		local getActionState = ctx.actionState
		if type(getActionState) == "function" then
			actionState = getActionState(actionKey)
		end
	end
	if actionState ~= nil then
		if actionState.status == "busy" then
			disabled = true
		elseif actionState.status == "ok" then
			variant, label = "success", "Done"
		elseif actionState.status == "failed" then
			variant, label = "danger", "Failed"
		end
	end
	local fill: Color3
	local textColor: Color3
	local strokeColor: Color3
	local transparency = 0
	if variant == "danger" or variant == "success" then
		local tone = theme.tone[variant]
		fill, textColor, strokeColor = tone.fill, tone.text, tone.stroke
	elseif variant == "secondary" then
		fill = theme.color.surfaceAlt
		textColor = theme.color.text
		strokeColor = theme.color.border
	elseif variant == "ghost" then
		fill = theme.color.surface
		textColor = theme.color.text
		strokeColor = theme.color.border
		transparency = 0.35
	else
		local tone = theme.tone.primary
		fill, textColor, strokeColor = tone.fill, tone.text, tone.stroke
	end

	local text = if options.icon ~= nil and options.icon ~= ""
		then if label ~= "" then tostring(options.icon) .. "  " .. label else tostring(options.icon)
		else label

	local radius = options.radius or theme.radius.md
	local buttonProps: { [string]: any } = {
		Name = options.name or "Button",
		BackgroundColor3 = fill,
		BackgroundTransparency = transparency,
		BorderSizePixel = 0,
		Size = size,
		Text = text,
		FontFace = theme.font.heading,
		TextSize = if options.size == "sm"
			then theme.text.sm
			elseif options.size == "lg" then theme.text.lg
			else theme.text.md,
		TextColor3 = textColor,
		TextStrokeTransparency = 0.6,
		TextStrokeColor3 = strokeColor,
		TextWrapped = false,
		TextTruncate = truncateAtEnd(),
		TextXAlignment = Enum.TextXAlignment.Center,
		TextYAlignment = Enum.TextYAlignment.Center,
		AutoButtonColor = false,
		Active = not disabled,
		Selectable = not disabled,
		TextTransparency = if disabled then 0.35 else 0,
		ZIndex = options.zIndex,
		LayoutOrder = options.layoutOrder,
		Ref = function(inst: any)
			attachPress(inst, theme)
		end,
		["@Activated"] = function()
			if disabled then
				return
			end
			local onPress: (() -> ())? = options.onPress
			if onPress ~= nil then
				onPress()
			end
		end,
	}
	if wantsEnter(options) then
		buttonProps.Enter = enterFor(theme, { TextTransparency = 1 })
	end

	local buttonChildren: { any } = {
		V.h("UICorner", { CornerRadius = UDim.new(0, radius) }),
		V.h("UIStroke", {
			Color = strokeColor,
			Thickness = theme.stroke.thin,
			ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
		}),
	}
	if theme.gradient.button ~= nil then
		table.insert(buttonChildren, V.h("UIGradient", { Color = theme.gradient.button, Rotation = 90 }))
	end
	table.insert(
		buttonChildren,
		V.h("Frame", {
			Name = "DisabledOverlay",
			BackgroundColor3 = theme.color.shadow,
			BackgroundTransparency = if disabled then 0.45 else 1,
			BorderSizePixel = 0,
			Size = UDim2.fromScale(1, 1),
			Active = false,
			Visible = disabled,
			ZIndex = (if options.zIndex ~= nil then options.zIndex else 1) + 2,
		}, {
			V.h("UICorner", { CornerRadius = UDim.new(0, radius) }),
		})
	)
	table.insert(buttonChildren, V.h("UIScale", { Name = "PressScale", Scale = 1 }))
	if theme.sound.click ~= nil then
		table.insert(
			buttonChildren,
			V.h("Sound", {
				Name = "Click",
				SoundId = theme.sound.click,
				Volume = 0.5,
				Looped = false,
			})
		)
	end

	return P.focusRing(theme, V.h("TextButton", buttonProps, buttonChildren), disabled)
end

function P.divider(theme: Theme.Theme): any
	local props: { [string]: any } = {
		Name = "Divider",
		BackgroundColor3 = theme.color.border,
		BackgroundTransparency = 0.25,
		BorderSizePixel = 0,
		Size = UDim2.new(1, 0, 0, theme.stroke.thin),
		Active = false,
		Enter = enterFor(theme, nil),
	}
	return V.h("Frame", props, {
		V.h("UICorner", { CornerRadius = UDim.new(1, 0) }),
	})
end

return P
