--!nonstrict
--[[
	LUNARION 2  -  iOS-style Dynamic Island HUD
	music  +  brightness  +  volume  +  timer  +  stopwatch

	INSTALL
	  StarterPlayer > StarterPlayerScripts > LocalScript named "Lunarion"  (paste this file).
	  Everything is built from code. No image ids are required.

	WHAT'S NEW
	  * Dynamic Island: every size change is a real spring (slight overshoot, like iOS).
	  * Control Center layout: Now Playing card + two vertical sliders + Timer / Stopwatch tiles.
	  * Lucide icons everywhere (see ICONS below).
	  * Live equalizer, generated album art, remaining-time scrubber that grows while dragged,
	    press-squish on every button, tabular (non-jittering) clocks, best / worst lap colours.

	STATES  (tap to move between them, tap outside to collapse)
	  collapsed : [v] [song] [timer] [stopwatch]       (timer / stopwatch only while running)
	  v         -> Control Center        song -> compact player
	  timer     -> timer panel           stopwatch -> stopwatch panel

	ICONS
	  Lunarion draws every icon with Lucide. In order of preference it uses
	    1) CONFIG.IconResolver / CONFIG.IconIds   (your own Lucide sprites)
	    2) the lucide-roblox module (auto-loaded when the environment allows HttpGet)
	    3) a built-in native renderer that draws the real Lucide shapes out of rounded Frames,
	       so the HUD never shows a missing icon and never depends on an asset id.
	  Set CONFIG.IconMode = "vector" to force (3).
]]

if not game:IsLoaded() then
	game.Loaded:Wait()
end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local GuiService = game:GetService("GuiService")
local TextService = game:GetService("TextService")
local Lighting = game:GetService("Lighting")
local SoundService = game:GetService("SoundService")
local MarketplaceService = game:GetService("MarketplaceService")

local player = Players.LocalPlayer
local playerGui = player:WaitForChild("PlayerGui")
local UI = {} -- namespaced UI element refs (keeps us under Luau's 200 local-register limit)

------------------------------------------------------------------------------------------
-- CONFIG
------------------------------------------------------------------------------------------
local CONFIG = {
	Scale = 1, -- extra multiplier on top of AutoScale
	AutoScale = true, -- scale with screen height (1080 = 1.0)
	TopOffset = 22, -- distance from the top of the screen (pixels at 1080p)
	CenterOffsetX = 0, -- push the HUD left/right (pixels at 1080p)
	ToggleKey = nil, -- e.g. Enum.KeyCode.RightAlt : opens / closes the Control Center

	ControlLighting = true, -- brightness slider drives Lighting.Brightness
	StartBrightness = 1, -- 0..1 (1 = the place's original Lighting.Brightness)

	-- NOW PLAYING DETECTION --------------------------------------------------------------
	-- Follows whatever Sound is playing in Workspace / SoundService (sounds that live inside
	-- parts / attachments are ignored). Title and artist come from, in order:
	--   1) Sound attributes "Title" / "Artist"  2) the audio's Marketplace info  3) Sound.Name
	-- Add attribute LunarionIgnore = true on a Sound to skip it.
	MinSongSeconds = 20,
	RescanSeconds = 2,
	OnNext = nil, -- function(currentSound)
	OnPrev = nil, -- function(currentSound)

	-- ICONS ------------------------------------------------------------------------------
	IconMode = "vector", -- "vector" (built-in Lucide, no network) | "auto" (try the lucide-roblox sprites first)
	LucideModuleUrl = "https://github.com/latte-soft/lucide-roblox/releases/latest/download/lucide-roblox.luau",
	IconIds = {}, -- { ["play"] = "rbxassetid://123", ... } white-on-transparent images
	IconResolver = nil, -- function(name, px) -> { Image =, RectSize =, RectOffset = } | nil
	IconStroke = 2, -- stroke width of the built-in vector icons (Lucide default = 2)
	-- icon names used: play pause skip-back skip-forward chevron-down chevron-up x sun
	--                  volume-x volume-1 volume-2 timer hourglass music flag rotate-ccw

	-- TIMER ------------------------------------------------------------------------------
	TimerDefaultMinutes = 33,
	TimerMinMinutes = 1,
	TimerMaxMinutes = 90,
	TimerSoundId = nil, -- e.g. "rbxassetid://..." played when the timer ends

	OnTimerFinished = nil, -- function() end
	OnBrightnessChanged = nil, -- function(value01) end
	OnVolumeChanged = nil, -- function(value01) end
}

------------------------------------------------------------------------------------------
-- THEME  (iOS dark system colours)
------------------------------------------------------------------------------------------
local function rgb(r, g, b)
	return Color3.fromRGB(r, g, b)
end

local C = {
	White = rgb(255, 255, 255),
	Island = rgb(6, 6, 8),
	Pill = rgb(8, 8, 10),
	Card = rgb(30, 30, 33),
	CardHi = rgb(44, 44, 48),
	Track = rgb(58, 58, 63),
	Btn = rgb(58, 58, 63),
	Secondary = rgb(150, 150, 158),
	Tertiary = rgb(96, 96, 102),
	Ink = rgb(10, 10, 10),

	Orange = rgb(255, 159, 10),
	OrangePaused = rgb(190, 118, 10),
	OrangeTick = rgb(64, 44, 14),
	OrangeTint = rgb(62, 42, 10),
	OrangeLabel = rgb(110, 80, 34),

	Green = rgb(48, 209, 88),
	GreenDim = rgb(28, 120, 52),
	GreenTint = rgb(14, 56, 26),

	Red = rgb(255, 69, 58),
}

local F_REG = Font.fromEnum(Enum.Font.BuilderSans)
local F_MED = Font.fromEnum(Enum.Font.BuilderSansMedium)
local F_BOLD = Font.fromEnum(Enum.Font.BuilderSansBold)

local TIMER_COLOR = C.Orange
local SW_COLOR = C.Green

------------------------------------------------------------------------------------------
-- LOW LEVEL BUILDERS
------------------------------------------------------------------------------------------
local function make(className, props, parent)
	local obj = Instance.new(className)
	for key, value in pairs(props) do
		obj[key] = value
	end
	obj.Parent = parent
	return obj
end

local function round(obj, radius)
	return make("UICorner", { CornerRadius = radius and UDim.new(0, radius) or UDim.new(0.5, 0) }, obj)
end

-- box(parent, {x,y,w,h, ax,ay, color, alpha, r (number | true = pill), rot, clip, z, class, name})
local function box(parent, o)
	local f = Instance.new(o.class or "Frame")
	f.Name = o.name or "Box"
	f.AnchorPoint = Vector2.new(o.ax or 0, o.ay or 0)
	f.Position = UDim2.fromOffset(o.x or 0, o.y or 0)
	f.Size = UDim2.fromOffset(o.w or 0, o.h or 0)
	f.BorderSizePixel = 0
	f.BackgroundColor3 = o.color or C.White
	f.BackgroundTransparency = o.alpha or (o.color and 0 or 1)
	f.Rotation = o.rot or 0
	f.ZIndex = o.z or 1
	if o.class ~= "CanvasGroup" then
		f.ClipsDescendants = o.UI.clip or false
	end
	if o.r == true then
		round(f)
	elseif o.r then
		round(f, o.r)
	end
	f.Parent = parent
	return f
end

-- text(parent, {text,size,font,color,x,y,w,h,ax,ay,align,z,rich,name})
local function text(parent, o)
	return make("TextLabel", {
		Name = o.name or "Text",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(o.ax or 0, o.ay or 0),
		Position = UDim2.fromOffset(o.x or 0, o.y or 0),
		Size = UDim2.fromOffset(o.w or 300, o.h or (o.size + 10)),
		FontFace = o.font or F_MED,
		Text = o.text or "",
		TextSize = o.size,
		TextColor3 = o.color or C.White,
		TextXAlignment = Enum.TextXAlignment[o.align or "Left"],
		TextYAlignment = Enum.TextYAlignment.Center,
		TextWrapped = false,
		RichText = o.rich or false,
		ZIndex = o.z or 1,
	}, parent)
end

-- invisible click target
local function hit(parent, o)
	return make("TextButton", {
		Name = o.name or "Hit",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Text = "",
		AutoButtonColor = false,
		AnchorPoint = Vector2.new(o.ax or 0, o.ay or 0),
		Position = o.full and UDim2.fromScale(0, 0) or UDim2.fromOffset(o.x or 0, o.y or 0),
		Size = o.full and UDim2.fromScale(1, 1) or UDim2.fromOffset(o.w, o.h),
		ZIndex = o.z or 20,
	}, parent)
end

local function hairline(obj, transparency)
	return make("UIStroke", {
		Thickness = 1,
		Color = C.White,
		Transparency = transparency or 0.93,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, obj)
end

local function tween(obj, time, props, style, dir)
	local t = TweenService:Create(
		obj,
		TweenInfo.new(time, style or Enum.EasingStyle.Quint, dir or Enum.EasingDirection.Out),
		props
	)
	t:Play()
	return t
end

local function setText(label, str)
	if label.Text ~= str then
		label.Text = str
	end
end

-- hover / press highlight on a circle (rest, hover, down are BackgroundTransparency values)
local function feedback(button, circle, rest, hover, down)
	circle.BackgroundTransparency = rest
	button.MouseEnter:Connect(function()
		tween(circle, 0.15, { BackgroundTransparency = hover })
	end)
	button.MouseLeave:Connect(function()
		tween(circle, 0.25, { BackgroundTransparency = rest })
	end)
	button.MouseButton1Down:Connect(function()
		tween(circle, 0.06, { BackgroundTransparency = down })
	end)
	button.MouseButton1Up:Connect(function()
		tween(circle, 0.15, { BackgroundTransparency = hover })
	end)
end

-- iOS press-squish: scales `target` down while held, springs back with a little bounce.
-- target must be anchored at its centre (AnchorPoint 0.5, 0.5) so it squishes towards its middle.
local function press(button, target, amount)
	local sc = target:FindFirstChildOfClass("UIScale") or make("UIScale", { Scale = 1 }, target)
	amount = amount or 0.92
	button.MouseButton1Down:Connect(function()
		tween(sc, 0.14, { Scale = amount }, Enum.EasingStyle.Quint)
	end)
	local function release()
		tween(sc, 0.5, { Scale = 1 }, Enum.EasingStyle.Back)
	end
	button.MouseButton1Up:Connect(release)
	button.MouseLeave:Connect(release)
end

------------------------------------------------------------------------------------------
-- SPRINGS  (what makes the island feel like iOS)
------------------------------------------------------------------------------------------
local function newSpring(value, k, d)
	return { x = value, v = 0, t = value, k = k or 260, d = d or 24, rest = true }
end

local function setTarget(s, t)
	if s.t ~= t then
		s.t = t
		s.rest = false
	end
end

local function snap(s, value)
	s.x, s.v, s.t, s.rest = value, 0, value, true
end

-- advances the spring; returns true while it is still moving
local function stepSpring(s, dt)
	if s.rest then
		return false
	end
	dt = math.min(dt, 1 / 20)
	local n = math.max(1, math.ceil(dt / 0.004))
	local h = dt / n
	for _ = 1, n do
		local a = -s.k * (s.x - s.t) - s.d * s.v
		s.v = s.v + a * h
		s.x = s.x + s.v * h
	end
	if math.abs(s.x - s.t) < 0.01 and math.abs(s.v) < 0.05 then
		s.x, s.v, s.rest = s.t, 0, true
		return false
	end
	return true
end

------------------------------------------------------------------------------------------
-- POINTER HELPERS
------------------------------------------------------------------------------------------
local function isPointer(input)
	return input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch
end
local function isMove(input)
	return input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch
end

-- screen position that lines up with AbsolutePosition (the ScreenGui ignores the top inset)
local function pointerPos(input)
	if input.UserInputType == Enum.UserInputType.Touch then
		return Vector2.new(input.Position.X, input.Position.Y + GuiService:GetGuiInset().Y)
	end
	return UserInputService:GetMouseLocation()
end

-- axis "x" -> 0..1 left to right,  axis "y" -> 0..1 bottom to top
local function drag(button, axis, onValue, onState)
	local conns = {}
	local function apply(input)
		local p = pointerPos(input)
		local pos, size = button.AbsolutePosition, button.AbsoluteSize
		local a
		if axis == "x" then
			a = (p.X - pos.X) / math.max(size.X, 1)
		else
			a = 1 - (p.Y - pos.Y) / math.max(size.Y, 1)
		end
		onValue(math.clamp(a, 0, 1))
	end
	local function finish()
		for _, c in ipairs(conns) do
			c:Disconnect()
		end
		conns = {}
		if onState then
			onState(false)
		end
	end
	button.InputBegan:Connect(function(input)
		if not isPointer(input) or #conns > 0 then
			return
		end
		if onState then
			onState(true)
		end
		apply(input)
		conns[1] = UserInputService.InputChanged:Connect(function(i)
			if isMove(i) then
				apply(i)
			end
		end)
		conns[2] = UserInputService.InputEnded:Connect(function(i)
			if isPointer(i) then
				finish()
			end
		end)
	end)
end

------------------------------------------------------------------------------------------
-- LUCIDE ICONS
------------------------------------------------------------------------------------------
-- Real Lucide shapes (24x24 grid, flattened from the official SVG paths).
-- shape = { kind, closed, filled, points }   kind: "p" polyline / polygon, "c" circle, "r" rounded rect
local LUCIDE = {
	["play"] = { {"p",1,1,{6,3,20,12,6,21}} },
	["pause"] = { {"r",0,1,{14,3,5,18,1}}, {"r",0,1,{5,3,5,18,1}} },
	["skip-back"] = { {"p",1,1,{19,20,9,12,19,4}}, {"p",0,0,{5,19,5,5}} },
	["skip-forward"] = { {"p",1,1,{5,4,15,12,5,20}}, {"p",0,0,{19,5,19,19}} },
	["chevron-down"] = { {"p",0,0,{6,9,12,15,18,9}} },
	["chevron-up"] = { {"p",0,0,{18,15,12,9,6,15}} },
	["x"] = { {"p",0,0,{18,6,6,18}}, {"p",0,0,{6,6,18,18}} },
	["sun"] = { {"c",0,1,{12,12,4}}, {"p",0,0,{12,2,12,4}}, {"p",0,0,{12,20,12,22}}, {"p",0,0,{4.93,4.93,6.34,6.34}}, {"p",0,0,{17.66,17.66,19.07,19.07}}, {"p",0,0,{2,12,4,12}}, {"p",0,0,{20,12,22,12}}, {"p",0,0,{6.34,17.66,4.93,19.07}}, {"p",0,0,{19.07,4.93,17.66,6.34}} },
	["volume-x"] = { {"p",1,1,{11,5,6,9,2,9,2,15,6,15,11,19}}, {"p",0,0,{22,9,16,15}}, {"p",0,0,{16,9,22,15}} },
	["volume-1"] = { {"p",1,1,{11,5,6,9,2,9,2,15,6,15,11,19}}, {"p",0,0,{15.54,8.46,16.1,9.13,16.54,9.88,16.83,10.7,16.98,11.56,16.98,12.43,16.83,13.29,16.54,14.11,16.1,14.86,15.54,15.53}} },
	["volume-2"] = { {"p",1,1,{11,5,6,9,2,9,2,15,6,15,11,19}}, {"p",0,0,{15.54,8.46,16.1,9.13,16.54,9.88,16.83,10.7,16.98,11.56,16.98,12.43,16.83,13.29,16.54,14.11,16.1,14.86,15.54,15.53}}, {"p",0,0,{19.07,4.93,20.19,6.27,21.06,7.77,21.66,9.41,21.96,11.13,21.96,12.87,21.66,14.59,21.06,16.23,20.19,17.73,19.07,19.07}} },
	["timer"] = { {"p",0,0,{10,2,14,2}}, {"p",0,0,{12,14,15,11}}, {"c",0,0,{12,14,8}} },
	["hourglass"] = { {"p",0,0,{5,22,19,22}}, {"p",0,0,{5,2,19,2}}, {"p",0,0,{17,22,17,17.83,16.98,17.52,16.9,17.21,16.78,16.92,16.62,16.65,16.41,16.41,12,12,7.59,16.41,7.38,16.65,7.22,16.92,7.1,17.21,7.02,17.52,7,17.83,7,22}}, {"p",0,0,{7,2,7,6.17,7.02,6.48,7.1,6.79,7.22,7.08,7.38,7.35,7.59,7.59,12,12,16.41,7.59,16.62,7.35,16.78,7.08,16.9,6.79,16.98,6.48,17,6.17,17,2}} },
	["music"] = { {"p",0,0,{9,18,9,5,21,3,21,16}}, {"c",0,1,{6,18,3}}, {"c",0,1,{18,16,3}} },
	["flag"] = { {"p",1,0,{4,15,4.05,14.96,4.2,14.84,4.47,14.68,4.88,14.5,5.42,14.32,6.11,14.16,6.97,14.04,8,14,9.08,14.09,10.09,14.31,11.06,14.63,12,15,12.94,15.37,13.91,15.69,14.92,15.91,16,16,17.03,15.96,17.89,15.84,18.58,15.68,19.12,15.5,19.53,15.32,19.8,15.16,19.95,15.04,20,15,20,3,19.95,3.04,19.8,3.16,19.53,3.32,19.12,3.5,18.58,3.68,17.89,3.84,17.03,3.96,16,4,14.92,3.91,13.91,3.69,12.94,3.37,12,3,11.06,2.63,10.09,2.31,9.08,2.09,8,2,6.97,2.04,6.11,2.16,5.42,2.32,4.88,2.5,4.47,2.68,4.2,2.84,4.05,2.96,4,3}}, {"p",0,0,{4,22,4,15}} },
	["rotate-ccw"] = { {"p",0,0,{3,12,3.13,13.51,3.51,14.97,4.12,16.35,4.96,17.61,6,18.71,7.21,19.62,8.56,20.31,10,20.77,11.5,20.99,13.01,20.94,14.49,20.65,15.9,20.11,17.21,19.34,18.36,18.36,19.34,17.21,20.11,15.9,20.65,14.49,20.94,13.01,20.99,11.5,20.77,10,20.31,8.56,19.62,7.21,18.71,6,17.61,4.96,16.35,4.12,14.97,3.51,13.51,3.13,12,3,10.52,3.12,9.07,3.46,7.69,4.02,6.41,4.79,5.26,5.74,3,8}}, {"p",0,0,{3,3,3,8,8,8}} },
}

local spriteModule = nil
if CONFIG.IconMode ~= "vector" and not CONFIG.IconResolver then
	local ok, mod = pcall(function()
		local src = game:HttpGet(CONFIG.LucideModuleUrl)
		return loadstring(src)()
	end)
	if ok and type(mod) == "table" and type(mod.GetAsset) == "function" then
		spriteModule = mod
	end
end

local function spriteData(name, px)
	if CONFIG.IconMode == "vector" then
		return nil
	end
	if CONFIG.IconResolver then
		local ok, data = pcall(CONFIG.IconResolver, name, px)
		if ok and type(data) == "table" and data.Image then
			return data
		end
	end
	local id = CONFIG.IconIds[name]
	if id then
		return { Image = id }
	end
	if spriteModule then
		local ok, a = pcall(spriteModule.GetAsset, name, px > 48 and 256 or 48)
		if ok and type(a) == "table" then
			local image = a.Url or a.Image
			if image then
				return { Image = image, RectSize = a.ImageRectSize or a.RectSize, RectOffset = a.ImageRectOffset or a.RectOffset }
			end
		end
	end
	return nil
end

-- draws one Lucide icon centred at (cx, cy). returns an icon object used by iconColor()
local function newIcon(parent, name, cx, cy, px, color, z)
	z = z or 2
	local data = spriteData(name, px)
	if data then
		local img = make("ImageLabel", {
			Name = "Lucide_" .. name,
			BackgroundTransparency = 1,
			BorderSizePixel = 0,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset(cx, cy),
			Size = UDim2.fromOffset(px, px),
			Image = data.Image,
			ImageRectOffset = data.RectOffset or Vector2.new(0, 0),
			ImageRectSize = data.RectSize or Vector2.new(0, 0),
			ImageColor3 = color,
			ScaleType = Enum.ScaleType.Fit,
			ZIndex = z,
		}, parent)
		return { root = img, sprite = true, color = color }
	end

	local root = make("Frame", {
		Name = "Lucide_" .. name,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(cx, cy),
		Size = UDim2.fromOffset(px, px),
		ZIndex = z,
	}, parent)
	local icon = { root = root, sprite = false, color = color, solids = {}, strokes = {} }
	local def = LUCIDE[name]
	if not def then
		return icon
	end

	local s = px / 24
	local sw = math.max(1.6, CONFIG.IconStroke * s)

	local function solid(props)
		props.BackgroundColor3 = color
		props.BorderSizePixel = 0
		props.ZIndex = z
		local f = make("Frame", props, root)
		table.insert(icon.solids, f)
		return f
	end

	local function segment(x1, y1, x2, y2)
		local dx, dy = x2 - x1, y2 - y1
		local len = math.sqrt(dx * dx + dy * dy)
		local f = solid({
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset((x1 + x2) / 2, (y1 + y2) / 2),
			Size = UDim2.fromOffset(len + sw, sw),
			Rotation = math.deg(math.atan2(dy, dx)),
		})
		round(f)
	end

	-- scanline fill of a polygon (the outline stroke hides the stepped edge)
	local function fillPoly(pts)
		local n = #pts / 2
		local ymin, ymax = math.huge, -math.huge
		for i = 1, n do
			ymin = math.min(ymin, pts[2 * i])
			ymax = math.max(ymax, pts[2 * i])
		end
		local y = ymin + 0.5
		while y < ymax do
			local xs = {}
			for i = 1, n do
				local j = i % n + 1
				local x1, y1, x2, y2 = pts[2 * i - 1], pts[2 * i], pts[2 * j - 1], pts[2 * j]
				if (y1 <= y and y2 > y) or (y2 <= y and y1 > y) then
					table.insert(xs, x1 + (y - y1) * (x2 - x1) / (y2 - y1))
				end
			end
			table.sort(xs)
			for k = 1, #xs - 1, 2 do
				local xa, xb = xs[k], xs[k + 1]
				if xb - xa > 0.1 then
					solid({
						Position = UDim2.fromOffset(xa, y - 0.9),
						Size = UDim2.fromOffset(xb - xa, 1.8),
					})
				end
			end
			y = y + 1
		end
	end

	for _, shape in ipairs(def) do
		local kind, closed, filled, d = shape[1], shape[2] == 1, shape[3] == 1, shape[4]
		if kind == "p" then
			local pts = {}
			for i, v in ipairs(d) do
				pts[i] = v * s
			end
			local n = #pts / 2
			for i = 1, n - 1 do
				segment(pts[2 * i - 1], pts[2 * i], pts[2 * i + 1], pts[2 * i + 2])
			end
			if closed and n > 2 then
				segment(pts[2 * n - 1], pts[2 * n], pts[1], pts[2])
			end
			if filled then
				fillPoly(pts)
			end
		elseif kind == "c" then
			local ccx, ccy, r = d[1] * s, d[2] * s, d[3] * s
			if filled then
				local dia = 2 * r + sw
				local f = solid({
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromOffset(ccx, ccy),
					Size = UDim2.fromOffset(dia, dia),
				})
				round(f)
			else
				local dia = math.max(2, 2 * r - sw)
				local f = make("Frame", {
					BackgroundTransparency = 1,
					BorderSizePixel = 0,
					AnchorPoint = Vector2.new(0.5, 0.5),
					Position = UDim2.fromOffset(ccx, ccy),
					Size = UDim2.fromOffset(dia, dia),
					ZIndex = z,
				}, root)
				round(f)
				local st = make("UIStroke", { Thickness = sw, Color = color, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, f)
				table.insert(icon.strokes, st)
			end
		elseif kind == "r" then
			local rx, ry, rw, rh, rr = d[1] * s, d[2] * s, d[3] * s, d[4] * s, (d[5] or 0) * s
			local f = solid({
				Position = UDim2.fromOffset(rx - sw / 2, ry - sw / 2),
				Size = UDim2.fromOffset(rw + sw, rh + sw),
			})
			round(f, rr + sw / 2)
		end
	end
	return icon
end

local function iconColor(icon, color, time)
	if icon.color == color then
		return
	end
	icon.color = color
	if icon.sprite then
		if time then
			tween(icon.root, time, { ImageColor3 = color })
		else
			icon.root.ImageColor3 = color
		end
		return
	end
	for _, f in ipairs(icon.solids) do
		if time then
			tween(f, time, { BackgroundColor3 = color })
		else
			f.BackgroundColor3 = color
		end
	end
	for _, st in ipairs(icon.strokes) do
		if time then
			tween(st, time, { Color = color })
		else
			st.Color = color
		end
	end
end

------------------------------------------------------------------------------------------
-- TEXT HELPERS
------------------------------------------------------------------------------------------
local measureCache = {}
local function measure(str, size, font)
	local key = str .. "|" .. size .. "|" .. tostring(font.Weight.Value)
	if measureCache[key] then
		return measureCache[key]
	end
	local ok, width = pcall(function()
		local p = Instance.new("GetTextBoundsParams")
		p.Text = str
		p.Font = font
		p.Size = size
		p.Width = 100000
		return TextService:GetTextBoundsAsync(p).X
	end)
	if not ok then
		width = #str * size * 0.58
	end
	measureCache[key] = width
	return width
end

local function fit(str, size, font, maxW)
	if measure(str, size, font) <= maxW then
		return str
	end
	local s = str
	while #s > 1 do
		s = string.sub(s, 1, #s - 1)
		local candidate = (string.gsub(s, "%s+$", "")) .. "..."
		if measure(candidate, size, font) <= maxW then
			return candidate
		end
	end
	return "..."
end

local function fmtMS(sec) -- "05:07"
	sec = math.max(0, math.floor(sec))
	return string.format("%02d:%02d", math.min(99, sec // 60), sec % 60)
end

local function fmtRemaining(sec) -- "-1:23"
	sec = math.max(0, math.floor(sec))
	return string.format("-%d:%02d", sec // 60, sec % 60)
end

local function fmtElapsed(sec) -- "1:23"
	sec = math.max(0, math.floor(sec))
	return string.format("%d:%02d", sec // 60, sec % 60)
end

local function fmtStopwatch(sec) -- "00:07.62"
	sec = math.max(0, sec)
	local m = math.min(99, math.floor(sec / 60))
	return string.format("%02d:%02d.%02d", m, math.floor(sec % 60), math.floor((sec * 100) % 100))
end

-- tabular clock: every character lives in its own fixed-width cell so digits never jitter
local function makeClock(parent, o)
	local H = o.size + 12
	local f = make("Frame", {
		Name = o.name or "Clock",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(o.ax or 0, o.ay or 0.5),
		Position = UDim2.fromOffset(o.x or 0, o.y or 0),
		ZIndex = o.z or 2,
	}, parent)
	local cells = {}
	local x = 0
	for i = 1, #o.pattern do
		local ch = string.sub(o.pattern, i, i)
		local minor = o.minorFrom ~= nil and i >= o.minorFrom
		local sz = minor and o.minorSize or o.size
		local w = (ch == ":" and sz * 0.36) or (ch == "." and sz * 0.3) or sz * 0.6
		local lbl = text(f, {
			text = ch, size = sz, font = o.font or F_BOLD, color = minor and (o.minorColor or o.color) or o.color,
			x = x + w / 2, y = H / 2 + (minor and (o.size - sz) * 0.22 or 0), ax = 0.5, ay = 0.5,
			w = w + 2, h = sz + 10, align = "Center", z = o.z or 2, name = "Cell" .. i,
		})
		cells[i] = { label = lbl, minor = minor }
		x = x + w
	end
	f.Size = UDim2.fromOffset(x, H)
	local clock = { frame = f, width = x, height = H }
	function clock.set(str)
		for i, c in ipairs(cells) do
			local ch = string.sub(str, i, i)
			if c.label.Text ~= ch then
				c.label.Text = ch
			end
		end
	end
	function clock.setColor(major, minor)
		for _, c in ipairs(cells) do
			c.label.TextColor3 = c.minor and (minor or major) or major
		end
	end
	return clock
end

------------------------------------------------------------------------------------------
-- ROOT GUI
------------------------------------------------------------------------------------------
local guiParent = playerGui
do
	local ok, h = pcall(function()
		return gethui and gethui()
	end)
	if ok and typeof(h) == "Instance" then
		guiParent = h
	end
end

for _, holder in ipairs({ playerGui, guiParent }) do
	local old = holder:FindFirstChild("Lunarion")
	if old then
		old:Destroy()
	end
end

local gui = make("ScreenGui", {
	Name = "Lunarion",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 20,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
}, guiParent)

-- zero-size anchor at top-centre; UIScale lives here so offsets stay pixel-exact
local root = box(gui, { x = 0, y = 0, w = 0, h = 0, name = "Root" })
root.Position = UDim2.new(0.5, CONFIG.CenterOffsetX, 0, 0)
local uiScale = make("UIScale", { Scale = 1 }, root)

local function updateScale()
	local s = CONFIG.Scale
	if CONFIG.AutoScale then
		local cam = workspace.CurrentCamera
		if cam then
			s = s * math.clamp(cam.ViewportSize.Y / 1080, 0.55, 2.5)
		end
	end
	uiScale.Scale = s
end
updateScale()
if workspace.CurrentCamera then
	workspace.CurrentCamera:GetPropertyChangedSignal("ViewportSize"):Connect(updateScale)
end

local TOP = CONFIG.TopOffset

------------------------------------------------------------------------------------------
-- STATE
------------------------------------------------------------------------------------------
local current = nil -- the Sound being followed
local NOTHING = { title = "Not Playing", artist = "Play a song to see it here", hue = 0.62 }
local meta = NOTHING
local position = 0
local playing = false
local volume = 0.5

local baseBrightness = Lighting.Brightness
local brightness = math.clamp(CONFIG.StartBrightness, 0, 1)

local mode = "collapsed" -- collapsed | player | expanded | timer | stopwatch
local modeToken = 0
local pickerOpen = false
local pickerMinutes = CONFIG.TimerDefaultMinutes
local pickerValue = pickerMinutes -- float while dragging

local timer = { active = false, running = false, total = 0, remaining = 0, endAt = 0 }
local sw = { active = false, running = false, base = 0, t0 = 0, laps = {}, lapMark = 0 }

local function swElapsed()
	if sw.running then
		return sw.base + (os.clock() - sw.t0)
	end
	return sw.base
end

local function timerRemaining()
	return timer.running and math.max(0, timer.endAt - os.clock()) or timer.remaining
end

-- forward declarations
local setMode, setPicker, layoutPills, refreshTrack, refreshStopwatchSize, nextTrack, prevTrack, setCurrent

------------------------------------------------------------------------------------------
-- MUSIC LOGIC
------------------------------------------------------------------------------------------
local function duration()
	if current and current.TimeLength > 0 then
		return current.TimeLength
	end
	return 0
end

local metaCache = {}

local function hueOf(str)
	local h = 0
	for i = 1, #str do
		h = (h * 31 + string.byte(str, i)) % 360
	end
	return h / 360
end

local function fetchMeta(sound)
	local title = sound:GetAttribute("Title")
	local artist = sound:GetAttribute("Artist")
	local m = {
		title = tostring(title or sound.Name),
		artist = tostring(artist or "Unknown artist"),
	}
	local id = tonumber(string.match(sound.SoundId, "%d+"))
	if id and (not title or not artist) then
		local cached = metaCache[id]
		if cached == nil then
			task.spawn(function()
				local ok, info = pcall(function()
					return MarketplaceService:GetProductInfo(id)
				end)
				metaCache[id] = ok and info and { name = info.Name, creator = info.Creator and info.Creator.Name } or false
				if current == sound then
					setCurrent(sound)
				end
			end)
		elseif cached then
			if not title and cached.name then
				m.title = tostring(cached.name)
			end
			if not artist and cached.creator then
				m.artist = tostring(cached.creator)
			end
		end
	end
	m.hue = hueOf(m.title .. m.artist)
	return m
end

function setCurrent(sound)
	current = sound
	if sound then
		meta = fetchMeta(sound)
		volume = math.clamp(sound.Volume, 0, 1)
	else
		meta = NOTHING
		position, playing = 0, false
	end
	task.spawn(refreshTrack)
end

local function isSong(s)
	if not s:IsA("Sound") or not s.IsPlaying then
		return false
	end
	if s:GetAttribute("LunarionIgnore") then
		return false
	end
	if s.TimeLength > 0 and s.TimeLength < CONFIG.MinSongSeconds then
		return false
	end
	if s:FindFirstAncestorWhichIsA("BasePart") or s:FindFirstAncestorWhichIsA("Attachment") then
		return false
	end
	return true
end

local function hookSound(s)
	if not s:IsA("Sound") then
		return
	end
	local function onStart()
		if s ~= current and isSong(s) then
			setCurrent(s)
		end
	end
	s.Played:Connect(onStart)
	s.Resumed:Connect(onStart)
end

local function scanForSong()
	if current and current.Parent and current.IsPlaying then
		return
	end
	for _, rootInst in ipairs({ workspace, SoundService }) do
		for _, d in ipairs(rootInst:GetDescendants()) do
			if d ~= current and isSong(d) then
				setCurrent(d)
				return
			end
		end
	end
end

local function siblingSounds()
	local list = {}
	if current and current.Parent then
		for _, c in ipairs(current.Parent:GetChildren()) do
			if c:IsA("Sound") and not c:GetAttribute("LunarionIgnore") then
				table.insert(list, c)
			end
		end
	end
	return list
end

local function step(dir)
	if not current then
		return
	end
	local list = siblingSounds()
	local idx = table.find(list, current)
	if #list <= 1 or not idx then
		current.TimePosition = 0
		return
	end
	local target = list[((idx - 1 + dir) % #list) + 1]
	current:Stop()
	current.TimePosition = 0
	target.TimePosition = 0
	target:Play()
	setCurrent(target)
end

function nextTrack()
	if CONFIG.OnNext and current then
		task.spawn(CONFIG.OnNext, current)
	else
		step(1)
	end
end

function prevTrack()
	if not current then
		return
	end
	if position > 3 then
		current.TimePosition = 0
	elseif CONFIG.OnPrev then
		task.spawn(CONFIG.OnPrev, current)
	else
		step(-1)
	end
end

local function setPlaying(value)
	if not current then
		return
	end
	if value then
		current:Play()
	else
		current:Pause()
	end
end

local function seek(alpha)
	if current and duration() > 0 then
		current.TimePosition = alpha * duration()
	end
end

local function setVolume(v)
	volume = math.clamp(v, 0, 1)
	if current then
		current.Volume = volume
	end
	if CONFIG.OnVolumeChanged then
		task.spawn(CONFIG.OnVolumeChanged, volume)
	end
end

local function setBrightness(v)
	brightness = math.clamp(v, 0, 1)
	if CONFIG.ControlLighting then
		Lighting.Brightness = baseBrightness * brightness
	end
	if CONFIG.OnBrightnessChanged then
		task.spawn(CONFIG.OnBrightnessChanged, brightness)
	end
end

------------------------------------------------------------------------------------------
-- SHARED WIDGETS: generated artwork + equalizer
------------------------------------------------------------------------------------------
local artGrads = {}

local function applyArt(grad)
	local h = meta.hue
	if current then
		grad.Color = ColorSequence.new(Color3.fromHSV(h, 0.55, 1), Color3.fromHSV((h + 0.09) % 1, 0.85, 0.5))
	else
		grad.Color = ColorSequence.new(rgb(70, 70, 78), rgb(38, 38, 44))
	end
end

-- album-art tile: gradient square with a Lucide music note
local function buildArt(parent, x, y, size, radius, ax, ay)
	local art = box(parent, { x = x, y = y, w = size, h = size, ax = ax, ay = ay, color = C.White, r = radius, name = "Art" })
	local grad = make("UIGradient", { Rotation = 55 }, art)
	applyArt(grad)
	table.insert(artGrads, grad)
	newIcon(art, "music", size / 2, size / 2, size * 0.46, rgb(255, 255, 255), 2)
	return art
end

local eqs = {}
local function buildEq(parent, x, y, bars, barW, gap, maxH, color)
	local eq = { bars = {}, maxH = maxH, barW = barW }
	local holder = box(parent, {
		x = x, y = y, w = bars * barW + (bars - 1) * gap, h = maxH, ax = 1, ay = 0.5, name = "Equalizer",
	})
	for i = 1, bars do
		local b = box(holder, {
			x = (i - 1) * (barW + gap), y = maxH / 2, w = barW, h = 4, ay = 0.5, color = color, r = true, name = "Bar" .. i,
		})
		eq.bars[i] = { frame = b, h = 4 }
	end
	eq.holder = holder
	eq.width = holder.Size.X.Offset
	table.insert(eqs, eq)
	return eq
end

local function updateEqs(now, dt)
	local k = math.clamp(dt * 14, 0, 1)
	for _, eq in ipairs(eqs) do
		if eq.holder.Visible then
			for i, b in ipairs(eq.bars) do
				local target = 4
				if playing then
					target = 4 + (eq.maxH - 4) * (0.25 + 0.75 * math.abs(math.sin(now * (2.1 + i * 0.83) + i * 1.9)))
				end
				b.h = b.h + (target - b.h) * k
				b.frame.Size = UDim2.fromOffset(eq.barW, b.h)
			end
		end
	end
end

------------------------------------------------------------------------------------------
-- COLLAPSED PILL ROW  (the Dynamic Island)
------------------------------------------------------------------------------------------
local PILL_H = 56
local PILL_GAP = 10

UI.row = box(root, {
	class = "CanvasGroup", x = 0, y = -PILL_H - 20, w = 100, h = PILL_H, ax = 0.5, ay = 0, name = "Pills", z = 3,
})
UI.row.BackgroundTransparency = 1

local function newPill(name, color)
	local p = box(UI.row, { x = 0, y = PILL_H / 2, w = 100, h = PILL_H, ax = 0.5, ay = 0.5, color = color or C.Pill, r = true, name = name })
	hairline(p, 0.9)
	return p
end

-- chevron button
UI.chevron = box(UI.row, { x = PILL_H / 2, y = PILL_H / 2, w = PILL_H, h = PILL_H, ax = 0.5, ay = 0.5, color = C.Pill, r = true, name = "ChevronPill" })
hairline(UI.chevron, 0.9)
newIcon(UI.chevron, "chevron-down", PILL_H / 2, PILL_H / 2, 26, rgb(235, 235, 240), 3)
UI.chevronHit = hit(UI.chevron, { full = true })
press(UI.chevronHit, UI.chevron, 0.9)

-- song pill
UI.songPill = newPill("SongPill")
UI.songArtHolder = buildArt(UI.songPill, 8, PILL_H / 2, 40, true, 0, 0.5)
UI.songPillTitle = text(UI.songPill, {
	text = "", size = 17, font = F_BOLD, color = C.White, x = 8 + 40 + 10, y = PILL_H / 2, ay = 0.5, w = 200, h = 26, name = "Title",
})
UI.songEq = buildEq(UI.songPill, 0, PILL_H / 2, 4, 3, 2.5, 20, C.White)
UI.songHit = hit(UI.songPill, { full = true })

-- timer pill
UI.timerPill = newPill("TimerPill")
newIcon(UI.timerPill, "hourglass", 18 + 11, PILL_H / 2, 22, TIMER_COLOR, 3)
UI.timerPillClock = makeClock(UI.timerPill, {
	pattern = "00:00", size = 18, color = TIMER_COLOR, x = 18 + 22 + 9, y = PILL_H / 2, name = "Time",
})
UI.timerPillW = 18 + 22 + 9 + UI.timerPillClock.width + 20
UI.timerPillHit = hit(UI.timerPill, { full = true })
UI.timerPill.Visible = false

-- stopwatch pill
UI.swPill = newPill("StopwatchPill")
newIcon(UI.swPill, "timer", 18 + 11, PILL_H / 2, 22, SW_COLOR, 3)
UI.swPillClock = makeClock(UI.swPill, {
	pattern = "00:00", size = 18, color = SW_COLOR, x = 18 + 22 + 9, y = PILL_H / 2, name = "Time",
})
UI.swPillW = 18 + 22 + 9 + UI.swPillClock.width + 20
UI.swPillHit = hit(UI.swPill, { full = true })
UI.swPill.Visible = false

for _, p in ipairs({ UI.songPill, UI.timerPill, UI.swPill }) do
	make("UIScale", { Scale = 1 }, p)
end
press(UI.songHit, UI.songPill, 0.95)
press(UI.timerPillHit, UI.timerPill, 0.94)
press(UI.swPillHit, UI.swPill, 0.94)

local pillSig = ""
local rowWidth = 200
local shownTimerPill, shownSwPill = false, false
local pillsReady = false

local function popIn(pill)
	local sc = pill:FindFirstChildOfClass("UIScale")
	sc.Scale = 0.5
	tween(sc, 0.6, { Scale = 1 }, Enum.EasingStyle.Back)
end

-- pills are centre-anchored: x is the left edge of the pill
local function place(pill, x, w)
	local pos, size = UDim2.fromOffset(x + w / 2, PILL_H / 2), UDim2.fromOffset(w, PILL_H)
	if pillsReady then
		tween(pill, 0.45, { Position = pos, Size = size })
	else
		pill.Position, pill.Size = pos, size
	end
end

function layoutPills()
	local titleW = measure(UI.songPillTitle.Text, 17, F_BOLD)
	local songW = math.ceil(8 + 40 + 10 + titleW + 12 + UI.songEq.width + 18)
	local timerW = timer.active and math.ceil(UI.timerPillW) or 0
	local swW = sw.active and math.ceil(UI.swPillW) or 0
	local sig = table.concat({ songW, timerW, swW }, ",")
	if sig == pillSig then
		return
	end
	pillSig = sig

	local x = PILL_H + PILL_GAP
	place(UI.songPill, x, songW)
	UI.songEq.holder.Position = UDim2.fromOffset(songW - 18, PILL_H / 2)
	x = x + songW

	if timer.active then
		x = x + PILL_GAP
		if not shownTimerPill then
			UI.timerPill.Position = UDim2.fromOffset(x + timerW / 2, PILL_H / 2)
			UI.timerPill.Size = UDim2.fromOffset(timerW, PILL_H)
			UI.timerPill.Visible = true
			popIn(UI.timerPill)
		else
			place(UI.timerPill, x, timerW)
		end
		x = x + timerW
	else
		UI.timerPill.Visible = false
	end
	shownTimerPill = timer.active

	if sw.active then
		x = x + PILL_GAP
		if not shownSwPill then
			UI.swPill.Position = UDim2.fromOffset(x + swW / 2, PILL_H / 2)
			UI.swPill.Size = UDim2.fromOffset(swW, PILL_H)
			UI.swPill.Visible = true
			popIn(UI.swPill)
		else
			place(UI.swPill, x, swW)
		end
		x = x + swW
	else
		UI.swPill.Visible = false
	end
	shownSwPill = sw.active

	rowWidth = x
	if pillsReady then
		tween(UI.row, 0.45, { Size = UDim2.fromOffset(x, PILL_H) })
	else
		UI.row.Size = UDim2.fromOffset(x, PILL_H)
	end
end

------------------------------------------------------------------------------------------
-- SHELL  (the big rounded island that springs between sizes)
------------------------------------------------------------------------------------------
UI.shadow = box(root, { x = 0, y = 0, w = 0, h = 0, name = "Shadow", z = 1 })
UI.shadow.Visible = false
UI.shadowLayers = {}
for _, spec in ipairs({ { 4, 0.9, 8 }, { 12, 0.94, 14 }, { 24, 0.97, 24 } }) do
	local l = box(UI.shadow, { x = 0, y = TOP + spec[3] - spec[1], w = 100, h = 100, ax = 0.5, ay = 0, color = rgb(0, 0, 0), alpha = spec[2], r = 30, name = "Layer" })
	UI.shadowLayers[#UI.shadowLayers + 1] = { frame = l, corner = l:FindFirstChildOfClass("UICorner"), pad = spec[1], base = spec[2] }
end

UI.shell = box(root, {
	x = 0, y = TOP, w = 200, h = PILL_H, ax = 0.5, ay = 0, color = C.White, r = 40, name = "Shell", z = 2,
})
UI.shell.Visible = false
-- glass rim: brighter at the top edge, fades out towards the bottom
UI.shellStroke = make("UIStroke", {
	Thickness = 1.5, Color = C.White, Transparency = 0, ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
}, UI.shell)
make("UIGradient", {
	Rotation = 90,
	Transparency = NumberSequence.new({
		NumberSequenceKeypoint.new(0, 0.62),
		NumberSequenceKeypoint.new(0.35, 0.82),
		NumberSequenceKeypoint.new(1, 0.95),
	}),
}, UI.shellStroke)
make("UIGradient", {
	Rotation = 90,
	Color = ColorSequence.new(rgb(18, 18, 21), rgb(4, 4, 5)),
}, UI.shell)
UI.shellCorner = UI.shell:FindFirstChildOfClass("UICorner")

UI.clip = box(UI.shell, { class = "CanvasGroup", x = 0, y = 0, w = 0, h = 0, r = 40, name = "Clip" })
UI.clip.BackgroundTransparency = 1
UI.clip.Size = UDim2.fromScale(1, 1)
UI.clipCorner = UI.clip:FindFirstChildOfClass("UICorner")

UI.sprW = newSpring(200, 230, 23)
UI.sprH = newSpring(PILL_H, 230, 23)
UI.sprR = newSpring(PILL_H / 2, 300, 28)
UI.shellSprings = { UI.sprW, UI.sprH, UI.sprR }

local function applyShell()
	local w, h = UI.sprW.x, UI.sprH.x
	local r = math.max(0, math.min(UI.sprR.x, h / 2, w / 2))
	UI.shell.Size = UDim2.fromOffset(w, h)
	UI.shellCorner.CornerRadius = UDim.new(0, r)
	UI.clipCorner.CornerRadius = UDim.new(0, r)
	for _, l in ipairs(UI.shadowLayers) do
		l.frame.Size = UDim2.fromOffset(w + l.pad * 2, h + l.pad * 2)
		l.corner.CornerRadius = UDim.new(0, r + l.pad)
	end
end

local function updateShell(dt)
	local moving = false
	for _, s in ipairs(UI.shellSprings) do
		if stepSpring(s, dt) then
			moving = true
		end
	end
	if moving or UI.shell.Visible then
		applyShell()
	end
end

local views = {}
local function newView(name, w, h)
	local v = box(UI.clip, { class = "CanvasGroup", x = 0, y = 0, w = w, h = h, ax = 0.5, ay = 0, name = name })
	v.BackgroundTransparency = 1
	v.Position = UDim2.new(0.5, 0, 0, 0)
	v.GroupTransparency = 1
	v.Visible = false
	views[name] = v
	return v
end

------------------------------------------------------------------------------------------
-- NOW PLAYING BLOCK  (compact view + Control Center card)
------------------------------------------------------------------------------------------
UI.players = {}

local function buildPlayer(parent, L)
	local ui = {}
	buildArt(parent, L.artX, L.artY, L.art, L.artR)

	ui.title = text(parent, {
		text = "", size = L.titleSize, font = F_BOLD, color = C.White, x = L.textX, y = L.titleY, ay = 0.5, w = L.textW, h = 30, name = "Title",
	})
	ui.artist = text(parent, {
		text = "", size = L.artistSize, font = F_MED, color = C.Secondary, x = L.textX, y = L.artistY, ay = 0.5, w = L.textW, h = 24, name = "Artist",
	})
	if L.eq then
		buildEq(parent, L.eq[1], L.eq[2], 4, 3.5, 3, 22, C.White)
	end

	local function control(cx, iconName, px, onClick)
		local circle = box(parent, { x = cx, y = L.ctrlY, w = 54, h = 54, ax = 0.5, ay = 0.5, color = C.White, alpha = 1, r = true, name = "Ctl" })
		local icon = newIcon(circle, iconName, 27, 27, px, C.White, 3)
		local b = hit(circle, { full = true, z = 6 })
		feedback(b, circle, 1, 0.9, 0.8)
		press(b, circle, 0.88)
		b.Activated:Connect(onClick)
		return icon, circle
	end

	ui.prevIcon = control(L.prevX, "skip-back", 24, prevTrack)
	local playIconA, circleA = control(L.playX, "pause", 30, function()
		setPlaying(not playing)
	end)
	ui.pauseIcon = playIconA
	ui.playIcon = newIcon(circleA, "play", 27, 27, 30, C.White, 3)
	ui.playIcon.root.Visible = false
	ui.nextIcon = control(L.nextX, "skip-forward", 24, nextTrack)

	-- scrubber (grows while it is being dragged)
	ui.thick = newSpring(6, 420, 30)
	ui.track = box(parent, {
		class = "CanvasGroup", x = L.barX, y = L.barY, w = L.barW, h = 6, ay = 0.5, color = C.Track, r = true, name = "Progress",
	})
	ui.fill = box(ui.track, { x = 0, y = 0, w = 0, h = 0, color = C.White, name = "Fill" })
	ui.fill.Size = UDim2.fromScale(0, 1)
	ui.dragging = false
	ui.dragFrac = 0
	local seekHit = hit(parent, { x = L.barX, y = L.barY - 14, w = L.barW, h = 28, name = "SeekHit" })
	drag(seekHit, "x", function(a)
		ui.dragFrac = a
		seek(a)
	end, function(d)
		ui.dragging = d
		ui.thick.t = d and 12 or 6
		ui.thick.rest = false
	end)

	ui.left = text(parent, {
		text = "0:00", size = 13, font = F_MED, color = C.Secondary, x = L.barX, y = L.timesY, ay = 0.5, w = 100, h = 20, name = "Elapsed",
	})
	ui.right = text(parent, {
		text = "-0:00", size = 13, font = F_MED, color = C.Secondary, x = L.barX + L.barW, y = L.timesY, ax = 1, ay = 0.5,
		w = 100, h = 20, align = "Right", name = "Remaining",
	})
	ui.enabled = true
	table.insert(UI.players, ui)
	return ui
end

------------------------------------------------------------------------------------------
-- VIEW: COMPACT PLAYER (520 x 176)
------------------------------------------------------------------------------------------
UI.PLAYER_W, UI.PLAYER_H = 520, 176
UI.viewPlayer = newView("player", UI.PLAYER_W, UI.PLAYER_H)
buildPlayer(UI.viewPlayer, {
	art = 68, artR = 18, artX = 22, artY = 22,
	textX = 106, textW = 232, titleSize = 20, artistSize = 15, titleY = 44, artistY = 70,
	ctrlY = 56, prevX = 372, playX = 426, nextX = 480,
	barX = 22, barY = 124, barW = 476, timesY = 148,
})

------------------------------------------------------------------------------------------
-- VIEW: CONTROL CENTER (640 x 340, 444 with the timer picker)
------------------------------------------------------------------------------------------
UI.EXP_W, UI.EXP_H, UI.EXP_H_PICK = 640, 340, 444
UI.viewExpanded = newView("expanded", UI.EXP_W, UI.EXP_H_PICK)

-- now playing card
UI.npCard = box(UI.viewExpanded, { x = 24, y = 24, w = 408, h = 196, color = C.Card, r = 32, name = "NowPlaying" })
hairline(UI.npCard, 0.94)
buildPlayer(UI.npCard, {
	art = 64, artR = 16, artX = 18, artY = 18,
	textX = 96, textW = 250, titleSize = 20, artistSize = 15, titleY = 38, artistY = 64,
	eq = { 390, 34 },
	ctrlY = 158, prevX = 120, playX = 204, nextX = 288,
	barX = 18, barY = 106, barW = 372, timesY = 128,
})

-- vertical sliders ------------------------------------------------------------------------
local function buildVSlider(parent, x, y, w, h, o)
	local track = box(parent, {
		class = "CanvasGroup", x = x + w / 2, y = y + h / 2, w = w, h = h, ax = 0.5, ay = 0.5, color = C.Card, r = 30, name = o.name,
	})
	hairline(track, 0.94)
	local fill = box(track, { x = 0, y = h, w = w, h = 0, ay = 1, color = C.White, name = "Fill" })
	local sc = make("UIScale", { Scale = 1 }, track)
	local b = hit(parent, { x = x + w / 2, y = y + h / 2, w = w, h = h, ax = 0.5, ay = 0.5, name = o.name .. "Hit" })
	drag(b, "y", o.onChange, function(d)
		tween(sc, 0.45, { Scale = d and 1.05 or 1 }, Enum.EasingStyle.Back)
	end)
	return { track = track, fill = fill, w = w, h = h, spring = o.spring, icons = {} }
end

UI.brightnessUI = buildVSlider(UI.viewExpanded, 444, 24, 80, 196, {
	name = "Brightness", spring = newSpring(brightness, 520, 40),
	onChange = function(a)
		setBrightness(a)
	end,
})
UI.brightnessUI.icons.sun = newIcon(UI.brightnessUI.track, "sun", 40, 196 - 34, 28, C.Secondary, 3)

UI.volumeUI = buildVSlider(UI.viewExpanded, 536, 24, 80, 196, {
	name = "Volume", spring = newSpring(volume, 520, 40),
	onChange = function(a)
		setVolume(a)
	end,
})
UI.volumeUI.icons[0] = newIcon(UI.volumeUI.track, "volume-x", 40, 196 - 34, 28, C.Secondary, 3)
UI.volumeUI.icons[1] = newIcon(UI.volumeUI.track, "volume-1", 40, 196 - 34, 28, C.Secondary, 3)
UI.volumeUI.icons[2] = newIcon(UI.volumeUI.track, "volume-2", 40, 196 - 34, 28, C.Secondary, 3)
UI.volumeUI.icons[0].root.Visible = false
UI.volumeUI.icons[1].root.Visible = false

-- tiles ----------------------------------------------------------------------------------
local function buildTile(parent, x, y, w, h, o)
	local tile = box(parent, {
		x = x + w / 2, y = y + h / 2, w = w, h = h, ax = 0.5, ay = 0.5, color = C.Card, r = 30, name = o.name .. "Tile",
	})
	hairline(tile, 0.94)
	local t = { frame = tile, w = w, h = h, accent = o.accent }
	t.badge = box(tile, { x = 18 + 24, y = h / 2, w = 48, h = 48, ax = 0.5, ay = 0.5, color = C.CardHi, r = true, name = "Badge" })
	t.icon = newIcon(t.badge, o.icon, 24, 24, 24, C.White, 3)
	t.label = text(tile, { text = o.label, size = 14, font = F_MED, color = C.Secondary, x = 80, y = h / 2 - 14, ay = 0.5, w = 150, h = 20, name = "Label" })
	t.value = text(tile, { text = "", size = 20, font = F_BOLD, color = C.White, x = 80, y = h / 2 + 11, ay = 0.5, w = 150, h = 28, name = "Value" })
	t.clock = makeClock(tile, {
		pattern = o.pattern, size = 20, color = o.accent, x = 80, y = h / 2 + 11, name = "Clock",
		minorFrom = o.minorFrom, minorSize = 14, minorColor = o.accentDim,
	})
	t.clock.frame.Visible = false
	t.hit = hit(tile, { full = true, z = 5 })
	press(t.hit, tile, 0.96)
	local base = tile.BackgroundColor3
	t.hit.MouseEnter:Connect(function()
		tween(tile, 0.15, { BackgroundColor3 = rgb(38, 38, 42) })
	end)
	t.hit.MouseLeave:Connect(function()
		tween(tile, 0.25, { BackgroundColor3 = base })
	end)

	t.xCircle = box(tile, { x = w - 18 - 19, y = h / 2, w = 38, h = 38, ax = 0.5, ay = 0.5, color = C.Btn, r = true, z = 6, name = "Close" })
	newIcon(t.xCircle, "x", 19, 19, 18, C.White, 7)
	t.xHit = hit(tile, { x = w - 18 - 19, y = h / 2, w = 44, h = 44, ax = 0.5, ay = 0.5, z = 30, name = "CloseHit" })
	press(t.xHit, t.xCircle, 0.86)
	t.xCircle.Visible = false
	t.xHit.Visible = false
	return t
end

UI.timerTile = buildTile(UI.viewExpanded, 24, 232, 290, 84, {
	name = "Timer", label = "Timer", icon = "hourglass", accent = TIMER_COLOR, accentDim = TIMER_COLOR, pattern = "00:00",
})
UI.swTile = buildTile(UI.viewExpanded, 326, 232, 290, 84, {
	name = "Stopwatch", label = "Stopwatch", icon = "timer", accent = SW_COLOR, accentDim = C.GreenDim, pattern = "00:00.00", minorFrom = 6,
})

-- timer picker (ruler) ----------------------------------------------------------------------
UI.RULER_SPACING = 14
UI.RULER_W = 450
UI.RULER_CX = UI.RULER_W / 2
UI.picker = box(UI.viewExpanded, { class = "CanvasGroup", x = 0, y = 328, w = UI.EXP_W, h = UI.EXP_H_PICK - 328, name = "Picker" })
UI.picker.BackgroundTransparency = 1
UI.picker.GroupTransparency = 1
UI.picker.Visible = false

UI.rulerWindow = box(UI.picker, { x = 24, y = 0, w = UI.RULER_W, h = 92, clip = true, name = "RulerWindow" })
UI.ticks, UI.labels = {}, {}
for v = CONFIG.TimerMinMinutes, CONFIG.TimerMaxMinutes do
	local big = v % 5 == 0
	UI.ticks[v] = box(UI.rulerWindow, { x = 0, y = 54, w = 3, h = big and 30 or 22, ax = 0.5, ay = 0.5, color = C.OrangeTick, r = true, name = "Tick" .. v })
	if big then
		UI.labels[v] = text(UI.rulerWindow, {
			text = tostring(v), size = 15, font = F_MED, color = C.OrangeLabel, x = 0, y = 14, ax = 0.5, ay = 0.5,
			w = 50, h = 20, align = "Center", name = "Label" .. v,
		})
	end
end
newIcon(UI.picker, "chevron-up", 24 + UI.RULER_CX, 86, 16, TIMER_COLOR, 3)

UI.startBtn = box(UI.picker, { x = 24 + UI.RULER_W + 12 + 65, y = 46, w = 130, h = 52, ax = 0.5, ay = 0.5, color = TIMER_COLOR, r = true, name = "StartButton" })
UI.startLabel = text(UI.startBtn, {
	text = "Start 33 min", size = 17, font = F_BOLD, color = C.Ink, x = 65, y = 26, ax = 0.5, ay = 0.5, w = 126, h = 24, align = "Center",
})
UI.startHit = hit(UI.startBtn, { full = true })
press(UI.startHit, UI.startBtn, 0.93)
UI.rulerHit = hit(UI.picker, { x = 24, y = 0, w = UI.RULER_W, h = 92, name = "RulerHit" })

local function renderRuler()
	local sel = math.clamp(math.floor(pickerValue + 0.5), CONFIG.TimerMinMinutes, CONFIG.TimerMaxMinutes)
	local half = UI.RULER_CX + 12
	for v = CONFIG.TimerMinMinutes, CONFIG.TimerMaxMinutes do
		local x = UI.RULER_CX + (v - pickerValue) * UI.RULER_SPACING
		local d = math.abs(x - UI.RULER_CX)
		local tk = UI.ticks[v]
		local lb = UI.labels[v]
		if d > half then
			tk.Visible = false
			if lb then
				lb.Visible = false
			end
		else
			local fade = math.clamp((d - 70) / (half - 70), 0, 1)
			local big = v % 5 == 0
			tk.Visible = true
			tk.Position = UDim2.fromOffset(x, 54)
			if v == sel then
				tk.Size = UDim2.fromOffset(4, 44)
				tk.BackgroundColor3 = C.White
			else
				tk.Size = UDim2.fromOffset(3, big and 30 or 22)
				tk.BackgroundColor3 = v < sel and TIMER_COLOR or C.OrangeTick
			end
			tk.BackgroundTransparency = fade
			if lb then
				lb.Visible = true
				lb.Position = UDim2.fromOffset(x, 14)
				if v <= sel then
					lb.TextColor3 = TIMER_COLOR
					lb.FontFace = F_BOLD
				else
					lb.TextColor3 = C.OrangeLabel
					lb.FontFace = F_MED
				end
				lb.TextTransparency = fade
			end
		end
	end
	pickerMinutes = sel
	setText(UI.startLabel, "Start " .. sel .. " min")
end

do
	local dragging, startX, startVal = false, 0, 0
	UI.rulerHit.InputBegan:Connect(function(input)
		if isPointer(input) then
			dragging = true
			startX = input.Position.X
			startVal = pickerValue
		end
	end)
	UserInputService.InputChanged:Connect(function(input)
		if dragging and isMove(input) then
			local dx = (input.Position.X - startX) / uiScale.Scale
			pickerValue = math.clamp(startVal - dx / UI.RULER_SPACING, CONFIG.TimerMinMinutes, CONFIG.TimerMaxMinutes)
			renderRuler()
		end
	end)
	UserInputService.InputEnded:Connect(function(input)
		if dragging and isPointer(input) then
			dragging = false
			pickerValue = math.floor(pickerValue + 0.5)
			renderRuler()
		end
	end)
end

------------------------------------------------------------------------------------------
-- VIEW: TIMER PANEL (560 x 188)
------------------------------------------------------------------------------------------
local PANEL_W = 560
UI.viewTimer = newView("timer", PANEL_W, 188)
newIcon(UI.viewTimer, "hourglass", 36, 36, 20, TIMER_COLOR, 3)
text(UI.viewTimer, { text = "Timer", size = 17, font = F_BOLD, color = TIMER_COLOR, x = 54, y = 36, ay = 0.5, w = 200, h = 24, name = "Label" })
UI.timerBig = makeClock(UI.viewTimer, { pattern = "00:00", size = 58, color = TIMER_COLOR, x = 24, y = 92, name = "Value" })

UI.timerPlayCircle = box(UI.viewTimer, { x = 422, y = 82, w = 68, h = 68, ax = 0.5, ay = 0.5, color = C.OrangeTint, r = true, name = "PlayCircle" })
UI.timerPauseIcon = newIcon(UI.timerPlayCircle, "pause", 34, 34, 28, TIMER_COLOR, 3)
UI.timerPlayIcon = newIcon(UI.timerPlayCircle, "play", 34, 34, 28, TIMER_COLOR, 3)
UI.timerPlayHit = hit(UI.timerPlayCircle, { full = true })
feedback(UI.timerPlayHit, UI.timerPlayCircle, 0, 0.2, 0.4)
press(UI.timerPlayHit, UI.timerPlayCircle, 0.9)

UI.timerCloseCircle = box(UI.viewTimer, { x = 502, y = 82, w = 68, h = 68, ax = 0.5, ay = 0.5, color = C.Btn, r = true, name = "CloseCircle" })
newIcon(UI.timerCloseCircle, "x", 34, 34, 28, C.White, 3)
UI.timerCloseHit = hit(UI.timerCloseCircle, { full = true })
feedback(UI.timerCloseHit, UI.timerCloseCircle, 0, 0.2, 0.4)
press(UI.timerCloseHit, UI.timerCloseCircle, 0.9)

local TICK_N = 30
UI.timerTicks = {}
for i = 1, TICK_N do
	local x = 26 + (i - 1) * ((PANEL_W - 28 - 26) / (TICK_N - 1))
	UI.timerTicks[i] = box(UI.viewTimer, { x = x, y = 156, w = 4, h = 22, ax = 0.5, ay = 0.5, color = TIMER_COLOR, r = true, name = "Tick" .. i })
end

------------------------------------------------------------------------------------------
-- VIEW: STOPWATCH PANEL (560 x 276 max)
------------------------------------------------------------------------------------------
UI.viewSw = newView("stopwatch", PANEL_W, 276)
newIcon(UI.viewSw, "timer", 36, 36, 20, SW_COLOR, 3)
text(UI.viewSw, { text = "Stopwatch", size = 17, font = F_BOLD, color = SW_COLOR, x = 54, y = 36, ay = 0.5, w = 200, h = 24, name = "Label" })
UI.swBig = makeClock(UI.viewSw, {
	pattern = "00:00.00", size = 58, color = SW_COLOR, x = 24, y = 92, name = "Value",
	minorFrom = 6, minorSize = 36, minorColor = C.GreenDim,
})

UI.lapCircle = box(UI.viewSw, { x = 332 + 58, y = 82, w = 116, h = 64, ax = 0.5, ay = 0.5, color = C.Btn, r = true, name = "LapButton" })
UI.lapIconFlag = newIcon(UI.lapCircle, "flag", 26, 32, 20, C.White, 3)
UI.lapIconReset = newIcon(UI.lapCircle, "rotate-ccw", 26, 32, 20, C.White, 3)
UI.lapIconReset.root.Visible = false
UI.lapLabel = text(UI.lapCircle, {
	text = "Lap", size = 18, font = F_BOLD, color = C.White, x = 70, y = 32, ax = 0.5, ay = 0.5, w = 70, h = 26, align = "Center",
})
UI.lapHit = hit(UI.lapCircle, { full = true })
feedback(UI.lapHit, UI.lapCircle, 0, 0.2, 0.4)
press(UI.lapHit, UI.lapCircle, 0.93)

UI.swToggleCircle = box(UI.viewSw, { x = 502, y = 82, w = 68, h = 68, ax = 0.5, ay = 0.5, color = C.GreenTint, r = true, name = "ToggleCircle" })
UI.swPauseIcon = newIcon(UI.swToggleCircle, "pause", 34, 34, 28, SW_COLOR, 3)
UI.swPlayIcon = newIcon(UI.swToggleCircle, "play", 34, 34, 28, SW_COLOR, 3)
UI.swToggleHit = hit(UI.swToggleCircle, { full = true })
feedback(UI.swToggleHit, UI.swToggleCircle, 0, 0.2, 0.4)
press(UI.swToggleHit, UI.swToggleCircle, 0.9)

UI.swHint = text(UI.viewSw, {
	text = "Tap Lap to record a split", size = 14, font = F_MED, color = C.Tertiary, x = 26, y = 158, ay = 0.5, w = 300, h = 20, name = "Hint",
})

local LAP_BAR_X, LAP_BAR_MAX = 110, 300
UI.lapRows = {}
for i = 1, 3 do
	local y = 172 + (i - 1) * 34
	UI.lapRows[i] = {
		label = text(UI.viewSw, { text = "", size = 16, font = F_MED, color = C.Secondary, x = 26, y = y, ay = 0.5, w = 80, h = 24, name = "LapLabel" }),
		bar = box(UI.viewSw, { x = LAP_BAR_X, y = y, w = 30, h = 8, ay = 0.5, color = C.Green, r = true, name = "LapBar" }),
		time = text(UI.viewSw, { text = "", size = 17, font = F_BOLD, color = C.White, x = 534, y = y, ax = 1, ay = 0.5, w = 120, h = 24, align = "Right", name = "LapTime" }),
	}
	UI.lapRows[i].label.Visible = false
	UI.lapRows[i].bar.Visible = false
	UI.lapRows[i].time.Visible = false
end

------------------------------------------------------------------------------------------
-- MODE / SIZE LOGIC
------------------------------------------------------------------------------------------
local function swRowCount()
	local n = #sw.laps
	if n == 0 then
		return 0
	end
	return math.min(3, n + 1)
end

-- width, height, corner radius of the island for the current mode
local function targetSize()
	if mode == "player" then
		return UI.PLAYER_W, UI.PLAYER_H, 44
	elseif mode == "expanded" then
		return UI.EXP_W, pickerOpen and UI.EXP_H_PICK or UI.EXP_H, 52
	elseif mode == "timer" then
		return PANEL_W, 188, 48
	elseif mode == "stopwatch" then
		local rows = swRowCount()
		return PANEL_W, rows == 0 and 188 or (150 + rows * 34 + 22), 48
	end
	return rowWidth, PILL_H, PILL_H / 2
end

local function retarget()
	local w, h, r = targetSize()
	setTarget(UI.sprW, w)
	setTarget(UI.sprH, h)
	setTarget(UI.sprR, r)
end

local function showView(name, delay)
	local v = views[name]
	v.Visible = true
	v.GroupTransparency = 1
	v.Position = UDim2.new(0.5, 0, 0, 12)
	task.delay(delay or 0, function()
		if mode == name then
			tween(v, 0.3, { GroupTransparency = 0 }, Enum.EasingStyle.Quad)
			tween(v, 0.5, { Position = UDim2.new(0.5, 0, 0, 0) }, Enum.EasingStyle.Quint)
		end
	end)
end

local function hideView(name)
	local v = views[name]
	if not v then
		return
	end
	tween(v, 0.12, { GroupTransparency = 1 }, Enum.EasingStyle.Quad)
	task.delay(0.14, function()
		if mode ~= name then
			v.Visible = false
		end
	end)
end

local function pickerFade(open)
	if open then
		UI.picker.Visible = true
		tween(UI.picker, 0.25, { GroupTransparency = 0 }, Enum.EasingStyle.Quad)
	else
		tween(UI.picker, 0.12, { GroupTransparency = 1 }, Enum.EasingStyle.Quad)
		task.delay(0.14, function()
			if not pickerOpen then
				UI.picker.Visible = false
			end
		end)
	end
end

function setPicker(open)
	if pickerOpen == open then
		return
	end
	pickerOpen = open
	if open then
		pickerValue = pickerMinutes
		renderRuler()
	end
	if mode == "expanded" then
		retarget()
		pickerFade(open)
	end
end

function refreshStopwatchSize()
	if mode == "stopwatch" then
		retarget()
	end
end

local function shellAppear()
	UI.shell.BackgroundTransparency = 0
	UI.shellStroke.Transparency = 0
	UI.shell.Visible = true
	UI.shadow.Visible = true
	for _, l in ipairs(UI.shadowLayers) do
		l.frame.BackgroundTransparency = l.base
	end
end

function setMode(newMode)
	if newMode == mode then
		return
	end
	local old = mode
	mode = newMode
	modeToken = modeToken + 1
	local token = modeToken

	if old == "expanded" and newMode ~= "expanded" then
		pickerOpen = false
		task.delay(0.16, function()
			if mode ~= "expanded" then
				UI.picker.GroupTransparency = 1
				UI.picker.Visible = false
			end
		end)
	end

	if newMode == "collapsed" then
		hideView(old)
		retarget()
		task.delay(0.14, function()
			if token ~= modeToken then
				return
			end
			tween(UI.shell, 0.22, { BackgroundTransparency = 1 })
			tween(UI.shellStroke, 0.22, { Transparency = 1 })
			for _, l in ipairs(UI.shadowLayers) do
				tween(l.frame, 0.22, { BackgroundTransparency = 1 })
			end
			UI.row.Visible = true
			tween(UI.row, 0.25, { GroupTransparency = 0 }, Enum.EasingStyle.Quad)
		end)
		task.delay(0.5, function()
			if token == modeToken then
				UI.shell.Visible = false
				UI.shadow.Visible = false
			end
		end)
		return
	end

	if old == "collapsed" then
		tween(UI.row, 0.12, { GroupTransparency = 1 }, Enum.EasingStyle.Quad)
		task.delay(0.13, function()
			if mode ~= "collapsed" then
				UI.row.Visible = false
			end
		end)
		-- the island grows out of the pills
		snap(UI.sprW, rowWidth)
		snap(UI.sprH, PILL_H)
		snap(UI.sprR, PILL_H / 2)
		applyShell()
		shellAppear()
		retarget()
		showView(newMode, 0.12)
	else
		hideView(old)
		retarget()
		showView(newMode, 0.1)
	end
end

------------------------------------------------------------------------------------------
-- WIRING: pills, tiles, controls
------------------------------------------------------------------------------------------
UI.chevronHit.Activated:Connect(function()
	setMode("expanded")
end)
UI.songHit.Activated:Connect(function()
	setMode("player")
end)
UI.timerPillHit.Activated:Connect(function()
	setMode("timer")
end)
UI.swPillHit.Activated:Connect(function()
	setMode("stopwatch")
end)

local function startTimer(minutes)
	timer.active = true
	timer.running = true
	timer.total = minutes * 60
	timer.remaining = timer.total
	timer.endAt = os.clock() + timer.remaining
	setPicker(false)
end

local function stopTimer()
	timer.active = false
	timer.running = false
	if mode == "timer" then
		setMode("collapsed")
	end
end

local function startStopwatch()
	sw.active = true
	sw.running = true
	sw.base = 0
	sw.t0 = os.clock()
	sw.laps = {}
	sw.lapMark = 0
end

local function stopStopwatch()
	sw.active = false
	sw.running = false
	sw.laps = {}
	sw.base = 0
	if mode == "stopwatch" then
		setMode("collapsed")
	else
		refreshStopwatchSize()
	end
end

UI.timerTile.hit.Activated:Connect(function()
	if timer.active then
		setMode("timer")
	else
		setPicker(not pickerOpen)
	end
end)
UI.timerTile.xHit.Activated:Connect(stopTimer)
UI.startHit.Activated:Connect(function()
	startTimer(pickerMinutes)
end)

UI.swTile.hit.Activated:Connect(function()
	if sw.active then
		setMode("stopwatch")
	else
		startStopwatch()
	end
end)
UI.swTile.xHit.Activated:Connect(stopStopwatch)

UI.timerCloseHit.Activated:Connect(stopTimer)
UI.timerPlayHit.Activated:Connect(function()
	if not timer.active then
		return
	end
	if timer.running then
		timer.running = false
		timer.remaining = math.max(0, timer.endAt - os.clock())
	else
		timer.running = true
		timer.endAt = os.clock() + timer.remaining
	end
end)

UI.lapHit.Activated:Connect(function()
	if not sw.active then
		return
	end
	if sw.running then
		local e = swElapsed()
		table.insert(sw.laps, e - sw.lapMark)
		sw.lapMark = e
		refreshStopwatchSize()
	else
		stopStopwatch() -- "Reset" while paused
	end
end)
UI.swToggleHit.Activated:Connect(function()
	if not sw.active then
		return
	end
	if sw.running then
		sw.base = swElapsed()
		sw.running = false
	else
		sw.t0 = os.clock()
		sw.running = true
	end
end)

-- click outside = collapse
UserInputService.InputBegan:Connect(function(input, processed)
	if CONFIG.ToggleKey and not processed and input.KeyCode == CONFIG.ToggleKey then
		setMode(mode == "collapsed" and "expanded" or "collapsed")
		return
	end
	if mode == "collapsed" or not isPointer(input) then
		return
	end
	local p = pointerPos(input)
	local pos, size = UI.shell.AbsolutePosition, UI.shell.AbsoluteSize
	if p.X < pos.X or p.X > pos.X + size.X or p.Y < pos.Y or p.Y > pos.Y + size.Y then
		setMode("collapsed")
	end
end)

------------------------------------------------------------------------------------------
-- REFRESH
------------------------------------------------------------------------------------------
function refreshTrack()
	local pillTitle = fit(meta.title, 17, F_BOLD, 130)
	setText(UI.songPillTitle, pillTitle)
	for _, ui in ipairs(UI.players) do
		setText(ui.title, fit(meta.title, ui.title.TextSize, F_BOLD, ui.title.Size.X.Offset))
		setText(ui.artist, fit(meta.artist, ui.artist.TextSize, F_MED, ui.artist.Size.X.Offset))
	end
	for _, g in ipairs(artGrads) do
		applyArt(g)
	end
	layoutPills()
end

local function refreshStopwatchView()
	local e = swElapsed()
	UI.swBig.set(fmtStopwatch(e))

	UI.swPauseIcon.root.Visible = sw.running
	UI.swPlayIcon.root.Visible = not sw.running
	UI.lapIconFlag.root.Visible = sw.running
	UI.lapIconReset.root.Visible = not sw.running
	setText(UI.lapLabel, sw.running and "Lap" or "Reset")

	-- rows: newest first (current lap on top)
	local n = #sw.laps
	local rows = swRowCount()
	local durations = {}
	for i = 1, rows do
		local lapNo = n + 2 - i
		durations[i] = i == 1 and (e - sw.lapMark) or sw.laps[lapNo]
	end
	local maxD = 0.001
	for i = 1, rows do
		maxD = math.max(maxD, durations[i])
	end
	local best, worst = math.huge, 0
	for i = 1, n do
		best = math.min(best, sw.laps[i])
		worst = math.max(worst, sw.laps[i])
	end
	UI.swHint.Visible = rows == 0
	for i = 1, 3 do
		local r = UI.lapRows[i]
		local show = i <= rows
		r.label.Visible, r.bar.Visible, r.time.Visible = show, show, show
		if show then
			local lapNo = n + 2 - i
			setText(r.label, "Lap " .. lapNo)
			setText(r.time, fmtStopwatch(durations[i]))
			r.bar.Size = UDim2.fromOffset(math.clamp(LAP_BAR_MAX * durations[i] / maxD, 24, LAP_BAR_MAX), 8)
			local isCurrent = i == 1
			local col = C.Green
			local textCol = C.White
			if not isCurrent and n >= 2 then
				if sw.laps[lapNo] == best then
					textCol = C.Green
				elseif sw.laps[lapNo] == worst then
					textCol = C.Red
					col = C.Red
				end
			end
			r.bar.BackgroundColor3 = (isCurrent and sw.running) and C.GreenDim or col
			r.time.TextColor3 = textCol
		end
	end
end

local function refreshTimerView()
	local rem = timerRemaining()
	UI.timerBig.set(fmtMS(math.ceil(rem)))
	local col = timer.running and TIMER_COLOR or C.OrangePaused
	UI.timerBig.setColor(col)
	iconColor(UI.timerPauseIcon, col)
	iconColor(UI.timerPlayIcon, col)
	UI.timerPauseIcon.root.Visible = timer.running
	UI.timerPlayIcon.root.Visible = not timer.running
	local frac = timer.total > 0 and rem / timer.total or 0
	for i = 1, TICK_N do
		local lit = (i - 0.5) / TICK_N <= frac
		UI.timerTicks[i].BackgroundColor3 = lit and col or C.OrangeTick
	end
end

local function refreshTiles()
	-- timer tile
	if timer.active then
		UI.timerTile.clock.set(fmtMS(math.ceil(timerRemaining())))
		UI.timerTile.clock.setColor(timer.running and TIMER_COLOR or C.OrangePaused)
		UI.timerTile.clock.frame.Visible = true
		UI.timerTile.value.Visible = false
		UI.timerTile.xCircle.Visible, UI.timerTile.xHit.Visible = true, true
		UI.timerTile.badge.BackgroundColor3 = C.OrangeTint
		iconColor(UI.timerTile.icon, TIMER_COLOR)
	else
		setText(UI.timerTile.value, pickerOpen and "Cancel" or "Set")
		UI.timerTile.value.Visible = true
		UI.timerTile.clock.frame.Visible = false
		UI.timerTile.xCircle.Visible, UI.timerTile.xHit.Visible = false, false
		UI.timerTile.badge.BackgroundColor3 = pickerOpen and C.OrangeTint or C.CardHi
		iconColor(UI.timerTile.icon, pickerOpen and TIMER_COLOR or C.White)
	end
	-- stopwatch tile
	if sw.active then
		UI.swTile.clock.set(fmtStopwatch(swElapsed()))
		UI.swTile.clock.frame.Visible = true
		UI.swTile.value.Visible = false
		UI.swTile.xCircle.Visible, UI.swTile.xHit.Visible = true, true
		UI.swTile.badge.BackgroundColor3 = C.GreenTint
		iconColor(UI.swTile.icon, SW_COLOR)
	else
		setText(UI.swTile.value, "Start")
		UI.swTile.value.Visible = true
		UI.swTile.clock.frame.Visible = false
		UI.swTile.xCircle.Visible, UI.swTile.xHit.Visible = false, false
		UI.swTile.badge.BackgroundColor3 = C.CardHi
		iconColor(UI.swTile.icon, C.White)
	end
end

local function refreshPlayers(dt)
	local dur = duration()
	for _, ui in ipairs(UI.players) do
		local frac = dur > 0 and math.clamp(position / dur, 0, 1) or 0
		if ui.dragging then
			frac = ui.dragFrac
		end
		ui.fill.Size = UDim2.fromScale(frac, 1)
		if stepSpring(ui.thick, dt) or ui.track.Size.Y.Offset ~= ui.thick.x then
			ui.track.Size = UDim2.fromOffset(ui.track.Size.X.Offset, ui.thick.x)
		end
		local shown = ui.dragging and ui.dragFrac * dur or position
		setText(ui.left, fmtElapsed(shown))
		setText(ui.right, fmtRemaining(dur - shown))
		ui.pauseIcon.root.Visible = playing
		ui.playIcon.root.Visible = not playing
		local on = current ~= nil
		if ui.enabled ~= on then
			ui.enabled = on
			local col = on and C.White or C.Tertiary
			iconColor(ui.prevIcon, col, 0.2)
			iconColor(ui.nextIcon, col, 0.2)
			iconColor(ui.pauseIcon, col, 0.2)
			iconColor(ui.playIcon, col, 0.2)
		end
	end
end

local COVER_DARK = rgb(46, 46, 50)
local SUN_COVERED = rgb(255, 149, 0)

local function refreshSliders(dt)
	local b = UI.brightnessUI
	setTarget(b.spring, brightness)
	stepSpring(b.spring, dt)
	b.fill.Size = UDim2.fromOffset(b.w, b.spring.x * b.h)
	iconColor(b.icons.sun, b.spring.x * b.h > 40 and SUN_COVERED or C.Secondary, 0.15)

	local v = UI.volumeUI
	setTarget(v.spring, volume)
	stepSpring(v.spring, dt)
	v.fill.Size = UDim2.fromOffset(v.w, v.spring.x * v.h)
	local level = volume <= 0.001 and 0 or (volume < 0.5 and 1 or 2)
	local covered = v.spring.x * v.h > 40
	for i = 0, 2 do
		v.icons[i].root.Visible = i == level
		iconColor(v.icons[i], covered and COVER_DARK or C.Secondary, 0.15)
	end
end

------------------------------------------------------------------------------------------
-- MAIN LOOP
------------------------------------------------------------------------------------------
local timerSound = nil
if CONFIG.TimerSoundId then
	timerSound = make("Sound", { Name = "LunarionTimer", SoundId = CONFIG.TimerSoundId, Volume = 0.8 }, gui)
	timerSound:SetAttribute("LunarionIgnore", true)
end

RunService.RenderStepped:Connect(function(dt)
	local now = os.clock()

	-- now playing
	if current then
		if current.Parent then
			position = current.TimePosition
			playing = current.IsPlaying
		else
			setCurrent(nil)
		end
	end

	-- timer
	if timer.active and timer.running and now >= timer.endAt then
		timer.active = false
		timer.running = false
		timer.remaining = 0
		if mode == "timer" then
			setMode("collapsed")
		end
		if timerSound then
			timerSound:Play()
		end
		if CONFIG.OnTimerFinished then
			task.spawn(CONFIG.OnTimerFinished)
		end
	end

	-- pill clocks (always cheap)
	if timer.active then
		UI.timerPillClock.set(fmtMS(math.ceil(timerRemaining())))
		UI.timerPillClock.setColor(timer.running and TIMER_COLOR or C.OrangePaused)
	end
	if sw.active then
		UI.swPillClock.set(fmtMS(swElapsed()))
	end
	layoutPills()

	updateShell(dt)
	updateEqs(now, dt)

	if mode == "collapsed" then
		return
	end

	if mode == "player" or mode == "expanded" then
		refreshPlayers(dt)
	end
	if mode == "expanded" then
		refreshSliders(dt)
		refreshTiles()
	elseif mode == "timer" then
		refreshTimerView()
	elseif mode == "stopwatch" then
		refreshStopwatchView()
	end
end)

------------------------------------------------------------------------------------------
-- BOOT
------------------------------------------------------------------------------------------
setBrightness(brightness)
renderRuler()
task.spawn(refreshTrack)
snap(UI.brightnessUI.spring, brightness)
snap(UI.volumeUI.spring, volume)
refreshPlayers(0)
layoutPills()
snap(UI.sprW, rowWidth)
snap(UI.sprH, PILL_H)
snap(UI.sprR, PILL_H / 2)
pillsReady = true

-- the island drops in from above the screen
UI.row.Position = UDim2.new(0.5, 0, 0, -PILL_H - 20)
tween(UI.row, 0.9, { Position = UDim2.new(0.5, 0, 0, TOP) }, Enum.EasingStyle.Back)

-- song detection
for _, rootInst in ipairs({ workspace, SoundService }) do
	for _, d in ipairs(rootInst:GetDescendants()) do
		hookSound(d)
	end
	rootInst.DescendantAdded:Connect(hookSound)
end
scanForSong()
task.spawn(function()
	while gui.Parent do
		task.wait(CONFIG.RescanSeconds)
		if not current then
			scanForSong()
		end
	end
end)
