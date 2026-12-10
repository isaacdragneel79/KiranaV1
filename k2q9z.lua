--[[
================================================================================
    Nova  -  Obsidian UI
    Tabs: Combat / ESP / Player / Visual / Misc / Unlock / Event
================================================================================
]]

--//============================================================
--// Services
--//============================================================
local Players            = game:GetService("Players")
local RunService         = game:GetService("RunService")
local UserInputService   = game:GetService("UserInputService")
local ReplicatedStorage  = game:GetService("ReplicatedStorage")
local Lighting           = game:GetService("Lighting")
local TweenService       = game:GetService("TweenService")
local TeleportService    = game:GetService("TeleportService")
local HttpService        = game:GetService("HttpService")

local LocalPlayer  = Players.LocalPlayer
local Workspace    = workspace
local Camera       = Workspace.CurrentCamera

local SCRIPT_NAME   = "Nova"
local SCRIPT_VERSION = "1.2.3"

--//============================================================
--// Owner lock
--//   Isi salah satu tabel untuk mengunci script ke akun tertentu.
--   Kosong = siapa pun yang punya URL bisa memakainya.
--//============================================================
local OWNER_IDS = {}      -- contoh: { 1234567890 }
local OWNER_NAMES = {}    -- contoh: { "isaacdragneel79" }

local function ownerAllowed()
	if #OWNER_IDS == 0 and #OWNER_NAMES == 0 then return true end
	local ok, uid, name = pcall(function()
		local player = Players.LocalPlayer
		return player.UserId, player.Name
	end)
	if not ok then return false end
	for i = 1, #OWNER_IDS do
		if uid == OWNER_IDS[i] then return true end
	end
	local lowered = tostring(name):lower()
	for i = 1, #OWNER_NAMES do
		if lowered == tostring(OWNER_NAMES[i]):lower() then return true end
	end
	return false
end

if not ownerAllowed() then
	return
end

--//============================================================
--// Small utilities
--//============================================================
local function clamp(v, lo, hi)
	if v < lo then return lo end
	if v > hi then return hi end
	return v
end

local function round(n, step)
	step = step or 1
	return math.floor(n / step + 0.5) * step
end

local function copy(t)
	local out = {}
	for k, v in pairs(t) do out[k] = v end
	return out
end

local function moduleOf(inst)
	if not inst or not inst:IsA("ModuleScript") then return nil end
	local ok, result = pcall(require, inst)
	if ok and type(result) == "table" then return result end
	return nil
end

local function childOf(parent, ...)
	local node = parent
	for _, name in ipairs({ ... }) do
		if not node then return nil end
		node = node:FindFirstChild(name)
	end
	return node
end

--//============================================================
--// Networking
--//============================================================
local REMOTE_CONTAINERS = { "Network", "Remotes", "NetworkRemotes" }

local function findRemote(name)
	for _, container in ipairs(REMOTE_CONTAINERS) do
		local folder = ReplicatedStorage:FindFirstChild(container)
		if folder then
			local remotes = folder:FindFirstChild("Remotes")
			local hit = (remotes and remotes:FindFirstChild(name)) or folder:FindFirstChild(name)
			if hit and (hit:IsA("RemoteFunction") or hit:IsA("RemoteEvent")) then
				return hit
			end
		end
	end
	return nil
end

local networkModule
local function getNetworkModule()
	if networkModule then return networkModule end
	local modules = ReplicatedStorage:FindFirstChild("Modules")
	local mod = modules and modules:FindFirstChild("NetworkModule2")
	if mod then networkModule = moduleOf(mod) end
	return networkModule
end

local function callRemote(name, ...)
	local args = { ... }
	local count = select("#", ...)
	local remote = findRemote(name)

	if remote then
		if remote:IsA("RemoteFunction") then
			local ok, res = pcall(function() return remote:InvokeServer(unpack(args, 1, count)) end)
			if ok then return res end
			return nil
		end
		pcall(function() remote:FireServer(unpack(args, 1, count)) end)
		return true
	end

	local net = getNetworkModule()
	if net then
		local ok, res = pcall(function() return net:InvokeServer(name, unpack(args, 1, count)) end)
		if ok then return res end
		pcall(function() net:FireServer(name, unpack(args, 1, count)) end)
		return true
	end
	return nil
end

--//============================================================
--// Client state access
--//============================================================
local function getShared()
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	local sharedModule = childOf(pg, "ControllerGUI", "NewMainLocal", "Shared")
	return moduleOf(sharedModule)
end

local function getActionHandler()
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	local handler = childOf(pg, "FirstPersonGUI", "ActionHandler")
	return moduleOf(handler)
end

local function getMenuShared()
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	return moduleOf(childOf(pg, "MenuUI", "MenuLocal", "Shared"))
end

local function menuIsOpen()
	if UserInputService.TouchEnabled and not UserInputService.MouseEnabled then
		return false
	end
	return UserInputService.MouseBehavior == Enum.MouseBehavior.Default
end

local function typing()
	local ok, focused = pcall(function() return UserInputService:GetFocusedTextBox() end)
	return ok and focused ~= nil
end

--//============================================================
--// Entity helpers
--//============================================================
local function entityFolder()
	return Workspace:FindFirstChild("Entities")
end

local function getHealth(model)
	local hp = model:GetAttribute("Health")
	if type(hp) == "number" then
		return hp, math.max(1, tonumber(model:GetAttribute("MaxHealth")) or 100)
	end
	local hum = model:FindFirstChildOfClass("Humanoid")
	return (hum and hum.Health) or 0, (hum and math.max(1, hum.MaxHealth)) or 100
end

local function isBot(model)
	local flag = model:GetAttribute("Bot")
	if flag ~= nil then return flag == true end
	local folder = entityFolder()
	return folder ~= nil
		and model.Parent == folder
		and model:GetAttribute("OwnerUserId") == nil
		and model.Name:match("__Bot$") ~= nil
end

local function ownerOf(model)
	local id = model:GetAttribute("OwnerUserId")
	if type(id) == "number" then
		return Players:GetPlayerByUserId(id)
	end
	return Players:GetPlayerFromCharacter(model)
end

local function isAlive(model)
	if not model or not model.Parent or not model:IsA("Model") then return false end
	if model:GetAttribute("Alive") == false then return false end
	if model:GetAttribute("KillPredicted") == true then return false end
	if model:GetAttribute("MenuCharacter") or model:GetAttribute("LobbyCharacter") then return false end
	if model:GetAttribute("TestEntity") or model:GetAttribute("StaticTarget") then return false end
	local hp, maxHp = getHealth(model)
	if hp <= 0 then return false end
	return true
end

local function getModels()
	local list, seen = {}, {}
	local folder = entityFolder()

	local function add(model)
		if not model or seen[model] or not model:IsA("Model") then return end
		seen[model] = true
		if model:GetAttribute("TestEntity") or model:GetAttribute("StaticTarget") then return end
		list[#list + 1] = model
	end

	if folder then
		for _, model in ipairs(folder:GetChildren()) do add(model) end
	else
		for _, plr in ipairs(Players:GetPlayers()) do add(plr.Character) end
		local mobs = Workspace:FindFirstChild("Mobs")
		if mobs then
			for _, model in ipairs(mobs:GetChildren()) do add(model) end
		end
	end
	return list
end

local modelCache, modelCacheTime = {}, -1e9
local function refreshModels(force)
	local now = os.clock()
	if not force and now - modelCacheTime < 0.4 then return modelCache end
	modelCacheTime = now
	modelCache = getModels()
	return modelCache
end

local function localCharacter()
	local models = refreshModels(false)
	local best
	for _, model in ipairs(models) do
		if model:GetAttribute("OwnerUserId") == LocalPlayer.UserId then
			if not best or isAlive(model) then best = model end
			if isAlive(model) then break end
		end
	end
	return best or LocalPlayer.Character
end

local function isEnemy(model)
	if not model or model == localCharacter() then return false end
	if not isAlive(model) then return false end
	if ownerOf(model) == LocalPlayer then return false end
	if model:FindFirstChildOfClass("ForceField") then return false end

	local bot = isBot(model)
	if bot and not CFG.includeBots then return false end
	if (not bot) and CFG.onlyBots then return false end

	local me = localCharacter()
	if CFG.teamCheck and me then
		local myTeam = me:GetAttribute("Team")
		local theirTeam = model:GetAttribute("Team")
		if myTeam ~= nil and myTeam ~= -1 and myTeam == theirTeam then return false end
	end

	if me then
		local duel = me:GetAttribute("DuelID")
		if duel ~= nil and duel ~= model:GetAttribute("DuelID") then return false end
	end
	return true
end

local function partOf(model, preferHead)
	if preferHead then
		local head = model:FindFirstChild("HeadHB") or model:FindFirstChild("Head")
		if head then return head end
	end
	return model:FindFirstChild("UpperTorso")
		or model:FindFirstChild("Torso")
		or model:FindFirstChild("HumanoidRootPart")
		or model:FindFirstChild("Main")
		or model.PrimaryPart
end

local function aimPoint(model, preferHead)
	local part = partOf(model, preferHead)
	if part then return part.Position end
	local ok, cf = pcall(function() return model:GetBoundingBox() end)
	if ok and cf then return cf.Position end
	return nil
end

local function displayName(model)
	local owner = ownerOf(model)
	if owner then return owner.DisplayName end
	return (model.Name:gsub("__Bot$", "")) .. ((isBot(model)) and " [BOT]" or "")
end

--//============================================================
--// Config
--//============================================================
CFG = {
	-- aim
	silentAim      = false,
	aimKey         = "Right Mouse Button",
	aimFov         = 160,
	aimRange       = 500,
	silentChance   = 100,
	headChance     = 70,
	wallCheck      = false,
	includeBots    = true,
	onlyBots       = false,
	teamCheck      = true,
	fovCircle      = false,
	cameraAim      = false,
	cameraSmooth   = 12,
	triggerbot     = false,
	triggerHold    = true,
	autoFire       = false,
	autoReload     = false,
	reloadAt       = 25,
	noRecoil       = false,
	noSpread       = false,
	-- rage bot
	rageEnabled    = false,
	rageAlways     = true,
	rageMode       = "Silent",
	rageFov        = 360,
	rageRange      = 1000,
	ragePart       = "Head",
	rageSmooth     = 0,
	rageAutoFire   = true,
	rageWallCheck  = true,
	ragePrediction = 0,
	rageFireDelay  = 0.03,
	rageSpin       = true,
	rageSpinSpeed  = 6,
	-- weapon abuse
	infiniteAmmo   = false,
	fastFire       = false,
	fireDelay      = 0.04,
	-- esp
	espEnabled     = false,
	espBox         = true,
	espName        = true,
	espHealth      = true,
	espDistance    = true,
	espTracer      = false,
	espChams       = false,
	espHeadDot     = false,
	espColor       = Color3.fromRGB(255, 70, 70),
	chamsColor     = Color3.fromRGB(255, 70, 70),
	-- player
	walkEnabled    = false,
	walkSpeed      = 22,
	jumpEnabled    = false,
	jumpPower      = 60,
	infiniteJump   = false,
	flyEnabled     = false,
	flySpeed       = 90,
	antiAfk        = false,
	-- visual
	fovChanger     = false,
	fovValue       = 90,
	fullbright     = false,
	removeFog      = false,
	removeSky      = false,
	removeParticles= false,
	rainbowBullets = false,
	muzzleBoost    = false,
	-- misc
	showStats      = false,
	-- unlock
	unlockWeapons  = false,
	unlockIcons    = false,
	unlockVFX      = false,
	unlockAbilities= false,
	unlockPassives = false,
	-- event
	autoWeekly     = false,
	autoSpecial    = false,
	autoClassic    = false,
	autoBattlepass = false,
	autoSpin       = false,
	eventInterval  = 5,
}

--//============================================================
--// UI library (Obsidian) + fallback
--//============================================================
local Util = { frames = {} }

function Util.windowSize()
	local viewport = (Workspace.CurrentCamera and Workspace.CurrentCamera.ViewportSize) or Vector2.new(1280, 720)
	local width = math.max(480, math.min(700, math.floor(viewport.X - 80)))
	local height = math.max(360, math.min(600, math.floor(viewport.Y - 120)))
	return UDim2.fromOffset(width, height)
end
local LIBRARY_SOURCES = {
	"https://raw.githubusercontent.com/isaacdragneel79/KiranaV1/main/l5x0q.lua",
	"https://raw.githubusercontent.com/deividcomsono/Obsidian/refs/heads/main/Library.lua",
	"https://cdn.jsdelivr.net/gh/deividcomsono/Obsidian@main/Library.lua",
	"https://raw.githubusercontent.com/bcba06887-dotcom/Obsidian/main/Library.lua",
	"https://cdn.jsdelivr.net/gh/bcba06887-dotcom/Obsidian@main/Library.lua",
	"https://raw.githubusercontent.com/7f2qkfjnkh-sketch/Obsidian-UI/main/Library.lua",
	"https://raw.githubusercontent.com/Unwalker1337/Obsidian/main/Library.lua",
}

local function fetchSource(url)
	local ok, body = pcall(function() return game:HttpGet(url, true) end)
	if ok and type(body) == "string" and #body > 2000 then return body end
	return nil
end

local function loadObsidian()
	for _, url in ipairs(LIBRARY_SOURCES) do
		local body = fetchSource(url)
		if body then
			local chunk = loadstring(body)
			if chunk then
				local ok, lib = pcall(chunk)
				if ok and type(lib) == "table"
					and type(lib.CreateWindow) == "function"
					and type(lib.Notify) == "function" then
					return lib, url
				end
			end
		end
	end
	return nil
end

-- Minimal Linoria-shaped fallback so the script still works if GitHub is blocked.
local function buildFallback()
	local pg = LocalPlayer:FindFirstChild("PlayerGui") or LocalPlayer:WaitForChild("PlayerGui")

	local function new(class, props, parent)
		local obj = Instance.new(class)
		for k, v in pairs(props or {}) do
			pcall(function() obj[k] = v end)
		end
		obj.Parent = parent
		return obj
	end

	local gui = new("ScreenGui", {
		Name = "NovaFallback",
		ResetOnSpawn = false,
		IgnoreGuiInset = true,
		DisplayOrder = 250,
	}, pg)

	local vp = (Workspace.CurrentCamera and Workspace.CurrentCamera.ViewportSize) or Vector2.new(1280, 720)
	local winW = math.max(420, math.min(620, math.floor(vp.X - 60)))
	local winH = math.max(320, math.min(520, math.floor(vp.Y - 90)))
	local window = new("Frame", {
		Size = UDim2.fromOffset(winW, winH),
		Position = UDim2.new(0.5, -math.floor(winW / 2), 0.5, -math.floor(winH / 2)),
		BackgroundColor3 = Color3.fromRGB(17, 17, 21),
		BorderSizePixel = 0,
		Active = true,
		Draggable = true,
	}, gui)
	new("UICorner", { CornerRadius = UDim.new(0, 6) }, window)

	new("TextLabel", {
		Size = UDim2.new(1, 0, 0, 34),
		BackgroundColor3 = Color3.fromRGB(26, 26, 32),
		BorderSizePixel = 0,
		Text = "  " .. SCRIPT_NAME,
		TextColor3 = Color3.fromRGB(235, 235, 245),
		TextXAlignment = Enum.TextXAlignment.Left,
		Font = Enum.Font.GothamBold,
		TextSize = 14,
	}, window)

	local tabBar = new("Frame", {
		Size = UDim2.new(0, 118, 1, -34),
		Position = UDim2.new(0, 0, 0, 34),
		BackgroundColor3 = Color3.fromRGB(21, 21, 26),
		BorderSizePixel = 0,
	}, window)

	local pageHost = new("Frame", {
		Size = UDim2.new(1, -118, 1, -34),
		Position = UDim2.new(0, 118, 0, 34),
		BackgroundColor3 = Color3.fromRGB(17, 17, 21),
		BorderSizePixel = 0,
	}, window)

	local pages = {}
	local toggleButton = new("TextButton", {
		Size = UDim2.new(1, -12, 0, 26),
		Position = UDim2.new(0, 6, 0, 6),
		BackgroundColor3 = Color3.fromRGB(33, 33, 41),
		Text = "UI (Insert)",
		TextColor3 = Color3.fromRGB(225, 225, 235),
		Font = Enum.Font.Gotham,
		TextSize = 13,
		BorderSizePixel = 0,
	}, gui)
	toggleButton.Position = UDim2.new(0, 10, 0, 10)
	toggleButton.Size = UDim2.fromOffset(110, 26)
	toggleButton.MouseButton1Click:Connect(function()
		window.Visible = not window.Visible
	end)

	UserInputService.InputBegan:Connect(function(input, gp)
		if gp then return end
		if not gui.Parent then return end
		if UserInputService:GetFocusedTextBox() then return end
		if input.KeyCode == Enum.KeyCode.Insert or input.KeyCode == Enum.KeyCode.RightShift then
			window.Visible = not window.Visible
		end
	end)

	local Library = { Options = {}, Toggles = {} }
	Library.RootFrame = window
	Library.RootGui = gui

	function Library:Unload()
		pcall(function() gui:Destroy() end)
	end

	-- Hide/show from the Insert key as well as the on-screen button.
	function Library:Toggle(value)
		if type(value) == "boolean" then
			window.Visible = value
		else
			window.Visible = not window.Visible
		end
	end

	function Library:CreateWindow()
		return {
			AddTab = function(_, name)
				local page = new("ScrollingFrame", {
					Name = name,
					Size = UDim2.fromScale(1, 1),
					BackgroundTransparency = 1,
					BorderSizePixel = 0,
					CanvasSize = UDim2.new(),
					AutomaticCanvasSize = Enum.AutomaticSize.Y,
					ScrollBarThickness = 4,
					Visible = false,
				}, pageHost)
				page:SetAttribute("NovaTab", true)
				Util.frames[#Util.frames + 1] = page
				new("UIListLayout", {
					Padding = UDim.new(0, 6),
					SortOrder = Enum.SortOrder.LayoutOrder,
				}, page)
				new("UIPadding", {
					PaddingTop = UDim.new(0, 6),
					PaddingBottom = UDim.new(0, 12),
					PaddingLeft = UDim.new(0, 8),
					PaddingRight = UDim.new(0, 8),
				}, page)

				local button = new("TextButton", {
					Size = UDim2.new(1, -12, 0, 28),
					Position = UDim2.new(0, 6, 0, 6 + (#pages) * 30),
					BackgroundColor3 = Color3.fromRGB(31, 31, 38),
					Text = name,
					TextColor3 = Color3.fromRGB(225, 225, 235),
					Font = Enum.Font.Gotham,
					TextSize = 13,
					BorderSizePixel = 0,
				}, tabBar)

				pages[#pages + 1] = page

				local function show()
					for _, p in ipairs(pages) do p.Visible = false end
					page.Visible = true
					for _, b in ipairs(tabBar:GetChildren()) do
						if b:IsA("TextButton") then
							b.BackgroundColor3 = (b.Text == name) and Color3.fromRGB(48, 48, 60) or Color3.fromRGB(31, 31, 38)
						end
					end
				end
				button.MouseButton1Click:Connect(show)
				if #pages == 1 then show() end

				local function makeGroupbox(side)
					local box = new("Frame", {
						Size = UDim2.new(1, 0, 0, 0),
						AutomaticSize = Enum.AutomaticSize.Y,
						BackgroundColor3 = Color3.fromRGB(22, 22, 28),
						BorderSizePixel = 0,
					}, page)
					new("UICorner", { CornerRadius = UDim.new(0, 5) }, box)
					new("UIListLayout", { Padding = UDim.new(0, 4), SortOrder = Enum.SortOrder.LayoutOrder }, box)
					new("UIPadding", {
						PaddingTop = UDim.new(0, 6),
						PaddingBottom = UDim.new(0, 6),
						PaddingLeft = UDim.new(0, 8),
						PaddingRight = UDim.new(0, 8),
					}, box)
					new("TextLabel", {
						Size = UDim2.new(1, 0, 0, 18),
						BackgroundTransparency = 1,
						Text = (side == 2) and "" or "",
						TextColor3 = Color3.fromRGB(180, 180, 200),
						Font = Enum.Font.GothamBold,
						TextSize = 12,
						TextXAlignment = Enum.TextXAlignment.Left,
					}, box)
					return box
				end

				local tab = {}
				function tab:AddLeftGroupbox(name)
					local box = makeGroupbox(1)
					box.LayoutOrder = (#box.Parent:GetChildren())
					local title = box:FindFirstChildOfClass("TextLabel")
					if title then title.Text = name end
					return makeGroup(box)
				end
				function tab:AddRightGroupbox(name)
					return self:AddLeftGroupbox(name)
				end
				function tab:AddGroupbox(name)
					return self:AddLeftGroupbox(name)
				end
				return tab
			end,
		}
	end

	function Library:Notify(info)
		local text = (type(info) == "table" and (info.Title or "") .. " " .. (info.Description or "")) or tostring(info)
		print("[" .. SCRIPT_NAME .. "] " .. tostring(text))
	end

	-- group box helpers
	function makeGroup(box)
		local group = {}

		local function row(height)
			return new("Frame", {
				Size = UDim2.new(1, 0, 0, height),
				BackgroundTransparency = 1,
			}, box)
		end

		function group:AddLabel(text)
			local label = new("TextLabel", {
				Size = UDim2.new(1, 0, 0, 16),
				BackgroundTransparency = 1,
				Text = (type(text) == "table" and text.Text) or tostring(text),
				TextWrapped = type(text) == "table" and text.DoesWrap or false,
				TextColor3 = Color3.fromRGB(205, 205, 220),
				Font = Enum.Font.Gotham,
				TextSize = 12,
				TextXAlignment = Enum.TextXAlignment.Left,
			}, box)
			label.AddKeyPicker = function(_, idx, info)
				local obj = { Value = info and info.Default }
				Library.Options[idx] = obj
				return obj
			end

			label.AddColorPicker = function(_, idx, info)
				local obj = { Value = info and info.Default or Color3.new(1, 1, 1) }
				label.Text = label.Text .. "  [click to cycle]"
				label:SetAttribute("NovaColorCycle", true)
				label.InputBegan:Connect(function(input)
					if input.UserInputType ~= Enum.UserInputType.MouseButton1 then return end
					local hue = (obj.Value:ToHSV() + 0.13) % 1
					obj.Value = Color3.fromHSV(hue, 1, 1)
					label.TextColor3 = obj.Value
					if type(info.Callback) == "function" then info.Callback(obj.Value) end
				end)
				Library.Options[idx] = obj
				return obj
			end
			return label
		end

		function group:AddButton(...)
			local info, extra = ...
			local text, func
			if type(info) == "table" then
				text, func = info.Text, info.Func or info.Callback
			else
				text, func = tostring(info), extra
			end
			local btn = new("TextButton", {
				Size = UDim2.new(1, 0, 0, 26),
				BackgroundColor3 = Color3.fromRGB(36, 36, 46),
				Text = text or "Button",
				TextColor3 = Color3.fromRGB(230, 230, 240),
				Font = Enum.Font.Gotham,
				TextSize = 13,
				BorderSizePixel = 0,
			}, box)
			new("UICorner", { CornerRadius = UDim.new(0, 4) }, btn)
			btn.MouseButton1Click:Connect(function()
				if type(func) == "function" then
					local ok, err = pcall(func)
					if not ok then warn("[" .. SCRIPT_NAME .. "] " .. tostring(err)) end
				end
			end)
			return btn
		end

		function group:AddToggle(idx, info)
			local holder = new("TextButton", {
				Size = UDim2.new(1, 0, 0, 26),
				BackgroundColor3 = Color3.fromRGB(28, 28, 36),
				Text = "",
				BorderSizePixel = 0,
			}, box)
			new("UICorner", { CornerRadius = UDim.new(0, 4) }, holder)
			new("TextLabel", {
				Size = UDim2.new(1, -46, 1, 0),
				Position = UDim2.new(0, 8, 0, 0),
				BackgroundTransparency = 1,
				Text = info.Text or idx,
				TextColor3 = Color3.fromRGB(225, 225, 235),
				Font = Enum.Font.Gotham,
				TextSize = 13,
				TextXAlignment = Enum.TextXAlignment.Left,
			}, holder)
			local knob = new("Frame", {
				Size = UDim2.fromOffset(28, 14),
				Position = UDim2.new(1, -36, 0.5, -7),
				BackgroundColor3 = Color3.fromRGB(55, 55, 68),
				BorderSizePixel = 0,
			}, holder)
			new("UICorner", { CornerRadius = UDim.new(1, 0) }, knob)

			local obj = { Value = info.Default == true }
			local function render()
				knob.BackgroundColor3 = obj.Value and Color3.fromRGB(120, 90, 255) or Color3.fromRGB(55, 55, 68)
			end
			render()
			holder.MouseButton1Click:Connect(function()
				obj.Value = not obj.Value
				render()
				if type(info.Callback) then info.Callback(obj.Value) end
			end)
			Library.Toggles[idx] = obj
			return obj
		end

		function group:AddSlider(idx, info)
			local holder = new("Frame", {
				Size = UDim2.new(1, 0, 0, 40),
				BackgroundColor3 = Color3.fromRGB(28, 28, 36),
				BorderSizePixel = 0,
			}, box)
			new("UICorner", { CornerRadius = UDim.new(0, 4) }, holder)
			local caption = new("TextLabel", {
				Size = UDim2.new(1, -16, 0, 18),
				Position = UDim2.new(0, 8, 0, 2),
				BackgroundTransparency = 1,
				Text = (info.Text or idx) .. ": " .. tostring(info.Default),
				TextColor3 = Color3.fromRGB(225, 225, 235),
				Font = Enum.Font.Gotham,
				TextSize = 12,
				TextXAlignment = Enum.TextXAlignment.Left,
			}, holder)
			local bar = new("TextButton", {
				Size = UDim2.new(1, -16, 0, 8),
				Position = UDim2.new(0, 8, 1, -14),
				BackgroundColor3 = Color3.fromRGB(48, 48, 60),
				Text = "",
				BorderSizePixel = 0,
			}, holder)
			local fill = new("Frame", {
				Size = UDim2.new(0.5, 0, 1, 0),
				BackgroundColor3 = Color3.fromRGB(120, 90, 255),
				BorderSizePixel = 0,
			}, bar)

			local obj = { Value = tonumber(info.Default) or info.Min }
			local minVal, maxVal = tonumber(info.Min) or 0, tonumber(info.Max) or 100

			local function apply(value)
				value = clamp(tonumber(value) or minVal, minVal, maxVal)
				if info.Rounding and info.Rounding > 0 then value = round(value, info.Rounding) end
				obj.Value = value
				local alpha = (maxVal > minVal) and ((value - minVal) / (maxVal - minVal)) or 0
				fill.Size = UDim2.new(alpha, 0, 1, 0)
				caption.Text = (info.Text or idx) .. ": " .. tostring(value)
				if type(info.Callback) == "function" then info.Callback(value) end
			end

			local function fromX(x)
				local abs = bar.AbsolutePosition.X
				local width = math.max(bar.AbsoluteSize.X, 1)
				apply(minVal + clamp((x - abs) / width, 0, 1) * (maxVal - minVal))
			end

			local dragging = false
			bar.InputBegan:Connect(function(input)
				if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
					dragging = true
					fromX(input.Position.X)
				end
			end)
			UserInputService.InputChanged:Connect(function(input)
				if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
					fromX(input.Position.X)
				end
			end)
			UserInputService.InputEnded:Connect(function(input)
				if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
					dragging = false
				end
			end)

			apply(obj.Value)
			Library.Options[idx] = obj
			return obj
		end

		function group:AddDropdown(idx, info)
			local values = {}
			for _, v in ipairs(info.Values or {}) do values[#values + 1] = v end
			local index = 1
			if info.Default ~= nil then
				for i, v in ipairs(values) do
					if v == info.Default then index = i break end
				end
			end
			local holder = new("TextButton", {
				Size = UDim2.new(1, 0, 0, 26),
				BackgroundColor3 = Color3.fromRGB(28, 28, 36),
				Text = "",
				BorderSizePixel = 0,
			}, box)
			new("UICorner", { CornerRadius = UDim.new(0, 4) }, holder)
			local label = new("TextLabel", {
				Size = UDim2.new(1, -16, 1, 0),
				Position = UDim2.new(0, 8, 0, 0),
				BackgroundTransparency = 1,
				Text = (info.Text or idx) .. ": " .. tostring(values[index]),
				TextColor3 = Color3.fromRGB(225, 225, 235),
				Font = Enum.Font.Gotham,
				TextSize = 12,
				TextXAlignment = Enum.TextXAlignment.Left,
			}, holder)
			local obj = { Value = values[index], Values = values }
			holder.MouseButton1Click:Connect(function()
				if #values == 0 then return end
				index = index % #values + 1
				obj.Value = values[index]
				label.Text = (info.Text or idx) .. ": " .. tostring(obj.Value)
				if type(info.Callback) == "function" then info.Callback(obj.Value) end
			end)
			Library.Options[idx] = obj
			return obj
		end

		function group:AddInput(idx, info)
			local box2 = new("TextBox", {
				Size = UDim2.new(1, 0, 0, 26),
				BackgroundColor3 = Color3.fromRGB(28, 28, 36),
				Text = info.Default or "",
				PlaceholderText = info.Text or "",
				PlaceholderColor3 = Color3.fromRGB(150, 150, 165),
				TextColor3 = Color3.fromRGB(225, 225, 235),
				Font = Enum.Font.Gotham,
				TextSize = 12,
				ClearTextOnFocus = false,
				BorderSizePixel = 0,
			}, box)
			local obj = { Value = info.Default or "" }
			box2.FocusLost:Connect(function()
				obj.Value = box2.Text
				if type(info.Callback) == "function" then info.Callback(obj.Value) end
			end)
			Library.Options[idx] = obj
			return obj
		end

		function group:AddColorPicker(idx, info)
			local obj = { Value = info.Default or Color3.new(1, 1, 1) }
			local btn = group:AddButton({ Text = (info.Text or idx) .. " color", Func = function() end })
			btn.MouseButton1Click:Connect(function()
				local hue = math.random()
				obj.Value = Color3.fromHSV(hue, 1, 1)
				btn.BackgroundColor3 = obj.Value
				if type(info.Callback) == "function" then info.Callback(obj.Value) end
			end)
			btn.BackgroundColor3 = obj.Value
			Library.Options[idx] = obj
			return obj
		end

		function group:AddDivider(text)
			new("TextLabel", {
				Size = UDim2.new(1, 0, 0, 16),
				BackgroundTransparency = 1,
				Text = tostring(text or ""),
				TextColor3 = Color3.fromRGB(150, 150, 170),
				Font = Enum.Font.GothamBold,
				TextSize = 11,
				TextXAlignment = Enum.TextXAlignment.Left,
			}, box)
		end

		return group
	end

	return Library, "fallback"
end

local Library, librarySource = loadObsidian()
if not Library then
	Library, librarySource = buildFallback()
end

pcall(function()
	Library.ToggleKeybind = Enum.KeyCode.Insert
	Library.ShowToggleFrameInKeybinds = true
	Library.NotifyOnError = false
end)

local function notify(description, title)
	pcall(function()
		Library:Notify({
			Title = title or SCRIPT_NAME,
			Description = description,
			Time = 4,
		})
	end)
end

--//============================================================
--// Window / tabs
--//============================================================
local Window = Library:CreateWindow({
	Title = SCRIPT_NAME,
	Footer = "v" .. SCRIPT_VERSION,
	Icon = 95816097006870,
	NotifySide = "Right",
	ShowCustomCursor = true,
	ToggleKeybind = Enum.KeyCode.Insert,
	Size = Util.windowSize and Util.windowSize() or UDim2.fromOffset(620, 520),
})

local Tabs = {
	Combat = Window:AddTab("Combat", "crosshair"),
	ESP    = Window:AddTab("ESP", "eye"),
	Player = Window:AddTab("Player", "user"),
	Visual = Window:AddTab("Visual", "palette"),
	Misc   = Window:AddTab("Misc", "settings"),
	Unlock = Window:AddTab("Unlock", "lock-open"),
	Event  = Window:AddTab("Event", "calendar"),
}

local function toggleOf(group, idx, text, default, callback)
	local value = default
	return group:AddToggle(idx, {
		Text = text,
		Default = default,
		Callback = function(state)
			value = state
			if type(callback) == "function" then
				local ok, err = pcall(callback, state)
				if not ok then warn("[" .. SCRIPT_NAME .. "] " .. tostring(err)) end
			end
		end,
	})
end

local function sliderOf(group, idx, text, minValue, maxValue, default, rounding, callback)
	return group:AddSlider(idx, {
		Text = text,
		Min = minValue,
		Max = maxValue,
		Default = default,
		Rounding = rounding or 1,
		Callback = function(value)
			if type(callback) == "function" then
				local ok, err = pcall(callback, value)
				if not ok then warn("[" .. SCRIPT_NAME .. "] " .. tostring(err)) end
			end
		end,
	})
end

CFG.cameraFov = 220
CFG.cameraRange = 500

--//============================================================
--// Combat: targeting core
--//============================================================
local aimState = { target = nil, part = nil, point = nil }
local heldAimKey = false

local AIM_KEY_NAMES = {
	"Always",
	"Right Mouse Button",
	"Left Mouse Button",
	"Shift",
	"Q",
	"E",
	"C",
}

local function matchesAimKey(input)
	local key = CFG.aimKey
	if key == "Always" then return false end
	if key == "Right Mouse Button" then
		return input.UserInputType == Enum.UserInputType.MouseButton2
	end
	if key == "Left Mouse Button" then
		return input.UserInputType == Enum.UserInputType.MouseButton1
	end
	local ok, match = pcall(function()
		return input.KeyCode ~= Enum.KeyCode.Unknown and input.KeyCode.Name == key
	end)
	if ok and match then return true end
	if key == "Shift" then
		return input.KeyCode == Enum.KeyCode.LeftShift or input.KeyCode == Enum.KeyCode.RightShift
	end
	return false
end

local function aimKeyActive()
	if CFG.aimKey == "Always" then return true end
	return heldAimKey
end

local function rageActive()
	if not CFG.rageEnabled then return false end
	if CFG.rageAlways then return true end
	return heldAimKey or CFG.aimKey == "Always"
end

UserInputService.InputBegan:Connect(function(input, gameProcessed)
	if gameProcessed then return end
	if matchesAimKey(input) then heldAimKey = true end
end)

UserInputService.InputEnded:Connect(function(input)
	if matchesAimKey(input) then heldAimKey = false end
end)

UserInputService.WindowFocusReleased:Connect(function()
	heldAimKey = false
end)

local function raycastParams()
	local params = RaycastParams.new()
	pcall(function() params.FilterType = Enum.RaycastFilterType.Exclude end)
	pcall(function() params.FilterType = Enum.RaycastFilterType.Blacklist end)
	params.IgnoreWater = true
	local list = {}
	local models = refreshModels(false)
	for i = 1, #models do list[#list + 1] = models[i] end
	local ignore = Workspace:FindFirstChild("IgnoreThese")
	if ignore then list[#list + 1] = ignore end
	if Camera then list[#list + 1] = Camera end
	params.FilterDescendantsInstances = list
	return params
end

local function visible(point, origin, force)
	if not (force or CFG.wallCheck) then return true end
	local hit = Workspace:Raycast(origin, point - origin, raycastParams())
	return hit == nil
end

local function pickTarget(radius, maxDist, preferHead)
	local cam = Workspace.CurrentCamera
	if not cam then return nil end
	local center = cam.ViewportSize / 2
	local best, bestPart, bestPoint, bestOffset = nil, nil, nil, math.huge
	local models = refreshModels(false)

	for i = 1, #models do
		local model = models[i]
		if isEnemy(model) then
			local point = aimPoint(model, preferHead)
			if point then
				local distance = (point - cam.CFrame.Position).Magnitude
				if distance <= maxDist and visible(point, cam.CFrame.Position) then
					local screen, onScreen = cam:WorldToViewportPoint(point)
					if onScreen and screen.Z > 0 then
						local offset = (Vector2.new(screen.X, screen.Y) - center).Magnitude
						if offset <= radius and offset < bestOffset then
							best, bestPart, bestPoint, bestOffset = model, partOf(model, preferHead), point, offset
						end
					end
				end
			end
		end
	end
	return best, bestPart, bestPoint
end

local function partByName(model, name)
	if not model then return nil end
	if name == "Head" then
		return model:FindFirstChild("HeadHB") or model:FindFirstChild("Head")
	end
	if name == "UpperTorso" then
		return model:FindFirstChild("UpperTorso") or model:FindFirstChild("Torso") or model:FindFirstChild("HumanoidRootPart")
	end
	if name == "Torso" then
		return model:FindFirstChild("Torso") or model:FindFirstChild("UpperTorso") or model:FindFirstChild("HumanoidRootPart")
	end
	if name == "Random" then
		local list = {}
		local names = { "HeadHB", "Head", "UpperTorso", "Torso", "HumanoidRootPart", "Main" }
		for i = 1, #names do
			local part = model:FindFirstChild(names[i])
			if part then list[#list + 1] = part end
		end
		if #list == 0 then return nil end
		return list[math.random(1, #list)]
	end
	return partOf(model, true)
end

--//============================================================
--// Rage engine: Entity module pipeline with part fallback
--//============================================================
local Rage = {}
do
local rageModules = {
	folder = nil,
	shot = nil,
	hitboxes = nil,
	render = nil,
	prediction = nil,
	trace = nil,
	codec = nil,
	config = nil,
	tickRate = 60,
	stamp = -1e9,
}

local function entityModuleIn(folder, name)
	if not folder then return nil end
	return moduleOf(folder:FindFirstChild(name))
end

local function refreshRageModules(force)
	local folder = ReplicatedStorage:FindFirstChild("Entity")
	local now = os.clock()
	if not force and folder == rageModules.folder and (now - rageModules.stamp) < 1 then
		return rageModules
	end
	rageModules.folder = folder
	rageModules.stamp = now
	rageModules.shot = entityModuleIn(folder, "ShotClient")
	rageModules.hitboxes = entityModuleIn(folder, "Hitboxes")
	rageModules.render = entityModuleIn(folder, "EntityRender")
	rageModules.prediction = entityModuleIn(folder, "EntityPrediction")
	rageModules.trace = entityModuleIn(folder, "ShotTrace")
	rageModules.codec = entityModuleIn(folder, "EntityCodec")
	rageModules.config = entityModuleIn(folder, "EntityConfig")
	local rate = tonumber(rageModules.config and rageModules.config.TICK_RATE)
	rageModules.tickRate = (rate and rate > 0) and rate or 60
	return rageModules
end

local function moduleCall(mod, name, ...)
	if type(mod) ~= "table" or type(mod[name]) ~= "function" then return nil end
	local ok, result = pcall(mod[name], mod, ...)
	if ok then return result end
	return nil
end

local function isVector3(value)
	if type(value) ~= "userdata" and type(value) ~= "table" then return false end
	local ok = pcall(function() return value.X + value.Y + value.Z end)
	return ok
end

local function poseModelOf(pose)
	if type(pose) ~= "table" then return nil end
	return pose.Model or pose.model
end

local function posePositionOf(pose, model)
	if type(pose) == "table" then
		local pos = pose.Pos or pose.Position
		if isVector3(pos) then return pos end
	end
	local part = model and partOf(model, false)
	return part and part.Position or nil
end

local function boxPositionOf(box)
	if type(box) ~= "table" then return nil end
	local cf = box.CFrame or box.cframe
	if cf ~= nil then
		local ok, pos = pcall(function() return cf.Position end)
		if ok and isVector3(pos) then return pos end
	end
	local pos = box.Position or box.pos
	if isVector3(pos) then return pos end
	return nil
end

local function withinRageFov(cam, point)
	if CFG.rageFov >= 360 then return true end
	if not cam then return false end
	local screen, onScreen = cam:WorldToViewportPoint(point)
	if not onScreen or screen.Z <= 0 then return false end
	local center = cam.ViewportSize / 2
	return (Vector2.new(screen.X, screen.Y) - center).Magnitude <= CFG.rageFov
end

local function rageOriginPoses()
	local modules = refreshRageModules(false)
	local origin = moduleCall(modules.shot, "Origin")
	local poses = moduleCall(modules.shot, "GetPoses")
	if not isVector3(origin) then
		local cam = Workspace.CurrentCamera
		origin = cam and cam.CFrame.Position or nil
	end
	return origin, poses, modules
end

local function pickRageTargetLegacy(origin, maxDist, partName)
	local cam = Workspace.CurrentCamera
	if not cam or not origin then return nil end
	local best, bestPart, bestPoint, bestScore = nil, nil, nil, math.huge
	local models = refreshModels(false)

	for i = 1, #models do
		local model = models[i]
		if isEnemy(model) then
			local part = partByName(model, partName)
			if part then
				local point = part.Position
				if CFG.ragePrediction > 0 then
					local okVel, velocity = pcall(function() return part.AssemblyLinearVelocity end)
					if okVel and isVector3(velocity) then
						point = point + velocity * CFG.ragePrediction
					end
				end
				local distance = (point - origin).Magnitude
				if distance <= maxDist and withinRageFov(cam, point) then
					local clear = (not CFG.rageWallCheck) or visible(point, origin, true)
					if clear then
						local score = distance
						if CFG.rageFov < 360 then
							local screen, onScreen = cam:WorldToViewportPoint(point)
							if onScreen and screen.Z > 0 then
								score = (Vector2.new(screen.X, screen.Y) - cam.ViewportSize / 2).Magnitude
							end
						end
						if score < bestScore then
							best, bestPart, bestPoint, bestScore = model, part, point, score
						end
					end
				end
			end
		end
	end
	return best, bestPart, bestPoint
end

local rageCursor = 0
local rageBoxBuffer = {}

local function ragePickModules(origin, maxDist, poses, ignore, settings, tool, partName)
	local modules = refreshRageModules(false)
	local hitboxes = modules.hitboxes
	local trace = modules.trace
	if not origin or not hitboxes or not trace then return nil end
	if type(hitboxes.GetBoxes) ~= "function" or type(trace.Hitscan) ~= "function" then return nil end

	if type(poses) ~= "table" then poses = moduleCall(modules.shot, "GetPoses") end
	if type(poses) ~= "table" then return nil end
	if type(ignore) ~= "table" then ignore = moduleCall(modules.shot, "Ignore") end
	if type(ignore) ~= "table" then ignore = {} end

	local cap = math.min(
		CFG.rageRange,
		tonumber(maxDist) or math.huge,
		tonumber(settings and settings.MaxDist) or tonumber(trace.DEFAULT_MAX_DIST) or CFG.rageRange
	)

	local candidates = {}
	for _, pose in ipairs(poses) do
		local model = poseModelOf(pose)
		if model and not ignore[model] and isEnemy(model) then
			local position = posePositionOf(pose, model)
			if position then
				local distance = (position - origin).Magnitude
				if distance <= cap + (tonumber(pose.Radius) or 5) then
					candidates[#candidates + 1] = { pose = pose, model = model, distance = distance }
				end
			end
		end
	end
	if #candidates == 0 then return nil end
	table.sort(candidates, function(a, b) return a.distance < b.distance end)

	local startIndex = rageCursor % #candidates + 1
	if aimState.target then
		for index, candidate in ipairs(candidates) do
			if candidate.model == aimState.target then
				startIndex = index
				break
			end
		end
	end

	local exclude = moduleCall(modules.shot, "Exclude")
	local params
	if type(trace.Params) == "function" then
		local ok, result = pcall(trace.Params, exclude)
		if ok then params = result end
	end

	local cam = Workspace.CurrentCamera
	local limit = math.min(5, #candidates)
	for step = 0, limit - 1 do
		local index = (startIndex - 1 + step) % #candidates + 1
		local candidate = candidates[index]
		rageBoxBuffer = {}
		local okBoxes, boxes = pcall(hitboxes.GetBoxes, hitboxes, candidate.pose, rageBoxBuffer)
		if okBoxes and type(boxes) == "table" then
			for _, box in ipairs(boxes) do
				local zone = type(box) == "table" and (box.Zone or box.zone) or nil
				local zoneOk = true
				if partName == "Head" and zone ~= nil and zone ~= "Head" then zoneOk = false end
				if (partName == "Torso" or partName == "UpperTorso") and zone == "Head" then zoneOk = false end
				local point = zoneOk and boxPositionOf(box) or nil
				if point then
					local delta = point - origin
					local magnitude = delta.Magnitude
					if magnitude >= 0.01 and magnitude <= cap and withinRageFov(cam, point) then
						local ignoreCopy = {}
						for model, value in pairs(ignore) do ignoreCopy[model] = value end
						local okHit, result = pcall(
							trace.Hitscan,
							LocalPlayer,
							origin,
							delta.Unit,
							tool,
							params,
							poses,
							ignoreCopy
						)
						if okHit and type(result) == "table" then
							local hits = result.Hits or result
							for _, hit in ipairs(hits) do
								local hitModel = type(hit) == "table" and (hit.Model or hit.model) or nil
								if hitModel == candidate.model and not (type(hit) == "table" and hit.Ward) then
									rageCursor = index
									return candidate.model, partOf(candidate.model, partName == "Head"), point
								end
							end
						end
					end
				end
			end
		end
	end
	return nil
end

local function pickRageTarget(origin, maxDist, partName, poses, ignore, settings)
	local modules = refreshRageModules(false)
	if origin == nil then
		local moduleOrigin, modulePoses = rageOriginPoses()
		origin = moduleOrigin
		if poses == nil then poses = modulePoses end
	end
	if origin and modules.hitboxes and modules.trace then
		local shared = getShared()
		local tool = type(shared) == "table" and shared.CurrTool or nil
		if type(settings) ~= "table" and type(tool) == "table" then settings = tool.WSettings end
		local model, part, point = ragePickModules(origin, maxDist, poses, ignore, settings, tool, partName)
		if model then return model, part, point end
	end
	local fallbackOrigin = origin
	if not fallbackOrigin then
		local cam = Workspace.CurrentCamera
		fallbackOrigin = cam and cam.CFrame.Position or nil
	end
	if not fallbackOrigin then return nil end
	return pickRageTargetLegacy(fallbackOrigin, maxDist or CFG.rageRange, partName)
end

local function rageDirection(origin, maxDist, poses, ignore)
	if not rageActive() then return nil end
	if origin == nil then
		local moduleOrigin, modulePoses = rageOriginPoses()
		origin = moduleOrigin
		if poses == nil then poses = modulePoses end
	end
	if not origin then return nil end
	local range = math.min(tonumber(maxDist) or CFG.rageRange, CFG.rageRange)
	local model, part, point = pickRageTarget(origin, range, CFG.ragePart, poses, ignore)
	if not point then return nil end
	aimState.target, aimState.part, aimState.point = model, part, point
	local delta = point - origin
	if delta.Magnitude < 0.05 then return nil end
	return delta.Unit
end

Rage.modules = rageModules
Rage.refresh = refreshRageModules
Rage.call = moduleCall
Rage.originPoses = rageOriginPoses
Rage.pick = pickRageTarget
Rage.direction = rageDirection
end

local function silentDirection(origin, maxDist)
	if math.random(1, 100) > CFG.silentChance then return nil end
	local preferHead = math.random(1, 100) <= CFG.headChance
	local range = math.min(maxDist or CFG.aimRange, CFG.aimRange)
	local target, _, point = pickTarget(CFG.aimFov, range, preferHead)
	if not target or not point then return nil end
	local delta = point - origin
	if delta.Magnitude < 0.05 then return nil end
	return delta.Unit
end

--//============================================================
--// Combat: hooks
--//============================================================
local Hooks = {}
do
local aimTool, aimOriginal, aimWrapper
local shotClient, shotOriginal, shotWrapper
local spinCodec, spinInputsOriginal, spinViewOriginal, spinInputsWrapper, spinViewWrapper

local function spinYaw(tick)
	local rate = tonumber(Rage.modules.tickRate) or 60
	if rate <= 0 then rate = 60 end
	local speed = tonumber(CFG.rageSpinSpeed) or 6
	if speed <= 0 then speed = 6 end
	return (tick * (2 * math.pi * speed / rate)) % (2 * math.pi)
end

local function spinStateOk()
	if not (CFG.rageEnabled and CFG.rageSpin and rageActive()) then return false end
	if menuIsOpen() or typing() then return false end
	local shared = getShared()
	if type(shared) == "table" then
		if shared.Dead or shared.Disabled or shared.Swapping or shared.UsingAbility or shared.Dancing then
			return false
		end
	end
	local prediction = Rage.refresh(false).prediction
	if prediction and type(prediction.GetState) == "function" then
		local ok, state = pcall(prediction.GetState, prediction)
		if ok and type(state) == "table" then
			if state.Flying or state.Climbing then return false end
			if (tonumber(state.ZipId) or 0) ~= 0 or (tonumber(state.RCKind) or 0) ~= 0 then return false end
		end
	end
	return true
end

local function spinTick()
	local prediction = Rage.refresh(false).prediction
	if prediction and type(prediction.GetTick) == "function" then
		local ok, tick = pcall(prediction.GetTick, prediction)
		if ok and tonumber(tick) then return tonumber(tick) end
	end
	return math.floor(os.clock() * (tonumber(Rage.modules.tickRate) or 60))
end

local function uninstallSpinHooks()
	if spinCodec and spinInputsOriginal and spinCodec.EncodeInputs == spinInputsWrapper then
		pcall(function() spinCodec.EncodeInputs = spinInputsOriginal end)
	end
	if spinCodec and spinViewOriginal and spinCodec.EncodeView == spinViewWrapper then
		pcall(function() spinCodec.EncodeView = spinViewOriginal end)
	end
	spinCodec, spinInputsOriginal, spinViewOriginal, spinInputsWrapper, spinViewWrapper = nil, nil, nil, nil, nil
end

local function installSpinHooks()
	local codec = Rage.refresh(false).codec
	if type(codec) ~= "table" then return end
	if codec ~= spinCodec then
		uninstallSpinHooks()
		spinCodec = codec
	end

	if type(spinCodec.EncodeInputs) == "function" and spinCodec.EncodeInputs ~= spinInputsWrapper then
		local original = spinCodec.EncodeInputs
		local wrapper = function(inputs, ...)
			local okState, spin = pcall(spinStateOk)
			if okState and spin and type(inputs) == "table" and #inputs > 0 then
				local list, valid = {}, true
				for index, entry in ipairs(inputs) do
					if type(entry) ~= "table" or type(entry.Tick) ~= "number" then
						valid = false
						break
					end
					local copy = {}
					for key, value in pairs(entry) do copy[key] = value end
					copy.Yaw = spinYaw(entry.Tick)
					list[index] = copy
				end
				if valid then
					local okCall, result = pcall(original, list, ...)
					if okCall then return result end
				end
			end
			return original(inputs, ...)
		end
		if pcall(function() spinCodec.EncodeInputs = wrapper end) and spinCodec.EncodeInputs == wrapper then
			spinInputsOriginal, spinInputsWrapper = original, wrapper
		end
	end

	if type(spinCodec.EncodeView) == "function" and spinCodec.EncodeView ~= spinViewWrapper then
		local original = spinCodec.EncodeView
		local wrapper = function(selfArg, direction, ...)
			local okState, spin = pcall(spinStateOk)
			if okState and spin then
				local yaw = spinYaw(spinTick())
				direction = Vector3.new(-math.sin(yaw), 0, -math.cos(yaw))
			end
			return original(selfArg, direction, ...)
		end
		if pcall(function() spinCodec.EncodeView = wrapper end) and spinCodec.EncodeView == wrapper then
			spinViewOriginal, spinViewWrapper = original, wrapper
		end
	end
end

local function combatHookDirection(origin, distance, poses, ignore)
	if menuIsOpen() or typing() then return nil end
	if CFG.rageEnabled and rageActive() then
		local ok, direction = pcall(Rage.direction, origin, distance, poses, ignore)
		if ok and direction then return direction end
	end
	if CFG.silentAim and aimKeyActive() then
		local ok, direction = pcall(silentDirection, origin, distance)
		if ok and direction then return direction end
	end
	return nil
end

local function installAimHook()
	local shared = getShared()
	local tool = type(shared) == "table" and shared.CurrTool or nil
	if tool and tool == aimTool and aimTool.AimDirection == aimWrapper then return end

	if aimTool and aimOriginal and aimTool.AimDirection == aimWrapper then
		pcall(function() aimTool.AimDirection = aimOriginal end)
	end
	aimTool, aimOriginal, aimWrapper = nil, nil, nil

	if type(tool) ~= "table" or type(tool.AimDirection) ~= "function" then return end

	local original = tool.AimDirection
	local wrapper = function(selfArg, origin, distance, ...)
		local direction = combatHookDirection(origin, distance, ...)
		if direction then return direction end
		return original(selfArg, origin, distance, ...)
	end

	if pcall(function() tool.AimDirection = wrapper end) and tool.AimDirection == wrapper then
		aimTool, aimOriginal, aimWrapper = tool, original, wrapper
	end
end

local function uninstallAimHook()
	if aimTool and aimOriginal and aimTool.AimDirection == aimWrapper then
		pcall(function() aimTool.AimDirection = aimOriginal end)
	end
	aimTool, aimOriginal, aimWrapper = nil, nil, nil
end

local function installShotHook()
	local shot = Rage.refresh(false).shot
	if type(shot) ~= "table" or type(shot.AimDirection) ~= "function" then return end
	if shotClient == shot and shot.AimDirection == shotWrapper then return end

	if shotClient and shotOriginal and shotClient.AimDirection == shotWrapper then
		pcall(function() shotClient.AimDirection = shotOriginal end)
	end
	shotClient, shotOriginal, shotWrapper = nil, nil, nil

	local original = shot.AimDirection
	local wrapper = function(selfArg, origin, distance, poses, ignore, ...)
		local direction = combatHookDirection(origin, distance, poses, ignore)
		if direction then return direction end
		return original(selfArg, origin, distance, poses, ignore, ...)
	end

	if pcall(function() shot.AimDirection = wrapper end) and shot.AimDirection == wrapper then
		shotClient, shotOriginal, shotWrapper = shot, original, wrapper
	end
end

local function uninstallShotHook()
	if shotClient and shotOriginal and shotClient.AimDirection == shotWrapper then
		pcall(function() shotClient.AimDirection = shotOriginal end)
	end
	shotClient, shotOriginal, shotWrapper = nil, nil, nil
end

local function combatHooksWanted()
	return CFG.silentAim or CFG.triggerbot or CFG.autoFire or CFG.rageEnabled
end

local function installCombatHooks()
	installAimHook()
	installShotHook()
	if CFG.rageEnabled and CFG.rageSpin then installSpinHooks() end
end

local function uninstallCombatHooks()
	uninstallAimHook()
	uninstallShotHook()
	uninstallSpinHooks()
end
Hooks.install = installCombatHooks
Hooks.uninstall = uninstallCombatHooks
Hooks.wanted = combatHooksWanted
Hooks.installSpin = installSpinHooks
Hooks.uninstallSpin = uninstallSpinHooks
Hooks.direction = combatHookDirection
end

local recoilModule, recoilOriginal, recoilWrapper

local function installRecoilHook()
	local handler = getActionHandler()
	if not handler or type(handler.WeaponRecoil) ~= "function" then return end
	if recoilModule == handler and handler.WeaponRecoil == recoilWrapper then return end

	if recoilModule and recoilOriginal and recoilModule.WeaponRecoil == recoilWrapper then
		pcall(function() recoilModule.WeaponRecoil = recoilOriginal end)
	end
	recoilModule, recoilOriginal, recoilWrapper = nil, nil, nil

	local original = handler.WeaponRecoil
	local wrapper = function(...)
		if CFG.noRecoil then return end
		return original(...)
	end

	if pcall(function() handler.WeaponRecoil = wrapper end) and handler.WeaponRecoil == wrapper then
		recoilModule, recoilOriginal, recoilWrapper = handler, original, wrapper
	end
end

local function uninstallRecoilHook()
	if recoilModule and recoilOriginal and recoilModule.WeaponRecoil == recoilWrapper then
		pcall(function() recoilModule.WeaponRecoil = recoilOriginal end)
	end
	recoilModule, recoilOriginal, recoilWrapper = nil, nil, nil
end

local spreadCache = setmetatable({}, { __mode = "k" })

local function applySpread(tool)
	if not CFG.noSpread or type(tool) ~= "table" then return end
	local settings = tool.WSettings
	if type(settings) ~= "table" then return end
	local saved = spreadCache[settings]
	if not saved then
		saved = {}
		spreadCache[settings] = saved
	end
	for key, value in pairs(settings) do
		if type(key) == "string" and type(value) == "number" then
			local lower = string.lower(key)
			if string.find(lower, "spread", 1, true) or string.find(lower, "recoil", 1, true) then
				if saved[key] == nil then saved[key] = value end
				settings[key] = 0
			end
		end
	end
end

local function restoreSpread()
	for settings, saved in pairs(spreadCache) do
		for key, value in pairs(saved) do
			pcall(function() settings[key] = value end)
		end
	end
	spreadCache = setmetatable({}, { __mode = "k" })
end

--//============================================================
--// Combat: operate loop (triggerbot / auto fire / auto reload)
--//============================================================
local nextShot = 0
local shotBusy = false

local function canAct(shared)
	if not shared then return false end
	if shared.Dead or shared.Disabled or shared.Swapping or shared.UsingAbility or shared.Dancing then
		return false
	end
	if typing() or menuIsOpen() then return false end
	return true
end

local function applyAmmo(tool)
	if not CFG.infiniteAmmo then return end
	if type(tool) ~= "table" then return end
	local clip = tonumber(tool.WeaponFullClipAmmo) or 0
	if clip <= 0 then return end
	if type(tool.Ammo) == "number" and tool.Ammo < clip then
		pcall(function() tool.Ammo = clip end)
	end
	local fill = tonumber(tool.FillAmmo)
	if fill == nil or fill < clip then
		pcall(function() tool.FillAmmo = clip end)
	end
end

local function operate(now)
	local shared = getShared()
	if not canAct(shared) then return end
	local tool = shared.CurrTool
	if type(tool) ~= "table" or tool.IsMelee then return end
	applyAmmo(tool)
	if type(tool.Ammo) ~= "number" then return end
	if shared.Reloading or shared.Firing or shotBusy then return end

	applySpread(tool)

	local rageNow = CFG.rageEnabled and rageActive()

	local clip = tonumber(tool.WeaponFullClipAmmo) or 0
	local lowAmmo = clip > 0 and tool.Ammo <= clip * CFG.reloadAt / 100
	if (CFG.autoReload or rageNow) and not CFG.infiniteAmmo and lowAmmo and tool.Ammo < clip
		and (tonumber(tool.FillAmmo) or 0) > 0
		and type(tool.Reload) == "function"
		and not shared.MouseDown
		and now >= nextShot then
		nextShot = now + 0.7
		shotBusy = true
		task.spawn(function()
			pcall(tool.Reload, tool)
			shotBusy = false
		end)
		return
	end

	if now < nextShot then return end

	local settings = tool.WSettings
	if type(settings) == "table"
		and (settings.IsBeamStaff or settings.Minigun or settings.StopShootEffect) then
		return
	end
	if type(tool.CanFire) ~= "function" then return end
	if tool.Ammo <= 0 then return end

	-- Rage bot: the game's own shot path is redirected by the ShotClient / tool
	-- AimDirection hook. Auto fire only runs while the mouse button is released,
	-- so we never double-fire with the game's manual shot.
	if rageNow then
		if shared.MouseDown or not CFG.rageAutoFire then return end
		local origin, poses, modules = Rage.originPoses()
		if not origin then return end
		local ignore = Rage.call(modules.shot, "Ignore")
		local model, part, point = Rage.pick(origin, CFG.rageRange, CFG.ragePart, poses, ignore, settings)
		if not model or not point then return end
		aimState.target, aimState.part, aimState.point = model, part, point

		local canFire = false
		pcall(function() canFire = tool:CanFire() end)
		if not canFire then
			nextShot = now + 0.1
			return
		end

		local fireFunction = tool.IsAuto and tool.Shoot or tool.Activate
		if type(fireFunction) ~= "function" then return end
		nextShot = now + math.max(CFG.rageFireDelay, 0.01)
		shotBusy = true
		task.spawn(function()
			pcall(fireFunction, tool)
			shotBusy = false
		end)
		return
	end

	local wantsFire = false
	if aimState.target then
		if CFG.autoFire then wantsFire = true end
		if CFG.triggerbot and ((not CFG.triggerHold) or aimKeyActive()) then wantsFire = true end
	end
	if not wantsFire then return end
	if shared.MouseDown then return end

	local fireFunction = tool.IsAuto and tool.Shoot or tool.Activate
	if type(fireFunction) ~= "function" then return end

	local canFire = false
	pcall(function() canFire = tool:CanFire() end)
	if not canFire and not CFG.fastFire then return end

	local delay = 0.05
	if CFG.fastFire then delay = math.max(CFG.fireDelay, 0.01) end
	nextShot = now + delay
	shotBusy = true
	task.spawn(function()
		pcall(fireFunction, tool)
		shotBusy = false
	end)
end

--//============================================================
--// Combat tab
--//============================================================
local aimGroup = Tabs.Combat:AddLeftGroupbox("Silent Aim", "crosshair")
local fireGroup = Tabs.Combat:AddRightGroupbox("Triggerbot & Auto", "zap")
local cameraGroup = Tabs.Combat:AddLeftGroupbox("Camera Aim", "move")
local weaponGroup = Tabs.Combat:AddRightGroupbox("Weapon", "swords")
local rageGroup = Tabs.Combat:AddLeftGroupbox("Rage Bot", "crosshair")
local ammoGroup = Tabs.Combat:AddRightGroupbox("Weapon Abuse", "swords")

toggleOf(aimGroup, "SilentAim", "Silent Aim", CFG.silentAim, function(state)
	CFG.silentAim = state
	if state then
		Hooks.install()
	elseif not Hooks.wanted() then
		Hooks.uninstall()
	end
end)

aimGroup:AddDropdown("AimKey", {
	Text = "Aim Key",
	Values = AIM_KEY_NAMES,
	Default = CFG.aimKey,
	Callback = function(value) CFG.aimKey = value end,
})

sliderOf(aimGroup, "AimFOV", "FOV radius", 20, 500, CFG.aimFov, 1, function(value) CFG.aimFov = value end)
sliderOf(aimGroup, "AimRange", "Max distance", 50, 1500, CFG.aimRange, 10, function(value) CFG.aimRange = value end)
sliderOf(aimGroup, "HitChance", "Hit chance %", 1, 100, CFG.silentChance, 1, function(value) CFG.silentChance = value end)
sliderOf(aimGroup, "HeadChance", "Head chance %", 0, 100, CFG.headChance, 1, function(value) CFG.headChance = value end)

toggleOf(aimGroup, "WallCheck", "Wall check", CFG.wallCheck, function(state) CFG.wallCheck = state end)
toggleOf(aimGroup, "FovCircle", "Show FOV circle", CFG.fovCircle, function(state) CFG.fovCircle = state end)
toggleOf(aimGroup, "IncludeBots", "Include bots", CFG.includeBots, function(state) CFG.includeBots = state end)
toggleOf(aimGroup, "OnlyBots", "Bots only", CFG.onlyBots, function(state) CFG.onlyBots = state end)
toggleOf(aimGroup, "TeamCheck", "Team check", CFG.teamCheck, function(state) CFG.teamCheck = state end)

toggleOf(cameraGroup, "CameraAim", "Camera aim", CFG.cameraAim, function(state) CFG.cameraAim = state end)
sliderOf(cameraGroup, "CameraFov", "FOV radius", 20, 500, CFG.cameraFov, 1, function(value) CFG.cameraFov = value end)
sliderOf(cameraGroup, "CameraRange", "Max distance", 50, 1500, CFG.cameraRange, 10, function(value) CFG.cameraRange = value end)
sliderOf(cameraGroup, "CameraSmooth", "Smoothing", 1, 40, CFG.cameraSmooth, 0.5, function(value) CFG.cameraSmooth = value end)

--// Rage bot
toggleOf(rageGroup, "RageEnabled", "Rage bot", CFG.rageEnabled, function(state)
	CFG.rageEnabled = state
	if state then
		Hooks.install()
	else
		Hooks.uninstallSpin()
		if not Hooks.wanted() then Hooks.uninstall() end
	end
end)
toggleOf(rageGroup, "RageSpin", "Spin bot (silent - others see)", CFG.rageSpin, function(state)
	CFG.rageSpin = state
	if not state then
		Hooks.uninstallSpin()
	elseif CFG.rageEnabled then
		Hooks.installSpin()
	end
end)
toggleOf(rageGroup, "RageAlways", "Always active (ignore aim key)", CFG.rageAlways, function(state) CFG.rageAlways = state end)
rageGroup:AddDropdown("RageMode", {
	Text = "Mode",
	Values = { "Silent", "Camera" },
	Default = CFG.rageMode,
	Callback = function(value) CFG.rageMode = value end,
})
rageGroup:AddDropdown("RagePart", {
	Text = "Hit part",
	Values = { "Head", "UpperTorso", "Torso", "Random" },
	Default = CFG.ragePart,
	Callback = function(value) CFG.ragePart = value end,
})
sliderOf(rageGroup, "RageRange", "Max distance", 50, 3000, CFG.rageRange, 10, function(value) CFG.rageRange = value end)
sliderOf(rageGroup, "RageFov", "FOV (360 = all)", 20, 360, CFG.rageFov, 1, function(value) CFG.rageFov = value end)
sliderOf(rageGroup, "RageSmooth", "Camera smoothing (0 = snap)", 0, 40, CFG.rageSmooth, 0.5, function(value) CFG.rageSmooth = value end)
sliderOf(rageGroup, "RagePrediction", "Prediction (seconds)", 0, 0.4, CFG.ragePrediction, 0.01, function(value) CFG.ragePrediction = value end)
toggleOf(rageGroup, "RageAutoFire", "Auto fire", CFG.rageAutoFire, function(state) CFG.rageAutoFire = state end)
sliderOf(rageGroup, "RageFireDelay", "Fire delay (s)", 0.01, 0.5, CFG.rageFireDelay, 0.01, function(value) CFG.rageFireDelay = value end)
sliderOf(rageGroup, "RageSpinSpeed", "Spin speed (rev/s)", 0.5, 20, CFG.rageSpinSpeed, 0.5, function(value) CFG.rageSpinSpeed = value end)
toggleOf(rageGroup, "RageWallCheck", "Wall check (only visible targets)", CFG.rageWallCheck, function(state) CFG.rageWallCheck = state end)
rageGroup:AddLabel({
	Text = "Spin bot is silent: your own screen stays normal, but other players see you spinning while shots keep tracking the enemy. Wall check keeps it firing only at enemies you can actually see.",
	DoesWrap = true,
})
Util.rageStatusLabel = rageGroup:AddLabel("Entity modules: checking...")

--// Weapon abuse
toggleOf(ammoGroup, "InfiniteAmmo", "Infinite ammo (client)", CFG.infiniteAmmo, function(state)
	CFG.infiniteAmmo = state
end)
toggleOf(ammoGroup, "FastFire", "Fast fire (client)", CFG.fastFire, function(state) CFG.fastFire = state end)
sliderOf(ammoGroup, "FireDelay", "Fire delay (s)", 0.01, 0.5, CFG.fireDelay, 0.01, function(value) CFG.fireDelay = value end)
ammoGroup:AddLabel({
	Text = "Ammo and cooldown are checked by the server. This keeps your local clip full and fires as fast as the client allows, but the server can still reject shots.",
	DoesWrap = true,
})

local weaponLabel = weaponGroup:AddLabel("Waiting for weapon controls")

toggleOf(fireGroup, "Triggerbot", "Triggerbot (while aiming)", CFG.triggerbot, function(state) CFG.triggerbot = state end)
toggleOf(fireGroup, "TriggerHold", "Triggerbot requires aim key", CFG.triggerHold, function(state) CFG.triggerHold = state end)
toggleOf(fireGroup, "AutoFire", "Auto fire", CFG.autoFire, function(state) CFG.autoFire = state end)
toggleOf(fireGroup, "AutoReload", "Auto reload", CFG.autoReload, function(state) CFG.autoReload = state end)
sliderOf(fireGroup, "ReloadAt", "Reload at % clip", 1, 90, CFG.reloadAt, 1, function(value) CFG.reloadAt = value end)
toggleOf(fireGroup, "NoRecoil", "No recoil", CFG.noRecoil, function(state)
	CFG.noRecoil = state
	if state then installRecoilHook() else uninstallRecoilHook() end
end)
toggleOf(fireGroup, "NoSpread", "No spread (beta)", CFG.noSpread, function(state)
	CFG.noSpread = state
	if not state then restoreSpread() end
end)

fireGroup:AddButton({
	Text = "Reset aim hooks",
	Func = function()
		Hooks.uninstall()
		uninstallRecoilHook()
		restoreSpread()
		notify("Weapon hooks restored")
	end,
})

fireGroup:AddLabel({ Text = "Hitbox resize is still resolved server-side from the entity rig. Ammo and fire-rate abuse are client-side (see Weapon Abuse).", DoesWrap = true })

--//============================================================
--// ESP
--//============================================================
local ESP = {
	objects = {},
	gui = nil,
}

local function newElement(class, props, parent)
	local obj = Instance.new(class)
	for key, value in pairs(props or {}) do
		pcall(function() obj[key] = value end)
	end
	obj.Parent = parent
	return obj
end

local function espGui()
	if ESP.gui and ESP.gui.Parent then return ESP.gui end
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	if not pg then return nil end
	local gui = Instance.new("ScreenGui")
	gui.Name = "NovaESP"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 80
	gui.Parent = pg
	ESP.gui = gui
	return gui
end

local function destroyESP(obj)
	for _, item in pairs(obj) do
		pcall(function() item:Destroy() end)
	end
end

local function resetESP()
	for _, obj in pairs(ESP.objects) do
		destroyESP(obj)
	end
	ESP.objects = {}
end

local function makeESP(model)
	local gui = espGui()
	if not gui then return nil end

	local obj = {}

	obj.box = newElement("Frame", {
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		ZIndex = 5,
		Visible = false,
	}, gui)

	obj.stroke = newElement("UIStroke", {
		Thickness = 1,
		Transparency = 0.1,
		Color = CFG.espColor,
	}, obj.box)

	obj.name = newElement("TextLabel", {
		Size = UDim2.fromOffset(240, 16),
		BackgroundTransparency = 1,
		BorderSizePixel = 0,
		Text = "",
		TextColor3 = Color3.fromRGB(240, 240, 250),
		TextSize = 13,
		Font = Enum.Font.GothamBold,
		TextStrokeTransparency = 0.45,
		ZIndex = 6,
		Visible = false,
	}, gui)

	obj.hpBg = newElement("Frame", {
		Size = UDim2.fromOffset(3, 10),
		BackgroundColor3 = Color3.fromRGB(20, 20, 20),
		BorderSizePixel = 0,
		ZIndex = 5,
		Visible = false,
	}, gui)

	obj.hp = newElement("Frame", {
		Size = UDim2.fromScale(1, 1),
		BackgroundColor3 = Color3.fromRGB(70, 220, 110),
		BorderSizePixel = 0,
		ZIndex = 6,
	}, obj.hpBg)

	obj.dot = newElement("Frame", {
		Size = UDim2.fromOffset(6, 6),
		BackgroundColor3 = Color3.fromRGB(255, 90, 90),
		BorderSizePixel = 0,
		ZIndex = 7,
		Visible = false,
	}, gui)

	newElement("UICorner", { CornerRadius = UDim.new(1, 0) }, obj.dot)

	obj.tracer = newElement("Frame", {
		BackgroundColor3 = CFG.espColor,
		BorderSizePixel = 0,
		ZIndex = 4,
		Visible = false,
	}, gui)

	if CFG.espChams then
		local highlight = Instance.new("Highlight")
		highlight.FillColor = CFG.chamsColor
		highlight.OutlineColor = CFG.chamsColor
		highlight.FillTransparency = 0.65
		highlight.OutlineTransparency = 0.35
		pcall(function() highlight.DepthMode = Enum.HighlightDepthMode.AlwaysOnTop end)
		highlight.Adornee = model
		highlight.Parent = model
		obj.cham = highlight
	end

	return obj
end

local function hideESPObject(obj)
	for _, item in pairs(obj) do
		if item:IsA("GuiObject") then
			pcall(function() item.Visible = false end)
		elseif item:IsA("Highlight") then
			pcall(function() item.Enabled = false end)
		end
	end
end

local function updateESPObject(model, obj, cam)
	local ok, cf, size = pcall(function()
		local c, s = model:GetBoundingBox()
		return c, s
	end)
	if not ok or not cf or not size then
		hideESPObject(obj)
		return
	end

	local sx, sy, sz = size.X / 2, size.Y / 2, size.Z / 2
	local corners = {
		cf * Vector3.new(-sx, -sy, -sz),
		cf * Vector3.new(-sx, -sy, sz),
		cf * Vector3.new(-sx, sy, -sz),
		cf * Vector3.new(-sx, sy, sz),
		cf * Vector3.new(sx, -sy, -sz),
		cf * Vector3.new(sx, -sy, sz),
		cf * Vector3.new(sx, sy, -sz),
		cf * Vector3.new(sx, sy, sz),
	}

	local minX, minY, maxX, maxY = math.huge, math.huge, -math.huge, -math.huge
	local any = false
	for i = 1, 8 do
		local screen, onScreen = cam:WorldToViewportPoint(corners[i])
		if onScreen and screen.Z > 0 then
			any = true
			if screen.X < minX then minX = screen.X end
			if screen.Y < minY then minY = screen.Y end
			if screen.X > maxX then maxX = screen.X end
			if screen.Y > maxY then maxY = screen.Y end
		end
	end

	local width, height = maxX - minX, maxY - minY
	if not any or width < 2 or height < 2 or width > 4000 or height > 4000 then
		hideESPObject(obj)
		return
	end

	obj.box.Visible = CFG.espBox
	obj.box.Position = UDim2.fromOffset(minX, minY)
	obj.box.Size = UDim2.fromOffset(width, height)
	obj.stroke.Color = CFG.espColor

	if obj.name then
		local show = CFG.espName or CFG.espDistance
		obj.name.Visible = show
		if show then
			local text = ""
			if CFG.espName then text = displayName(model) end
			if CFG.espDistance then
				local distance = math.floor((cf.Position - cam.CFrame.Position).Magnitude + 0.5)
				text = (text ~= "" and (text .. "  [" .. distance .. "m]")) or (distance .. "m")
			end
			obj.name.Text = text
			obj.name.Position = UDim2.fromOffset(minX + width / 2 - 120, minY - 18)
			obj.name.TextColor3 = CFG.espColor:Lerp(Color3.new(1, 1, 1), 0.55)
		end
	end

	if obj.hpBg then
		obj.hpBg.Visible = CFG.espHealth
		obj.hp.Visible = CFG.espHealth
		if CFG.espHealth then
			local hp, maxHp = getHealth(model)
			local fraction = clamp(hp / math.max(maxHp, 1), 0, 1)
			obj.hpBg.Position = UDim2.fromOffset(minX - 7, minY)
			obj.hpBg.Size = UDim2.fromOffset(3, height)
			obj.hp.AnchorPoint = Vector2.new(0, 1)
			obj.hp.Position = UDim2.fromOffset(0, height)
			obj.hp.Size = UDim2.new(1, 0, fraction, 0)
			obj.hp.BackgroundColor3 = Color3.fromRGB(235, 70, 70):Lerp(Color3.fromRGB(70, 220, 110), fraction)
		end
	end

	if obj.tracer then
		obj.tracer.Visible = CFG.espTracer
		if CFG.espTracer then
			local viewport = cam.ViewportSize
			local from = Vector2.new(viewport.X / 2, viewport.Y)
			local to = Vector2.new(minX + width / 2, maxY)
			local delta = to - from
			local length = delta.Magnitude
			if length > 2 then
				obj.tracer.Position = UDim2.fromOffset((from.X + to.X) / 2, (from.Y + to.Y) / 2 - 0.5)
				obj.tracer.Size = UDim2.fromOffset(length, 1)
				obj.tracer.Rotation = math.deg(math.atan(delta.Y, delta.X))
				obj.tracer.BackgroundColor3 = CFG.espColor
			else
				obj.tracer.Visible = false
			end
		end
	end

	if obj.dot then
		local head = partOf(model, true)
		local point = head and head.Position
		local screen, onScreen = nil, false
		if point then
			screen, onScreen = cam:WorldToViewportPoint(point)
		end
		obj.dot.Visible = CFG.espHeadDot and onScreen and screen.Z > 0
		if obj.dot.Visible then
			obj.dot.Position = UDim2.fromOffset(screen.X - 3, screen.Y - 3)
			obj.dot.BackgroundColor3 = CFG.espColor
		end
	end

	if obj.cham then
		obj.cham.Enabled = CFG.espChams
		obj.cham.FillColor = CFG.chamsColor
		obj.cham.OutlineColor = CFG.chamsColor
	end
end

local function syncESP()
	local wanted = {}
	if CFG.espEnabled then
		local models = refreshModels(false)
		for i = 1, #models do
			local model = models[i]
			if isEnemy(model) then
				wanted[model] = true
				if not ESP.objects[model] then
					local ok, obj = pcall(makeESP, model)
					if ok and obj then ESP.objects[model] = obj end
				end
			end
		end
	end
	for model, obj in pairs(ESP.objects) do
		if not wanted[model] then
			destroyESP(obj)
			ESP.objects[model] = nil
		end
	end
end

local function updateESP()
	local cam = Workspace.CurrentCamera
	if not cam then return end
	for model, obj in pairs(ESP.objects) do
		if model.Parent and isAlive(model) then
			pcall(updateESPObject, model, obj, cam)
		else
			hideESPObject(obj)
		end
	end
end

--//============================================================
--// ESP tab
--//============================================================
local espGroup = Tabs.ESP:AddLeftGroupbox("Players", "eye")
local espStyleGroup = Tabs.ESP:AddRightGroupbox("Style", "palette")

toggleOf(espGroup, "EspEnabled", "Enable ESP", CFG.espEnabled, function(state)
	CFG.espEnabled = state
	if not state then resetESP() end
end)

local function espRebuild(field)
	return function(state)
		CFG[field] = state
		resetESP()
	end
end

toggleOf(espGroup, "EspBox", "Box", CFG.espBox, espRebuild("espBox"))
toggleOf(espGroup, "EspName", "Name", CFG.espName, espRebuild("espName"))
toggleOf(espGroup, "EspHealth", "Health bar", CFG.espHealth, espRebuild("espHealth"))
toggleOf(espGroup, "EspDistance", "Distance", CFG.espDistance, espRebuild("espDistance"))
toggleOf(espGroup, "EspTracer", "Tracer", CFG.espTracer, espRebuild("espTracer"))
toggleOf(espGroup, "EspChams", "Chams", CFG.espChams, espRebuild("espChams"))
toggleOf(espGroup, "EspHeadDot", "Head dot", CFG.espHeadDot, espRebuild("espHeadDot"))
toggleOf(espGroup, "EspBots", "Include bots", CFG.includeBots, function(state)
	CFG.includeBots = state
	resetESP()
end)

espStyleGroup:AddLabel("ESP color"):AddColorPicker("EspColor", {
	Default = CFG.espColor,
	Title = "ESP color",
	Callback = function(color)
		CFG.espColor = color
		for _, obj in pairs(ESP.objects) do
			if obj.stroke then obj.stroke.Color = color end
			if obj.tracer then obj.tracer.BackgroundColor3 = color end
		end
	end,
})

espStyleGroup:AddLabel("Chams color"):AddColorPicker("ChamsColor", {
	Default = CFG.chamsColor,
	Title = "Chams color",
	Callback = function(color) CFG.chamsColor = color end,
})

espStyleGroup:AddLabel({ Text = "Boxes and tracers are drawn in 2D; chams use Highlight.", DoesWrap = true })

--//============================================================
--// Crosshair overlays (FOV circle + hit marker)
--//============================================================
local overlay = { gui = nil, fov = nil, stroke = nil, bounds = nil }

local function ensureOverlay()
	if overlay.gui and overlay.gui.Parent then return overlay.gui end
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	if not pg then return nil end
	local gui = Instance.new("ScreenGui")
	gui.Name = "NovaOverlay"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.DisplayOrder = 90
	gui.Parent = pg

	local fov = Instance.new("Frame")
	fov.Name = "FovCircle"
	fov.AnchorPoint = Vector2.new(0.5, 0.5)
	fov.Position = UDim2.fromScale(0.5, 0.5)
	fov.BackgroundTransparency = 1
	fov.BorderSizePixel = 0
	fov.Visible = false
	fov.Parent = gui

	local stroke = Instance.new("UIStroke")
	stroke.Thickness = 1.5
	stroke.Color = Color3.fromRGB(150, 110, 255)
	stroke.Transparency = 0.15
	stroke.Parent = fov

	local bounds = Instance.new("Frame")
	bounds.Name = "FovBounds"
	bounds.AnchorPoint = Vector2.new(0.5, 0.5)
	bounds.Position = UDim2.fromScale(0.5, 0.5)
	bounds.BackgroundTransparency = 1
	bounds.BorderSizePixel = 0
	bounds.Parent = fov

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(1, 0)
	corner.Parent = fov

	overlay.gui, overlay.fov, overlay.stroke, overlay.bounds = gui, fov, stroke, bounds
	return gui
end

local function updateFovCircle()
	if not CFG.fovCircle then
		if overlay.fov then overlay.fov.Visible = false end
		return
	end
	local gui = ensureOverlay()
	if not gui then return end
	overlay.fov.Visible = true
	overlay.fov.Size = UDim2.fromOffset(CFG.aimFov * 2, CFG.aimFov * 2)
	overlay.stroke.Color = CFG.espColor
end

--//============================================================
--// Camera aim
--//============================================================
local function cameraAimStep(dt)
	local cam = Workspace.CurrentCamera
	if not cam then return end
	if CFG.rageEnabled and CFG.rageMode == "Camera" and rageActive() and not menuIsOpen() and not typing() then
		local _, _, point = Rage.pick(cam.CFrame.Position, CFG.rageRange, CFG.ragePart)
		if point then
			if CFG.rageSmooth <= 0.01 then
				cam.CFrame = CFrame.lookAt(cam.CFrame.Position, point)
			else
				local alpha = 1 - math.exp(-dt * 60 / math.max(CFG.rageSmooth, 1))
				cam.CFrame = cam.CFrame:Lerp(CFrame.lookAt(cam.CFrame.Position, point), alpha)
			end
			return
		end
	end
	if not CFG.cameraAim then return end
	if not aimKeyActive() then return end
	local target, _, point = pickTarget(CFG.cameraFov, CFG.cameraRange, true)
	if not target or not point then return end
	local alpha = 1 - math.exp(-dt * 60 / math.max(CFG.cameraSmooth, 1))
	cam.CFrame = cam.CFrame:Lerp(CFrame.lookAt(cam.CFrame.Position, point), alpha)
end

--//============================================================
--// Player: movement helpers
--//============================================================
local movement = { flyConn = nil, infJumpConn = nil, antiAfkConn = nil, lastJump = 0, defaultWalk = nil, defaultJump = nil }

local function humanoidOf(char)
	return char and char:FindFirstChildOfClass("Humanoid")
end

local function rootOf(char)
	return char and (char:FindFirstChild("HumanoidRootPart") or char:FindFirstChild("UpperTorso") or char.PrimaryPart)
end

local function stopFly()
	if movement.flyConn then
		movement.flyConn:Disconnect()
		movement.flyConn = nil
	end
	local char = localCharacter()
	local hum = humanoidOf(char)
	if hum then pcall(function() hum.PlatformStand = false end) end
	local root = rootOf(char)
	if root then pcall(function() root.AssemblyLinearVelocity = Vector3.zero end) end
end

local function startFly()
	stopFly()
	local function step()
		local char = localCharacter()
		local root = rootOf(char)
		local hum = humanoidOf(char)
		if not root then return end
		if hum then hum.PlatformStand = true end
		local cam = Workspace.CurrentCamera
		if not cam then return end
		local direction = Vector3.zero
		local look = cam.CFrame.LookVector
		local right = cam.CFrame.RightVector
		if UserInputService:IsKeyDown(Enum.KeyCode.W) then
			direction = direction + Vector3.new(look.X, look.Y, look.Z)
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.S) then
			direction = direction - Vector3.new(look.X, look.Y, look.Z)
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.D) then
			direction = direction + Vector3.new(right.X, right.Y, right.Z)
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.A) then
			direction = direction - Vector3.new(right.X, right.Y, right.Z)
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.Space) then
			direction = direction + Vector3.new(0, 1, 0)
		end
		if UserInputService:IsKeyDown(Enum.KeyCode.LeftControl) then
			direction = direction - Vector3.new(0, 1, 0)
		end
		if direction.Magnitude > 0.01 then
			root.AssemblyLinearVelocity = direction.Unit * CFG.flySpeed
		else
			root.AssemblyLinearVelocity = Vector3.zero
		end
	end
	movement.flyConn = RunService.Heartbeat:Connect(step)
end

local function startInfiniteJump()
	if movement.infJumpConn then return end
	movement.infJumpConn = UserInputService.JumpRequest:Connect(function()
		if not CFG.infiniteJump then return end
		if os.clock() - movement.lastJump < 0.12 then return end
		movement.lastJump = os.clock()
		local char = localCharacter()
		local hum = humanoidOf(char)
		if hum then pcall(function() hum:ChangeState(Enum.HumanoidStateType.Jumping) end) end
	end)
end

local function startAntiAfk()
	if movement.antiAfkConn then return end
	movement.antiAfkConn = LocalPlayer.Idled:Connect(function()
		if not CFG.antiAfk then return end
		local vu = game:GetService("VirtualUser")
		pcall(function()
			vu:CaptureController()
			vu:ClickButton2(Vector2.new())
		end)
	end)
end

local function applyMovement()
	if unloaded then return end
	local char = localCharacter()
	local hum = humanoidOf(char)
	if hum then
		if CFG.walkEnabled then hum.WalkSpeed = CFG.walkSpeed end
		if CFG.jumpEnabled then hum.JumpPower = CFG.jumpPower end
		if CFG.jumpEnabled and hum.UseJumpPower == false then hum.UseJumpPower = true end
	end
end

--//============================================================
--// Player tab
--//============================================================
local playerGroup = Tabs.Player:AddLeftGroupbox("Movement", "move")
local utilityGroup = Tabs.Player:AddRightGroupbox("Character", "user")

toggleOf(playerGroup, "WalkEnabled", "Walk speed", CFG.walkEnabled, function(state)
	CFG.walkEnabled = state
	local hum = humanoidOf(localCharacter())
	if hum then
		if state then
			if movement.defaultWalk == nil then movement.defaultWalk = hum.WalkSpeed end
		elseif movement.defaultWalk then
			hum.WalkSpeed = movement.defaultWalk
		end
	end
	applyMovement()
end)
sliderOf(playerGroup, "WalkSpeed", "Speed value", 16, 200, CFG.walkSpeed, 1, function(value)
	CFG.walkSpeed = value
	applyMovement()
end)

toggleOf(playerGroup, "JumpEnabled", "Jump power", CFG.jumpEnabled, function(state)
	CFG.jumpEnabled = state
	local hum = humanoidOf(localCharacter())
	if hum then
		if state then
			if movement.defaultJump == nil then movement.defaultJump = hum.JumpPower end
		elseif movement.defaultJump then
			hum.JumpPower = movement.defaultJump
		end
	end
	applyMovement()
end)
sliderOf(playerGroup, "JumpPower", "Jump value", 50, 250, CFG.jumpPower, 1, function(value)
	CFG.jumpPower = value
	applyMovement()
end)

toggleOf(playerGroup, "InfiniteJump", "Infinite jump", CFG.infiniteJump, function(state)
	CFG.infiniteJump = state
	if state then startInfiniteJump() end
end)

toggleOf(playerGroup, "FlyEnabled", "Fly", CFG.flyEnabled, function(state)
	CFG.flyEnabled = state
	if state then startFly() else stopFly() end
end)
sliderOf(playerGroup, "FlySpeed", "Fly speed", 20, 400, CFG.flySpeed, 5, function(value) CFG.flySpeed = value end)

toggleOf(utilityGroup, "AntiAfk", "Anti AFK", CFG.antiAfk, function(state)
	CFG.antiAfk = state
	if state then startAntiAfk() end
end)

utilityGroup:AddButton({
	Text = "Respawn character",
	Func = function()
		local char = localCharacter()
		local hum = humanoidOf(char)
		if hum then hum.Health = 0 end
	end,
})

utilityGroup:AddLabel({
	Text = "Walk/jump values re-apply every half second; the game's custom movement system can override them per-frame.",
	DoesWrap = true,
})

--//============================================================
--// Visual tab
--//============================================================
local visualRestoreMap = {}

local function setVisual(inst, prop, value)
	if not inst then return end
	local bucket = visualRestoreMap[inst]
	if not bucket then
		bucket = {}
		visualRestoreMap[inst] = bucket
	end
	if bucket[prop] == nil then
		local ok, old = pcall(function() return inst[prop] end)
		if ok then bucket[prop] = old end
	end
	pcall(function() inst[prop] = value end)
end

local function restoreAllVisuals()
	for inst, props in pairs(visualRestoreMap) do
		for prop, value in pairs(props) do
			pcall(function() inst[prop] = value end)
		end
	end
	visualRestoreMap = {}
end

local function applyFov()
	local cam = Workspace.CurrentCamera
	if not cam or not CFG.fovChanger then return end
	setVisual(cam, "FieldOfView", CFG.fovValue)
end

local function applyFullbright()
	if not CFG.fullbright then return end
	local lighting = Lighting
	setVisual(lighting, "Brightness", 3)
	setVisual(lighting, "ClockTime", 14)
	setVisual(lighting, "Ambient", Color3.fromRGB(160, 160, 160))
	setVisual(lighting, "OutdoorAmbient", Color3.fromRGB(160, 160, 160))
	setVisual(lighting, "GlobalShadows", false)
end

local function applyFog()
	if not CFG.removeFog then return end
	local lighting = Lighting
	setVisual(lighting, "FogStart", 0)
	setVisual(lighting, "FogEnd", 100000)
end

local function refreshVisuals()
	restoreAllVisuals()
	applyFov()
	applyFullbright()
	applyFog()
end

local removedSky, removedAtmosphere

local function applySky()
	if CFG.removeSky then
		if not removedSky then
			local sky = Lighting:FindFirstChildOfClass("Sky")
			if sky then removedSky = sky; sky.Parent = nil end
		end
		if not removedAtmosphere then
			local atmosphere = Lighting:FindFirstChildOfClass("Atmosphere")
			if atmosphere then removedAtmosphere = atmosphere; atmosphere.Parent = nil end
		end
	else
		if removedSky then pcall(function() removedSky.Parent = Lighting end) end
		if removedAtmosphere then pcall(function() removedAtmosphere.Parent = Lighting end) end
		removedSky, removedAtmosphere = nil, nil
	end
end

local removedEffects = {}

local function applyLowEffects()
	if CFG.removeParticles then
		for _, child in ipairs(Lighting:GetChildren()) do
			if child:IsA("BlurEffect") or child:IsA("DepthOfFieldEffect") or child:IsA("SunRaysEffect") then
				if not removedEffects[child] then
					removedEffects[child] = child.Parent
					child.Enabled = false
				end
			end
		end
	else
		for inst in pairs(removedEffects) do
			pcall(function() inst.Enabled = true end)
		end
		removedEffects = {}
	end
end

local rainbowTables, rainbowOriginals = {}, {}

local function scanBulletTables()
	local list, seen = {}, {}
	local function add(t)
		if type(t) == "table" and rawget(t, "BulletColor") ~= nil and not seen[t] then
			seen[t] = true
			list[#list + 1] = t
		end
	end
	local shared = getShared()
	if shared and type(shared.CurrTool) == "table" then add(shared.CurrTool) end
	if type(getgc) == "function" then
		for _, value in pairs(getgc(true)) do
			if type(value) == "table" then add(value) end
		end
	end
	return list
end

local rainbowIndex, rainbowNextScan = 0, 0
local function applyRainbowBullets()
	if not CFG.rainbowBullets then return end
	rainbowIndex = rainbowIndex + 0.02
	if rainbowIndex > 1 then rainbowIndex = rainbowIndex - 1 end
	local now = os.clock()
	local color = ColorSequence.new(Color3.fromHSV(rainbowIndex, 1, 1))
	if #rainbowTables == 0 or now >= rainbowNextScan then
		rainbowNextScan = now + 3
		local fresh = scanBulletTables()
		for _, t in ipairs(fresh) do
			if rainbowOriginals[t] == nil then rainbowOriginals[t] = t.BulletColor end
			rainbowTables[#rainbowTables + 1] = t
		end
	end
	for _, t in ipairs(rainbowTables) do
		pcall(function() t.BulletColor = color end)
	end
end

local function restoreRainbowBullets()
	for t, original in pairs(rainbowOriginals) do
		pcall(function() t.BulletColor = original end)
	end
	rainbowOriginals = {}
	rainbowTables = {}
end

local visualGroup = Tabs.Visual:AddLeftGroupbox("Camera", "camera")
local fxGroup = Tabs.Visual:AddRightGroupbox("Effects", "sparkles")

toggleOf(visualGroup, "FovChanger", "Camera FOV", CFG.fovChanger, function(state)
	CFG.fovChanger = state
	refreshVisuals()
end)
sliderOf(visualGroup, "FovValue", "FOV value", 40, 120, CFG.fovValue, 1, function(value)
	CFG.fovValue = value
	if CFG.fovChanger then applyFov() end
end)

toggleOf(fxGroup, "Fullbright", "Fullbright", CFG.fullbright, function(state)
	CFG.fullbright = state
	refreshVisuals()
end)
toggleOf(fxGroup, "RemoveFog", "Remove fog", CFG.removeFog, function(state)
	CFG.removeFog = state
	refreshVisuals()
end)
toggleOf(fxGroup, "RemoveSky", "Remove sky / atmosphere", CFG.removeSky, function(state)
	CFG.removeSky = state
	applySky()
end)
toggleOf(fxGroup, "RemoveParticles", "Disable heavy post effects", CFG.removeParticles, function(state)
	CFG.removeParticles = state
	applyLowEffects()
end)
toggleOf(fxGroup, "RainbowBullets", "Rainbow bullets (local)", CFG.rainbowBullets, function(state)
	CFG.rainbowBullets = state
	if not state then restoreRainbowBullets() end
end)

fxGroup:AddButton({
	Text = "Restore all visual settings",
	Func = function()
		restoreAllVisuals()
		restoreRainbowBullets()
		applySky()
		applyLowEffects()
		notify("Visual settings restored")
	end,
})

--//============================================================
--// Misc tab
--//============================================================
local statsLabel
local frames, fpsClock = 0, os.clock()
local fpsValue = 0

local function getPing()
	local ok, stats = pcall(function() return game:GetService("Stats") end)
	if not ok or not stats then return 0 end
	local ok2, item = pcall(function() return stats.Network.ServerStatsItem["Data Ping"] end)
	if ok2 and item then
		local ok3, value = pcall(function() return item:GetValue() end)
		if ok3 then return math.floor(value + 0.5) end
	end
	return 0
end

local function updateStats()
	if not statsLabel then return end
	local now = os.clock()
	if now - fpsClock >= 0.5 then
		fpsValue = math.floor(frames / (now - fpsClock) + 0.5)
		frames = 0
		fpsClock = now
	end
	local targetName = "-"
	if aimState.target then targetName = displayName(aimState.target) end
	local text = string.format(
		"FPS %d   Ping %d ms\nEntities %d   Target %s\nSilent %s   Rage %s   Trigger %s   ESP %s",
		fpsValue,
		getPing(),
		#refreshModels(false),
		targetName,
		CFG.silentAim and "on" or "off",
		CFG.rageEnabled and "on" or "off",
		CFG.triggerbot and "on" or "off",
		CFG.espEnabled and "on" or "off"
	)
	if type(statsLabel.SetText) == "function" then
		pcall(statsLabel.SetText, statsLabel, text)
	else
		statsLabel.Text = text
	end

	if weaponLabel then
		local shared = getShared()
		local tool = shared and shared.CurrTool
		local weaponText
		if type(tool) == "table" then
			local clip = tonumber(tool.WeaponFullClipAmmo) or 0
			local ammo = tonumber(tool.Ammo) or 0
			weaponText = string.format("%s   %d/%d", tostring(tool.Name or tool.WeaponName or "equipped"), ammo, clip)
		else
			weaponText = "No weapon equipped"
		end
		if type(weaponLabel.SetText) == "function" then
			pcall(weaponLabel.SetText, weaponLabel, weaponText)
		else
			weaponLabel.Text = weaponText
		end
	end
end

local miscGroup = Tabs.Misc:AddLeftGroupbox("Session", "settings")
local statsGroup = Tabs.Misc:AddRightGroupbox("Stats", "activity")

statsLabel = statsGroup:AddLabel("Collecting...")
statsGroup:AddLabel({
	Text = "FPS is measured locally; ping comes from Stats.Network. Bot/entity count comes from workspace.Entities.",
	DoesWrap = true,
})

miscGroup:AddButton({
	Text = "Copy Job ID",
	Func = function()
		if setclipboard then
			setclipboard(tostring(game.JobId))
			notify("Job ID copied")
		end
	end,
})

miscGroup:AddButton({
	Text = "Rejoin server",
	Func = function()
		pcall(function() TeleportService:TeleportToPlaceInstance(game.PlaceId, game.JobId, LocalPlayer) end)
	end,
})

miscGroup:AddButton({
	Text = "Unload script",
	Func = function()
		unloaded = true
		pcall(function() RunService:UnbindFromRenderStep("NovaRender") end)
		Hooks.uninstall()
		uninstallRecoilHook()
		restoreSpread()
		stopFly()
		resetESP()
		restoreRainbowBullets()
		restoreAllVisuals()
		applySky()
		if overlay.gui then pcall(function() overlay.gui:Destroy() end) end
		pcall(function() Library:Unload() end)
	end,
})

miscGroup:AddLabel({
	Text = "Insert opens/closes the menu. Settings are not saved between sessions.",
	DoesWrap = true,
})

--//============================================================
--// Unlock tab (client/visual only)
--//============================================================
unloaded = unloaded or false

local unlockHooks = {}

local function findModuleScript(name)
	local hit = ReplicatedStorage:FindFirstChild(name, true)
	if hit and hit:IsA("ModuleScript") then
		return moduleOf(hit), hit
	end
	return nil, nil
end

local function folderNames(packageName, subfolder)
	local names, seen = {}, {}
	local root = ReplicatedStorage:FindFirstChild(packageName)
	local folder = root and root:FindFirstChild(subfolder)
	if folder then
		for _, child in ipairs(folder:GetChildren()) do
			local name = child.Name
			if type(name) == "string" and name ~= "" and name ~= "Attachments" and not seen[name] then
				seen[name] = true
				names[#names + 1] = name
			end
		end
	end
	table.sort(names)
	return names
end

local function weaponIds()
	local names, seen = {}, {}
	local root = ReplicatedStorage:FindFirstChild("Weapons")
	local assets = root and root:FindFirstChild("Assets")
	local modules = root and root:FindFirstChild("Modules")
	local function add(name)
		if type(name) == "string" and name ~= "" and not seen[name] then
			seen[name] = true
			names[#names + 1] = name
		end
	end
	if assets then
		for _, child in ipairs(assets:GetChildren()) do add(child.Name) end
	end
	if modules then
		for _, child in ipairs(modules:GetChildren()) do
			if child:IsA("ModuleScript") then add(child.Name) end
		end
	end
	table.sort(names)
	return names
end

local CORE_MARKERS = {
	"OwnedWeapons",
	"OwnedKillIcons",
	"OwnedPassives",
	"ItemIndex",
	"Loadouts",
	"EquippedSkins",
	"Skins",
}

local function hasMarker(t)
	if type(t) ~= "table" then return false end
	for _, key in ipairs(CORE_MARKERS) do
		if rawget(t, key) ~= nil then return true end
	end
	return false
end

local function coreTables()
	local list, seen = {}, {}
	local function add(t)
		if type(t) ~= "table" or seen[t] or not hasMarker(t) then return end
		seen[t] = true
		list[#list + 1] = t
	end

	local menu = getMenuShared()
	if menu then
		add(menu)
		add(menu.CoreData)
		add(menu.MenuCoreData)
	end
	local handler = getActionHandler()
	if handler then
		add(handler)
		add(handler.Shared)
		add(handler.CoreData)
	end
	local shared = getShared()
	if shared then add(shared) end

	if type(getgc) ~= "function" then return list end
	local found, visited = 0, 0
	local ok, registry = pcall(getgc, true)
	if not ok or type(registry) ~= "table" then return list end
	for _, value in pairs(registry) do
		if type(value) == "table" then
			visited = visited + 1
			if hasMarker(value) then
				found = found + 1
				add(value)
			elseif found < 400 then
				if type(rawget(value, "CoreData")) == "table" then add(value.CoreData) end
				if type(rawget(value, "MenuCoreData")) == "table" then add(value.MenuCoreData) end
			end
			if visited > 400000 then break end
		end
	end
	return list
end

local function patchOwnedSets(ids, icons, passives, skins)
	local tables = coreTables()
	local touched = 0
	for _, t in ipairs(tables) do
		if type(t.OwnedWeapons) == "table" then
			for _, id in ipairs(ids) do t.OwnedWeapons[id] = true end
			touched = touched + 1
		end
		if type(t.ItemIndex) == "table" and type(t.ItemIndex.Weapons) == "table" then
			for _, id in ipairs(ids) do t.ItemIndex.Weapons[id] = true end
			touched = touched + 1
		end
		if type(t.OwnedKillIcons) == "table" then
			for _, name in ipairs(icons) do t.OwnedKillIcons[name] = true end
			touched = touched + 1
		end
		if type(t.OwnedPassives) == "table" then
			for _, name in ipairs(passives) do
				t.OwnedPassives[name] = true
				t.OwnedPassives[(tostring(name):gsub("%s+", ""))] = true
			end
			touched = touched + 1
		end
		if type(t.OwnedSkins) == "table" then
			for _, name in ipairs(skins) do t.OwnedSkins[name] = true end
			touched = touched + 1
		end
	end
	return touched
end

local function refreshLoadouts()
	local loadout = childOf(LocalPlayer:FindFirstChild("PlayerGui"), "MenuUI", "MenuLocal", "Loadout")
	for _, name in ipairs({ "WeaponSelection", "LoadoutSelection" }) do
		local child = loadout and loadout:FindFirstChild(name)
		local module = moduleOf(child) or child
		if type(module) == "table" and type(module.RefreshLoadout) == "function" then
			pcall(module.RefreshLoadout, module)
		end
	end
end

local function installUnlockHooks()
	local menuMod = findModuleScript("MenuMod")
	if menuMod and type(menuMod.IsWeaponUnlocked) == "function" and not unlockHooks.menu then
		unlockHooks.menu = { tbl = menuMod, key = "IsWeaponUnlocked", original = menuMod.IsWeaponUnlocked }
		pcall(function() menuMod.IsWeaponUnlocked = function() return true end end)
	end

	local controller = moduleOf(childOf(LocalPlayer:FindFirstChild("PlayerGui"), "ControllerGUI", "NewMainLocal"))
	if controller and type(controller.IsAdminUnlockAllLoadout) == "function" and not unlockHooks.controller then
		unlockHooks.controller = {
			tbl = controller,
			key = "IsAdminUnlockAllLoadout",
			original = controller.IsAdminUnlockAllLoadout,
		}
		pcall(function() controller.IsAdminUnlockAllLoadout = function() return true end end)
	end
end

local function removeUnlockHooks()
	for name, entry in pairs(unlockHooks) do
		pcall(function() entry.tbl[entry.key] = entry.original end)
		unlockHooks[name] = nil
	end
end

local unlockGroup = Tabs.Unlock:AddLeftGroupbox("Loadout", "lock-open")
local cosmeticGroup = Tabs.Unlock:AddRightGroupbox("Cosmetics", "sparkle")

unlockGroup:AddButton({
	Text = "Install unlock hooks",
	Func = function()
		installUnlockHooks()
		notify("Unlock hooks installed (client side)")
	end,
})

unlockGroup:AddButton({
	Text = "Unlock all weapons",
	Func = function()
		local ids = weaponIds()
		installUnlockHooks()
		local touched = patchOwnedSets(ids, {}, {}, {})
		refreshLoadouts()
		notify(string.format("%d weapon ids applied to %d tables", #ids, touched))
	end,
})

unlockGroup:AddButton({
	Text = "Unlock all kill effects",
	Func = function()
		local icons = folderNames("KillVFX", "Modules")
		local touched = patchOwnedSets({}, icons, {}, {})
		refreshLoadouts()
		notify(string.format("%d kill effects applied to %d tables", #icons, touched))
	end,
})

unlockGroup:AddButton({
	Text = "Unlock all passives",
	Func = function()
		local passives = folderNames("Passives", "Modules")
		local touched = patchOwnedSets({}, {}, passives, {})
		notify(string.format("%d passives applied to %d tables", #passives, touched))
	end,
})

unlockGroup:AddButton({
	Text = "Remove unlock hooks",
	Func = function()
		removeUnlockHooks()
		notify("Unlock hooks removed")
	end,
})

unlockGroup:AddLabel({
	Text = "These changes are local only. The server still validates what you own, so other players and matchmaking can ignore them. Nothing here grants server-side assets.",
	DoesWrap = true,
})

--//============================================================
--// Event tab
--//============================================================
local function safeModule(name)
	local module = findModuleScript(name)
	if module then return module end
	return nil
end

local function classicQuestIds()
	local sharedModule = safeModule("ClassicEventShared")
	local ids = {}
	if type(sharedModule) == "table" then
		local questData = sharedModule.QUEST_DATA
		local quests = questData and questData.Quests
		local random = quests and quests.Random
		if type(random) == "table" then
			for _, entry in pairs(random) do
				local id = type(entry) == "table" and (entry.Id or entry.ID or entry.id) or entry
				if id ~= nil then ids[#ids + 1] = id end
			end
		end
	end
	return ids
end

local function classicWeaponEntries()
	local sharedModule = safeModule("ClassicEventShared")
	local list = {}
	if type(sharedModule) == "table" then
		local individual = sharedModule.IndividualWeapons
		if type(individual) == "table" then
			for _, entry in pairs(individual) do
				if type(entry) == "table" and entry.Name then
					list[#list + 1] = entry
				end
			end
		end
	end
	return list
end

local function passShopItems()
	local util = safeModule("BattlepassUtil")
	local list = {}
	local shop = type(util) == "table" and util.PassPointsShop
	local items = type(shop) == "table" and shop.Items
	if type(items) == "table" then
		for _, entry in pairs(items) do
			if type(entry) == "table" and (entry.ItemId or entry.Id) then
				list[#list + 1] = entry
			end
		end
	end
	return list
end

local function claimBattlepassRange()
	callRemote("GetBattlepassData")
	for index = 1, 120 do
		callRemote("TryClaimBattlepassItem", index, false)
		callRemote("TryClaimBattlepassItem", index, true)
		if index % 10 == 0 then
			task.wait(0.15)
		end
	end
end

local eventGroup = Tabs.Event:AddLeftGroupbox("Auto claim", "calendar")
local actionsGroup = Tabs.Event:AddRightGroupbox("Manual actions", "gift")

toggleOf(eventGroup, "AutoWeekly", "Claim weekly bonus", CFG.autoWeekly, function(state) CFG.autoWeekly = state end)
toggleOf(eventGroup, "AutoSpecial", "Claim special quest reward", CFG.autoSpecial, function(state) CFG.autoSpecial = state end)
toggleOf(eventGroup, "AutoClassic", "Claim classic event quests", CFG.autoClassic, function(state) CFG.autoClassic = state end)
toggleOf(eventGroup, "AutoBattlepass", "Claim battlepass items", CFG.autoBattlepass, function(state) CFG.autoBattlepass = state end)
toggleOf(eventGroup, "AutoSpin", "Spin wheel", CFG.autoSpin, function(state) CFG.autoSpin = state end)
sliderOf(eventGroup, "EventInterval", "Interval (seconds)", 2, 60, CFG.eventInterval, 1, function(value) CFG.eventInterval = value end)

actionsGroup:AddButton({
	Text = "Claim weekly bonus",
	Func = function()
		local result = callRemote("ClaimWeeklyBonus")
		notify("Weekly bonus: " .. tostring(result))
	end,
})

actionsGroup:AddButton({
	Text = "Claim special quest reward",
	Func = function()
		local result = callRemote("ClaimSpecialQuestReward")
		notify("Special quest: " .. tostring(result))
	end,
})

actionsGroup:AddButton({
	Text = "Claim all classic event quests",
	Func = function()
		local ids = classicQuestIds()
		for _, id in ipairs(ids) do
			callRemote("ClaimClassicEventQuest", id)
			task.wait(0.05)
		end
		notify(string.format("Claimed %d classic quests", #ids))
	end,
})

actionsGroup:AddButton({
	Text = "Claim battlepass (1-120)",
	Func = function()
		task.spawn(function()
			claimBattlepassRange()
			notify("Battlepass claim sweep finished")
		end)
	end,
})

actionsGroup:AddButton({
	Text = "Claim all battlepass items",
	Func = function()
		local result = callRemote("TryClaimAllBattlepassItems")
		notify("Claim all: " .. tostring(result))
	end,
})

actionsGroup:AddButton({
	Text = "Spin wheel",
	Func = function()
		local result = callRemote("SpinWheel")
		notify("Spin: " .. tostring(result))
	end,
})

actionsGroup:AddButton({
	Text = "Buy classic event weapons",
	Func = function()
		local entries = classicWeaponEntries()
		for _, entry in ipairs(entries) do
			callRemote("RequestPurchaseClassicEventItem", entry.Name)
			task.wait(0.1)
		end
		notify(string.format("Purchase requests sent for %d items (spends event currency)", #entries))
	end,
})

actionsGroup:AddButton({
	Text = "Buy pass points shop items",
	Func = function()
		local items = passShopItems()
		for _, entry in ipairs(items) do
			callRemote("BuyPassPointsShopItem", entry.ItemId or entry.Id)
			task.wait(0.1)
		end
		notify(string.format("Purchase requests sent for %d items (spends pass points)", #items))
	end,
})

actionsGroup:AddLabel({
	Text = "Purchases spend real in-game currency. Claim loops are rate limited by the server; keep the interval at 5 s or higher.",
	DoesWrap = true,
})

--//============================================================
--// Event automation loop
--//============================================================
task.spawn(function()
	while not unloaded do
		if CFG.autoWeekly or CFG.autoSpecial or CFG.autoClassic or CFG.autoBattlepass or CFG.autoSpin then
			if CFG.autoWeekly then pcall(callRemote, "ClaimWeeklyBonus") end
			if CFG.autoSpecial then pcall(callRemote, "ClaimSpecialQuestReward") end
			if CFG.autoClassic then
				for _, id in ipairs(classicQuestIds()) do
					pcall(callRemote, "ClaimClassicEventQuest", id)
				end
			end
			if CFG.autoBattlepass then pcall(claimBattlepassRange) end
			if CFG.autoSpin then pcall(callRemote, "SpinWheel") end
		end
		task.wait(math.max(CFG.eventInterval, 2))
	end
end)

--//============================================================
--// Target tracking + render loop
--//============================================================
--// UI hardening: vertical scrolling for every tab container
function Util.root()
	local lib = Library
	if type(lib) ~= "table" then return nil end
	local root = lib.RootFrame
	if root == nil and lib.Window ~= nil then root = lib.Window.MainFrame end
	return root
end

function Util.tuneScroll(frame)
	pcall(function()
		frame.ScrollingEnabled = true
		frame.ScrollingDirection = Enum.ScrollingDirection.Y
		frame.ClipsDescendants = true
		frame.ElasticBehavior = Enum.ElasticBehavior.Never
		if (frame.ScrollBarThickness or 0) < 5 then frame.ScrollBarThickness = 5 end
		if (frame.ScrollBarImageTransparency or 0) < 0.35 then frame.ScrollBarImageTransparency = 0.35 end

		local height = 0
		local count = 0
		for _, child in ipairs(frame:GetChildren()) do
			if child:IsA("GuiObject") and child.Visible then
				count = count + 1
				height = height + child.AbsoluteSize.Y
			end
		end
		local layout = frame:FindFirstChildOfClass("UIListLayout")
		if layout and count > 1 then
			height = height + (count - 1) * layout.Padding.Offset
		end
		local pad = frame:FindFirstChildOfClass("UIPadding")
		if pad then
			height = height + pad.PaddingTop.Offset + pad.PaddingBottom.Offset
		end
		if height > 1 then
			local canvas = frame.AbsoluteCanvasSize.Y
			if frame.AutomaticCanvasSize == Enum.AutomaticSize.None or canvas < height - 3 then
				frame.AutomaticCanvasSize = Enum.AutomaticSize.None
				frame.CanvasSize = UDim2.fromOffset(0, math.ceil(height))
			end
		end
	end)
end

function Util.hardenTabScrolling()
	local now = os.clock()
	if now - (Util.scrollStamp or 0) < 2.5 then return end
	Util.scrollStamp = now

	local root = Util.root()
	if root then
		local function walk(node, depth)
			if depth > 12 then return end
			if node:IsA("ScrollingFrame") then Util.tuneScroll(node) end
			for _, child in ipairs(node:GetChildren()) do
				if child:IsA("GuiObject") then walk(child, depth + 1) end
			end
		end
		pcall(walk, root, 0)
	end
	for index = #Util.frames, 1, -1 do
		local frame = Util.frames[index]
		if frame and frame.Parent then
			Util.tuneScroll(frame)
		else
			table.remove(Util.frames, index)
		end
	end
end

function Util.updateRageStatus()
	local label = Util.rageStatusLabel
	if not label then return end
	local modules = Rage.refresh(false)
	local names = { "shot", "hitboxes", "trace", "prediction", "codec", "render" }
	local found = 0
	for index = 1, #names do
		if modules[names[index]] ~= nil then found = found + 1 end
	end
	local text
	if modules.shot and modules.hitboxes and modules.trace then
		text = "Entity modules: " .. found .. "/6 - trace pick"
	elseif modules.shot then
		text = "Entity modules: " .. found .. "/6 - part fallback"
	else
		text = "Entity modules: none - part fallback"
	end
	if CFG.rageEnabled and CFG.rageSpin and modules.codec then
		text = text .. " + spin"
	end
	if type(label.SetText) == "function" then
		pcall(label.SetText, label, text)
	else
		pcall(function() label.Text = text end)
	end
end

local targetClock = 0
local espClock = 0

local function targetStep(dt)
	local wants = CFG.triggerbot or CFG.autoFire or CFG.silentAim or CFG.cameraAim or CFG.rageEnabled
	if not wants then
		aimState.target, aimState.part, aimState.point = nil, nil, nil
		return
	end
	targetClock = targetClock + dt
	if targetClock < 1 / 30 then return end
	targetClock = 0
	local cam = Workspace.CurrentCamera
	if CFG.rageEnabled and cam then
		local t, p, point = Rage.pick(cam.CFrame.Position, CFG.rageRange, CFG.ragePart)
		if t then
			aimState.target, aimState.part, aimState.point = t, p, point
			return
		end
	end
	aimState.target, aimState.part, aimState.point = pickTarget(CFG.aimFov, CFG.aimRange, true)
end

local function renderStep(dt)
	if unloaded then return end
	frames = frames + 1
	targetStep(dt)
	if CFG.triggerbot or CFG.autoFire or CFG.rageEnabled or CFG.fastFire then
		pcall(operate, os.clock())
	end
	updateFovCircle()
	cameraAimStep(dt)
	updateESP()
	if CFG.rainbowBullets then applyRainbowBullets() end
	if CFG.infiniteAmmo then
		local sharedNow = getShared()
		if sharedNow and sharedNow.CurrTool then applyAmmo(sharedNow.CurrTool) end
	end

	espClock = espClock + dt
	if espClock >= 0.6 then
		espClock = 0
		syncESP()
		updateStats()
		if Hooks.wanted() then
			Hooks.install()
		else
			Hooks.uninstall()
		end
		if CFG.noRecoil and not recoilModule then installRecoilHook() end
		Util.hardenTabScrolling()
		Util.updateRageStatus()
	end
end

RunService:BindToRenderStep("NovaRender", Enum.RenderPriority.Camera.Value + 2, renderStep)

task.spawn(function()
	while not unloaded do
		task.wait(0.15)
		if unloaded then break end
		applyMovement()
		pcall(operate, os.clock())
	end
end)

--//============================================================
--// Boot notice
--//============================================================
notify("Loaded from " .. tostring(librarySource))
