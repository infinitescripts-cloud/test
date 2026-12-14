--!nonstrict
--[[
	NIMBUS DOCK  -  a tabbed "dynamic island" HUD for Roblox
	music  |  mixer (brightness / warmth / volume / FOV)  |  timer  |  stopwatch  |  info

	RUN IT
	  * Executor : paste / execute this file as is.
	  * Studio   : LocalScript in StarterPlayer > StarterPlayerScripts.
	  Everything is drawn from code. No asset ids, no HTTP, no modules required.
	  Re-running the script cleanly replaces the previous copy.

	LAYOUT
	  collapsed : [ music ] [ timer ] [ stopwatch ] [ notice ] [ clock ]      (tap any chip)
	  open      : page on top, tab bar at the bottom  ->  Music | Mixer | Timer | Stopwatch | Info
	  tap outside, the arrow button, or ToggleKey (RightAlt) to collapse / expand.

	CALM SLIDERS  (the whole point of this rewrite)
	  * Dragging is RELATIVE: the value never jumps to where you pressed.
	  * A small dead-zone means a plain click changes nothing.
	  * SliderSensitivity < 1 -> you need to move further for the same change.
	  * Hold SHIFT for fine control.   Mouse wheel over a slider = small steps.
	  * Values glide with smoothing instead of snapping, and are rounded to SliderStep.
	  * Tap the icon at the left of a Mixer row to reset that row.
	  * The seek bar only seeks when you let go, so audio never stutters while scrubbing.

	API  (after running)
	  getgenv().Nimbus  (or _G.Nimbus) -> Open(tab) Close() Toggle() SetTheme(name)
	                                      StartTimer(seconds) Notify(text) Destroy()
]]

if not game:IsLoaded() then
	game.Loaded:Wait()
end

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local UserInputService = game:GetService("UserInputService")
local Lighting = game:GetService("Lighting")
local SoundService = game:GetService("SoundService")
local MarketplaceService = game:GetService("MarketplaceService")

local player = Players.LocalPlayer

-- shared environment (getgenv in executors, _G otherwise) so a re-run can clean up the old copy
local genv = _G
do
	local ok, g = pcall(function()
		return getgenv()
	end)
	if ok and type(g) == "table" then
		genv = g
	end
end
if genv.__NimbusCleanup then
	pcall(genv.__NimbusCleanup)
	genv.__NimbusCleanup = nil
end

------------------------------------------------------------------------------------------
-- CONFIG
------------------------------------------------------------------------------------------
local CONFIG = {
	Theme = "Aurora", -- Aurora | Ocean | Sunset | Violet | Mono
	Scale = 1, -- extra multiplier
	AutoScale = true, -- scale with screen height (1080 = 1.0)
	TopOffset = 12, -- gap from the top of the screen (1080p pixels)
	CenterOffsetX = 0, -- push left / right (1080p pixels)
	ToggleKey = Enum.KeyCode.RightAlt, -- nil to disable
	Clock24h = false, -- can also be switched on the Info page
	ShowClock = true, -- clock chip in the collapsed island

	-- sliders: this block is what makes them calm ------------------------------------------
	SliderSensitivity = 0.65, -- mouse: 1 = move the full bar width for 0-100%, lower = calmer
	TouchSensitivity = 0.9, -- touch drags feel better closer to 1
	FineMultiplier = 0.25, -- extra slow-down while SHIFT is held
	SliderDeadzone = 5, -- pixels you must move before a press becomes a drag
	SliderStep = 0.01, -- values snap to 1%
	SliderSmoothing = 14, -- higher = snappier glide, lower = softer
	WheelStep = 0.02, -- mouse wheel step over a slider
	TapToSet = false, -- true: a plain click jumps the slider to that spot
	TapToSeek = false, -- true: a plain click on the seek bar jumps there

	-- music ------------------------------------------------------------------------------
	MinSongSeconds = 20, -- shorter sounds (sfx) are ignored
	RescanSeconds = 2,
	ExtraSoundRoots = {}, -- extra instances to scan, e.g. { game.ReplicatedStorage }

	-- mixer ------------------------------------------------------------------------------
	ControlBrightness = true,
	ControlWarmth = true,
	ControlFov = true,
	FovMin = 40,
	FovMax = 120,
	HoldOverrides = true, -- keep your brightness / FOV if the game tries to change them

	-- timer ------------------------------------------------------------------------------
	TimerDefaultMinutes = 25,
	TimerMaxMinutes = 180,
	TimerPresets = { 5, 15, 25 }, -- exactly three minute values
	TimerSoundId = nil, -- e.g. "rbxassetid://..." played when the timer ends
	OnTimerFinished = nil, -- function() end
}

------------------------------------------------------------------------------------------
-- THEME
------------------------------------------------------------------------------------------
local function rgb(r, g, b)
	return Color3.fromRGB(r, g, b)
end

local THEMES = {
	Aurora = { rgb(94, 234, 212), rgb(99, 102, 241) },
	Ocean = { rgb(56, 189, 248), rgb(59, 110, 246) },
	Sunset = { rgb(251, 146, 60), rgb(236, 72, 153) },
	Violet = { rgb(192, 132, 252), rgb(236, 72, 153) },
	Mono = { rgb(245, 245, 247), rgb(140, 140, 150) },
}
local THEME_ORDER = { "Aurora", "Ocean", "Sunset", "Violet", "Mono" }

local C = {
	white = rgb(255, 255, 255),
	island = rgb(10, 10, 12),
	chip = rgb(34, 34, 38),
	chipHi = rgb(50, 50, 56),
	track = rgb(52, 52, 58),
	sec = rgb(152, 152, 160),
	ter = rgb(98, 98, 106),
	ink = rgb(12, 12, 14),
	orange = rgb(255, 159, 10),
	orangeDim = rgb(190, 118, 10),
	orangeTint = rgb(56, 38, 10),
	green = rgb(48, 209, 88),
	greenDim = rgb(28, 120, 52),
	greenTint = rgb(14, 50, 26),
	red = rgb(255, 69, 58),
}

local FONT = {
	reg = Enum.Font.GothamMedium,
	semi = Enum.Font.GothamSemibold,
	bold = Enum.Font.GothamBold,
	mono = Enum.Font.RobotoMono,
}

local K = { OPEN_W = 500, PILL_H = 40, TAB_H = 62, PAD_TOP = 18, PAD_X = 20, PW = 460 }
local PAGE_H = { music = 168, mix = 176, timer = 150, sw = 206, info = 168 }
local TABS = {
	{ "music", "Music", "music" },
	{ "mix", "Mixer", "sliders" },
	{ "timer", "Timer", "hourglass" },
	{ "sw", "Stopwatch", "stopwatch" },
	{ "info", "Info", "activity" },
}

-- everything that needs a namespace lives in these tables (keeps the local count tiny)
local UI = { sliders = {}, eqs = {}, arts = {}, pages = {}, tabs = {}, chips = {}, open = false, tab = "music" }
local TH = { name = CONFIG.Theme, a = THEMES.Aurora[1], b = THEMES.Aurora[2], hooks = {} }
local alive = true
local conns = {}
local fades = {}

local function bind(signal, fn)
	local c = signal:Connect(fn)
	conns[#conns + 1] = c
	return c
end

local function onTheme(fn)
	TH.hooks[#TH.hooks + 1] = fn
	fn(TH.a, TH.b)
end

local function setTheme(name)
	local t = THEMES[name]
	if not t then
		return
	end
	TH.name, TH.a, TH.b = name, t[1], t[2]
	for _, fn in ipairs(TH.hooks) do
		fn(TH.a, TH.b)
	end
end
do
	local t = THEMES[CONFIG.Theme] or THEMES.Aurora
	TH.a, TH.b = t[1], t[2]
	if not THEMES[CONFIG.Theme] then
		TH.name = "Aurora"
	end
end

------------------------------------------------------------------------------------------
-- SMALL HELPERS
------------------------------------------------------------------------------------------
local function new(className, props, parent)
	local o = Instance.new(className)
	for k, v in pairs(props) do
		o[k] = v
	end
	if parent then
		o.Parent = parent
	end
	return o
end

local function corner(o, r)
	return new("UICorner", { CornerRadius = r and UDim.new(0, r) or UDim.new(0.5, 0) }, o)
end

-- frame(parent, {x,y,w,h, ax,ay, color, alpha, r (number | true = pill), clip, z, class, name})
local function frame(parent, o)
	local f = new(o.class or "Frame", {
		Name = o.name or "Box",
		AnchorPoint = Vector2.new(o.ax or 0, o.ay or 0),
		Position = UDim2.fromOffset(o.x or 0, o.y or 0),
		Size = UDim2.fromOffset(o.w or 0, o.h or 0),
		BackgroundColor3 = o.color or C.white,
		BackgroundTransparency = o.alpha or (o.color and 0 or 1),
		BorderSizePixel = 0,
		ZIndex = o.z or 1,
	})
	if o.clip and o.class ~= "CanvasGroup" then
		f.ClipsDescendants = true
	end
	if o.r == true then
		corner(f)
	elseif o.r then
		corner(f, o.r)
	end
	f.Parent = parent
	return f
end

-- label(parent, {text,size,font,color,x,y,w,h,ax,ay,align,trunc,z,name})
local function label(parent, o)
	local size = o.size or 14
	return new("TextLabel", {
		Name = o.name or "Text",
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(o.ax or 0, o.ay or 0),
		Position = UDim2.fromOffset(o.x or 0, o.y or 0),
		Size = UDim2.fromOffset(o.w or 200, o.h or (size + 6)),
		Font = o.font or FONT.reg,
		Text = o.text or "",
		TextSize = size,
		TextColor3 = o.color or C.white,
		TextXAlignment = Enum.TextXAlignment[o.align or "Left"],
		TextYAlignment = Enum.TextYAlignment.Center,
		TextTruncate = o.trunc and Enum.TextTruncate.AtEnd or Enum.TextTruncate.None,
		ZIndex = o.z or 1,
	}, parent)
end

local function hairline(parent, transparency)
	return new("UIStroke", {
		Thickness = 1,
		Color = C.white,
		Transparency = transparency or 0.92,
		ApplyStrokeMode = Enum.ApplyStrokeMode.Border,
	}, parent)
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

local function setText(l, s)
	if l.Text ~= s then
		l.Text = s
	end
end

local function isPointer(i)
	return i.UserInputType == Enum.UserInputType.MouseButton1 or i.UserInputType == Enum.UserInputType.Touch
end

local function newSpring(x, k, d)
	return { x = x, v = 0, t = x, k = k or 280, d = d or 25 }
end

local function stepSpring(s, dt)
	dt = math.min(dt, 1 / 20)
	local n = 3
	local h = dt / n
	for _ = 1, n do
		local a = s.k * (s.t - s.x) - s.d * s.v
		s.v = s.v + a * h
		s.x = s.x + s.v * h
	end
	if math.abs(s.t - s.x) < 0.02 and math.abs(s.v) < 0.05 then
		s.x, s.v = s.t, 0
		return false
	end
	return true
end

local function fmtClock(sec) -- m:ss
	sec = math.max(0, math.floor(sec))
	return string.format("%d:%02d", math.floor(sec / 60), sec % 60)
end

local function fmtMS(sec) -- mm:ss  or  h:mm:ss
	sec = math.max(0, math.floor(sec))
	if sec >= 3600 then
		return string.format("%d:%02d:%02d", math.floor(sec / 3600), math.floor(sec / 60) % 60, sec % 60)
	end
	return string.format("%02d:%02d", math.floor(sec / 60), sec % 60)
end

local function fmtSW(sec, tenths) -- mm:ss.cc
	sec = math.max(0, sec)
	local whole = math.floor(sec)
	local frac = sec - whole
	local m = math.floor(whole / 60)
	local s = whole % 60
	if tenths then
		return string.format("%02d:%02d.%d", m, s, math.floor(frac * 10))
	end
	return string.format("%02d:%02d.%02d", m, s, math.floor(frac * 100))
end

------------------------------------------------------------------------------------------
-- ICONS  (Lucide-style shapes on a 24x24 grid, drawn out of rounded Frames - no assets)
------------------------------------------------------------------------------------------
local ICON = (function()
	local function arc(cx, cy, r, a0, a1, n)
		local t = {}
		for i = 0, n do
			local a = math.rad(a0 + (a1 - a0) * i / n)
			t[#t + 1] = cx + r * math.cos(a)
			t[#t + 1] = cy + r * math.sin(a)
		end
		return t
	end
	local function quad(x0, y0, x1, y1, x2, y2, n)
		local t = {}
		for i = 0, n do
			local u = i / n
			local a, b, c = (1 - u) * (1 - u), 2 * (1 - u) * u, u * u
			t[#t + 1] = a * x0 + b * x1 + c * x2
			t[#t + 1] = a * y0 + b * y1 + c * y2
		end
		return t
	end
	local function join(...)
		local out = {}
		for _, t in ipairs({ ... }) do
			for _, v in ipairs(t) do
				out[#out + 1] = v
			end
		end
		return out
	end
	local function head(tx, ty, dx, dy, len)
		local function rot(x, y, a)
			local c, s = math.cos(a), math.sin(a)
			return x * c - y * s, x * s + y * c
		end
		local x1, y1 = rot(-dx, -dy, 0.7)
		local x2, y2 = rot(-dx, -dy, -0.7)
		return { tx + x1 * len, ty + y1 * len, tx, ty, tx + x2 * len, ty + y2 * len }
	end

	local speaker = { "f", { 2, 9, 6, 9, 11, 5, 11, 19, 6, 15, 2, 15 } }
	local resetEnd = { 12 + 8 * math.cos(math.rad(-80)), 12 + 8 * math.sin(math.rad(-80)) }

	return {
		play = { { "f", { 7, 5, 19, 12, 7, 19 } } },
		pause = { { "r", { 6, 5, 4, 14, 1.5 } }, { "r", { 14, 5, 4, 14, 1.5 } } },
		prev = { { "f", { 19, 5, 9, 12, 19, 19 } }, { "l", { 5, 5, 5, 19 } } },
		next = { { "f", { 5, 5, 15, 12, 5, 19 } }, { "l", { 19, 5, 19, 19 } } },
		shuffle = {
			{ "l", { 16, 3, 21, 3, 21, 8 } },
			{ "l", { 4, 20, 21, 3 } },
			{ "l", { 21, 16, 21, 21, 16, 21 } },
			{ "l", { 15, 15, 21, 21 } },
			{ "l", { 4, 4, 9, 9 } },
		},
		loop = {
			{ "l", { 3, 12, 3, 10, 7, 6, 21, 6 } },
			{ "l", { 17, 2, 21, 6, 17, 10 } },
			{ "l", { 21, 12, 21, 14, 17, 18, 3, 18 } },
			{ "l", { 7, 14, 3, 18, 7, 22 } },
		},
		chevup = { { "l", { 6, 15, 12, 9, 18, 15 } } },
		plus = { { "l", { 12, 5, 12, 19 } }, { "l", { 5, 12, 19, 12 } } },
		minus = { { "l", { 5, 12, 19, 12 } } },
		sun = {
			{ "c", { 12, 12, 4 } },
			{ "l", { 12, 2, 12, 4 } },
			{ "l", { 12, 20, 12, 22 } },
			{ "l", { 4.93, 4.93, 6.34, 6.34 } },
			{ "l", { 17.66, 17.66, 19.07, 19.07 } },
			{ "l", { 2, 12, 4, 12 } },
			{ "l", { 20, 12, 22, 12 } },
			{ "l", { 6.34, 17.66, 4.93, 19.07 } },
			{ "l", { 19.07, 4.93, 17.66, 6.34 } },
		},
		moon = { { "l", join(arc(12, 12, 9, 0, 270, 18), arc(16.5, 7.5, 6.36, -135, -315, 12)) } },
		eye = {
			{ "l", join(quad(2, 12, 12, -2, 22, 12, 10), quad(22, 12, 12, 26, 2, 12, 10)) },
			{ "c", { 12, 12, 3 } },
		},
		vol0 = { speaker, { "l", { 16, 9, 22, 15 } }, { "l", { 22, 9, 16, 15 } } },
		vol1 = { speaker, { "l", arc(11, 12, 5.5, -50, 50, 6) } },
		vol2 = { speaker, { "l", arc(11, 12, 5.5, -50, 50, 6) }, { "l", arc(11, 12, 9.5, -50, 50, 8) } },
		music = { { "l", { 9, 18, 9, 5, 21, 3, 21, 16 } }, { "c", { 6, 18, 3 } }, { "c", { 18, 16, 3 } } },
		sliders = {
			{ "l", { 21, 4, 14, 4 } },
			{ "l", { 10, 4, 3, 4 } },
			{ "l", { 21, 12, 12, 12 } },
			{ "l", { 8, 12, 3, 12 } },
			{ "l", { 21, 20, 16, 20 } },
			{ "l", { 12, 20, 3, 20 } },
			{ "l", { 14, 2, 14, 6 } },
			{ "l", { 8, 10, 8, 14 } },
			{ "l", { 16, 18, 16, 22 } },
		},
		hourglass = {
			{ "l", { 5, 22, 19, 22 } },
			{ "l", { 5, 2, 19, 2 } },
			{ "l", { 17, 22, 17, 18, 12, 12, 7, 18, 7, 22 } },
			{ "l", { 7, 2, 7, 6, 12, 12, 17, 6, 17, 2 } },
		},
		stopwatch = {
			{ "c", { 12, 14, 8 } },
			{ "l", { 12, 14, 15, 11 } },
			{ "l", { 10, 2, 14, 2 } },
			{ "l", { 12, 2, 12, 6 } },
		},
		activity = { { "l", { 22, 12, 18, 12, 15, 21, 9, 3, 6, 12, 2, 12 } } },
		flag = { { "l", { 4, 22, 4, 3 } }, { "l", { 4, 4, 19, 4, 15, 9, 19, 14, 4, 14 } } },
		reset = {
			{ "l", arc(12, 12, 8, 200, -80, 16) },
			{ "l", head(resetEnd[1], resetEnd[2], -0.985, -0.174, 4.5) },
		},
	}
end)()

-- newIcon(parent, name, sizePx, color, centerX, centerY) -> { root, set(color) }
local function newIcon(parent, name, size, color, cx, cy)
	local shapes = ICON[name]
	local k = size / 24
	local th = math.max(1.6, 2 * k)
	local root = new("Frame", {
		Name = "Icon_" .. name,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.fromOffset(cx or 0, cy or 0),
		Size = UDim2.fromOffset(size, size),
		ZIndex = 6,
	})
	local parts = {}

	local function seg(x1, y1, x2, y2)
		local dx, dy = (x2 - x1) * k, (y2 - y1) * k
		local len = math.sqrt(dx * dx + dy * dy)
		if len < 0.01 then
			return
		end
		local f = new("Frame", {
			BorderSizePixel = 0,
			BackgroundColor3 = color,
			AnchorPoint = Vector2.new(0.5, 0.5),
			Position = UDim2.fromOffset((x1 + x2) / 2 * k, (y1 + y2) / 2 * k),
			Size = UDim2.fromOffset(len + th, th),
			Rotation = math.deg(math.atan2(dy, dx)),
			ZIndex = 6,
		})
		corner(f)
		f.Parent = root
		parts[#parts + 1] = { f, "BackgroundColor3" }
	end

	local function polyline(p, closed)
		local n = #p / 2
		for i = 1, n - 1 do
			seg(p[i * 2 - 1], p[i * 2], p[i * 2 + 1], p[i * 2 + 2])
		end
		if closed and n > 2 then
			seg(p[n * 2 - 1], p[n * 2], p[1], p[2])
		end
	end

	local function fillPoly(p)
		local n = #p / 2
		local ymin, ymax = math.huge, -math.huge
		for i = 1, n do
			ymin = math.min(ymin, p[i * 2] * k)
			ymax = math.max(ymax, p[i * 2] * k)
		end
		local y = math.floor(ymin)
		while y <= math.ceil(ymax) do
			local sy = y + 0.5
			local xs = {}
			for i = 1, n do
				local j = i % n + 1
				local x1, y1, x2, y2 = p[i * 2 - 1] * k, p[i * 2] * k, p[j * 2 - 1] * k, p[j * 2] * k
				if (y1 <= sy and y2 > sy) or (y2 <= sy and y1 > sy) then
					xs[#xs + 1] = x1 + (sy - y1) * (x2 - x1) / (y2 - y1)
				end
			end
			table.sort(xs)
			for a = 1, #xs - 1, 2 do
				local w = xs[a + 1] - xs[a]
				if w > 0.05 then
					local f = new("Frame", {
						BorderSizePixel = 0,
						BackgroundColor3 = color,
						Position = UDim2.fromOffset(xs[a], y - 0.1),
						Size = UDim2.fromOffset(w, 1.25),
						ZIndex = 6,
					})
					f.Parent = root
					parts[#parts + 1] = { f, "BackgroundColor3" }
				end
			end
			y = y + 1
		end
	end

	for _, sh in ipairs(shapes) do
		local kind, d = sh[1], sh[2]
		if kind == "l" then
			polyline(d, false)
		elseif kind == "f" then
			fillPoly(d)
			polyline(d, true)
		elseif kind == "r" then
			local f = new("Frame", {
				BorderSizePixel = 0,
				BackgroundColor3 = color,
				Position = UDim2.fromOffset(d[1] * k, d[2] * k),
				Size = UDim2.fromOffset(d[3] * k, d[4] * k),
				ZIndex = 6,
			})
			corner(f, d[5] * k)
			f.Parent = root
			parts[#parts + 1] = { f, "BackgroundColor3" }
		elseif kind == "c" then
			local f = new("Frame", {
				BorderSizePixel = 0,
				BackgroundTransparency = 1,
				AnchorPoint = Vector2.new(0.5, 0.5),
				Position = UDim2.fromOffset(d[1] * k, d[2] * k),
				Size = UDim2.fromOffset(d[3] * 2 * k, d[3] * 2 * k),
				ZIndex = 6,
			})
			corner(f)
			local st = new("UIStroke", { Thickness = th, Color = color, ApplyStrokeMode = Enum.ApplyStrokeMode.Border }, f)
			f.Parent = root
			parts[#parts + 1] = { st, "Color" }
		end
	end

	local cur = color
	local icon = { root = root }
	function icon.set(c)
		if c == cur then
			return
		end
		cur = c
		for _, p in ipairs(parts) do
			p[1][p[2]] = c
		end
	end
	root.Parent = parent
	return icon
end

-- several icons stacked in one spot, only one visible (play/pause, volume levels ...)
local function iconSet(parent, names, size, color, cx, cy)
	local set = { icons = {}, cur = nil }
	for _, n in ipairs(names) do
		local ic = newIcon(parent, n, size, color, cx, cy)
		ic.root.Visible = false
		set.icons[n] = ic
	end
	function set.show(n)
		if set.cur == n then
			return
		end
		if set.cur then
			set.icons[set.cur].root.Visible = false
		end
		set.cur = n
		set.icons[n].root.Visible = true
	end
	function set.set(c)
		for _, ic in pairs(set.icons) do
			ic.set(c)
		end
	end
	set.show(names[1])
	return set
end

------------------------------------------------------------------------------------------
-- STATE  (music / timer / stopwatch / display)
------------------------------------------------------------------------------------------
local M = {
	current = nil,
	playing = false,
	pos = 0,
	dur = 0,
	title = "Nothing playing",
	artist = "Play something in-game",
	hue = 0.6,
	shuffle = false,
	volMax = 1,
	mutePrev = 0.6,
	speeds = { 0.75, 1, 1.25, 1.5, 2 },
	cache = {},
}

function M.hash(str)
	local h = 0
	for i = 1, #str do
		h = (h * 31 + string.byte(str, i)) % 360
	end
	return h / 360
end

function M.meta(sound)
	local title = sound:GetAttribute("Title")
	local artist = sound:GetAttribute("Artist")
	local t, a = tostring(title or sound.Name), tostring(artist or "Unknown artist")
	local id = tonumber(string.match(sound.SoundId, "%d+"))
	if id and not (title and artist) then
		local c = M.cache[id]
		if c == nil then
			M.cache[id] = false -- in flight / failed: never ask twice
			task.spawn(function()
				local ok, info = pcall(function()
					return MarketplaceService:GetProductInfo(id)
				end)
				if ok and type(info) == "table" then
					local creator = type(info.Creator) == "table" and info.Creator.Name or nil
					M.cache[id] = { name = info.Name, creator = creator }
				end
				if alive and M.current == sound then
					M.applyMeta()
				end
			end)
		elseif c then
			if not title and c.name then
				t = tostring(c.name)
			end
			if not artist and c.creator then
				a = tostring(c.creator)
			end
		end
	end
	return t, a
end

function M.applyMeta()
	local s = M.current
	if not s then
		M.title, M.artist, M.hue = "Nothing playing", "Play something in-game", 0.6
	else
		M.title, M.artist = M.meta(s)
		M.hue = M.hash(M.title .. M.artist)
	end
	UI.dirtyTrack = true
end

function M.setCurrent(s)
	M.current = s
	if s then
		M.volMax = math.max(1, s.Volume)
		M.pos, M.playing, M.dur = s.TimePosition, s.IsPlaying, s.TimeLength
	else
		M.pos, M.playing, M.dur = 0, false, 0
	end
	M.applyMeta()
end

function M.isSong(s)
	if not s:IsA("Sound") or not s.IsPlaying then
		return false
	end
	if s:GetAttribute("NimbusIgnore") then
		return false
	end
	if s.TimeLength < CONFIG.MinSongSeconds then
		return false
	end
	if s:FindFirstAncestorWhichIsA("BasePart") or s:FindFirstAncestorWhichIsA("Attachment") then
		return false
	end
	return true
end

function M.hook(s)
	if not s:IsA("Sound") then
		return
	end
	local function onStart()
		if alive and s ~= M.current and M.isSong(s) then
			M.setCurrent(s)
		end
	end
	s.Played:Connect(onStart)
	s.Resumed:Connect(onStart)
	s:GetPropertyChangedSignal("Playing"):Connect(onStart)
end

function M.roots()
	local list = { workspace, SoundService }
	for _, r in ipairs(CONFIG.ExtraSoundRoots) do
		list[#list + 1] = r
	end
	return list
end

function M.scan()
	if M.current and M.current.Parent and M.current.IsPlaying then
		return
	end
	for _, root in ipairs(M.roots()) do
		for _, d in ipairs(root:GetDescendants()) do
			if d ~= M.current and M.isSong(d) then
				M.setCurrent(d)
				return
			end
		end
	end
end

function M.siblings()
	local list = {}
	local cur = M.current
	if cur and cur.Parent then
		for _, c in ipairs(cur.Parent:GetChildren()) do
			if c:IsA("Sound") and not c:GetAttribute("NimbusIgnore") then
				list[#list + 1] = c
			end
		end
	end
	return list
end

function M.step(dir)
	local cur = M.current
	if not cur then
		return
	end
	local list = M.siblings()
	local idx = table.find(list, cur)
	if #list <= 1 or not idx then
		cur.TimePosition = 0
		return
	end
	local target
	if M.shuffle then
		repeat
			target = list[math.random(#list)]
		until target ~= cur
	else
		target = list[((idx - 1 + dir) % #list) + 1]
	end
	cur:Stop()
	cur.TimePosition = 0
	target.TimePosition = 0
	target:Play()
	M.setCurrent(target)
end

function M.toggle()
	local cur = M.current
	if not cur then
		return
	end
	if cur.IsPlaying then
		cur:Pause()
	elseif cur.IsPaused then
		cur:Resume()
	else
		cur:Play()
	end
end

function M.prev()
	if not M.current then
		return
	end
	if M.pos > 3 then
		M.current.TimePosition = 0
	else
		M.step(-1)
	end
end

function M.seek(frac)
	if M.current and M.dur > 0 then
		M.current.TimePosition = math.clamp(frac, 0, 1) * M.dur
	end
end

function M.volume()
	if not M.current then
		return 0
	end
	return math.clamp(M.current.Volume / M.volMax, 0, 1)
end

function M.setVolume(frac)
	if M.current then
		M.current.Volume = math.clamp(frac, 0, 1) * M.volMax
	end
end

function M.toggleMute()
	if not M.current then
		return
	end
	local v = M.volume()
	if v > 0.001 then
		M.mutePrev = v
		M.setVolume(0)
	else
		M.setVolume(M.mutePrev > 0.01 and M.mutePrev or 0.5)
	end
	if UI.vol then
		UI.vol.set(M.volume())
	end
end

function M.cycleSpeed()
	local cur = M.current
	if not cur then
		return
	end
	local best, bi = math.huge, 2
	for i, sp in ipairs(M.speeds) do
		local d = math.abs(sp - cur.PlaybackSpeed)
		if d < best then
			best, bi = d, i
		end
	end
	cur.PlaybackSpeed = M.speeds[bi % #M.speeds + 1]
end

-- notices (timer finished etc.) -----------------------------------------------------------
local N = { text = "", color = C.orange, tab = "timer", untilT = 0 }

function UI.pulse(color)
	task.spawn(function()
		local st = UI.stroke
		if not st then
			return
		end
		st.Color = color
		for _ = 1, 3 do
			if not alive then
				return
			end
			tween(st, 0.25, { Transparency = 0.1 })
			task.wait(0.3)
			tween(st, 0.45, { Transparency = 0.92 })
			task.wait(0.5)
		end
		st.Color = C.white
	end)
end

local function notify(text, color, tab)
	N.text, N.color, N.tab, N.untilT = text, color or C.orange, tab or "timer", os.clock() + 8
	UI.pulse(N.color)
end

-- timer -----------------------------------------------------------------------------------
local T = {
	set = CONFIG.TimerDefaultMinutes * 60,
	active = false,
	running = false,
	total = 0,
	remaining = 0,
	endAt = 0,
}

function T.left()
	if T.active then
		return T.running and math.max(0, T.endAt - os.clock()) or T.remaining
	end
	return T.set
end

function T.toggle()
	local now = os.clock()
	if not T.active then
		T.active, T.running, T.total = true, true, T.set
		T.remaining, T.endAt = T.set, now + T.set
	elseif T.running then
		T.remaining = math.max(0, T.endAt - now)
		T.running = false
	else
		T.running = true
		T.endAt = now + T.remaining
	end
end

function T.reset()
	T.active, T.running = false, false
end

function T.adjust(sec)
	local maxS = CONFIG.TimerMaxMinutes * 60
	if T.active then
		local left = T.left()
		local nl = math.clamp(left + sec, 1, maxS)
		T.total = math.max(T.total + (nl - left), nl)
		if T.running then
			T.endAt = os.clock() + nl
		else
			T.remaining = nl
		end
	else
		T.set = math.clamp(T.set + sec, 60, maxS)
	end
end

function T.preset(minutes)
	if T.active then
		return
	end
	T.set = math.clamp(minutes * 60, 60, CONFIG.TimerMaxMinutes * 60)
end

function T.finish()
	T.active, T.running, T.remaining = false, false, 0
	notify("Time's up", C.orange, "timer")
	if UI.timerSound then
		UI.timerSound:Play()
	end
	if CONFIG.OnTimerFinished then
		task.spawn(CONFIG.OnTimerFinished)
	end
end

-- stopwatch -------------------------------------------------------------------------------
local SW = { active = false, running = false, base = 0, startAt = 0, laps = {} }

function SW.elapsed()
	return SW.base + (SW.running and (os.clock() - SW.startAt) or 0)
end

function SW.toggle()
	if SW.running then
		SW.base = SW.elapsed()
		SW.running = false
	else
		SW.active, SW.running, SW.startAt = true, true, os.clock()
	end
end

function SW.lap()
	if not SW.active then
		return
	end
	local e = SW.elapsed()
	if e - (SW.laps[#SW.laps] or 0) < 0.05 then
		return
	end
	SW.laps[#SW.laps + 1] = e
end

function SW.reset()
	SW.active, SW.running, SW.base, SW.laps = false, false, 0, {}
end

-- display controls (brightness / warmth / FOV) ----------------------------------------------
local D = { bTouched = false, bBase = 1, bVal = 0.5, wVal = 0, fTouched = false, fBase = 70, fVal = 70 }

function D.camera()
	return workspace.CurrentCamera
end

function D.setBrightness(v)
	if not CONFIG.ControlBrightness then
		return
	end
	if not D.bTouched then
		D.bTouched = true
		D.bBase = Lighting.Brightness
		if D.bBase < 0.25 then
			D.bBase = 1
		end
	end
	D.bVal = v
	Lighting.Brightness = D.bBase * 2 * v
end

function D.resetBrightness()
	if D.bTouched then
		Lighting.Brightness = D.bBase
	end
	D.bTouched, D.bVal = false, 0.5
	if UI.sBright then
		UI.sBright.set(0.5)
	end
end

function D.setWarmth(v)
	if not CONFIG.ControlWarmth then
		return
	end
	D.wVal = v
	if not D.cc then
		if v <= 0.001 then
			return
		end
		D.cc = new("ColorCorrectionEffect", { Name = "NimbusWarmth" }, Lighting)
	end
	D.cc.TintColor = C.white:Lerp(rgb(255, 168, 92), v * 0.75)
	D.cc.Enabled = v > 0.001
end

function D.resetWarmth()
	D.setWarmth(0)
	if UI.sWarm then
		UI.sWarm.set(0)
	end
end

function D.fovToFrac(fov)
	return math.clamp((fov - CONFIG.FovMin) / (CONFIG.FovMax - CONFIG.FovMin), 0, 1)
end

function D.setFov(v)
	if not CONFIG.ControlFov then
		return
	end
	local cam = D.camera()
	if not cam then
		return
	end
	if not D.fTouched then
		D.fTouched = true
		D.fBase = cam.FieldOfView
	end
	D.fVal = CONFIG.FovMin + v * (CONFIG.FovMax - CONFIG.FovMin)
	cam.FieldOfView = D.fVal
end

function D.resetFov()
	local cam = D.camera()
	if D.fTouched and cam then
		cam.FieldOfView = D.fBase
	end
	D.fTouched = false
	if UI.sFov then
		UI.sFov.set(D.fovToFrac(D.fBase))
	end
end

function D.hold()
	if not CONFIG.HoldOverrides then
		return
	end
	if D.bTouched and math.abs(Lighting.Brightness - D.bBase * 2 * D.bVal) > 0.02 then
		Lighting.Brightness = D.bBase * 2 * D.bVal
	end
	local cam = D.camera()
	if D.fTouched and cam and math.abs(cam.FieldOfView - D.fVal) > 0.05 then
		cam.FieldOfView = D.fVal
	end
end

------------------------------------------------------------------------------------------
-- GUI ROOT
------------------------------------------------------------------------------------------
local gui = new("ScreenGui", {
	Name = "NimbusDock",
	ResetOnSpawn = false,
	IgnoreGuiInset = true,
	DisplayOrder = 1000,
	ZIndexBehavior = Enum.ZIndexBehavior.Sibling,
})

do
	local candidates = {}
	local okH, h = pcall(function()
		return gethui()
	end)
	if okH and typeof(h) == "Instance" then
		candidates[#candidates + 1] = h
	end
	local okC, core = pcall(function()
		return game:GetService("CoreGui")
	end)
	if okC and typeof(core) == "Instance" then
		candidates[#candidates + 1] = core
	end
	candidates[#candidates + 1] = player:WaitForChild("PlayerGui")
	for _, parent in ipairs(candidates) do
		local ok = pcall(function()
			gui.Parent = parent
		end)
		if ok and gui.Parent == parent then
			break
		end
	end
end

-- click-away layer (also keeps clicks from reaching the game while the dock is open)
UI.backdrop = new("TextButton", {
	Name = "Backdrop",
	Text = "",
	AutoButtonColor = false,
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Size = UDim2.fromScale(1, 1),
	ZIndex = 1,
	Visible = false,
}, gui)

UI.shell = new("Frame", {
	Name = "Shell",
	AnchorPoint = Vector2.new(0.5, 0),
	BackgroundTransparency = 1,
	BorderSizePixel = 0,
	Size = UDim2.fromOffset(120, K.PILL_H),
	ZIndex = 2,
}, gui)
UI.shellCorner = corner(UI.shell, K.PILL_H / 2)
UI.stroke = hairline(UI.shell, 0.92)
UI.scaleObj = new("UIScale", { Scale = 1 }, UI.shell)

UI.island = frame(UI.shell, { class = "CanvasGroup", name = "Island", color = C.island, z = 1 })
UI.island.Size = UDim2.fromScale(1, 1)
UI.island.Active = true
UI.islandCorner = corner(UI.island, K.PILL_H / 2)

UI.sprW = newSpring(120, 300, 26)
UI.sprH = newSpring(K.PILL_H, 300, 26)
UI.sprR = newSpring(K.PILL_H / 2, 300, 26)
UI.sprDrop = newSpring(0, 150, 15)
UI.sprDrop.t = 1
UI.sprInd = newSpring(0, 360, 28)

if CONFIG.TimerSoundId then
	UI.timerSound = new("Sound", { Name = "NimbusTimer", SoundId = CONFIG.TimerSoundId, Volume = 0.8 }, gui)
	UI.timerSound:SetAttribute("NimbusIgnore", true)
end

------------------------------------------------------------------------------------------
-- WIDGETS
------------------------------------------------------------------------------------------
-- button(parent, {x,y,w,h, ax,ay (default 0.5 = x,y is the centre), color, r, icon, isize, icolor,
--                 text, tsize, tcolor, font, onClick, name})
local function button(parent, o)
	local solid = o.color ~= nil
	local rest = o.color or C.white
	local b = new("TextButton", {
		Name = o.name or "Button",
		Text = "",
		AutoButtonColor = false,
		BorderSizePixel = 0,
		AnchorPoint = Vector2.new(o.ax or 0.5, o.ay or 0.5),
		Position = UDim2.fromOffset(o.x or 0, o.y or 0),
		Size = UDim2.fromOffset(o.w, o.h),
		BackgroundColor3 = rest,
		BackgroundTransparency = solid and 0 or 1,
		ZIndex = o.z or 4,
	})
	if o.r == true then
		corner(b)
	elseif o.r then
		corner(b, o.r)
	end
	local sc = new("UIScale", { Scale = 1 }, b)
	local rec = { root = b, scale = sc, last = 0, rest = rest }

	function rec.setColor(c)
		rec.rest = c
		b.BackgroundColor3 = c
	end

	b.MouseEnter:Connect(function()
		if solid then
			tween(b, 0.15, { BackgroundColor3 = rec.rest:Lerp(C.white, 0.12) })
		else
			tween(b, 0.15, { BackgroundTransparency = 0.92 })
		end
	end)
	b.MouseLeave:Connect(function()
		if solid then
			tween(b, 0.2, { BackgroundColor3 = rec.rest })
		else
			tween(b, 0.2, { BackgroundTransparency = 1 })
		end
	end)
	b.InputBegan:Connect(function(i)
		if isPointer(i) then
			tween(sc, 0.1, { Scale = o.press or 0.92 })
		end
	end)
	b.InputEnded:Connect(function(i)
		if isPointer(i) then
			tween(sc, 0.35, { Scale = 1 }, Enum.EasingStyle.Back)
		end
	end)
	b.Activated:Connect(function()
		local now = os.clock()
		if now - rec.last < 0.15 then
			return
		end
		rec.last = now
		if o.onClick then
			o.onClick()
		end
	end)

	if o.icon then
		rec.icon = newIcon(b, o.icon, o.isize or 18, o.icolor or C.white, o.w / 2, o.h / 2)
	end
	if o.text then
		rec.label = label(b, {
			text = o.text,
			size = o.tsize or 13,
			color = o.tcolor or C.white,
			w = o.w,
			h = o.h,
			align = "Center",
			font = o.font or FONT.bold,
			z = 6,
		})
	end
	b.Parent = parent
	return rec
end

-- slider(parent, {x,y,w,h,track,value,step,commit,page,name,onChange,onCommit,enabled})
local function slider(parent, o)
	local trackH = o.track or 8
	local hit = new("TextButton", {
		Name = o.name or "Slider",
		Text = "",
		AutoButtonColor = false,
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Position = UDim2.fromOffset(o.x, o.y),
		Size = UDim2.fromOffset(o.w, o.h or 34),
		ZIndex = 5,
	})
	local track = new("Frame", {
		Name = "Track",
		BorderSizePixel = 0,
		BackgroundColor3 = C.track,
		AnchorPoint = Vector2.new(0, 0.5),
		Position = UDim2.new(0, 0, 0.5, 0),
		Size = UDim2.new(1, 0, 0, trackH),
		ZIndex = 1,
	}, hit)
	corner(track)
	local fill = new("Frame", {
		Name = "Fill",
		BorderSizePixel = 0,
		BackgroundColor3 = C.white,
		Size = UDim2.new(0, 0, 1, 0),
		ZIndex = 2,
	}, track)
	corner(fill)
	local grad = new("UIGradient", {}, fill)
	onTheme(function(a, b)
		grad.Color = ColorSequence.new(a, b)
	end)
	local knob = new("Frame", {
		Name = "Knob",
		BorderSizePixel = 0,
		BackgroundColor3 = C.white,
		AnchorPoint = Vector2.new(0.5, 0.5),
		Position = UDim2.new(0, 0, 0.5, 0),
		Size = UDim2.fromOffset(18, 18),
		ZIndex = 4,
	}, hit)
	corner(knob)
	local knobScale = new("UIScale", { Scale = 0 }, knob)

	local v0 = o.value or 0
	local s = {
		hit = hit,
		target = v0,
		shown = v0,
		applied = v0,
		drawn = -1,
		dragging = false,
		pending = false,
		hover = false,
		input = nil,
		page = o.page,
	}
	local step = o.step or CONFIG.SliderStep
	local sliderConns = {}

	local function snap(v)
		v = math.clamp(v, 0, 1)
		if step > 0 then
			v = math.floor(v / step + 0.5) * step
		end
		return math.clamp(v, 0, 1)
	end

	local function knobState()
		local on = s.hover or s.dragging or s.pending
		tween(knobScale, 0.2, { Scale = on and 1 or 0 }, Enum.EasingStyle.Back)
	end

	local function grab(on)
		tween(track, 0.15, { Size = UDim2.new(1, 0, 0, on and trackH + 4 or trackH) })
		knobState()
	end

	local function finish(i)
		for _, c in ipairs(sliderConns) do
			c:Disconnect()
		end
		sliderConns = {}
		local wasDrag = s.dragging
		local tapOK = (o.commit and CONFIG.TapToSeek) or (not o.commit and CONFIG.TapToSet)
		if s.pending and tapOK and i then
			local w = math.max(hit.AbsoluteSize.X, 1)
			s.target = snap((i.Position.X - hit.AbsolutePosition.X) / w)
			if o.commit and o.onCommit then
				o.onCommit(s.target)
			end
		end
		s.input, s.pending, s.dragging = nil, false, false
		grab(false)
		if wasDrag then
			UI.lastDrag = os.clock()
			if o.commit and o.onCommit then
				o.onCommit(s.target)
			end
		end
	end

	local function onMove(m)
		if not s.input then
			return
		end
		local isTouch = s.input.UserInputType == Enum.UserInputType.Touch
		if isTouch then
			if m ~= s.input then
				return
			end
		elseif m.UserInputType ~= Enum.UserInputType.MouseMovement then
			return
		end
		local x = m.Position.X
		if s.pending then
			if math.abs(x - s.x0) < CONFIG.SliderDeadzone then
				return
			end
			s.pending, s.dragging = false, true
			s.xBase, s.vBase = x, s.target -- re-anchor: no jump when the drag starts
		end
		local fine = (not isTouch)
			and (UserInputService:IsKeyDown(Enum.KeyCode.LeftShift) or UserInputService:IsKeyDown(Enum.KeyCode.RightShift))
		if fine ~= s.fine then
			s.fine = fine
			s.xBase, s.vBase = x, s.target
		end
		local sens = isTouch and CONFIG.TouchSensitivity or CONFIG.SliderSensitivity
		if fine then
			sens = sens * CONFIG.FineMultiplier
		end
		local w = math.max(hit.AbsoluteSize.X, 1)
		s.target = snap(s.vBase + (x - s.xBase) / w * sens)
	end

	hit.InputBegan:Connect(function(i)
		if not isPointer(i) or s.input then
			return
		end
		if o.enabled and not o.enabled() then
			return
		end
		s.input, s.pending, s.fine = i, true, false
		s.x0, s.xBase, s.vBase = i.Position.X, i.Position.X, s.target
		grab(true)
		sliderConns[1] = bind(UserInputService.InputChanged, onMove)
		sliderConns[2] = bind(UserInputService.InputEnded, function(e)
			if e == s.input or (isPointer(e) and s.input and s.input.UserInputType ~= Enum.UserInputType.Touch) then
				finish(e)
			end
		end)
	end)
	hit.MouseEnter:Connect(function()
		s.hover = true
		knobState()
	end)
	hit.MouseLeave:Connect(function()
		s.hover = false
		knobState()
	end)

	if not o.commit then
		bind(UserInputService.InputChanged, function(i)
			if
				i.UserInputType == Enum.UserInputType.MouseWheel
				and s.hover
				and not s.dragging
				and UI.open
				and UI.tab == o.page
			then
				s.target = snap(s.target + (i.Position.Z > 0 and 1 or -1) * CONFIG.WheelStep)
			end
		end)
	end

	function s.update(dt)
		if o.commit then
			if s.dragging then
				s.shown = s.target
			end
		else
			local a = 1 - math.exp(-dt * CONFIG.SliderSmoothing)
			s.shown = s.shown + (s.target - s.shown) * a
			if math.abs(s.target - s.shown) < 0.0008 then
				s.shown = s.target
			end
		end
		if s.shown ~= s.drawn then
			s.drawn = s.shown
			fill.Size = UDim2.new(s.shown, 0, 1, 0)
			knob.Position = UDim2.new(s.shown, 0, 0.5, 0)
		end
		if not o.commit and s.shown ~= s.applied then
			s.applied = s.shown
			if o.onChange then
				o.onChange(s.shown)
			end
		end
	end

	-- set without triggering onChange (external value changes)
	function s.set(v)
		v = math.clamp(v, 0, 1)
		s.target, s.shown, s.applied = v, v, v
	end

	-- follow an external value, but never fight the user
	function s.sync(v)
		if s.dragging or s.pending or s.shown ~= s.target then
			return
		end
		if math.abs(v - s.shown) > 0.004 then
			s.set(v)
		end
	end

	hit.Parent = parent
	UI.sliders[#UI.sliders + 1] = s
	return s
end

-- tiny equalizer
local function makeEq(parent, o)
	local root = frame(parent, { name = "Eq", x = o.x, y = o.y, w = o.w, h = o.h, ax = o.ax, ay = o.ay, z = 3 })
	local gap = o.gap or 2
	local bw = (o.w - gap * (o.n - 1)) / o.n
	local bars = {}
	for i = 1, o.n do
		local f = frame(root, { x = (i - 1) * (bw + gap), y = o.h, w = bw, h = 2, ay = 1, color = o.color or C.white, r = true })
		bars[i] = { f = f, w = bw, level = 0.2, ph = i * 1.7, sp = 3.1 + i * 0.9, last = 0 }
		if o.themed then
			onTheme(function(a)
				f.BackgroundColor3 = a
			end)
		end
	end
	local eq = { root = root, bars = bars, h = o.h, page = o.page }
	UI.eqs[#UI.eqs + 1] = eq
	return eq
end

-- generated album art
local function paintArt(g)
	if M.current then
		local h = M.hue
		g.Color = ColorSequence.new(Color3.fromHSV(h, 0.55, 1), Color3.fromHSV((h + 0.09) % 1, 0.85, 0.55))
	else
		g.Color = ColorSequence.new(rgb(74, 74, 84), rgb(40, 40, 48))
	end
end

local function makeArt(parent, o)
	local f = frame(parent, { name = "Art", x = o.x, y = o.y, w = o.size, h = o.size, ax = o.ax, ay = o.ay, color = C.white, r = o.r })
	local g = new("UIGradient", { Rotation = 45 }, f)
	local ic = newIcon(f, "music", o.icon, rgb(255, 255, 255), o.size / 2, o.size / 2)
	UI.arts[#UI.arts + 1] = g
	paintArt(g)
	return { frame = f, icon = ic }
end

------------------------------------------------------------------------------------------
-- COLLAPSED ISLAND  (chips)
------------------------------------------------------------------------------------------
UI.pill = frame(UI.island, { class = "CanvasGroup", name = "PillLayer", z = 2 })
UI.pill.Size = UDim2.fromScale(1, 1)
UI.chipRow = frame(UI.pill, { name = "Chips", ax = 0.5, ay = 0.5, w = 100, h = 28 })
UI.chipRow.Position = UDim2.fromScale(0.5, 0.5)

local CH = UI.chips

-- music chip
CH.music = button(UI.chipRow, {
	name = "ChipMusic", ax = 0, ay = 0, x = 0, y = 0, w = 36, h = 28, r = true,
	onClick = function() UI.openTab("music") end,
})
CH.music.art = makeArt(CH.music.root, { x = 2, y = 2, size = 24, icon = 12, r = true })
CH.music.title = label(CH.music.root, { x = 34, y = 0, w = 100, h = 28, size = 12, font = FONT.semi, trunc = true, text = "Nothing playing", z = 6 })
CH.music.title.Size = UDim2.new(1, -62, 1, 0)
CH.music.eq = makeEq(CH.music.root, { ax = 1, ay = 0.5, x = 0, y = 14, w = 14, h = 12, n = 3, gap = 2, themed = true })
CH.music.eq.root.Position = UDim2.new(1, -10, 0.5, 0)

-- timer chip
CH.timer = button(UI.chipRow, {
	name = "ChipTimer", ax = 0, ay = 0, x = 0, y = 0, w = 80, h = 28, r = true, color = C.orangeTint,
	onClick = function() UI.openTab("timer") end,
})
newIcon(CH.timer.root, "hourglass", 13, C.orange, 16, 14)
CH.timer.text = label(CH.timer.root, { x = 28, y = 0, w = 60, h = 28, size = 13, font = FONT.mono, color = C.orange, z = 6 })

-- stopwatch chip
CH.sw = button(UI.chipRow, {
	name = "ChipSW", ax = 0, ay = 0, x = 0, y = 0, w = 90, h = 28, r = true, color = C.greenTint,
	onClick = function() UI.openTab("sw") end,
})
newIcon(CH.sw.root, "stopwatch", 13, C.green, 16, 14)
CH.sw.text = label(CH.sw.root, { x = 28, y = 0, w = 70, h = 28, size = 13, font = FONT.mono, color = C.green, z = 6 })

-- notice chip
CH.note = button(UI.chipRow, {
	name = "ChipNotice", ax = 0, ay = 0, x = 0, y = 0, w = 110, h = 28, r = true, color = C.orange,
	onClick = function()
		N.untilT = 0
		UI.openTab(N.tab)
	end,
})
CH.note.text = label(CH.note.root, { x = 0, y = 0, w = 110, h = 28, size = 12, font = FONT.bold, color = C.ink, align = "Center", z = 6 })
CH.note.text.Size = UDim2.fromScale(1, 1)

-- clock chip
CH.clock = button(UI.chipRow, {
	name = "ChipClock", ax = 0, ay = 0, x = 0, y = 0, w = 56, h = 28, r = true,
	text = "0:00", tsize = 13, font = FONT.bold,
	onClick = function() UI.openTab("info") end,
})

UI.chipSig = ""

function UI.layoutChips(force)
	local list = {}
	local mw = M.current and 172 or 36
	list[#list + 1] = { CH.music, mw }
	if T.active then
		list[#list + 1] = { CH.timer, 38 + #fmtMS(math.ceil(T.left())) * 8 }
	end
	if SW.active then
		list[#list + 1] = { CH.sw, 38 + 7 * 8 }
	end
	local noteOn = os.clock() < N.untilT
	if noteOn then
		list[#list + 1] = { CH.note, math.clamp(28 + #N.text * 8, 90, 200) }
	end
	if CONFIG.ShowClock then
		list[#list + 1] = { CH.clock, 56 }
	end

	local sig = {}
	for _, e in ipairs(list) do
		sig[#sig + 1] = e[1].root.Name .. ":" .. e[2]
	end
	sig = table.concat(sig, "|")
	if sig == UI.chipSig and not force then
		return
	end
	UI.chipSig = sig

	for _, c in pairs(CH) do
		c.root.Visible = false
	end
	local x = 0
	for i, e in ipairs(list) do
		local c, w = e[1], e[2]
		c.root.Visible = true
		c.root.Position = UDim2.fromOffset(x, 0)
		c.root.Size = UDim2.fromOffset(w, 28)
		x = x + w + (i < #list and 6 or 0)
	end
	UI.chipRow.Size = UDim2.fromOffset(x, 28)
	UI.pillW = x + 20
	if not UI.open then
		UI.retarget()
	end
end

------------------------------------------------------------------------------------------
-- OPEN LAYER: pages + tab bar
------------------------------------------------------------------------------------------
UI.full = frame(UI.island, { class = "CanvasGroup", name = "OpenLayer", ax = 0.5, z = 3 })
UI.full.Position = UDim2.new(0.5, 0, 0, 0)
UI.full.Size = UDim2.new(0, K.OPEN_W, 1, 0)
UI.full.Visible = false
UI.full.GroupTransparency = 1

for _, t in ipairs(TABS) do
	local g = frame(UI.full, { class = "CanvasGroup", name = "Page_" .. t[1], x = K.PAD_X, y = K.PAD_TOP, w = K.PW, h = PAGE_H[t[1]], z = 2 })
	g.Visible = false
	g.GroupTransparency = 1
	UI.pages[t[1]] = g
end

----------------------------------------------------------------------------- MUSIC PAGE
do
	local p = UI.pages.music
	UI.art = makeArt(p, { x = 0, y = 0, size = 96, icon = 38, r = 22 })
	UI.mTitle = label(p, { x = 112, y = 4, w = 314, h = 26, text = "Nothing playing", size = 19, font = FONT.bold, trunc = true })
	UI.mArtist = label(p, { x = 112, y = 32, w = 340, h = 20, text = "Play something in-game", size = 14, color = C.sec, trunc = true })
	UI.mEq = makeEq(p, { x = 436, y = 8, w = 24, h = 18, n = 4, gap = 3, themed = true, page = "music" })

	UI.seek = slider(p, {
		name = "Seek", x = 112, y = 56, w = 348, h = 26, track = 6, commit = true, step = 0.0005, page = "music",
		enabled = function() return M.current ~= nil and M.dur > 0 end,
		onCommit = function(v) M.seek(v) end,
	})
	UI.tCur = label(p, { x = 112, y = 80, w = 100, h = 16, text = "0:00", size = 11, color = C.ter, font = FONT.semi })
	UI.tRem = label(p, { x = 360, y = 80, w = 100, h = 16, text = "-0:00", size = 11, color = C.ter, font = FONT.semi, align = "Right" })

	local cy = 132
	UI.bSpeed = button(p, { name = "Speed", x = 30, y = cy, w = 52, h = 30, r = true, color = C.chip, text = "1x", tsize = 13, onClick = function() M.cycleSpeed() end })
	UI.bShuffle = button(p, {
		name = "Shuffle", x = 98, y = cy, w = 40, h = 40, r = true, icon = "shuffle", isize = 20, icolor = C.sec,
		onClick = function() M.shuffle = not M.shuffle end,
	})
	UI.bPrev = button(p, { name = "Prev", x = 164, y = cy, w = 44, h = 44, r = true, icon = "prev", isize = 22, onClick = function() M.prev() end })
	UI.bPlay = button(p, { name = "Play", x = 230, y = cy, w = 56, h = 56, r = true, color = C.white, press = 0.9, onClick = function() M.toggle() end })
	UI.playSet = iconSet(UI.bPlay.root, { "play", "pause" }, 24, C.ink, 28, 28)
	UI.bNext = button(p, { name = "Next", x = 296, y = cy, w = 44, h = 44, r = true, icon = "next", isize = 22, onClick = function() M.step(1) end })
	UI.bLoop = button(p, {
		name = "Loop", x = 362, y = cy, w = 40, h = 40, r = true, icon = "loop", isize = 20, icolor = C.sec,
		onClick = function()
			if M.current then
				M.current.Looped = not M.current.Looped
			end
		end,
	})
	UI.bMute = button(p, { name = "Mute", x = 430, y = cy, w = 40, h = 40, r = true, onClick = function() M.toggleMute() end })
	UI.muteSet = iconSet(UI.bMute.root, { "vol0", "vol1", "vol2" }, 20, C.sec, 20, 20)
end

----------------------------------------------------------------------------- MIXER PAGE
do
	local p = UI.pages.mix
	UI.mixRows = {}
	local function row(i, key, text, icon, opts)
		local cy = (i - 1) * 44 + 22
		local r = {}
		if icon then
			r.btn = button(p, { name = "Reset_" .. key, x = 18, y = cy, w = 36, h = 36, r = true, color = C.chip, icon = icon, isize = 18, icolor = C.sec, onClick = opts.reset })
		else
			r.btn = button(p, { name = "Reset_" .. key, x = 18, y = cy, w = 36, h = 36, r = true, color = C.chip, onClick = opts.reset })
		end
		label(p, { x = 48, y = cy - 10, w = 100, h = 20, text = text, size = 13, color = C.sec, font = FONT.semi })
		r.slider = slider(p, {
			name = "S_" .. key, x = 150, y = cy - 17, w = 250, h = 34, value = opts.value, page = "mix",
			onChange = opts.onChange, enabled = opts.enabled,
		})
		r.value = label(p, { x = 404, y = cy - 10, w = 56, h = 20, text = "", size = 13, font = FONT.bold, align = "Right" })
		UI.mixRows[key] = r
		return r
	end

	row(1, "bright", "Brightness", "sun", { value = 0.5, reset = function() D.resetBrightness() end, onChange = function(v) D.setBrightness(v) end })
	row(2, "warm", "Warmth", "moon", { value = 0, reset = function() D.resetWarmth() end, onChange = function(v) D.setWarmth(v) end })
	row(3, "vol", "Volume", nil, {
		value = 1, reset = function() M.setVolume(1) if UI.vol then UI.vol.set(1) end end,
		onChange = function(v) M.setVolume(v) end,
		enabled = function() return M.current ~= nil end,
	})
	row(4, "fov", "Field of view", "eye", {
		value = D.fovToFrac((workspace.CurrentCamera and workspace.CurrentCamera.FieldOfView) or 70),
		reset = function() D.resetFov() end, onChange = function(v) D.setFov(v) end,
	})
	UI.sBright, UI.sWarm, UI.vol, UI.sFov = UI.mixRows.bright.slider, UI.mixRows.warm.slider, UI.mixRows.vol.slider, UI.mixRows.fov.slider
	UI.volSet = iconSet(UI.mixRows.vol.btn.root, { "vol0", "vol1", "vol2" }, 18, C.sec, 18, 18)
end

----------------------------------------------------------------------------- TIMER PAGE
do
	local p = UI.pages.timer
	UI.tBig = label(p, { x = 0, y = 0, w = 320, h = 64, text = "25:00", size = 54, font = FONT.mono, name = "TimerBig" })
	UI.tStatus = label(p, { x = 3, y = 64, w = 330, h = 18, text = "", size = 13, color = C.sec, font = FONT.semi })
	UI.bTReset = button(p, { name = "TimerReset", x = 364, y = 32, w = 40, h = 40, r = true, color = C.chip, icon = "reset", isize = 18, icolor = C.sec, onClick = function() T.reset() end })
	UI.bTPlay = button(p, { name = "TimerPlay", x = 426, y = 32, w = 60, h = 60, r = true, color = C.orange, press = 0.9, onClick = function() T.toggle() end })
	UI.tPlaySet = iconSet(UI.bTPlay.root, { "play", "pause" }, 24, C.ink, 30, 30)

	local bar = frame(p, { name = "TimerBar", x = 0, y = 92, w = K.PW, h = 6, color = C.track, r = true })
	UI.tFill = frame(bar, { name = "Fill", w = K.PW, h = 6, color = C.orange, r = true })

	local adj = { { "-5", -300 }, { "-1", -60 }, { "+1", 60 }, { "+5", 300 } }
	for i, a in ipairs(adj) do
		button(p, { name = "Adj" .. a[1], ax = 0, ay = 0, x = (i - 1) * 62, y = 112, w = 54, h = 34, r = true, color = C.chip, text = a[1], tsize = 13, onClick = function() T.adjust(a[2]) end })
	end
	UI.presetBtns = {}
	for i = 1, 3 do
		local m = CONFIG.TimerPresets[i] or (i * 10)
		UI.presetBtns[i] = button(p, { name = "Preset" .. i, ax = 0, ay = 0, x = 268 + (i - 1) * 64, y = 112, w = 58, h = 34, r = true, color = C.chip, text = m .. "m", tsize = 13, tcolor = C.orange, onClick = function() T.preset(m) end })
	end
end

----------------------------------------------------------------------------- STOPWATCH PAGE
do
	local p = UI.pages.sw
	UI.swBig = label(p, { x = 0, y = 0, w = 292, h = 60, text = "00:00.00", size = 44, font = FONT.mono, name = "SWBig" })
	UI.swStatus = label(p, { x = 3, y = 58, w = 290, h = 18, text = "", size = 13, color = C.sec, font = FONT.semi })
	UI.bSWReset = button(p, { name = "SWReset", x = 316, y = 30, w = 38, h = 38, r = true, color = C.chip, icon = "reset", isize = 17, icolor = C.sec, onClick = function() SW.reset() end })
	UI.bSWLap = button(p, { name = "SWLap", x = 368, y = 30, w = 46, h = 46, r = true, color = C.chip, icon = "flag", isize = 20, icolor = C.white, onClick = function() SW.lap() end })
	UI.bSWPlay = button(p, { name = "SWPlay", x = 428, y = 30, w = 60, h = 60, r = true, color = C.green, press = 0.9, onClick = function() SW.toggle() end })
	UI.swPlaySet = iconSet(UI.bSWPlay.root, { "play", "pause" }, 24, C.ink, 30, 30)

	frame(p, { name = "Divider", x = 0, y = 84, w = K.PW, h = 1, color = C.white, alpha = 0.92 })
	UI.swHint = label(p, { x = 0, y = 128, w = K.PW, h = 20, text = "Tap the flag to record a lap", size = 13, color = C.ter, align = "Center", font = FONT.semi })
	UI.lapRows = {}
	for i = 1, 4 do
		local y = 92 + (i - 1) * 28
		UI.lapRows[i] = {
			name = label(p, { x = 0, y = y, w = 70, h = 24, size = 13, color = C.sec, font = FONT.semi }),
			bar = frame(p, { x = 74, y = y + 9, w = 24, h = 6, color = C.green, r = true }),
			time = label(p, { x = 330, y = y, w = 130, h = 24, size = 14, font = FONT.mono, align = "Right" }),
		}
	end
end

----------------------------------------------------------------------------- INFO PAGE
do
	local p = UI.pages.info
	UI.iClock = label(p, { x = 0, y = 0, w = 280, h = 46, text = "00:00", size = 38, font = FONT.mono })
	UI.iDate = label(p, { x = 3, y = 46, w = 300, h = 20, text = "", size = 14, color = C.sec, font = FONT.semi })
	UI.bTheme = button(p, { name = "Theme", ax = 0, ay = 0, x = 356, y = 2, w = 104, h = 30, r = true, color = C.chip, text = "Aurora", tsize = 13 })
	UI.bTheme.root.Activated:Connect(function()
		local idx = table.find(THEME_ORDER, TH.name) or 1
		setTheme(THEME_ORDER[idx % #THEME_ORDER + 1])
		UI.bTheme.label.Text = TH.name
	end)
	UI.bTheme.label.Text = TH.name
	UI.bHour = button(p, { name = "Hour", ax = 0, ay = 0, x = 356, y = 38, w = 104, h = 30, r = true, color = C.chip, text = "12h", tsize = 13, onClick = function() CONFIG.Clock24h = not CONFIG.Clock24h end })

	UI.fpsBars = {}
	local n, bh = 46, 36
	local bw = (K.PW - 2 * (n - 1)) / n
	for i = 1, n do
		UI.fpsBars[i] = frame(p, { x = (i - 1) * (bw + 2), y = 84 + bh, w = bw, h = 3, ay = 1, color = C.green, r = 1 })
	end
	UI.fpsHist = {}
	for i = 1, n do
		UI.fpsHist[i] = 0
	end

	UI.stat = {}
	local defs = { { "fps", "FPS" }, { "ping", "PING" }, { "plr", "PLAYERS" }, { "ses", "SESSION" } }
	for i, d in ipairs(defs) do
		local x = (i - 1) * 115
		label(p, { x = x, y = 128, w = 110, h = 14, text = d[2], size = 10, color = C.ter, font = FONT.bold })
		UI.stat[d[1]] = label(p, { x = x, y = 142, w = 110, h = 22, text = "-", size = 17, font = FONT.bold })
	end
end

----------------------------------------------------------------------------- TAB BAR
do
	local bar = frame(UI.full, { name = "TabBar", ax = 0, ay = 1, x = 0, y = 0, w = K.OPEN_W, h = K.TAB_H, z = 2 })
	bar.Position = UDim2.new(0, 0, 1, 0)
	bar.Size = UDim2.new(1, 0, 0, K.TAB_H)
	frame(bar, { name = "Line", x = 20, y = 0, w = K.OPEN_W - 40, h = 1, color = C.white, alpha = 0.93 })

	UI.indicator = frame(bar, { name = "Indicator", x = 0, y = 9, w = 74, h = 44, color = C.chip, r = 14, z = 1 })

	for i, t in ipairs(TABS) do
		local x = K.PAD_X + (i - 1) * 78
		local b = button(bar, {
			name = "Tab_" .. t[1], x = x + 37, y = 31, w = 74, h = 44, r = 14,
			onClick = function()
				if UI.open then
					UI.setTab(t[1])
				end
			end,
		})
		local ic = newIcon(b.root, t[3], 20, C.sec, 37, 15)
		local lb = label(b.root, { x = 0, y = 27, w = 74, h = 14, text = t[2], size = 10, color = C.sec, align = "Center", font = FONT.semi, z = 6 })
		local badge = frame(b.root, { name = "Badge", x = 48, y = 5, w = 9, h = 9, color = C.orange, r = true, z = 8 })
		badge.Visible = false
		UI.tabs[t[1]] = { btn = b, icon = ic, label = lb, badge = badge, x = x }
	end

	UI.bClose = button(bar, { name = "Collapse", x = K.OPEN_W - 38, y = 31, w = 36, h = 36, r = true, color = C.chip, icon = "chevup", isize = 18, icolor = C.white, onClick = function() UI.close() end })
end

------------------------------------------------------------------------------------------
-- STATE MACHINE  (open / close / tabs)
------------------------------------------------------------------------------------------
function UI.retarget()
	if UI.open then
		UI.sprW.t = K.OPEN_W
		UI.sprH.t = PAGE_H[UI.tab] + K.PAD_TOP + 8 + K.TAB_H
		UI.sprR.t = 32
	else
		UI.sprW.t = UI.pillW or 120
		UI.sprH.t = K.PILL_H
		UI.sprR.t = K.PILL_H / 2
	end
end

-- fade a CanvasGroup in / out (version counter protects against fast toggling)
local function showGroup(g, on, delay)
	local rec = fades[g]
	if not rec then
		rec = { ver = 0 }
		fades[g] = rec
	end
	rec.ver = rec.ver + 1
	local ver = rec.ver
	if rec.tw then
		rec.tw:Cancel()
	end
	local d = delay or 0
	if on then
		g.Visible = true
	end
	rec.tw = TweenService:Create(
		g,
		TweenInfo.new(on and 0.28 or 0.14, Enum.EasingStyle.Quad, Enum.EasingDirection.Out, 0, false, d),
		{ GroupTransparency = on and 0 or 1 }
	)
	rec.tw:Play()
	if not on then
		task.delay(0.17 + d, function()
			if rec.ver == ver then
				g.Visible = false
			end
		end)
	end
end

function UI.refreshTabs()
	for key, t in pairs(UI.tabs) do
		local on = key == UI.tab
		t.icon.set(on and TH.a or C.sec)
		t.label.TextColor3 = on and C.white or C.sec
	end
	local t = UI.tabs[UI.tab]
	if t then
		UI.sprInd.t = t.x
	end
end
onTheme(function()
	UI.refreshTabs()
end)

function UI.setTab(name)
	if not UI.pages[name] then
		return
	end
	UI.tab = name
	for key, g in pairs(UI.pages) do
		showGroup(g, key == name, key == name and 0.06 or 0)
	end
	if N.tab == name then
		N.untilT = 0
	end
	UI.refreshTabs()
	UI.retarget()
end

function UI.openTab(name)
	name = UI.pages[name] and name or UI.tab
	if not UI.open then
		UI.open = true
		UI.backdrop.Visible = true
		UI.sprInd.x = UI.tabs[name].x
		showGroup(UI.pill, false)
		showGroup(UI.full, true, 0.05)
	end
	UI.setTab(name)
end

function UI.close()
	if not UI.open then
		return
	end
	UI.open = false
	UI.backdrop.Visible = false
	showGroup(UI.full, false)
	showGroup(UI.pill, true, 0.1)
	UI.retarget()
end

function UI.toggle()
	if UI.open then
		UI.close()
	else
		UI.openTab(UI.tab)
	end
end

UI.backdrop.Activated:Connect(function()
	if UI.lastDrag and os.clock() - UI.lastDrag < 0.3 then
		return -- released a slider drag outside the dock: not a click-away
	end
	UI.close()
end)

------------------------------------------------------------------------------------------
-- PER-FRAME REFRESH
------------------------------------------------------------------------------------------
function UI.updateScale()
	local cam = workspace.CurrentCamera
	local vp = cam and cam.ViewportSize or Vector2.new(1920, 1080)
	local s = CONFIG.Scale
	if CONFIG.AutoScale then
		s = s * math.clamp(vp.Y / 1080, 0.7, 1.5)
	end
	s = math.max(math.min(s, (vp.X - 16) / K.OPEN_W), 0.4)
	UI.sc = s
	UI.scaleObj.Scale = s
end

function UI.updateShell(dt)
	local a = stepSpring(UI.sprW, dt)
	local b = stepSpring(UI.sprH, dt)
	local c = stepSpring(UI.sprR, dt)
	local d = stepSpring(UI.sprDrop, dt)
	if a or b or UI.shellDirty then
		UI.shell.Size = UDim2.fromOffset(math.floor(UI.sprW.x + 0.5), math.floor(UI.sprH.x + 0.5))
	end
	if c or UI.shellDirty then
		local u = UDim.new(0, math.max(UI.sprR.x, 0))
		UI.shellCorner.CornerRadius = u
		UI.islandCorner.CornerRadius = u
	end
	local sc = UI.sc or 1
	local y = CONFIG.TopOffset * sc - (1 - UI.sprDrop.x) * (K.PILL_H + CONFIG.TopOffset + 30) * sc
	if d or a or UI.shellDirty or UI.lastSc ~= sc then
		UI.shell.Position = UDim2.new(0.5, CONFIG.CenterOffsetX * sc, 0, y)
		UI.lastSc = sc
	end
	UI.shellDirty = false

	if stepSpring(UI.sprInd, dt) or UI.indDrawn ~= UI.sprInd.x then
		UI.indDrawn = UI.sprInd.x
		UI.indicator.Position = UDim2.fromOffset(UI.sprInd.x, 9)
	end
end

function UI.updateEqs(t, dt)
	for _, eq in ipairs(UI.eqs) do
		local visible
		if eq.page then
			visible = UI.open and UI.tab == eq.page
		else
			visible = not UI.open
		end
		if visible then
			for _, b in ipairs(eq.bars) do
				local target = 0.14
				if M.playing then
					local s2 = math.sin(t * 1.3 + b.ph * 2)
					target = 0.25 + 0.75 * (0.5 + 0.5 * math.sin(t * b.sp + b.ph)) * (0.55 + 0.45 * s2 * s2)
				end
				b.level = b.level + (target - b.level) * math.min(1, dt * 14)
				local h = math.max(2, math.floor(b.level * eq.h + 0.5))
				if b.last ~= h then
					b.last = h
					b.f.Size = UDim2.fromOffset(b.w, h)
				end
			end
		end
	end
end

function UI.refreshTrackText()
	UI.dirtyTrack = false
	setText(UI.mTitle, M.title)
	setText(UI.mArtist, M.artist)
	setText(CH.music.title, M.current and M.title or "Nothing playing")
	for _, g in ipairs(UI.arts) do
		paintArt(g)
	end
	local col = M.current and C.white or C.ter
	CH.music.title.TextColor3 = M.current and C.white or C.ter
	UI.layoutChips(false)
	UI.bPrev.icon.set(col)
	UI.bNext.icon.set(col)
end

function UI.refreshMusic(dt)
	local cur = M.current
	local on = cur ~= nil
	UI.playSet.show(M.playing and "pause" or "play")

	local seek = UI.seek
	if not seek.dragging then
		seek.set(M.dur > 0 and math.clamp(M.pos / M.dur, 0, 1) or 0)
	end
	seek.update(dt)
	local shown = seek.dragging and seek.target * M.dur or M.pos
	setText(UI.tCur, fmtClock(shown))
	setText(UI.tRem, "-" .. fmtClock(M.dur - shown))
	setText(UI.bSpeed.label, on and string.format("%gx", cur.PlaybackSpeed) or "1x")

	UI.bShuffle.icon.set(M.shuffle and TH.a or C.sec)
	UI.bLoop.icon.set((on and cur.Looped) and TH.a or C.sec)
	local lvl = M.volume()
	UI.muteSet.show(lvl <= 0.001 and "vol0" or (lvl < 0.5 and "vol1" or "vol2"))
	UI.muteSet.set(on and C.white or C.ter)
	UI.bSpeed.label.TextColor3 = on and C.white or C.ter
end

function UI.refreshMixer(dt)
	if M.current then
		UI.vol.sync(M.volume())
	end
	for _, s in ipairs(UI.sliders) do
		if s.page == "mix" then
			s.update(dt)
		end
	end
	local R = UI.mixRows
	setText(R.bright.value, string.format("%d%%", math.floor(R.bright.slider.shown * 200 + 0.5)))
	setText(R.warm.value, string.format("%d%%", math.floor(R.warm.slider.shown * 100 + 0.5)))
	setText(R.vol.value, M.current and string.format("%d%%", math.floor(R.vol.slider.shown * 100 + 0.5)) or "-")
	setText(R.fov.value, string.format("%d°", math.floor(CONFIG.FovMin + R.fov.slider.shown * (CONFIG.FovMax - CONFIG.FovMin) + 0.5)))

	R.bright.btn.icon.set(D.bTouched and TH.a or C.sec)
	R.warm.btn.icon.set(D.wVal > 0.001 and TH.a or C.sec)
	R.fov.btn.icon.set(D.fTouched and TH.a or C.sec)
	local lvl = R.vol.slider.shown
	UI.volSet.show((not M.current or lvl <= 0.001) and "vol0" or (lvl < 0.5 and "vol1" or "vol2"))
	UI.volSet.set(M.current and C.sec or C.ter)
end

function UI.refreshTimer()
	local left = T.left()
	local col = T.active and (T.running and C.orange or C.orangeDim) or C.white
	setText(UI.tBig, fmtMS(math.ceil(left)))
	UI.tBig.TextColor3 = col
	if T.active then
		setText(UI.tStatus, (T.running and "Running" or "Paused") .. "  -  of " .. fmtMS(T.total))
	else
		setText(UI.tStatus, "Ready  -  " .. math.floor(T.set / 60) .. " min")
	end
	local frac = T.active and T.total > 0 and math.clamp(left / T.total, 0, 1) or 1
	UI.tFill.Size = UDim2.fromOffset(math.max(6, math.floor(K.PW * frac)), 6)
	UI.tFill.BackgroundColor3 = col == C.white and C.orange or col
	UI.tPlaySet.show(T.running and "pause" or "play")
	UI.bTReset.icon.set(T.active and C.white or C.ter)
	UI.tabs.timer.badge.Visible = os.clock() < N.untilT and N.tab == "timer"
end

function UI.refreshStopwatch()
	local e = SW.elapsed()
	setText(UI.swBig, fmtSW(e, false))
	UI.swBig.TextColor3 = (SW.active and not SW.running) and C.greenDim or (SW.active and C.green or C.white)
	setText(UI.swStatus, SW.active and ((SW.running and "Running" or "Paused") .. "  -  " .. #SW.laps .. " laps") or "Ready")
	UI.swPlaySet.show(SW.running and "pause" or "play")
	UI.bSWReset.icon.set(SW.active and C.white or C.ter)
	UI.bSWLap.icon.set(SW.active and C.white or C.ter)

	-- splits (completed laps) + the live lap
	local n = #SW.laps
	local splits = {}
	local prev = 0
	for i = 1, n do
		splits[i] = SW.laps[i] - prev
		prev = SW.laps[i]
	end
	local best, worst = math.huge, 0
	for i = 1, n do
		best = math.min(best, splits[i])
		worst = math.max(worst, splits[i])
	end
	local rows = {}
	if SW.active then
		rows[1] = { no = n + 1, dur = e - prev, live = true }
	end
	for i = n, 1, -1 do
		rows[#rows + 1] = { no = i, dur = splits[i] }
	end
	local shownRows = math.min(#rows, 4)
	local maxD = 0.001
	for i = 1, shownRows do
		maxD = math.max(maxD, rows[i].dur)
	end
	UI.swHint.Visible = shownRows == 0
	for i = 1, 4 do
		local r = UI.lapRows[i]
		local row = rows[i]
		local vis = i <= shownRows
		r.name.Visible, r.bar.Visible, r.time.Visible = vis, vis, vis
		if vis then
			setText(r.name, "Lap " .. row.no)
			setText(r.time, fmtSW(row.dur, false))
			r.bar.Size = UDim2.fromOffset(math.clamp(math.floor(210 * row.dur / maxD), 24, 210), 6)
			local barCol, txtCol = C.green, C.white
			if row.live then
				barCol = SW.running and C.greenDim or C.sec
			elseif n >= 3 then
				if row.dur == best then
					txtCol = C.green
				elseif row.dur == worst then
					txtCol, barCol = C.red, C.red
				end
			end
			r.bar.BackgroundColor3 = barCol
			r.time.TextColor3 = txtCol
		end
	end
end

function UI.refreshInfo(dt, now)
	local t = os.date("*t")
	local h = t.hour
	local suffix = ""
	if not CONFIG.Clock24h then
		suffix = h >= 12 and " PM" or " AM"
		h = h % 12
		if h == 0 then
			h = 12
		end
	end
	setText(UI.iClock, string.format(CONFIG.Clock24h and "%02d:%02d:%02d" or "%d:%02d:%02d", h, t.min, t.sec) .. suffix)
	setText(UI.iDate, os.date("%A, %B %d"))
	setText(UI.bHour.label, CONFIG.Clock24h and "24h" or "12h")

	if now - (UI.infoAt or 0) >= 0.25 then
		UI.infoAt = now
		local fps = UI.fps or 60
		table.remove(UI.fpsHist, 1)
		UI.fpsHist[#UI.fpsHist + 1] = fps
		for i, bar in ipairs(UI.fpsBars) do
			local v = UI.fpsHist[i]
			local hh = math.clamp(math.floor(v / 90 * 36), 3, 36)
			bar.Size = UDim2.fromOffset(bar.Size.X.Offset, hh)
			bar.BackgroundColor3 = v >= 55 and C.green or (v >= 30 and C.orange or C.red)
			bar.BackgroundTransparency = v <= 0 and 0.8 or 0
		end
		setText(UI.stat.fps, string.format("%d", math.floor(fps + 0.5)))
		local ping = "-"
		local ok, val = pcall(function()
			return game:GetService("Stats").Network.ServerStatsItem["Data Ping"]:GetValue()
		end)
		if ok and type(val) == "number" then
			ping = string.format("%d ms", math.floor(val + 0.5))
		end
		setText(UI.stat.ping, ping)
		setText(UI.stat.plr, tostring(#Players:GetPlayers()))
		setText(UI.stat.ses, fmtMS(now - UI.started))
	end
end

function UI.refreshChips()
	local clk = os.date("*t")
	local h = clk.hour
	if not CONFIG.Clock24h then
		h = h % 12
		if h == 0 then
			h = 12
		end
	end
	setText(CH.clock.label, string.format(CONFIG.Clock24h and "%02d:%02d" or "%d:%02d", h, clk.min))
	if T.active then
		setText(CH.timer.text, fmtMS(math.ceil(T.left())))
		CH.timer.text.TextColor3 = T.running and C.orange or C.orangeDim
	end
	if SW.active then
		setText(CH.sw.text, fmtSW(SW.elapsed(), true))
	end
	if os.clock() < N.untilT then
		setText(CH.note.text, N.text)
		CH.note.rest = N.color
		CH.note.root.BackgroundColor3 = N.color
	end
	UI.layoutChips(false)
end

UI.started = os.clock()
UI.fps = 60
UI.holdAt = 0
UI.scaleAt = -1

bind(RunService.RenderStepped, function(dt)
	if not alive then
		return
	end
	local now = os.clock()
	if dt > 0 then
		UI.fps = UI.fps * 0.92 + (1 / dt) * 0.08
	end

	-- now playing
	local cur = M.current
	if cur then
		if cur.Parent then
			M.pos, M.playing, M.dur = cur.TimePosition, cur.IsPlaying, cur.TimeLength
		else
			M.setCurrent(nil)
		end
	end
	if UI.dirtyTrack then
		UI.refreshTrackText()
	end

	-- timer end
	if T.active and T.running and now >= T.endAt then
		T.finish()
	end

	-- housekeeping (cheap, throttled)
	if now - UI.scaleAt > 0.5 then
		UI.scaleAt = now
		UI.updateScale()
	end
	if now - UI.holdAt > 0.4 then
		UI.holdAt = now
		D.hold()
	end

	UI.refreshChips()
	UI.updateShell(dt)
	UI.updateEqs(now, dt)

	if not UI.open then
		return
	end
	local tab = UI.tab
	if tab == "music" then
		UI.refreshMusic(dt)
	elseif tab == "mix" then
		UI.refreshMixer(dt)
	elseif tab == "timer" then
		UI.refreshTimer()
	elseif tab == "sw" then
		UI.refreshStopwatch()
	elseif tab == "info" then
		UI.refreshInfo(dt, now)
	end
	if tab ~= "timer" then
		UI.tabs.timer.badge.Visible = now < N.untilT and N.tab == "timer"
	end
end)

------------------------------------------------------------------------------------------
-- INPUT / SOUND HOOKS / API
------------------------------------------------------------------------------------------
if CONFIG.ToggleKey then
	bind(UserInputService.InputBegan, function(i, processed)
		if not processed and i.KeyCode == CONFIG.ToggleKey then
			UI.toggle()
		end
	end)
end

for _, root in ipairs(M.roots()) do
	for _, d in ipairs(root:GetDescendants()) do
		M.hook(d)
	end
	bind(root.DescendantAdded, function(d)
		M.hook(d)
	end)
end
M.scan()
task.spawn(function()
	while alive do
		task.wait(CONFIG.RescanSeconds)
		if alive then
			M.scan()
		end
	end
end)

local function destroy()
	if not alive then
		return
	end
	alive = false
	for _, c in ipairs(conns) do
		pcall(function()
			c:Disconnect()
		end)
	end
	D.resetBrightness()
	D.resetFov()
	if D.cc then
		D.cc:Destroy()
		D.cc = nil
	end
	gui:Destroy()
	if genv.__NimbusCleanup == destroy then
		genv.__NimbusCleanup = nil
	end
	if genv.Nimbus and genv.Nimbus.__owner == destroy then
		genv.Nimbus = nil
	end
end

local api = {
	__owner = destroy,
	Open = function(tab) UI.openTab(tab or UI.tab) end,
	Close = function() UI.close() end,
	Toggle = function() UI.toggle() end,
	SetTheme = function(name) setTheme(name) end,
	StartTimer = function(seconds)
		T.set = math.clamp(seconds, 1, CONFIG.TimerMaxMinutes * 60)
		T.active, T.running, T.total = false, false, T.set
		T.toggle()
	end,
	Notify = function(text) notify(tostring(text), TH.a, "music") end,
	Destroy = destroy,
}
genv.__NimbusCleanup = destroy
genv.Nimbus = api

------------------------------------------------------------------------------------------
-- BOOT
------------------------------------------------------------------------------------------
UI.updateScale()
M.applyMeta()
UI.refreshTrackText()
UI.layoutChips(true)
UI.sprW.x, UI.sprW.t = UI.pillW, UI.pillW
UI.sprH.x, UI.sprH.t = K.PILL_H, K.PILL_H
UI.sprR.x, UI.sprR.t = K.PILL_H / 2, K.PILL_H / 2
UI.shellDirty = true
UI.updateShell(0)
UI.refreshTabs()
UI.sprInd.x, UI.sprInd.t = UI.tabs.music.x, UI.tabs.music.x
setText(CH.clock.label, "")
UI.refreshChips()
