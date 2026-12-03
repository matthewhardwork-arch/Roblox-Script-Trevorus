-- =========================================================================
-- Hunting Together Hub (v10.35)
-- เกม: 🎃 [HALLOWEEN] Hunting Together (Beta Test) · place 117483759937632
-- Modules: Character Stats Style GUI · Ground-Truth Farm Automation · Settings
--
-- ⚠️ กติกาการแก้ไฟล์นี้ — บังคับสำหรับทุกคน/ทุก agent ที่เข้ามาแก้
--    1. แก้ logic เมื่อไร ให้ bump เลขเวอร์ชันบรรทัดบน (vX.Y → vX.Y+1)
--       และแก้ให้ตรงกันทุกจุด: ป้าย GUI · ค่าที่ hub API คืน · ข้อความตอนโหลดเสร็จ
--       (grep เลขเก่าก่อนส่ง)
--    2. บันทึกสิ่งที่แก้ลง CHANGELOG นอกไฟล์สคริปต์:
--         .workbuddy-ai/memory/Hunting Together_CHANGELOG.md
-- =========================================================================

local VERSION = "10.35"
local HUB_KEY = "HuntingTogetherHub"
local GUI_NAME = "HuntingTogetherHubGui"
local CFG_FILE = "HuntingTogether_Config.json"

-- ===== 1. ตรวจสอบสภาพแวดล้อมและความพร้อมของ Client (Auto-Execute Resilience) =====
local EXEC = { env = getgenv() }
for _, name in ipairs({ "readfile", "writefile", "isfile", "isfolder", "makefolder", "firesignal", "queue_on_teleport", "hookfunction", "hookmetamethod", "getgc", "getinfo", "getconstants", "getupvalues", "setupvalue", "getconnections", "fireproximityprompt", "filtergc" }) do
	EXEC[name] = rawget(EXEC.env, name) or (debug and debug[name])
end

do
	local deadline = os.clock() + 60
	while not game:IsLoaded() and os.clock() < deadline do
		task.wait(0.1)
	end
	if not game:IsLoaded() then
		EXEC.env.HuntingTogetherHub_Loaded = false
		return warn("[Hunting Together Hub] เกมยังโหลดไม่สมบูรณ์ — ขอยกเลิกการโหลด")
	end
end

local Players = game:GetService("Players")
local LocalPlayer = Players.LocalPlayer
if not LocalPlayer then
	local t0 = tick()
	repeat
		task.wait(0.1)
		LocalPlayer = Players.LocalPlayer
	until LocalPlayer ~= nil or (tick() - t0) > 60
end
if not LocalPlayer then
	EXEC.env.HuntingTogetherHub_Loaded = false
	return warn("[Hunting Together Hub] LocalPlayer ยังไม่พร้อม — ขอยกเลิกการโหลด")
end

local PlayerGui = LocalPlayer:WaitForChild("PlayerGui", 60)
if not PlayerGui then
	EXEC.env.HuntingTogetherHub_Loaded = false
	return warn("[Hunting Together Hub] PlayerGui ยังไม่พร้อม — ขอยกเลิกการโหลด")
end

-- ===== 2. Services =====
local RunService = game:GetService("RunService")
local UIS = game:GetService("UserInputService")
local HttpService = game:GetService("HttpService")
local GuiService = game:GetService("GuiService")
local TeleportService = game:GetService("TeleportService")
local TweenService = game:GetService("TweenService")
local CollectionService = game:GetService("CollectionService")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local PathfindingService = game:GetService("PathfindingService")
local VirtualUser = game:GetService("VirtualUser")
local okVim, VIM = pcall(game.GetService, game, "VirtualInputManager")
if not okVim then VIM = nil end

-- ===== 3. ล้าง Instance และ Connection เก่า (Idempotency & Safe Unload) =====
local prev = rawget(EXEC.env, HUB_KEY)
local prevConfig = nil
if type(prev) == "table" then
	if type(prev.Config) == "table" then
		prevConfig = {}
		for k, v in pairs(prev.Config) do
			prevConfig[k] = v
		end
	end
	if type(prev.Unload) == "function" then
		pcall(prev.Unload, prev, false, true)
	end
end

-- กำหนด Token หลัง prev.Unload() เสมอ เพื่อป้องกัน Token Desync (ทำให้ Worker ลูปไม่หลุด)
EXEC.env.HuntingTogetherHub_Token = (EXEC.env.HuntingTogetherHub_Token or 0) + 1
local MY_TOKEN = EXEC.env.HuntingTogetherHub_Token

local function cleanOldGuis(name)
	local containers = {}
	pcall(function() if gethui then table.insert(containers, gethui()) end end)
	pcall(function() table.insert(containers, game:GetService("CoreGui")) end)
	pcall(function()
		local rbxGui = game:GetService("CoreGui"):FindFirstChild("RobloxGui")
		if rbxGui then table.insert(containers, rbxGui) end
	end)
	pcall(function() table.insert(containers, PlayerGui) end)
	for _, c in ipairs(containers) do
		pcall(function()
			for _, g in ipairs(c:GetChildren()) do
				if g.Name == name then
					g:Destroy()
				end
			end
		end)
	end
end

cleanOldGuis(GUI_NAME)

-- กวาดล้าง Ghost Event Connections และ Ghost HUB Instances ที่ตกค้างจากเวอร์ชันเก่าในเซสชันเดิม
local function purgeAllGhostConnections()
	if type(EXEC.getconnections) ~= "function" then return end
	local getInfoFn = EXEC.getinfo or (debug and debug.getinfo)
	local getUpvalsFn = EXEC.getupvalues or (debug and debug.getupvalues)

	local function inspectFnForGhostHub(fn, depth, visited)
		if type(getUpvalsFn) ~= "function" or type(fn) ~= "function" or depth > 2 then
			return false
		end
		if visited[fn] then
			return false
		end
		visited[fn] = true
		local found = false
		local okUv, uvs = pcall(getUpvalsFn, fn)
		if okUv and type(uvs) == "table" then
			for _, uv in pairs(uvs) do
				if type(uv) == "table" and type(uv.Connections) == "table" and uv.Alive ~= nil then
					found = true
					uv.Alive = false
					for _, oldConn in ipairs(uv.Connections) do
						pcall(function() oldConn:Disconnect() end)
					end
					table.clear(uv.Connections)
				elseif type(uv) == "function" and depth < 2 then
					if inspectFnForGhostHub(uv, depth + 1, visited) then
						found = true
					end
				end
			end
		end
		return found
	end

	local function disconnectExecSignal(sig, ghostOnly)
		if not sig then return end
		local okConn, conns = pcall(EXEC.getconnections, sig)
		if not okConn or type(conns) ~= "table" then return end
		for _, c in ipairs(conns) do
			local fn = c.Function
			if fn then
				local isExec = false
				if not ghostOnly and type(getInfoFn) == "function" then
					local okInfo, info = pcall(getInfoFn, fn)
					if okInfo and info and info.source and (info.source:find("loadstring") or info.source == "=") then
						isExec = true
					end
				end
				-- ค้นหาตาราง Ghost HUB เก่าใน Upvalues (รวม nested helper) เพื่อสั่งปิด Alive = false และ Disconnect ทุก Connection ที่สะสมค้างอยู่
				if inspectFnForGhostHub(fn, 0, {}) then
					isExec = true
				end
				if isExec then
					pcall(function() c:Disconnect() end)
				end
			end
		end
	end

	local attrSignals = {
		"GearJson", "StorageGearJson", "LocksJson", "EquipJson", "WeaponId",
		"BagSlotsUsed", "Silver", "AutoOn", "LumiSprintLock", "BotReviveWalk", "LumiFollowUserId",
		"LumiBaseSpeed", "SpeedPct", "MountId", "LumiSprinting", "TrickBatsSlow",
		"HuntGachaFXOpen", "IntroCutscenePlaying", "IntroLoadingDone", "DungeonDowned", "Sitting"
	}
	for _, sigName in ipairs(attrSignals) do
		local ok, sig = pcall(LocalPlayer.GetAttributeChangedSignal, LocalPlayer, sigName)
		if ok and sig then
			disconnectExecSignal(sig)
		end
	end

	-- ตรวจจับ Ghost Heartbeat / Character Connections เฉพาะที่เป็นของ HUB เวอร์ชันเก่า (ghostOnly = true ไม่แตะสคริปต์เกมหรือเครื่องมืออื่น)
	pcall(function()
		disconnectExecSignal(RunService.Heartbeat, true)
	end)
	local curChar = LocalPlayer.Character
	if curChar then
		for _, cSigName in ipairs({ "TrickBatsSlow", "LumiWarpIn" }) do
			local ok, sig = pcall(curChar.GetAttributeChangedSignal, curChar, cSigName)
			if ok and sig then
				disconnectExecSignal(sig, true)
			end
		end
		local curHum = curChar:FindFirstChildOfClass("Humanoid")
		if curHum then
			pcall(function()
				disconnectExecSignal(curHum:GetPropertyChangedSignal("WalkSpeed"), true)
			end)
		end
	end

	local pgui = LocalPlayer:FindFirstChild("PlayerGui")
	if pgui then
		local lumi = pgui:FindFirstChild("LumiInventory")
		if lumi then
			local win = lumi:FindFirstChild("InventoryWindow", true)
			if win then
				pcall(function() disconnectExecSignal(win:GetPropertyChangedSignal("Visible")) end)
				local sf = win:FindFirstChild("ScrollingFrame", true)
				if sf then
					disconnectExecSignal(sf.ChildAdded)
					for _, cell in ipairs(sf:GetChildren()) do
						if cell:IsA("TextButton") then
							disconnectExecSignal(cell.MouseButton1Click)
						end
					end
				end
				for _, tabName in ipairs({ "all", "item", "armor", "weapon", "garment", "shoes", "ring", "card" }) do
					local tabBtn = win:FindFirstChild(tabName, true)
					if tabBtn and tabBtn:IsA("TextButton") then
						disconnectExecSignal(tabBtn.MouseButton1Click)
					end
				end
				local searchBox = win:FindFirstChild("SearchBox", true)
				if searchBox and searchBox:IsA("TextBox") then
					pcall(function() disconnectExecSignal(searchBox:GetPropertyChangedSignal("Text")) end)
				end
			end
			local popup = lumi:FindFirstChild("ItemPopup")
			if popup then
				pcall(function() disconnectExecSignal(popup:GetPropertyChangedSignal("Visible")) end)
				local head = popup:FindFirstChild("Head")
				local title = head and head:FindFirstChild("Title")
				if title then
					pcall(function() disconnectExecSignal(title:GetPropertyChangedSignal("Text")) end)
				end
			end
		end

		for _, screenName in ipairs({ "LumiBagScreen", "HuntShop", "HuntReroll", "LumiRefine", "HuntStorage" }) do
			local scr = pgui:FindFirstChild(screenName)
			if scr then
				pcall(function() disconnectExecSignal(scr:GetPropertyChangedSignal("Enabled")) end)
			end
		end
	end
end
if prev ~= nil then
	purgeAllGhostConnections()
end

-- ล้างป้าย Tier และ/หรือ Hook Attributes (รองรับโหมด onlyHooks ตอน Hot-Reload เพื่อไม่ให้ป้ายกระพริบหาย และโหมด onlyBadges ตอนกดปิดฟีเจอร์)
local function purgeAllTierBadgesAndHooks(onlyHooks, onlyBadges)
	local pgui = LocalPlayer:FindFirstChild("PlayerGui")
	if not pgui then return end
	local doBadges = not onlyHooks
	local doHooks = not onlyBadges

	-- 1. LumiInventory: ล้างป้ายทั้งหมดและรีเซ็ต Hook Attributes ให้สคริปต์ใหม่ผูก Event ได้สดใหม่ 100%
	local lumi = pgui:FindFirstChild("LumiInventory")
	if lumi then
		for _, d in ipairs(lumi:GetDescendants()) do
			if doBadges then
				if d.Name == "TierBadge" or d.Name == "PopupTierBadge" or d.Name == "StarBadge" or d.Name == "PopupStarBadge" or d.Name == "RerollDetailStarBadge" or d.Name == "StarShadow" then
					pcall(d.Destroy, d)
				elseif d.Name == "ItemCount" and d:IsA("TextLabel") then
					d.Visible = true
					d.Position = UDim2.new(1, -67, 0, 1)
				end
			end
			if doHooks then
				if d:GetAttribute("TierClickHooked") then d:SetAttribute("TierClickHooked", nil) end
				if d:GetAttribute("TierChildHooked") then d:SetAttribute("TierChildHooked", nil) end
				if d:GetAttribute("TierReactiveHooked") then d:SetAttribute("TierReactiveHooked", nil) end
				if d:GetAttribute("TierPopupHooked") then d:SetAttribute("TierPopupHooked", nil) end
				if d:GetAttribute("TierTitleHooked") then d:SetAttribute("TierTitleHooked", nil) end
			end
		end
	end

	-- 2. LumiBagScreen: ล้าง Overlay และป้ายสวมใส่ พร้อมรีเซ็ต Hook Attributes
	local bagScreen = pgui:FindFirstChild("LumiBagScreen")
	if bagScreen then
		if doBadges then
			local overlay = bagScreen:FindFirstChild("LumiEquipTierOverlay")
			if overlay then pcall(overlay.Destroy, overlay) end
		end
		for _, d in ipairs(bagScreen:GetDescendants()) do
			if doBadges then
				if d.Name == "TierBadge" or d.Name == "StarBadge" or d.Name:match("^EquipTierBadge_") or d.Name:match("^EquipStarBadge_") then
					pcall(d.Destroy, d)
				elseif d.Name == "Count" and d:IsA("TextLabel") then
					d.Visible = true
				end
			end
			if doHooks then
				if d:GetAttribute("TierClickHooked") then d:SetAttribute("TierClickHooked", nil) end
			end
		end
	end

	-- 3. HuntShop
	local huntShop = pgui:FindFirstChild("HuntShop")
	if huntShop and doBadges then
		for _, d in ipairs(huntShop:GetDescendants()) do
			if d.Name == "TierBadge" or d.Name == "StarBadge" then
				pcall(d.Destroy, d)
			end
		end
	end

	-- 4. HuntReroll (ร้านสุ่ม Stats)
	local huntReroll = pgui:FindFirstChild("HuntReroll")
	if huntReroll then
		for _, d in ipairs(huntReroll:GetDescendants()) do
			if doBadges then
				if d.Name == "TierBadge" or d.Name == "PopupTierBadge" or d.Name == "StarBadge" or d.Name == "PopupStarBadge" or d.Name == "RerollDetailStarBadge" or d.Name == "StarShadow" then
					pcall(d.Destroy, d)
				end
			end
			if doHooks then
				if d:GetAttribute("TierRerollHooked") then d:SetAttribute("TierRerollHooked", nil) end
				if d:GetAttribute("TierDetailHooked") then d:SetAttribute("TierDetailHooked", nil) end
				if d:GetAttribute("BoundRef") then d:SetAttribute("BoundRef", nil) end
				if d:GetAttribute("TierRerollClicked") then d:SetAttribute("TierRerollClicked", nil) end
			end
		end
	end

	-- 5. LumiRefine (ร้านตีบวก)
	local lumiRefine = pgui:FindFirstChild("LumiRefine")
	if lumiRefine then
		for _, d in ipairs(lumiRefine:GetDescendants()) do
			if doBadges then
				if d.Name == "TierBadge" or d.Name == "PopupTierBadge" or d.Name == "StarBadge" or d.Name == "StarShadow" then
					pcall(d.Destroy, d)
				end
			end
			if doHooks then
				if d:GetAttribute("TierRefineHooked") then d:SetAttribute("TierRefineHooked", nil) end
			end
		end
	end

	-- 6. HuntStorage (คลังเก็บของ)
	local huntStorage = pgui:FindFirstChild("HuntStorage")
	if huntStorage then
		for _, d in ipairs(huntStorage:GetDescendants()) do
			if doBadges then
				if d.Name == "TierBadge" or d.Name == "StarBadge" or d.Name == "StarShadow" then
					pcall(d.Destroy, d)
				end
			end
			if doHooks then
				if d:GetAttribute("BoundRef") then d:SetAttribute("BoundRef", nil) end
				if d:GetAttribute("TierStorageHooked") then d:SetAttribute("TierStorageHooked", nil) end
			end
		end
	end
end
-- ตอนเริ่มโหลดสคริปต์ใหม่: ล้างเฉพาะ Hook Attributes เพื่อไม่ให้ป้ายที่แสดงอยู่บนจอกระพริบหาย (ส่วนป้ายจะถูก In-Place Mutate หรือลบตาม Config ทันทีที่โหลดเสร็จ)
purgeAllTierBadgesAndHooks(true, false)

-- ===== 4. State Management (ยุบลงตารางเดียวเพื่อคุม Register Limit) =====
local HUB = {
	Version = VERSION,
	Alive = true,
	Navigating = false,
	Dodging = false,
	IsHomeWarping = false,
	LastHomeWarpTrigger = 0,
	IsSellingRoutineActive = false,
	IsWorldBossRoutineActive = false,
	WorldBossState = {
		active = false,
		phase = "idle",
		bossName = "",
		noticedAt = 0,
		noticeExpiresAt = 0,
		endsAt = 0,
		lastWarpedAt = 0,
		bossDefeatedAt = 0,
		sawGateInTown = false,
		gateMissingSince = 0,
		gatePos = nil,
	},
	_autoPlayOpLock = false,
	_autoPlayOpLockAt = 0,
	CollectingSkull = false,
	ActiveSkullPos = nil,
	IsCollectingBossDrops = false,
	FarmAnchor = nil,
	OriginCFrame = nil,
	OriginAutoOn = nil,
	LastManualMoveTime = 0,
	_manualMoveInputAt = 0,
	BotTurnedOnAuto = false,
	UserDisabledAuto = false,
	Connections = {},
	UI = {},
	Config = {
		antiAfk = true,
		autoRejoin = true,
		autoSave = true,
		autoOpenBox = false,
		autoClaim = false,
		autoDodge = false,
		dodgeRedZones = true,
		dodgeGreenZones = true,
		dodgeBuffer = 4.0,
		targetSprint = true,
		autoPlayDungeon = false,
		dungeonCollectSkulls = true,
		dungeonAutoExitChest = true,
		dungeonOpenChests = true,
		dungeonAttackBackBoss = true,
		dungeonLightCandles = true,
		dungeonCandleOrder = "nearest",
		dungeonAfterClear = "wait",
		speedBoostOn = false,
		speedBoostPct = 15,
		speedBaseClean = 0,
		autoJoinDungeon = false,
		dungeonAutoJoin = true,
		dungeonCryptJoinDelay = 10, -- 0 | 10 | 20 (วินาที สำหรับ Halloween Crypt)
		dungeonGoldJoinDelay = 10, -- 0 | 10 | 20 (วินาที สำหรับ Goblin Gold)
		dungeonJoinDelay = 10, -- Fallback / Legacy (วินาที)
		dungeonSelected = "halloween",
		dungeonGoldPriority = "auto", -- "auto" (เกมเล่นเอง), "barrel" (ช่วยถังทอง), "nearest" (มอนใกล้สุด)
		dungeonGoldHuntSpecial = true,
		dungeonDifficulty = "easy",
		dungeonAutoBuyKey = true,
		dungeonAutoReady = true,
		itemTierBadges = false,
		autoLock = false,
		autoLockTiers = {
			SS = true,
			S = true,
			A = false,
			B = false,
			C = false,
			D = false,
			F = false,
		},
		autoLockStars = {
			Rainbow = true,
			Gold = true,
			Silver = true,
		},
		autoLockGameTiers = {
			[1] = false,
			[2] = false,
			[3] = false,
			[4] = false,
			[5] = true,
			[6] = true,
		},
		autoLockSets = {
			all = true,
			warrior = true,
			archmage = true,
			guardian = true,
			gale = true,
			luckystar = true,
			azurestar = true,
			blackstar = true,
			bloodlord = true,
			none = true,
		},
		autoLockEquipRules = {},
		autoSalvage = false,
		autoSalvageThresholdPct = 85,
		autoSell = false,
		autoSellThresholdPct = 85,
		autoSellJunk = true,
		autoSellGear = true,
		autoFarmBoss = false,
		autoWorldBoss = false,
		autoWorldBossElementCoat = true,
		farmBossList = {
			Boss01 = false,
			Boss02 = true,
			Boss03 = true,
			Boss04 = false,
			Boss05 = false,
		},
		autoStartGame = true,
		maxLootBoxMiniboss = 1,
		bossPreSpawnThreshold = 15,
		iconPos = { ScaleX = 0, OffsetX = 346, ScaleY = 0, OffsetY = 10 },
		fpsBoost = false,
	},
	Stats = {
		afkCount = 0,
		lastAfkTime = 0,
		lastSavedTime = 0,
		rejoinAttempts = 0,
		boxesOpened = 0,
		rewardsClaimed = 0,
		dodgesPerformed = 0,
		dungeonPatrols = 0,
		skullsCollected = 0,
		dungeonRoomsEntered = 0,
		dungeonReadyChecks = 0,
		dungeonKeysBought = 0,
		worldBossesJoined = 0,
		worldBossKills = 0,
		leakPrunedCount = 0,
	},
}

local _lastConnPruneTime = 0

-- Background Clean Maintenance: กวาดล้าง Dead/Disconnected Connections คืนหน่วยความจำอัตโนมัติ (Zero Memory Allocation)
function HUB:PruneConnections()
	local conns = self.Connections
	if not conns then return 0 end
	local aliveCount = 0
	local total = #conns
	for i = 1, total do
		local c = conns[i]
		local isAlive = false
		if typeof(c) == "RBXScriptConnection" then
			isAlive = c.Connected
		elseif type(c) == "table" and c.Connected ~= nil then
			isAlive = c.Connected
		end
		if isAlive then
			aliveCount = aliveCount + 1
			if aliveCount ~= i then
				conns[aliveCount] = c
			end
		end
	end
	for i = aliveCount + 1, total do
		conns[i] = nil
	end
	return aliveCount
end

function HUB:AddConnection(conn)
	if conn then
		table.insert(self.Connections, conn)
		-- หากรายการ Connection เริ่มสะสมเกิน 150 ตัว ให้ตรวจสอบและ Prune Dead Connections ทันที (จำกัดความถี่ 5s)
		if #self.Connections >= 150 then
			local now = os.clock()
			if now - _lastConnPruneTime >= 5.0 then
				_lastConnPruneTime = now
				self:PruneConnections()
			end
		end
	end
	return conn
end

function HUB.Unload(self, isShuttingDown, isReloading)
	if type(self) ~= "table" then
		isReloading = isShuttingDown
		isShuttingDown = self
		self = HUB
	end
	if not self.Alive and isShuttingDown then return end
	self.Alive = false
	EXEC.env.HuntingTogetherHub_Token = (EXEC.env.HuntingTogetherHub_Token or 0) + 1
	pcall(RunService.UnbindFromRenderStep, RunService, "HuntingTogetherHub_DodgeOverride")
	pcall(RunService.UnbindFromRenderStep, RunService, "HuntingTogetherHub_SimulatedManualMove")

	for _, conn in ipairs(self.Connections) do
		pcall(function() conn:Disconnect() end)
	end
	table.clear(self.Connections)

	if not isShuttingDown then
		if self.AutoLockCleanup then
			pcall(self.AutoLockCleanup)
		end
		if self.CleanupItemTierCellConns then
			pcall(self.CleanupItemTierCellConns)
		end
		if self.CancelAutoSellRoutine then
			pcall(self.CancelAutoSellRoutine)
		end
		if self.CancelAutoBossRoutine then
			pcall(self.CancelAutoBossRoutine)
		end
		if self.CancelAutoWorldBossRoutine then
			pcall(self.CancelAutoWorldBossRoutine, false)
		end
		if self.ClearStalledMobs then
			pcall(self.ClearStalledMobs)
		end
		self.BrazierSprintHold = false
		pcall(function()
			LocalPlayer:SetAttribute("LumiSprintLock", false)
			LocalPlayer:SetAttribute("BotReviveWalk", nil)
			if self.RestoreSpeedOnUnload then
				pcall(self.RestoreSpeedOnUnload)
			end
			if self.RestoreFpsBoostOnUnload then
				pcall(self.RestoreFpsBoostOnUnload)
			end
			local char = LocalPlayer.Character
			if char then
				for _, p in ipairs(char:GetDescendants()) do
					if p:IsA("BasePart") then p.CanCollide = true end
				end
			end
			if isReloading then
				purgeAllTierBadgesAndHooks(true, false)
			else
				purgeAllTierBadgesAndHooks()
			end
		end)
		cleanOldGuis(GUI_NAME)
		purgeAllGhostConnections()
		print("[Hunting Together Hub] Unloaded สำเร็จ")
	else
		self.BrazierSprintHold = false
		pcall(function()
			if self.UI and self.UI.ScreenGui then
				self.UI.ScreenGui:Destroy()
			end
		end)
	end

	EXEC.env[HUB_KEY] = nil
	EXEC.env.HuntingTogetherHub_Loaded = false
end

-- Fast Shutdown Hook: สั่งปลดลูปและ Disconnect Connections ทันทีที่ผู้เล่นกดออกจากเกม (ป้องกันอาการค้างจังหวะ C++ ทำลาย DataModel)
HUB:AddConnection(Players.PlayerRemoving:Connect(function(plr)
	if plr == LocalPlayer then
		HUB:Unload(true)
	end
end))
pcall(function()
	HUB:AddConnection(game.Close:Connect(function()
		HUB:Unload(true)
	end))
end)

-- Ground-Truth Dungeon Place Checker (ตรวจสอบทั้ง Attribute, PlaceId และ Hierarchy ของเกมแท้)
function HUB.IsDungeonPlace()
	local pr = workspace:GetAttribute("PlaceRole")
	if pr == "Dungeon" then return true end
	if workspace:GetAttribute("DungeonState") ~= nil or workspace:GetAttribute("DungeonId") ~= nil then return true end
	local pid = game.PlaceId
	if pid == 100618538481971 or pid == 91627865222791 then return true end
	if workspace:FindFirstChild("Halloween") and workspace.Halloween:FindFirstChild("Spawns") then return true end
	return false
end

-- ดันเจี้ยนเริ่มแล้วหรือยัง = "มอนกองแรกเกิดแล้ว" (Ground-Truth วัด 11/11/2026)
--   · workspace.DungeonState (PlayerScripts.DungeonClient): "running" = กำลังเล่น · "cleared"/"failed" = จบ
--     ค่าอื่น/ยังไม่มี = ยังไม่เริ่ม (HUD เกมขึ้น "Waiting for the party…")
--   · หลัง running มอนกองแรกเกิดตามหลัง: DungeonData.halloween.FirstWaveDelay = 10 วิ · gold.GoldRun.FirstDelay = 4 วิ
--   · มอนในดันอยู่ใต้ workspace.Monsters (attribute HP) · dummy อยู่นอกโฟลเดอร์นี้และมี IsDummy
--   · เวลาเริ่ม running = DungeonEndsAt - DungeonData.<id>.TimeLimit (ใช้ตอน execute กลางดันช่วงที่มอนกองนั้นตายหมด)
--   · นับถอยหลัง "Entering … 3‑2‑1 GO!" ของ DungeonPrompt เกิดที่ lobby ก่อนวาร์ป ไม่ใช่ในดัน
-- นอกดันเจี้ยนถือว่าเริ่มแล้วเสมอ
do
	local _dungeonData = nil
	local function getDungeonData()
		if _dungeonData then return _dungeonData end
		local rs = game:GetService("ReplicatedStorage")
		local shared = rs:FindFirstChild("Shared")
		local mod = shared and shared:FindFirstChild("DungeonData")
		if mod then
			local ok, res = pcall(require, mod)
			if ok and type(res) == "table" and type(res.Dungeons) == "table" then
				_dungeonData = res
			end
		end
		return _dungeonData
	end

	local function getDungeonDef(id)
		local data = getDungeonData()
		if data and id then
			return data.Dungeons[id]
		end
		return nil
	end

	function HUB.GetDungeonData()
		return getDungeonData()
	end

	function HUB.GetDungeonDef(id)
		return getDungeonDef(id)
	end

	function HUB.GetDungeonKeyPrice()
		local data = getDungeonData()
		local price = data and tonumber(data.KeyPrice)
		if price and price > 0 then
			return price
		end
		return 500000
	end

	function HUB.IsNoKeyDungeon(id)
		local def = getDungeonDef(id)
		return def ~= nil and def.NoKey == true
	end

	function HUB.IsFreeEntryGame()
		local data = getDungeonData()
		local freeMap = data and data.FreeEntryGames
		return type(freeMap) == "table" and freeMap[game.GameId] == true
	end

	function HUB.GetDungeonDailyFreeCap(id)
		local def = getDungeonDef(id)
		local cap = def and tonumber(def.DailyRewards)
		if cap and cap >= 0 then
			return cap
		end
		if id == "gold" then
			return 3
		end
		return 2
	end

	function HUB.GetDungeonKeyCount()
		local raw = LocalPlayer:GetAttribute("ItemsJson") or "{}"
		local ok, items = pcall(HttpService.JSONDecode, HttpService, raw)
		if ok and type(items) == "table" then
			return tonumber(items.dungeon_key) or 0
		end
		return 0
	end

	function HUB.HasDungeonAccess(id)
		if HUB.IsFreeEntryGame() then
			return true, "free_game"
		end

		local isNoKey = HUB.IsNoKeyDungeon(id)
		local freeExhausted = false

		local replayData = nil
		if type(HUB.LastReplayState) == "table" and type(HUB.LastReplayState.data) == "table" then
			replayData = HUB.LastReplayState.data
		end
		if replayData then
			if replayData.CanRun == true then
				return true, "replay_state"
			end
			local rUsed = tonumber(replayData.Used)
			local rFree = tonumber(replayData.Free)
			if rUsed and rFree then
				if rUsed < rFree then
					return true, "free_run"
				end
				freeExhausted = true
			end
			if tonumber(replayData.Keys) and tonumber(replayData.Keys) >= 1 and not isNoKey then
				return true, "replay_state_key"
			end
			if replayData.CanRun == false then
				freeExhausted = true
			end
		end

		local reward = HUB.LastDungeonReward
		if type(reward) == "table" and reward.used ~= nil and reward.cap ~= nil then
			if reward.used < reward.cap then
				return true, "free_run"
			end
			freeExhausted = true
		end

		local summary = HUB.LastDungeonSummary
		if type(summary) == "table" and type(summary.data) == "table" and summary.data.Limit == true then
			freeExhausted = true
		end

		if not isNoKey then
			if HUB.GetDungeonKeyCount() >= 1 then
				return true, "key"
			end
			if freeExhausted then
				return false, "need_key"
			end
			return false, "need_key_unknown"
		end

		if freeExhausted then
			return false, "daily_limit_nokey"
		end
		return false, "unknown_nokey"
	end

	-- เชื่อมต่อ Listener แบบ passive เพื่ออ่านสถานะ Replay, Summary, Reward, DungeonSelect และคำเตือนจากเซิร์ฟเวอร์แบบ Real-time
	function HUB.EnsureDungeonListeners()
		local rs = game:GetService("ReplicatedStorage")
		local remotes = rs:FindFirstChild("Remotes")
		if not remotes then return end

		if not HUB._dungeonPromptBound then
			local dp = remotes:FindFirstChild("DungeonPrompt")
			if dp and dp:IsA("RemoteEvent") then
				HUB._dungeonPromptBound = true
				HUB:AddConnection(dp.OnClientEvent:Connect(function(a1, a2, a3, a4, a5, a6)
					if a1 == "replay" then
						if type(a2) == "table" then
							HUB.LastReplayState = { data = a2, receivedAt = os.clock() }
						else
							HUB.LastReplayState = nil
						end
					elseif a1 == "summary" then
						if type(a2) == "table" then
							HUB.LastDungeonSummary = { data = a2, receivedAt = os.clock() }
						else
							HUB.LastDungeonSummary = nil
						end
					elseif a1 == "reward" then
						if type(a2) == "table" then
							HUB.LastDungeonReward = {
								items = a2,
								used = tonumber(a3),
								cap = tonumber(a4),
								gold = tonumber(a5),
								exp = tonumber(a6),
								receivedAt = os.clock(),
							}
						else
							HUB.LastDungeonReward = nil
						end
					elseif a1 == "dungeonselect" then
						if type(a2) == "table" then
							HUB.LastDungeonSelect = { data = a2, receivedAt = os.clock() }
						end
					elseif a1 == "ready" or a1 == "readystate" then
						if type(a2) == "table" and a2.Id then
							HUB.LastReadyId = a2.Id
							HUB.LastReadyData = a2
						end
					elseif a1 == "cancel" then
						if a2 == nil or HUB.LastReadyId == a2 then
							HUB.LastReadyId = nil
							HUB.LastReadyData = nil
						end
					elseif a1 == "countdown" then
						HUB.LastReadyId = nil
						HUB.LastReadyData = nil
					elseif a1 == "teleporting" then
						HUB.LastReplayState = nil
						HUB.LastDungeonSummary = nil
						HUB.LastDungeonReward = nil
						HUB.LastReadyId = nil
						HUB.LastReadyData = nil
					end
				end))
			end
		end

		if not HUB._dungeonNotifyBound then
			local nf = remotes:FindFirstChild("Notify")
			if nf and nf:IsA("RemoteEvent") then
				HUB._dungeonNotifyBound = true
				HUB:AddConnection(nf.OnClientEvent:Connect(function(msg, kind)
					if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then
						HUB.LastDungeonNotify = {
							text = tostring(msg or ""),
							kind = tostring(kind or ""),
							at = os.clock(),
						}
					end
				end))
			end
		end
	end
	pcall(HUB.EnsureDungeonListeners)

	-- ตรวจสอบผลลัพธ์คำสั่งซื้อกุญแจที่ยิงค้างไว้ (Side-Effect Lock ป้องกันการซื้อเบิ้ล 2 ดอก)
	function HUB.ReconcileDungeonKeyBuy(ac, keyCount, silver, replayState, buyBtnVisible, isLeader, now)
		if type(ac) ~= "table" or not ac.buyInFlight then
			return nil
		end
		local flight = ac.buyInFlight
		local keyGained = keyCount > (flight.beforeKeys or 0)
		local silverSpent = ((flight.beforeSilver or 0) - silver) >= ((flight.keyPrice or 500000) * 0.9)
		local serverCanRunNow = (not isLeader)
			and (type(replayState) == "table")
			and (replayState.CanRun == true)
			and (not buyBtnVisible)

		if keyGained or silverSpent or serverCanRunNow then
			local method = flight.method
			ac.buyInFlight = nil
			ac.buyConfirmedAt = now
			ac.replayStarts = 0
			ac.leaderBuyBlocked = false
			ac.memberBuyBlocked = false
			if method == "replayBuyKey" or method == "selectBuyKey" then
				HUB.VerifiedDungeonBuyMethod = method
			elseif method == "replayBuyKey_pop" or method == "replayBuyKey_inpop" then
				HUB.VerifiedDungeonBuyMethod = "replayBuyKey"
			elseif method == "selectBuyKey_pop" then
				HUB.VerifiedDungeonBuyMethod = "selectBuyKey"
			end
			HUB.Stats.dungeonKeysBought = (HUB.Stats.dungeonKeysBought or 0) + 1
			return "confirmed", method
		end

		if (now - (flight.sentAt or 0)) < 1.8 then
			return "pending", flight.method
		end

		if type(ac.triedBuyMethods) ~= "table" then
			ac.triedBuyMethods = {}
		end
		if flight.method then
			ac.triedBuyMethods[flight.method] = true
		end
		ac.buyInFlight = nil
		return "timeout", flight.method
	end

	-- Pure Decision Engine สำหรับ Replay & Key Auto-Purchase (Solo / หัวตี้ / สมาชิกตี้)
	function HUB.EvaluateReplayAction(ctx)
		local ac = ctx.ac or {}
		local now = ctx.now or os.clock()
		local replayState = ctx.replayState
		local popOpen = (ctx.popOpen == true)
		local hasAccess = (ctx.hasAccess == true)
		local isNoKey = (ctx.noKeyDungeon == true) or (type(replayState) == "table" and replayState.NoKey == true)
		local replayKeyPrice = nil
		if type(replayState) == "table" then
			replayKeyPrice = tonumber(replayState.KeyPrice)
		end
		local keyPrice = replayKeyPrice or tonumber(ctx.keyPrice) or 500000
		local silver = tonumber(ctx.silver) or 0
		local keyCount = tonumber(ctx.keyCount) or 0

		local reconcileState, reconcileMethod = HUB.ReconcileDungeonKeyBuy(
			ac, keyCount, silver, replayState, ctx.buyBtnVisible == true, ctx.isLeader == true, now
		)
		if reconcileState == "pending" then
			return {
				action = "wait",
				status = "สถานะ: กำลังรอเซิร์ฟเวอร์ยืนยันการซื้อกุญแจ (500K Silver)... 🔑",
				reconcile = reconcileState,
				method = reconcileMethod,
			}
		end

		if ctx.isLeader then
			if popOpen then
				-- กรณีเปิด ReplayPop เพื่อปลดล็อกเซสชัน "replay" บนเซิร์ฟเวอร์ (S3 fallback) แล้วหัวตี้ยังไม่มีกุญแจ
				if (not hasAccess) and (not isNoKey) and ctx.autoBuyKey and (silver >= keyPrice) and (not ac.leaderBuyBlocked) then
					local tried = {}
					if type(ac.triedBuyMethods) == "table" then
						tried = ac.triedBuyMethods
					end
					if not tried["replayBuyKey_inpop"] then
						return {
							action = "buyKey",
							method = "replayBuyKey_inpop",
							remoteArg = "replayBuyKey",
							keyPrice = keyPrice,
							status = "สถานะ: เปิดหน้าต่าง Replay แล้ว · กำลังซื้อกุญแจในดัน (500K Silver)... 🔑",
						}
					end
				end
				if ctx.soloRun then
					return { action = "wait", status = "สถานะ: กด Replay แล้ว รอเริ่มรอบใหม่ 🔁" }
				end
				return { action = "wait", status = "สถานะ: ขอ Replay แล้ว รอสมาชิกกด Accept 🔁" }
			end

			local probingUnknownNoKey = (not hasAccess)
				and isNoKey
				and (ctx.allowUnknownNoKeyProbe == true)
				and ((ac.replayStarts or 0) == 0)
				and (type(replayState) ~= "table")

			if (not hasAccess) and ((ctx.waitUnknownQuota == true) or (not probingUnknownNoKey)) then
				if (ac.buyConfirmedAt ~= nil) and ((now - ac.buyConfirmedAt) < 2.0) then
					return { action = "wait", status = "สถานะ: ซื้อกุญแจสำเร็จ กำลังอัปเดตสิทธิ์ในกระเป๋า... 🔑" }
				end
				if ctx.waitUnknownQuota then
					return { action = "wait", status = "สถานะ: กำลังรอข้อมูลรอบฟรี/สรุปผลจากเซิร์ฟเวอร์... ⏳" }
				end
				if isNoKey then
					return { action = "wait", status = "สถานะ: ไม่มีรอบเหลือวันนี้สำหรับดันเจี้ยนนี้ ⏳" }
				end
				if not ctx.autoBuyKey then
					return { action = "wait", status = "สถานะ: ไม่มีรอบฟรี/กุญแจสำหรับ Replay · ปิดซื้อกุญแจอัตโนมัติอยู่ ⏳" }
				end
				if silver < keyPrice then
					return { action = "wait", status = "สถานะ: ไม่มีกุญแจสำหรับ Replay · เงิน Silver ไม่พอซื้อ (ต้องการ 500K) ⚠️" }
				end
				if ac.leaderBuyBlocked then
					return { action = "wait", status = "สถานะ: เซิร์ฟเวอร์ไม่อนุญาตให้หัวตี้/เดี่ยวซื้อกุญแจในดัน · รอระบบพาออก ⏳" }
				end

				local tried = {}
				if type(ac.triedBuyMethods) == "table" then
					tried = ac.triedBuyMethods
				end
				local candidates = {}
				if ctx.preferredMethod == "replayBuyKey" or ctx.preferredMethod == "selectBuyKey" then
					table.insert(candidates, { method = ctx.preferredMethod, remoteArg = ctx.preferredMethod })
				end
				table.insert(candidates, { method = "replayBuyKey", remoteArg = "replayBuyKey" })
				table.insert(candidates, { method = "selectBuyKey", remoteArg = "selectBuyKey" })

				for _, cand in ipairs(candidates) do
					if not tried[cand.method] then
						return {
							action = "buyKey",
							method = cand.method,
							remoteArg = cand.remoteArg,
							keyPrice = keyPrice,
							status = "สถานะ: ไม่มีรอบฟรี/กุญแจสำหรับ Replay · กำลังซื้อกุญแจในดัน (500K Silver)... 🔑",
						}
					end
				end

				-- Fallback ขั้น 3: ลองเปิด Replay session ด้วย replayStart 1 ครั้ง เผื่อ Server ต้องการ u3606 ก่อน replayBuyKey
				if (not tried["replayStart_for_buy"]) and (ctx.remaining > ctx.minRemaining) then
					return {
						action = "replayStartForBuy",
						method = "replayStart_for_buy",
						status = "สถานะ: กำลังเปิดหน้าต่าง Replay เพื่อซื้อกุญแจในดัน... 🔑",
					}
				end

				ac.leaderBuyBlocked = true
				return {
					action = "wait",
					status = "สถานะ: เซิร์ฟเวอร์ไม่อนุญาตให้หัวตี้/เดี่ยวซื้อกุญแจในดัน · รอระบบพาออก ⏳",
				}
			end

			-- หัวตี้/Solo มีสิทธิ์แล้ว -> รอ ClearUI พร้อม (หรือ grace 5 วิ / ใกล้หมดเวลา) แล้วกด replayStart
			local readyForReplay = ctx.clearGuiEnabled or ((ctx.timeSincePetDone or 0) >= 5.0) or (ctx.remaining <= 20.0)
			if not readyForReplay then
				return { action = "wait", status = "สถานะ: รอหน้าต่างสรุปผลดันเจี้ยนพร้อมก่อนกด Replay... ⏳" }
			end
			if ctx.remaining <= ctx.minRemaining then
				return {
					action = "wait",
					status = string.format("สถานะ: Replay ไม่ทัน (เหลือ %d วิ) รอให้ดันพาออก ⏳", math.max(0, math.floor(ctx.remaining))),
				}
			end
			if (ac.replayStarts or 0) >= 3 then
				return { action = "wait", status = "สถานะ: ขอ Replay ครบ 3 ครั้งแล้วไม่สำเร็จ รอให้ดันพาออก ⏳" }
			end
			if (now - (ac.lastReplayStart or 0)) >= 3.0 then
				return { action = "replayStart", status = "สถานะ: กำลังกด Replay... 🔁" }
			end
			return { action = "wait", status = "สถานะ: กำลังกด Replay... 🔁" }
		end

		-- ===== ฝั่งสมาชิกปาร์ตี้ (isLeader == false) =====
		if not popOpen then
			ac.popOpenedAt = nil
			if hasAccess then
				return { action = "wait", status = "สถานะ: รอหัวตี้กด Replay (ถ้าไม่กดจะรอให้ดันพาออก) ⏳" }
			end
			return { action = "wait", status = "สถานะ: รอหัวตี้กด Replay (เมื่อป๊อปอัปเปิดจะซื้อกุญแจให้อัตโนมัติ) ⏳" }
		end

		if not ac.popOpenedAt then
			ac.popOpenedAt = now
		end
		local popAge = now - ac.popOpenedAt

		local justConfirmedBuy = (ac.buyConfirmedAt ~= nil) and ((now - ac.buyConfirmedAt) < 3.0)
		local canRun = false
		if justConfirmedBuy then
			if type(replayState) == "table" and replayState.CanRun ~= nil then
				canRun = (replayState.CanRun == true) and (not ctx.buyBtnVisible)
			else
				canRun = (not ctx.buyBtnVisible) and hasAccess
			end
			if not canRun then
				return { action = "wait", status = "สถานะ: ซื้อกุญแจสำเร็จ กำลังอัปเดตสิทธิ์ Replay... 🔑" }
			end
		elseif type(replayState) == "table" and replayState.CanRun ~= nil then
			canRun = (replayState.CanRun == true) and (not ctx.buyBtnVisible)
		else
			if popAge < 0.8 then
				return { action = "wait", status = "สถานะ: กำลังรอข้อมูลป๊อปอัป Replay จากเซิร์ฟเวอร์... ⏳" }
			end
			canRun = (not ctx.buyBtnVisible) and hasAccess
		end

		if isNoKey and not canRun then
			return { action = "wait", status = "สถานะ: ไม่มีรอบเหลือวันนี้ (ดันเจี้ยนนี้ไม่ใช้กุญแจ) ⚠️" }
		end

		if not canRun then
			local canAfford = (ctx.buyBtnCanBuy == true) or (silver >= keyPrice)
			if not ctx.autoBuyKey then
				return { action = "wait", status = "สถานะ: ไม่มีรอบฟรี/กุญแจสำหรับ Replay · ปิดซื้อกุญแจอัตโนมัติอยู่ ⏳" }
			end
			if not canAfford then
				return { action = "wait", status = "สถานะ: ไม่มีกุญแจสำหรับ Replay · เงิน Silver ไม่พอซื้อ (ต้องการ 500K) ⚠️" }
			end
			if ac.memberBuyBlocked then
				return { action = "wait", status = "สถานะ: ซื้อกุญแจในป๊อปอัป Replay ไม่สำเร็จ · รอระบบพาออก ⏳" }
			end
			local tried = {}
			if type(ac.triedBuyMethods) == "table" then
				tried = ac.triedBuyMethods
			end
			if not tried["replayBuyKey_pop"] then
				if (now - (ac.lastKeyBuyAttempt or 0)) >= 0.4 then
					return {
						action = "buyKey",
						method = "replayBuyKey_pop",
						remoteArg = "replayBuyKey",
						keyPrice = keyPrice,
						status = "สถานะ: กุญแจไม่พอสำหรับ Replay · กำลังซื้อกุญแจในป๊อปอัป (500K Silver)... 🔑",
					}
				end
				return { action = "wait", status = "สถานะ: กำลังซื้อกุญแจในป๊อปอัป Replay... 🔑" }
			elseif not tried["selectBuyKey_pop"] then
				if (now - (ac.lastKeyBuyAttempt or 0)) >= 0.4 then
					return {
						action = "buyKey",
						method = "selectBuyKey_pop",
						remoteArg = "selectBuyKey",
						keyPrice = keyPrice,
						status = "สถานะ: ลองซื้อกุญแจผ่าน selectBuyKey ในป๊อปอัป (500K Silver)... 🔑",
					}
				end
				return { action = "wait", status = "สถานะ: กำลังซื้อกุญแจในป๊อปอัป Replay... 🔑" }
			end
			ac.memberBuyBlocked = true
			return { action = "wait", status = "สถานะ: ซื้อกุญแจในป๊อปอัป Replay ไม่สำเร็จ · รอระบบพาออก ⏳" }
		end

		if ctx.acceptVoted then
			return { action = "wait", status = "สถานะ: กด Accept Replay แล้ว รอหัวตี้เริ่มรอบใหม่ 🔁" }
		end
		if (now - (ac.lastReplayVote or 0)) >= 1.2 then
			return { action = "replayVote", status = "สถานะ: กำลังกด Accept Replay ที่หัวตี้ขอ... 🔁" }
		end
		return { action = "wait", status = "สถานะ: กำลังกด Accept Replay ที่หัวตี้ขอ... 🔁" }
	end

	local function hasLiveDungeonMonster()
		local mobs = workspace:FindFirstChild("Monsters")
		if not mobs then return false end
		for _, m in ipairs(mobs:GetChildren()) do
			if m:GetAttribute("IsDummy") ~= true and (tonumber(m:GetAttribute("HP")) or 0) > 0 then
				return true
			end
		end
		return false
	end

	function HUB.IsDungeonStarted()
		if not HUB.IsDungeonPlace() then return true end
		local st = workspace:GetAttribute("DungeonState")
		if st == "cleared" or st == "failed" then return true end
		if st ~= "running" then return false end
		if hasLiveDungeonMonster() then return true end
		-- ยังไม่เห็นมอน: ถือว่าเริ่มแล้วเมื่อเลยเวลาที่มอนกองแรกเกิด
		local def = getDungeonDef(workspace:GetAttribute("DungeonId"))
		local endsAt = tonumber(workspace:GetAttribute("DungeonEndsAt"))
		local limit = def and tonumber(def.TimeLimit)
		if not (endsAt and limit) then return false end
		local firstDelay = tonumber(def.FirstWaveDelay) or (type(def.GoldRun) == "table" and tonumber(def.GoldRun.FirstDelay)) or 10
		return workspace:GetServerTimeNow() >= (endsAt - limit) + firstDelay + 1
	end

	-- ===== Shared Post-Clear / Replay Helpers (Crypt & Gold ใช้ร่วมกัน) =====
	HUB.REPLAY_MIN_REMAINING = 4.5

	function HUB.FireDungeonAction(action, ...)
		local remotesFolder = ReplicatedStorage:FindFirstChild("Remotes")
		local da = remotesFolder and remotesFolder:FindFirstChild("DungeonAction")
		if not (da and da:IsA("RemoteEvent")) then return false end
		local ok = pcall(da.FireServer, da, action, ...)
		return ok
	end

	function HUB.GetReplayRemaining()
		local returnAt = tonumber(workspace:GetAttribute("DungeonReturnAt"))
		if not returnAt then return 0 end
		return returnAt - workspace:GetServerTimeNow()
	end

	function HUB.IsReplayLeader()
		return workspace:GetAttribute("DungeonReplayLeader") == LocalPlayer.UserId
	end

	function HUB.IsClearSummaryOpen()
		local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
		local clr = pg and pg:FindFirstChild("LumiDungeonClear")
		return clr ~= nil and clr.Enabled == true
	end

	-- ป๊อปอัป "X wants to replay!" (LumiDungeonReplay.Enabled + ReplayPop.Visible)
	function HUB.GetReplayPopup()
		local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui")
		local gui = pg and pg:FindFirstChild("LumiDungeonReplay")
		if not (gui and gui.Enabled) then return nil end
		local pop = gui:FindFirstChild("ReplayPop", true)
		if pop and pop.Visible then return pop end
		return nil
	end

	function HUB.ResetDungeonAfterClearState()
		if HUB.AfterClear ~= nil then
			HUB.LastReplayState = nil
			HUB.LastDungeonSummary = nil
			HUB.LastDungeonReward = nil
		end
		HUB.AfterClear = nil
		HUB.DungeonClearHold = false
	end

	function HUB.EnsureAfterClearState()
		local ac = HUB.AfterClear
		if not ac then
			ac = {
				leaveFired = false,
				lastLeaveAttempt = 0,
				replayStarts = 0,
				lastReplayStart = 0,
				lastReplayVote = 0,
				lastKeyBuyAttempt = 0,
				lastChestTrigger = 0,
				chestDoneAt = nil,
				petFinishedAt = nil,
				startedAt = os.clock(),
				navCancelled = false,
				buyInFlight = nil,
				buyConfirmedAt = nil,
				triedBuyMethods = {},
				leaderBuyBlocked = false,
				memberBuyBlocked = false,
				popOpenedAt = nil,
			}
			HUB.AfterClear = ac
		end
		return ac
	end

	function HUB.ExecuteAfterClearAction(dungeonId, opts)
		opts = opts or {}
		local ac = HUB.EnsureAfterClearState()
		local afterClear = HUB.Config.dungeonAfterClear or "wait"
		local remaining = opts.remaining
		if remaining == nil then
			remaining = HUB.GetReplayRemaining()
		end
		local minRem = opts.minRemaining or HUB.REPLAY_MIN_REMAINING

		if afterClear == "replay" then
			local pop = opts.pop or HUB.GetReplayPopup()
			local buyBtn = pop and pop:FindFirstChild("ReplayBuyKey", true)
			local acceptBtn = pop and pop:FindFirstChild("ReplayAccept", true)
			local replayState = (type(HUB.LastReplayState) == "table") and HUB.LastReplayState.data or nil
			local hasAccessNow, accessReason = HUB.HasDungeonAccess(dungeonId)
			local waitUnknownQuota = ((accessReason == "need_key_unknown") or (accessReason == "unknown_nokey"))
				and (not HUB.IsClearSummaryOpen()) and ((os.clock() - ac.startedAt) < 1.5)
			local decision = HUB.EvaluateReplayAction({
				isLeader = HUB.IsReplayLeader(),
				soloRun = #Players:GetPlayers() <= 1,
				popOpen = (pop ~= nil),
				clearGuiEnabled = HUB.IsClearSummaryOpen(),
				hasAccess = hasAccessNow,
				waitUnknownQuota = waitUnknownQuota,
				allowUnknownNoKeyProbe = (accessReason == "unknown_nokey"),
				noKeyDungeon = HUB.IsNoKeyDungeon(dungeonId),
				autoBuyKey = (HUB.Config.dungeonAutoBuyKey ~= false),
				silver = tonumber(LocalPlayer:GetAttribute("Silver")) or 0,
				keyCount = HUB.GetDungeonKeyCount(),
				keyPrice = HUB.GetDungeonKeyPrice(),
				remaining = remaining,
				minRemaining = minRem,
				timeSincePetDone = os.clock() - (ac.petFinishedAt or ac.chestDoneAt or ac.startedAt),
				replayState = replayState,
				buyBtnVisible = (buyBtn ~= nil and buyBtn.Visible == true),
				buyBtnCanBuy = (buyBtn ~= nil and buyBtn:GetAttribute("CanBuy") == true),
				acceptVoted = (acceptBtn ~= nil and acceptBtn:GetAttribute("Voted") == true) or (type(replayState) == "table" and replayState.Vote == true),
				ac = ac,
				now = os.clock(),
				preferredMethod = HUB.VerifiedDungeonBuyMethod,
			})

			if decision.action == "buyKey" then
				local nowClock = os.clock()
				ac.lastKeyBuyAttempt = nowClock
				local snapKeys = HUB.GetDungeonKeyCount()
				local snapSilver = tonumber(LocalPlayer:GetAttribute("Silver")) or 0
				if HUB.FireDungeonAction(decision.remoteArg) then
					ac.buyInFlight = {
						beforeKeys = snapKeys,
						beforeSilver = snapSilver,
						keyPrice = decision.keyPrice or HUB.GetDungeonKeyPrice(),
						sentAt = nowClock,
						method = decision.method,
					}
				end
			elseif decision.action == "replayStart" then
				if HUB.FireDungeonAction("replayStart") then
					ac.lastReplayStart = os.clock()
					ac.replayStarts = (ac.replayStarts or 0) + 1
					HUB.Stats.replayRequests = (HUB.Stats.replayRequests or 0) + 1
				end
			elseif decision.action == "replayStartForBuy" then
				ac.triedBuyMethods[decision.method] = true
				if HUB.FireDungeonAction("replayStart") then
					ac.lastReplayStart = os.clock()
				end
			elseif decision.action == "replayVote" then
				ac.lastReplayVote = os.clock()
				HUB.FireDungeonAction("replayVote", true)
			end
			return decision.status
		elseif afterClear == "leave" then
			local nowClock = os.clock()
			if (not ac.leaveFired) or (nowClock - (ac.lastLeaveAttempt or 0) >= 3.0) then
				ac.lastLeaveAttempt = nowClock
				ac.leaveFired = HUB.FireDungeonAction("leave") and true or false
			end
			return ac.leaveFired and "สถานะ: กำลังออกจากดันเจี้ยนตามที่ตั้งไว้ 🚪" or "สถานะ: ส่งคำสั่งออกจากดันเจี้ยน... 🚪"
		else
			return opts.waitStatus or "สถานะ: เคลียร์ดันเจี้ยนสำเร็จ! รอดันเจี้ยนส่งตัวกลับเมือง... 🏛️"
		end
	end

	-- ===== Shared ReadyCheck Helpers (Lobby Ready: Crypt, Gold, Party Finder) =====
	function HUB.FindReadyCheckFrame()
		local pg = LocalPlayer:FindFirstChildOfClass("PlayerGui") or LocalPlayer:FindFirstChild("PlayerGui")
		if not pg then return nil end
		local lrc = pg:FindFirstChild("LumiReadyCheck")
		if lrc and (not lrc:IsA("ScreenGui") or lrc.Enabled == true) then
			local rc = lrc:FindFirstChild("ReadyCheck")
			if rc and rc:IsA("GuiObject") and rc.Visible == true then
				return rc
			end
		end
		local ldw = pg:FindFirstChild("LumiDungeonWindows")
		if ldw and (not ldw:IsA("ScreenGui") or ldw.Enabled == true) then
			local rc = ldw:FindFirstChild("ReadyCheck")
			if rc and rc:IsA("GuiObject") and rc.Visible == true then
				return rc
			end
		end
		return nil
	end

	function HUB.IsSelfReadyInPayload()
		local data = HUB.LastReadyData
		if type(data) ~= "table" or type(data.Members) ~= "table" then
			return false
		end
		local myUid = LocalPlayer.UserId
		for _, m in ipairs(data.Members) do
			if type(m) == "table" and m.UserId == myUid then
				return m.Ready == true
			end
		end
		return false
	end

	function HUB.FindReadyButtonInFrame(rc)
		if not rc then return nil end
		for _, descendant in ipairs(rc:GetDescendants()) do
			if descendant:IsA("GuiButton") and descendant.Visible then
				local lbl = descendant:FindFirstChild("Label") or descendant:FindFirstChildWhichIsA("TextLabel")
				local txt = ""
				if lbl and lbl:IsA("TextLabel") then
					txt = lbl.Text
				elseif descendant:IsA("TextButton") then
					txt = descendant.Text
				end
				if txt == "Ready" then
					return descendant
				end
			end
		end
		return nil
	end
end

-- Ground-Truth Town Checker (ตรวจสอบว่าผู้เล่นอยู่ในเมืองหลักหรือไม่ โดยต้องไม่ใช่ในดันเจี้ยน และพิกัด Z > -150)
function HUB.IsInTown()
	if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then
		return false
	end
	local char = LocalPlayer.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not root then return false end
	-- ใน Main world ประตูเมือง Gate_Field01 อยู่ที่ Z = -101 มอนสเตอร์ป่าตัวแรกของเกมอยู่ที่ Z = -396 (Z > -150 คือในเมือง 100%)
	return root.Position.Z > -150
end

-- ดึงรายการสนามและข้อมูล World Boss แบบไดนามิกจาก WorldBossData + MonsterData (Never Permanently Cache Failure)
do
	local _cachedWbArenas = nil
	local _lastWbArenaRetry = 0
	local FALLBACK_WB_ARENAS = {
		{ id = "worldboss_stormhorn", name = "Stormhorn", element = "wind", center = Vector3.new(2600, 520, -2400), radius = 72 },
		{ id = "worldboss_vesperbloom", name = "Vesperbloom", element = "earth", center = Vector3.new(3400, 520, -2400), radius = 72 },
		{ id = "worldboss_prismveil", name = "Prismveil", element = "water", center = Vector3.new(4200, 520, -2400), radius = 72 },
	}

	function HUB.GetWorldBossArenas()
		if _cachedWbArenas then
			return _cachedWbArenas
		end
		local nowClk = os.clock()
		if nowClk - _lastWbArenaRetry >= 2.5 then
			_lastWbArenaRetry = nowClk
			local shared = ReplicatedStorage:FindFirstChild("Shared")
			local wbMod = shared and shared:FindFirstChild("WorldBossData")
			local mdMod = shared and shared:FindFirstChild("MonsterData")
			if wbMod and mdMod then
				local okWb, wbData = pcall(require, wbMod)
				local okMd, mdData = pcall(require, mdMod)
				if okWb and type(wbData) == "table" and type(wbData.Bosses) == "table" and #wbData.Bosses > 0 and okMd and type(mdData) == "table" then
					local list = {}
					local defRadius = tonumber(wbData.ArenaRadius) or 72
					for _, entry in ipairs(wbData.Bosses) do
						if type(entry) == "table" and typeof(entry.Center) == "Vector3" then
							local bId = tostring(entry.Id or "")
							local mInfo = mdData[bId]
							table.insert(list, {
								id = bId,
								name = (mInfo and mInfo.Name) or bId,
								element = string.lower(tostring((mInfo and mInfo.Element) or "")),
								center = entry.Center,
								radius = defRadius,
							})
						end
					end
					if #list > 0 then
						_cachedWbArenas = list
						return _cachedWbArenas
					end
				end
			end
		end
		return FALLBACK_WB_ARENAS
	end
end

-- Ground-Truth World Boss Arena Checker (ตรวจสอบว่าตัวละครกำลังอยู่ในสนามสู้ World Boss ใด ๆ หรือไม่ — ยึดพิกัดจริงก่อน Attribute เพื่อกัน InTown Desync)
function HUB.IsInWorldBoss(probePos)
	if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then
		return false
	end
	local checkPos = probePos
	if checkPos == nil then
		local char = LocalPlayer.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		checkPos = root and root.Position
	end
	if checkPos then
		if checkPos.Z > -150 then
			return false
		end
		for _, arena in ipairs(HUB.GetWorldBossArenas()) do
			if (checkPos - arena.center).Magnitude <= 200.0 then
				return true, arena
			end
		end
		return false
	end
	if probePos == nil then
		if LocalPlayer:GetAttribute("InTown") == true then
			return false
		end
		if LocalPlayer:GetAttribute("InWorldBoss") == true then
			return true, nil
		end
	end
	return false
end

-- Helper เช็คว่าตัวละครตายหรือกำลังรอเกิดใหม่อยู่หรือไม่ (ป้องกัน EnsureGameAutoActive ค้างบนศพ)
function HUB.IsPlayerDeadOrRespawning()
	if HUB.CharacterDying == true then
		return true
	end
	if LocalPlayer:GetAttribute("HuntRespawnWaiting") == true then
		return true
	end
	local ch = LocalPlayer.Character
	local hm = ch and ch:FindFirstChildOfClass("Humanoid")
	if not hm or hm.Health <= 0 then
		return true
	end
	return false
end

-- Ground-Truth World Boss Event Checker (ตรวจจับกิจกรรม World Boss จาก Attribute / State / Notice GUI)
function HUB.IsWorldBossEventActive()
	if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then
		return false
	end
	if HUB.IsInWorldBoss() then
		return true
	end
	local nowSrv = workspace:GetServerTimeNow()
	local endsAt = tonumber(workspace:GetAttribute("WorldBossEndsAt")) or 0
	if endsAt > nowSrv then
		return true
	end
	local st = HUB.WorldBossState
	if st and st.active == true then
		if st.bossDefeatedAt and st.bossDefeatedAt > 0 and (os.clock() - st.bossDefeatedAt) > 15.0 then
			st.active = false
		elseif st.endsAt and st.endsAt > 0 and nowSrv > (st.endsAt + 15.0) and endsAt == 0 then
			st.active = false
		else
			return true
		end
	end
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	local noticeGui = pg and pg:FindFirstChild("HuntWorldBossNotice")
	if noticeGui then
		if noticeGui:IsA("ScreenGui") and noticeGui.Enabled == true then
			return true
		elseif noticeGui:IsA("GuiObject") and noticeGui.Visible == true then
			return true
		end
	end
	return false
end

-- Helper รวมสำหรับเช็คว่าระบบกำลังติดพันกับ World Boss หรือไม่ (ใช้แยกแยะ yield สำหรับ AutoBoss / AutoSell / Watchdog)
function HUB.IsWorldBossBusy()
	if HUB.IsInWorldBoss() then
		return true
	end
	if HUB.IsWorldBossRoutineActive then
		return true
	end
	if HUB.Config.autoWorldBoss and HUB.IsWorldBossEventActive() then
		return true
	end
	return false
end

-- Ground-Truth Live Monster Radius Checker (ตรวจสอบมอนสเตอร์ที่มีชีวิตในรัศมีที่กำหนด)
function HUB.IsMonsterWithinRadius(radius)
	if HUB.IsInTown and HUB.IsInTown() then
		return false
	end
	local char = LocalPlayer.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not root then return false end

	radius = radius or 40
	local monsters = CollectionService:GetTagged("Monster")
	for _, m in ipairs(monsters) do
		if m and m:IsA("Model") and m.Parent then
			local mName = m.Name:lower()
			if not mName:find("dummy") and not mName:find("training") and m:GetAttribute("IsDummy") ~= true then
				local hum = m:FindFirstChildOfClass("Humanoid")
				local hp = tonumber(m:GetAttribute("HP")) or (hum and hum.Health) or 0
				if hp > 0 then
					local mPos = m.PrimaryPart and m.PrimaryPart.Position or (m:GetPivot() and m:GetPivot().Position)
					if mPos then
						local mRadius = tonumber(m:GetAttribute("Radius")) or 0
						local edgeDist = math.max(0, (mPos - root.Position).Magnitude - mRadius)
						if edgeDist <= radius then
							return true
						end
					end
				end
			end
		end
	end
	return false
end

-- ===== Party Follow State & Helper Functions (v9.87) =====
HUB.FollowTargetUserId = nil
HUB.UserManuallyStoppedFollow = false

function HUB.IsFollowingParty()
	local uid = tonumber(LocalPlayer:GetAttribute("LumiFollowUserId"))
	return (type(uid) == "number" and uid > 0)
end

function HUB.IsUserInMyParty(userId)
	if not userId then return false end
	local inParty = false
	pcall(function()
		local raw = LocalPlayer:GetAttribute("PartyJson")
		if type(raw) == "string" and #raw > 0 then
			local data = HttpService:JSONDecode(raw)
			if data and data.Members then
				for _, m in ipairs(data.Members) do
					if m.UserId == userId then
						inParty = true
						break
					end
				end
			end
		end
	end)
	return inParty
end

-- Ground-Truth HomeWarp Active Checker (ตรวจสอบสถานะการร่าย HomeWarp ทุกมิติเพื่อป้องกันการขัดจังหวะ 100%)
function HUB.IsHomeWarpActive()
	if HUB.IsHomeWarping == true then
		return true
	end
	if HUB.LastHomeWarpTrigger and (os.clock() - HUB.LastHomeWarpTrigger) < 1.2 then
		return true
	end
	local endsAt = tonumber(LocalPlayer:GetAttribute("HomeWarpEndsAt")) or 0
	if endsAt > workspace:GetServerTimeNow() then
		return true
	end
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	local hwGui = pg and pg:FindFirstChild("LumiHomeWarp")
	local castBar = hwGui and hwGui:FindFirstChild("CastBar")
	if castBar and castBar.Visible == true then
		return true
	end
	return false
end

-- Ground-Truth Auto Play Checker (อ่านสถานะ C4On และ AutoOn ของตัวเกมแท้)
function HUB.IsGameAutoActive()
	if LocalPlayer:GetAttribute("AutoOn") == true then
		return true
	end
	local pg = LocalPlayer:FindFirstChild("PlayerGui")
	local autoBtn = pg and pg:FindFirstChild("LumiAuto") and pg.LumiAuto:FindFirstChild("AutoButton")
	return autoBtn and autoBtn:GetAttribute("C4On") == true
end

-- สั่งเปิดใช้งาน Auto Play ของเกมต่อเนื่องอย่างน่าเชื่อถือ (Triple-Layer Redundant Fallback + Mutex Lock)
function HUB.EnsureGameAutoActive(maxRetries, retryInterval, forceInMonsterZone)
	-- ลำดับความสำคัญสูงสุด: ระหว่างจุดเทียนบอส / จบดัน / ตาย-รอเกิดใหม่ ห้ามเปิด Auto Play แย่งหรือค้างลูปบนศพ
	if HUB.BrazierPriority then return HUB.IsGameAutoActive() end
	if HUB.DungeonClearHold then return HUB.IsGameAutoActive() end
	if HUB.IsPlayerDeadOrRespawning and HUB.IsPlayerDeadOrRespawning() then
		return false
	end
	-- ดันเจี้ยนยังไม่เริ่ม ⇒ ห้ามเปิด Auto Play (จุดเดียวที่คุมทุกผู้เรียก: Worker · CharacterAdded · Monitor · Watchdog)
	if not HUB.IsDungeonStarted() then return false end
	-- Town Guard: ปฏิเสธการเปิด Auto Play ทุกกรณีหากตัวละครอยู่ในเมือง (ในเมืองไม่มีมอนสเตอร์ป่าเด็ดขาด มีเฉพาะ TrainingDummy)
	if HUB.IsInTown and HUB.IsInTown() then
		return false
	end

	-- HomeWarp Guard: ปฏิเสธการเปิด Auto Play ทุกกรณีหากตัวละครกำลังร่าย HomeWarp (ทั้งผู้เล่นกดเองหรือระบบฮับ)
	if HUB.IsHomeWarpActive and HUB.IsHomeWarpActive() then
		return false
	end

	-- ปลดล็อคสถานะ BotPausingAuto ทันทีเมื่อระบบสั่ง Resume เพื่อไม่ให้ค้างบล็อก Watchdog หากมอนสเตอร์เพิ่งตายชั่วคราว
	HUB.BotPausingAuto = false
	HUB.UserDisabledAuto = false

	-- Dungeon, WorldBoss & Monster Guard:
	-- หากไม่อยู่ในดันเจี้ยน/WorldBoss และไม่ได้บังคับเปิดเมื่อกลับถึงจุดฟาร์มเดิม (forceInMonsterZone) ต้องมีมอนสเตอร์ในระยะ 40 studs
	local isDungeon = HUB.IsDungeonPlace and HUB.IsDungeonPlace()
	local inWorldBoss = HUB.IsInWorldBoss and HUB.IsInWorldBoss()
	if not isDungeon and not inWorldBoss and not forceInMonsterZone then
		local hasMonster = HUB.IsMonsterWithinRadius and HUB.IsMonsterWithinRadius(40)
		if not hasMonster then
			return false
		end
	end

	if HUB.IsGameAutoActive() then return true end

	-- Mutex Guard: ป้องกันหลายลูป (Monitor / Watchdog / CharacterAdded / AutoWorldBoss) ยิง "autoToggle" ซ้อนกันจนสลับปิด Auto Play เอง!
	local function shouldAbortAutoEnable()
		if HUB.IsPlayerDeadOrRespawning() then return true end
		if HUB.IsInTown() then return true end
		return false
	end

	if HUB._autoPlayOpLock and (os.clock() - (HUB._autoPlayOpLockAt or 0) < 3.0) then
		local waitT0 = os.clock()
		while HUB._autoPlayOpLock and (os.clock() - waitT0 < 1.8) do
			if shouldAbortAutoEnable() then
				return false
			end
			if HUB.IsGameAutoActive() then return true end
			task.wait(0.08)
		end
		if shouldAbortAutoEnable() then
			return false
		end
		if HUB.IsGameAutoActive() then return true end
	end

	HUB._autoPlayOpLock = true
	HUB._autoPlayOpLockAt = os.clock()
	maxRetries = maxRetries or 5
	retryInterval = retryInterval or 0.3

	pcall(function()
		for attempt = 1, maxRetries do
			if shouldAbortAutoEnable() or HUB.IsHomeWarpActive() or HUB.IsGameAutoActive() then break end

			-- Layer 1: LumiMenuToggle BindableEvent (ทำงานแบบ Synchronous ทันทีใน CombatClient)
			pcall(function()
				local menuToggle = LocalPlayer:FindFirstChild("LumiMenuToggle")
				if menuToggle and menuToggle:IsA("BindableEvent") then
					menuToggle:Fire("autoToggle")
				end
			end)

			task.wait(0.25)
			if shouldAbortAutoEnable() or HUB.IsGameAutoActive() then break end

			-- Layer 2: LumiAfkResumeAuto Attribute (CombatClient ดักฟังสลับเปิดเฉพาะเมื่อปิดอยู่ — ปลอดภัยจาก Toggle Flip)
			pcall(function()
				LocalPlayer:SetAttribute("LumiAfkResumeAuto", tick())
			end)

			task.wait(0.25)
			if shouldAbortAutoEnable() or HUB.IsGameAutoActive() then break end

			-- Layer 3: firesignal บนปุ่ม AutoButton (เช็คซ้ำอีกรอบก่อนกด เพื่อกัน Toggle กลับเป็น OFF ตอนเฟรมหน่วง)
			if not HUB.IsGameAutoActive() then
				pcall(function()
					local pg = LocalPlayer:FindFirstChild("PlayerGui")
					local autoBtn = pg and pg:FindFirstChild("LumiAuto") and pg.LumiAuto:FindFirstChild("AutoButton")
					if autoBtn and autoBtn:IsA("TextButton") then
						local fs = EXEC.firesignal or rawget(EXEC.env, "firesignal")
						if type(fs) == "function" then
							fs(autoBtn.MouseButton1Click)
						end
					end
				end)
			end

			task.wait(retryInterval)
			if shouldAbortAutoEnable() or HUB.IsGameAutoActive() then break end
		end
	end)

	HUB._autoPlayOpLock = false
	if shouldAbortAutoEnable() then
		return false
	end
	return HUB.IsGameAutoActive()
end

-- สั่งปิด Auto Play ของเกมและล้างเป้าหมายชั่วคราวก่อนเดินนำทาง/วาร์ป (ป้องกัน CombatClient แย่งเดิน 100%)
function HUB.DisableGameAutoPlay(reason)
	local inWorldBoss = HUB.IsInWorldBoss and HUB.IsInWorldBoss()
	if inWorldBoss and reason ~= "worldboss_exit" and reason ~= "homewarp" and reason ~= "user" then
		-- ป้องกันรูทีนอื่น (Watchdog / AutoFarmBoss / AutoSell) มาสั่งปิด Auto Play ระหว่างสู้ World Boss
		return false
	end

	HUB.BotPausingAuto = true
	pcall(function()
		LocalPlayer:SetAttribute("LumiAfkResumeAuto", nil)
	end)

	local waitT0 = os.clock()
	while HUB._autoPlayOpLock and (os.clock() - waitT0 < 1.5) do
		task.wait(0.08)
	end
	HUB._autoPlayOpLock = true
	HUB._autoPlayOpLockAt = os.clock()

	pcall(function()
		local deadline = os.clock() + 1.2
		while HUB.IsGameAutoActive() and os.clock() < deadline do
			pcall(function()
				local menuToggle = LocalPlayer:FindFirstChild("LumiMenuToggle")
				if menuToggle and menuToggle:IsA("BindableEvent") then
					menuToggle:Fire("autoToggle")
				end
			end)
			task.wait(0.2)
			if HUB.IsGameAutoActive() then
				pcall(function()
					local pg = LocalPlayer:FindFirstChild("PlayerGui")
					local autoBtn = pg and pg:FindFirstChild("LumiAuto") and pg.LumiAuto:FindFirstChild("AutoButton")
					if autoBtn and autoBtn:IsA("TextButton") then
						local fs = EXEC.firesignal or rawget(EXEC.env, "firesignal")
						if type(fs) == "function" then
							fs(autoBtn.MouseButton1Click)
						end
					end
				end)
				task.wait(0.2)
			end
		end
	end)

	HUB._autoPlayOpLock = false

	-- ล้างเป้าหมายและคำสั่งเดินของ CombatClient ทันที
	pcall(function()
		local ct = LocalPlayer:FindFirstChild("CurrentTarget")
		if ct then ct.Value = nil end
		LocalPlayer:SetAttribute("TargetLocked", false)
		LocalPlayer:SetAttribute("BotReviveWalk", nil)
		local ch = LocalPlayer.Character
		local h = ch and ch:FindFirstChildOfClass("Humanoid")
		if h then h:Move(Vector3.zero, false) end
	end)

	-- v9.86 Fix: ไม่แตะต้องหรือสั่งหยุด Party Follow ในฟังก์ชัน DisableGameAutoPlay
	-- เพื่อปกป้องสถานะการ Follow เพื่อนในปาร์ตี้ของผู้ใช้ไว้เสมอ (Zero-Interference)
	return not HUB.IsGameAutoActive()
end

-- ตรวจสอบและกดข้ามหน้าจอโหลด / Cutscene "Press to Start" (IntroLoading) แบบ Multi-Transport (v4.6)
function HUB.BypassStartScreen(timeoutSec)
	timeoutSec = timeoutSec or 45
	local pgui = LocalPlayer:FindFirstChild("PlayerGui")
	if not pgui then return false end

	if LocalPlayer:GetAttribute("IntroLoadingDone") == true and not pgui:FindFirstChild("IntroLoading") then
		return true
	end

	local deadline = os.clock() + timeoutSec
	local dismissed = false

	while os.clock() < deadline do
		if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then break end
		if LocalPlayer:GetAttribute("IntroLoadingDone") == true then
			dismissed = true
			break
		end

		local intro = pgui:FindFirstChild("IntroLoading")
		if not intro then
			dismissed = true
			break
		end

		-- หาปุ่ม TapAnywhere หรือ StartButton ใน IntroLoading
		local tapBtn = intro:FindFirstChild("TapAnywhere")
		local startBtn = intro:FindFirstChild("StartButton", true)

		if tapBtn and tapBtn:IsA("GuiButton") then
			local fs = EXEC.firesignal or rawget(EXEC.env, "firesignal")
			if type(fs) == "function" then
				pcall(fs, tapBtn.Activated)
				pcall(fs, tapBtn.MouseButton1Click)
				pcall(fs, tapBtn.MouseButton1Down)
			end
			if VIM then
				pcall(function()
					VIM:SendKeyEvent(true, Enum.KeyCode.Space, false, game)
					task.wait(0.04)
					VIM:SendKeyEvent(false, Enum.KeyCode.Space, false, game)
				end)
				pcall(function()
					VIM:SendMouseButtonEvent(640, 648, 0, true, game, 0)
					task.wait(0.04)
					VIM:SendMouseButtonEvent(640, 648, 0, false, game, 0)
				end)
			end
			if VirtualUser then
				pcall(function()
					VirtualUser:CaptureController()
					VirtualUser:ClickButton1(Vector2.new(640, 648))
				end)
			end
		elseif startBtn then
			if VIM then
				pcall(function()
					VIM:SendKeyEvent(true, Enum.KeyCode.Space, false, game)
					task.wait(0.04)
					VIM:SendKeyEvent(false, Enum.KeyCode.Space, false, game)
				end)
			end
		end

		task.wait(0.25)
	end

	if dismissed then
		print("[Hunting Together Hub] ผ่านหน้าจอ Press to Start / Intro Loading เรียบร้อย")
		if HUB.UI.StartBypassStatusLabel then
			HUB.UI.StartBypassStatusLabel.Text = "สถานะ: ข้ามหน้าจอเริ่มเกมสำเร็จ 🚀"
		end
	end
	return dismissed
end

EXEC.env[HUB_KEY] = HUB
EXEC.env.HuntingTogetherHub_Loaded = true

-- ===== 5. Helper สำหรับ Font และ Palette (ถอดแบบตรงจาก HuntStatScreen) =====
local THEME = {
	FontPrimary = nil,
	FontFallback = Enum.Font.GothamBold,
	
	-- Palette แท้จาก HuntStatScreen
	HeaderBlue = Color3.fromRGB(26, 112, 240),    -- #1A70F0 Vivid Royal Blue แถบหัวข้อหน้าต่าง
	DarkNavy = Color3.fromRGB(10, 28, 78),        -- #0A1C4E สีกรอบ InnerLine / เงา
	PanelBorder = Color3.fromRGB(222, 206, 172),  -- #DECEAC สีกรอบ Sandstone ของ Panel
	PanelBody = Color3.fromRGB(255, 251, 241),    -- #FFFBF1 สีพื้นใน Clean Pearl Ivory
	SubHeaderNavy = Color3.fromRGB(30, 48, 96),   -- #1E3060 แถบหัวข้อย่อยภายใน Panel
	TextDark = Color3.fromRGB(18, 30, 64),        -- #121E40 สีข้อความเข้มคมชัด
	TextSub = Color3.fromRGB(120, 110, 100),      -- #786E64 สีข้อความย่อย
	TextAmber = Color3.fromRGB(210, 95, 12),      -- #D25F0C สีส้มแจ้งเตือน
	
	-- Buttons (ถอดแบบจาก Auto Assign & Confirm Points)
	BtnGreen = Color3.fromRGB(46, 168, 70),       -- #2EA846 สีเขียวปุ่ม Confirm / Toggle ON
	BtnGreenStroke = Color3.fromRGB(28, 115, 46), -- #1C732E
	BtnOrange = Color3.fromRGB(232, 124, 22),     -- #E87C16 สีส้มปุ่ม Auto Assign / Save
	BtnOrangeStroke = Color3.fromRGB(170, 85, 10),-- #AA550A
	BtnOff = Color3.fromRGB(238, 232, 220),       -- #EEE8DC สีปุ่มปิด
	BtnOffStroke = Color3.fromRGB(205, 195, 180), -- #CDC3B4
	BtnClose = Color3.fromRGB(214, 60, 52),       -- #D63C34 สีแดงปุ่มปิด
	BtnMin = Color3.fromRGB(18, 70, 160),         -- #1246A0 สีน้ำเงินปุ่มย่อ
	TabActive = Color3.fromRGB(26, 112, 240),     -- Vivid Royal Blue สำหรับแท็บที่เลือก
	TabInactive = Color3.fromRGB(232, 224, 208),   -- สีนวลสำหรับแท็บที่ไม่ได้เลือก
	PanelCard = Color3.fromRGB(18, 36, 84),        -- สีกรอบไอเทม/แถวใน SubPanel
	BorderCard = Color3.fromRGB(36, 68, 140),       -- เส้นขอบไอเทม/แถวใน SubPanel
	
	-- Textures & Assets
	AtlasIcon = "rbxassetid://136571293937201",
	CloseIcon = "rbxassetid://71422265667934",
	StudsTexture = "rbxassetid://77925008706422",
	ShineTexture = "rbxassetid://94853643640247",
	SettingIconRect = Vector2.new(644, 770),
	IconSize = Vector2.new(120, 116),
}

local BOSS_DEFS = {
	{
		key = "Boss01",
		id = "terra_colossus",
		name = "Gorilla King",
		levelText = "Lv.25",
		minLevel = 25,
		pillarId = "Boss01",
		pillarName = "WarpPillar_Boss01",
		arenaPos = Vector3.new(0, 59.6, -906),
		order = 1,
	},
	{
		key = "Boss02",
		id = "bigboss_thornback_behemoth",
		name = "Whitefang Sabertooth",
		levelText = "Lv.50",
		minLevel = 50,
		pillarId = "Boss02",
		pillarName = "WarpPillar_Boss02",
		arenaPos = Vector3.new(0, 115.6, -1800),
		order = 2,
	},
	{
		key = "Boss03",
		id = "bigboss_obsidian_pharaoh",
		name = "Obsidian Pharaoh",
		levelText = "Lv.75",
		minLevel = 75,
		pillarId = "Boss03",
		pillarName = "WarpPillar_Boss03",
		arenaPos = Vector3.new(0, 171.6, -2694),
		order = 3,
	},
	{
		key = "Boss04",
		id = "bigboss_tempest_dragon_king",
		name = "Tempest Dragon King",
		levelText = "Lv.99",
		minLevel = 99,
		pillarId = "Boss04",
		pillarName = "WarpPillar_Boss04",
		arenaPos = Vector3.new(0, 227.6, -3588),
		order = 4,
	},
	{
		key = "Boss05",
		id = "bigboss_volcano_turtle_king",
		name = "Volcano Turtle King",
		levelText = "Lv.99",
		minLevel = 99,
		pillarId = "Boss05",
		pillarName = "WarpPillar_Boss05",
		arenaPos = Vector3.new(0, 283.2, -4540),
		order = 5,
	},
}
HUB.BossDefs = BOSS_DEFS

do
	local ok, f = pcall(Font.new, "rbxassetid://12187373592", Enum.FontWeight.Bold, Enum.FontStyle.Normal)
	if ok and f then
		THEME.FontPrimary = f
	end
end

local function applyFont(obj, bold)
	if THEME.FontPrimary then
		obj.FontFace = THEME.FontPrimary
	else
		obj.Font = bold and Enum.Font.GothamBold or Enum.Font.Gotham
	end
end

local function getExecutorDisplay()
	local fn = rawget(EXEC.env, "identifyexecutor") or (type(identifyexecutor) == "function" and identifyexecutor)
	if type(fn) == "function" then
		local ok, name, ver = pcall(fn)
		if ok and name and tostring(name) ~= "" then
			local nStr = tostring(name):gsub("^%s*(.-)%s*$", "%1")
			if ver and tostring(ver) ~= "" then
				local vStr = tostring(ver):gsub("^%s*(.-)%s*$", "%1")
				return string.format("%s (v%s)", nStr, vStr)
			end
			return nStr
		end
	end
	if rawget(EXEC.env, "XENO_LOADED") or rawget(EXEC.env, "Xeno") then return "Xeno" end
	if rawget(EXEC.env, "KRNL_LOADED") then return "Krnl" end
	if rawget(EXEC.env, "syn") then return "Synapse" end
	return "Active"
end

-- ===== 6. ระบบ Config Persistence (Auto-Save JSON & Icon Position & Farm Toggles) =====
local function saveConfig()
	if type(EXEC.writefile) ~= "function" then return false end
	local data = {
		version = VERSION,
		savedAt = os.date("%Y-%m-%d %H:%M:%S"),
		antiAfk = HUB.Config.antiAfk,
		autoRejoin = HUB.Config.autoRejoin,
		fpsBoost = (HUB.Config.fpsBoost == true),
		autoSave = HUB.Config.autoSave,
		autoOpenBox = HUB.Config.autoOpenBox,
		autoClaim = HUB.Config.autoClaim,
		autoDodge = HUB.Config.autoDodge,
		dodgeRedZones = (HUB.Config.dodgeRedZones ~= false),
		dodgeGreenZones = (HUB.Config.dodgeGreenZones ~= false),
		dodgeBuffer = HUB.Config.dodgeBuffer or 4.0,
		targetSprint = (HUB.Config.targetSprint ~= false),
		itemTierBadges = HUB.Config.itemTierBadges,
		autoLock = HUB.Config.autoLock,
		autoLockTiers = HUB.Config.autoLockTiers,
		autoLockStars = HUB.Config.autoLockStars,
		autoLockGameTiers = HUB.Config.autoLockGameTiers,
		autoLockSets = HUB.Config.autoLockSets,
		autoLockEquipRules = HUB.Config.autoLockEquipRules,
		autoSalvage = HUB.Config.autoSalvage,
		autoSalvageThresholdPct = HUB.Config.autoSalvageThresholdPct,
		autoSell = HUB.Config.autoSell,
		autoSellThresholdPct = HUB.Config.autoSellThresholdPct,
		autoSellJunk = (HUB.Config.autoSellJunk ~= false),
		autoSellGear = (HUB.Config.autoSellGear ~= false),
		autoFarmBoss = HUB.Config.autoFarmBoss,
		autoWorldBoss = (HUB.Config.autoWorldBoss == true),
		autoWorldBossElementCoat = (HUB.Config.autoWorldBossElementCoat ~= false),
		farmBossList = HUB.Config.farmBossList,
		autoStartGame = (HUB.Config.autoStartGame ~= false),
		autoPlayDungeon = (HUB.Config.autoPlayDungeon == true),
		dungeonCollectSkulls = (HUB.Config.dungeonCollectSkulls ~= false),
		dungeonAutoExitChest = (HUB.Config.dungeonAutoExitChest ~= false),
		dungeonOpenChests = (HUB.Config.dungeonOpenChests ~= false),
		dungeonAttackBackBoss = (HUB.Config.dungeonAttackBackBoss ~= false),
		dungeonLightCandles = (HUB.Config.dungeonLightCandles ~= false),
		dungeonCandleOrder = HUB.Config.dungeonCandleOrder or "nearest",
		dungeonAfterClear = HUB.Config.dungeonAfterClear or "wait",
		speedBoostOn = (HUB.Config.speedBoostOn == true),
		speedBoostPct = math.clamp(tonumber(HUB.Config.speedBoostPct) or 15, 0, 30),
		speedBaseClean = 0,
		autoJoinDungeon = (HUB.Config.autoJoinDungeon == true),
		dungeonAutoJoin = (HUB.Config.dungeonAutoJoin ~= false),
		dungeonCryptJoinDelay = tonumber(HUB.Config.dungeonCryptJoinDelay) or 10,
		dungeonGoldJoinDelay = tonumber(HUB.Config.dungeonGoldJoinDelay) or 10,
		dungeonJoinDelay = tonumber(HUB.Config.dungeonCryptJoinDelay) or tonumber(HUB.Config.dungeonJoinDelay) or 10,
		dungeonSelected = HUB.Config.dungeonSelected or "halloween",
		dungeonGoldPriority = HUB.Config.dungeonGoldPriority or "auto",
		dungeonGoldHuntSpecial = (HUB.Config.dungeonGoldHuntSpecial ~= false),
		dungeonDifficulty = HUB.Config.dungeonDifficulty or "easy",
		dungeonAutoBuyKey = (HUB.Config.dungeonAutoBuyKey ~= false),
		dungeonAutoReady = (HUB.Config.dungeonAutoReady ~= false),
		maxLootBoxMiniboss = HUB.Config.maxLootBoxMiniboss,
		bossPreSpawnThreshold = HUB.Config.bossPreSpawnThreshold or 15,
		iconPos = HUB.Config.iconPos,
	}
	local ok, json = pcall(HttpService.JSONEncode, HttpService, data)
	if ok and json then
		local writeOk = pcall(EXEC.writefile, CFG_FILE, json)
		if writeOk then
			HUB.Stats.lastSavedTime = tick()
			return true
		end
	end
	return false
end

local function loadConfig()
	if type(EXEC.readfile) == "function" and type(EXEC.isfile) == "function" and EXEC.isfile(CFG_FILE) then
		local readOk, content = pcall(EXEC.readfile, CFG_FILE)
		if readOk and content and content ~= "" then
			local decOk, data = pcall(HttpService.JSONDecode, HttpService, content)
			if decOk and type(data) == "table" then
				if data.antiAfk ~= nil then HUB.Config.antiAfk = data.antiAfk end
				if data.autoRejoin ~= nil then HUB.Config.autoRejoin = data.autoRejoin end
				if data.fpsBoost ~= nil then HUB.Config.fpsBoost = (data.fpsBoost == true) end
				if data.autoSave ~= nil then HUB.Config.autoSave = data.autoSave end
				if data.autoOpenBox ~= nil then HUB.Config.autoOpenBox = data.autoOpenBox end
				if data.autoClaim ~= nil then HUB.Config.autoClaim = data.autoClaim end
				if data.autoDodge ~= nil then HUB.Config.autoDodge = data.autoDodge end
				if data.dodgeRedZones ~= nil then HUB.Config.dodgeRedZones = data.dodgeRedZones end
				if data.dodgeGreenZones ~= nil then HUB.Config.dodgeGreenZones = data.dodgeGreenZones end
				if data.dodgeBuffer ~= nil then HUB.Config.dodgeBuffer = tonumber(data.dodgeBuffer) or 4.0 end
				if data.targetSprint ~= nil then HUB.Config.targetSprint = data.targetSprint end
				if data.itemTierBadges ~= nil then HUB.Config.itemTierBadges = data.itemTierBadges end
				if data.autoPlayDungeon ~= nil then HUB.Config.autoPlayDungeon = data.autoPlayDungeon end
				if data.dungeonCollectSkulls ~= nil then HUB.Config.dungeonCollectSkulls = data.dungeonCollectSkulls end
				if data.dungeonAutoExitChest ~= nil then HUB.Config.dungeonAutoExitChest = data.dungeonAutoExitChest end
				if data.dungeonOpenChests ~= nil then HUB.Config.dungeonOpenChests = data.dungeonOpenChests end
				if data.dungeonAttackBackBoss ~= nil then HUB.Config.dungeonAttackBackBoss = data.dungeonAttackBackBoss end
				if data.dungeonLightCandles ~= nil then HUB.Config.dungeonLightCandles = data.dungeonLightCandles end
				if data.dungeonCandleOrder ~= nil then HUB.Config.dungeonCandleOrder = (data.dungeonCandleOrder == "farthest") and "farthest" or "nearest" end
				if data.dungeonAfterClear ~= nil then HUB.Config.dungeonAfterClear = (data.dungeonAfterClear == "replay" or data.dungeonAfterClear == "leave") and data.dungeonAfterClear or "wait" end
				if data.speedBoostOn ~= nil then HUB.Config.speedBoostOn = data.speedBoostOn == true end
				if tonumber(data.speedBoostPct) then HUB.Config.speedBoostPct = math.clamp(tonumber(data.speedBoostPct), 0, 30) end
				if tonumber(data.speedBaseClean) then HUB.Config.speedBaseClean = tonumber(data.speedBaseClean) end
				if data.autoJoinDungeon ~= nil then HUB.Config.autoJoinDungeon = data.autoJoinDungeon end
				if data.dungeonAutoJoin ~= nil then HUB.Config.dungeonAutoJoin = (data.dungeonAutoJoin ~= false) end
				if data.dungeonCryptJoinDelay ~= nil then
					local d = tonumber(data.dungeonCryptJoinDelay)
					HUB.Config.dungeonCryptJoinDelay = (d == 0 or d == 20) and d or 10
				elseif data.dungeonJoinDelay ~= nil then
					local d = tonumber(data.dungeonJoinDelay)
					HUB.Config.dungeonCryptJoinDelay = (d == 0 or d == 20) and d or 10
				end
				if data.dungeonGoldJoinDelay ~= nil then
					local d = tonumber(data.dungeonGoldJoinDelay)
					HUB.Config.dungeonGoldJoinDelay = (d == 0 or d == 20) and d or 10
				elseif data.dungeonJoinDelay ~= nil then
					local d = tonumber(data.dungeonJoinDelay)
					HUB.Config.dungeonGoldJoinDelay = (d == 0 or d == 20) and d or 10
				end
				if data.dungeonJoinDelay ~= nil then
					local d = tonumber(data.dungeonJoinDelay)
					HUB.Config.dungeonJoinDelay = (d == 0 or d == 20) and d or 10
				end
				if data.dungeonSelected ~= nil then HUB.Config.dungeonSelected = (data.dungeonSelected == "gold") and "gold" or "halloween" end
				if data.dungeonGoldPriority ~= nil then
					local gp = tostring(data.dungeonGoldPriority):lower()
					HUB.Config.dungeonGoldPriority = (gp == "barrel" or gp == "nearest") and gp or "auto"
				end
				if data.dungeonGoldHuntSpecial ~= nil then HUB.Config.dungeonGoldHuntSpecial = (data.dungeonGoldHuntSpecial ~= false) end
				if data.dungeonDifficulty ~= nil then HUB.Config.dungeonDifficulty = data.dungeonDifficulty end
				if data.dungeonAutoBuyKey ~= nil then HUB.Config.dungeonAutoBuyKey = data.dungeonAutoBuyKey end
				if data.dungeonAutoReady ~= nil then HUB.Config.dungeonAutoReady = data.dungeonAutoReady end
				if data.autoLock ~= nil then HUB.Config.autoLock = data.autoLock end
				if type(data.autoLockTiers) == "table" then
					for t, v in pairs(data.autoLockTiers) do
						HUB.Config.autoLockTiers[t] = v
					end
				end
				if type(data.autoLockStars) == "table" then
					for s, v in pairs(data.autoLockStars) do
						HUB.Config.autoLockStars[s] = v
					end
				end
				if type(data.autoLockGameTiers) == "table" then
					for t, v in pairs(data.autoLockGameTiers) do
						local tNum = tonumber(t)
						if tNum then
							HUB.Config.autoLockGameTiers[tNum] = (v == true)
						end
					end
				end
				if type(data.autoLockSets) == "table" then
					for s, v in pairs(data.autoLockSets) do
						HUB.Config.autoLockSets[s] = (v == true)
					end
					if data.autoLockSets.all == nil then
						local allActive = true
						for k, v in pairs(HUB.Config.autoLockSets) do
							if k ~= "all" and v ~= true then
								allActive = false
								break
							end
						end
						HUB.Config.autoLockSets.all = allActive
					end
				end
				if type(data.autoLockEquipRules) == "table" then
					HUB.Config.autoLockEquipRules = data.autoLockEquipRules
					-- Migration for WeaponPhys -> WeaponPhysMelee / WeaponPhysRanged (แยกสำเนาคนละตาราง)
					local legacyPhys = HUB.Config.autoLockEquipRules["WeaponPhys"]
					if type(legacyPhys) == "table" then
						local okCopy, encoded = pcall(HttpService.JSONEncode, HttpService, legacyPhys)
						if not HUB.Config.autoLockEquipRules["WeaponPhysMelee"] then
							local okDec, copyTbl = okCopy and pcall(HttpService.JSONDecode, HttpService, encoded)
							HUB.Config.autoLockEquipRules["WeaponPhysMelee"] = (okDec and type(copyTbl) == "table") and copyTbl or legacyPhys
						end
						if not HUB.Config.autoLockEquipRules["WeaponPhysRanged"] then
							local okDec, copyTbl = okCopy and pcall(HttpService.JSONDecode, HttpService, encoded)
							HUB.Config.autoLockEquipRules["WeaponPhysRanged"] = (okDec and type(copyTbl) == "table") and copyTbl or legacyPhys
						end
					end
					for _, r in pairs(HUB.Config.autoLockEquipRules) do
						if type(r) == "table" then
							if type(r.wantedSpecials) ~= "table" then
								r.wantedSpecials = {}
								if type(r.special) == "table" then
									for sk, sv in pairs(r.special) do
										if sv == true then r.wantedSpecials[sk] = true end
									end
								end
							end
							r.special = nil
							if type(r.specialStats) ~= "table" then
								r.specialStats = {}
							end
							if type(r.forbidden) ~= "table" then
								r.forbidden = {}
							end
						end
					end
				end
				if data.autoSalvage ~= nil then HUB.Config.autoSalvage = data.autoSalvage end
				if data.autoSalvageThresholdPct ~= nil then HUB.Config.autoSalvageThresholdPct = tonumber(data.autoSalvageThresholdPct) or 85 end
				if data.autoSell ~= nil then HUB.Config.autoSell = data.autoSell end
				if data.autoSellThresholdPct ~= nil then HUB.Config.autoSellThresholdPct = tonumber(data.autoSellThresholdPct) or 85 end
				if data.autoSellJunk ~= nil then HUB.Config.autoSellJunk = data.autoSellJunk end
				if data.autoSellGear ~= nil then HUB.Config.autoSellGear = data.autoSellGear end
				if data.autoFarmBoss ~= nil then HUB.Config.autoFarmBoss = data.autoFarmBoss end
				if data.autoWorldBoss ~= nil then HUB.Config.autoWorldBoss = (data.autoWorldBoss == true) end
				if data.autoWorldBossElementCoat ~= nil then HUB.Config.autoWorldBossElementCoat = (data.autoWorldBossElementCoat ~= false) end
				if type(data.farmBossList) == "table" then
					for k, v in pairs(data.farmBossList) do
						HUB.Config.farmBossList[k] = v
					end
				end
				if data.autoStartGame ~= nil then HUB.Config.autoStartGame = data.autoStartGame end
				if data.maxLootBoxMiniboss ~= nil then HUB.Config.maxLootBoxMiniboss = tonumber(data.maxLootBoxMiniboss) or 1 end
				if data.bossPreSpawnThreshold ~= nil then
					local bSec = tonumber(data.bossPreSpawnThreshold) or 15
					bSec = math.clamp(math.floor(bSec / 5 + 0.5) * 5, 5, 60)
					HUB.Config.bossPreSpawnThreshold = bSec
				else
					HUB.Config.bossPreSpawnThreshold = 15
				end
				if type(data.iconPos) == "table" and data.iconPos.OffsetX ~= nil then
					local cam = workspace.CurrentCamera
					local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
					local sx = data.iconPos.ScaleX or 0
					local ox = data.iconPos.OffsetX or 346
					local sy = data.iconPos.ScaleY or 0
					local oy = data.iconPos.OffsetY or 10
					local calcY = sy * vp.Y + oy
					local calcX = sx * vp.X + ox
					if calcY < 0 or calcY > (vp.Y - 40) or calcX < 0 or calcX > (vp.X - 40) then
						HUB.Config.iconPos = { ScaleX = 0, OffsetX = 346, ScaleY = 0, OffsetY = 10 }
					else
						HUB.Config.iconPos = data.iconPos
					end
				end
			end
		end
	end
	-- สืบทอดค่าจาก session ใน memory ล่าสุดที่เปิดไว้ (ไม่ให้กลายเป็น OFF ตอน execute ซ้ำ)
	if prevConfig then
		for k, v in pairs(prevConfig) do
			if HUB.Config[k] ~= nil then
				if k == "iconPos" and type(v) == "table" then
					local cam = workspace.CurrentCamera
					local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
					local calcY = (v.ScaleY or 0) * vp.Y + (v.OffsetY or 10)
					local calcX = (v.ScaleX or 0) * vp.X + (v.OffsetX or 346)
					if calcY >= 0 and calcY <= (vp.Y - 40) and calcX >= 0 and calcX <= (vp.X - 40) then
						HUB.Config.iconPos = v
					else
						HUB.Config.iconPos = { ScaleX = 0, OffsetX = 346, ScaleY = 0, OffsetY = 10 }
					end
				elseif k == "bossPreSpawnThreshold" then
					local bSec = tonumber(v) or 15
					bSec = math.clamp(math.floor(bSec / 5 + 0.5) * 5, 5, 60)
					HUB.Config.bossPreSpawnThreshold = bSec
				else
					HUB.Config[k] = v
				end
			end
		end
	end
end

loadConfig()
-- ค่า nearest/farthest จาก session ก่อนหน้าอาจค้างใน prevConfig จึงแปลงให้เป็น ltr/rtl เสมอหลังโหลด
HUB.Config.dungeonCandleOrder = (HUB.Config.dungeonCandleOrder == "farthest") and "farthest" or "nearest"
HUB.Config.dungeonAfterClear = (HUB.Config.dungeonAfterClear == "replay" or HUB.Config.dungeonAfterClear == "leave") and HUB.Config.dungeonAfterClear or "wait"

local function getPrivateAttr(attrName)
	local pgui = PlayerGui or LocalPlayer:FindFirstChildOfClass("PlayerGui")
	local lpd = pgui and pgui:FindFirstChild("LumiPrivateData")
	if lpd then
		local v = lpd:GetAttribute(attrName)
		if v ~= nil then
			return v
		end
	end
	return LocalPlayer:GetAttribute(attrName)
end
HUB.GetPrivateAttr = getPrivateAttr

-- Shared Memoized JSON Decode Cache (ถอดรหัส 1 ครั้งต่อการเปลี่ยนจริง ใช้ร่วมกันทั้ง ItemTier / AutoLock / Salvage / Sell)
do
	local _jsonDecodeCache = {}
	function HUB.GetDecodedAttrJson(attrName, usePrivate)
		local raw = nil
		if usePrivate ~= false then
			raw = getPrivateAttr(attrName)
		else
			raw = LocalPlayer:GetAttribute(attrName)
		end
		if type(raw) ~= "string" or raw == "" then
			return nil, "{}"
		end
		local entry = _jsonDecodeCache[attrName]
		if entry and entry.raw == raw then
			return entry.decoded, raw
		end
		local ok, decoded = pcall(HttpService.JSONDecode, HttpService, raw)
		if ok and type(decoded) == "table" then
			_jsonDecodeCache[attrName] = { raw = raw, decoded = decoded }
			return decoded, raw
		end
		return nil, raw
	end
end

-- ===== 6.5 ระบบ Item Tier Ranking Engine, Central Registry & Zero-Flicker Reactive Overlay (v5.3) =====
do
	local RS = game:GetService("ReplicatedStorage")
	local Shared = RS:WaitForChild("Shared", 30)
	local gdMod = Shared and (Shared:FindFirstChild("GearData") or Shared:WaitForChild("GearData", 15))
	local guMod = Shared and (Shared:FindFirstChild("GearUtil") or Shared:WaitForChild("GearUtil", 15))
	local GearData = gdMod and require(gdMod)
	local GearUtil = guMod and require(guMod)
	HUB.GearData = GearData
	HUB.GearUtil = GearUtil

	local TIER_COLORS = {
		SS = Color3.fromRGB(255, 42, 85),   -- #FF2A55 Bold Ruby Red (God Roll)
		S  = Color3.fromRGB(255, 159, 0),  -- #FF9F00 Vivid Amber Gold (Great Roll)
		A  = Color3.fromRGB(168, 69, 255), -- #A845FF Electric Violet (Good Roll)
		B  = Color3.fromRGB(0, 132, 255),  -- #0084FF Brilliant Azure Blue (Decent Roll)
		C  = Color3.fromRGB(40, 200, 64),  -- #28C840 Emerald Green (Average Roll)
		D  = Color3.fromRGB(142, 149, 165),-- #8E95A5 Crisp Steel Blue-Gray (Poor Roll)
		F  = Color3.fromRGB(90, 96, 110),  -- #5A606E Muted Gunmetal (Scrap Roll)
	}

	local TIER_DARK_STROKES = {
		SS = Color3.fromRGB(35, 5, 10),
		S  = Color3.fromRGB(40, 20, 0),
		A  = Color3.fromRGB(30, 5, 45),
		B  = Color3.fromRGB(0, 20, 50),
		C  = Color3.fromRGB(5, 35, 15),
		D  = Color3.fromRGB(20, 25, 30),
		F  = Color3.fromRGB(15, 15, 20),
	}

	-- ตารางกฎสเตตัสต้องห้าม (Forbidden Stats) ตามชนิดของอุปกรณ์
	local FORBIDDEN_RULES = {
		melee_phys   = { INT = true, MATK = true, RangedDmg = true },                 -- อาวุธตีใกล้ (รวม Hand Wraps / MuayThai): ห้ามมี INT, MATK, RangedDmg (DEX ให้ HIT/ATK/ASPD)
		ranged_phys  = { INT = true, MATK = true, MeleeDmg = true },                  -- อาวุธตีไกล (ธนู / ปืนคู่ Twin Revolvers): ห้ามมี INT, MATK, MeleeDmg (STR ให้ ATK/Weight)
		magic_weapon = { STR = true, ATK = true, MeleeDmg = true, RangedDmg = true }, -- อาวุธเวททั่วไป (คทา/ไม้เท้า/Skull Staff): ห้ามมีสายกายภาพ
		flask_magic  = { STR = true, MeleeDmg = true },                               -- อาวุธขวดน้ำยา Alchemist: ห้ามมี STR, MeleeDmg (ปลดล็อก AGI สำหรับขวด)
		ring_phys    = { INT = true, MATK = true },                                   -- แหวนกายภาพ: ห้ามมี INT, MATK
		ring_magic   = { STR = true, ATK = true, MeleeDmg = true, RangedDmg = true }, -- แหวนเวทย์: ห้ามมีสายกายภาพ (ปลดล็อก AGI)
	}

	local function classifyArchetype(resolved, rawGear)
		local kind = resolved.Kind
		local slot = resolved.Slot
		local id = string.lower(resolved.Id or rawGear.Id or "")
		local isFlask = id:find("flask") or resolved.IsFlask == true or (rawGear and rawGear.IsFlask == true)
		local isWraps = id:find("wraps") or resolved.IsWraps == true or (rawGear and rawGear.IsWraps == true)
		local isSabres = id:find("sabre") or resolved.IsSabres == true or (rawGear and rawGear.IsSabres == true)
		local isRevolver = id:find("revolver") or resolved.IsRevolver == true or (rawGear and rawGear.IsRevolver == true)
		if kind == "weapon" then
			if isRevolver or id:find("bow") or resolved.AttackType == "ranged" or resolved.WeaponType == "bow" then
				return "ranged_phys"
			elseif isFlask then
				return "flask_magic"
			elseif isWraps then
				return "melee_phys"
			elseif isSabres or id:find("rod") or id:find("staff") or id:find("skullstaff") or resolved.MATK ~= nil then
				return "magic_weapon"
			else
				return "melee_phys"
			end
		elseif slot == "Acc" or slot == "Acc1" or slot == "Acc2" then
			if id:find("ring_water") or resolved.MATK ~= nil or (resolved.MainKey == "MATK") then
				return "ring_magic"
			else
				return "ring_phys"
			end
		else
			return "armor"
		end
	end

	local ItemTier = {
		Colors = TIER_COLORS,
		Strokes = TIER_DARK_STROKES,
		LastSummary = { SS = 0, S = 0, A = 0, B = 0, C = 0, D = 0, F = 0, Total = 0 },
		InvCache = nil,
		Registry = {}, -- Central Pre-calculated Registry: [ref] = { Grade, Score, RawGrade, HasForbidden, ForbiddenList, Name, Tier, Might, SetId, Archetype }
		Signatures = {}, -- Delta Memoization Cache: [ref] = signature
		Cache = nil,   -- Backward compatibility alias to Registry
		SelectedRef = nil,
	}
	ItemTier.Cache = ItemTier.Registry
	HUB.ItemTier = ItemTier

	local lastGcAttempt = 0
	local function getInvTable()
		if ItemTier.InvCache and type(ItemTier.InvCache.cells) == "table" and type(ItemTier.InvCache.cellOf) == "table" then
			return ItemTier.InvCache
		end
		local now = os.clock()
		local hasFilterGc = (type(EXEC.filtergc) == "function")
		local cooldown = hasFilterGc and 3.0 or 10.0
		if now - lastGcAttempt < cooldown then
			return nil
		end
		lastGcAttempt = now
		if hasFilterGc then
			local okF, match = pcall(EXEC.filtergc, "table", { Keys = { "cellOf", "cells" } }, true)
			if okF and type(match) == "table" and rawget(match, "cellOf") and rawget(match, "cells") then
				ItemTier.InvCache = match
				return match
			end
		elseif type(EXEC.getgc) == "function" then
			for _, obj in ipairs(EXEC.getgc(true)) do
				if type(obj) == "table" and rawget(obj, "cellOf") and rawget(obj, "cells") then
					ItemTier.InvCache = obj
					return obj
				end
			end
		end
		return nil
	end

	function ItemTier.EvaluateGear(ref, rawGear)
		if (not GearData or not GearUtil) and Shared then
			if not GearData and Shared:FindFirstChild("GearData") then
				pcall(function() GearData = require(Shared.GearData); HUB.GearData = GearData end)
			end
			if not GearUtil and Shared:FindFirstChild("GearUtil") then
				pcall(function() GearUtil = require(Shared.GearUtil); HUB.GearUtil = GearUtil end)
			end
		end
		if not GearData or not GearUtil or type(rawGear) ~= "table" then return nil end
		local resolved = GearUtil.Resolve(ref, { [ref] = rawGear })
		if not resolved then return nil end

		local tier = tonumber(rawGear.T) or tonumber(resolved.Tier) or 1
		local might = tonumber(rawGear.M) or tonumber(resolved.Might) or 0
		local options = rawGear.O or {}
		local setId = rawGear.S or resolved.SetId
		local kind = resolved.Kind
		local slot = resolved.Slot
		local t6Grp = (tier == 6 and type(GearData.T6Group) == "function" and GearData.T6Group(resolved)) or nil

		local archetype = classifyArchetype(resolved, rawGear)
		local forbiddenMap = FORBIDDEN_RULES[archetype]
		local specKeys = GearData.SpecialKeys or {}

		-- =====================================================================
		-- 1. Main Stat Min-Max Score (Normalized Roll Ratio)
		-- =====================================================================
		local mainMin, mainMax = 0, 0
		if kind == "weapon" then
			local r = GearData.Main and GearData.Main.WeaponAtk and GearData.Main.WeaponAtk[tier]
			if r then mainMin, mainMax = r[1], r[2] end
		elseif slot == "Body" then
			local r = GearData.Main and GearData.Main.BodyDef and GearData.Main.BodyDef[tier]
			if r then mainMin, mainMax = r[1], r[2] end
		elseif slot == "Acc" or slot == "Acc1" or slot == "Acc2" then
			local r = GearData.Main and GearData.Main.RingAtk and GearData.Main.RingAtk[tier]
			if r then mainMin, mainMax = r[1], r[2] end
		else
			local r = GearData.Main and GearData.Main.PieceDef and GearData.Main.PieceDef[tier]
			if r then mainMin, mainMax = r[1], r[2] end
		end

		local ratioMain = 0.5
		if mainMax > mainMin then
			ratioMain = math.clamp((might - mainMin) / (mainMax - mainMin), 0, 1)
		end

		-- =====================================================================
		-- 2. Special Option Min-Max Score (Normalized Roll Ratio)
		-- =====================================================================
		local ratioSpecial = 0
		local hasSpecialOpt = false
		local specVal = nil
		local specMax = nil
		for optKey, val in pairs(options) do
			if specKeys[optKey] then
				hasSpecialOpt = true
				specVal = val
				local r = nil
				if type(GearData.OptionRange) == "function" then
					local okRange, resRange = pcall(GearData.OptionRange, optKey, tier, true, t6Grp)
					if okRange and type(resRange) == "table" then r = resRange end
				end
				if not r and GearData.Options and GearData.Options.SpecialRange and GearData.Options.SpecialRange[optKey] then
					r = GearData.Options.SpecialRange[optKey][tier]
				end

				if r and type(r) == "table" and r[2] and r[1] then
					specMax = r[2]
					if r[2] > r[1] then
						ratioSpecial = math.clamp((val - r[1]) / (r[2] - r[1]), 0, 1)
					else
						ratioSpecial = 1.0
					end
				else
					ratioSpecial = 0.7
				end
				break
			end
		end

		-- =====================================================================
		-- 3. Random Stats Min-Max & Forbidden Stats Detection
		-- =====================================================================
		local hasForbidden = false
		local forbiddenList = {}
		local validStatsSum = 0
		local validStatsCount = 0

		for optKey, val in pairs(options) do
			if not specKeys[optKey] then
				if forbiddenMap and forbiddenMap[optKey] then
					hasForbidden = true
					table.insert(forbiddenList, optKey)
				else
					local r = nil
					if type(GearData.OptionRange) == "function" then
						local okRange, resRange = pcall(GearData.OptionRange, optKey, tier, false, t6Grp)
						if okRange and type(resRange) == "table" then r = resRange end
					end
					local sMin, sMax = 1, tier * 2
					if r and type(r) == "table" and r[1] and r[2] then
						sMin, sMax = r[1], r[2]
					end
					local ratio = 0.5
					if sMax > sMin then
						ratio = math.clamp((val - sMin) / (sMax - sMin), 0, 1)
					else
						ratio = 1.0
					end
					validStatsSum = validStatsSum + ratio
					validStatsCount = validStatsCount + 1
				end
			end
		end

		local avgValidRatio = (validStatsCount > 0) and (validStatsSum / validStatsCount) or 0
		local expectedLines = 3
		if GearData.Options and GearData.Options.Lines and GearData.Options.Lines[tier] then
			expectedLines = GearData.Options.Lines[tier]
		end
		local lineCompleteness = math.clamp(validStatsCount / math.max(expectedLines, 1), 0, 1)

		-- =====================================================================
		-- 4. Set Score & Weight Distribution (Total 100 Points)
		-- =====================================================================
		local sMain = 0
		local sSpecial = 0
		local sRandom = 0
		local sSet = 0

		-- เฉพาะเกราะ Tier 5 และ Tier 6 เท่านั้นที่สุ่มติดเซ็ตได้ตาม GearData.CanHaveSet
		local isGearWithSet = (archetype == "armor" and tier >= 5)
		if isGearWithSet then
			-- Armor (T5-T6): Main 30 | Special 30 | Random 25 | Set 15
			local maxMain, maxSpecial, maxRandom, maxSet = 30, 30, 25, 15
			if not hasSpecialOpt and tier <= 2 then
				maxMain, maxSpecial, maxRandom = 45, 0, 40
			end

			sMain = ratioMain * maxMain
			sSpecial = hasSpecialOpt and (ratioSpecial * maxSpecial) or 0
			sRandom = ((avgValidRatio * 0.75) + (lineCompleteness * 0.25)) * maxRandom

			if setId then
				if setId == "bloodlord" then
					sSet = 15
				elseif setId == "luckystar" or setId == "azurestar" or setId == "blackstar" then
					sSet = 13
				else
					sSet = 10
				end
				if setId == "warrior" and (options.STR or options.ATK or options.CRIT or options.VIT or options.DEF or options.HpPercent or options.DefPercent or options.AtkPercent or options.AtkMatkPercent or options.MeleeDmg or options.CritDmg or options.SkillSingle or options.SkillAoe) then
					sSet = math.min(15, sSet + 2)
				elseif setId == "archmage" and (options.INT or options.MATK or options.SP or options.CastSpeed or options.MDEF or options.SpPercent or options.SpCost or options.SpRegenPercent or options.MatkPercent or options.AtkMatkPercent or options.Cooldown or options.SkillSingle or options.SkillAoe) then
					sSet = math.min(15, sSet + 2)
				elseif setId == "guardian" and (options.DEF or options.VIT or options.HP or options.DefPercent or options.HpPercent or options.DmgReduce or options.SkillTaken or options.HitTaken or options.HpRegenMax or options.HpRegenPercent) then
					sSet = math.min(15, sSet + 2)
				elseif setId == "gale" and (options.AGI or options.ASPD or options.Speed or options.FLEE or options.SpeedR or options.RangedDmg or options.MeleeDmg or options.CRIT or options.CritDmg) then
					sSet = math.min(15, sSet + 2)
				elseif setId == "luckystar" and (options.LUK or options.CRIT or options.FLEE or options.HP or options.VIT or options.CritDmg or options.DropPct or options.ExpPct or options.AtkPercent or options.MatkPercent) then
					sSet = math.min(15, sSet + 2)
				elseif setId == "azurestar" and (options.INT or options.MATK or options.CastSpeed or options.SP or options.MDEF or options.SpPercent or options.SpCost or options.SpRegenPercent or options.MatkPercent or options.AtkMatkPercent or options.Cooldown or options.MPierce or options.SkillSingle or options.SkillAoe) then
					sSet = math.min(15, sSet + 2)
				elseif setId == "blackstar" and (options.Pierce or options.MPierce or options.CRIT or options.ATK or options.MATK or options.DmgReduce or options.HP or options.VIT or options.DEF or options.AtkPercent or options.MatkPercent or options.AtkMatkPercent or options.CritDmg or options.SkillSingle or options.SkillAoe) then
					sSet = math.min(15, sSet + 2)
				elseif setId == "bloodlord" and (options.STR or options.INT or options.ATK or options.MATK or options.AtkPercent or options.MatkPercent or options.AtkMatkPercent or options.CRIT or options.CritDmg or options.SkillSingle or options.SkillAoe) then
					sSet = math.min(15, sSet + 2)
				end
			end
		else
			-- Weapons & Rings: Main 35 | Special 35 | Random 30
			local maxMain, maxSpecial, maxRandom = 35, 35, 30
			if not hasSpecialOpt and tier <= 2 then
				maxMain, maxSpecial, maxRandom = 50, 0, 50
			end

			sMain = ratioMain * maxMain
			sSpecial = hasSpecialOpt and (ratioSpecial * maxSpecial) or 0

			if hasForbidden then
				sRandom = (validStatsCount / math.max(expectedLines, 1)) * (avgValidRatio * 15)
			else
				sRandom = ((avgValidRatio * 0.75) + (lineCompleteness * 0.25)) * maxRandom
			end
		end

		local total = math.floor(sMain + sSpecial + sRandom + sSet + 0.5)
		total = math.clamp(total, 0, 100)

		-- Raw Grade Thresholds
		local rawGrade = "F"
		if total >= 90 then rawGrade = "SS"
		elseif total >= 80 then rawGrade = "S"
		elseif total >= 70 then rawGrade = "A"
		elseif total >= 55 then rawGrade = "B"
		elseif total >= 40 then rawGrade = "C"
		elseif total >= 25 then rawGrade = "D"
		else rawGrade = "F"
		end

		-- =====================================================================
		-- 5. Tier Drop Penalty for Forbidden Stats
		-- Rule: Disqualify SS/S immediately + Drop 2 Grades
		-- =====================================================================
		local finalGrade = rawGrade
		if hasForbidden then
			if rawGrade == "SS" or rawGrade == "S" then
				finalGrade = "B"
			elseif rawGrade == "A" then
				finalGrade = "C"
			elseif rawGrade == "B" then
				finalGrade = "D"
			else
				finalGrade = "F"
			end
		end

		-- =====================================================================
		-- 6. Star Roll Evaluation (Main Stat + Special Stat Max Roll Quality)
		-- Rainbow: ทั้ง 2 Stats Max ทั้งคู่ (100% Both)
		-- Gold: รวมกันเฉลี่ย >= 90%
		-- Silver: รวมกันเฉลี่ย >= 80%
		-- =====================================================================
		local isMainMax = (mainMax > 0 and might >= mainMax)
		local isSpecialMax = (hasSpecialOpt and specMax and specVal and specVal >= specMax)
		local combinedScore = hasSpecialOpt and ((ratioMain + ratioSpecial) / 2) or ratioMain
		local starPct = math.floor(combinedScore * 100 + 0.5)
		local starType = nil

		if hasSpecialOpt then
			if isMainMax and isSpecialMax then
				starType = "Rainbow"
			elseif starPct >= 90 then
				starType = "Gold"
			elseif starPct >= 80 then
				starType = "Silver"
			end
		else
			if isMainMax then
				starType = "Rainbow"
			elseif starPct >= 90 then
				starType = "Gold"
			elseif starPct >= 80 then
				starType = "Silver"
			end
		end

		return {
			Grade = finalGrade,
			Score = total,
			RawGrade = rawGrade,
			HasForbidden = hasForbidden,
			ForbiddenList = forbiddenList,
			Name = resolved.Name,
			Tier = tier,
			Might = might,
			SetId = setId,
			Archetype = archetype,
			Star = starType,
			StarScore = combinedScore,
			IsMainMax = isMainMax,
			IsSpecialMax = isSpecialMax,
			RatioMain = ratioMain,
			RatioSpecial = ratioSpecial,
			Resolved = resolved,
		}
	end

	-- =========================================================================
	-- Single Source of Truth: Centralized Evaluation Registry (O(1) Instant Lookup)
	-- With Delta / Incremental Memoization Cache (Zero Stutter on Reroll / Drops)
	-- =========================================================================
	local function computeGearSig(rawGear)
		local optStr = ""
		if type(rawGear.O) == "table" then
			local parts = {}
			for k, v in pairs(rawGear.O) do
				table.insert(parts, k .. "=" .. tostring(v))
			end
			table.sort(parts)
			optStr = table.concat(parts, ",")
		end
		return (rawGear.Id or "") .. ":" .. tostring(rawGear.M or 0) .. ":" .. tostring(rawGear.T or 1) .. ":" .. tostring(rawGear.S or "") .. ":" .. optStr
	end

	function ItemTier.RefreshCache(forceFull)
		local gearJson = HUB.GetDecodedAttrJson("GearJson", true)
		if type(gearJson) ~= "table" then
			gearJson = {}
		end

		local storageJson = HUB.GetDecodedAttrJson("StorageGearJson", true)
		local storageG = nil
		if type(storageJson) == "table" and type(storageJson.G) == "table" then
			storageG = storageJson.G
		end

		if not next(gearJson) and not (storageG and next(storageG)) then
			table.clear(ItemTier.Registry)
			table.clear(ItemTier.Signatures)
			ItemTier.Cache = ItemTier.Registry
			return
		end

		local oldRegistry = ItemTier.Registry
		local oldSigs = ItemTier.Signatures
		local newRegistry = {}
		local newSigs = {}
		local summary = { SS = 0, S = 0, A = 0, B = 0, C = 0, D = 0, F = 0, Total = 0 }

		local function ingestGears(gearDict)
			if type(gearDict) ~= "table" then return end
			for ref, rawGear in pairs(gearDict) do
				if type(ref) == "string" and type(rawGear) == "table" then
					local sig = computeGearSig(rawGear)
					newSigs[ref] = sig

					local res = nil
					if not forceFull and oldSigs[ref] == sig and oldRegistry[ref] ~= nil then
						res = oldRegistry[ref]
					else
						res = ItemTier.EvaluateGear(ref, rawGear)
					end

					if res then
						newRegistry[ref] = res
						summary[res.Grade] = (summary[res.Grade] or 0) + 1
						summary.Total = summary.Total + 1
					end
				end
			end
		end

		ingestGears(gearJson)
		ingestGears(storageG)

		ItemTier.Registry = newRegistry
		ItemTier.Signatures = newSigs
		ItemTier.Cache = ItemTier.Registry
		ItemTier.LastSummary = summary

		if HUB.UI.TierStatusLabel and HUB.Config.itemTierBadges then
			HUB.UI.TierStatusLabel.Text = string.format(
				"สถานะ: เปิดใช้งาน · SS:%d S:%d A:%d B:%d C:%d D:%d F:%d (รวม %d ชิ้น)",
				summary.SS, summary.S, summary.A, summary.B, summary.C, summary.D, summary.F, summary.Total
			)
		end
	end
	ItemTier.RebuildRegistry = ItemTier.RefreshCache

	-- =========================================================================
	-- Reusable In-Place Badge Binder (Anti-Flicker & Theme Immunity)
	-- =========================================================================
	local function createOrUpdateBadge(parent, ref, eval, size, pos, anchor, badgeName)
		if not parent or not eval then return nil end
		local targetName = badgeName or "TierBadge"

		-- ป้องกันป้ายซ้อนทับ: หา badge ตัวแรก และลบตัวเกินทั้งหมดทันที
		local badge = nil
		for _, child in ipairs(parent:GetChildren()) do
			if child.Name == targetName then
				if not badge then
					badge = child
				else
					pcall(child.Destroy, child)
				end
			end
		end

		local color = TIER_COLORS[eval.Grade] or TIER_COLORS.F
		local strokeColor = TIER_DARK_STROKES[eval.Grade] or Color3.fromRGB(15, 15, 20)

		if badge and not badge:GetAttribute("LumiKeepColor") then
			pcall(badge.Destroy, badge)
			badge = nil
		end

		if not badge then
			badge = Instance.new("Frame")
			badge.Name = targetName
			badge.AnchorPoint = anchor or Vector2.new(1, 0)
			badge.Position = pos or UDim2.new(1, -2, 0, 2)
			badge.Size = size or UDim2.fromOffset(20, 15)
			badge.BorderSizePixel = 0
			badge.ZIndex = 25
			badge.BackgroundColor3 = color

			-- Critical Attributes: ป้องกัน UiThemeClient แทรกแซงเปลี่ยนเป็นสีขาว/ครีม 100%
			badge:SetAttribute("LumiKeepColor", true)
			badge:SetAttribute("LumiKeepRound", true)
			badge:SetAttribute("LumiNoLine", true)
			badge:SetAttribute("LumiClickThrough", true)

			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(0, 4)
			corner.Parent = badge

			local stroke = Instance.new("UIStroke")
			stroke.Name = "BadgeBorder"
			stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
			stroke.Color = strokeColor
			stroke.Thickness = 1
			stroke.Parent = badge

			local lbl = Instance.new("TextLabel")
			lbl.Name = "GradeLabel"
			lbl.Size = UDim2.fromScale(1, 1)
			lbl.BackgroundTransparency = 1
			lbl.Text = eval.Grade
			lbl.TextColor3 = Color3.fromRGB(255, 255, 255)
			lbl.Font = Enum.Font.GothamBlack
			local tSize = 13
			if size then
				if size.Y.Offset >= 20 then
					tSize = 15
				elseif size.Y.Offset >= 17 then
					tSize = 13
				else
					tSize = 12
				end
			end
			lbl.TextSize = tSize
			lbl.ZIndex = 26
			lbl:SetAttribute("LumiKeepColor", true)
			lbl:SetAttribute("LumiKeepText", true)
			lbl:SetAttribute("LumiKeepLight", true)
			lbl:SetAttribute("LumiKeepFont", true)
			lbl:SetAttribute("LumiNoTranslate", true)

			-- Contextual Text Outline: คมชัดทุกมิติ ตัวอักษรไม่กลืนกับพื้นหลัง
			local textStroke = Instance.new("UIStroke")
			textStroke.Name = "TextOutline"
			textStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
			textStroke.Color = Color3.fromRGB(5, 5, 8)
			textStroke.Thickness = 1.3
			textStroke.Parent = lbl

			lbl.Parent = badge
			badge.Parent = parent
		else
			-- In-Place Mutation: อัปเดตเฉพาะค่าที่เปลี่ยน ไม่ลบ/สร้างใหม่ ป้องกันอาการกระพริบ
			if badge.BackgroundColor3 ~= color then
				badge.BackgroundColor3 = color
			end
			if anchor and badge.AnchorPoint ~= anchor then
				badge.AnchorPoint = anchor
			end
			if pos and badge.Position ~= pos then
				badge.Position = pos
			end
			if size and badge.Size ~= size then
				badge.Size = size
			end
			local border = badge:FindFirstChild("BadgeBorder")
			if border and border.Color ~= strokeColor then
				border.Color = strokeColor
			end
			local lbl = badge:FindFirstChild("GradeLabel")
			if lbl then
				if lbl.Text ~= eval.Grade then
					lbl.Text = eval.Grade
				end
				if lbl.TextColor3 ~= Color3.fromRGB(255, 255, 255) then
					lbl.TextColor3 = Color3.fromRGB(255, 255, 255)
				end
				if not lbl:GetAttribute("LumiKeepText") then
					lbl:SetAttribute("LumiKeepColor", true)
					lbl:SetAttribute("LumiKeepText", true)
					lbl:SetAttribute("LumiKeepLight", true)
					lbl:SetAttribute("LumiKeepFont", true)
					lbl:SetAttribute("LumiNoTranslate", true)
				end
				local tSize = 13
				if size then
					if size.Y.Offset >= 20 then
						tSize = 15
					elseif size.Y.Offset >= 17 then
						tSize = 13
					else
						tSize = 12
					end
				end
				if lbl.TextSize ~= tSize then
					lbl.TextSize = tSize
				end
			end
			if not badge.Visible then
				badge.Visible = true
			end
		end

		badge:SetAttribute("BoundRef", ref)
		return badge
	end

	local STAR_IMAGE = "rbxassetid://127066642314924"
	local STAR_COLORS = {
		Silver = Color3.fromRGB(240, 248, 255),
		Gold = Color3.fromRGB(255, 215, 0),
		Rainbow = Color3.fromRGB(255, 255, 255)
	}

	local function createOrUpdateStarBadge(parent, ref, eval, size, pos, anchor, badgeName)
		if not parent then return nil end
		local targetName = badgeName or "StarBadge"
		local starType = eval and eval.Star

		if not starType then
			local firstFound = false
			for _, child in ipairs(parent:GetChildren()) do
				if child.Name == targetName then
					if not firstFound then
						firstFound = true
						if child.Visible then child.Visible = false end
					else
						pcall(child.Destroy, child)
					end
				end
			end
			return nil
		end

		local star = nil
		for _, child in ipairs(parent:GetChildren()) do
			if child.Name == targetName then
				if not star then
					star = child
				else
					pcall(child.Destroy, child)
				end
			end
		end

		if not star then
			star = Instance.new("ImageLabel")
			star.Name = targetName
			star.AnchorPoint = anchor or Vector2.new(1, 0)
			star.Position = pos or UDim2.new(1, -5, 0, 21)
			star.Size = size or UDim2.fromOffset(18, 18)
			star.BackgroundTransparency = 1
			star.Image = STAR_IMAGE
			star.ScaleType = Enum.ScaleType.Fit
			star.ZIndex = 27

			star:SetAttribute("LumiKeepColor", true)
			star:SetAttribute("LumiSkipIcon", true)
			star:SetAttribute("LumiNoLine", true)
			star:SetAttribute("LumiClickThrough", true)

			local grad = Instance.new("UIGradient")
			grad.Name = "RainbowGrad"
			grad.Color = ColorSequence.new({
				ColorSequenceKeypoint.new(0.00, Color3.fromRGB(255, 60, 60)),
				ColorSequenceKeypoint.new(0.20, Color3.fromRGB(255, 165, 30)),
				ColorSequenceKeypoint.new(0.40, Color3.fromRGB(255, 235, 40)),
				ColorSequenceKeypoint.new(0.60, Color3.fromRGB(40, 230, 90)),
				ColorSequenceKeypoint.new(0.80, Color3.fromRGB(40, 180, 255)),
				ColorSequenceKeypoint.new(1.00, Color3.fromRGB(190, 70, 255)),
			})
			grad.Rotation = 45
			grad.Enabled = (starType == "Rainbow")
			grad.Parent = star

			star.ImageColor3 = STAR_COLORS[starType] or Color3.fromRGB(255, 255, 255)
			star.Parent = parent
		else
			local shadow = star:FindFirstChild("StarShadow")
			if shadow then pcall(shadow.Destroy, shadow) end

			if pos and star.Position ~= pos then star.Position = pos end
			if size and star.Size ~= size then star.Size = size end
			if anchor and star.AnchorPoint ~= anchor then star.AnchorPoint = anchor end
			local targetColor = STAR_COLORS[starType] or Color3.fromRGB(255, 255, 255)
			if star.ImageColor3 ~= targetColor then star.ImageColor3 = targetColor end

			local grad = star:FindFirstChild("RainbowGrad")
			if grad then
				local isRainbow = (starType == "Rainbow")
				if grad.Enabled ~= isRainbow then grad.Enabled = isRainbow end
			end
			if not star.Visible then star.Visible = true end
		end

		star:SetAttribute("BoundRef", ref)
		return star
	end

	local function isTierActive()
		return HUB.Alive and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN and HUB.Config.itemTierBadges
	end

	function ItemTier.ClearBadges()
		purgeAllTierBadgesAndHooks(false, true)
	end

	local _dynamicCellConns = setmetatable({}, { __mode = "k" })
	local function bindDynamicCellClick(btn, callback)
		if not btn or not btn:IsA("GuiButton") then return end
		local prevConn = _dynamicCellConns[btn]
		if prevConn then
			pcall(function() prevConn:Disconnect() end)
			_dynamicCellConns[btn] = nil
		end
		local conn = btn.MouseButton1Click:Connect(callback)
		_dynamicCellConns[btn] = conn
		if btn.Destroying then
			btn.Destroying:Once(function()
				local cur = _dynamicCellConns[btn]
				if cur == conn then
					_dynamicCellConns[btn] = nil
				end
				pcall(function() conn:Disconnect() end)
			end)
		end
	end
	function HUB.CleanupItemTierCellConns()
		for btn, conn in pairs(_dynamicCellConns) do
			pcall(function() conn:Disconnect() end)
			_dynamicCellConns[btn] = nil
		end
	end

	local function hideCellBadgesInPlace(container)
		if not container then return end
		local keptTier, keptStar = false, false
		for _, child in ipairs(container:GetChildren()) do
			if child.Name == "TierBadge" then
				if not keptTier then
					keptTier = true
					if child:IsA("GuiObject") and child.Visible then child.Visible = false end
				else
					pcall(child.Destroy, child)
				end
			elseif child.Name == "StarBadge" then
				if not keptStar then
					keptStar = true
					if child:IsA("GuiObject") and child.Visible then child.Visible = false end
				else
					pcall(child.Destroy, child)
				end
			end
		end
	end

	local function applyCellBadge(cell, ref)
		if not isTierActive() then return end
		if not cell or not cell:IsA("GuiObject") then return end
		local eval = ref and (ItemTier.Registry[ref] or ItemTier.Cache[ref])
		if eval then
			-- ย้าย Tier Badge ไปมุมบนซ้าย (Top-Left: 0, 2, 0, 2)
			createOrUpdateBadge(cell, ref, eval, UDim2.fromOffset(24, 17), UDim2.new(0, 2, 0, 2), Vector2.new(0, 0))
			-- ย้าย Star Badge ใต้ Tier Badge ที่มุมบนซ้าย (Top-Left: 0, 5, 0, 21)
			createOrUpdateStarBadge(cell, ref, eval, UDim2.fromOffset(18, 18), UDim2.new(0, 5, 0, 21), Vector2.new(0, 0))
			local itemCount = cell:FindFirstChild("ItemCount")
			if itemCount and itemCount:IsA("TextLabel") then
				if itemCount.Text:match("^[IVXLCDM]+$") then
					-- ซ่อนเลขโรมันบอกระดับ Tier ของเกม เพราะมีป้าย Tier Badge ชัดเจนแล้ว
					itemCount.Visible = false
				elseif itemCount.Text:match("^[IVXLCDM]+%+(%d+)$") then
					-- แสดงเฉพาะเลขตีบวก (+5) และคงพิกัดมุมบนขวาแท้ของเกม ไม่ดันออกข้าง
					local plus = itemCount.Text:match("%+(%d+)$")
					itemCount.Text = "+" .. plus
					itemCount.Position = UDim2.new(1, -67, 0, 1)
					itemCount.Visible = true
				end
			end
		else
			hideCellBadgesInPlace(cell)
			local itemCount = cell:FindFirstChild("ItemCount")
			if itemCount and itemCount:IsA("TextLabel") then
				itemCount.Position = UDim2.new(1, -67, 0, 1)
				if not itemCount.Visible then itemCount.Visible = true end
			end
		end
	end
	ItemTier.ApplyCellBadge = applyCellBadge

	local function resolveCurrentPopupRef()
		local pgui = LocalPlayer:FindFirstChild("PlayerGui")
		if not pgui then return nil end
		local lumi = pgui:FindFirstChild("LumiInventory")
		local popup = lumi and lumi:FindFirstChild("ItemPopup")
		if not popup then return nil end

		local head = popup:FindFirstChild("Head")
		local titleLbl = head and head:FindFirstChild("Title")
		local titleText = titleLbl and titleLbl.Text or ""
		local baseTitle = titleText:match("^(.-)%s*%+%d+$") or titleText:match("^(.-)%s*x%d+$") or titleText
		baseTitle = baseTitle:match("^%s*(.-)%s*$")

		-- 1. ตรวจสอบ Upvalue ตรงจากปุ่ม Action ใน InventoryClient (u3040) — แม่นยำ 100%
		local buttons = popup:FindFirstChild("Buttons")
		if buttons and type(EXEC.getconnections) == "function" and type(EXEC.getupvalues) == "function" then
			for _, btn in ipairs(buttons:GetChildren()) do
				if btn:IsA("TextButton") then
					local conns = EXEC.getconnections(btn.MouseButton1Click)
					for _, c in ipairs(conns) do
						if c.Function then
							local uvs = EXEC.getupvalues(c.Function)
							for _, val in pairs(uvs) do
								if type(val) == "string" and val:match("^g%d+$") then
									local eval = ItemTier.Registry[val]
									if eval and (baseTitle == "" or eval.Name == baseTitle) then
										return val
									end
								end
							end
						end
					end
				end
			end
		end

		-- 2. ตรวจสอบค่า SelectedRef ปัจจุบัน ถ้าชื่อตรงกับ Title.Text ให้คงตัวเดิมไว้ (ไม่เปลี่ยนสลับไปมา)
		if ItemTier.SelectedRef and baseTitle ~= "" then
			local curEval = ItemTier.Registry[ItemTier.SelectedRef]
			if curEval and curEval.Name == baseTitle then
				return ItemTier.SelectedRef
			end
		end

		-- 3. ตรวจสอบอุปกรณ์ที่สวมใส่อยู่จาก EquipJson / WeaponId
		if baseTitle ~= "" then
			local equipJsonStr = LocalPlayer:GetAttribute("EquipJson") or "{}"
			local okEquip, equipJson = pcall(HttpService.JSONDecode, HttpService, equipJsonStr)
			if okEquip and type(equipJson) == "table" then
				local weaponId = LocalPlayer:GetAttribute("WeaponId")
				if type(weaponId) == "string" and weaponId ~= "" then
					equipJson.RightHand = weaponId
				end
				for _, ref in pairs(equipJson) do
					local eval = ref and ItemTier.Registry[ref]
					if eval and eval.Name and eval.Name == baseTitle then
						return ref
					end
				end
			end
		end

		-- 4. ค้นหาไอเทมใน InventoryCache ที่ตรงกับชื่อใน Title
		local inv = getInvTable()
		if inv and type(inv.cells) == "table" and baseTitle ~= "" then
			for ref, data in pairs(inv.cells) do
				local eval = ItemTier.Registry[ref]
				if eval and eval.Name == baseTitle then
					return ref
				end
			end
		end

		return nil
	end
	ItemTier.ResolveCurrentPopupRef = resolveCurrentPopupRef

	local function updatePopupBadge(ref)
		if not isTierActive() then return end
		local pgui = LocalPlayer:FindFirstChild("PlayerGui")
		if not pgui then return end
		local lumi = pgui:FindFirstChild("LumiInventory")
		local popup = lumi and lumi:FindFirstChild("ItemPopup")
		if not popup then return end
		local head = popup:FindFirstChild("Head")
		if not head then return end

		-- ถ้าหน้าต่าง ItemPopup ไม่ได้เปิดอยู่ ให้ซ่อน Badge ทั้งคู่
		if not popup.Visible then
			for _, b in ipairs(head:GetChildren()) do
				if (b.Name == "PopupTierBadge" or b.Name == "PopupStarBadge") and b.Visible then
					b.Visible = false
				end
			end
			return
		end

		-- ระบุ targetRef อย่างแม่นยำ
		local targetRef = ref or resolveCurrentPopupRef()
		local eval = targetRef and (ItemTier.Registry[targetRef] or ItemTier.Cache[targetRef])

		-- ถ้าไอเทมที่เลือกไม่ใช่ Gear (เช่น ยา, ขยะ, วัตถุดิบ) หรือไม่พบข้อมูล ให้ซ่อน Badge
		if not eval then
			for _, b in ipairs(head:GetChildren()) do
				if (b.Name == "PopupTierBadge" or b.Name == "PopupStarBadge") and b.Visible then
					b.Visible = false
				end
			end
			return
		end

		-- บันทึก SelectedRef ล่าสุดไว้เสมอ
		ItemTier.SelectedRef = targetRef

		local color = TIER_COLORS[eval.Grade] or TIER_COLORS.F
		local strokeColor = TIER_DARK_STROKES[eval.Grade] or Color3.fromRGB(15, 15, 20)
		local newText = string.format("TIER %s · %d%%", eval.Grade, math.floor(eval.Score + 0.5))

		-- ป้องกันป้ายซ้อนทับใน Head
		local badge = nil
		for _, child in ipairs(head:GetChildren()) do
			if child.Name == "PopupTierBadge" then
				if not badge then
					badge = child
				else
					pcall(child.Destroy, child)
				end
			end
		end

		if not badge then
			badge = Instance.new("Frame")
			badge.Name = "PopupTierBadge"
			badge.AnchorPoint = Vector2.new(1, 0)
			badge.Position = UDim2.new(1, -6, 0, 6)
			badge.Size = UDim2.fromOffset(84, 24)
			badge.BorderSizePixel = 0
			badge.ZIndex = 30
			badge.BackgroundColor3 = color
			badge:SetAttribute("LumiKeepColor", true)
			badge:SetAttribute("LumiKeepRound", true)
			badge:SetAttribute("LumiNoLine", true)
			badge:SetAttribute("LumiClickThrough", true)

			local corner = Instance.new("UICorner")
			corner.CornerRadius = UDim.new(0, 4)
			corner.Parent = badge

			local stroke = Instance.new("UIStroke")
			stroke.Name = "Border"
			stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
			stroke.Color = strokeColor
			stroke.Thickness = 1.5
			stroke.Parent = badge

			local lbl = Instance.new("TextLabel")
			lbl.Name = "Text"
			lbl.Size = UDim2.fromScale(1, 1)
			lbl.BackgroundTransparency = 1
			lbl.Font = Enum.Font.GothamBlack
			lbl.TextSize = 13
			lbl.TextColor3 = Color3.fromRGB(255, 255, 255)
			lbl.Text = newText
			lbl.ZIndex = 31
			lbl:SetAttribute("LumiKeepColor", true)
			lbl:SetAttribute("LumiKeepText", true)
			lbl:SetAttribute("LumiKeepLight", true)
			lbl:SetAttribute("LumiKeepFont", true)
			lbl:SetAttribute("LumiNoTranslate", true)

			local tstroke = Instance.new("UIStroke")
			tstroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
			tstroke.Color = Color3.fromRGB(10, 10, 15)
			tstroke.Thickness = 1
			tstroke.Parent = lbl

			lbl.Parent = badge
			badge.Parent = head
		else
			-- In-Place Mutation: ปรับเฉพาะ property ที่เปลี่ยน ไม่ destroy หรือ toggle visible ไปมา ตัดการกระพริบ 100%
			if not badge.Visible then
				badge.Visible = true
			end
			if badge.BackgroundColor3 ~= color then
				badge.BackgroundColor3 = color
			end
			local bBorder = badge:FindFirstChild("Border")
			if bBorder and bBorder.Color ~= strokeColor then
				bBorder.Color = strokeColor
			end
			local lbl = badge:FindFirstChild("Text")
			if lbl then
				if lbl.Text ~= newText then
					lbl.Text = newText
				end
				if lbl.TextColor3 ~= Color3.fromRGB(255, 255, 255) then
					lbl.TextColor3 = Color3.fromRGB(255, 255, 255)
				end
				if not lbl:GetAttribute("LumiKeepText") then
					lbl:SetAttribute("LumiKeepColor", true)
					lbl:SetAttribute("LumiKeepText", true)
					lbl:SetAttribute("LumiKeepLight", true)
					lbl:SetAttribute("LumiKeepFont", true)
					lbl:SetAttribute("LumiNoTranslate", true)
				end
			end
		end

		-- แยกสร้างหรืออัปเดต PopupStarBadge ให้เป็น Icon แยกข้างป้าย Tier
		createOrUpdateStarBadge(head, targetRef, eval, UDim2.fromOffset(22, 22), UDim2.new(1, -94, 0, 7), Vector2.new(1, 0), "PopupStarBadge")
	end
	ItemTier.UpdatePopupBadge = updatePopupBadge

	local EQUIP_SLOT_DEFS = {
		{ slotName = "Slot_RightHand", equipKey = "RightHand", useWeaponId = true },
		{ slotName = "Slot_HeadTop", equipKey = "HeadTop" },
		{ slotName = "Slot_HeadMid", equipKey = "HeadMid" },
		{ slotName = "Slot_Body", equipKey = "Body" },
		{ slotName = "Slot_Garment", equipKey = "Garment" },
		{ slotName = "Slot_Shoes", equipKey = "Shoes" },
		{ slotName = "Slot_Acc1", equipKey = "Acc1" },
		{ slotName = "Slot_Acc2", equipKey = "Acc2" },
	}

	local function resolveEquippedSlotRef(slotDef, equipJson, weaponId)
		if slotDef.useWeaponId then
			if type(weaponId) == "string" and weaponId ~= "" then
				return weaponId
			end
			if type(equipJson) == "table" and type(equipJson.RightHand) == "string" and equipJson.RightHand ~= "" then
				return equipJson.RightHand
			end
			return nil
		end
		if type(equipJson) == "table" then
			local v = equipJson[slotDef.equipKey]
			if type(v) == "string" and v ~= "" then
				return v
			end
		end
		return nil
	end

	function ItemTier.UpdateBadges()
		if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
		if not HUB.Config.itemTierBadges then
			ItemTier.ClearBadges()
			return
		end

		local pgui = LocalPlayer:FindFirstChild("PlayerGui")
		if not pgui then return end

		-- อัปเดต Single Source of Truth Cache ถ้ายังไม่มีข้อมูล
		if not next(ItemTier.Registry) then
			ItemTier.RefreshCache()
		end

		-- =========================================================================
		-- Sub-routine A: Bag Inventory Badges (LumiInventory) — Zero Flicker & Conflict Free
		-- =========================================================================
		local lumi = pgui:FindFirstChild("LumiInventory")
		local invWin = lumi and lumi:FindFirstChild("InventoryWindow", true)
		if invWin and invWin.Visible then
			local sf = invWin:FindFirstChild("ScrollingFrame", true)
			local inv = getInvTable()
			if sf and inv and type(inv.cellOf) == "table" then
				-- In-Place Mutation 100%: ไม่ Destroy ทิ้งก่อน เพื่อตัดปัญหาภาพกะพริบ
				for _, child in ipairs(sf:GetChildren()) do
					if child:IsA("GuiObject") and child.Visible then
						local ref = inv.cellOf[child]
						applyCellBadge(child, ref)
					end
				end
			end
		end

		-- =========================================================================
		-- Sub-routine B: Equipped Slots Badges (LumiBagScreen) — Conflict Free Overlay
		-- =========================================================================
		local bagScreen = pgui:FindFirstChild("LumiBagScreen")
		if bagScreen and bagScreen.Enabled then
			local equipJsonStr = LocalPlayer:GetAttribute("EquipJson") or "{}"
			local okEquip, equipJson = pcall(HttpService.JSONDecode, HttpService, equipJsonStr)
			if not okEquip or type(equipJson) ~= "table" then equipJson = {} end

			local weaponId = LocalPlayer:GetAttribute("WeaponId")

			-- Persistent Overlay Container: อยู่เหนือ slotBtn และไม่ถูก LumiPage.Clear() ลบทิ้ง (ป้องกันซ้อนทับ)
			local overlay = nil
			for _, child in ipairs(bagScreen:GetChildren()) do
				if child.Name == "LumiEquipTierOverlay" then
					if not overlay then
						overlay = child
					else
						pcall(child.Destroy, child)
					end
				end
			end
			if not overlay then
				overlay = Instance.new("Frame")
				overlay.Name = "LumiEquipTierOverlay"
				overlay.Size = UDim2.fromScale(1, 1)
				overlay.Position = UDim2.new()
				overlay.BackgroundTransparency = 1
				overlay.BorderSizePixel = 0
				overlay.ZIndex = 25
				overlay:SetAttribute("LumiKeepColor", true)
				overlay:SetAttribute("LumiClickThrough", true)
				overlay.Parent = bagScreen
			elseif not overlay.Visible then
				overlay.Visible = true
			end

			local activeOverlayBadges = {}
			for _, slotDef in ipairs(EQUIP_SLOT_DEFS) do
				local slotName = slotDef.slotName
				local ref = resolveEquippedSlotRef(slotDef, equipJson, weaponId)
				local slotBtn = bagScreen:FindFirstChild(slotName)
				local badgeName = "EquipTierBadge_" .. slotName
				local starBadgeName = "EquipStarBadge_" .. slotName
				local eval = nil
				if ref then
					eval = ItemTier.Cache[ref]
				end

				if eval and slotBtn and slotBtn:IsA("GuiObject") and slotBtn.Visible then
					activeOverlayBadges[badgeName] = true
					activeOverlayBadges[starBadgeName] = true
					local slotRightScale = slotBtn.Position.X.Scale + slotBtn.Size.X.Scale
					local slotRightOffset = slotBtn.Position.X.Offset + slotBtn.Size.X.Offset
					local slotTopScale = slotBtn.Position.Y.Scale
					local slotTopOffset = slotBtn.Position.Y.Offset

					-- วางตำแหน่ง Tier Badge ไว้มุมบนขวา (AnchorPoint 1,0) เปิดพื้นที่มุมบนซ้ายให้เห็นเลขตีบวก (+Plus) ของเกมชัดเจน
					local bPos = UDim2.new(
						slotRightScale,
						slotRightOffset - 3,
						slotTopScale,
						slotTopOffset + 3
					)
					createOrUpdateBadge(overlay, ref, eval, UDim2.fromOffset(28, 20), bPos, Vector2.new(1, 0), badgeName)

					-- วาง Star Badge รองลงมาจาก Tier Badge ฝั่งขวาบน จัดกึ่งกลางใต้ป้าย Tier พอดี
					local sPos = UDim2.new(
						slotRightScale,
						slotRightOffset - 6,
						slotTopScale,
						slotTopOffset + 26
					)
					createOrUpdateStarBadge(overlay, ref, eval, UDim2.fromOffset(22, 22), sPos, Vector2.new(1, 0), starBadgeName)

					-- ซ่อนป้าย Count เลขโรมันของเกมในช่องสวมใส่เพื่อไม่ให้ซ้อนทับกัน
					local gameCount = slotBtn:FindFirstChild("Count", true)
					if gameCount and gameCount:IsA("TextLabel") and gameCount.Visible then
						gameCount.Visible = false
					end
				else
					local badge = overlay:FindFirstChild(badgeName)
					if badge then
						badge.Visible = false
					end
					local starBadge = overlay:FindFirstChild(starBadgeName)
					if starBadge then
						starBadge.Visible = false
					end
					local gameCount = slotBtn and slotBtn:FindFirstChild("Count", true)
					if gameCount and gameCount:IsA("TextLabel") and not gameCount.Visible then
						gameCount.Visible = true
					end
				end
			end

			for _, child in ipairs(overlay:GetChildren()) do
				if child:IsA("GuiObject") and child.Visible and (child.Name:match("^EquipTierBadge_") or child.Name:match("^EquipStarBadge_")) then
					if not activeOverlayBadges[child.Name] then
						child.Visible = false
					end
				end
			end
		else
			local overlay = bagScreen and bagScreen:FindFirstChild("LumiEquipTierOverlay")
			if overlay then
				overlay.Visible = false
			end
		end

		-- =========================================================================
		-- Sub-routine C: Shop / Sell Items Badges (HuntShop) — In-Place Mutation
		-- =========================================================================
		local huntShop = pgui:FindFirstChild("HuntShop")
		if huntShop and huntShop.Enabled then
			local holderWin = huntShop:FindFirstChild("Holder") and huntShop.Holder:FindFirstChild("Window")
			if holderWin then
				local middleScroll = nil
				for _, c in ipairs(holderWin:GetChildren()) do
					if c:IsA("GuiObject") and c.Name:match("^Card_") and c.Name ~= "Card_หมวด" and c.Name ~= "Card_รายละเอียด" then
						middleScroll = c:FindFirstChild("Scroll", true)
						break
					end
				end

				if middleScroll then
					for _, card in ipairs(middleScroll:GetChildren()) do
						if card:IsA("GuiObject") and card.Visible then
							local ref = card.Name
							local eval = ref and ItemTier.Cache[ref]
							if eval then
								createOrUpdateBadge(card, ref, eval, UDim2.fromOffset(32, 22), UDim2.new(1, -6, 0, 6), Vector2.new(1, 0))
								createOrUpdateStarBadge(card, ref, eval, UDim2.fromOffset(20, 20), UDim2.new(1, -12, 0, 31), Vector2.new(1, 0))
							else
								hideCellBadgesInPlace(card)
							end
						end
					end
				end
			end
		end
		-- Sub-routine D: ItemPopup Badge (เฉพาะเมื่อ ItemPopup กำลังแสดงผลอยู่จริง)
		local popup = lumi and lumi:FindFirstChild("ItemPopup")
		if popup and popup.Visible then
			updatePopupBadge()
		end

		-- =========================================================================
		-- Sub-routine E: Reroll Equipment List Badges (HuntReroll) — Zero Flicker & O(1) Cache
		-- =========================================================================
		local huntReroll = pgui:FindFirstChild("HuntReroll")
		if huntReroll and huntReroll.Enabled then
			local win = huntReroll:FindFirstChild("Window", true)
			local scroll = win and win:FindFirstChild("Scroll", true)
			local probeClosure = ItemTier.RerollProbeClosure
			local selectedRef = nil
			if scroll then
				for _, rowBtn in ipairs(scroll:GetChildren()) do
					if rowBtn:IsA("GuiObject") and rowBtn.Name == "KitButton" and rowBtn.Visible then
						local ref = rowBtn:GetAttribute("BoundRef")
						if not ref and type(EXEC.getconnections) == "function" and type(EXEC.getupvalues) == "function" then
							local conns = EXEC.getconnections(rowBtn.MouseButton1Click)
							for _, c in ipairs(conns) do
								if c.Function then
									if not probeClosure then
										probeClosure = c.Function
										ItemTier.RerollProbeClosure = probeClosure
									end
									local uvs = EXEC.getupvalues(c.Function)
									if type(uvs[3]) == "table" and type(uvs[3].Ref) == "string" then
										ref = uvs[3].Ref
									elseif type(uvs[2]) == "string" and uvs[2]:match("^g%d+$") then
										ref = uvs[2]
									end
								end
								if ref then
									rowBtn:SetAttribute("BoundRef", ref)
									break
								end
							end
						end

						-- ดักฟังคลิกเปลี่ยนไอเทมเพื่ออัปเดตป้ายรายละเอียดทันที 0ms (เก็บใน weak-key _dynamicCellConns กัน connection leak)
						if not rowBtn:GetAttribute("TierRerollClicked") then
							rowBtn:SetAttribute("TierRerollClicked", true)
							bindDynamicCellClick(rowBtn, function()
								task.defer(function()
									if HUB.Alive and HUB.Config.itemTierBadges then
										ItemTier.UpdateBadges()
									end
								end)
							end)
						end

						local eval = ref and ItemTier.Registry[ref]
						local itemSlot = rowBtn:FindFirstChild("ItemSlot")
						if eval and itemSlot then
							createOrUpdateBadge(itemSlot, ref, eval, UDim2.fromOffset(24, 17), UDim2.new(1, -2, 0, 2), Vector2.new(1, 0))
							createOrUpdateStarBadge(itemSlot, ref, eval, UDim2.fromOffset(18, 18), UDim2.new(1, -5, 0, 21), Vector2.new(1, 0))
						elseif itemSlot then
							hideCellBadgesInPlace(itemSlot)
						end
					end
				end
			end

			-- =========================================================================
			-- Sub-routine F: Reroll Selected Item Detail Badge (HuntReroll) — O(1) Probe
			-- =========================================================================
			local detail = win and win:FindFirstChild("Detail", true)
			local banner = detail and detail:FindFirstChild("Frame")
			if banner and banner.Visible then
				if not probeClosure and scroll and type(EXEC.getconnections) == "function" then
					local firstBtn = scroll:FindFirstChild("KitButton")
					if firstBtn then
						local conns = EXEC.getconnections(firstBtn.MouseButton1Click)
						probeClosure = conns and conns[1] and conns[1].Function
						ItemTier.RerollProbeClosure = probeClosure
					end
				end
				if probeClosure and type(EXEC.getupvalues) == "function" then
					local uvs = EXEC.getupvalues(probeClosure)
					if type(uvs[2]) == "string" and uvs[2]:match("^g%d+$") then
						selectedRef = uvs[2]
					end
				end

				local eval = selectedRef and ItemTier.Registry[selectedRef]
				if eval then
					local color = TIER_COLORS[eval.Grade] or TIER_COLORS.F
					local strokeColor = TIER_DARK_STROKES[eval.Grade] or Color3.fromRGB(15, 15, 20)
					local newText = string.format("TIER %s · %d%%", eval.Grade, math.floor(eval.Score + 0.5))
					local badge = nil
					for _, child in ipairs(banner:GetChildren()) do
						if child.Name == "PopupTierBadge" then
							if not badge then
								badge = child
							else
								pcall(child.Destroy, child)
							end
						end
					end
					if not badge then
						badge = Instance.new("Frame")
						badge.Name = "PopupTierBadge"
						badge.AnchorPoint = Vector2.new(1, 0)
						badge.Position = UDim2.new(1, -12, 0, 16)
						badge.Size = UDim2.fromOffset(84, 24)
						badge.BorderSizePixel = 0
						badge.ZIndex = 15
						badge.BackgroundColor3 = color
						badge:SetAttribute("LumiKeepColor", true)
						badge:SetAttribute("LumiClickThrough", true)

						local corner = Instance.new("UICorner")
						corner.CornerRadius = UDim.new(0, 4)
						corner.Parent = badge

						local stroke = Instance.new("UIStroke")
						stroke.Name = "Border"
						stroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
						stroke.Color = strokeColor
						stroke.Thickness = 1.5
						stroke.Parent = badge

						local lbl = Instance.new("TextLabel")
						lbl.Name = "Text"
						lbl.Size = UDim2.fromScale(1, 1)
						lbl.BackgroundTransparency = 1
						lbl.Font = Enum.Font.GothamBlack
						lbl.TextSize = 13
						lbl.TextColor3 = Color3.fromRGB(255, 255, 255)
						lbl.Text = newText
						lbl.ZIndex = 16
						lbl:SetAttribute("LumiKeepColor", true)
						lbl:SetAttribute("LumiKeepText", true)
						lbl:SetAttribute("LumiKeepLight", true)
						lbl:SetAttribute("LumiKeepFont", true)
						lbl:SetAttribute("LumiNoTranslate", true)

						local tstroke = Instance.new("UIStroke")
						tstroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Contextual
						tstroke.Color = Color3.fromRGB(10, 10, 15)
						tstroke.Thickness = 1
						tstroke.Parent = lbl

						lbl.Parent = badge
						badge.Parent = banner
					else
						if not badge.Visible then badge.Visible = true end
						if badge.BackgroundColor3 ~= color then badge.BackgroundColor3 = color end
						local border = badge:FindFirstChild("Border")
						if border and border.Color ~= strokeColor then border.Color = strokeColor end
						local lbl = badge:FindFirstChild("Text")
						if lbl then
							if lbl.Text ~= newText then lbl.Text = newText end
							if lbl.TextColor3 ~= Color3.fromRGB(255, 255, 255) then
								lbl.TextColor3 = Color3.fromRGB(255, 255, 255)
							end
							if not lbl:GetAttribute("LumiKeepText") then
								lbl:SetAttribute("LumiKeepColor", true)
								lbl:SetAttribute("LumiKeepText", true)
								lbl:SetAttribute("LumiKeepLight", true)
								lbl:SetAttribute("LumiKeepFont", true)
								lbl:SetAttribute("LumiNoTranslate", true)
							end
						end
					end

					createOrUpdateStarBadge(banner, selectedRef, eval, UDim2.fromOffset(22, 22), UDim2.new(1, -100, 0, 17), Vector2.new(1, 0), "RerollDetailStarBadge")
				else
					local badge = banner:FindFirstChild("PopupTierBadge")
					if badge and badge.Visible then badge.Visible = false end
					local starBadge = banner:FindFirstChild("RerollDetailStarBadge")
					if starBadge and starBadge.Visible then starBadge.Visible = false end
				end
			end
		end

		-- =========================================================================
		-- Sub-routine G: Gear Refine List Badges (LumiRefine)
		-- =========================================================================
		local lumiRefine = pgui:FindFirstChild("LumiRefine")
		if lumiRefine and lumiRefine.Enabled then
			local box = lumiRefine:FindFirstChild("Box", true)
			local scroll = box and box:FindFirstChild("Scroll", true)
			if scroll then
				for _, row in ipairs(scroll:GetChildren()) do
					if row:IsA("GuiObject") and row.Visible and row.Name:match("^g%d+$") then
						local ref = row.Name
						local eval = ItemTier.Registry[ref]
						if eval then
							createOrUpdateBadge(row, ref, eval, UDim2.fromOffset(24, 17), UDim2.new(1, -2, 0, 2), Vector2.new(1, 0))
							createOrUpdateStarBadge(row, ref, eval, UDim2.fromOffset(18, 18), UDim2.new(1, -5, 0, 21), Vector2.new(1, 0))
						else
							local b = row:FindFirstChild("TierBadge")
							if b then pcall(b.Destroy, b) end
							local s = row:FindFirstChild("StarBadge")
							if s then pcall(s.Destroy, s) end
						end
					end
				end
			end
		end

		-- =========================================================================
		-- Sub-routine H: Storage Window Badges (HuntStorage) — Zero Flicker & Central Registry
		-- =========================================================================
		local huntStorage = pgui:FindFirstChild("HuntStorage")
		if huntStorage and huntStorage.Enabled then
			local win = huntStorage:FindFirstChild("Holder") and huntStorage.Holder:FindFirstChild("Window")
			if win and win.Visible then
				local function processStorageContainer(cardName)
					local card = win:FindFirstChild(cardName)
					local scroll = card and card:FindFirstChild("Scroll", true)
					if not scroll then return end

					for _, cell in ipairs(scroll:GetChildren()) do
						if cell:IsA("GuiObject") and cell.Visible and cell.Name == "ItemSlot" then
							local ref = cell:GetAttribute("BoundRef")
							if not ref and type(EXEC.getconnections) == "function" and type(EXEC.getupvalues) == "function" then
								local hit = cell:FindFirstChild("Hit")
								if hit then
									local conns = EXEC.getconnections(hit.MouseButton1Click)
									for _, c in ipairs(conns) do
										if c.Function then
											local uvs = EXEC.getupvalues(c.Function)
											for _, val in pairs(uvs) do
												if type(val) == "string" and val:match("^g%d+$") then
													ref = val
													break
												end
											end
										end
										if ref then
											cell:SetAttribute("BoundRef", ref)
											break
										end
									end
								end
							end

							local eval = ref and ItemTier.Registry[ref]
							if eval then
								createOrUpdateBadge(cell, ref, eval, UDim2.fromOffset(24, 17), UDim2.new(1, -2, 0, 2), Vector2.new(1, 0))
								createOrUpdateStarBadge(cell, ref, eval, UDim2.fromOffset(18, 18), UDim2.new(1, -5, 0, 21), Vector2.new(1, 0))
							else
								hideCellBadgesInPlace(cell)
							end
						end
					end
				end

				processStorageContainer("Card_Storage")
				processStorageContainer("Card_Bag")
			end
		end
	end

	-- True Cancelling Debounce Scheduler (Zero Task Flooding & Zero Stutter)
	local _scheduledUpdateThread = nil
	local function scheduleUpdate(delaySec)
		if not isTierActive() then return end
		if _scheduledUpdateThread then
			task.cancel(_scheduledUpdateThread)
			_scheduledUpdateThread = nil
		end
		_scheduledUpdateThread = task.delay(delaySec or 0.05, function()
			_scheduledUpdateThread = nil
			if isTierActive() then
				ItemTier.UpdateBadges()
			end
		end)
	end

	local function triggerFullUpdate()
		if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
		ItemTier.RefreshCache()
		scheduleUpdate(0.05)
	end

	-- โหลดข้อมูล Registry ทันทีก่อนเริ่มผูก UI Watchers เพื่อให้ bindCell มีข้อมูลพร้อม 100% ตั้งแต่ไมโครวินาทีแรก (ตัดปัญหาป้ายหายแล้วเด้งใหม่ตอน Execute ทับ)
	ItemTier.RefreshCache()

	-- Event Watchers: ดักฟังเฉพาะสัญญาณที่เกี่ยวกับอุปกรณ์โดยตรง (ทั้ง LocalPlayer และ LumiPrivateData)
	local function bindTierAttrSignals(inst)
		if not inst then return end
		HUB:AddConnection(inst:GetAttributeChangedSignal("GearJson"):Connect(triggerFullUpdate))
		HUB:AddConnection(inst:GetAttributeChangedSignal("StorageGearJson"):Connect(triggerFullUpdate))
	end
	bindTierAttrSignals(LocalPlayer)
	do
		local pguiTier = PlayerGui or LocalPlayer:FindFirstChildOfClass("PlayerGui")
		local lpdTier = pguiTier and pguiTier:FindFirstChild("LumiPrivateData")
		if lpdTier then
			bindTierAttrSignals(lpdTier)
		elseif pguiTier then
			HUB:AddConnection(pguiTier.ChildAdded:Connect(function(ch)
				if ch.Name == "LumiPrivateData" then
					bindTierAttrSignals(ch)
					triggerFullUpdate()
				end
			end))
		end
	end
	HUB:AddConnection(LocalPlayer:GetAttributeChangedSignal("EquipJson"):Connect(function()
		scheduleUpdate(0.02)
	end))
	HUB:AddConnection(LocalPlayer:GetAttributeChangedSignal("WeaponId"):Connect(function()
		scheduleUpdate(0.02)
	end))

	-- Watch Inventory Window, Equipped Bag Screen & Shop Sell Screen
	task.spawn(function()
		local pgui = LocalPlayer:WaitForChild("PlayerGui", 30)
		if not pgui or not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end

		-- 1. LumiInventory (กระเป๋าหลัก)
		local lumi = pgui:WaitForChild("LumiInventory", 30)
		local win = lumi and lumi:FindFirstChild("InventoryWindow", true)
		if win then
			HUB:AddConnection(win:GetPropertyChangedSignal("Visible"):Connect(function()
				if isTierActive() and win.Visible then
					scheduleUpdate(0.02)
				end
			end))

			-- Hook all 8 Tab buttons (All, Item, Armor, Weapon, Garment, Shoes, Ring, Card)
			for _, tabName in ipairs({ "all", "item", "armor", "weapon", "garment", "shoes", "ring", "card" }) do
				local tabBtn = win:FindFirstChild(tabName, true)
				if tabBtn and tabBtn:IsA("TextButton") then
					HUB:AddConnection(tabBtn.MouseButton1Click:Connect(function()
						scheduleUpdate(0.02)
					end))
				end
			end

			-- Hook SearchBox to update on typing or clearing filter
			local searchBox = win:FindFirstChild("SearchBox", true)
			if searchBox and searchBox:IsA("TextBox") then
				HUB:AddConnection(searchBox:GetPropertyChangedSignal("Text"):Connect(function()
					scheduleUpdate(0.02)
				end))
			end

			-- Reactive Zero-Latency Cell Binder for ScrollingFrame
			local sf = win:FindFirstChild("ScrollingFrame", true)
			local function bindCell(child)
				if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
				if not child or not child:IsA("GuiObject") then return end
				if HUB.Config.itemTierBadges then
					local inv = getInvTable()
					local ref = inv and inv.cellOf and inv.cellOf[child]
					if ref then
						applyCellBadge(child, ref)
					else
						task.defer(function()
							if not isTierActive() or not child.Parent then return end
							local invNow = getInvTable()
							local r = invNow and invNow.cellOf and invNow.cellOf[child]
							if r then applyCellBadge(child, r) end
						end)
					end
				end

				-- คลิกที่ Cell: จำ SelectedRef และอัปเดต ItemPopup Badge ทันที 0ms (เก็บใน weak-key _dynamicCellConns กัน connection leak)
				if child:IsA("TextButton") and not child:GetAttribute("TierClickHooked") then
					child:SetAttribute("TierClickHooked", true)
					bindDynamicCellClick(child, function()
						if not isTierActive() then return end
						local invNow = getInvTable()
						local r = invNow and invNow.cellOf and invNow.cellOf[child]
						if r then
							ItemTier.SelectedRef = r
							task.defer(function()
								updatePopupBadge(r)
							end)
						end
					end)
				end
			end

			if sf and not sf:GetAttribute("TierReactiveHooked") then
				sf:SetAttribute("TierReactiveHooked", true)
				HUB:AddConnection(sf.ChildAdded:Connect(bindCell))
				for _, child in ipairs(sf:GetChildren()) do
					bindCell(child)
				end
			end
		end

		-- Hook ItemPopup (หน้าต่างดูรายละเอียดไอเทม)
		local popup = lumi and lumi:FindFirstChild("ItemPopup")
		if popup and not popup:GetAttribute("TierPopupHooked") then
			popup:SetAttribute("TierPopupHooked", true)
			HUB:AddConnection(popup:GetPropertyChangedSignal("Visible"):Connect(function()
				if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
				if popup.Visible then
					task.defer(updatePopupBadge)
				else
					local head = popup:FindFirstChild("Head")
					if head then
						for _, b in ipairs(head:GetChildren()) do
							if (b.Name == "PopupTierBadge" or b.Name == "PopupStarBadge") and b.Visible then
								b.Visible = false
							end
						end
					end
				end
			end))

			local head = popup:FindFirstChild("Head")
			local title = head and head:FindFirstChild("Title")
			if title and title:IsA("TextLabel") and not title:GetAttribute("TierTitleHooked") then
				title:SetAttribute("TierTitleHooked", true)
				HUB:AddConnection(title:GetPropertyChangedSignal("Text"):Connect(function()
					if isTierActive() and popup.Visible then
						task.defer(updatePopupBadge)
					end
				end))
			end
		end

		-- 2. LumiBagScreen (หน้าสวมใส่และโมเดลตัวละคร)
		local bagScreen = pgui:WaitForChild("LumiBagScreen", 30)
		if bagScreen then
			HUB:AddConnection(bagScreen:GetPropertyChangedSignal("Enabled"):Connect(function()
				if isTierActive() and bagScreen.Enabled then
					local overlay = bagScreen:FindFirstChild("LumiEquipTierOverlay")
					if overlay then overlay.Visible = true end
					scheduleUpdate(0.02)
				end
			end))

			for _, slotDef in ipairs(EQUIP_SLOT_DEFS) do
				local slotBtn = bagScreen:FindFirstChild(slotDef.slotName)
				if slotBtn and slotBtn:IsA("TextButton") and not slotBtn:GetAttribute("TierClickHooked") then
					slotBtn:SetAttribute("TierClickHooked", true)
					HUB:AddConnection(slotBtn.MouseButton1Click:Connect(function()
						if not isTierActive() then return end
						local equipJsonStr = LocalPlayer:GetAttribute("EquipJson") or "{}"
						local okEquip, equipJson = pcall(HttpService.JSONDecode, HttpService, equipJsonStr)
						if okEquip and type(equipJson) == "table" then
							local r = resolveEquippedSlotRef(slotDef, equipJson, LocalPlayer:GetAttribute("WeaponId"))
							if r then
								ItemTier.SelectedRef = r
								task.defer(function()
									updatePopupBadge(r)
								end)
							end
						end
					end))
				end
			end
		end

		-- 3. HuntShop (หน้าร้านค้า / ขายไอเทม)
		local huntShop = pgui:WaitForChild("HuntShop", 30)
		if huntShop then
			HUB:AddConnection(huntShop:GetPropertyChangedSignal("Enabled"):Connect(function()
				if isTierActive() and huntShop.Enabled then
					scheduleUpdate(0.02)
				end
			end))
		end

		-- 4. HuntReroll (ร้านสุ่ม Stats / Reroll Options)
		local huntReroll = pgui:WaitForChild("HuntReroll", 30)
		if huntReroll then
			HUB:AddConnection(huntReroll:GetPropertyChangedSignal("Enabled"):Connect(function()
				if isTierActive() and huntReroll.Enabled then
					scheduleUpdate(0.05)
				end
			end))

			local win = huntReroll:FindFirstChild("Window", true)
			local scroll = win and win:FindFirstChild("Scroll", true)
			if scroll and not scroll:GetAttribute("TierRerollHooked") then
				scroll:SetAttribute("TierRerollHooked", true)
				HUB:AddConnection(scroll.ChildAdded:Connect(function(child)
					if isTierActive() and huntReroll.Enabled then
						scheduleUpdate(0.12)
					end
				end))
			end

			local detail = win and win:FindFirstChild("Detail", true)
			if detail and not detail:GetAttribute("TierDetailHooked") then
				detail:SetAttribute("TierDetailHooked", true)
				HUB:AddConnection(detail.ChildAdded:Connect(function(child)
					if isTierActive() and huntReroll.Enabled then
						scheduleUpdate(0.12)
					end
				end))
			end
		end

		-- 5. LumiRefine (ร้านตีบวกอุปกรณ์)
		local lumiRefine = pgui:WaitForChild("LumiRefine", 30)
		if lumiRefine then
			HUB:AddConnection(lumiRefine:GetPropertyChangedSignal("Enabled"):Connect(function()
				if isTierActive() and lumiRefine.Enabled then
					scheduleUpdate(0.02)
				end
			end))
		end

		-- 6. HuntStorage (คลังเก็บของ)
		local huntStorage = pgui:WaitForChild("HuntStorage", 30)
		if huntStorage then
			HUB:AddConnection(huntStorage:GetPropertyChangedSignal("Enabled"):Connect(function()
				if isTierActive() and huntStorage.Enabled then
					scheduleUpdate(0.05)
				end
			end))

			local win = huntStorage:FindFirstChild("Holder") and huntStorage.Holder:FindFirstChild("Window")
			local function hookStorageScroll(cardName)
				local card = win and win:FindFirstChild(cardName)
				local scroll = card and card:FindFirstChild("Scroll", true)
				if scroll and not scroll:GetAttribute("TierStorageHooked") then
					scroll:SetAttribute("TierStorageHooked", true)
					HUB:AddConnection(scroll.ChildAdded:Connect(function()
						if isTierActive() and huntStorage.Enabled then
							scheduleUpdate(0.05)
						end
					end))
				end
			end

			hookStorageScroll("Card_Storage")
			hookStorageScroll("Card_Bag")
		end

		-- Sync สถานะป้ายทันทีหลังผูก Watchers เสร็จสิ้น (In-Place 100% ไม่กระพริบ)
		if HUB.Config.itemTierBadges then
			ItemTier.UpdateBadges()
		else
			ItemTier.ClearBadges()
		end
	end)

	-- Background Heartbeat (ทุก 1.5 วินาทีขณะหน้าต่างเปิดอยู่ เพื่อ sync ข้อมูลแบบ Zero-Flicker — แคช GUI refs ลด FindFirstChild(..., true))
	task.spawn(function()
		local cachedInvWin, cachedBagScreen, cachedHuntShop, cachedHuntReroll, cachedLumiRefine, cachedHuntStorage
		while HUB.Alive and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN do
			task.wait(1.5)
			if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then break end
			if HUB.Config.itemTierBadges and not _scheduledUpdateThread then
				local pgui = LocalPlayer:FindFirstChild("PlayerGui")
				if pgui then
					if not cachedInvWin or not cachedInvWin.Parent then
						local lumi = pgui:FindFirstChild("LumiInventory")
						cachedInvWin = lumi and lumi:FindFirstChild("InventoryWindow", true)
					end
					if not cachedBagScreen or not cachedBagScreen.Parent then
						cachedBagScreen = pgui:FindFirstChild("LumiBagScreen")
					end
					if not cachedHuntShop or not cachedHuntShop.Parent then
						cachedHuntShop = pgui:FindFirstChild("HuntShop")
					end
					if not cachedHuntReroll or not cachedHuntReroll.Parent then
						cachedHuntReroll = pgui:FindFirstChild("HuntReroll")
					end
					if not cachedLumiRefine or not cachedLumiRefine.Parent then
						cachedLumiRefine = pgui:FindFirstChild("LumiRefine")
					end
					if not cachedHuntStorage or not cachedHuntStorage.Parent then
						cachedHuntStorage = pgui:FindFirstChild("HuntStorage")
					end

					local isAnyOpen = (cachedInvWin and cachedInvWin.Visible)
						or (cachedBagScreen and cachedBagScreen.Enabled)
						or (cachedHuntShop and cachedHuntShop.Enabled)
						or (cachedHuntReroll and cachedHuntReroll.Enabled)
						or (cachedLumiRefine and cachedLumiRefine.Enabled)
						or (cachedHuntStorage and cachedHuntStorage.Enabled)
					if isAnyOpen then
						ItemTier.UpdateBadges()
					end
				end
			end
		end
	end)
end

-- ===== 6.8 ระบบคำนวณและดึงข้อมูลความจุกระเป๋า (Ground-Truth Bag Capacity Engine v9.12) =====
local function getBagStats()
	local used = tonumber(LocalPlayer:GetAttribute("BagSlotsUsed")) or 0
	local max = tonumber(LocalPlayer:GetAttribute("BagSlotsMax")) or 240
	local pct = max > 0 and math.clamp(math.floor((used / max) * 100 + 0.5), 0, 100) or 0
	local free = math.max(0, max - used)
	return {
		used = used,
		max = max,
		pct = pct,
		free = free,
		isFull = (max > 0 and used >= max),
	}
end
HUB.GetBagStats = getBagStats

local function formatComma(n)
	local s = tostring(math.floor(tonumber(n) or 0))
	local k
	while true do
		s, k = string.gsub(s, "^(-?%d+)(%d%d%d)", "%1,%2")
		if k == 0 then break end
	end
	return s
end
HUB.FormatComma = formatComma

local getJunkStats, getSellableGearStats, hasSellableItems
do
	local _cachedItemData = nil
	local _cachedJunkKeep = nil
	local function getItemData()
		if _cachedItemData then return _cachedItemData end
		local sf = ReplicatedStorage:FindFirstChild("Shared")
		local mod = sf and sf:FindFirstChild("ItemData")
		if mod then
			local ok, res = pcall(require, mod)
			if ok and type(res) == "table" then
				_cachedItemData = res
			end
		end
		local gcMod = sf and sf:FindFirstChild("GameConfig")
		if gcMod then
			local ok, gc = pcall(require, gcMod)
			if ok and type(gc) == "table" and type(gc.JunkKeep) == "table" then
				_cachedJunkKeep = gc.JunkKeep
			end
		end
		return _cachedItemData
	end

	getJunkStats = function()
		local rawItems = getPrivateAttr("ItemsJson") or "{}"
		local rawLocks = getPrivateAttr("LocksJson") or "{}"
		local ok1, itemsJson = pcall(HttpService.JSONDecode, HttpService, rawItems)
		local ok2, locksJson = pcall(HttpService.JSONDecode, HttpService, rawLocks)
		if not ok1 or type(itemsJson) ~= "table" then return { count = 0, silver = 0, types = 0 } end
		if not ok2 or type(locksJson) ~= "table" then locksJson = {} end

		local itemData = getItemData()
		if not itemData then return { count = 0, silver = 0, types = 0 } end
		local junkKeep = _cachedJunkKeep or {}

		local totalCount = 0
		local totalSilver = 0
		local typesCount = 0
		for id, count in pairs(itemsJson) do
			local def = itemData[id]
			if def and def.Kind == "etc" and (def.Sell or 0) > 0 and not locksJson[id] and not junkKeep[id] then
				totalCount = totalCount + count
				totalSilver = totalSilver + (count * (def.Sell or 0))
				typesCount = typesCount + 1
			end
		end
		return { count = totalCount, silver = totalSilver, types = typesCount }
	end

	getSellableGearStats = function()
		local rawGear = getPrivateAttr("GearJson") or "{}"
		local rawLocks = getPrivateAttr("LocksJson") or "{}"
		local rawEquip = getPrivateAttr("EquipJson") or "{}"
		local ok1, gearJson = pcall(HttpService.JSONDecode, HttpService, rawGear)
		local ok2, locksJson = pcall(HttpService.JSONDecode, HttpService, rawLocks)
		local ok3, equipJson = pcall(HttpService.JSONDecode, HttpService, rawEquip)
		if not ok1 or type(gearJson) ~= "table" then return 0 end
		if not ok2 or type(locksJson) ~= "table" then locksJson = {} end
		local equippedSet = {}
		local wepId = LocalPlayer:GetAttribute("WeaponId")
		if type(wepId) == "string" and wepId ~= "" then equippedSet[wepId] = true end
		if ok3 and type(equipJson) == "table" then
			for _, eqId in pairs(equipJson) do
				if type(eqId) == "string" and eqId ~= "" then equippedSet[eqId] = true end
			end
		end
		local count = 0
		local wantTiers = HUB.Config.autoLockTiers or {}
		local wantStars = HUB.Config.autoLockStars or {}
		local equipRules = HUB.Config.autoLockEquipRules or {}
		local GearData = HUB.GearData
		local GearUtil = HUB.GearUtil
		local specKeys = (GearData and GearData.SpecialKeys) or {}
		for gId, gData in pairs(gearJson) do
			if not locksJson[gId] and not equippedSet[gId] then
				local isProtected = false
				if HUB.Config.autoLock and HUB.ShouldItemBeLocked and HUB.ShouldItemBeLocked(gId, gData, wantTiers, wantStars, equipRules, specKeys, GearData, GearUtil) then
					isProtected = true
				end
				if not isProtected then
					count = count + 1
				end
			end
		end
		return count
	end

	hasSellableItems = function()
		local hasJunk = false
		local junk = nil
		if HUB.Config.autoSellJunk ~= false then
			junk = getJunkStats()
			if junk.count > 0 then
				hasJunk = true
			end
		end
		local hasGear = false
		local gearCount = 0
		if HUB.Config.autoSellGear ~= false then
			gearCount = getSellableGearStats()
			if gearCount > 0 then
				hasGear = true
			end
		end
		return (hasJunk or hasGear), hasJunk, hasGear, junk, gearCount
	end
end
HUB.GetJunkStats = getJunkStats
HUB.GetSellableGearStats = getSellableGearStats
HUB.HasSellableItems = hasSellableItems

-- ===== 7. สร้าง GUI: ScreenGui & Main Window & Tab System =====
do
	local targetParent = (gethui and gethui()) or CoreGui or PlayerGui
	local screenGui = Instance.new("ScreenGui")
	screenGui.Name = GUI_NAME
	screenGui.ResetOnSpawn = false
	screenGui.IgnoreGuiInset = true
	screenGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	screenGui.DisplayOrder = 999
	screenGui.Parent = targetParent
	HUB.UI.ScreenGui = screenGui

	-- ---------- 7.1 Advance Floating Draggable Icon ----------
	local pCfg = HUB.Config.iconPos or { ScaleX = 0, OffsetX = 346, ScaleY = 0, OffsetY = 10 }
	local floatHolder = Instance.new("Frame")
	floatHolder.Name = "FloatingIcon"
	floatHolder.Size = UDim2.new(0, 38, 0, 38)
	floatHolder.Position = UDim2.new(pCfg.ScaleX or 0, pCfg.OffsetX or 346, pCfg.ScaleY or 0, pCfg.OffsetY or 10)
	floatHolder.BackgroundTransparency = 1
	floatHolder.Visible = false
	floatHolder.Parent = screenGui
	HUB.UI.FloatingIcon = floatHolder

	local floatScale = Instance.new("UIScale")
	floatScale.Name = "BounceScale"
	floatScale.Scale = 1.0
	floatScale.Parent = floatHolder

	local floatShadow = Instance.new("Frame")
	floatShadow.Name = "Shadow"
	floatShadow.Size = UDim2.new(1, 0, 1, 0)
	floatShadow.Position = UDim2.new(0, 0, 0, 2)
	floatShadow.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
	floatShadow.BackgroundTransparency = 0.65
	floatShadow.BorderSizePixel = 0
	floatShadow.Parent = floatHolder
	local fsCorner = Instance.new("UICorner")
	fsCorner.CornerRadius = UDim.new(0, 8)
	fsCorner.Parent = floatShadow

	local floatCore = Instance.new("Frame")
	floatCore.Name = "Core"
	floatCore.Size = UDim2.new(1, 0, 1, 0)
	floatCore.Position = UDim2.new(0, 0, 0, 0)
	floatCore.BackgroundColor3 = THEME.HeaderBlue
	floatCore.BorderSizePixel = 0
	floatCore.ClipsDescendants = true
	floatCore.Parent = floatHolder
	local fcCorner = Instance.new("UICorner")
	fcCorner.CornerRadius = UDim.new(0, 8)
	fcCorner.Parent = floatCore

	local floatGradient = Instance.new("UIGradient")
	floatGradient.Color = ColorSequence.new({
		ColorSequenceKeypoint.new(0.0, Color3.fromRGB(35, 134, 255)),
		ColorSequenceKeypoint.new(0.5, Color3.fromRGB(26, 112, 240)),
		ColorSequenceKeypoint.new(1.0, Color3.fromRGB(16, 75, 195)),
	})
	floatGradient.Rotation = 45
	floatGradient.Parent = floatCore

	local floatStroke = Instance.new("UIStroke")
	floatStroke.Name = "BorderStroke"
	floatStroke.Color = Color3.fromRGB(240, 190, 60)
	floatStroke.Thickness = 1.8
	floatStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	floatStroke.Parent = floatCore

	local floatStuds = Instance.new("ImageLabel")
	floatStuds.Name = "Studs"
	floatStuds.Size = UDim2.new(1, 0, 1, 0)
	floatStuds.BackgroundTransparency = 1
	floatStuds.Image = THEME.StudsTexture
	floatStuds.ImageTransparency = 0.85
	floatStuds.Parent = floatCore

	local floatShine = Instance.new("ImageLabel")
	floatShine.Name = "Shine"
	floatShine.Size = UDim2.new(1.2, 0, 1.2, 0)
	floatShine.Position = UDim2.new(-0.1, 0, -0.1, 0)
	floatShine.BackgroundTransparency = 1
	floatShine.Image = THEME.ShineTexture
	floatShine.ImageTransparency = 0.65
	floatShine.Parent = floatCore

	local floatIconImg = Instance.new("ImageLabel")
	floatIconImg.Name = "GearIcon"
	floatIconImg.AnchorPoint = Vector2.new(0.5, 0.5)
	floatIconImg.Size = UDim2.new(0, 28, 0, 28)
	floatIconImg.Position = UDim2.new(0.5, 0, 0.5, 0)
	floatIconImg.BackgroundTransparency = 1
	floatIconImg.Image = THEME.AtlasIcon
	floatIconImg.ImageRectOffset = THEME.SettingIconRect
	floatIconImg.ImageRectSize = THEME.IconSize
	floatIconImg.Parent = floatCore

	local floatBadge = Instance.new("Frame")
	floatBadge.Name = "StatusBadge"
	floatBadge.AnchorPoint = Vector2.new(1, 0)
	floatBadge.Size = UDim2.new(0, 8, 0, 8)
	floatBadge.Position = UDim2.new(1, -2, 0, 2)
	floatBadge.BackgroundColor3 = Color3.fromRGB(46, 215, 80)
	floatBadge.BorderSizePixel = 0
	floatBadge.ZIndex = 5
	floatBadge.Parent = floatHolder
	local fbCorner = Instance.new("UICorner")
	fbCorner.CornerRadius = UDim.new(1, 0)
	fbCorner.Parent = floatBadge
	local fbStroke = Instance.new("UIStroke")
	fbStroke.Color = THEME.DarkNavy
	fbStroke.Thickness = 1.0
	fbStroke.Parent = floatBadge

	local floatTooltip = Instance.new("Frame")
	floatTooltip.Name = "Tooltip"
	floatTooltip.Size = UDim2.new(0, 140, 0, 24)
	floatTooltip.Position = UDim2.new(0.5, -70, 1, 6)
	floatTooltip.BackgroundColor3 = THEME.DarkNavy
	floatTooltip.BorderSizePixel = 0
	floatTooltip.BackgroundTransparency = 0.15
	floatTooltip.Visible = false
	floatTooltip.ZIndex = 10
	floatTooltip.Parent = floatHolder
	local ftCorner = Instance.new("UICorner")
	ftCorner.CornerRadius = UDim.new(0, 5)
	ftCorner.Parent = floatTooltip
	local ftStroke = Instance.new("UIStroke")
	ftStroke.Color = Color3.fromRGB(240, 190, 60)
	ftStroke.Thickness = 1.2
	ftStroke.Parent = floatTooltip
	local ftText = Instance.new("TextLabel")
	ftText.Size = UDim2.new(1, 0, 1, 0)
	ftText.BackgroundTransparency = 1
	ftText.Text = "คลิกเพื่อเปิด · ลากเพื่อย้าย"
	ftText.TextColor3 = Color3.fromRGB(255, 255, 255)
	ftText.TextSize = 11
	applyFont(ftText, true)
	ftText.Parent = floatTooltip

	local floatHit = Instance.new("TextButton")
	floatHit.Name = "Hitbox"
	floatHit.Size = UDim2.new(1, 0, 1, 0)
	floatHit.BackgroundTransparency = 1
	floatHit.Text = ""
	floatHit.Parent = floatHolder

	task.spawn(function()
		local blinkInfo = TweenInfo.new(0.9, Enum.EasingStyle.Sine, Enum.EasingDirection.InOut, -1, true)
		local blinkTween = TweenService:Create(floatBadge, blinkInfo, {
			BackgroundTransparency = 0.75,
			BackgroundColor3 = Color3.fromRGB(70, 255, 120),
		})
		blinkTween:Play()
	end)

	local tweenHoverIn = TweenService:Create(floatScale, TweenInfo.new(0.2, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1.08 })
	local tweenHoverOut = TweenService:Create(floatScale, TweenInfo.new(0.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = 1.0 })
	local tweenRotateIn = TweenService:Create(floatIconImg, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Rotation = 45 })
	local tweenRotateOut = TweenService:Create(floatIconImg, TweenInfo.new(0.25, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Rotation = 0 })

	HUB:AddConnection(floatHit.MouseEnter:Connect(function()
		tweenHoverIn:Play()
		tweenRotateIn:Play()
		floatStroke.Color = Color3.fromRGB(255, 225, 120)
		floatTooltip.Visible = true
	end))

	HUB:AddConnection(floatHit.MouseLeave:Connect(function()
		tweenHoverOut:Play()
		tweenRotateOut:Play()
		floatStroke.Color = Color3.fromRGB(240, 190, 60)
		floatTooltip.Visible = false
	end))

	HUB:AddConnection(floatHit.MouseButton1Down:Connect(function()
		local squish = TweenService:Create(floatScale, TweenInfo.new(0.1, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Scale = 0.94 })
		squish:Play()
	end))

	HUB:AddConnection(floatHit.MouseButton1Up:Connect(function()
		local spring = TweenService:Create(floatScale, TweenInfo.new(0.25, Enum.EasingStyle.Back, Enum.EasingDirection.Out), { Scale = 1.08 })
		spring:Play()
	end))

	-- ---------- 7.2 Main Window (780 x 470 · Scaled 1.2x => 936 x 564) ----------
	local mainWindow = Instance.new("Frame")
	mainWindow.Name = "MainWindow"
	mainWindow.Size = UDim2.new(0, 780, 0, 470)
	mainWindow.Position = UDim2.new(0.5, -468, 0.5, -282)
	mainWindow.BackgroundTransparency = 1
	mainWindow.Visible = true
	mainWindow.Parent = screenGui
	HUB.UI.MainWindow = mainWindow

	local mainScale = Instance.new("UIScale")
	mainScale.Name = "HubScale"
	mainScale.Scale = 1.2
	mainScale.Parent = mainWindow

	local brickSkin = Instance.new("Frame")
	brickSkin.Name = "BrickSkin"
	brickSkin.Size = UDim2.new(1, 0, 1, 0)
	brickSkin.Position = UDim2.new(0, 0, 0, 0)
	brickSkin.BackgroundTransparency = 1
	brickSkin.Parent = mainWindow

	local skinShadow = Instance.new("Frame")
	skinShadow.Name = "DropShadow"
	skinShadow.Size = UDim2.new(1, 0, 1, 0)
	skinShadow.Position = UDim2.new(0, 0, 0, 4)
	skinShadow.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
	skinShadow.BackgroundTransparency = 0.72
	skinShadow.BorderSizePixel = 0
	skinShadow.Parent = brickSkin
	local skinShadowCorner = Instance.new("UICorner")
	skinShadowCorner.CornerRadius = UDim.new(0, 12)
	skinShadowCorner.Parent = skinShadow

	local skinInnerLine = Instance.new("Frame")
	skinInnerLine.Name = "InnerLine"
	skinInnerLine.Size = UDim2.new(1, 0, 1, 0)
	skinInnerLine.Position = UDim2.new(0, 0, 0, 0)
	skinInnerLine.BackgroundColor3 = THEME.DarkNavy
	skinInnerLine.BorderSizePixel = 0
	skinInnerLine.Parent = brickSkin
	local skinInnerCorner = Instance.new("UICorner")
	skinInnerCorner.CornerRadius = UDim.new(0, 12)
	skinInnerCorner.Parent = skinInnerLine

	-- Header Bar (Vivid Royal Blue พร้อม Texture Shine และ Studs)
	local headerBar = Instance.new("Frame")
	headerBar.Name = "HeaderBar"
	headerBar.Size = UDim2.new(1, 0, 0, 48)
	headerBar.Position = UDim2.new(0, 0, 0, 0)
	headerBar.BackgroundColor3 = THEME.HeaderBlue
	headerBar.BorderSizePixel = 0
	headerBar.ClipsDescendants = true
	headerBar.Parent = mainWindow

	local headerCorner = Instance.new("UICorner")
	headerCorner.CornerRadius = UDim.new(0, 10)
	headerCorner.Parent = headerBar

	local headerStuds = Instance.new("ImageLabel")
	headerStuds.Name = "Studs"
	headerStuds.Size = UDim2.new(1, 0, 1, 0)
	headerStuds.BackgroundTransparency = 1
	headerStuds.Image = THEME.StudsTexture
	headerStuds.ImageTransparency = 0.88
	headerStuds.Parent = headerBar

	local headerShine = Instance.new("ImageLabel")
	headerShine.Name = "Shine"
	headerShine.Size = UDim2.new(0.56, 0, 1, 0)
	headerShine.Position = UDim2.new(0.36, 0, 0, 0)
	headerShine.BackgroundTransparency = 1
	headerShine.Image = THEME.ShineTexture
	headerShine.ImageTransparency = 0.6
	headerShine.Parent = headerBar

	local headerRule = Instance.new("Frame")
	headerRule.Name = "Rule"
	headerRule.Size = UDim2.new(1, 0, 0, 2)
	headerRule.Position = UDim2.new(0, 0, 1, -2)
	headerRule.BackgroundColor3 = THEME.DarkNavy
	headerRule.BorderSizePixel = 0
	headerRule.Parent = headerBar

	local dragHandle = Instance.new("TextButton")
	dragHandle.Name = "DragHandle"
	dragHandle.Size = UDim2.new(1, -95, 1, 0)
	dragHandle.BackgroundTransparency = 1
	dragHandle.Text = ""
	dragHandle.Parent = headerBar

	local titleIcon = Instance.new("ImageLabel")
	titleIcon.Name = "TitleIcon"
	titleIcon.Size = UDim2.new(0, 26, 0, 26)
	titleIcon.Position = UDim2.new(0, 14, 0.5, -13)
	titleIcon.BackgroundTransparency = 1
	titleIcon.Image = THEME.AtlasIcon
	titleIcon.ImageRectOffset = THEME.SettingIconRect
	titleIcon.ImageRectSize = THEME.IconSize
	titleIcon.Parent = headerBar

	local titleLabel = Instance.new("TextLabel")
	titleLabel.Name = "TitleLabel"
	titleLabel.Size = UDim2.new(0, 250, 1, 0)
	titleLabel.Position = UDim2.new(0, 46, 0, 0)
	titleLabel.BackgroundTransparency = 1
	titleLabel.Text = "Character · Stats & Hub"
	titleLabel.TextColor3 = Color3.fromRGB(255, 255, 255)
	titleLabel.TextSize = 20
	titleLabel.TextXAlignment = Enum.TextXAlignment.Left
	applyFont(titleLabel, true)
	titleLabel.Parent = headerBar

	local verBadge = Instance.new("TextLabel")
	verBadge.Name = "VersionBadge"
	verBadge.Size = UDim2.new(0, 44, 0, 22)
	verBadge.Position = UDim2.new(0, 305, 0.5, -11)
	verBadge.BackgroundColor3 = THEME.DarkNavy
	verBadge.Text = "v" .. VERSION
	verBadge.TextColor3 = Color3.fromRGB(255, 215, 0)
	verBadge.TextSize = 12
	applyFont(verBadge, true)
	verBadge.Parent = headerBar
	local verCorner = Instance.new("UICorner")
	verCorner.CornerRadius = UDim.new(0, 4)
	verCorner.Parent = verBadge

	local minBtn = Instance.new("TextButton")
	minBtn.Name = "MinBtn"
	minBtn.Size = UDim2.new(0, 34, 0, 30)
	minBtn.Position = UDim2.new(1, -80, 0, 9)
	minBtn.BackgroundColor3 = THEME.BtnMin
	minBtn.Text = "−"
	minBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
	minBtn.TextSize = 20
	applyFont(minBtn, true)
	minBtn.Parent = headerBar
	local minCorner = Instance.new("UICorner")
	minCorner.CornerRadius = UDim.new(0, 5)
	minCorner.Parent = minBtn

	local closeBtn = Instance.new("TextButton")
	closeBtn.Name = "CloseBtn"
	closeBtn.Size = UDim2.new(0, 34, 0, 30)
	closeBtn.Position = UDim2.new(1, -40, 0, 9)
	closeBtn.BackgroundColor3 = THEME.BtnClose
	closeBtn.Text = ""
	closeBtn.Parent = headerBar
	local closeCorner = Instance.new("UICorner")
	closeCorner.CornerRadius = UDim.new(0, 5)
	closeCorner.Parent = closeBtn

	local closeIcon = Instance.new("ImageLabel")
	closeIcon.Name = "KitClose"
	closeIcon.Size = UDim2.new(0, 18, 0, 18)
	closeIcon.Position = UDim2.new(0.5, -9, 0.5, -9)
	closeIcon.BackgroundTransparency = 1
	closeIcon.Image = THEME.CloseIcon
	closeIcon.Parent = closeBtn

	-- ---------- 7.3 โครงสร้างเนื้อหา 2 Panel ----------
	local contentArea = Instance.new("Frame")
	contentArea.Name = "ContentArea"
	contentArea.Size = UDim2.new(1, -20, 1, -60)
	contentArea.Position = UDim2.new(0, 10, 0, 52)
	contentArea.BackgroundTransparency = 1
	contentArea.Parent = mainWindow

	local function createSectionPanel(parent, posX, width, headerTitle)
		local outerPanel = Instance.new("Frame")
		outerPanel.Name = "Panel_" .. headerTitle:gsub("%s+", "")
		outerPanel.Size = UDim2.new(0, width, 1, 0)
		outerPanel.Position = UDim2.new(0, posX, 0, 0)
		outerPanel.BackgroundColor3 = THEME.PanelBorder
		outerPanel.BorderSizePixel = 0
		outerPanel.Parent = parent

		local oCorner = Instance.new("UICorner")
		oCorner.CornerRadius = UDim.new(0, 4)
		oCorner.Parent = outerPanel

		local innerBody = Instance.new("Frame")
		innerBody.Name = "Body"
		innerBody.Size = UDim2.new(1, -2, 1, -2)
		innerBody.Position = UDim2.new(0, 1, 0, 1)
		innerBody.BackgroundColor3 = THEME.PanelBody
		innerBody.BorderSizePixel = 0
		innerBody.ClipsDescendants = true
		innerBody.Parent = outerPanel

		local iCorner = Instance.new("UICorner")
		iCorner.CornerRadius = UDim.new(0, 4)
		iCorner.Parent = innerBody

		local pHeader = Instance.new("Frame")
		pHeader.Name = "Header"
		pHeader.Size = UDim2.new(1, 0, 0, 30)
		pHeader.Position = UDim2.new(0, 0, 0, 0)
		pHeader.BackgroundColor3 = THEME.SubHeaderNavy
		pHeader.BorderSizePixel = 0
		pHeader.Parent = innerBody

		local pHeaderText = Instance.new("TextLabel")
		pHeaderText.Name = "Title"
		pHeaderText.Size = UDim2.new(1, -16, 1, 0)
		pHeaderText.Position = UDim2.new(0, 10, 0, 0)
		pHeaderText.BackgroundTransparency = 1
		pHeaderText.Text = headerTitle
		pHeaderText.TextColor3 = Color3.fromRGB(255, 255, 255)
		pHeaderText.TextSize = 14
		pHeaderText.TextXAlignment = Enum.TextXAlignment.Left
		applyFont(pHeaderText, true)
		pHeaderText.Parent = pHeader

		return innerBody
	end

	-- แผงด้านซ้าย: Character Profile & Status Summary
	local leftBody = createSectionPanel(contentArea, 0, 275, "Character Profile")

	local avatarFrame = Instance.new("ImageLabel")
	avatarFrame.Name = "AvatarHeadshot"
	avatarFrame.Size = UDim2.new(0, 80, 0, 80)
	avatarFrame.Position = UDim2.new(0, 12, 0, 38)
	avatarFrame.BackgroundColor3 = Color3.fromRGB(222, 233, 248)
	avatarFrame.Image = "rbxthumb://type=AvatarHeadShot&id=" .. LocalPlayer.UserId .. "&w=150&h=150"
	avatarFrame.Parent = leftBody
	local avCorner = Instance.new("UICorner")
	avCorner.CornerRadius = UDim.new(0, 6)
	avCorner.Parent = avatarFrame
	local avStroke = Instance.new("UIStroke")
	avStroke.Color = Color3.fromRGB(150, 180, 220)
	avStroke.Thickness = 2
	avStroke.Parent = avatarFrame

	local nameLabel = Instance.new("TextLabel")
	nameLabel.Name = "DisplayName"
	nameLabel.Size = UDim2.new(0, 160, 0, 22)
	nameLabel.Position = UDim2.new(0, 100, 0, 38)
	nameLabel.BackgroundTransparency = 1
	nameLabel.Text = LocalPlayer.DisplayName
	nameLabel.TextColor3 = THEME.TextDark
	nameLabel.TextSize = 16
	nameLabel.TextXAlignment = Enum.TextXAlignment.Left
	applyFont(nameLabel, true)
	nameLabel.Parent = leftBody

	local userLabel = Instance.new("TextLabel")
	userLabel.Name = "UserName"
	userLabel.Size = UDim2.new(0, 160, 0, 18)
	userLabel.Position = UDim2.new(0, 100, 0, 58)
	userLabel.BackgroundTransparency = 1
	userLabel.Text = "@" .. LocalPlayer.Name
	userLabel.TextColor3 = THEME.TextAmber
	userLabel.TextSize = 12
	userLabel.TextXAlignment = Enum.TextXAlignment.Left
	applyFont(userLabel, false)
	userLabel.Parent = leftBody

	local powerBox = Instance.new("Frame")
	powerBox.Name = "HubBadge"
	powerBox.Size = UDim2.new(0, 160, 0, 38)
	powerBox.Position = UDim2.new(0, 100, 0, 80)
	powerBox.BackgroundColor3 = THEME.SubHeaderNavy
	powerBox.BorderSizePixel = 0
	powerBox.Parent = leftBody
	local pbCorner = Instance.new("UICorner")
	pbCorner.CornerRadius = UDim.new(0, 4)
	pbCorner.Parent = powerBox

	local pbTitle = Instance.new("TextLabel")
	pbTitle.Size = UDim2.new(1, 0, 0, 14)
	pbTitle.Position = UDim2.new(0, 0, 0, 3)
	pbTitle.BackgroundTransparency = 1
	pbTitle.Text = "CURRENT EXECUTOR"
	pbTitle.TextColor3 = Color3.fromRGB(160, 185, 230)
	pbTitle.TextSize = 9
	applyFont(pbTitle, true)
	pbTitle.Parent = powerBox

	local pbVal = Instance.new("TextLabel")
	pbVal.Size = UDim2.new(1, 0, 0, 18)
	pbVal.Position = UDim2.new(0, 0, 0, 17)
	pbVal.BackgroundTransparency = 1
	pbVal.Text = getExecutorDisplay()
	pbVal.TextColor3 = Color3.fromRGB(255, 215, 0)
	pbVal.TextSize = 13
	applyFont(pbVal, true)
	pbVal.Parent = powerBox

	local leftRule = Instance.new("Frame")
	leftRule.Size = UDim2.new(1, -24, 0, 1)
	leftRule.Position = UDim2.new(0, 12, 0, 128)
	leftRule.BackgroundColor3 = THEME.PanelBorder
	leftRule.BorderSizePixel = 0
	leftRule.Parent = leftBody

	local function createStatRow(parent, posY, labelTitle, initialVal)
		local row = Instance.new("Frame")
		row.Size = UDim2.new(1, -24, 0, 24)
		row.Position = UDim2.new(0, 12, 0, posY)
		row.BackgroundColor3 = Color3.fromRGB(246, 240, 228)
		row.BorderSizePixel = 0
		row.Parent = parent
		local rCorner = Instance.new("UICorner")
		rCorner.CornerRadius = UDim.new(0, 3)
		rCorner.Parent = row

		local l = Instance.new("TextLabel")
		l.Size = UDim2.new(0, 130, 1, 0)
		l.Position = UDim2.new(0, 8, 0, 0)
		l.BackgroundTransparency = 1
		l.Text = labelTitle
		l.TextColor3 = THEME.TextDark
		l.TextSize = 12
		l.TextXAlignment = Enum.TextXAlignment.Left
		applyFont(l, true)
		l.Parent = row

		local v = Instance.new("TextLabel")
		v.Size = UDim2.new(1, -145, 1, 0)
		v.Position = UDim2.new(0, 135, 0, 0)
		v.BackgroundTransparency = 1
		v.Text = initialVal
		v.TextColor3 = THEME.TextAmber
		v.TextSize = 11
		v.TextXAlignment = Enum.TextXAlignment.Right
		applyFont(v, false)
		v.Parent = row

		return v
	end

	local statAfkCount = createStatRow(leftBody, 136, "Anti-AFK Bumps", "0 ครั้ง")
	local statBoxCount = createStatRow(leftBody, 164, "Boxes Opened", "0 กล่อง")
	local statConfigStatus = createStatRow(leftBody, 192, "Config Persistence", "บันทึกอัตโนมัติ")
	local statPlaceVer = createStatRow(leftBody, 220, "Server Version", "v" .. tostring(game.PlaceVersion))

	HUB.UI.StatAfkCount = statAfkCount
	HUB.UI.StatBoxCount = statBoxCount

	-- v9.79: ปุ่ม Unload อยู่เหนือปุ่ม Save (ตามที่ผู้ใช้ขอ) · กดครั้งแรก = ถามยืนยัน · กดซ้ำใน 3 วิ = ปลดสคริปต์
	local leftUnloadBtn = Instance.new("TextButton")
	leftUnloadBtn.Name = "LeftUnloadBtn"
	leftUnloadBtn.Size = UDim2.new(1, -24, 0, 34)
	leftUnloadBtn.Position = UDim2.new(0, 12, 1, -122)
	leftUnloadBtn.BackgroundColor3 = Color3.fromRGB(48, 22, 30)
	leftUnloadBtn.BorderSizePixel = 0
	leftUnloadBtn.Text = "⛔ ปลดสคริปต์ (Unload)"
	leftUnloadBtn.TextColor3 = Color3.fromRGB(248, 113, 113)
	leftUnloadBtn.TextSize = 14
	applyFont(leftUnloadBtn, true)
	leftUnloadBtn.Parent = leftBody
	local lubCorner = Instance.new("UICorner")
	lubCorner.CornerRadius = UDim.new(0, 4)
	lubCorner.Parent = leftUnloadBtn
	local lubStroke = Instance.new("UIStroke")
	lubStroke.Color = Color3.fromRGB(239, 68, 68)
	lubStroke.Thickness = 1.5
	lubStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
	lubStroke.Parent = leftUnloadBtn

	local unloadArmedAt = 0
	HUB:AddConnection(leftUnloadBtn.MouseButton1Click:Connect(function()
		local now = os.clock()
		if now - unloadArmedAt > 3 then
			unloadArmedAt = now
			leftUnloadBtn.Text = "⚠️ กดอีกครั้งเพื่อยืนยัน Unload"
			task.delay(3, function()
				if leftUnloadBtn.Parent and os.clock() - unloadArmedAt >= 2.9 then
					leftUnloadBtn.Text = "⛔ ปลดสคริปต์ (Unload)"
				end
			end)
			return
		end
		HUB:Unload()
	end))

	local leftSaveBtn = Instance.new("TextButton")
	leftSaveBtn.Name = "LeftSaveBtn"
	leftSaveBtn.Size = UDim2.new(1, -24, 0, 34)
	leftSaveBtn.Position = UDim2.new(0, 12, 1, -82)
	leftSaveBtn.BackgroundColor3 = THEME.BtnOrange
	leftSaveBtn.BorderSizePixel = 0
	leftSaveBtn.Text = "💾 บันทึกการตั้งค่า (Save)"
	leftSaveBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
	leftSaveBtn.TextSize = 14
	applyFont(leftSaveBtn, true)
	leftSaveBtn.Parent = leftBody
	local lsbCorner = Instance.new("UICorner")
	lsbCorner.CornerRadius = UDim.new(0, 4)
	lsbCorner.Parent = leftSaveBtn
	local lsbStroke = Instance.new("UIStroke")
	lsbStroke.Color = THEME.BtnOrangeStroke
	lsbStroke.Thickness = 1.5
	lsbStroke.Parent = leftSaveBtn

	HUB:AddConnection(leftSaveBtn.MouseButton1Click:Connect(function()
		local ok = saveConfig()
		if ok then
			statConfigStatus.Text = "บันทึก " .. os.date("%H:%M:%S")
		else
			statConfigStatus.Text = "บันทึกล้มเหลว"
		end
	end))

	local leftRejoinBtn = Instance.new("TextButton")
	leftRejoinBtn.Name = "LeftRejoinBtn"
	leftRejoinBtn.Size = UDim2.new(1, -24, 0, 32)
	leftRejoinBtn.Position = UDim2.new(0, 12, 1, -42)
	leftRejoinBtn.BackgroundColor3 = THEME.SubHeaderNavy
	leftRejoinBtn.BorderSizePixel = 0
	leftRejoinBtn.Text = "🔄 Rejoin เซิร์ฟเวอร์เดี๋ยวนี้"
	leftRejoinBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
	leftRejoinBtn.TextSize = 13
	applyFont(leftRejoinBtn, true)
	leftRejoinBtn.Parent = leftBody
	local lrbCorner = Instance.new("UICorner")
	lrbCorner.CornerRadius = UDim.new(0, 4)
	lrbCorner.Parent = leftRejoinBtn

	HUB:AddConnection(leftRejoinBtn.MouseButton1Click:Connect(function()
		pcall(function() TeleportService:Teleport(game.PlaceId, LocalPlayer) end)
	end))

	-- ---------- 7.4 แผงด้านขวา: Automation & Control Panel (พร้อม Tab Switcher) ----------
	local rightBody = createSectionPanel(contentArea, 285, 475, "Automation & Controls")

	-- Tab Switcher Bar
	local tabBar = Instance.new("Frame")
	tabBar.Name = "TabBar"
	tabBar.Size = UDim2.new(1, -16, 0, 32)
	tabBar.Position = UDim2.new(0, 8, 0, 36)
	tabBar.BackgroundColor3 = Color3.fromRGB(238, 230, 214)
	tabBar.BorderSizePixel = 0
	tabBar.Parent = rightBody
	local tbCorner = Instance.new("UICorner")
	tbCorner.CornerRadius = UDim.new(0, 4)
	tbCorner.Parent = tabBar

	local tabCombatBtn = Instance.new("TextButton")
	tabCombatBtn.Name = "TabCombat"
	tabCombatBtn.Size = UDim2.new(1/3, -4, 1, -4)
	tabCombatBtn.Position = UDim2.new(0, 2, 0, 2)
	tabCombatBtn.BackgroundColor3 = THEME.TabActive
	tabCombatBtn.Text = "⚔️ Combat"
	tabCombatBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
	tabCombatBtn.TextSize = 13
	applyFont(tabCombatBtn, true)
	tabCombatBtn.Parent = tabBar
	local tcCorner = Instance.new("UICorner")
	tcCorner.CornerRadius = UDim.new(0, 3)
	tcCorner.Parent = tabCombatBtn

	local tabItemBtn = Instance.new("TextButton")
	tabItemBtn.Name = "TabItem"
	tabItemBtn.Size = UDim2.new(1/3, -4, 1, -4)
	tabItemBtn.Position = UDim2.new(1/3, 2, 0, 2)
	tabItemBtn.BackgroundColor3 = THEME.TabInactive
	tabItemBtn.Text = "🎒 Item"
	tabItemBtn.TextColor3 = THEME.TextDark
	tabItemBtn.TextSize = 13
	applyFont(tabItemBtn, true)
	tabItemBtn.Parent = tabBar
	local tiCorner = Instance.new("UICorner")
	tiCorner.CornerRadius = UDim.new(0, 3)
	tiCorner.Parent = tabItemBtn

	local tabSettingsBtn = Instance.new("TextButton")
	tabSettingsBtn.Name = "TabSettings"
	tabSettingsBtn.Size = UDim2.new(1/3, -4, 1, -4)
	tabSettingsBtn.Position = UDim2.new(2/3, 2, 0, 2)
	tabSettingsBtn.BackgroundColor3 = THEME.TabInactive
	tabSettingsBtn.Text = "⚙️ Settings"
	tabSettingsBtn.TextColor3 = THEME.TextDark
	tabSettingsBtn.TextSize = 13
	applyFont(tabSettingsBtn, true)
	tabSettingsBtn.Parent = tabBar
	local tsCorner = Instance.new("UICorner")
	tsCorner.CornerRadius = UDim.new(0, 3)
	tsCorner.Parent = tabSettingsBtn

	local function createScrollContainer(name)
		local scroll = Instance.new("ScrollingFrame")
		scroll.Name = name
		scroll.Size = UDim2.new(1, -16, 1, -78)
		scroll.Position = UDim2.new(0, 8, 0, 72)
		scroll.BackgroundTransparency = 1
		scroll.BorderSizePixel = 0
		scroll.ScrollBarThickness = 5
		scroll.ScrollBarImageColor3 = Color3.fromRGB(180, 170, 155)
		scroll.CanvasSize = UDim2.new(0, 0, 0, 0)
		scroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
		scroll.Parent = rightBody

		local layout = Instance.new("UIListLayout")
		layout.Padding = UDim.new(0, 8)
		layout.SortOrder = Enum.SortOrder.LayoutOrder
		layout.Parent = scroll

		local pad = Instance.new("UIPadding")
		pad.PaddingTop = UDim.new(0, 4)
		pad.PaddingBottom = UDim.new(0, 36)
		pad.PaddingLeft = UDim.new(0, 2)
		pad.PaddingRight = UDim.new(0, 6)
		pad.Parent = scroll

		return scroll
	end

	local scrollCombat = createScrollContainer("ScrollCombat")
	local scrollItem = createScrollContainer("ScrollItem")
	scrollItem.Visible = false
	local scrollSettings = createScrollContainer("ScrollSettings")
	scrollSettings.Visible = false

	local function selectTab(activeTab)
		local isCombat = (activeTab == "Combat" or activeTab == true)
		local isItem = (activeTab == "Item")
		local isSettings = (activeTab == "Settings" or activeTab == false)

		scrollCombat.Visible = isCombat
		scrollItem.Visible = isItem
		scrollSettings.Visible = isSettings

		tabCombatBtn.BackgroundColor3 = isCombat and THEME.TabActive or THEME.TabInactive
		tabCombatBtn.TextColor3 = isCombat and Color3.fromRGB(255, 255, 255) or THEME.TextDark

		tabItemBtn.BackgroundColor3 = isItem and THEME.TabActive or THEME.TabInactive
		tabItemBtn.TextColor3 = isItem and Color3.fromRGB(255, 255, 255) or THEME.TextDark

		tabSettingsBtn.BackgroundColor3 = isSettings and THEME.TabActive or THEME.TabInactive
		tabSettingsBtn.TextColor3 = isSettings and Color3.fromRGB(255, 255, 255) or THEME.TextDark
	end
	HUB.SelectTab = selectTab

	HUB:AddConnection(tabCombatBtn.MouseButton1Click:Connect(function() selectTab("Combat") end))
	HUB:AddConnection(tabItemBtn.MouseButton1Click:Connect(function() selectTab("Item") end))
	HUB:AddConnection(tabSettingsBtn.MouseButton1Click:Connect(function() selectTab("Settings") end))

	-- Helper สำหรับสร้าง Toggle Card พร้อมปุ่ม Action เพิ่มเติมหรือแถบตั้งค่าขยายในตัว
	local cardOrderCount = 0
	local function createCard(parentScroll, titleText, descText, initialVal, onToggle, extraBtnData, settingPanelBuilder, customGearAction)
		cardOrderCount = cardOrderCount + 1
		local card = Instance.new("Frame")
		card.Name = "Card_" .. titleText:gsub("%s+", "")
		card.LayoutOrder = cardOrderCount
		card.Size = UDim2.new(1, 0, 0, 74)
		card.BackgroundColor3 = Color3.fromRGB(246, 240, 228)
		card.BorderSizePixel = 0
		card.ClipsDescendants = true
		card.Parent = parentScroll

		local cCorner = Instance.new("UICorner")
		cCorner.CornerRadius = UDim.new(0, 4)
		cCorner.Parent = card

		local cStroke = Instance.new("UIStroke")
		cStroke.Color = THEME.PanelBorder
		cStroke.Thickness = 1
		cStroke.Parent = card

		local hasSettings = (settingPanelBuilder ~= nil or customGearAction ~= nil)
		-- v9.79: ขอบขวาของข้อความต้องจบก่อนปุ่มซ้ายสุด ≥ 8px (เดิมชนขอบปุ่มพอดี แล้วข้อความยาวล้นไปอยู่ใต้ปุ่ม)
		-- ปุ่มซ้ายสุด: extra (+gear) = -210 · extra = -170 · gear = -124 · toggle = -84 ⇒ ลบ 12 (ระยะซ้าย) + 8 (ช่องว่าง)
		local rightOffset = (extraBtnData and hasSettings and -230) or (extraBtnData and -190) or (hasSettings and -144) or -104

		local cTitle = Instance.new("TextLabel")
		cTitle.Name = "Title"
		cTitle.Size = UDim2.new(1, rightOffset, 0, 22)
		cTitle.Position = UDim2.new(0, 12, 0, 6)
		cTitle.BackgroundTransparency = 1
		cTitle.Text = titleText
		cTitle.TextColor3 = THEME.TextDark
		cTitle.TextSize = 14
		cTitle.TextXAlignment = Enum.TextXAlignment.Left
		cTitle.TextTruncate = Enum.TextTruncate.AtEnd
		applyFont(cTitle, true)
		cTitle.Parent = card

		-- คำอธิบายยาวเกินช่อง ⇒ ย่อขนาดตัวอักษรลงเอง (11 → ต่ำสุด 9) แทนการล้นไปทับปุ่ม
		local cDesc = Instance.new("TextLabel")
		cDesc.Name = "Desc"
		cDesc.Size = UDim2.new(1, rightOffset, 0, 20)
		cDesc.Position = UDim2.new(0, 12, 0, 28)
		cDesc.BackgroundTransparency = 1
		cDesc.Text = descText
		cDesc.TextColor3 = THEME.TextSub
		cDesc.TextSize = 11
		cDesc.TextScaled = true
		cDesc.TextXAlignment = Enum.TextXAlignment.Left
		applyFont(cDesc, false)
		cDesc.Parent = card
		local cDescSize = Instance.new("UITextSizeConstraint")
		cDescSize.MaxTextSize = 11
		cDescSize.MinTextSize = 9
		cDescSize.Parent = cDesc

		local cStatus = Instance.new("TextLabel")
		cStatus.Name = "Status"
		cStatus.Size = UDim2.new(1, rightOffset, 0, 16)
		cStatus.Position = UDim2.new(0, 12, 0, 48)
		cStatus.BackgroundTransparency = 1
		cStatus.Text = "สถานะ: " .. (initialVal and "เปิดใช้งาน" or "ปิดใช้งาน")
		cStatus.TextColor3 = THEME.TextAmber
		cStatus.TextSize = 11
		cStatus.TextXAlignment = Enum.TextXAlignment.Left
		cStatus.TextTruncate = Enum.TextTruncate.AtEnd -- ข้อความสถานะเปลี่ยนตลอด ⇒ ตัดท้ายด้วย … แทนการล้นทับปุ่ม
		applyFont(cStatus, false)
		cStatus.Parent = card

		local toggleBtn = Instance.new("TextButton")
		toggleBtn.Name = "ToggleBtn"
		toggleBtn.Size = UDim2.new(0, 74, 0, 34)
		toggleBtn.Position = UDim2.new(1, -84, 0, 20)
		toggleBtn.BorderSizePixel = 0
		applyFont(toggleBtn, true)
		toggleBtn.TextSize = 14
		toggleBtn.Parent = card

		local btnCorner = Instance.new("UICorner")
		btnCorner.CornerRadius = UDim.new(0, 4)
		btnCorner.Parent = toggleBtn

		local btnStroke = Instance.new("UIStroke")
		btnStroke.Thickness = 1.5
		btnStroke.Parent = toggleBtn

		local state = initialVal
		local function refreshBtn()
			if state then
				toggleBtn.BackgroundColor3 = THEME.BtnGreen
				toggleBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
				toggleBtn.Text = "ON"
				btnStroke.Color = THEME.BtnGreenStroke
			else
				toggleBtn.BackgroundColor3 = THEME.BtnOff
				toggleBtn.TextColor3 = THEME.TextDark
				toggleBtn.Text = "OFF"
				btnStroke.Color = THEME.BtnOffStroke
			end
		end
		refreshBtn()
		if onToggle then pcall(onToggle, state, cStatus) end

		HUB:AddConnection(toggleBtn.MouseButton1Click:Connect(function()
			state = not state
			refreshBtn()
			if onToggle then onToggle(state, cStatus) end
			if HUB.Config.autoSave then saveConfig() end
		end))

		-- ปุ่มรูปฟันเฟืองสำหรับคลี่แถบตั้งค่าในตัวการ์ด (Inline Expandable Settings) หรือเปิด Custom Action (Modal)
		if settingPanelBuilder or customGearAction then
			local isExpanded = false

			local subPanel = nil
			if settingPanelBuilder then
				subPanel = Instance.new("Frame")
				subPanel.Name = "SettingPanel"
				subPanel.Size = UDim2.new(1, -24, 0, 46)
				subPanel.Position = UDim2.new(0, 12, 0, 72)
				subPanel.BackgroundColor3 = THEME.DarkNavy
				subPanel.BorderSizePixel = 0
				subPanel.Visible = false
				subPanel.Parent = card
				local spCorner = Instance.new("UICorner")
				spCorner.CornerRadius = UDim.new(0, 4)
				spCorner.Parent = subPanel
				local spStroke = Instance.new("UIStroke")
				spStroke.Color = Color3.fromRGB(240, 190, 60)
				spStroke.Thickness = 1.2
				spStroke.Parent = subPanel
			end

			local gearBtn = Instance.new("TextButton")
			gearBtn.Name = "GearSettingBtn"
			gearBtn.Size = UDim2.new(0, 34, 0, 34)
			gearBtn.Position = UDim2.new(1, -124, 0, 20)
			gearBtn.BackgroundColor3 = THEME.DarkNavy
			gearBtn.BorderSizePixel = 0
			gearBtn.Text = ""
			gearBtn.AutoButtonColor = true
			gearBtn.Parent = card

			local gbCorner = Instance.new("UICorner")
			gbCorner.CornerRadius = UDim.new(0, 4)
			gbCorner.Parent = gearBtn

			local gbStroke = Instance.new("UIStroke")
			gbStroke.Color = Color3.fromRGB(240, 190, 60)
			gbStroke.Thickness = 1.2
			gbStroke.Parent = gearBtn

			local gearIcon = Instance.new("ImageLabel")
			gearIcon.Name = "Icon"
			gearIcon.AnchorPoint = Vector2.new(0.5, 0.5)
			gearIcon.Size = UDim2.new(0, 22, 0, 22)
			gearIcon.Position = UDim2.new(0.5, 0, 0.5, 0)
			gearIcon.BackgroundTransparency = 1
			gearIcon.Image = THEME.AtlasIcon
			gearIcon.ImageRectOffset = THEME.SettingIconRect
			gearIcon.ImageRectSize = THEME.IconSize
			gearIcon.Parent = gearBtn

			local expCardHeight = 126

			local function onGearClick()
				if customGearAction then
					pcall(customGearAction)
					return
				end
				if subPanel then
					isExpanded = not isExpanded
					if isExpanded then
						card.Size = UDim2.new(1, 0, 0, expCardHeight)
						subPanel.Visible = true
						gearBtn.BackgroundColor3 = THEME.TabActive
					else
						card.Size = UDim2.new(1, 0, 0, 74)
						subPanel.Visible = false
						gearBtn.BackgroundColor3 = THEME.DarkNavy
					end
				end
			end

			HUB:AddConnection(gearBtn.MouseButton1Click:Connect(onGearClick))

			if settingPanelBuilder and subPanel then
				local function setExpandHeight(panelH, cardH)
					expCardHeight = cardH or (panelH + 80)
					subPanel.Size = UDim2.new(1, -24, 0, panelH)
					if isExpanded then
						card.Size = UDim2.new(1, 0, 0, expCardHeight)
					end
				end

				-- เรียก builder เพื่อสร้างเนื้อหาใน subPanel
				settingPanelBuilder(subPanel, card, cStatus, setExpandHeight)
			end
		end

		-- ปุ่ม Action เพิ่มเติม (เช่น เคลมทันที หรือ อัพแต้ม)
		if extraBtnData then
			local extraBtn = Instance.new("TextButton")
			extraBtn.Name = "ExtraActionBtn"
			extraBtn.Size = UDim2.new(0, 80, 0, 34)
			extraBtn.Position = UDim2.new(1, ((settingPanelBuilder or customGearAction) and -210 or -170), 0, 20)
			extraBtn.BackgroundColor3 = THEME.BtnOrange
			extraBtn.BorderSizePixel = 0
			extraBtn.Text = extraBtnData.Text or "Action"
			extraBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
			extraBtn.TextSize = 12
			applyFont(extraBtn, true)
			extraBtn.Parent = card
			local ebCorner = Instance.new("UICorner")
			ebCorner.CornerRadius = UDim.new(0, 4)
			ebCorner.Parent = extraBtn
			local ebStroke = Instance.new("UIStroke")
			ebStroke.Color = THEME.BtnOrangeStroke
			ebStroke.Thickness = 1.2
			ebStroke.Parent = extraBtn

			if extraBtnData.OnClick then
				HUB:AddConnection(extraBtn.MouseButton1Click:Connect(function()
					extraBtnData.OnClick(cStatus)
				end))
			end
		end

		return card, cStatus
	end

	-- ---------- 7.5 Cards ในแท็บ Combat ----------
	local _, dodgeStatus = createCard(
		scrollCombat,
		"Auto Dodge (หลบวงแดง & เข้าโซนเขียว)",
		"สปริ้นต์หลบวงแดงอัตโนมัติ และสปริ้นต์ตลอดเวลาเมื่อ Auto Play เล็งเป้ามอนสเตอร์ (Stamina Sprint)",
		HUB.Config.autoDodge,
		function(enabled, label)
			HUB.Config.autoDodge = enabled
			local buf = HUB.Config.dodgeBuffer or 4.0
			label.Text = string.format("สถานะ: %s · หลบแล้ว %d ครั้ง (ระยะเผื่อ %.1f studs)", enabled and "เปิดใช้งาน" or "ปิดใช้งาน", HUB.Stats.dodgesPerformed, buf)
		end,
		nil,
		function(subPanel, card, cStatus, setExpandHeight)
			if setExpandHeight then
				setExpandHeight(152, 240)
			end
			subPanel.Size = UDim2.new(1, -24, 0, 152)

			-- แถวที่ 1: หลบวงแดง (Dodge Red Circles / Danger Zones)
			local lblRed = Instance.new("TextLabel")
			lblRed.Size = UDim2.new(1, -165, 0, 28)
			lblRed.Position = UDim2.new(0, 10, 0, 4)
			lblRed.BackgroundTransparency = 1
			lblRed.Text = "🔴 หลบวงแดง (Danger Zone):"
			lblRed.TextColor3 = Color3.fromRGB(255, 220, 100)
			lblRed.TextSize = 12
			lblRed.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(lblRed, true)
			lblRed.Parent = subPanel

			local redToggleBtn = Instance.new("TextButton")
			redToggleBtn.Size = UDim2.new(0, 145, 0, 28)
			redToggleBtn.Position = UDim2.new(1, -155, 0, 4)
			redToggleBtn.BorderSizePixel = 0
			applyFont(redToggleBtn, true)
			redToggleBtn.TextSize = 12
			redToggleBtn.Parent = subPanel
			local rtbCorner = Instance.new("UICorner")
			rtbCorner.CornerRadius = UDim.new(0, 6)
			rtbCorner.Parent = redToggleBtn

			local function refreshRedBtn()
				local on = (HUB.Config.dodgeRedZones ~= false)
				redToggleBtn.BackgroundColor3 = on and THEME.BtnGreen or THEME.BtnOff
				redToggleBtn.TextColor3 = on and Color3.fromRGB(255, 255, 255) or THEME.TextDark
				redToggleBtn.Text = on and "เปิดใช้งาน (ON)" or "ปิดใช้งาน (OFF)"
			end
			refreshRedBtn()

			HUB:AddConnection(redToggleBtn.MouseButton1Click:Connect(function()
				HUB.Config.dodgeRedZones = not (HUB.Config.dodgeRedZones ~= false)
				refreshRedBtn()
				if HUB.Config.autoSave then saveConfig() end
			end))

			-- แถวที่ 2: เข้าโซนเขียว (Safe Green Zones)
			local lblGreen = Instance.new("TextLabel")
			lblGreen.Size = UDim2.new(1, -165, 0, 28)
			lblGreen.Position = UDim2.new(0, 10, 0, 40)
			lblGreen.BackgroundTransparency = 1
			lblGreen.Text = "🟢 เข้าโซนเขียว (Safe Zone):"
			lblGreen.TextColor3 = Color3.fromRGB(255, 220, 100)
			lblGreen.TextSize = 12
			lblGreen.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(lblGreen, true)
			lblGreen.Parent = subPanel

			local greenToggleBtn = Instance.new("TextButton")
			greenToggleBtn.Size = UDim2.new(0, 145, 0, 28)
			greenToggleBtn.Position = UDim2.new(1, -155, 0, 40)
			greenToggleBtn.BorderSizePixel = 0
			applyFont(greenToggleBtn, true)
			greenToggleBtn.TextSize = 12
			greenToggleBtn.Parent = subPanel
			local gtbCorner = Instance.new("UICorner")
			gtbCorner.CornerRadius = UDim.new(0, 6)
			gtbCorner.Parent = greenToggleBtn

			local function refreshGreenBtn()
				local on = (HUB.Config.dodgeGreenZones ~= false)
				greenToggleBtn.BackgroundColor3 = on and THEME.BtnGreen or THEME.BtnOff
				greenToggleBtn.TextColor3 = on and Color3.fromRGB(255, 255, 255) or THEME.TextDark
				greenToggleBtn.Text = on and "เปิดใช้งาน (ON)" or "ปิดใช้งาน (OFF)"
			end
			refreshGreenBtn()

			HUB:AddConnection(greenToggleBtn.MouseButton1Click:Connect(function()
				HUB.Config.dodgeGreenZones = not (HUB.Config.dodgeGreenZones ~= false)
				refreshGreenBtn()
				if HUB.Config.autoSave then saveConfig() end
			end))

			-- แถวที่ 3: ระยะเผื่อพ้นขอบวงแดง (Buffer)
			local lblBuf = Instance.new("TextLabel")
			lblBuf.Size = UDim2.new(1, -165, 0, 30)
			lblBuf.Position = UDim2.new(0, 10, 0, 76)
			lblBuf.BackgroundTransparency = 1
			lblBuf.Text = "📏 ระยะเผื่อพ้นขอบวงแดง (Buffer):"
			lblBuf.TextColor3 = Color3.fromRGB(255, 220, 100)
			lblBuf.TextSize = 12
			lblBuf.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(lblBuf, true)
			lblBuf.Parent = subPanel

			local stepBox = Instance.new("Frame")
			stepBox.Size = UDim2.new(0, 145, 0, 30)
			stepBox.Position = UDim2.new(1, -155, 0, 76)
			stepBox.BackgroundColor3 = Color3.fromRGB(246, 240, 228)
			stepBox.BorderSizePixel = 0
			stepBox.Parent = subPanel
			local sbCorner = Instance.new("UICorner")
			sbCorner.CornerRadius = UDim.new(0, 6)
			sbCorner.Parent = stepBox

			local currentBuf = HUB.Config.dodgeBuffer or 4.0

			local minusBtn = Instance.new("TextButton")
			minusBtn.Size = UDim2.new(0, 34, 1, 0)
			minusBtn.Position = UDim2.new(0, 0, 0, 0)
			minusBtn.BackgroundColor3 = THEME.BtnOrange
			minusBtn.Text = "-"
			minusBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
			minusBtn.TextSize = 16
			applyFont(minusBtn, true)
			minusBtn.Parent = stepBox
			local mbCorner = Instance.new("UICorner")
			mbCorner.CornerRadius = UDim.new(0, 4)
			mbCorner.Parent = minusBtn

			local valLabel = Instance.new("TextLabel")
			valLabel.Size = UDim2.new(1, -68, 1, 0)
			valLabel.Position = UDim2.new(0, 34, 0, 0)
			valLabel.BackgroundTransparency = 1
			valLabel.Text = string.format("%.1f studs", currentBuf)
			valLabel.TextColor3 = THEME.TextDark
			valLabel.TextSize = 12
			applyFont(valLabel, true)
			valLabel.Parent = stepBox

			local plusBtn = Instance.new("TextButton")
			plusBtn.Size = UDim2.new(0, 34, 1, 0)
			plusBtn.Position = UDim2.new(1, -34, 0, 0)
			plusBtn.BackgroundColor3 = THEME.BtnGreen
			plusBtn.Text = "+"
			plusBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
			plusBtn.TextSize = 16
			applyFont(plusBtn, true)
			plusBtn.Parent = stepBox
			local pbCorner = Instance.new("UICorner")
			pbCorner.CornerRadius = UDim.new(0, 4)
			pbCorner.Parent = plusBtn

			local function updateBuf(delta)
				currentBuf = math.clamp(currentBuf + delta, 2.0, 15.0)
				valLabel.Text = string.format("%.1f studs", currentBuf)
				HUB.Config.dodgeBuffer = currentBuf
				if HUB.Config.autoSave then saveConfig() end
				cStatus.Text = string.format("สถานะ: %s · หลบแล้ว %d ครั้ง (ระยะเผื่อ %.1f studs)", HUB.Config.autoDodge and "เปิดใช้งาน" or "ปิดใช้งาน", HUB.Stats.dodgesPerformed, currentBuf)
			end

			HUB:AddConnection(minusBtn.MouseButton1Click:Connect(function() updateBuf(-1.0) end))
			HUB:AddConnection(plusBtn.MouseButton1Click:Connect(function() updateBuf(1.0) end))

			-- แถวที่ 4: สปริ้นต์เมื่อ Auto Play เล็งเป้ามอนสเตอร์ (Target Sprint)
			local lblSprint = Instance.new("TextLabel")
			lblSprint.Size = UDim2.new(1, -165, 0, 28)
			lblSprint.Position = UDim2.new(0, 10, 0, 114)
			lblSprint.BackgroundTransparency = 1
			lblSprint.Text = "⚡ สปริ้นต์เมื่อ Auto Play เล็งเป้า:"
			lblSprint.TextColor3 = Color3.fromRGB(255, 220, 100)
			lblSprint.TextSize = 12
			lblSprint.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(lblSprint, true)
			lblSprint.Parent = subPanel

			local sprintToggleBtn = Instance.new("TextButton")
			sprintToggleBtn.Size = UDim2.new(0, 145, 0, 28)
			sprintToggleBtn.Position = UDim2.new(1, -155, 0, 114)
			sprintToggleBtn.BorderSizePixel = 0
			applyFont(sprintToggleBtn, true)
			sprintToggleBtn.TextSize = 12
			sprintToggleBtn.Parent = subPanel
			local stbCorner = Instance.new("UICorner")
			stbCorner.CornerRadius = UDim.new(0, 6)
			stbCorner.Parent = sprintToggleBtn

			local function refreshSprintBtn()
				local on = (HUB.Config.targetSprint ~= false)
				sprintToggleBtn.BackgroundColor3 = on and THEME.BtnGreen or THEME.BtnOff
				sprintToggleBtn.TextColor3 = on and Color3.fromRGB(255, 255, 255) or THEME.TextDark
				sprintToggleBtn.Text = on and "เปิดใช้งาน (ON)" or "ปิดใช้งาน (OFF)"
			end
			refreshSprintBtn()

			HUB:AddConnection(sprintToggleBtn.MouseButton1Click:Connect(function()
				HUB.Config.targetSprint = not (HUB.Config.targetSprint ~= false)
				refreshSprintBtn()
				if HUB.Config.autoSave then saveConfig() end
			end))
		end
	)
	HUB.UI.DodgeStatusLabel = dodgeStatus

	-- ---------- 7.5.2 Card ในแท็บ Combat: Auto Open LootBox (วิ่งไปเปิดและกลับที่เดิม) ----------
	local _, boxStatus = createCard(
		scrollCombat,
		"Auto Open LootBox (วิ่งไปเปิดและกลับที่เดิม)",
		"วิ่งไปเปิดกล่องสมบัติในระยะฟาร์มของเกม แล้ววิ่งกลับมายังจุดฟาร์มเดิมอัตโนมัติ",
		HUB.Config.autoOpenBox,
		function(enabled, label)
			HUB.Config.autoOpenBox = enabled
			local limit = HUB.Config.maxLootBoxMiniboss or 1
			label.Text = string.format("สถานะ: %s · เปิดแล้ว %d (จำกัด Mini-Boss %d ตัว)", enabled and "เปิดใช้งาน" or "ปิดใช้งาน", HUB.Stats.boxesOpened, limit)
		end,
		nil,
		function(subPanel, card, cStatus)
			local lbl = Instance.new("TextLabel")
			lbl.Size = UDim2.new(1, -165, 1, 0)
			lbl.Position = UDim2.new(0, 10, 0, 0)
			lbl.BackgroundTransparency = 1
			lbl.Text = "หยุดเปิดกล่องเมื่อเจอ Mini-Boss เกิน:"
			lbl.TextColor3 = Color3.fromRGB(255, 220, 100)
			lbl.TextSize = 12
			lbl.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(lbl, true)
			lbl.Parent = subPanel

			local stepBox = Instance.new("Frame")
			stepBox.Size = UDim2.new(0, 145, 0, 32)
			stepBox.Position = UDim2.new(1, -155, 0.5, -16)
			stepBox.BackgroundColor3 = Color3.fromRGB(246, 240, 228)
			stepBox.BorderSizePixel = 0
			stepBox.Parent = subPanel
			local sbCorner = Instance.new("UICorner")
			sbCorner.CornerRadius = UDim.new(0, 4)
			sbCorner.Parent = stepBox

			local currentLimit = HUB.Config.maxLootBoxMiniboss or 1

			local minusBtn = Instance.new("TextButton")
			minusBtn.Size = UDim2.new(0, 34, 1, 0)
			minusBtn.Position = UDim2.new(0, 0, 0, 0)
			minusBtn.BackgroundColor3 = THEME.BtnOrange
			minusBtn.Text = "-"
			minusBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
			minusBtn.TextSize = 16
			applyFont(minusBtn, true)
			minusBtn.Parent = stepBox
			local mbCorner = Instance.new("UICorner")
			mbCorner.CornerRadius = UDim.new(0, 4)
			mbCorner.Parent = minusBtn

			local valLabel = Instance.new("TextLabel")
			valLabel.Size = UDim2.new(1, -68, 1, 0)
			valLabel.Position = UDim2.new(0, 34, 0, 0)
			valLabel.BackgroundTransparency = 1
			valLabel.Text = tostring(currentLimit) .. " ตัว"
			valLabel.TextColor3 = THEME.TextDark
			valLabel.TextSize = 13
			applyFont(valLabel, true)
			valLabel.Parent = stepBox

			local plusBtn = Instance.new("TextButton")
			plusBtn.Size = UDim2.new(0, 34, 1, 0)
			plusBtn.Position = UDim2.new(1, -34, 0, 0)
			plusBtn.BackgroundColor3 = THEME.BtnGreen
			plusBtn.Text = "+"
			plusBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
			plusBtn.TextSize = 16
			applyFont(plusBtn, true)
			plusBtn.Parent = stepBox
			local pbCorner = Instance.new("UICorner")
			pbCorner.CornerRadius = UDim.new(0, 4)
			pbCorner.Parent = plusBtn

			local function updateVal(delta)
				currentLimit = math.clamp(currentLimit + delta, 1, 10)
				valLabel.Text = tostring(currentLimit) .. " ตัว"
				HUB.Config.maxLootBoxMiniboss = currentLimit
				if HUB.Config.autoSave then saveConfig() end
				cStatus.Text = string.format("สถานะ: %s · เปิดแล้ว %d (จำกัด Mini-Boss %d ตัว)", HUB.Config.autoOpenBox and "เปิดใช้งาน" or "ปิดใช้งาน", HUB.Stats.boxesOpened, currentLimit)
			end

			HUB:AddConnection(minusBtn.MouseButton1Click:Connect(function() updateVal(-1) end))
			HUB:AddConnection(plusBtn.MouseButton1Click:Connect(function() updateVal(1) end))
		end
	)
	HUB.UI.BoxStatusLabel = boxStatus

	-- ---------- 7.5.3 Card ในแท็บ Combat: Auto Dungeon (ระบบดันเจี้ยนอัตโนมัติ) ----------
	local dungeonStatusLabel = nil
	local refreshDungeonStatus = nil
	local refreshAllDungeonSubBtns = nil

	local isDungeonMasterOn = (HUB.Config.autoJoinDungeon == true or HUB.Config.autoPlayDungeon == true)
	local _, unifiedDungeonStatus = createCard(
		scrollCombat,
		"Auto Dungeon (ระบบดันเจี้ยนอัตโนมัติ)",
		"ลงดันเจี้ยนอัตโนมัติ (สร้างห้อง/กด Ready/ซื้อกุญแจ) และตะลุยดันเจี้ยน (Auto Play/เก็บกะโหลก/เปิดกล่อง)",
		isDungeonMasterOn,
		function(enabled, label)
			dungeonStatusLabel = label
			HUB.Config.autoJoinDungeon = enabled
			HUB.Config.autoPlayDungeon = enabled
			if refreshAllDungeonSubBtns then
				refreshAllDungeonSubBtns()
			end
			if refreshDungeonStatus then
				refreshDungeonStatus()
			end
			if HUB.Config.autoSave then saveConfig() end
		end,
		nil,
		function(subPanel, card, cStatus, setExpandHeight)
			-- =========================================================================
			-- ส่วนที่ 1 (ด้านบน): ตั้งค่าการเข้าดันเจี้ยน (Dungeon Matchmaking Settings)
			-- =========================================================================

			-- แถวที่ 0 (บนสุด): เลือกดันเจี้ยน (Select Dungeon) — [🎃 Crypt] [💰 Gold]
			local lblDungeonSelect = Instance.new("TextLabel")
			lblDungeonSelect.Size = UDim2.new(1, -165, 0, 26)
			lblDungeonSelect.Position = UDim2.new(0, 10, 0, 6)
			lblDungeonSelect.BackgroundTransparency = 1
			lblDungeonSelect.Text = "🏰 เลือกดันเจี้ยน (Dungeon):"
			lblDungeonSelect.TextColor3 = Color3.fromRGB(255, 220, 100)
			lblDungeonSelect.TextSize = 12
			lblDungeonSelect.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(lblDungeonSelect, true)
			lblDungeonSelect.Parent = subPanel

			local btnCrypt = Instance.new("TextButton")
			btnCrypt.Size = UDim2.new(0, 70, 0, 26)
			btnCrypt.Position = UDim2.new(1, -155, 0, 6)
			btnCrypt.BorderSizePixel = 0
			applyFont(btnCrypt, true)
			btnCrypt.TextSize = 11
			btnCrypt.Parent = subPanel
			local bcCorner = Instance.new("UICorner")
			bcCorner.CornerRadius = UDim.new(0, 6)
			bcCorner.Parent = btnCrypt
			local bcStroke = Instance.new("UIStroke")
			bcStroke.Thickness = 1.2
			bcStroke.Parent = btnCrypt

			local btnGold = Instance.new("TextButton")
			btnGold.Size = UDim2.new(0, 70, 0, 26)
			btnGold.Position = UDim2.new(1, -80, 0, 6)
			btnGold.BorderSizePixel = 0
			applyFont(btnGold, true)
			btnGold.TextSize = 11
			btnGold.Parent = subPanel
			local bgCorner = Instance.new("UICorner")
			bgCorner.CornerRadius = UDim.new(0, 6)
			bgCorner.Parent = btnGold
			local bgStroke = Instance.new("UIStroke")
			bgStroke.Thickness = 1.2
			bgStroke.Parent = btnGold

			-- แถวที่ 1: Auto Join ดันเจี้ยน
			local lblAutoJoin = Instance.new("TextLabel")
			lblAutoJoin.Size = UDim2.new(1, -165, 0, 26)
			lblAutoJoin.Position = UDim2.new(0, 10, 0, 36)
			lblAutoJoin.BackgroundTransparency = 1
			lblAutoJoin.Text = "🚪 Auto Join ดันเจี้ยน:"
			lblAutoJoin.TextColor3 = Color3.fromRGB(255, 220, 100)
			lblAutoJoin.TextSize = 12
			lblAutoJoin.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(lblAutoJoin, true)
			lblAutoJoin.Parent = subPanel

			local autoJoinToggleBtn = Instance.new("TextButton")
			autoJoinToggleBtn.Size = UDim2.new(0, 145, 0, 26)
			autoJoinToggleBtn.Position = UDim2.new(1, -155, 0, 36)
			autoJoinToggleBtn.BorderSizePixel = 0
			applyFont(autoJoinToggleBtn, true)
			autoJoinToggleBtn.TextSize = 12
			autoJoinToggleBtn.Parent = subPanel
			local ajCorner = Instance.new("UICorner")
			ajCorner.CornerRadius = UDim.new(0, 6)
			ajCorner.Parent = autoJoinToggleBtn

			local function refreshAutoJoinBtn()
				local on = (HUB.Config.dungeonAutoJoin ~= false)
				autoJoinToggleBtn.BackgroundColor3 = on and THEME.BtnGreen or THEME.BtnOff
				autoJoinToggleBtn.TextColor3 = on and Color3.fromRGB(255, 255, 255) or THEME.TextDark
				autoJoinToggleBtn.Text = on and "เปิดใช้งาน (ON)" or "ปิดใช้งาน (OFF)"
			end
			refreshAutoJoinBtn()

			HUB:AddConnection(autoJoinToggleBtn.MouseButton1Click:Connect(function()
				HUB.Config.dungeonAutoJoin = not (HUB.Config.dungeonAutoJoin ~= false)
				refreshAutoJoinBtn()
				if HUB.Config.autoSave then saveConfig() end
				if refreshDungeonStatus then refreshDungeonStatus() end
			end))

			-- แถวที่ 2: หน่วงเวลาก่อนเข้าดัน (รอปาร์ตี้)
			local lblJoinDelay = Instance.new("TextLabel")
			lblJoinDelay.Size = UDim2.new(1, -165, 0, 26)
			lblJoinDelay.Position = UDim2.new(0, 10, 0, 66)
			lblJoinDelay.BackgroundTransparency = 1
			lblJoinDelay.Text = "⏳ หน่วงเวลาก่อนเข้าดัน (รอปาร์ตี้):"
			lblJoinDelay.TextColor3 = Color3.fromRGB(255, 220, 100)
			lblJoinDelay.TextSize = 12
			lblJoinDelay.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(lblJoinDelay, true)
			lblJoinDelay.Parent = subPanel

			local btnDelay0 = Instance.new("TextButton")
			btnDelay0.Size = UDim2.new(0, 46, 0, 26)
			btnDelay0.Position = UDim2.new(1, -155, 0, 66)
			btnDelay0.BorderSizePixel = 0
			applyFont(btnDelay0, true)
			btnDelay0.TextSize = 11
			btnDelay0.Parent = subPanel
			local bd0Corner = Instance.new("UICorner")
			bd0Corner.CornerRadius = UDim.new(0, 6)
			bd0Corner.Parent = btnDelay0
			local bd0Stroke = Instance.new("UIStroke")
			bd0Stroke.Thickness = 1.2
			bd0Stroke.Parent = btnDelay0

			local btnDelay10 = Instance.new("TextButton")
			btnDelay10.Size = UDim2.new(0, 46, 0, 26)
			btnDelay10.Position = UDim2.new(1, -105, 0, 66)
			btnDelay10.BorderSizePixel = 0
			applyFont(btnDelay10, true)
			btnDelay10.TextSize = 11
			btnDelay10.Parent = subPanel
			local bd10Corner = Instance.new("UICorner")
			bd10Corner.CornerRadius = UDim.new(0, 6)
			bd10Corner.Parent = btnDelay10
			local bd10Stroke = Instance.new("UIStroke")
			bd10Stroke.Thickness = 1.2
			bd10Stroke.Parent = btnDelay10

			local btnDelay20 = Instance.new("TextButton")
			btnDelay20.Size = UDim2.new(0, 46, 0, 26)
			btnDelay20.Position = UDim2.new(1, -55, 0, 66)
			btnDelay20.BorderSizePixel = 0
			applyFont(btnDelay20, true)
			btnDelay20.TextSize = 11
			btnDelay20.Parent = subPanel
			local bd20Corner = Instance.new("UICorner")
			bd20Corner.CornerRadius = UDim.new(0, 6)
			bd20Corner.Parent = btnDelay20
			local bd20Stroke = Instance.new("UIStroke")
			bd20Stroke.Thickness = 1.2
			bd20Stroke.Parent = btnDelay20

			local function refreshDelayRadio()
				local isGold = (HUB.Config.dungeonSelected == "gold")
				local d = isGold and (tonumber(HUB.Config.dungeonGoldJoinDelay) or 10) or (tonumber(HUB.Config.dungeonCryptJoinDelay) or 10)
				btnDelay0.BackgroundColor3 = (d == 0) and THEME.BtnGreen or THEME.BtnOff
				btnDelay0.TextColor3 = (d == 0) and Color3.fromRGB(255, 255, 255) or THEME.TextDark
				btnDelay0.Text = (d == 0) and "✓ 0 วิ" or "0 วิ"
				bd0Stroke.Color = (d == 0) and THEME.BtnGreenStroke or THEME.BtnOffStroke

				btnDelay10.BackgroundColor3 = (d == 10) and THEME.BtnGreen or THEME.BtnOff
				btnDelay10.TextColor3 = (d == 10) and Color3.fromRGB(255, 255, 255) or THEME.TextDark
				btnDelay10.Text = (d == 10) and "✓ 10 วิ" or "10 วิ"
				bd10Stroke.Color = (d == 10) and THEME.BtnGreenStroke or THEME.BtnOffStroke

				btnDelay20.BackgroundColor3 = (d == 20) and THEME.BtnGreen or THEME.BtnOff
				btnDelay20.TextColor3 = (d == 20) and Color3.fromRGB(255, 255, 255) or THEME.TextDark
				btnDelay20.Text = (d == 20) and "✓ 20 วิ" or "20 วิ"
				bd20Stroke.Color = (d == 20) and THEME.BtnGreenStroke or THEME.BtnOffStroke
			end
			refreshDelayRadio()

			local function setJoinDelay(val)
				if HUB.Config.dungeonSelected == "gold" then
					HUB.Config.dungeonGoldJoinDelay = val
				else
					HUB.Config.dungeonCryptJoinDelay = val
				end
				HUB.Config.dungeonJoinDelay = val
				refreshDelayRadio()
				if HUB.Config.autoSave then saveConfig() end
			end

			HUB:AddConnection(btnDelay0.MouseButton1Click:Connect(function() setJoinDelay(0) end))
			HUB:AddConnection(btnDelay10.MouseButton1Click:Connect(function() setJoinDelay(10) end))
			HUB:AddConnection(btnDelay20.MouseButton1Click:Connect(function() setJoinDelay(20) end))

			-- แถวที่ 3: กด Ready อัตโนมัติ (สมาชิก)
			local lblReady = Instance.new("TextLabel")
			lblReady.Size = UDim2.new(1, -165, 0, 26)
			lblReady.Position = UDim2.new(0, 10, 0, 96)
			lblReady.BackgroundTransparency = 1
			lblReady.Text = "✅ กด Ready อัตโนมัติ (สมาชิก):"
			lblReady.TextColor3 = Color3.fromRGB(255, 220, 100)
			lblReady.TextSize = 12
			lblReady.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(lblReady, true)
			lblReady.Parent = subPanel

			local readyToggleBtn = Instance.new("TextButton")
			readyToggleBtn.Size = UDim2.new(0, 145, 0, 26)
			readyToggleBtn.Position = UDim2.new(1, -155, 0, 96)
			readyToggleBtn.BorderSizePixel = 0
			applyFont(readyToggleBtn, true)
			readyToggleBtn.TextSize = 12
			readyToggleBtn.Parent = subPanel
			local rtbCorner = Instance.new("UICorner")
			rtbCorner.CornerRadius = UDim.new(0, 6)
			rtbCorner.Parent = readyToggleBtn

			local function refreshReadyBtn()
				local on = (HUB.Config.dungeonAutoReady ~= false)
				readyToggleBtn.BackgroundColor3 = on and THEME.BtnGreen or THEME.BtnOff
				readyToggleBtn.TextColor3 = on and Color3.fromRGB(255, 255, 255) or THEME.TextDark
				readyToggleBtn.Text = on and "เปิดใช้งาน (ON)" or "ปิดใช้งาน (OFF)"
			end
			refreshReadyBtn()

			HUB:AddConnection(readyToggleBtn.MouseButton1Click:Connect(function()
				HUB.Config.dungeonAutoReady = not (HUB.Config.dungeonAutoReady ~= false)
				refreshReadyBtn()
				if HUB.Config.autoSave then saveConfig() end
			end))

			-- แถวที่ 4 (ใช้ร่วมกันทั้ง Crypt และ Gold): หลังเคลียร์ดันเจี้ยน (After Clear)
			local lblAfterClear = Instance.new("TextLabel")
			lblAfterClear.Size = UDim2.new(1, -20, 0, 22)
			lblAfterClear.Position = UDim2.new(0, 10, 0, 126)
			lblAfterClear.BackgroundTransparency = 1
			lblAfterClear.Text = "🔁 หลังเคลียร์ดันเจี้ยน (After Clear):"
			lblAfterClear.TextColor3 = Color3.fromRGB(255, 220, 100)
			lblAfterClear.TextSize = 12
			lblAfterClear.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(lblAfterClear, true)
			lblAfterClear.Parent = subPanel

			local afterClearOptions = {
				{ key = "replay", label = "🔁 Replay" },
				{ key = "leave", label = "🚪 Leave" },
				{ key = "wait", label = "⏳ รอออกเอง" },
			}
			local afterClearBtns = {}
			for i, opt in ipairs(afterClearOptions) do
				local b = Instance.new("TextButton")
				b.Size = UDim2.new(1 / 3, -8, 0, 26)
				b.Position = UDim2.new((i - 1) / 3, 4, 0, 150)
				b.BorderSizePixel = 0
				applyFont(b, true)
				b.TextSize = 11
				b.Parent = subPanel
				local bCorner = Instance.new("UICorner")
				bCorner.CornerRadius = UDim.new(0, 6)
				bCorner.Parent = b
				local bStroke = Instance.new("UIStroke")
				bStroke.Thickness = 1.2
				bStroke.Parent = b
				afterClearBtns[i] = { btn = b, stroke = bStroke, key = opt.key, label = opt.label }
			end

			local function refreshAfterClearRadio()
				local cur = HUB.Config.dungeonAfterClear or "wait"
				for _, item in ipairs(afterClearBtns) do
					local on = (item.key == cur)
					item.btn.BackgroundColor3 = on and THEME.BtnGreen or THEME.BtnOff
					item.btn.TextColor3 = on and Color3.fromRGB(255, 255, 255) or THEME.TextDark
					item.btn.Text = (on and "✓ " or "") .. item.label
					item.stroke.Color = on and THEME.BtnGreenStroke or THEME.BtnOffStroke
				end
			end
			refreshAfterClearRadio()

			for _, item in ipairs(afterClearBtns) do
				HUB:AddConnection(item.btn.MouseButton1Click:Connect(function()
					HUB.Config.dungeonAfterClear = item.key
					refreshAfterClearRadio()
					if HUB.Config.autoSave then saveConfig() end
				end))
			end

			-- =========================================================================
			-- Dynamic Containers: แยกการตั้งค่ารายดันเจี้ยน
			-- =========================================================================
			local cryptContainer = Instance.new("Frame")
			cryptContainer.Name = "CryptContainer"
			cryptContainer.Size = UDim2.new(1, 0, 0, 276)
			cryptContainer.Position = UDim2.new(0, 0, 0, 180)
			cryptContainer.BackgroundTransparency = 1
			cryptContainer.Parent = subPanel

			local goldContainer = Instance.new("Frame")
			goldContainer.Name = "GoldContainer"
			goldContainer.Size = UDim2.new(1, 0, 0, 115)
			goldContainer.Position = UDim2.new(0, 0, 0, 180)
			goldContainer.BackgroundTransparency = 1
			goldContainer.Parent = subPanel

			-- -------------------------------------------------------------------------
			-- องค์ประกอบภายใน cryptContainer (Skull King's Crypt)
			-- -------------------------------------------------------------------------
			local cryptDivFrame = Instance.new("Frame")
			cryptDivFrame.Size = UDim2.new(1, -20, 0, 1)
			cryptDivFrame.Position = UDim2.new(0, 10, 0, 4)
			cryptDivFrame.BackgroundColor3 = Color3.fromRGB(60, 80, 120)
			cryptDivFrame.BorderSizePixel = 0
			cryptDivFrame.Parent = cryptContainer

			local cryptDivTitle = Instance.new("TextLabel")
			cryptDivTitle.Size = UDim2.new(1, -20, 0, 14)
			cryptDivTitle.Position = UDim2.new(0, 10, 0, 8)
			cryptDivTitle.BackgroundTransparency = 1
			cryptDivTitle.Text = "⚔️ สกัลคิงส์ คริปต์ (SKULL KING'S CRYPT SETTINGS)"
			cryptDivTitle.TextColor3 = Color3.fromRGB(150, 185, 240)
			cryptDivTitle.TextSize = 10
			cryptDivTitle.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(cryptDivTitle, true)
			cryptDivTitle.Parent = cryptContainer

			-- Crypt Row 1: เลือกระดับความยาก (Difficulty)
			local lblDiff = Instance.new("TextLabel")
			lblDiff.Size = UDim2.new(1, -165, 0, 26)
			lblDiff.Position = UDim2.new(0, 10, 0, 26)
			lblDiff.BackgroundTransparency = 1
			lblDiff.Text = "🎯 ระดับความยาก (Difficulty):"
			lblDiff.TextColor3 = Color3.fromRGB(255, 220, 100)
			lblDiff.TextSize = 12
			lblDiff.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(lblDiff, true)
			lblDiff.Parent = cryptContainer

			local btnEasy = Instance.new("TextButton")
			btnEasy.Size = UDim2.new(0, 70, 0, 26)
			btnEasy.Position = UDim2.new(1, -155, 0, 26)
			btnEasy.BorderSizePixel = 0
			applyFont(btnEasy, true)
			btnEasy.TextSize = 12
			btnEasy.Parent = cryptContainer
			local beCorner = Instance.new("UICorner")
			beCorner.CornerRadius = UDim.new(0, 6)
			beCorner.Parent = btnEasy
			local beStroke = Instance.new("UIStroke")
			beStroke.Thickness = 1.2
			beStroke.Parent = btnEasy

			local btnNormal = Instance.new("TextButton")
			btnNormal.Size = UDim2.new(0, 70, 0, 26)
			btnNormal.Position = UDim2.new(1, -80, 0, 26)
			btnNormal.BorderSizePixel = 0
			applyFont(btnNormal, true)
			btnNormal.TextSize = 12
			btnNormal.Parent = cryptContainer
			local bnCorner = Instance.new("UICorner")
			bnCorner.CornerRadius = UDim.new(0, 6)
			bnCorner.Parent = btnNormal
			local bnStroke = Instance.new("UIStroke")
			bnStroke.Thickness = 1.2
			bnStroke.Parent = btnNormal

			local function refreshDiffRadio()
				local isNormal = (HUB.Config.dungeonDifficulty == "normal")
				if isNormal then
					btnNormal.BackgroundColor3 = THEME.BtnOrange
					btnNormal.TextColor3 = Color3.fromRGB(255, 255, 255)
					btnNormal.Text = "✓ Normal"
					bnStroke.Color = Color3.fromRGB(255, 200, 120)

					btnEasy.BackgroundColor3 = THEME.BtnOff
					btnEasy.TextColor3 = THEME.TextDark
					btnEasy.Text = "Easy"
					beStroke.Color = THEME.BtnOffStroke
				else
					btnEasy.BackgroundColor3 = THEME.BtnGreen
					btnEasy.TextColor3 = Color3.fromRGB(255, 255, 255)
					btnEasy.Text = "✓ Easy"
					beStroke.Color = THEME.BtnGreenStroke

					btnNormal.BackgroundColor3 = THEME.BtnOff
					btnNormal.TextColor3 = THEME.TextDark
					btnNormal.Text = "Normal"
					bnStroke.Color = THEME.BtnOffStroke
				end
			end
			refreshDiffRadio()

			HUB:AddConnection(btnEasy.MouseButton1Click:Connect(function()
				HUB.Config.dungeonDifficulty = "easy"
				refreshDiffRadio()
				if HUB.Config.autoSave then saveConfig() end
				if refreshDungeonStatus then refreshDungeonStatus() end
			end))

			HUB:AddConnection(btnNormal.MouseButton1Click:Connect(function()
				HUB.Config.dungeonDifficulty = "normal"
				refreshDiffRadio()
				if HUB.Config.autoSave then saveConfig() end
				if refreshDungeonStatus then refreshDungeonStatus() end
			end))

			-- Crypt Row 2: ซื้อกุญแจอัตโนมัติ (500K Silver)
			local lblKey = Instance.new("TextLabel")
			lblKey.Size = UDim2.new(1, -165, 0, 26)
			lblKey.Position = UDim2.new(0, 10, 0, 56)
			lblKey.BackgroundTransparency = 1
			lblKey.Text = "🔑 ซื้อกุญแจอัตโนมัติ (500K Silver):"
			lblKey.TextColor3 = Color3.fromRGB(255, 220, 100)
			lblKey.TextSize = 12
			lblKey.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(lblKey, true)
			lblKey.Parent = cryptContainer

			local keyToggleBtn = Instance.new("TextButton")
			keyToggleBtn.Size = UDim2.new(0, 145, 0, 26)
			keyToggleBtn.Position = UDim2.new(1, -155, 0, 56)
			keyToggleBtn.BorderSizePixel = 0
			applyFont(keyToggleBtn, true)
			keyToggleBtn.TextSize = 12
			keyToggleBtn.Parent = cryptContainer
			local ktbCorner = Instance.new("UICorner")
			ktbCorner.CornerRadius = UDim.new(0, 6)
			ktbCorner.Parent = keyToggleBtn

			local function refreshKeyBtn()
				local on = (HUB.Config.dungeonAutoBuyKey ~= false)
				keyToggleBtn.BackgroundColor3 = on and THEME.BtnGreen or THEME.BtnOff
				keyToggleBtn.TextColor3 = on and Color3.fromRGB(255, 255, 255) or THEME.TextDark
				keyToggleBtn.Text = on and "เปิดใช้งาน (ON)" or "ปิดใช้งาน (OFF)"
			end
			refreshKeyBtn()

			HUB:AddConnection(keyToggleBtn.MouseButton1Click:Connect(function()
				HUB.Config.dungeonAutoBuyKey = not (HUB.Config.dungeonAutoBuyKey ~= false)
				refreshKeyBtn()
				if HUB.Config.autoSave then saveConfig() end
			end))

			-- Crypt Row 3: วิ่งเก็บหัวกะโหลกบอส
			local lblSkull = Instance.new("TextLabel")
			lblSkull.Size = UDim2.new(1, -165, 0, 26)
			lblSkull.Position = UDim2.new(0, 10, 0, 86)
			lblSkull.BackgroundTransparency = 1
			lblSkull.Text = "💀 วิ่งเก็บหัวกะโหลกบอส (Priority > Dodge):"
			lblSkull.TextColor3 = Color3.fromRGB(255, 220, 100)
			lblSkull.TextSize = 12
			lblSkull.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(lblSkull, true)
			lblSkull.Parent = cryptContainer

			local skullToggleBtn = Instance.new("TextButton")
			skullToggleBtn.Size = UDim2.new(0, 145, 0, 26)
			skullToggleBtn.Position = UDim2.new(1, -155, 0, 86)
			skullToggleBtn.BorderSizePixel = 0
			applyFont(skullToggleBtn, true)
			skullToggleBtn.TextSize = 12
			skullToggleBtn.Parent = cryptContainer
			local stbCorner = Instance.new("UICorner")
			stbCorner.CornerRadius = UDim.new(0, 6)
			stbCorner.Parent = skullToggleBtn

			local function refreshSkullBtn()
				local on = (HUB.Config.dungeonCollectSkulls ~= false)
				skullToggleBtn.BackgroundColor3 = on and THEME.BtnGreen or THEME.BtnOff
				skullToggleBtn.TextColor3 = on and Color3.fromRGB(255, 255, 255) or THEME.TextDark
				skullToggleBtn.Text = on and "เปิดใช้งาน (ON)" or "ปิดใช้งาน (OFF)"
			end
			refreshSkullBtn()

			HUB:AddConnection(skullToggleBtn.MouseButton1Click:Connect(function()
				HUB.Config.dungeonCollectSkulls = not (HUB.Config.dungeonCollectSkulls ~= false)
				refreshSkullBtn()
				if HUB.Config.autoSave then saveConfig() end
			end))

			-- Crypt Row 4: วิ่งเปิดกล่องจบดันเจี้ยน (BossChest)
			local lblChest = Instance.new("TextLabel")
			lblChest.Size = UDim2.new(1, -165, 0, 26)
			lblChest.Position = UDim2.new(0, 10, 0, 116)
			lblChest.BackgroundTransparency = 1
			lblChest.Text = "📦 วิ่งเปิดกล่องจบดันเจี้ยน (BossChest):"
			lblChest.TextColor3 = Color3.fromRGB(255, 220, 100)
			lblChest.TextSize = 12
			lblChest.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(lblChest, true)
			lblChest.Parent = cryptContainer

			local chestToggleBtn = Instance.new("TextButton")
			chestToggleBtn.Size = UDim2.new(0, 145, 0, 26)
			chestToggleBtn.Position = UDim2.new(1, -155, 0, 116)
			chestToggleBtn.BorderSizePixel = 0
			applyFont(chestToggleBtn, true)
			chestToggleBtn.TextSize = 12
			chestToggleBtn.Parent = cryptContainer
			local ctbCorner = Instance.new("UICorner")
			ctbCorner.CornerRadius = UDim.new(0, 6)
			ctbCorner.Parent = chestToggleBtn

			local function refreshChestBtn()
				local on = (HUB.Config.dungeonAutoExitChest ~= false)
				chestToggleBtn.BackgroundColor3 = on and THEME.BtnGreen or THEME.BtnOff
				chestToggleBtn.TextColor3 = on and Color3.fromRGB(255, 255, 255) or THEME.TextDark
				chestToggleBtn.Text = on and "เปิดใช้งาน (ON)" or "ปิดใช้งาน (OFF)"
			end
			refreshChestBtn()

			HUB:AddConnection(chestToggleBtn.MouseButton1Click:Connect(function()
				HUB.Config.dungeonAutoExitChest = not (HUB.Config.dungeonAutoExitChest ~= false)
				refreshChestBtn()
				if HUB.Config.autoSave then saveConfig() end
			end))

			-- Crypt Row 5: วิ่งเปิดกล่องลับตามทาง (Secret Chests)
			local lblSecret = Instance.new("TextLabel")
			lblSecret.Size = UDim2.new(1, -165, 0, 26)
			lblSecret.Position = UDim2.new(0, 10, 0, 146)
			lblSecret.BackgroundTransparency = 1
			lblSecret.Text = "🎁 วิ่งเปิดกล่องลับตามทาง (Secret Chests):"
			lblSecret.TextColor3 = Color3.fromRGB(255, 220, 100)
			lblSecret.TextSize = 12
			lblSecret.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(lblSecret, true)
			lblSecret.Parent = cryptContainer

			local secretToggleBtn = Instance.new("TextButton")
			secretToggleBtn.Size = UDim2.new(0, 145, 0, 26)
			secretToggleBtn.Position = UDim2.new(1, -155, 0, 146)
			secretToggleBtn.BorderSizePixel = 0
			applyFont(secretToggleBtn, true)
			secretToggleBtn.TextSize = 12
			secretToggleBtn.Parent = cryptContainer
			local stb2Corner = Instance.new("UICorner")
			stb2Corner.CornerRadius = UDim.new(0, 6)
			stb2Corner.Parent = secretToggleBtn

			local function refreshSecretBtn()
				local on = (HUB.Config.dungeonOpenChests ~= false)
				secretToggleBtn.BackgroundColor3 = on and THEME.BtnGreen or THEME.BtnOff
				secretToggleBtn.TextColor3 = on and Color3.fromRGB(255, 255, 255) or THEME.TextDark
				secretToggleBtn.Text = on and "เปิดใช้งาน (ON)" or "ปิดใช้งาน (OFF)"
			end
			refreshSecretBtn()

			HUB:AddConnection(secretToggleBtn.MouseButton1Click:Connect(function()
				HUB.Config.dungeonOpenChests = not (HUB.Config.dungeonOpenChests ~= false)
				refreshSecretBtn()
				if HUB.Config.autoSave then saveConfig() end
			end))

			-- Crypt Row 6: โจมตีด้านหลังบอส (Attack Back Boss)
			local lblBackBoss = Instance.new("TextLabel")
			lblBackBoss.Size = UDim2.new(1, -165, 0, 26)
			lblBackBoss.Position = UDim2.new(0, 10, 0, 176)
			lblBackBoss.BackgroundTransparency = 1
			lblBackBoss.Text = "🗡️ โจมตีด้านหลังบอส (Attack Back Boss):"
			lblBackBoss.TextColor3 = Color3.fromRGB(255, 220, 100)
			lblBackBoss.TextSize = 12
			lblBackBoss.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(lblBackBoss, true)
			lblBackBoss.Parent = cryptContainer

			local backBossToggleBtn = Instance.new("TextButton")
			backBossToggleBtn.Size = UDim2.new(0, 145, 0, 26)
			backBossToggleBtn.Position = UDim2.new(1, -155, 0, 176)
			backBossToggleBtn.BorderSizePixel = 0
			applyFont(backBossToggleBtn, true)
			backBossToggleBtn.TextSize = 12
			backBossToggleBtn.Parent = cryptContainer
			local bbtbCorner = Instance.new("UICorner")
			bbtbCorner.CornerRadius = UDim.new(0, 6)
			bbtbCorner.Parent = backBossToggleBtn

			local function refreshBackBossBtn()
				local on = (HUB.Config.dungeonAttackBackBoss ~= false)
				backBossToggleBtn.BackgroundColor3 = on and THEME.BtnGreen or THEME.BtnOff
				backBossToggleBtn.TextColor3 = on and Color3.fromRGB(255, 255, 255) or THEME.TextDark
				backBossToggleBtn.Text = on and "เปิดใช้งาน (ON)" or "ปิดใช้งาน (OFF)"
			end
			refreshBackBossBtn()

			HUB:AddConnection(backBossToggleBtn.MouseButton1Click:Connect(function()
				HUB.Config.dungeonAttackBackBoss = not (HUB.Config.dungeonAttackBackBoss ~= false)
				refreshBackBossBtn()
				if HUB.Config.autoSave then saveConfig() end
			end))

			-- Crypt Row 7: จุดเทียนบอสอัตโนมัติ
			local lblCandles = Instance.new("TextLabel")
			lblCandles.Size = UDim2.new(1, -165, 0, 26)
			lblCandles.Position = UDim2.new(0, 10, 0, 206)
			lblCandles.BackgroundTransparency = 1
			lblCandles.Text = "🕯️ จุดเทียนบอส (Auto Light Candles):"
			lblCandles.TextColor3 = Color3.fromRGB(255, 220, 100)
			lblCandles.TextSize = 12
			lblCandles.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(lblCandles, true)
			lblCandles.Parent = cryptContainer

			local candlesToggleBtn = Instance.new("TextButton")
			candlesToggleBtn.Size = UDim2.new(0, 145, 0, 26)
			candlesToggleBtn.Position = UDim2.new(1, -155, 0, 206)
			candlesToggleBtn.BorderSizePixel = 0
			applyFont(candlesToggleBtn, true)
			candlesToggleBtn.TextSize = 12
			candlesToggleBtn.Parent = cryptContainer
			local ctb2Corner = Instance.new("UICorner")
			ctb2Corner.CornerRadius = UDim.new(0, 6)
			ctb2Corner.Parent = candlesToggleBtn

			local function refreshCandlesBtn()
				local on = (HUB.Config.dungeonLightCandles ~= false)
				candlesToggleBtn.BackgroundColor3 = on and THEME.BtnGreen or THEME.BtnOff
				candlesToggleBtn.TextColor3 = on and Color3.fromRGB(255, 255, 255) or THEME.TextDark
				candlesToggleBtn.Text = on and "เปิดใช้งาน (ON)" or "ปิดใช้งาน (OFF)"
			end
			refreshCandlesBtn()

			HUB:AddConnection(candlesToggleBtn.MouseButton1Click:Connect(function()
				HUB.Config.dungeonLightCandles = not (HUB.Config.dungeonLightCandles ~= false)
				refreshCandlesBtn()
				if HUB.Config.autoSave then saveConfig() end
			end))

			-- Crypt Row 8: ลำดับการจุดเทียน
			local lblCandleOrder = Instance.new("TextLabel")
			lblCandleOrder.Size = UDim2.new(1, -165, 0, 26)
			lblCandleOrder.Position = UDim2.new(0, 10, 0, 236)
			lblCandleOrder.BackgroundTransparency = 1
			lblCandleOrder.Text = "📍 ลำดับการจุดเทียน (Priority):"
			lblCandleOrder.TextColor3 = Color3.fromRGB(255, 220, 100)
			lblCandleOrder.TextSize = 12
			lblCandleOrder.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(lblCandleOrder, true)
			lblCandleOrder.Parent = cryptContainer

			local btnNear = Instance.new("TextButton")
			btnNear.Size = UDim2.new(0, 70, 0, 26)
			btnNear.Position = UDim2.new(1, -155, 0, 236)
			btnNear.BorderSizePixel = 0
			applyFont(btnNear, true)
			btnNear.TextSize = 11
			btnNear.Parent = cryptContainer
			local bnearCorner = Instance.new("UICorner")
			bnearCorner.CornerRadius = UDim.new(0, 6)
			bnearCorner.Parent = btnNear
			local bnearStroke = Instance.new("UIStroke")
			bnearStroke.Thickness = 1.2
			bnearStroke.Parent = btnNear

			local btnFar = Instance.new("TextButton")
			btnFar.Size = UDim2.new(0, 70, 0, 26)
			btnFar.Position = UDim2.new(1, -80, 0, 236)
			btnFar.BorderSizePixel = 0
			applyFont(btnFar, true)
			btnFar.TextSize = 11
			btnFar.Parent = cryptContainer
			local bfarCorner = Instance.new("UICorner")
			bfarCorner.CornerRadius = UDim.new(0, 6)
			bfarCorner.Parent = btnFar
			local bfarStroke = Instance.new("UIStroke")
			bfarStroke.Thickness = 1.2
			bfarStroke.Parent = btnFar

			local function refreshCandleOrderRadio()
				local isFar = (HUB.Config.dungeonCandleOrder == "farthest")
				if isFar then
					btnFar.BackgroundColor3 = THEME.BtnOrange
					btnFar.TextColor3 = Color3.fromRGB(255, 255, 255)
					btnFar.Text = "✓ ไกลสุด"
					bfarStroke.Color = Color3.fromRGB(255, 200, 120)

					btnNear.BackgroundColor3 = THEME.BtnOff
					btnNear.TextColor3 = THEME.TextDark
					btnNear.Text = "ใกล้สุด"
					bnearStroke.Color = THEME.BtnOffStroke
				else
					btnNear.BackgroundColor3 = THEME.BtnGreen
					btnNear.TextColor3 = Color3.fromRGB(255, 255, 255)
					btnNear.Text = "✓ ใกล้สุด"
					bnearStroke.Color = THEME.BtnGreenStroke

					btnFar.BackgroundColor3 = THEME.BtnOff
					btnFar.TextColor3 = THEME.TextDark
					btnFar.Text = "ไกลสุด"
					bfarStroke.Color = THEME.BtnOffStroke
				end
			end
			refreshCandleOrderRadio()

			HUB:AddConnection(btnNear.MouseButton1Click:Connect(function()
				HUB.Config.dungeonCandleOrder = "nearest"
				refreshCandleOrderRadio()
				if HUB.Config.autoSave then saveConfig() end
			end))

			HUB:AddConnection(btnFar.MouseButton1Click:Connect(function()
				HUB.Config.dungeonCandleOrder = "farthest"
				refreshCandleOrderRadio()
				if HUB.Config.autoSave then saveConfig() end
			end))

			-- -------------------------------------------------------------------------
			-- องค์ประกอบภายใน goldContainer (Gold Dungeon)
			-- -------------------------------------------------------------------------
			local goldDivFrame = Instance.new("Frame")
			goldDivFrame.Size = UDim2.new(1, -20, 0, 1)
			goldDivFrame.Position = UDim2.new(0, 10, 0, 4)
			goldDivFrame.BackgroundColor3 = Color3.fromRGB(180, 140, 40)
			goldDivFrame.BorderSizePixel = 0
			goldDivFrame.Parent = goldContainer

			local goldDivTitle = Instance.new("TextLabel")
			goldDivTitle.Size = UDim2.new(1, -20, 0, 14)
			goldDivTitle.Position = UDim2.new(0, 10, 0, 8)
			goldDivTitle.BackgroundTransparency = 1
			goldDivTitle.Text = "💰 โกลด์ดันเจี้ยน (GOLD RUN & BARREL DEFENSE SETTINGS)"
			goldDivTitle.TextColor3 = Color3.fromRGB(255, 220, 100)
			goldDivTitle.TextSize = 10
			goldDivTitle.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(goldDivTitle, true)
			goldDivTitle.Parent = goldContainer

			-- Gold Row 1: รูปแบบการเล่น (Combat Mode): [🎮 Auto] [🛡️ ถังทอง] [⚔️ มอนใกล้สุด]
			local lblGoldPriority = Instance.new("TextLabel")
			lblGoldPriority.Size = UDim2.new(1, -250, 0, 26)
			lblGoldPriority.Position = UDim2.new(0, 10, 0, 26)
			lblGoldPriority.BackgroundTransparency = 1
			lblGoldPriority.Text = "🎯 โหมดต่อสู้ (Mode):"
			lblGoldPriority.TextColor3 = Color3.fromRGB(255, 220, 100)
			lblGoldPriority.TextSize = 12
			lblGoldPriority.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(lblGoldPriority, true)
			lblGoldPriority.Parent = goldContainer

			local btnAutoPlay = Instance.new("TextButton")
			btnAutoPlay.Size = UDim2.new(0, 70, 0, 26)
			btnAutoPlay.Position = UDim2.new(1, -242, 0, 26)
			btnAutoPlay.BorderSizePixel = 0
			applyFont(btnAutoPlay, true)
			btnAutoPlay.TextSize = 11
			btnAutoPlay.Parent = goldContainer
			local bapCorner = Instance.new("UICorner")
			bapCorner.CornerRadius = UDim.new(0, 6)
			bapCorner.Parent = btnAutoPlay
			local bapStroke = Instance.new("UIStroke")
			bapStroke.Thickness = 1.2
			bapStroke.Parent = btnAutoPlay

			local btnBarrelPrio = Instance.new("TextButton")
			btnBarrelPrio.Size = UDim2.new(0, 80, 0, 26)
			btnBarrelPrio.Position = UDim2.new(1, -168, 0, 26)
			btnBarrelPrio.BorderSizePixel = 0
			applyFont(btnBarrelPrio, true)
			btnBarrelPrio.TextSize = 11
			btnBarrelPrio.Parent = goldContainer
			local bbpCorner = Instance.new("UICorner")
			bbpCorner.CornerRadius = UDim.new(0, 6)
			bbpCorner.Parent = btnBarrelPrio
			local bbpStroke = Instance.new("UIStroke")
			bbpStroke.Thickness = 1.2
			bbpStroke.Parent = btnBarrelPrio

			local btnNearestPrio = Instance.new("TextButton")
			btnNearestPrio.Size = UDim2.new(0, 84, 0, 26)
			btnNearestPrio.Position = UDim2.new(1, -84, 0, 26)
			btnNearestPrio.BorderSizePixel = 0
			applyFont(btnNearestPrio, true)
			btnNearestPrio.TextSize = 11
			btnNearestPrio.Parent = goldContainer
			local bnpCorner = Instance.new("UICorner")
			bnpCorner.CornerRadius = UDim.new(0, 6)
			bnpCorner.Parent = btnNearestPrio
			local bnpStroke = Instance.new("UIStroke")
			bnpStroke.Thickness = 1.2
			bnpStroke.Parent = btnNearestPrio

			local function refreshGoldPriorityRadio()
				local mode = HUB.Config.dungeonGoldPriority or "auto"
				if mode == "auto" then
					btnAutoPlay.BackgroundColor3 = THEME.BtnGreen
					btnAutoPlay.TextColor3 = Color3.fromRGB(255, 255, 255)
					btnAutoPlay.Text = "✓ 🎮 Auto"
					bapStroke.Color = THEME.BtnGreenStroke

					btnBarrelPrio.BackgroundColor3 = THEME.BtnOff
					btnBarrelPrio.TextColor3 = THEME.TextDark
					btnBarrelPrio.Text = "🛡️ ถังทอง"
					bbpStroke.Color = THEME.BtnOffStroke

					btnNearestPrio.BackgroundColor3 = THEME.BtnOff
					btnNearestPrio.TextColor3 = THEME.TextDark
					btnNearestPrio.Text = "⚔️ มอนใกล้สุด"
					bnpStroke.Color = THEME.BtnOffStroke
				elseif mode == "nearest" then
					btnNearestPrio.BackgroundColor3 = THEME.BtnOrange
					btnNearestPrio.TextColor3 = Color3.fromRGB(255, 255, 255)
					btnNearestPrio.Text = "✓ ⚔️ มอนใกล้สุด"
					bnpStroke.Color = Color3.fromRGB(255, 200, 120)

					btnAutoPlay.BackgroundColor3 = THEME.BtnOff
					btnAutoPlay.TextColor3 = THEME.TextDark
					btnAutoPlay.Text = "🎮 Auto"
					bapStroke.Color = THEME.BtnOffStroke

					btnBarrelPrio.BackgroundColor3 = THEME.BtnOff
					btnBarrelPrio.TextColor3 = THEME.TextDark
					btnBarrelPrio.Text = "🛡️ ถังทอง"
					bbpStroke.Color = THEME.BtnOffStroke
				else -- "barrel"
					btnBarrelPrio.BackgroundColor3 = THEME.BtnGreen
					btnBarrelPrio.TextColor3 = Color3.fromRGB(255, 255, 255)
					btnBarrelPrio.Text = "✓ 🛡️ ถังทอง"
					bbpStroke.Color = THEME.BtnGreenStroke

					btnAutoPlay.BackgroundColor3 = THEME.BtnOff
					btnAutoPlay.TextColor3 = THEME.TextDark
					btnAutoPlay.Text = "🎮 Auto"
					bapStroke.Color = THEME.BtnOffStroke

					btnNearestPrio.BackgroundColor3 = THEME.BtnOff
					btnNearestPrio.TextColor3 = THEME.TextDark
					btnNearestPrio.Text = "⚔️ มอนใกล้สุด"
					bnpStroke.Color = THEME.BtnOffStroke
				end
			end
			refreshGoldPriorityRadio()

			HUB:AddConnection(btnAutoPlay.MouseButton1Click:Connect(function()
				HUB.Config.dungeonGoldPriority = "auto"
				refreshGoldPriorityRadio()
				if HUB.Config.autoSave then saveConfig() end
			end))

			HUB:AddConnection(btnBarrelPrio.MouseButton1Click:Connect(function()
				HUB.Config.dungeonGoldPriority = "barrel"
				refreshGoldPriorityRadio()
				if HUB.Config.autoSave then saveConfig() end
			end))

			HUB:AddConnection(btnNearestPrio.MouseButton1Click:Connect(function()
				HUB.Config.dungeonGoldPriority = "nearest"
				refreshGoldPriorityRadio()
				if HUB.Config.autoSave then saveConfig() end
			end))

			-- Gold Row 2: ล่าก๊อบลินทองพิเศษ (Hunt Gold Goblin)
			local lblHuntGold = Instance.new("TextLabel")
			lblHuntGold.Size = UDim2.new(1, -165, 0, 26)
			lblHuntGold.Position = UDim2.new(0, 10, 0, 56)
			lblHuntGold.BackgroundTransparency = 1
			lblHuntGold.Text = "⭐ ล่าก๊อบลินทอง (Hunt Gold Goblin):"
			lblHuntGold.TextColor3 = Color3.fromRGB(255, 220, 100)
			lblHuntGold.TextSize = 12
			lblHuntGold.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(lblHuntGold, true)
			lblHuntGold.Parent = goldContainer

			local huntGoldToggleBtn = Instance.new("TextButton")
			huntGoldToggleBtn.Size = UDim2.new(0, 145, 0, 26)
			huntGoldToggleBtn.Position = UDim2.new(1, -155, 0, 56)
			huntGoldToggleBtn.BorderSizePixel = 0
			applyFont(huntGoldToggleBtn, true)
			huntGoldToggleBtn.TextSize = 12
			huntGoldToggleBtn.Parent = goldContainer
			local hgbCorner = Instance.new("UICorner")
			hgbCorner.CornerRadius = UDim.new(0, 6)
			hgbCorner.Parent = huntGoldToggleBtn

			local function refreshHuntGoldBtn()
				local on = (HUB.Config.dungeonGoldHuntSpecial ~= false)
				huntGoldToggleBtn.BackgroundColor3 = on and THEME.BtnGreen or THEME.BtnOff
				huntGoldToggleBtn.TextColor3 = on and Color3.fromRGB(255, 255, 255) or THEME.TextDark
				huntGoldToggleBtn.Text = on and "เปิดใช้งาน (ON)" or "ปิดใช้งาน (OFF)"
			end
			refreshHuntGoldBtn()

			HUB:AddConnection(huntGoldToggleBtn.MouseButton1Click:Connect(function()
				HUB.Config.dungeonGoldHuntSpecial = not (HUB.Config.dungeonGoldHuntSpecial ~= false)
				refreshHuntGoldBtn()
				if HUB.Config.autoSave then saveConfig() end
			end))

			-- Gold Row 3: Notice Label
			local lblGoldNotice = Instance.new("TextLabel")
			lblGoldNotice.Size = UDim2.new(1, -20, 0, 20)
			lblGoldNotice.Position = UDim2.new(0, 10, 0, 86)
			lblGoldNotice.BackgroundTransparency = 1
			lblGoldNotice.Text = "ℹ️ Auto Play: ปล่อยเกมจัดการเอง · ฟรี 3 รอบ/วัน (ไม่ใช้กุญแจ · รองรับ Replay)"
			lblGoldNotice.TextColor3 = Color3.fromRGB(180, 210, 255)
			lblGoldNotice.TextSize = 10
			lblGoldNotice.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(lblGoldNotice, false)
			lblGoldNotice.Parent = goldContainer

			-- -------------------------------------------------------------------------
			-- Dynamic Switcher & Resizer
			-- -------------------------------------------------------------------------
			local function updateDungeonViewMode()
				local isGold = (HUB.Config.dungeonSelected == "gold")
				cryptContainer.Visible = not isGold
				goldContainer.Visible = isGold

				if isGold then
					btnGold.BackgroundColor3 = THEME.BtnOrange
					btnGold.TextColor3 = Color3.fromRGB(255, 255, 255)
					btnGold.Text = "✓ 💰 Gold"
					bgStroke.Color = Color3.fromRGB(255, 200, 120)

					btnCrypt.BackgroundColor3 = THEME.BtnOff
					btnCrypt.TextColor3 = THEME.TextDark
					btnCrypt.Text = "🎃 Crypt"
					bcStroke.Color = THEME.BtnOffStroke

					subPanel.Size = UDim2.new(1, -24, 0, 301)
					if setExpandHeight then
						setExpandHeight(301, 385)
					end
					if card and card.Size.Y.Offset > 74 then
						card.Size = UDim2.new(1, 0, 0, 385)
					end
				else
					btnCrypt.BackgroundColor3 = THEME.BtnGreen
					btnCrypt.TextColor3 = Color3.fromRGB(255, 255, 255)
					btnCrypt.Text = "✓ 🎃 Crypt"
					bcStroke.Color = THEME.BtnGreenStroke

					btnGold.BackgroundColor3 = THEME.BtnOff
					btnGold.TextColor3 = THEME.TextDark
					btnGold.Text = "💰 Gold"
					bgStroke.Color = THEME.BtnOffStroke

					subPanel.Size = UDim2.new(1, -24, 0, 460)
					if setExpandHeight then
						setExpandHeight(460, 544)
					end
					if card and card.Size.Y.Offset > 74 then
						card.Size = UDim2.new(1, 0, 0, 544)
					end
				end
				refreshDelayRadio()
			end
			updateDungeonViewMode()

			HUB:AddConnection(btnCrypt.MouseButton1Click:Connect(function()
				HUB.Config.dungeonSelected = "halloween"
				updateDungeonViewMode()
				if HUB.Config.autoSave then saveConfig() end
				if refreshDungeonStatus then refreshDungeonStatus() end
			end))

			HUB:AddConnection(btnGold.MouseButton1Click:Connect(function()
				HUB.Config.dungeonSelected = "gold"
				updateDungeonViewMode()
				if HUB.Config.autoSave then saveConfig() end
				if refreshDungeonStatus then refreshDungeonStatus() end
			end))

			refreshAllDungeonSubBtns = function()
				updateDungeonViewMode()
				refreshAutoJoinBtn()
				refreshDelayRadio()
				refreshReadyBtn()
				refreshDiffRadio()
				refreshKeyBtn()
				refreshSkullBtn()
				refreshChestBtn()
				refreshSecretBtn()
				refreshBackBossBtn()
				refreshCandlesBtn()
				refreshCandleOrderRadio()
				refreshAfterClearRadio()
				refreshGoldPriorityRadio()
				refreshHuntGoldBtn()
			end
		end
	)

	-- Synchronized Contextual Status Updater
	refreshDungeonStatus = function()
		if not unifiedDungeonStatus then return end
		local isMasterOn = (HUB.Config.autoJoinDungeon == true or HUB.Config.autoPlayDungeon == true)

		if not isMasterOn then
			unifiedDungeonStatus.Text = "สถานะ: ปิดใช้งานระบบดันเจี้ยน"
			return
		end

		if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then
			local dStep = workspace:GetAttribute("DungeonStep")
			local dId = workspace:GetAttribute("DungeonId")
			if dId == "gold" then
				local gold = workspace:GetAttribute("DungeonPartyGold") or 0
				local combo = workspace:GetAttribute("DungeonGoldCombo") or 0
				unifiedDungeonStatus.Text = string.format("สถานะ: กำลังลุย Gold Dungeon · ทอง %s · Combo x%d", formatComma(gold), combo)
			else
				unifiedDungeonStatus.Text = string.format("สถานะ: กำลังตะลุย Crypt · (Step %s) · นำทาง %d ครั้ง", tostring(dStep or "?"), HUB.Stats.dungeonPatrols or 0)
			end
		else
			local roleStr = "Solo"
			local rawParty = LocalPlayer:GetAttribute("PartyJson")
			local pOk, pData = pcall(HttpService.JSONDecode, HttpService, rawParty or "{}")
			if pOk and type(pData) == "table" and pData.Id then
				roleStr = (pData.Leader == LocalPlayer.UserId) and "หัวหน้า" or "สมาชิก"
			end
			local isGold = (HUB.Config.dungeonSelected == "gold")
			local dName = isGold and "Gold Dungeon" or "Skull King's Crypt"
			if isGold then
				if HUB.Config.dungeonAutoJoin == false then
					unifiedDungeonStatus.Text = string.format("สถานะ: ปิด Auto Join — เป้าหมาย [%s] (ฟรี 3 รอบ/วัน) · %s", dName, roleStr)
				else
					unifiedDungeonStatus.Text = string.format("สถานะ: พร้อมลงดัน [%s] (ฟรี 3 รอบ/วัน) · %s", dName, roleStr)
				end
			else
				local rawItems = LocalPlayer:GetAttribute("ItemsJson")
				local iOk, iData = pcall(HttpService.JSONDecode, HttpService, rawItems or "{}")
				local keys = (iOk and type(iData) == "table" and tonumber(iData.dungeon_key)) or 0
				local diffLabel = (HUB.Config.dungeonDifficulty == "normal") and "Normal" or "Easy"
				if HUB.Config.dungeonAutoJoin == false then
					unifiedDungeonStatus.Text = string.format("สถานะ: ปิด Auto Join — เป้าหมาย [%s] · กุญแจ x%d · %s", dName, keys, roleStr)
				else
					unifiedDungeonStatus.Text = string.format("สถานะ: พร้อมลงดัน [%s] · กุญแจ x%d · ความยาก [%s] · %s", dName, keys, diffLabel, roleStr)
				end
			end
		end
	end

	HUB.UI.DungeonStatusLabel = unifiedDungeonStatus
	HUB.UI.JoinDungeonStatusLabel = unifiedDungeonStatus
	refreshDungeonStatus()

	-- ---------- 7.5.4 Card ในแท็บ Item: Auto Claim Rewards (ตรวจจับและเคลมอัตโนมัติ) ----------
	local _, claimStatus = createCard(
		scrollItem,
		"Auto Claim Rewards (ตรวจจับและเคลมอัตโนมัติ)",
		"ตรวจจับอัตโนมัติทุกหมวดที่เซิร์ฟเวอร์ไม่เช็คระยะ (Online, Check-in, Mail, Achieve, Quest, Newbie, BP)",
		HUB.Config.autoClaim,
		function(enabled, label)
			HUB.Config.autoClaim = enabled
			local statusWord = if enabled then "เปิดใช้งาน (ตรวจจับอัตโนมัติ)" else "ปิดใช้งาน"
			label.Text = string.format("สถานะ: %s (เคลมสำเร็จ %d รอบ)", statusWord, HUB.Stats.rewardsClaimed)
			if enabled then
				task.spawn(function()
					if type(HUB.DetectClaimableRewards) == "function" then
						local det = HUB.DetectClaimableRewards(true)
						if det.any and type(HUB.ClaimAllRewards) == "function" then
							HUB.ClaimAllRewards(table.concat(det.reasons, ", "), true)
						end
					end
				end)
			end
		end,
		{
			Text = "🎁 เคลมทันที",
			OnClick = function(label)
				if type(HUB.ClaimAllRewards) == "function" then
					label.Text = "สถานะ: กำลังตรวจสอบและเคลม..."
					task.spawn(function()
						HUB.ClaimAllRewards("กดเคลมทันที", true)
					end)
				end
			end
		}
	)
	HUB.UI.ClaimStatusLabel = claimStatus

	-- ---------- 7.5.4 Card ในแท็บ Item: Item Tier Ranking (SS - F Overlay) ----------
	local _, tierStatus = createCard(
		scrollItem,
		"Item Tier Ranking (SS - F Overlay)",
		"คัดแยกเกรดไอเทมตามค่าพลัง สเตตัสตรงสาย และชุดเซ็ต พร้อมแสดง Badge มุมซ้ายบนในกระเป๋า",
		HUB.Config.itemTierBadges,
		function(enabled, label)
			HUB.Config.itemTierBadges = enabled
			if enabled then
				local s = HUB.ItemTier and HUB.ItemTier.LastSummary
				if s and s.Total > 0 then
					label.Text = string.format("สถานะ: เปิดใช้งาน · SS:%d S:%d A:%d B:%d C:%d D:%d F:%d (รวม %d ชิ้น)", s.SS, s.S, s.A, s.B, s.C, s.D, s.F, s.Total)
				else
					label.Text = "สถานะ: เปิดใช้งาน Overlay (ค่ากลางสากล)"
				end
				if HUB.ItemTier then task.spawn(HUB.ItemTier.UpdateBadges) end
			else
				label.Text = "สถานะ: ปิดการแสดง Badge"
				if HUB.ItemTier then task.spawn(HUB.ItemTier.ClearBadges) end
			end
		end,
		nil,
		nil
	)
	HUB.UI.TierStatusLabel = tierStatus

	-- =========================================================================
	-- 7.5.4.1 Modal Dialog: การตั้งค่า Auto Lock Item ขั้นสูง (v9.18)
	-- =========================================================================
	local autoLockModalInstance = nil
	local currentCatDef = nil
	local refreshAllBadges = nil
	local renderDetail = nil

	local modalConns = {}
	local detailConns = {}
	local cardsConns = {}

	local function clearConns(t)
		for _, c in ipairs(t) do
			pcall(function() c:Disconnect() end)
		end
		table.clear(t)
	end

	local function openAutoLockModal()
		if autoLockModalInstance and autoLockModalInstance.Parent then
			autoLockModalInstance.Visible = true
			if refreshAllBadges then refreshAllBadges() end
			if renderDetail and currentCatDef then
				renderDetail(currentCatDef)
			end
			return
		end

		local function applyGameIcon(img, sampleKey, fallbackId)
			img.Image = fallbackId or ""
			img.ImageRectOffset = Vector2.zero
			img.ImageRectSize = Vector2.zero
		end

		local CATEGORY_DEFS = {
			{
				Id = "GLOBAL",
				Name = "⭐ เกรด & ระดับดาว",
				Sub = "ตั้งค่าสากลสำหรับทุกประเภทอุปกรณ์",
				FallbackIcon = "rbxassetid://127066642314924",
				IsGlobal = true
			},
			{
				Id = "RingMatk",
				Name = "💍 แหวนเวทย์ (MATK Ring)",
				Sub = "กลุ่ม: RingMatk · แหวนเวทย์ / INT / SP",
				SampleKey = "Items/ring_water_t5",
				FallbackIcon = "rbxassetid://105824855649695",
				Specials = { "CRIT", "Cooldown", "MatkPercent", "CastSpeed", "ASPD", "SkillSingle", "SkillAoe" },
				Pool = { "INT", "AGI", "DEX", "LUK", "SP", "MATK", "DropPct", "ExpPct" },
				ForbiddenCandidates = { "STR", "ATK", "MeleeDmg", "RangedDmg", "VIT", "DEF", "HP", "FLEE", "MDEF" }
			},
			{
				Id = "RingAtk",
				Name = "💍 แหวนกาย (ATK Ring)",
				Sub = "กลุ่ม: RingAtk · แหวนกายภาพ / STR / โจมตีเร็ว",
				SampleKey = "Items/ring_fire_t5",
				FallbackIcon = "rbxassetid://139585878328077",
				Specials = { "ASPD", "CRIT", "Cooldown", "CastSpeed", "SkillSingle", "SkillAoe" },
				Pool = { "STR", "AGI", "DEX", "LUK", "SP", "ATK", "MeleeDmg", "RangedDmg", "DropPct", "ExpPct" },
				ForbiddenCandidates = { "INT", "MATK", "SP", "VIT", "DEF", "HP", "FLEE", "MDEF" }
			},
			{
				Id = "WeaponPhysMelee",
				Name = "⚔️ อาวุธกายประชิด (Melee Phys)",
				Sub = "กลุ่ม: ดาบ / ขวาน / มีด / คาตานะ / สนับมือ (Hand Wraps)",
				SampleKey = "Items/sword_t5",
				FallbackIcon = "rbxassetid://88552333464833",
				Specials = { "CRIT", "AtkPercent", "AtkMatkPercent", "Pierce", "ASPD", "CritDmg", "SkillSingle", "SkillAoe" },
				Pool = { "STR", "AGI", "DEX", "LUK", "SP", "MeleeDmg", "ATK", "DropPct", "ExpPct" },
				ForbiddenCandidates = { "INT", "SP", "MATK", "RangedDmg", "VIT", "DEF", "HP", "MPierce" }
			},
			{
				Id = "WeaponPhysRanged",
				Name = "🏹 อาวุธกายระยะไกล (Ranged Phys)",
				Sub = "กลุ่ม: ธนู (Bow) / ปืนคู่ (Twin Revolvers)",
				SampleKey = "Items/bow_t5",
				FallbackIcon = "rbxassetid://95385333161493",
				Specials = { "CRIT", "AtkPercent", "AtkMatkPercent", "Pierce", "ASPD", "CritDmg", "SkillSingle", "SkillAoe" },
				Pool = { "DEX", "AGI", "STR", "LUK", "SP", "RangedDmg", "ATK", "DropPct", "ExpPct" },
				ForbiddenCandidates = { "INT", "SP", "MATK", "MeleeDmg", "VIT", "DEF", "HP", "MPierce" }
			},
			{
				Id = "WeaponMagic",
				Name = "🪄 อาวุธเวทย์ (Magic Weapon)",
				Sub = "คทา / คัมภีร์เวทย์ / กะโหลก / ดาบพลังจิต (Sabres)",
				SampleKey = "Items/rod_t5",
				FallbackIcon = "rbxassetid://97000273852760",
				Specials = { "CRIT", "MatkPercent", "AtkMatkPercent", "MPierce", "Cooldown", "CastSpeed", "CritDmg", "SkillSingle", "SkillAoe" },
				Pool = { "INT", "DEX", "AGI", "LUK", "SP", "MATK", "DropPct", "ExpPct" },
				ForbiddenCandidates = { "STR", "AGI", "ATK", "MeleeDmg", "RangedDmg", "VIT", "DEF", "HP", "Pierce" }
			},
			{
				Id = "WeaponFlask",
				Name = "⚗️ อาวุธปรุงยา (Flask)",
				Sub = "กลุ่ม: WeaponFlask · ขวดปรุงยานักเล่นแร่แปรธาตุ",
				SampleKey = "Items/flask_t5",
				FallbackIcon = "rbxassetid://135145414807744",
				Specials = { "CRIT", "MatkPercent", "AtkMatkPercent", "MPierce", "Cooldown", "ASPD", "CritDmg", "SkillSingle", "SkillAoe" },
				Pool = { "INT", "AGI", "DEX", "LUK", "SP", "ATK", "MATK", "RangedDmg", "MeleeDmg", "DropPct", "ExpPct" },
				ForbiddenCandidates = { "STR", "ATK", "MeleeDmg", "RangedDmg", "VIT", "DEF", "HP" }
			},
			{
				Id = "HeadTop",
				Name = "⛑️ หมวกบน (HeadTop / Helm)",
				Sub = "กลุ่ม: HeadTop · หมวกเกราะป้องกัน",
				SampleKey = "Items/helm_t5",
				FallbackIcon = "rbxassetid://94616329517195",
				Specials = { "HpPercent", "PotionPct", "DmgReduce" },
				Pool = { "HP", "VIT", "DEF", "MDEF", "FLEE", "SpeedR", "SkillTaken", "HitTaken" },
				ForbiddenCandidates = { "SP", "INT", "STR", "MDEF" }
			},
			{
				Id = "HeadMid",
				Name = "🥽 หน้ากาก (HeadMid / Mask)",
				Sub = "กลุ่ม: HeadMid · หน้ากากและแว่นตา",
				SampleKey = "Items/mask_t5",
				FallbackIcon = "rbxassetid://74422487789148",
				Specials = { "SpPercent", "SpCost", "DmgReduce" },
				Pool = { "HP", "VIT", "DEF", "MDEF", "SP", "FLEE", "SpeedR", "SkillTaken", "HitTaken" },
				ForbiddenCandidates = { "STR", "AGI", "INT", "LUK" }
			},
			{
				Id = "Body",
				Name = "🥋 เสื้อเกราะ (Body / Armor)",
				Sub = "กลุ่ม: Body · เสื้อเกราะลำตัว",
				SampleKey = "Items/armor_t5",
				FallbackIcon = "rbxassetid://87889334606143",
				Specials = { "HpPercent", "DefPercent", "DmgReduce" },
				Pool = { "HP", "VIT", "DEF", "MDEF", "FLEE", "SpeedR", "SkillTaken", "HitTaken" },
				ForbiddenCandidates = { "SP", "INT", "STR", "MDEF" }
			},
			{
				Id = "Garment",
				Name = "🧶 ผ้าคลุม (Garment / Cloak)",
				Sub = "กลุ่ม: Garment · ผ้าคลุมหลัง",
				SampleKey = "Items/cloak_t5",
				FallbackIcon = "rbxassetid://119982170018269",
				Specials = { "DmgReduce", "HpRegenMax", "SpRegenPercent", "DefPercent", "Speed" },
				Pool = { "HP", "VIT", "DEF", "MDEF", "FLEE", "SpeedR", "SkillTaken", "HitTaken" },
				ForbiddenCandidates = { "STR", "INT", "DEX", "LUK" }
			},
			{
				Id = "Shoes",
				Name = "🥾 รองเท้า (Shoes / Boots)",
				Sub = "กลุ่ม: Shoes · รองเท้าเดินไว",
				SampleKey = "Items/boots_t5",
				FallbackIcon = "rbxassetid://125143879461934",
				Specials = { "Speed", "DmgReduce", "DefPercent", "HpPercent" },
				Pool = { "HP", "VIT", "DEF", "MDEF", "FLEE", "SpeedR", "SkillTaken", "HitTaken" },
				ForbiddenCandidates = { "SP", "INT", "STR", "MDEF" }
			}
		}

		-- v9.80 / v10.11: เติม Special Option ที่เกมสุ่มได้จริงแต่ไม่อยู่ในรายการ (โดยเฉพาะ T6 ที่สุ่มจากกลุ่ม weapon/magic/ring/ringMatk/armor)
		-- ไม่งั้นไอเทมที่ได้ออปชันนอกรายการ จะไม่มีวันถูกล็อคเมื่อเปิดเงื่อนไขหมวด (เลือกออปชันนั้นไม่ได้)
		do
			local GD = HUB.GearData
			local optSpecial = GD and GD.Options and GD.Options.Special
			local t6Special = GD and GD.T6 and GD.T6.Special
			for _, catDef in ipairs(CATEGORY_DEFS) do
				if catDef.Specials then
					local have = {}
					for _, k in ipairs(catDef.Specials) do have[k] = true end
					local gameGroup = (catDef.Id == "WeaponPhysMelee" or catDef.Id == "WeaponPhysRanged") and "WeaponPhys" or catDef.Id
					local t6Group = (catDef.Id == "WeaponMagic" and "magic")
						or (string.sub(catDef.Id, 1, 6) == "Weapon" and "weapon")
						or (catDef.Id == "RingMatk" and "ringMatk")
						or (string.sub(catDef.Id, 1, 4) == "Ring" and "ring")
						or "armor"
					for _, src in ipairs({ optSpecial and optSpecial[gameGroup] or false, t6Special and t6Special[t6Group] or false }) do
						if type(src) == "table" then
							for _, k in ipairs(src) do
								if type(k) == "string" and not have[k] then
									have[k] = true
									table.insert(catDef.Specials, k)
								end
							end
						end
					end
				end
			end
		end

		local OPTION_LABELS = {
			CRIT = "CRIT (คริ)",
			Cooldown = "CD (ลดคูล)",
			MatkPercent = "MATK% (เวทย์)",
			CastSpeed = "Cast (ร่ายไว)",
			ASPD = "ASPD (ตีไว)",
			AtkPercent = "ATK% (กาย)",
			Pierce = "Pierce (เจาะเกราะ)",
			MPierce = "M.Pierce (เจาะเวทย์)",
			HpPercent = "HP% (เลือด)",
			PotionPct = "Potion% (ยา)",
			SpPercent = "SP% (มานา)",
			SpCost = "SP Cost (ลดใช้)",
			DefPercent = "DEF% (ป้องกัน)",
			DmgReduce = "Dmg Red (ลดดาเมจ)",
			HpRegenMax = "HP Regen (ฟื้นเลือด)",
			HpRegenPercent = "HP Regen% (ฟื้นเลือด%)",
			SpRegenPercent = "SP Regen (ฟื้นมานา)",
			Speed = "Speed (วิ่งไว)",
			-- New T6 / Endgame Options
			AtkMatkPercent = "ATK&MATK% (กาย+เวทย์)",
			CritDmg = "Crit DMG% (แรงคริ)",
			SkillSingle = "Single Skill% (สกิลเดี่ยว)",
			SkillAoe = "AoE Skill% (สกิลหมู่)",
			MeleeDmg = "Melee DMG% (ดาเมจประชิด)",
			RangedDmg = "Ranged DMG% (ดาเมจไกล)",
			ATK = "ATK (พลังโจมตี)",
			MATK = "MATK (พลังเวทย์)",
			DropPct = "Drop% (อัตราดรอป)",
			ExpPct = "EXP% (โบนัส EXP)",
			SpeedR = "Move Speed% (วิ่งไว)",
			SkillTaken = "Skill Resist% (กันสกิล)",
			HitTaken = "Hit Resist% (กันตีปกติ)",
		}

		local STAT_COLORS = {
			STR = Color3.fromRGB(220, 90, 40),
			AGI = Color3.fromRGB(40, 180, 80),
			INT = Color3.fromRGB(40, 140, 240),
			DEX = Color3.fromRGB(230, 180, 30),
			LUK = Color3.fromRGB(160, 70, 220),
			VIT = Color3.fromRGB(230, 80, 140),
			HP  = Color3.fromRGB(220, 60, 60),
			SP  = Color3.fromRGB(60, 120, 230),
			DEF = Color3.fromRGB(120, 120, 140),
			MDEF= Color3.fromRGB(90, 140, 160),
			FLEE= Color3.fromRGB(50, 170, 140),
			ATK = Color3.fromRGB(220, 90, 40),
			MATK= Color3.fromRGB(40, 140, 240),
			MeleeDmg = Color3.fromRGB(220, 90, 40),
			RangedDmg = Color3.fromRGB(230, 170, 30),
			DropPct = Color3.fromRGB(240, 200, 30),
			ExpPct = Color3.fromRGB(50, 200, 120),
			SpeedR = Color3.fromRGB(40, 180, 200),
			SkillTaken = Color3.fromRGB(80, 120, 220),
			HitTaken = Color3.fromRGB(120, 140, 160),
			AtkMatkPercent = Color3.fromRGB(210, 60, 60),
			CritDmg = Color3.fromRGB(220, 140, 20),
			SkillSingle = Color3.fromRGB(180, 50, 220),
			SkillAoe = Color3.fromRGB(220, 50, 180),
			HpRegenPercent = Color3.fromRGB(50, 200, 100),
		}

		local modalHolder = Instance.new("Frame")
		modalHolder.Name = "AutoLockModalHolder"
		modalHolder.Size = UDim2.new(1, 0, 1, 0)
		modalHolder.Position = UDim2.new(0, 0, 0, 0)
		modalHolder.BackgroundTransparency = 1
		modalHolder.ZIndex = 60
		modalHolder.Parent = screenGui
		autoLockModalInstance = modalHolder

		local backdrop = Instance.new("TextButton")
		backdrop.Name = "Backdrop"
		backdrop.Size = UDim2.new(1, 0, 1, 0)
		backdrop.BackgroundColor3 = Color3.fromRGB(0, 0, 0)
		backdrop.BackgroundTransparency = 0.55
		backdrop.BorderSizePixel = 0
		backdrop.Text = ""
		backdrop.AutoButtonColor = false
		backdrop.ZIndex = 60
		backdrop.Parent = modalHolder

		local dialog = Instance.new("Frame")
		dialog.Name = "Dialog"
		dialog.Size = UDim2.new(0, 680, 0, 500)
		dialog.AnchorPoint = Vector2.new(0.5, 0.5)
		dialog.Position = UDim2.new(0.5, 0, 0.5, 0)
		dialog.BackgroundColor3 = THEME.PanelBody
		dialog.BorderSizePixel = 0
		dialog.ClipsDescendants = true
		dialog.ZIndex = 61
		dialog.Parent = modalHolder

		local dScale = Instance.new("UIScale")
		dScale.Name = "ModalScale"
		dScale.Scale = 1.2
		dScale.Parent = dialog

		local dCorner = Instance.new("UICorner")
		dCorner.CornerRadius = UDim.new(0, 8)
		dCorner.Parent = dialog

		local dStroke = Instance.new("UIStroke")
		dStroke.Color = THEME.HeaderBlue
		dStroke.Thickness = 2
		dStroke.Parent = dialog

		-- Header Bar (44px)
		local header = Instance.new("Frame")
		header.Name = "Header"
		header.Size = UDim2.new(1, 0, 0, 44)
		header.BackgroundColor3 = THEME.HeaderBlue
		header.BorderSizePixel = 0
		header.ZIndex = 62
		header.Parent = dialog

		local hCorner = Instance.new("UICorner")
		hCorner.CornerRadius = UDim.new(0, 8)
		hCorner.Parent = header

		local isDragging = false
		local dragStart = nil
		local startPos = nil

		table.insert(modalConns, header.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				isDragging = true
				dragStart = input.Position
				startPos = dialog.Position
				local conn
				conn = input.Changed:Connect(function()
					if input.UserInputState == Enum.UserInputState.End then
						isDragging = false
						conn:Disconnect()
					end
				end)
			end
		end))

		table.insert(modalConns, UIS.InputChanged:Connect(function(input)
			if isDragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
				local delta = input.Position - dragStart
				dialog.Position = UDim2.new(
					startPos.X.Scale,
					startPos.X.Offset + delta.X,
					startPos.Y.Scale,
					startPos.Y.Offset + delta.Y
				)
			end
		end))

		local hTitle = Instance.new("TextLabel")
		hTitle.Name = "Title"
		hTitle.Size = UDim2.new(1, -60, 0, 22)
		hTitle.Position = UDim2.new(0, 14, 0, 3)
		hTitle.BackgroundTransparency = 1
		hTitle.Text = "🔒 Auto Lock Item — ตั้งค่าการล็อคอุปกรณ์ขั้นสูง"
		hTitle.TextColor3 = Color3.fromRGB(255, 255, 255)
		hTitle.TextSize = 14
		hTitle.TextXAlignment = Enum.TextXAlignment.Left
		applyFont(hTitle, true)
		hTitle.ZIndex = 63
		hTitle.Parent = header

		local hSub = Instance.new("TextLabel")
		hSub.Name = "Subtitle"
		hSub.Size = UDim2.new(1, -60, 0, 16)
		hSub.Position = UDim2.new(0, 14, 0, 23)
		hSub.BackgroundTransparency = 1
		hSub.Text = "เลือกล็อคตามเกรด/ดาวทั่วไป หรือกำหนดเงื่อนไขเฉพาะหมวดอุปกรณ์ตามฐานข้อมูลจริง"
		hSub.TextColor3 = THEME.TextAmber
		hSub.TextSize = 11
		hSub.TextXAlignment = Enum.TextXAlignment.Left
		applyFont(hSub, false)
		hSub.ZIndex = 63
		hSub.Parent = header

		local closeBtn = Instance.new("TextButton")
		closeBtn.Name = "CloseBtn"
		closeBtn.Size = UDim2.new(0, 30, 0, 30)
		closeBtn.Position = UDim2.new(1, -38, 0, 7)
		closeBtn.BackgroundColor3 = THEME.BtnClose
		closeBtn.BorderSizePixel = 0
		closeBtn.Text = "✖"
		closeBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
		closeBtn.TextSize = 15
		applyFont(closeBtn, true)
		closeBtn.ZIndex = 63
		closeBtn.Parent = header

		local cbCorner = Instance.new("UICorner")
		cbCorner.CornerRadius = UDim.new(0, 4)
		cbCorner.Parent = closeBtn

		local function closeModal()
			if autoLockModalInstance then
				autoLockModalInstance.Visible = false
			end
		end

		table.insert(modalConns, closeBtn.MouseButton1Click:Connect(closeModal))
		-- v9.79: เดิมคลิกที่ว่างในหน้าต่างตั้งค่า (Frame ไม่กินคลิก) แล้วคลิกทะลุไปโดน backdrop ⇒ หน้าต่างปิด
		-- ⇒ ให้ dialog กินคลิกเอง + backdrop ปิดเฉพาะเมื่อคลิกนอกกรอบ dialog จริง (ScreenGui IgnoreGuiInset = true ⇒ พิกัดตรงกับ GetMouseLocation)
		dialog.Active = true
		table.insert(modalConns, backdrop.MouseButton1Click:Connect(function()
			local p = UIS:GetMouseLocation()
			local a, s = dialog.AbsolutePosition, dialog.AbsoluteSize
			if p.X >= a.X and p.X <= a.X + s.X and p.Y >= a.Y and p.Y <= a.Y + s.Y then return end
			closeModal()
		end))

		local bodyArea = Instance.new("Frame")
		bodyArea.Name = "BodyArea"
		bodyArea.Size = UDim2.new(1, -16, 1, -52)
		bodyArea.Position = UDim2.new(0, 8, 0, 48)
		bodyArea.BackgroundTransparency = 1
		bodyArea.ZIndex = 62
		bodyArea.Parent = dialog

		-- Left Sidebar (Categories)
		local leftSidebar = Instance.new("Frame")
		leftSidebar.Name = "LeftSidebar"
		leftSidebar.Size = UDim2.new(0, 210, 1, 0)
		leftSidebar.Position = UDim2.new(0, 0, 0, 0)
		leftSidebar.BackgroundColor3 = Color3.fromRGB(235, 228, 214)
		leftSidebar.BorderSizePixel = 0
		leftSidebar.ZIndex = 63
		leftSidebar.Parent = bodyArea

		local lsCorner = Instance.new("UICorner")
		lsCorner.CornerRadius = UDim.new(0, 6)
		lsCorner.Parent = leftSidebar

		local lsStroke = Instance.new("UIStroke")
		lsStroke.Color = THEME.PanelBorder
		lsStroke.Thickness = 1
		lsStroke.Parent = leftSidebar

		local lsScroll = Instance.new("ScrollingFrame")
		lsScroll.Name = "Scroll"
		lsScroll.Size = UDim2.new(1, -4, 1, -8)
		lsScroll.Position = UDim2.new(0, 2, 0, 4)
		lsScroll.BackgroundTransparency = 1
		lsScroll.BorderSizePixel = 0
		lsScroll.ScrollBarThickness = 4
		lsScroll.ScrollBarImageColor3 = Color3.fromRGB(180, 170, 155)
		lsScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
		lsScroll.ScrollingDirection = Enum.ScrollingDirection.Y
		lsScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
		lsScroll.ZIndex = 64
		lsScroll.Parent = leftSidebar

		local lsLayout = Instance.new("UIListLayout")
		lsLayout.Padding = UDim.new(0, 4)
		lsLayout.SortOrder = Enum.SortOrder.LayoutOrder
		lsLayout.Parent = lsScroll

		-- Right Detail Panel
		local rightPanel = Instance.new("Frame")
		rightPanel.Name = "RightPanel"
		rightPanel.Size = UDim2.new(1, -218, 1, 0)
		rightPanel.Position = UDim2.new(0, 218, 0, 0)
		rightPanel.BackgroundColor3 = Color3.fromRGB(250, 246, 238)
		rightPanel.BorderSizePixel = 0
		rightPanel.ZIndex = 63
		rightPanel.Parent = bodyArea

		local rpCorner = Instance.new("UICorner")
		rpCorner.CornerRadius = UDim.new(0, 6)
		rpCorner.Parent = rightPanel

		local rpStroke = Instance.new("UIStroke")
		rpStroke.Color = THEME.PanelBorder
		rpStroke.Thickness = 1
		rpStroke.Parent = rightPanel

		local rightScroll = Instance.new("ScrollingFrame")
		rightScroll.Name = "RightScroll"
		rightScroll.Size = UDim2.new(1, -12, 1, -12)
		rightScroll.Position = UDim2.new(0, 6, 0, 6)
		rightScroll.BackgroundTransparency = 1
		rightScroll.BorderSizePixel = 0
		rightScroll.ScrollBarThickness = 4
		rightScroll.ScrollBarImageColor3 = Color3.fromRGB(180, 170, 155)
		rightScroll.AutomaticCanvasSize = Enum.AutomaticSize.Y
		rightScroll.ScrollingDirection = Enum.ScrollingDirection.Y
		rightScroll.CanvasSize = UDim2.new(0, 0, 0, 0)
		rightScroll.ZIndex = 64
		rightScroll.Parent = rightPanel

		local rsLayout = Instance.new("UIListLayout")
		rsLayout.Padding = UDim.new(0, 10)
		rsLayout.SortOrder = Enum.SortOrder.LayoutOrder
		rsLayout.Parent = rightScroll

		local selectedCatId = "GLOBAL"
		local categoryBtnMap = {}

		local function isCategoryActive(catDef)
			if catDef.IsGlobal then
				return true
			end
			local r = HUB.Config.autoLockEquipRules and HUB.Config.autoLockEquipRules[catDef.Id]
			return r and r.enabled == true
		end

		refreshAllBadges = function()
			for _, def in ipairs(CATEGORY_DEFS) do
				local entry = categoryBtnMap[def.Id]
				if entry then
					local active = isCategoryActive(def)
					if def.IsGlobal then
						entry.Badge.Text = "[MAIN]"
						entry.Badge.TextColor3 = Color3.fromRGB(240, 190, 60)
					elseif active then
						entry.Badge.Text = "[ON]"
						entry.Badge.TextColor3 = Color3.fromRGB(40, 220, 100)
					else
						entry.Badge.Text = "[OFF]"
						entry.Badge.TextColor3 = Color3.fromRGB(150, 150, 150)
					end

					local isSelected = (selectedCatId == def.Id)
					if isSelected then
						entry.Button.BackgroundColor3 = THEME.TabActive
						entry.Name.TextColor3 = Color3.fromRGB(255, 255, 255)
					else
						entry.Button.BackgroundColor3 = Color3.fromRGB(246, 240, 228)
						entry.Name.TextColor3 = THEME.TextDark
					end
				end
			end
		end

		renderDetail = function(catDef)
			currentCatDef = catDef
			clearConns(detailConns)
			clearConns(cardsConns)

			for _, child in ipairs(rightScroll:GetChildren()) do
				if child ~= rsLayout then
					child:Destroy()
				end
			end

			if catDef.IsGlobal then
				-- Global Settings (Tiers & Stars)
				local gHeader = Instance.new("Frame")
				gHeader.Name = "GlobalHeader"
				gHeader.LayoutOrder = 1
				gHeader.Size = UDim2.new(1, 0, 0, 52)
				gHeader.BackgroundColor3 = THEME.SubHeaderNavy
				gHeader.BorderSizePixel = 0
				gHeader.ZIndex = 65
				gHeader.Parent = rightScroll

				local ghCorner = Instance.new("UICorner")
				ghCorner.CornerRadius = UDim.new(0, 6)
				ghCorner.Parent = gHeader

				local ghIcon = Instance.new("ImageLabel")
				ghIcon.Name = "Icon"
				ghIcon.Size = UDim2.new(0, 32, 0, 32)
				ghIcon.Position = UDim2.new(0, 10, 0.5, -16)
				ghIcon.BackgroundTransparency = 1
				ghIcon.Image = "rbxassetid://127066642314924"
				ghIcon.ImageColor3 = Color3.fromRGB(255, 215, 0)
				ghIcon.ZIndex = 66
				ghIcon.Parent = gHeader

				local ghTitle = Instance.new("TextLabel")
				ghTitle.Name = "Title"
				ghTitle.Size = UDim2.new(1, -54, 0, 20)
				ghTitle.Position = UDim2.new(0, 48, 0, 6)
				ghTitle.BackgroundTransparency = 1
				ghTitle.Text = "⭐ เลือกล็อคตามระดับเกรดและระดับดาว (สากล)"
				ghTitle.TextColor3 = Color3.fromRGB(255, 255, 255)
				ghTitle.TextSize = 13
				ghTitle.TextXAlignment = Enum.TextXAlignment.Left
				applyFont(ghTitle, true)
				ghTitle.ZIndex = 66
				ghTitle.Parent = gHeader

				local ghSub = Instance.new("TextLabel")
				ghSub.Name = "Sub"
				ghSub.Size = UDim2.new(1, -54, 0, 16)
				ghSub.Position = UDim2.new(0, 48, 0, 26)
				ghSub.BackgroundTransparency = 1
				ghSub.Text = "ไล่ตรวจตามลำดับ: 1.เกรด → 2.ดาว → 3.Tier → 4.เซ็ต ก่อนส่งต่อไปกรองในแท็บย่อยตามประเภท"
				ghSub.TextColor3 = THEME.TextAmber
				ghSub.TextSize = 11
				ghSub.TextXAlignment = Enum.TextXAlignment.Left
				applyFont(ghSub, false)
				ghSub.ZIndex = 66
				ghSub.Parent = gHeader

				-- Section 1: Tierlist Grades
				local tSec = Instance.new("Frame")
				tSec.Name = "TierSection"
				tSec.LayoutOrder = 2
				tSec.Size = UDim2.new(1, 0, 0, 68)
				tSec.BackgroundColor3 = Color3.fromRGB(242, 236, 222)
				tSec.BorderSizePixel = 0
				tSec.ZIndex = 65
				tSec.Parent = rightScroll
				local tsCorner = Instance.new("UICorner")
				tsCorner.CornerRadius = UDim.new(0, 6)
				tsCorner.Parent = tSec

				local tTitle = Instance.new("TextLabel")
				tTitle.Name = "Title"
				tTitle.Size = UDim2.new(1, -16, 0, 18)
				tTitle.Position = UDim2.new(0, 8, 0, 6)
				tTitle.BackgroundTransparency = 1
				tTitle.Text = "เลือกระดับเกรด Tierlist ที่ต้องการล็อค (คลิกเพื่อสลับ):"
				tTitle.TextColor3 = THEME.TextDark
				tTitle.TextSize = 12
				tTitle.TextXAlignment = Enum.TextXAlignment.Left
				applyFont(tTitle, true)
				tTitle.ZIndex = 66
				tTitle.Parent = tSec

				local tRow = Instance.new("Frame")
				tRow.Name = "TierRow"
				tRow.Size = UDim2.new(1, -16, 0, 28)
				tRow.Position = UDim2.new(0, 8, 0, 28)
				tRow.BackgroundTransparency = 1
				tRow.ZIndex = 66
				tRow.Parent = tSec

				local trLayout = Instance.new("UIListLayout")
				trLayout.FillDirection = Enum.FillDirection.Horizontal
				trLayout.Padding = UDim.new(0, 6)
				trLayout.SortOrder = Enum.SortOrder.LayoutOrder
				trLayout.Parent = tRow

				local tiers = { "F", "D", "C", "B", "A", "S", "SS" }
				local tierColors = {
					SS = Color3.fromRGB(220, 40, 40),
					S  = Color3.fromRGB(230, 120, 20),
					A  = Color3.fromRGB(160, 60, 210),
					B  = Color3.fromRGB(40, 120, 230),
					C  = Color3.fromRGB(40, 180, 80),
					D  = Color3.fromRGB(140, 140, 140),
					F  = Color3.fromRGB(90, 90, 90)
				}

				for idx, t in ipairs(tiers) do
					local b = Instance.new("TextButton")
					b.Name = "Btn_" .. t
					b.LayoutOrder = idx
					b.Size = UDim2.new(0, 48, 0, 26)
					b.BorderSizePixel = 0
					b.Text = t
					b.TextSize = 13
					b.TextColor3 = Color3.fromRGB(255, 255, 255)
					applyFont(b, true)
					b.ZIndex = 67
					b.Parent = tRow

					local bc = Instance.new("UICorner")
					bc.CornerRadius = UDim.new(0, 4)
					bc.Parent = b

					local bs = Instance.new("UIStroke")
					bs.Thickness = 1.2
					bs.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
					bs.Parent = b

					b.TextStrokeTransparency = 1

					local function refreshTierBtn()
						local active = (HUB.Config.autoLockTiers and HUB.Config.autoLockTiers[t] == true)
						b.TextColor3 = Color3.fromRGB(255, 255, 255)
						b.TextStrokeTransparency = 1
						if active then
							b.BackgroundColor3 = tierColors[t] or THEME.BtnGreen
							bs.Color = tierColors[t] or THEME.BtnGreen
						else
							b.BackgroundColor3 = Color3.fromRGB(25, 30, 45)
							bs.Color = Color3.fromRGB(50, 60, 80)
						end
					end
					refreshTierBtn()

					table.insert(detailConns, b.MouseButton1Click:Connect(function()
						if not HUB.Config.autoLockTiers then HUB.Config.autoLockTiers = {} end
						HUB.Config.autoLockTiers[t] = not HUB.Config.autoLockTiers[t]
						refreshTierBtn()
						if HUB.RefreshQuickAutoLockCard then HUB.RefreshQuickAutoLockCard() end
						if HUB.Config.autoSave then saveConfig() end
						if HUB.Config.autoLock and HUB.RunAutoLockCheck then task.spawn(HUB.RunAutoLockCheck) end
					end))
				end

				-- Section 2: Star Ratings
				local sSec = Instance.new("Frame")
				sSec.Name = "StarSection"
				sSec.LayoutOrder = 3
				sSec.Size = UDim2.new(1, 0, 0, 72)
				sSec.BackgroundColor3 = Color3.fromRGB(242, 236, 222)
				sSec.BorderSizePixel = 0
				sSec.ZIndex = 65
				sSec.Parent = rightScroll
				local ssCorner = Instance.new("UICorner")
				ssCorner.CornerRadius = UDim.new(0, 6)
				ssCorner.Parent = sSec

				local sTitle = Instance.new("TextLabel")
				sTitle.Name = "Title"
				sTitle.Size = UDim2.new(1, -16, 0, 18)
				sTitle.Position = UDim2.new(0, 8, 0, 6)
				sTitle.BackgroundTransparency = 1
				sTitle.Text = "เลือกระดับดาวที่ต้องการล็อค (คลิกเพื่อสลับ):"
				sTitle.TextColor3 = THEME.TextDark
				sTitle.TextSize = 12
				sTitle.TextXAlignment = Enum.TextXAlignment.Left
				applyFont(sTitle, true)
				sTitle.ZIndex = 66
				sTitle.Parent = sSec

				local sRow = Instance.new("Frame")
				sRow.Name = "StarRow"
				sRow.Size = UDim2.new(1, -16, 0, 28)
				sRow.Position = UDim2.new(0, 8, 0, 28)
				sRow.BackgroundTransparency = 1
				sRow.ZIndex = 66
				sRow.Parent = sSec

				local srLayout = Instance.new("UIListLayout")
				srLayout.FillDirection = Enum.FillDirection.Horizontal
				srLayout.Padding = UDim.new(0, 8)
				srLayout.SortOrder = Enum.SortOrder.LayoutOrder
				srLayout.Parent = sRow

				local starDefs = {
					{ Key = "Silver",  Label = "ดาวเงิน", StarColor = Color3.fromRGB(240, 248, 255), ActiveBg = Color3.fromRGB(70, 85, 115),  ActiveStroke = Color3.fromRGB(70, 85, 115) },
					{ Key = "Gold",    Label = "ดาวทอง", StarColor = Color3.fromRGB(255, 215, 0),   ActiveBg = Color3.fromRGB(160, 115, 20), ActiveStroke = Color3.fromRGB(160, 115, 20) },
					{ Key = "Rainbow", Label = "ดาวรุ้ง", StarColor = Color3.fromRGB(255, 255, 255), ActiveBg = Color3.fromRGB(120, 50, 145), ActiveStroke = Color3.fromRGB(120, 50, 145), Rainbow = true },
				}

				for idx, sDef in ipairs(starDefs) do
					local b = Instance.new("TextButton")
					b.Name = "Btn_Star_" .. sDef.Key
					b.LayoutOrder = idx
					b.Size = UDim2.new(0, 110, 0, 28)
					b.BorderSizePixel = 0
					b.Text = ""
					b.AutoButtonColor = false
					b.ZIndex = 67
					b.Parent = sRow

					local bc = Instance.new("UICorner")
					bc.CornerRadius = UDim.new(0, 4)
					bc.Parent = b

					local bs = Instance.new("UIStroke")
					bs.Thickness = 1.2
					bs.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
					bs.Parent = b

					local starIcon = Instance.new("ImageLabel")
					starIcon.Name = "StarIcon"
					starIcon.Size = UDim2.fromOffset(18, 18)
					starIcon.Position = UDim2.new(0, 8, 0.5, -9)
					starIcon.BackgroundTransparency = 1
					starIcon.Image = "rbxassetid://127066642314924"
					starIcon.ImageColor3 = sDef.StarColor
					starIcon.ZIndex = 68
					starIcon.Parent = b

					if sDef.Rainbow then
						local starGrad = Instance.new("UIGradient")
						starGrad.Color = ColorSequence.new({
							ColorSequenceKeypoint.new(0.00, Color3.fromRGB(255, 70, 70)),
							ColorSequenceKeypoint.new(0.20, Color3.fromRGB(255, 165, 30)),
							ColorSequenceKeypoint.new(0.40, Color3.fromRGB(255, 235, 40)),
							ColorSequenceKeypoint.new(0.60, Color3.fromRGB(40, 230, 90)),
							ColorSequenceKeypoint.new(0.80, Color3.fromRGB(40, 160, 255)),
							ColorSequenceKeypoint.new(1.00, Color3.fromRGB(180, 70, 240)),
						})
						starGrad.Rotation = 45
						starGrad.Parent = starIcon
					end

					local txtLbl = Instance.new("TextLabel")
					txtLbl.Name = "BtnText"
					txtLbl.Size = UDim2.new(1, -32, 1, 0)
					txtLbl.Position = UDim2.new(0, 30, 0, 0)
					txtLbl.BackgroundTransparency = 1
					txtLbl.Text = sDef.Label
					txtLbl.TextColor3 = Color3.fromRGB(255, 255, 255)
					txtLbl.TextStrokeTransparency = 1
					txtLbl.TextSize = 12
					txtLbl.TextXAlignment = Enum.TextXAlignment.Center
					applyFont(txtLbl, true)
					txtLbl.ZIndex = 68
					txtLbl.Parent = b

					local function refreshStarBtn()
						local active = (HUB.Config.autoLockStars and HUB.Config.autoLockStars[sDef.Key] == true)
						txtLbl.TextColor3 = Color3.fromRGB(255, 255, 255)
						txtLbl.TextStrokeTransparency = 1
						if active then
							b.BackgroundColor3 = sDef.ActiveBg
							bs.Color = sDef.ActiveStroke
						else
							b.BackgroundColor3 = Color3.fromRGB(25, 30, 45)
							bs.Color = Color3.fromRGB(50, 60, 80)
						end
					end
					refreshStarBtn()

					table.insert(detailConns, b.MouseButton1Click:Connect(function()
						if not HUB.Config.autoLockStars then HUB.Config.autoLockStars = {} end
						HUB.Config.autoLockStars[sDef.Key] = not HUB.Config.autoLockStars[sDef.Key]
						refreshStarBtn()
						if HUB.RefreshQuickAutoLockCard then HUB.RefreshQuickAutoLockCard() end
						if HUB.Config.autoSave then saveConfig() end
						if HUB.Config.autoLock and HUB.RunAutoLockCheck then task.spawn(HUB.RunAutoLockCheck) end
					end))
				end

				-- Section 3: Game Tiers (Tier I - VI: ขาว, เขียว, ฟ้า, ม่วง, ทอง, แดง)
				local gtSec = Instance.new("Frame")
				gtSec.Name = "GameTierSection"
				gtSec.LayoutOrder = 4
				gtSec.Size = UDim2.new(1, 0, 0, 72)
				gtSec.BackgroundColor3 = Color3.fromRGB(242, 236, 222)
				gtSec.BorderSizePixel = 0
				gtSec.ZIndex = 65
				gtSec.Parent = rightScroll
				local gtCorner = Instance.new("UICorner")
				gtCorner.CornerRadius = UDim.new(0, 6)
				gtCorner.Parent = gtSec

				local gtTitle = Instance.new("TextLabel")
				gtTitle.Name = "Title"
				gtTitle.Size = UDim2.new(1, -16, 0, 18)
				gtTitle.Position = UDim2.new(0, 8, 0, 6)
				gtTitle.BackgroundTransparency = 1
				gtTitle.Text = "เลือกระดับ Tier ในเกมที่ต้องการล็อค (ขาว/เขียว/ฟ้า/ม่วง/ทอง/แดง):"
				gtTitle.TextColor3 = THEME.TextDark
				gtTitle.TextSize = 12
				gtTitle.TextXAlignment = Enum.TextXAlignment.Left
				applyFont(gtTitle, true)
				gtTitle.ZIndex = 66
				gtTitle.Parent = gtSec

				local gtRow = Instance.new("Frame")
				gtRow.Name = "GameTierRow"
				gtRow.Size = UDim2.new(1, -16, 0, 28)
				gtRow.Position = UDim2.new(0, 8, 0, 28)
				gtRow.BackgroundTransparency = 1
				gtRow.ZIndex = 66
				gtRow.Parent = gtSec

				local gtrLayout = Instance.new("UIListLayout")
				gtrLayout.FillDirection = Enum.FillDirection.Horizontal
				gtrLayout.Padding = UDim.new(0, 6)
				gtrLayout.SortOrder = Enum.SortOrder.LayoutOrder
				gtrLayout.Parent = gtRow

				local gameTierDefs = {
					{ Tier = 1, Label = "I (ขาว)",   Color = Color3.fromRGB(120, 128, 142) },
					{ Tier = 2, Label = "II (เขียว)", Color = Color3.fromRGB(47, 143, 62) },
					{ Tier = 3, Label = "III (ฟ้า)",  Color = Color3.fromRGB(42, 111, 214) },
					{ Tier = 4, Label = "IV (ม่วง)", Color = Color3.fromRGB(122, 69, 201) },
					{ Tier = 5, Label = "V (ทอง)",  Color = Color3.fromRGB(217, 120, 26) },
					{ Tier = 6, Label = "VI (แดง)",  Color = Color3.fromRGB(201, 42, 54) },
				}

				for idx, gtDef in ipairs(gameTierDefs) do
					local b = Instance.new("TextButton")
					b.Name = "Btn_GameTier_" .. gtDef.Tier
					b.LayoutOrder = idx
					b.Size = UDim2.new(0, 66, 0, 26)
					b.BorderSizePixel = 0
					b.Text = gtDef.Label
					b.TextSize = 11
					b.TextColor3 = Color3.fromRGB(255, 255, 255)
					applyFont(b, true)
					b.ZIndex = 67
					b.Parent = gtRow

					local bc = Instance.new("UICorner")
					bc.CornerRadius = UDim.new(0, 4)
					bc.Parent = b

					local bs = Instance.new("UIStroke")
					bs.Thickness = 1.2
					bs.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
					bs.Parent = b

					local function refreshGameTierBtn()
						local active = (HUB.Config.autoLockGameTiers and (HUB.Config.autoLockGameTiers[gtDef.Tier] == true or HUB.Config.autoLockGameTiers[tostring(gtDef.Tier)] == true))
						b.TextColor3 = Color3.fromRGB(255, 255, 255)
						b.TextStrokeTransparency = 1
						if active then
							b.BackgroundColor3 = gtDef.Color
							bs.Color = gtDef.Color
						else
							b.BackgroundColor3 = Color3.fromRGB(25, 30, 45)
							b.TextColor3 = Color3.fromRGB(150, 160, 175)
							bs.Color = Color3.fromRGB(50, 60, 80)
						end
					end
					refreshGameTierBtn()

					table.insert(detailConns, b.MouseButton1Click:Connect(function()
						if not HUB.Config.autoLockGameTiers then HUB.Config.autoLockGameTiers = {} end
						local cur = (HUB.Config.autoLockGameTiers[gtDef.Tier] == true or HUB.Config.autoLockGameTiers[tostring(gtDef.Tier)] == true)
						HUB.Config.autoLockGameTiers[gtDef.Tier] = not cur
						HUB.Config.autoLockGameTiers[tostring(gtDef.Tier)] = nil
						refreshGameTierBtn()
						if HUB.Config.autoSave then saveConfig() end
						if HUB.Config.autoLock and HUB.RunAutoLockCheck then task.spawn(HUB.RunAutoLockCheck) end
					end))
				end

				-- Section 4: Equipment Sets (เซ็ตอุปกรณ์: warrior, archmage, guardian, gale, luckystar, azurestar, blackstar, bloodlord, none)
				local setSec = Instance.new("Frame")
				setSec.Name = "SetSection"
				setSec.LayoutOrder = 5
				setSec.Size = UDim2.new(1, 0, 0, 162)
				setSec.BackgroundColor3 = Color3.fromRGB(242, 236, 222)
				setSec.BorderSizePixel = 0
				setSec.ZIndex = 65
				setSec.Parent = rightScroll
				local setCorner = Instance.new("UICorner")
				setCorner.CornerRadius = UDim.new(0, 6)
				setCorner.Parent = setSec

				local setTitle = Instance.new("TextLabel")
				setTitle.Name = "Title"
				setTitle.Size = UDim2.new(1, -16, 0, 18)
				setTitle.Position = UDim2.new(0, 8, 0, 6)
				setTitle.BackgroundTransparency = 1
				setTitle.Text = "เลือกเซ็ตอุปกรณ์ที่ต้องการล็อค (คลิกเพื่อสลับ):"
				setTitle.TextColor3 = THEME.TextDark
				setTitle.TextSize = 12
				setTitle.TextXAlignment = Enum.TextXAlignment.Left
				applyFont(setTitle, true)
				setTitle.ZIndex = 66
				setTitle.Parent = setSec

				local setGrid = Instance.new("Frame")
				setGrid.Name = "SetGrid"
				setGrid.Size = UDim2.new(1, -16, 0, 126)
				setGrid.Position = UDim2.new(0, 8, 0, 28)
				setGrid.BackgroundTransparency = 1
				setGrid.ZIndex = 66
				setGrid.Parent = setSec

				local sgLayout = Instance.new("UIGridLayout")
				sgLayout.CellSize = UDim2.new(0, 132, 0, 25)
				sgLayout.CellPadding = UDim2.new(0, 6, 0, 6)
				sgLayout.SortOrder = Enum.SortOrder.LayoutOrder
				sgLayout.Parent = setGrid

				local setDefs = {
					{ Key = "all",        Label = "🌟 ทุกเซ็ต (All)",          Color = Color3.fromRGB(180, 130, 20) },
					{ Key = "warrior",    Label = "⚔️ Warrior (ATK)",         Color = Color3.fromRGB(185, 45, 45) },
					{ Key = "archmage",   Label = "🪄 Archmage (MATK)",       Color = Color3.fromRGB(125, 55, 190) },
					{ Key = "guardian",   Label = "🛡️ Guardian (DEF)",        Color = Color3.fromRGB(35, 105, 185) },
					{ Key = "gale",       Label = "💨 Gale (ASPD)",           Color = Color3.fromRGB(30, 140, 125) },
					{ Key = "luckystar",  Label = "🍀 Lucky Star (CRIT)",     Color = Color3.fromRGB(40, 150, 60) },
					{ Key = "azurestar",  Label = "✨ Azure Star (Cast)",     Color = Color3.fromRGB(35, 125, 200) },
					{ Key = "blackstar",  Label = "🎯 Black Star (Pierce)",   Color = Color3.fromRGB(70, 88, 118), StrokeColor = Color3.fromRGB(165, 195, 235) },
					{ Key = "bloodlord",  Label = "🩸 Blood Lord (Life)",     Color = Color3.fromRGB(150, 25, 45) },
					{ Key = "none",       Label = "💍 อาวุธ/แหวน (ไม่มีเซ็ต)", Color = Color3.fromRGB(95, 85, 115) },
				}

				local setRefreshFns = {}
				local function refreshAllSetButtons()
					for _, fn in ipairs(setRefreshFns) do
						fn()
					end
				end

				for idx, sDef in ipairs(setDefs) do
					local b = Instance.new("TextButton")
					b.Name = "Btn_Set_" .. sDef.Key
					b.LayoutOrder = idx
					b.BorderSizePixel = 0
					b.Text = sDef.Label
					b.TextSize = 10.5
					b.TextColor3 = Color3.fromRGB(255, 255, 255)
					applyFont(b, true)
					b.ZIndex = 67
					b.Parent = setGrid

					local bc = Instance.new("UICorner")
					bc.CornerRadius = UDim.new(0, 4)
					bc.Parent = b

					local bs = Instance.new("UIStroke")
					bs.Thickness = 1.2
					bs.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
					bs.Parent = b

					local function refreshSetBtn()
						local setsConf = HUB.Config.autoLockSets or {}
						local active = (setsConf[sDef.Key] == true)
						b.TextStrokeTransparency = 1
						if active then
							b.BackgroundColor3 = sDef.Color
							bs.Color = sDef.StrokeColor or sDef.Color
							b.TextColor3 = Color3.fromRGB(255, 255, 255)
						else
							b.BackgroundColor3 = Color3.fromRGB(25, 30, 45)
							b.TextColor3 = Color3.fromRGB(150, 160, 175)
							bs.Color = Color3.fromRGB(50, 60, 80)
						end
					end
					table.insert(setRefreshFns, refreshSetBtn)
					refreshSetBtn()

					table.insert(detailConns, b.MouseButton1Click:Connect(function()
						if not HUB.Config.autoLockSets then HUB.Config.autoLockSets = {} end
						local setsConf = HUB.Config.autoLockSets
						if sDef.Key == "all" then
							local newAll = not (setsConf.all == true)
							for _, def in ipairs(setDefs) do
								setsConf[def.Key] = newAll
							end
						else
							setsConf[sDef.Key] = not (setsConf[sDef.Key] == true)
							local allActive = true
							for _, def in ipairs(setDefs) do
								if def.Key ~= "all" and setsConf[def.Key] ~= true then
									allActive = false
									break
								end
							end
							setsConf.all = allActive
						end
						refreshAllSetButtons()
						if HUB.Config.autoSave then saveConfig() end
						if HUB.Config.autoLock and HUB.RunAutoLockCheck then task.spawn(HUB.RunAutoLockCheck) end
					end))
				end

			else
				-- Equipment Category Specific Rules
				if not HUB.Config.autoLockEquipRules then HUB.Config.autoLockEquipRules = {} end
				if not HUB.Config.autoLockEquipRules[catDef.Id] then
					HUB.Config.autoLockEquipRules[catDef.Id] = {
						enabled = false,
						wantedSpecials = {},
						specialStats = {},
						forbidden = {}
					}
				end
				local rule = HUB.Config.autoLockEquipRules[catDef.Id]
				if type(rule.wantedSpecials) ~= "table" then
					rule.wantedSpecials = {}
					-- Migration from v9.16 rule.special
					if type(rule.special) == "table" then
						for k, v in pairs(rule.special) do
							if v == true then rule.wantedSpecials[k] = true end
						end
					end
				end
				rule.special = nil
				if type(rule.specialStats) ~= "table" then rule.specialStats = {} end
				if type(rule.forbidden) ~= "table" then rule.forbidden = {} end

				-- Header Banner
				local eHeader = Instance.new("Frame")
				eHeader.Name = "EquipHeader"
				eHeader.LayoutOrder = 1
				eHeader.Size = UDim2.new(1, 0, 0, 56)
				eHeader.BackgroundColor3 = THEME.DarkNavy
				eHeader.BorderSizePixel = 0
				eHeader.ZIndex = 65
				eHeader.Parent = rightScroll

				local ehCorner = Instance.new("UICorner")
				ehCorner.CornerRadius = UDim.new(0, 6)
				ehCorner.Parent = eHeader

				local ehIcon = Instance.new("ImageLabel")
				ehIcon.Name = "SampleIcon"
				ehIcon.Size = UDim2.new(0, 40, 0, 40)
				ehIcon.Position = UDim2.new(0, 8, 0.5, -20)
				ehIcon.BackgroundTransparency = 1
				applyGameIcon(ehIcon, catDef.SampleKey, catDef.FallbackIcon)
				ehIcon.ZIndex = 66
				ehIcon.Parent = eHeader

				local ehTitle = Instance.new("TextLabel")
				ehTitle.Name = "Title"
				ehTitle.Size = UDim2.new(1, -190, 0, 20)
				ehTitle.Position = UDim2.new(0, 54, 0, 8)
				ehTitle.BackgroundTransparency = 1
				ehTitle.Text = catDef.Name
				ehTitle.TextColor3 = Color3.fromRGB(255, 255, 255)
				ehTitle.TextSize = 13
				ehTitle.TextXAlignment = Enum.TextXAlignment.Left
				applyFont(ehTitle, true)
				ehTitle.ZIndex = 66
				ehTitle.Parent = eHeader

				local ehSub = Instance.new("TextLabel")
				ehSub.Name = "Sub"
				ehSub.Size = UDim2.new(1, -190, 0, 16)
				ehSub.Position = UDim2.new(0, 54, 0, 28)
				ehSub.BackgroundTransparency = 1
				ehSub.Text = catDef.Sub
				ehSub.TextColor3 = THEME.TextAmber
				ehSub.TextSize = 11
				ehSub.TextXAlignment = Enum.TextXAlignment.Left
				applyFont(ehSub, false)
				ehSub.ZIndex = 66
				ehSub.Parent = eHeader

				local enableBtn = Instance.new("TextButton")
				enableBtn.Name = "EnableBtn"
				enableBtn.Size = UDim2.new(0, 128, 0, 32)
				enableBtn.Position = UDim2.new(1, -136, 0.5, -16)
				enableBtn.BorderSizePixel = 0
				applyFont(enableBtn, true)
				enableBtn.TextSize = 11
				enableBtn.ZIndex = 67
				enableBtn.Parent = eHeader

				local ebCorner = Instance.new("UICorner")
				ebCorner.CornerRadius = UDim.new(0, 4)
				ebCorner.Parent = enableBtn

				local ebStroke = Instance.new("UIStroke")
				ebStroke.Thickness = 1.2
				ebStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
				ebStroke.Parent = enableBtn

				local function refreshEnableBtn()
					local en = (rule.enabled == true)
					enableBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
					enableBtn.TextStrokeTransparency = 1
					if en then
						enableBtn.BackgroundColor3 = THEME.BtnGreen
						ebStroke.Color = THEME.BtnGreen
						enableBtn.Text = "✔ เปิดใช้งานเงื่อนไข"
					else
						enableBtn.BackgroundColor3 = Color3.fromRGB(25, 30, 45)
						ebStroke.Color = Color3.fromRGB(50, 60, 80)
						enableBtn.Text = "✖ ปิดเงื่อนไขหมวดนี้"
					end
				end
				refreshEnableBtn()

				table.insert(detailConns, enableBtn.MouseButton1Click:Connect(function()
					rule.enabled = not (rule.enabled == true)
					refreshEnableBtn()
					refreshAllBadges()
					if HUB.Config.autoSave then saveConfig() end
					if HUB.Config.autoLock and HUB.RunAutoLockCheck then task.spawn(HUB.RunAutoLockCheck) end
				end))

				-- =========================================================
				-- ส่วนที่ 1 (Top Section): เลือก Special Option ที่ต้องการล็อค
				-- =========================================================
				local specSec = Instance.new("Frame")
				specSec.Name = "SpecialSection"
				specSec.LayoutOrder = 2
				specSec.Size = UDim2.new(1, 0, 0, 0)
				specSec.AutomaticSize = Enum.AutomaticSize.Y
				specSec.BackgroundColor3 = Color3.fromRGB(242, 236, 222)
				specSec.BorderSizePixel = 0
				specSec.ZIndex = 65
				specSec.Parent = rightScroll
				local spCorner = Instance.new("UICorner")
				spCorner.CornerRadius = UDim.new(0, 6)
				spCorner.Parent = specSec

				local spSecLayout = Instance.new("UIListLayout")
				spSecLayout.FillDirection = Enum.FillDirection.Vertical
				spSecLayout.Padding = UDim.new(0, 6)
				spSecLayout.SortOrder = Enum.SortOrder.LayoutOrder
				spSecLayout.Parent = specSec

				local spSecPad = Instance.new("UIPadding")
				spSecPad.PaddingTop = UDim.new(0, 6)
				spSecPad.PaddingBottom = UDim.new(0, 8)
				spSecPad.PaddingLeft = UDim.new(0, 8)
				spSecPad.PaddingRight = UDim.new(0, 8)
				spSecPad.Parent = specSec

				local specTop = Instance.new("Frame")
				specTop.Name = "TopRow"
				specTop.LayoutOrder = 1
				specTop.Size = UDim2.new(1, 0, 0, 22)
				specTop.BackgroundTransparency = 1
				specTop.ZIndex = 66
				specTop.Parent = specSec

				local specTitle = Instance.new("TextLabel")
				specTitle.Name = "Title"
				specTitle.Size = UDim2.new(1, 0, 1, 0)
				specTitle.BackgroundTransparency = 1
				specTitle.Text = "✦ 1. เลือกออปชันพิเศษที่ต้องการล็อค (Special Options):"
				specTitle.TextColor3 = Color3.fromRGB(170, 110, 15)
				specTitle.TextSize = 12
				specTitle.TextXAlignment = Enum.TextXAlignment.Left
				applyFont(specTitle, true)
				specTitle.ZIndex = 66
				specTitle.Parent = specTop

				local specPills = Instance.new("Frame")
				specPills.Name = "Pills"
				specPills.LayoutOrder = 2
				specPills.Size = UDim2.new(1, 0, 0, 0)
				specPills.AutomaticSize = Enum.AutomaticSize.Y
				specPills.BackgroundTransparency = 1
				specPills.ZIndex = 66
				specPills.Parent = specSec

				local spLayout = Instance.new("UIGridLayout")
				spLayout.CellSize = UDim2.new(0, 104, 0, 24)
				spLayout.CellPadding = UDim2.new(0, 6, 0, 4)
				spLayout.SortOrder = Enum.SortOrder.LayoutOrder
				spLayout.Parent = specPills

				-- Container ด้านล่าง สำหรับการ์ดตั้งค่าสเตตัสสุ่มแยกราย Special Option
				local cardsHeader = Instance.new("Frame")
				cardsHeader.Name = "CardsHeader"
				cardsHeader.LayoutOrder = 3
				cardsHeader.Size = UDim2.new(1, 0, 0, 22)
				cardsHeader.BackgroundTransparency = 1
				cardsHeader.ZIndex = 65
				cardsHeader.Parent = rightScroll

				local chTitle = Instance.new("TextLabel")
				chTitle.Name = "Title"
				chTitle.Size = UDim2.new(1, 0, 1, 0)
				chTitle.BackgroundTransparency = 1
				chTitle.Text = "⚙️ 2. กำหนดสเตตัสสุ่มเฉพาะของแต่ละออปชันที่เลือก:"
				chTitle.TextColor3 = THEME.TextDark
				chTitle.TextSize = 12
				chTitle.TextXAlignment = Enum.TextXAlignment.Left
				applyFont(chTitle, true)
				chTitle.ZIndex = 66
				chTitle.Parent = cardsHeader

				local cardsHolder = Instance.new("Frame")
				cardsHolder.Name = "CardsHolder"
				cardsHolder.LayoutOrder = 4
				cardsHolder.Size = UDim2.new(1, 0, 0, 0)
				cardsHolder.AutomaticSize = Enum.AutomaticSize.Y
				cardsHolder.BackgroundTransparency = 1
				cardsHolder.ZIndex = 65
				cardsHolder.Parent = rightScroll

				local chLayout = Instance.new("UIListLayout")
				chLayout.Padding = UDim.new(0, 8)
				chLayout.SortOrder = Enum.SortOrder.LayoutOrder
				chLayout.Parent = cardsHolder

				local rebuildCards = nil -- forward declaration

				for idx, optKey in ipairs(catDef.Specials or {}) do
					local pb = Instance.new("TextButton")
					pb.Name = "Pill_" .. optKey
					pb.LayoutOrder = idx
					pb.BorderSizePixel = 0
					pb.Text = OPTION_LABELS[optKey] or optKey
					pb.TextSize = 11
					pb.TextColor3 = Color3.fromRGB(255, 255, 255)
					pb.TextStrokeTransparency = 1
					applyFont(pb, true)
					pb.ZIndex = 67
					pb.Parent = specPills

					local pbc = Instance.new("UICorner")
					pbc.CornerRadius = UDim.new(0, 4)
					pbc.Parent = pb
					local pbs = Instance.new("UIStroke")
					pbs.Thickness = 1.2
					pbs.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
					pbs.Parent = pb

					local function refreshPill()
						local sel = (rule.wantedSpecials[optKey] == true)
						pb.TextColor3 = Color3.fromRGB(255, 255, 255)
						pb.TextStrokeTransparency = 1
						if sel then
							pb.BackgroundColor3 = Color3.fromRGB(175, 120, 20)
							pbs.Color = Color3.fromRGB(175, 120, 20)
						else
							pb.BackgroundColor3 = Color3.fromRGB(25, 30, 45)
							pbs.Color = Color3.fromRGB(50, 60, 80)
						end
					end
					refreshPill()

					table.insert(detailConns, pb.MouseButton1Click:Connect(function()
						rule.wantedSpecials[optKey] = not (rule.wantedSpecials[optKey] == true)
						refreshPill()
						if rebuildCards then rebuildCards() end
						if HUB.Config.autoSave then saveConfig() end
						if HUB.Config.autoLock and HUB.RunAutoLockCheck then task.spawn(HUB.RunAutoLockCheck) end
					end))
				end

				-- =========================================================
				-- ฟังก์ชันสร้างการ์ดสเตตัสสุ่มเฉพาะของแต่ละ Special Option ที่เลือก
				-- =========================================================
				rebuildCards = function()
					clearConns(cardsConns)

					for _, ch in ipairs(cardsHolder:GetChildren()) do
						if ch ~= chLayout then
							ch:Destroy()
						end
					end

					local activeCount = 0
					for _, optKey in ipairs(catDef.Specials or {}) do
						if rule.wantedSpecials[optKey] == true then
							activeCount = activeCount + 1
							if not rule.specialStats[optKey] then
								rule.specialStats[optKey] = {
									stats = {},
									minMatch = 1
								}
							end
							local sConf = rule.specialStats[optKey]
							if type(sConf.stats) ~= "table" then sConf.stats = {} end

							-- สร้าง Card Frame
							local cFrame = Instance.new("Frame")
							cFrame.Name = "Card_" .. optKey
							cFrame.Size = UDim2.new(1, 0, 0, 0)
							cFrame.AutomaticSize = Enum.AutomaticSize.Y
							cFrame.BackgroundColor3 = Color3.fromRGB(242, 236, 222)
							cFrame.BorderSizePixel = 0
							cFrame.ZIndex = 65
							cFrame.Parent = cardsHolder

							local cfCorner = Instance.new("UICorner")
							cfCorner.CornerRadius = UDim.new(0, 6)
							cfCorner.Parent = cFrame

							local cfStroke = Instance.new("UIStroke")
							cfStroke.Color = Color3.fromRGB(222, 214, 198)
							cfStroke.Thickness = 1
							cfStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
							cfStroke.Parent = cFrame

							local cfLayout = Instance.new("UIListLayout")
							cfLayout.FillDirection = Enum.FillDirection.Vertical
							cfLayout.Padding = UDim.new(0, 6)
							cfLayout.SortOrder = Enum.SortOrder.LayoutOrder
							cfLayout.Parent = cFrame

							local cfPad = Instance.new("UIPadding")
							cfPad.PaddingTop = UDim.new(0, 6)
							cfPad.PaddingBottom = UDim.new(0, 8)
							cfPad.PaddingLeft = UDim.new(0, 8)
							cfPad.PaddingRight = UDim.new(0, 8)
							cfPad.Parent = cFrame

							-- แถวบน: ชื่อ Special Option + Stepper
							local cTop = Instance.new("Frame")
							cTop.Name = "TopRow"
							cTop.LayoutOrder = 1
							cTop.Size = UDim2.new(1, 0, 0, 22)
							cTop.BackgroundTransparency = 1
							cTop.ZIndex = 66
							cTop.Parent = cFrame

							local cTitle = Instance.new("TextLabel")
							cTitle.Name = "Title"
							cTitle.Size = UDim2.new(0, 175, 1, 0)
							cTitle.BackgroundTransparency = 1
							cTitle.Text = "✦ " .. (OPTION_LABELS[optKey] or optKey)
							cTitle.TextColor3 = Color3.fromRGB(170, 110, 15)
							cTitle.TextSize = 12
							cTitle.TextXAlignment = Enum.TextXAlignment.Left
							applyFont(cTitle, true)
							cTitle.ZIndex = 66
							cTitle.Parent = cTop

							-- Stepper for Min Match
							local stepHolder = Instance.new("Frame")
							stepHolder.Name = "Stepper"
							stepHolder.Size = UDim2.new(1, -180, 1, 0)
							stepHolder.Position = UDim2.new(0, 180, 0, 0)
							stepHolder.BackgroundTransparency = 1
							stepHolder.ZIndex = 66
							stepHolder.Parent = cTop

							local sMinus = Instance.new("TextButton")
							sMinus.Name = "Minus"
							sMinus.Size = UDim2.new(0, 22, 1, 0)
							sMinus.BackgroundColor3 = THEME.DarkNavy
							sMinus.BorderSizePixel = 0
							sMinus.Text = "−"
							sMinus.TextColor3 = Color3.fromRGB(255, 255, 255)
							sMinus.TextStrokeTransparency = 1
							sMinus.TextSize = 13
							applyFont(sMinus, true)
							sMinus.ZIndex = 67
							sMinus.Parent = stepHolder
							local smc = Instance.new("UICorner")
							smc.CornerRadius = UDim.new(0, 4)
							smc.Parent = sMinus

							local sLabel = Instance.new("TextLabel")
							sLabel.Name = "Label"
							sLabel.Size = UDim2.new(1, -50, 1, 0)
							sLabel.Position = UDim2.new(0, 25, 0, 0)
							sLabel.BackgroundColor3 = Color3.fromRGB(226, 220, 206)
							sLabel.BorderSizePixel = 0
							sLabel.TextColor3 = THEME.TextDark
							sLabel.TextStrokeTransparency = 1
							sLabel.TextSize = 11
							applyFont(sLabel, true)
							sLabel.ZIndex = 67
							sLabel.Parent = stepHolder
							local slc = Instance.new("UICorner")
							slc.CornerRadius = UDim.new(0, 4)
							slc.Parent = sLabel

							local sPlus = Instance.new("TextButton")
							sPlus.Name = "Plus"
							sPlus.Size = UDim2.new(0, 22, 1, 0)
							sPlus.Position = UDim2.new(1, -22, 0, 0)
							sPlus.BackgroundColor3 = THEME.DarkNavy
							sPlus.BorderSizePixel = 0
							sPlus.Text = "+"
							sPlus.TextColor3 = Color3.fromRGB(255, 255, 255)
							sPlus.TextStrokeTransparency = 1
							sPlus.TextSize = 13
							applyFont(sPlus, true)
							sPlus.ZIndex = 67
							sPlus.Parent = stepHolder
							local spc = Instance.new("UICorner")
							spc.CornerRadius = UDim.new(0, 4)
							spc.Parent = sPlus

							-- แถวสเตตัสสุ่ม (Pool Pills)
							local pillsRow = Instance.new("Frame")
							pillsRow.Name = "PillsRow"
							pillsRow.LayoutOrder = 2
							pillsRow.Size = UDim2.new(1, 0, 0, 0)
							pillsRow.AutomaticSize = Enum.AutomaticSize.Y
							pillsRow.BackgroundTransparency = 1
							pillsRow.ZIndex = 66
							pillsRow.Parent = cFrame

							local prLayout = Instance.new("UIGridLayout")
							prLayout.CellSize = UDim2.new(0, 68, 0, 24)
							prLayout.CellPadding = UDim2.new(0, 6, 0, 4)
							prLayout.SortOrder = Enum.SortOrder.LayoutOrder
							prLayout.Parent = pillsRow

							-- Dynamic Hint Label
							local hintLabel = Instance.new("TextLabel")
							hintLabel.Name = "Hint"
							hintLabel.LayoutOrder = 3
							hintLabel.Size = UDim2.new(1, 0, 0, 14)
							hintLabel.BackgroundTransparency = 1
							hintLabel.TextSize = 10
							hintLabel.TextXAlignment = Enum.TextXAlignment.Left
							applyFont(hintLabel, false)
							hintLabel.ZIndex = 66
							hintLabel.Parent = cFrame

							local function refreshCard()
								local val = tonumber(sConf.minMatch) or 1
								local hasSelected = false
								for _, w in pairs(sConf.stats) do
									if w == true then hasSelected = true break end
								end

								if not hasSelected or val <= 0 then
									sLabel.Text = "ไม่กรองสเตตัส"
									hintLabel.Text = "○ ไม่ได้เลือกสเตตัส = จะล็อคทุกชิ้นที่มี " .. (OPTION_LABELS[optKey] or optKey) .. " (ไม่กรองสเตตัส)"
									hintLabel.TextColor3 = Color3.fromRGB(160, 110, 20)
								else
									sLabel.Text = string.format("ตรงอย่างน้อย %d แถว", val)
									hintLabel.Text = string.format("✔ ล็อคเมื่อมีสเตตัสที่เลือกตรงอย่างน้อย %d แถวขึ้นไป", val)
									hintLabel.TextColor3 = Color3.fromRGB(30, 140, 60)
								end
							end
							refreshCard()

							table.insert(cardsConns, sMinus.MouseButton1Click:Connect(function()
								local val = tonumber(sConf.minMatch) or 1
								val = math.clamp(val - 1, 0, 4)
								sConf.minMatch = val
								refreshCard()
								if HUB.Config.autoSave then saveConfig() end
								if HUB.Config.autoLock and HUB.RunAutoLockCheck then task.spawn(HUB.RunAutoLockCheck) end
							end))

							table.insert(cardsConns, sPlus.MouseButton1Click:Connect(function()
								local val = tonumber(sConf.minMatch) or 1
								val = math.clamp(val + 1, 0, 4)
								sConf.minMatch = val
								refreshCard()
								if HUB.Config.autoSave then saveConfig() end
								if HUB.Config.autoLock and HUB.RunAutoLockCheck then task.spawn(HUB.RunAutoLockCheck) end
							end))

							for pIdx, statKey in ipairs(catDef.Pool or {}) do
								local pb = Instance.new("TextButton")
								pb.Name = "CardPill_" .. statKey
								pb.LayoutOrder = pIdx
								pb.BorderSizePixel = 0
								pb.Text = statKey
								pb.TextSize = 12
								pb.TextColor3 = Color3.fromRGB(255, 255, 255)
								pb.TextStrokeTransparency = 1
								applyFont(pb, true)
								pb.ZIndex = 67
								pb.Parent = pillsRow

								local pbc = Instance.new("UICorner")
								pbc.CornerRadius = UDim.new(0, 4)
								pbc.Parent = pb
								local pbs = Instance.new("UIStroke")
								pbs.Thickness = 1.2
								pbs.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
								pbs.Parent = pb

								local col = STAT_COLORS[statKey] or THEME.BtnGreen

								local function refreshRandPill()
									local sel = (sConf.stats[statKey] == true)
									pb.TextColor3 = Color3.fromRGB(255, 255, 255)
									pb.TextStrokeTransparency = 1
									if sel then
										pb.BackgroundColor3 = col
										pbs.Color = col
									else
										pb.BackgroundColor3 = Color3.fromRGB(25, 30, 45)
										pbs.Color = Color3.fromRGB(50, 60, 80)
									end
								end
								refreshRandPill()

								table.insert(cardsConns, pb.MouseButton1Click:Connect(function()
									sConf.stats[statKey] = not (sConf.stats[statKey] == true)
									refreshRandPill()
									refreshCard()
									if HUB.Config.autoSave then saveConfig() end
									if HUB.Config.autoLock and HUB.RunAutoLockCheck then task.spawn(HUB.RunAutoLockCheck) end
								end))
							end
						end
					end

					if activeCount == 0 then
						local emptyBox = Instance.new("Frame")
						emptyBox.Name = "EmptyNotice"
						emptyBox.Size = UDim2.new(1, 0, 0, 44)
						emptyBox.BackgroundColor3 = Color3.fromRGB(238, 232, 218)
						emptyBox.BorderSizePixel = 0
						emptyBox.ZIndex = 65
						emptyBox.Parent = cardsHolder

						local ebCorner = Instance.new("UICorner")
						ebCorner.CornerRadius = UDim.new(0, 6)
						ebCorner.Parent = emptyBox

						local ebLbl = Instance.new("TextLabel")
						ebLbl.Name = "NoticeText"
						ebLbl.Size = UDim2.new(1, -20, 1, 0)
						ebLbl.Position = UDim2.new(0, 10, 0, 0)
						ebLbl.BackgroundTransparency = 1
						ebLbl.Text = "ℹ️ ยังไม่ได้เลือก Special Option ด้านบน (คลิกเลือกออปชันด้านบนเพื่อตั้งค่าสเตตัส)"
						ebLbl.TextColor3 = Color3.fromRGB(140, 130, 115)
						ebLbl.TextSize = 11
						applyFont(ebLbl, false)
						ebLbl.ZIndex = 66
						ebLbl.Parent = emptyBox
					end
				end
				rebuildCards()

				-- =========================================================
				-- ส่วนที่ 3 (Bottom Section): สเตตัสต้องห้ามประจำหมวด
				-- =========================================================
				local forbSec = Instance.new("Frame")
				forbSec.Name = "ForbiddenSection"
				forbSec.LayoutOrder = 5
				forbSec.Size = UDim2.new(1, 0, 0, 0)
				forbSec.AutomaticSize = Enum.AutomaticSize.Y
				forbSec.BackgroundColor3 = Color3.fromRGB(242, 236, 222)
				forbSec.BorderSizePixel = 0
				forbSec.ZIndex = 65
				forbSec.Parent = rightScroll
				local fbCorner = Instance.new("UICorner")
				fbCorner.CornerRadius = UDim.new(0, 6)
				fbCorner.Parent = forbSec

				local fbSecLayout = Instance.new("UIListLayout")
				fbSecLayout.FillDirection = Enum.FillDirection.Vertical
				fbSecLayout.Padding = UDim.new(0, 6)
				fbSecLayout.SortOrder = Enum.SortOrder.LayoutOrder
				fbSecLayout.Parent = forbSec

				local fbSecPad = Instance.new("UIPadding")
				fbSecPad.PaddingTop = UDim.new(0, 6)
				fbSecPad.PaddingBottom = UDim.new(0, 8)
				fbSecPad.PaddingLeft = UDim.new(0, 8)
				fbSecPad.PaddingRight = UDim.new(0, 8)
				fbSecPad.Parent = forbSec

				local fbTop = Instance.new("Frame")
				fbTop.Name = "TopRow"
				fbTop.LayoutOrder = 1
				fbTop.Size = UDim2.new(1, 0, 0, 22)
				fbTop.BackgroundTransparency = 1
				fbTop.ZIndex = 66
				fbTop.Parent = forbSec

				local fbTitle = Instance.new("TextLabel")
				fbTitle.Name = "Title"
				fbTitle.Size = UDim2.new(1, 0, 1, 0)
				fbTitle.BackgroundTransparency = 1
				fbTitle.Text = "⛔ 3. สเตตัสต้องห้าม (หากมีสเตตัสที่เลือก จะไม่ล็อคเด็ดขาด):"
				fbTitle.TextColor3 = Color3.fromRGB(200, 40, 40)
				fbTitle.TextSize = 12
				fbTitle.TextXAlignment = Enum.TextXAlignment.Left
				applyFont(fbTitle, true)
				fbTitle.ZIndex = 66
				fbTitle.Parent = fbTop

				local forbPills = Instance.new("Frame")
				forbPills.Name = "Pills"
				forbPills.LayoutOrder = 2
				forbPills.Size = UDim2.new(1, 0, 0, 0)
				forbPills.AutomaticSize = Enum.AutomaticSize.Y
				forbPills.BackgroundTransparency = 1
				forbPills.ZIndex = 66
				forbPills.Parent = forbSec

				local fpLayout = Instance.new("UIGridLayout")
				fpLayout.CellSize = UDim2.new(0, 68, 0, 24)
				fpLayout.CellPadding = UDim2.new(0, 6, 0, 4)
				fpLayout.SortOrder = Enum.SortOrder.LayoutOrder
				fpLayout.Parent = forbPills

				for idx, statKey in ipairs(catDef.ForbiddenCandidates or {}) do
					local pb = Instance.new("TextButton")
					pb.Name = "ForbPill_" .. statKey
					pb.LayoutOrder = idx
					pb.BorderSizePixel = 0
					pb.Text = statKey
					pb.TextSize = 12
					pb.TextColor3 = Color3.fromRGB(255, 255, 255)
					pb.TextStrokeTransparency = 1
					applyFont(pb, true)
					pb.ZIndex = 67
					pb.Parent = forbPills

					local pbc = Instance.new("UICorner")
					pbc.CornerRadius = UDim.new(0, 4)
					pbc.Parent = pb
					local pbs = Instance.new("UIStroke")
					pbs.Thickness = 1.2
					pbs.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
					pbs.Parent = pb

					local function refreshForbPill()
						local sel = (rule.forbidden[statKey] == true)
						pb.TextColor3 = Color3.fromRGB(255, 255, 255)
						pb.TextStrokeTransparency = 1
						if sel then
							pb.BackgroundColor3 = Color3.fromRGB(180, 35, 35)
							pbs.Color = Color3.fromRGB(180, 35, 35)
						else
							pb.BackgroundColor3 = Color3.fromRGB(25, 30, 45)
							pbs.Color = Color3.fromRGB(50, 60, 80)
						end
					end
					refreshForbPill()

					table.insert(detailConns, pb.MouseButton1Click:Connect(function()
						rule.forbidden[statKey] = not (rule.forbidden[statKey] == true)
						refreshForbPill()
						if HUB.Config.autoSave then saveConfig() end
						if HUB.Config.autoLock and HUB.RunAutoLockCheck then task.spawn(HUB.RunAutoLockCheck) end
					end))
				end
			end
		end

		-- Populate Left Sidebar Categories
		for idx, def in ipairs(CATEGORY_DEFS) do
			local catBtn = Instance.new("TextButton")
			catBtn.Name = "CatBtn_" .. def.Id
			catBtn.LayoutOrder = idx
			catBtn.Size = UDim2.new(1, -6, 0, 36)
			catBtn.BackgroundColor3 = Color3.fromRGB(246, 240, 228)
			catBtn.BorderSizePixel = 0
			catBtn.Text = ""
			catBtn.AutoButtonColor = false
			catBtn.ZIndex = 65
			catBtn.Parent = lsScroll

			local cbc = Instance.new("UICorner")
			cbc.CornerRadius = UDim.new(0, 4)
			cbc.Parent = catBtn

			local cbs = Instance.new("UIStroke")
			cbs.Color = THEME.PanelBorder
			cbs.Thickness = 1
			cbs.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
			cbs.Parent = catBtn

			local catIcon = Instance.new("ImageLabel")
			catIcon.Name = "Icon"
			catIcon.Size = UDim2.new(0, 26, 0, 26)
			catIcon.Position = UDim2.new(0, 5, 0.5, -13)
			catIcon.BackgroundTransparency = 1
			applyGameIcon(catIcon, def.SampleKey, def.FallbackIcon)
			catIcon.ZIndex = 66
			catIcon.Parent = catBtn

			local nameLabel = Instance.new("TextLabel")
			nameLabel.Name = "Name"
			nameLabel.Size = UDim2.new(1, -78, 1, 0)
			nameLabel.Position = UDim2.new(0, 36, 0, 0)
			nameLabel.BackgroundTransparency = 1
			nameLabel.Text = def.Name
			nameLabel.TextColor3 = THEME.TextDark
			nameLabel.TextStrokeTransparency = 1
			nameLabel.TextSize = 11
			nameLabel.TextXAlignment = Enum.TextXAlignment.Left
			nameLabel.TextTruncate = Enum.TextTruncate.AtEnd
			applyFont(nameLabel, true)
			nameLabel.ZIndex = 66
			nameLabel.Parent = catBtn

			local badge = Instance.new("TextLabel")
			badge.Name = "Badge"
			badge.Size = UDim2.new(0, 38, 1, 0)
			badge.Position = UDim2.new(1, -42, 0, 0)
			badge.BackgroundTransparency = 1
			badge.Text = "[OFF]"
			badge.TextColor3 = Color3.fromRGB(150, 150, 150)
			badge.TextStrokeTransparency = 1
			badge.TextSize = 10
			badge.TextXAlignment = Enum.TextXAlignment.Right
			applyFont(badge, true)
			badge.ZIndex = 66
			badge.Parent = catBtn

			categoryBtnMap[def.Id] = {
				Button = catBtn,
				Name = nameLabel,
				Badge = badge,
				Def = def
			}

			table.insert(modalConns, catBtn.MouseButton1Click:Connect(function()
				selectedCatId = def.Id
				refreshAllBadges()
				renderDetail(def)
			end))
		end

		refreshAllBadges()
		renderDetail(CATEGORY_DEFS[1])
	end
	HUB.OpenAutoLockModal = openAutoLockModal
	HUB.AutoLockCleanup = function()
		clearConns(cardsConns)
		clearConns(detailConns)
		clearConns(modalConns)
		if autoLockModalInstance then
			pcall(function() autoLockModalInstance:Destroy() end)
			autoLockModalInstance = nil
		end
	end

	-- ---------- 7.5.5 Card ในแท็บ Item: Auto Lock Item (คัดแยกล็อคของอัตโนมัติ) ----------
	local _, lockStatus = createCard(
		scrollItem,
		"Auto Lock Item (คัดแยกล็อคของอัตโนมัติ)",
		"ตรวจสอบของในกระเป๋าและล็อคอัตโนมัติตามเกรด/ออปชันอุปกรณ์ที่เลือก (คลิก ⚙️ เพื่อเปิดหน้าต่างตั้งค่า)",
		HUB.Config.autoLock,
		function(enabled, label)
			HUB.Config.autoLock = enabled
			if enabled then
				label.Text = "สถานะ: เปิดใช้งาน (ล็อคอัตโนมัติเมื่อได้ของใหม่)"
				if HUB.RunAutoLockCheck then task.spawn(HUB.RunAutoLockCheck) end
			else
				label.Text = "สถานะ: ปิดใช้งาน"
			end
		end,
		nil,
		function(subPanel, card, cStatus, setExpandHeight)
			if setExpandHeight then setExpandHeight(118, 198) end

			local openModalBtn = Instance.new("TextButton")
			openModalBtn.Name = "OpenModalBtn"
			openModalBtn.Size = UDim2.new(1, -16, 0, 24)
			openModalBtn.Position = UDim2.new(0, 8, 0, 4)
			openModalBtn.BackgroundColor3 = THEME.BtnOrange
			openModalBtn.BorderSizePixel = 0
			openModalBtn.Text = "⚙️ เปิดหน้าต่างตั้งค่าขั้นสูง (Auto Lock Modal)"
			openModalBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
			openModalBtn.TextSize = 11
			applyFont(openModalBtn, true)
			openModalBtn.Parent = subPanel
			local omCorner = Instance.new("UICorner")
			omCorner.CornerRadius = UDim.new(0, 4)
			omCorner.Parent = openModalBtn
			local omStroke = Instance.new("UIStroke")
			omStroke.Color = THEME.BtnOrangeStroke
			omStroke.Thickness = 1.2
			omStroke.Parent = openModalBtn
			HUB:AddConnection(openModalBtn.MouseButton1Click:Connect(openAutoLockModal))

			local subTitle = Instance.new("TextLabel")
			subTitle.Name = "SubTitle"
			subTitle.Size = UDim2.new(1, -16, 0, 14)
			subTitle.Position = UDim2.new(0, 8, 0, 32)
			subTitle.BackgroundTransparency = 1
			subTitle.Text = "เลือกเกรดที่ต้องการล็อค (คลิกปุ่มเพื่อสลับ):"
			subTitle.TextColor3 = THEME.TextSub
			subTitle.TextSize = 11
			subTitle.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(subTitle, false)
			subTitle.Parent = subPanel

			local btnRow = Instance.new("Frame")
			btnRow.Name = "TierBtnRow"
			btnRow.Size = UDim2.new(1, -16, 0, 20)
			btnRow.Position = UDim2.new(0, 8, 0, 48)
			btnRow.BackgroundTransparency = 1
			btnRow.Parent = subPanel

			local rowLayout = Instance.new("UIListLayout")
			rowLayout.SortOrder = Enum.SortOrder.LayoutOrder
			rowLayout.FillDirection = Enum.FillDirection.Horizontal
			rowLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
			rowLayout.VerticalAlignment = Enum.VerticalAlignment.Center
			rowLayout.Padding = UDim.new(0, 6)
			rowLayout.Parent = btnRow

			local tiers = { "F", "D", "C", "B", "A", "S", "SS" }
			local tierColors = {
				SS = Color3.fromRGB(220, 40, 40),
				S  = Color3.fromRGB(230, 120, 20),
				A  = Color3.fromRGB(160, 60, 210),
				B  = Color3.fromRGB(40, 120, 230),
				C  = Color3.fromRGB(40, 180, 80),
				D  = Color3.fromRGB(140, 140, 140),
				F  = Color3.fromRGB(90, 90, 90)
			}

			local quickRefreshFns = {}

			for idx, t in ipairs(tiers) do
				local b = Instance.new("TextButton")
				b.Name = "Btn_" .. t
				b.LayoutOrder = idx
				b.Size = UDim2.new(0, 36, 0, 20)
				b.BorderSizePixel = 0
				b.Text = t
				b.TextSize = 12
				b.TextColor3 = Color3.fromRGB(255, 255, 255)
				applyFont(b, true)
				b.Parent = btnRow

				local bc = Instance.new("UICorner")
				bc.CornerRadius = UDim.new(0, 4)
				bc.Parent = b

				local bs = Instance.new("UIStroke")
				bs.Thickness = 1.2
				bs.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
				bs.Parent = b

				b.TextStrokeTransparency = 1

				local function refreshTierBtn()
					local active = (HUB.Config.autoLockTiers and HUB.Config.autoLockTiers[t] == true)
					b.TextColor3 = Color3.fromRGB(255, 255, 255)
					b.TextStrokeTransparency = 1
					if active then
						b.BackgroundColor3 = tierColors[t] or THEME.BtnGreen
						bs.Color = tierColors[t] or THEME.BtnGreen
					else
						b.BackgroundColor3 = Color3.fromRGB(25, 30, 45)
						bs.Color = Color3.fromRGB(50, 60, 80)
					end
				end
				refreshTierBtn()
				table.insert(quickRefreshFns, refreshTierBtn)

				HUB:AddConnection(b.MouseButton1Click:Connect(function()
					if not HUB.Config.autoLockTiers then HUB.Config.autoLockTiers = {} end
					HUB.Config.autoLockTiers[t] = not HUB.Config.autoLockTiers[t]
					refreshTierBtn()
					if HUB.Config.autoSave then saveConfig() end
					if HUB.Config.autoLock and HUB.RunAutoLockCheck then
						task.spawn(HUB.RunAutoLockCheck)
					end
				end))
			end

			-- แถว 2: เลือกล็อคตามระดับดาว (ดาวเงิน, ดาวทอง, ดาวรุ้ง)
			local starTitle = Instance.new("TextLabel")
			starTitle.Name = "StarTitle"
			starTitle.Size = UDim2.new(1, -16, 0, 14)
			starTitle.Position = UDim2.new(0, 8, 0, 72)
			starTitle.BackgroundTransparency = 1
			starTitle.Text = "เลือกล็อคตามระดับดาว (คลิกปุ่มเพื่อสลับ):"
			starTitle.TextColor3 = THEME.TextSub
			starTitle.TextSize = 11
			starTitle.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(starTitle, false)
			starTitle.Parent = subPanel

			local starRow = Instance.new("Frame")
			starRow.Name = "StarBtnRow"
			starRow.Size = UDim2.new(1, -16, 0, 22)
			starRow.Position = UDim2.new(0, 8, 0, 88)
			starRow.BackgroundTransparency = 1
			starRow.Parent = subPanel

			local starLayout = Instance.new("UIListLayout")
			starLayout.SortOrder = Enum.SortOrder.LayoutOrder
			starLayout.FillDirection = Enum.FillDirection.Horizontal
			starLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
			starLayout.VerticalAlignment = Enum.VerticalAlignment.Center
			starLayout.Padding = UDim.new(0, 6)
			starLayout.Parent = starRow

			local starDefs = {
				{ Key = "Silver",  Label = "ดาวเงิน", StarColor = Color3.fromRGB(240, 248, 255), ActiveBg = Color3.fromRGB(70, 85, 115),  ActiveStroke = Color3.fromRGB(150, 175, 215) },
				{ Key = "Gold",    Label = "ดาวทอง", StarColor = Color3.fromRGB(255, 215, 0),   ActiveBg = Color3.fromRGB(160, 115, 20), ActiveStroke = Color3.fromRGB(220, 170, 40) },
				{ Key = "Rainbow", Label = "ดาวรุ้ง", StarColor = Color3.fromRGB(255, 255, 255), ActiveBg = Color3.fromRGB(120, 50, 145), ActiveStroke = Color3.fromRGB(200, 100, 220), Rainbow = true },
			}

			for idx, sDef in ipairs(starDefs) do
				local b = Instance.new("TextButton")
				b.Name = "Btn_Star_" .. sDef.Key
				b.LayoutOrder = idx
				b.Size = UDim2.new(0, 86, 0, 22)
				b.BorderSizePixel = 0
				b.Text = ""
				b.AutoButtonColor = false
				b.Parent = starRow

				local bc = Instance.new("UICorner")
				bc.CornerRadius = UDim.new(0, 4)
				bc.Parent = b

				local bs = Instance.new("UIStroke")
				bs.Thickness = 1.2
				bs.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
				bs.Parent = b

				local starIcon = Instance.new("ImageLabel")
				starIcon.Name = "StarIcon"
				starIcon.Size = UDim2.fromOffset(15, 15)
				starIcon.Position = UDim2.new(0, 7, 0.5, -7)
				starIcon.BackgroundTransparency = 1
				starIcon.Image = "rbxassetid://127066642314924"
				starIcon.ImageColor3 = sDef.StarColor
				starIcon.Parent = b

				if sDef.Rainbow then
					local starGrad = Instance.new("UIGradient")
					starGrad.Name = "RainbowStarGrad"
					starGrad.Color = ColorSequence.new({
						ColorSequenceKeypoint.new(0.00, Color3.fromRGB(255, 70, 70)),
						ColorSequenceKeypoint.new(0.20, Color3.fromRGB(255, 165, 30)),
						ColorSequenceKeypoint.new(0.40, Color3.fromRGB(255, 235, 40)),
						ColorSequenceKeypoint.new(0.60, Color3.fromRGB(40, 230, 90)),
						ColorSequenceKeypoint.new(0.80, Color3.fromRGB(40, 160, 255)),
						ColorSequenceKeypoint.new(1.00, Color3.fromRGB(180, 70, 240)),
					})
					starGrad.Rotation = 45
					starGrad.Parent = starIcon
				end

				local txtLbl = Instance.new("TextLabel")
				txtLbl.Name = "BtnText"
				txtLbl.Size = UDim2.new(1, -26, 1, 0)
				txtLbl.Position = UDim2.new(0, 24, 0, 0)
				txtLbl.BackgroundTransparency = 1
				txtLbl.Text = sDef.Label
				txtLbl.TextColor3 = Color3.fromRGB(255, 255, 255)
				txtLbl.TextStrokeTransparency = 1
				txtLbl.TextSize = 11
				txtLbl.TextXAlignment = Enum.TextXAlignment.Center
				applyFont(txtLbl, true)
				txtLbl.Parent = b

				local function refreshStarBtn()
					local active = (HUB.Config.autoLockStars and HUB.Config.autoLockStars[sDef.Key] == true)
					txtLbl.TextColor3 = Color3.fromRGB(255, 255, 255)
					txtLbl.TextStrokeTransparency = 1
					if active then
						b.BackgroundColor3 = sDef.ActiveBg
						bs.Color = sDef.ActiveBg
					else
						b.BackgroundColor3 = Color3.fromRGB(25, 30, 45)
						bs.Color = Color3.fromRGB(50, 60, 80)
					end
				end
				refreshStarBtn()
				table.insert(quickRefreshFns, refreshStarBtn)

				HUB:AddConnection(b.MouseButton1Click:Connect(function()
					if not HUB.Config.autoLockStars then HUB.Config.autoLockStars = {} end
					HUB.Config.autoLockStars[sDef.Key] = not HUB.Config.autoLockStars[sDef.Key]
					refreshStarBtn()
					if HUB.Config.autoSave then saveConfig() end
					if HUB.Config.autoLock and HUB.RunAutoLockCheck then
						task.spawn(HUB.RunAutoLockCheck)
					end
				end))
			end

			HUB.RefreshQuickAutoLockCard = function()
				for _, fn in ipairs(quickRefreshFns) do
					pcall(fn)
				end
			end
		end,
		openAutoLockModal
	)
	HUB.UI.LockStatusLabel = lockStatus

	-- ---------- 7.5.6 Card ในแท็บ Item: Auto Salvage (ย่อยอุปกรณ์ที่ไม่ได้ล็อคอัตโนมัติ) ----------
	local _, salvageStatus = createCard(
		scrollItem,
		"Auto Salvage (ย่อยอุปกรณ์ที่ไม่ได้ล็อค)",
		"ย่อยอุปกรณ์ Tier 1-5 ที่ไม่ได้ล็อคทันทีเมื่อกระเป๋าถึง % ที่ตั้งไว้ ทำงานได้ทุกที่ในโลก ไม่ต้องวาร์ปกลับเมือง",
		HUB.Config.autoSalvage,
		function(enabled, label)
			HUB.Config.autoSalvage = enabled
			local stats = getBagStats()
			local threshold = HUB.Config.autoSalvageThresholdPct or 85
			if enabled then
				label.Text = string.format("สถานะ: เปิดใช้งาน · ย่อยเมื่อเต็ม >= %d%% (ปัจจุบัน: %d%% [%d/%d])", threshold, stats.pct, stats.used, stats.max)
				if stats.pct >= threshold or (threshold == 100 and stats.isFull) then
					if HUB.RunAutoSalvageRoutine then task.spawn(HUB.RunAutoSalvageRoutine) end
				end
			else
				label.Text = string.format("สถานะ: ปิดใช้งาน (ความจุกระเป๋า: %d%% [%d/%d])", stats.pct, stats.used, stats.max)
			end
			if HUB.Config.autoSave then saveConfig() end
		end,
		nil,
		function(subPanel)
			local subTitle = Instance.new("TextLabel")
			subTitle.Name = "SubTitle"
			subTitle.Size = UDim2.new(1, -16, 0, 16)
			subTitle.Position = UDim2.new(0, 8, 0, 4)
			subTitle.BackgroundTransparency = 1
			subTitle.Text = "ย่อยอุปกรณ์เมื่อกระเป๋าเต็มถึง (คลิกเลือก %):"
			subTitle.TextColor3 = THEME.TextSub
			subTitle.TextSize = 11
			subTitle.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(subTitle, false)
			subTitle.Parent = subPanel

			local btnRow = Instance.new("Frame")
			btnRow.Name = "PctBtnRow"
			btnRow.Size = UDim2.new(1, -16, 0, 20)
			btnRow.Position = UDim2.new(0, 8, 0, 22)
			btnRow.BackgroundTransparency = 1
			btnRow.Parent = subPanel

			local rowLayout = Instance.new("UIListLayout")
			rowLayout.SortOrder = Enum.SortOrder.LayoutOrder
			rowLayout.FillDirection = Enum.FillDirection.Horizontal
			rowLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
			rowLayout.VerticalAlignment = Enum.VerticalAlignment.Center
			rowLayout.Padding = UDim.new(0, 5)
			rowLayout.Parent = btnRow

			local presets = { 70, 80, 85, 90, 95, 100 }
			local pctBtns = {}

			local function refreshAllSalvagePctBtns()
				local currentThresh = HUB.Config.autoSalvageThresholdPct or 85
				for val, b in pairs(pctBtns) do
					local bs = b:FindFirstChildOfClass("UIStroke")
					b.TextColor3 = Color3.fromRGB(255, 255, 255)
					if val == currentThresh then
						b.BackgroundColor3 = THEME.BtnGreen
						if bs then bs.Color = THEME.BtnGreenStroke end
					else
						b.BackgroundColor3 = Color3.fromRGB(25, 30, 45)
						if bs then bs.Color = Color3.fromRGB(50, 60, 80) end
					end
				end
				if HUB.UI.SalvageStatusLabel and HUB.Config.autoSalvage then
					local stats = getBagStats()
					HUB.UI.SalvageStatusLabel.Text = string.format("สถานะ: เปิดใช้งาน · ย่อยเมื่อเต็ม >= %d%% (ปัจจุบัน: %d%% [%d/%d])", currentThresh, stats.pct, stats.used, stats.max)
				end
			end

			for idx, val in ipairs(presets) do
				local b = Instance.new("TextButton")
				b.Name = "Btn_" .. val
				b.LayoutOrder = idx
				b.Size = UDim2.new(0, 42, 0, 20)
				b.BorderSizePixel = 0
				b.Text = val .. "%"
				b.TextSize = 11
				b.TextColor3 = Color3.fromRGB(255, 255, 255)
				applyFont(b, true)
				b.Parent = btnRow

				local bc = Instance.new("UICorner")
				bc.CornerRadius = UDim.new(0, 4)
				bc.Parent = b

				local bs = Instance.new("UIStroke")
				bs.Thickness = 1.2
				bs.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
				bs.Parent = b

				pctBtns[val] = b

				HUB:AddConnection(b.MouseButton1Click:Connect(function()
					HUB.Config.autoSalvageThresholdPct = val
					refreshAllSalvagePctBtns()
					if HUB.Config.autoSave then saveConfig() end
					if HUB.Config.autoSalvage then
						local stats = getBagStats()
						if stats.pct >= val or (val == 100 and stats.isFull) then
							if HUB.RunAutoSalvageRoutine then task.spawn(HUB.RunAutoSalvageRoutine) end
						end
					end
				end))
			end
			refreshAllSalvagePctBtns()
		end
	)
	HUB.UI.SalvageStatusLabel = salvageStatus

	-- ---------- 7.5.7 Card ในแท็บ Item: Auto Sell (วาร์ปขายขยะ & กลับมาฟาร์ม) ----------
	local _, sellStatus = createCard(
		scrollItem,
		"Auto Sell (วาร์ปขายขยะ & กลับมาฟาร์ม)",
		"วาร์ปกลับเมืองไปขายของที่ Merchant เมื่อกระเป๋าเต็มตาม % ที่ตั้งไว้ แล้ววาร์ปกลับมาฟาร์มต่ออัตโนมัติ",
		HUB.Config.autoSell,
		function(enabled, label)
			HUB.Config.autoSell = enabled
			if enabled then
				if HUB.RefreshSellStatusLabel then
					HUB.RefreshSellStatusLabel()
				else
					local stats = getBagStats()
					local threshold = HUB.Config.autoSellThresholdPct or 85
					label.Text = string.format("สถานะ: เปิดใช้งาน · ขายเมื่อเต็ม >= %d%% (ปัจจุบัน: %d%% [%d/%d])", threshold, stats.pct, stats.used, stats.max)
				end
				if HUB.IsAutoSellNeeded and HUB.IsAutoSellNeeded() then
					if HUB.RunAutoSellRoutine then task.spawn(HUB.RunAutoSellRoutine) end
				end
			else
				local stats = getBagStats()
				label.Text = string.format("สถานะ: ปิดใช้งาน (ความจุกระเป๋า: %d%% [%d/%d])", stats.pct, stats.used, stats.max)
				if HUB.CancelAutoSellRoutine then HUB.CancelAutoSellRoutine() end
			end
		end,
		nil,
		function(subPanel, card, cStatus, setExpandHeight)
			if setExpandHeight then setExpandHeight(124, 210) end

			local subTitle = Instance.new("TextLabel")
			subTitle.Name = "SubTitle"
			subTitle.Size = UDim2.new(1, -16, 0, 16)
			subTitle.Position = UDim2.new(0, 8, 0, 4)
			subTitle.BackgroundTransparency = 1
			subTitle.Text = "วาร์ปขายของเมื่อกระเป๋าเต็มถึง (คลิกเลือก %):"
			subTitle.TextColor3 = THEME.TextSub
			subTitle.TextSize = 11
			subTitle.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(subTitle, false)
			subTitle.Parent = subPanel

			local btnRow = Instance.new("Frame")
			btnRow.Name = "PctBtnRow"
			btnRow.Size = UDim2.new(1, -16, 0, 20)
			btnRow.Position = UDim2.new(0, 8, 0, 22)
			btnRow.BackgroundTransparency = 1
			btnRow.Parent = subPanel

			local rowLayout = Instance.new("UIListLayout")
			rowLayout.SortOrder = Enum.SortOrder.LayoutOrder
			rowLayout.FillDirection = Enum.FillDirection.Horizontal
			rowLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
			rowLayout.VerticalAlignment = Enum.VerticalAlignment.Center
			rowLayout.Padding = UDim.new(0, 5)
			rowLayout.Parent = btnRow

			local presets = { 70, 80, 85, 90, 95, 100 }
			local pctBtns = {}

			local function refreshAllPctBtns()
				local currentThresh = HUB.Config.autoSellThresholdPct or 85
				for val, b in pairs(pctBtns) do
					local bs = b:FindFirstChildOfClass("UIStroke")
					b.TextColor3 = Color3.fromRGB(255, 255, 255)
					if val == currentThresh then
						b.BackgroundColor3 = THEME.BtnGreen
						if bs then bs.Color = THEME.BtnGreenStroke end
					else
						b.BackgroundColor3 = Color3.fromRGB(25, 30, 45)
						if bs then bs.Color = Color3.fromRGB(50, 60, 80) end
					end
				end
				if HUB.RefreshSellStatusLabel then
					HUB.RefreshSellStatusLabel()
				end
			end

			for idx, val in ipairs(presets) do
				local b = Instance.new("TextButton")
				b.Name = "Btn_" .. val
				b.LayoutOrder = idx
				b.Size = UDim2.new(0, 42, 0, 20)
				b.BorderSizePixel = 0
				b.Text = val .. "%"
				b.TextSize = 11
				b.TextColor3 = Color3.fromRGB(255, 255, 255)
				applyFont(b, true)
				b.Parent = btnRow

				local bc = Instance.new("UICorner")
				bc.CornerRadius = UDim.new(0, 4)
				bc.Parent = b

				local bs = Instance.new("UIStroke")
				bs.Thickness = 1.2
				bs.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
				bs.Parent = b

				pctBtns[val] = b

				HUB:AddConnection(b.MouseButton1Click:Connect(function()
					HUB.Config.autoSellThresholdPct = val
					refreshAllPctBtns()
					if HUB.Config.autoSave then saveConfig() end
					if HUB.Config.autoSell and HUB.IsAutoSellNeeded and HUB.IsAutoSellNeeded() then
						if HUB.RunAutoSellRoutine then task.spawn(HUB.RunAutoSellRoutine) end
					end
				end))
			end

			-- ส่วนที่ 2: เลือกประเภทที่ต้องการขาย (ขยะ / อุปกรณ์)
			local typeTitle = Instance.new("TextLabel")
			typeTitle.Name = "TypeTitle"
			typeTitle.Size = UDim2.new(1, -16, 0, 16)
			typeTitle.Position = UDim2.new(0, 8, 0, 46)
			typeTitle.BackgroundTransparency = 1
			typeTitle.Text = "เลือกประเภทที่ต้องการขาย (คลิกเปิด/ปิด):"
			typeTitle.TextColor3 = THEME.TextSub
			typeTitle.TextSize = 11
			typeTitle.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(typeTitle, false)
			typeTitle.Parent = subPanel

			local typeBtnRow = Instance.new("Frame")
			typeBtnRow.Name = "TypeBtnRow"
			typeBtnRow.Size = UDim2.new(1, -16, 0, 22)
			typeBtnRow.Position = UDim2.new(0, 8, 0, 64)
			typeBtnRow.BackgroundTransparency = 1
			typeBtnRow.Parent = subPanel

			local typeLayout = Instance.new("UIListLayout")
			typeLayout.SortOrder = Enum.SortOrder.LayoutOrder
			typeLayout.FillDirection = Enum.FillDirection.Horizontal
			typeLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
			typeLayout.VerticalAlignment = Enum.VerticalAlignment.Center
			typeLayout.Padding = UDim.new(0, 8)
			typeLayout.Parent = typeBtnRow

			local function createTypeToggle(btnName, textOn, textOff, getConfigVal, setConfigVal)
				local b = Instance.new("TextButton")
				b.Name = btnName
				b.Size = UDim2.new(0, 126, 0, 22)
				b.BorderSizePixel = 0
				b.TextSize = 11
				applyFont(b, true)
				b.Parent = typeBtnRow

				local bc = Instance.new("UICorner")
				bc.CornerRadius = UDim.new(0, 4)
				bc.Parent = b

				local bs = Instance.new("UIStroke")
				bs.Thickness = 1.2
				bs.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
				bs.Parent = b

				local function refresh()
					local val = getConfigVal()
					if val then
						b.Text = textOn
						b.BackgroundColor3 = THEME.BtnGreen
						b.TextColor3 = Color3.fromRGB(255, 255, 255)
						bs.Color = THEME.BtnGreenStroke
					else
						b.Text = textOff
						b.BackgroundColor3 = Color3.fromRGB(25, 30, 45)
						b.TextColor3 = Color3.fromRGB(150, 160, 175)
						bs.Color = Color3.fromRGB(50, 60, 80)
					end
				end

				HUB:AddConnection(b.MouseButton1Click:Connect(function()
					local cur = getConfigVal()
					setConfigVal(not cur)
					refresh()
					if HUB.RefreshSellStatusLabel then HUB.RefreshSellStatusLabel() end
					if HUB.Config.autoSave then saveConfig() end
				end))

				refresh()
				return refresh
			end

			local refreshJunkBtn = createTypeToggle(
				"Btn_SellJunk",
				"🗑️ ขายขยะ: ON",
				"🗑️ ขายขยะ: OFF",
				function() return HUB.Config.autoSellJunk ~= false end,
				function(v) HUB.Config.autoSellJunk = v end
			)

			local refreshGearBtn = createTypeToggle(
				"Btn_SellGear",
				"⚔️ ขายอุปกรณ์: ON",
				"⚔️ ขายอุปกรณ์: OFF",
				function() return HUB.Config.autoSellGear ~= false end,
				function(v) HUB.Config.autoSellGear = v end
			)

			-- ส่วนที่ 3: ปุ่มสั่งวาร์ปไปขายที่ Merchant ทันที (Manual Action)
			local btnSellNow = Instance.new("TextButton")
			btnSellNow.Name = "Btn_SellNow"
			btnSellNow.Size = UDim2.new(1, -16, 0, 24)
			btnSellNow.Position = UDim2.new(0, 8, 0, 92)
			btnSellNow.BackgroundColor3 = Color3.fromRGB(180, 110, 25)
			btnSellNow.BorderSizePixel = 0
			btnSellNow.Text = "💰 วาร์ปไปขายที่ Merchant เดี๋ยวนี้ (Manual Sell)"
			btnSellNow.TextColor3 = Color3.fromRGB(255, 255, 255)
			btnSellNow.TextSize = 11
			applyFont(btnSellNow, true)
			btnSellNow.Parent = subPanel

			local bsnCorner = Instance.new("UICorner")
			bsnCorner.CornerRadius = UDim.new(0, 4)
			bsnCorner.Parent = btnSellNow

			local bsnStroke = Instance.new("UIStroke")
			bsnStroke.Thickness = 1.2
			bsnStroke.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
			bsnStroke.Color = Color3.fromRGB(240, 160, 40)
			bsnStroke.Parent = btnSellNow

			HUB:AddConnection(btnSellNow.MouseButton1Click:Connect(function()
				local canSell = hasSellableItems()
				if not canSell then
					if HUB.UI.SellStatusLabel then
						HUB.UI.SellStatusLabel.Text = "สถานะ: ไม่มีไอเทมที่ต้องขาย (ขยะว่าง / ไม่มีอุปกรณ์ไม่ล็อค)"
					end
					return
				end
				if HUB.RunAutoSellRoutine then
					task.spawn(function()
						HUB.RunAutoSellRoutine(true)
					end)
				end
			end))

			refreshAllPctBtns()
		end
	)
	HUB.UI.SellStatusLabel = sellStatus

	-- ---------- 7.5.8 Card ในแท็บ Combat: Auto Farm Boss (ล่าบอสอัตโนมัติ & วาร์ปกลับจุดเดิม) ----------
	local _, bossStatus = createCard(
		scrollCombat,
		"Auto Farm Boss (ล่าบอสอัตโนมัติเมื่อเกิด)",
		"ตรวจจับบอสเกิด วาร์ปเสาไปสู้ด้วย Auto Play + Smart Dodge และวาร์ปกลับจุดเดิมเมื่อเสร็จ",
		HUB.Config.autoFarmBoss,
		function(enabled, label)
			HUB.Config.autoFarmBoss = enabled
			if enabled then
				label.Text = "สถานะ: เปิดใช้งาน · สแตนด์บายรอบอสเกิด..."
				if HUB.CheckAndTriggerAutoBoss then task.spawn(HUB.CheckAndTriggerAutoBoss) end
			else
				label.Text = "สถานะ: ปิดใช้งาน"
				if HUB.CancelAutoBossRoutine then HUB.CancelAutoBossRoutine(false) end
			end
			if HUB.Config.autoSave then saveConfig() end
		end,
		nil,
		function(subPanel, card, cStatus, setExpandHeight)
			if setExpandHeight then setExpandHeight(274, 358) end

			local subTitle = Instance.new("TextLabel")
			subTitle.Name = "SubTitle"
			subTitle.Size = UDim2.new(1, -150, 0, 20)
			subTitle.Position = UDim2.new(0, 10, 0, 5)
			subTitle.BackgroundTransparency = 1
			subTitle.Text = "🎯 เลือกบอสที่ต้องการล่าเมื่อเกิด:"
			subTitle.TextColor3 = Color3.fromRGB(255, 220, 100)
			subTitle.TextSize = 12
			subTitle.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(subTitle, true)
			subTitle.Parent = subPanel

			local bossWidgets = {}

			local function refreshAllRows()
				for _, w in pairs(bossWidgets) do
					if w.refresh then w.refresh() end
				end
			end

			-- ปุ่มลัด: เลือกทั้งหมด / ล้างทั้งหมด
			local btnSelectAll = Instance.new("TextButton")
			btnSelectAll.Name = "BtnSelectAll"
			btnSelectAll.Size = UDim2.new(0, 68, 0, 20)
			btnSelectAll.Position = UDim2.new(1, -142, 0, 5)
			btnSelectAll.BackgroundColor3 = Color3.fromRGB(28, 72, 138)
			btnSelectAll.BorderSizePixel = 0
			btnSelectAll.Text = "เลือกทั้งหมด"
			btnSelectAll.TextColor3 = Color3.fromRGB(235, 245, 255)
			btnSelectAll.TextSize = 10
			applyFont(btnSelectAll, true)
			btnSelectAll.Parent = subPanel
			local bsaCorner = Instance.new("UICorner")
			bsaCorner.CornerRadius = UDim.new(0, 4)
			bsaCorner.Parent = btnSelectAll

			local btnClearAll = Instance.new("TextButton")
			btnClearAll.Name = "BtnClearAll"
			btnClearAll.Size = UDim2.new(0, 62, 0, 20)
			btnClearAll.Position = UDim2.new(1, -70, 0, 5)
			btnClearAll.BackgroundColor3 = Color3.fromRGB(68, 52, 62)
			btnClearAll.BorderSizePixel = 0
			btnClearAll.Text = "ล้างทั้งหมด"
			btnClearAll.TextColor3 = Color3.fromRGB(235, 225, 230)
			btnClearAll.TextSize = 10
			applyFont(btnClearAll, true)
			btnClearAll.Parent = subPanel
			local bcaCorner = Instance.new("UICorner")
			bcaCorner.CornerRadius = UDim.new(0, 4)
			bcaCorner.Parent = btnClearAll

			HUB:AddConnection(btnSelectAll.MouseButton1Click:Connect(function()
				if not HUB.Config.farmBossList then HUB.Config.farmBossList = {} end
				for _, bDef in ipairs(BOSS_DEFS) do
					HUB.Config.farmBossList[bDef.key] = true
				end
				refreshAllRows()
				if HUB.Config.autoSave then saveConfig() end
				if HUB.Config.autoFarmBoss and HUB.CheckAndTriggerAutoBoss then
					task.spawn(HUB.CheckAndTriggerAutoBoss)
				end
			end))

			HUB:AddConnection(btnClearAll.MouseButton1Click:Connect(function()
				if not HUB.Config.farmBossList then HUB.Config.farmBossList = {} end
				for _, bDef in ipairs(BOSS_DEFS) do
					HUB.Config.farmBossList[bDef.key] = false
				end
				refreshAllRows()
				if HUB.Config.autoSave then saveConfig() end
				if HUB.CancelAutoBossRoutine then
					HUB.CancelAutoBossRoutine(HUB.Config.autoFarmBoss == true and HUB.IsBossRoutineActive == true and not HUB.IsWorldBossRoutineActive)
				end
			end))

			for idx, bDef in ipairs(BOSS_DEFS) do
				local rowY = 29 + (idx - 1) * 32
				local row = Instance.new("Frame")
				row.Name = "Row_" .. bDef.key
				row.Size = UDim2.new(1, -16, 0, 28)
				row.Position = UDim2.new(0, 8, 0, rowY)
				row.BackgroundColor3 = Color3.fromRGB(16, 40, 96)
				row.BorderSizePixel = 0
				row.Parent = subPanel

				local rCorner = Instance.new("UICorner")
				rCorner.CornerRadius = UDim.new(0, 6)
				rCorner.Parent = row

				-- ชื่อบอสและเลเวลทางซ้าย (คลิกสลับได้ด้วย)
				local nameBtn = Instance.new("TextButton")
				nameBtn.Name = "BossNameBtn"
				nameBtn.Size = UDim2.new(1, -198, 1, 0)
				nameBtn.Position = UDim2.new(0, 10, 0, 0)
				nameBtn.BackgroundTransparency = 1
				nameBtn.BorderSizePixel = 0
				nameBtn.TextSize = 12
				nameBtn.TextXAlignment = Enum.TextXAlignment.Left
				nameBtn.TextTruncate = Enum.TextTruncate.AtEnd
				applyFont(nameBtn, true)
				nameBtn.Parent = row

				-- ป้ายแสดงสถานะสดและเวลานับถอยหลังตรงกลาง-ขวา
				local statusBadge = Instance.new("TextLabel")
				statusBadge.Name = "StatusBadge"
				statusBadge.Size = UDim2.new(0, 96, 0, 22)
				statusBadge.Position = UDim2.new(1, -188, 0, 3)
				statusBadge.BorderSizePixel = 0
				statusBadge.TextSize = 11
				statusBadge.TextColor3 = Color3.fromRGB(255, 255, 255)
				applyFont(statusBadge, true)
				statusBadge.Parent = row

				local sbCorner = Instance.new("UICorner")
				sbCorner.CornerRadius = UDim.new(0, 5)
				sbCorner.Parent = statusBadge

				-- ปุ่มสวิตช์เลือกบอส (ON / OFF มาตรฐานเดียวกับทั้ง Hub)
				local toggleBtn = Instance.new("TextButton")
				toggleBtn.Name = "ToggleBtn"
				toggleBtn.Size = UDim2.new(0, 82, 0, 22)
				toggleBtn.Position = UDim2.new(1, -86, 0, 3)
				toggleBtn.BorderSizePixel = 0
				toggleBtn.TextSize = 11
				applyFont(toggleBtn, true)
				toggleBtn.Parent = row

				local tbCorner = Instance.new("UICorner")
				tbCorner.CornerRadius = UDim.new(0, 5)
				tbCorner.Parent = toggleBtn

				local function refreshRow()
					local isSelected = (HUB.Config.farmBossList and HUB.Config.farmBossList[bDef.key] == true)
					nameBtn.Text = string.format("%s · %s", bDef.levelText, bDef.name)
					if isSelected then
						row.BackgroundColor3 = Color3.fromRGB(20, 52, 114)
						nameBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
						toggleBtn.BackgroundColor3 = THEME.BtnGreen
						toggleBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
						toggleBtn.Text = "ล่า (ON)"
					else
						row.BackgroundColor3 = Color3.fromRGB(14, 34, 84)
						nameBtn.TextColor3 = Color3.fromRGB(175, 192, 220)
						toggleBtn.BackgroundColor3 = THEME.BtnOff
						toggleBtn.TextColor3 = THEME.TextDark
						toggleBtn.Text = "ข้าม (OFF)"
					end
				end

				bossWidgets[bDef.key] = {
					def = bDef,
					row = row,
					nameBtn = nameBtn,
					btn = toggleBtn,
					badge = statusBadge,
					refresh = refreshRow,
				}

				refreshRow()

				local function onToggleBoss()
					if not HUB.Config.farmBossList then HUB.Config.farmBossList = {} end
					local isNowEnabled = not HUB.Config.farmBossList[bDef.key]
					HUB.Config.farmBossList[bDef.key] = isNowEnabled
					refreshRow()
					if HUB.Config.autoSave then saveConfig() end
					if not isNowEnabled then
						if HUB.CurrentTargetBoss == bDef.key then
							if HUB.CancelAutoBossRoutine then
								HUB.CancelAutoBossRoutine(HUB.Config.autoFarmBoss == true and HUB.IsBossRoutineActive == true and not HUB.IsWorldBossRoutineActive)
							end
						end
					elseif isNowEnabled and HUB.Config.autoFarmBoss and HUB.CheckAndTriggerAutoBoss then
						task.spawn(HUB.CheckAndTriggerAutoBoss)
					end
				end

				HUB:AddConnection(toggleBtn.MouseButton1Click:Connect(onToggleBoss))
				HUB:AddConnection(nameBtn.MouseButton1Click:Connect(onToggleBoss))
			end

			-- ส่วนที่ 2: เลือกระยะเวลารอบอสล่วงหน้า (5 วิ ถึง 60 วิ ทีละ 5 วิ — 12 ปุ่มตรงตัว)
			local sbTitle = Instance.new("TextLabel")
			sbTitle.Name = "StandbyTitle"
			sbTitle.Size = UDim2.new(1, -16, 0, 18)
			sbTitle.Position = UDim2.new(0, 8, 0, 194)
			sbTitle.BackgroundTransparency = 1
			sbTitle.Text = "⏱️ เดินทางไปรอก่อนบอสเกิด (คลิกเลือกเวลา):"
			sbTitle.TextColor3 = Color3.fromRGB(255, 220, 100)
			sbTitle.TextSize = 12
			sbTitle.TextXAlignment = Enum.TextXAlignment.Left
			applyFont(sbTitle, true)
			sbTitle.Parent = subPanel

			local standbyBtnMap = {}
			local function refreshStandbyBtns()
				local cur = HUB.Config.bossPreSpawnThreshold or 15
				for val, btn in pairs(standbyBtnMap) do
					local bs = btn:FindFirstChildOfClass("UIStroke")
					if val == cur then
						btn.BackgroundColor3 = THEME.BtnGreen
						btn.TextColor3 = Color3.fromRGB(255, 255, 255)
						if bs then bs.Color = THEME.BtnGreenStroke end
					else
						btn.BackgroundColor3 = Color3.fromRGB(25, 30, 45)
						btn.TextColor3 = Color3.fromRGB(200, 215, 235)
						if bs then bs.Color = Color3.fromRGB(50, 60, 80) end
					end
				end
			end

			local rowsData = {
				{ y = 216, vals = { 5, 10, 15, 20, 25, 30 } },
				{ y = 242, vals = { 35, 40, 45, 50, 55, 60 } },
			}

			for rIdx, rInfo in ipairs(rowsData) do
				local rFrame = Instance.new("Frame")
				rFrame.Name = "StandbyRow" .. rIdx
				rFrame.Size = UDim2.new(1, -16, 0, 22)
				rFrame.Position = UDim2.new(0, 8, 0, rInfo.y)
				rFrame.BackgroundTransparency = 1
				rFrame.Parent = subPanel

				local rLayout = Instance.new("UIListLayout")
				rLayout.FillDirection = Enum.FillDirection.Horizontal
				rLayout.HorizontalAlignment = Enum.HorizontalAlignment.Left
				rLayout.VerticalAlignment = Enum.VerticalAlignment.Center
				rLayout.SortOrder = Enum.SortOrder.LayoutOrder
				rLayout.Padding = UDim.new(0, 6)
				rLayout.Parent = rFrame

				for idx, secVal in ipairs(rInfo.vals) do
					local b = Instance.new("TextButton")
					b.Name = "Btn_" .. secVal
					b.LayoutOrder = idx
					b.Size = UDim2.new(1/6, -5, 1, 0)
					b.BorderSizePixel = 0
					b.Text = secVal .. " วิ"
					b.TextSize = 11
					b.TextColor3 = Color3.fromRGB(255, 255, 255)
					applyFont(b, true)
					b.Parent = rFrame

					local bc = Instance.new("UICorner")
					bc.CornerRadius = UDim.new(0, 4)
					bc.Parent = b

					local bs = Instance.new("UIStroke")
					bs.Thickness = 1.2
					bs.ApplyStrokeMode = Enum.ApplyStrokeMode.Border
					bs.Parent = b

					standbyBtnMap[secVal] = b

					HUB:AddConnection(b.MouseButton1Click:Connect(function()
						HUB.Config.bossPreSpawnThreshold = secVal
						refreshStandbyBtns()
						if HUB.Config.autoSave then saveConfig() end
						if HUB.Config.autoFarmBoss and HUB.CheckAndTriggerAutoBoss then
							task.spawn(HUB.CheckAndTriggerAutoBoss)
						end
					end))
				end
			end

			refreshStandbyBtns()

			local function updateBadges()
				local myLevel = LocalPlayer:GetAttribute("Level") or 1
				for _, w in pairs(bossWidgets) do
					local bDef = w.def
					if myLevel < (bDef.minLevel or 0) then
						w.badge.BackgroundColor3 = Color3.fromRGB(62, 48, 78)
						w.badge.TextColor3 = Color3.fromRGB(220, 195, 245)
						w.badge.Text = string.format("🔒 ล็อค Lv.%d", bDef.minLevel)
					else
						local alive = HUB.IsBossAlive and HUB.IsBossAlive(bDef)
						if alive then
							w.badge.BackgroundColor3 = Color3.fromRGB(24, 135, 52)
							w.badge.TextColor3 = Color3.fromRGB(255, 255, 255)
							w.badge.Text = "🟢 มีชีวิตอยู่"
						else
							local remaining = HUB.GetBossCountdown and HUB.GetBossCountdown(bDef) or 0
							if remaining > 0 then
								w.badge.BackgroundColor3 = Color3.fromRGB(165, 92, 20)
								w.badge.TextColor3 = Color3.fromRGB(255, 245, 215)
								w.badge.Text = string.format("⏳ %02d:%02d", math.floor(remaining / 60), remaining % 60)
							else
								w.badge.BackgroundColor3 = Color3.fromRGB(85, 38, 38)
								w.badge.TextColor3 = Color3.fromRGB(235, 195, 195)
								w.badge.Text = "⭕ ตายแล้ว"
							end
						end
					end
				end
			end

			task.defer(updateBadges)

			-- Live status updater loop สำหรับอัปเดตเวลานับถอยหลังของบอสทุก 1 วินาที
			task.spawn(function()
				while HUB.Alive and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN do
					task.wait(1.0)
					if subPanel and subPanel.Parent and subPanel.Visible then
						updateBadges()
					end
				end
			end)
		end
	)
	HUB.UI.BossStatusLabel = bossStatus

	-- ---------- 7.5.9 Card ในแท็บ Combat: Auto World Boss (ล่าบอสโลกอัตโนมัติ) ----------
	local _, worldBossStatus = createCard(
		scrollCombat,
		"Auto World Boss (ล่าบอสโลกอัตโนมัติ)",
		"เมื่อ World Boss เกิดจะทิ้งฟาร์ม/Auto Boss ไปกดวาร์ป (ไม่ทันจะวาร์ปเมืองเข้า Portal) ตายพากลับตีต่อจนบอสตายแล้วกลับจุดเดิม (พักในดันเจี้ยน)",
		HUB.Config.autoWorldBoss,
		function(enabled, label)
			HUB.Config.autoWorldBoss = enabled
			if enabled then
				if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then
					label.Text = "สถานะ: เปิดใช้งาน · พักชั่วคราว (อยู่ในดันเจี้ยน)"
				else
					label.Text = "สถานะ: เปิดใช้งาน · สแตนด์บายรอ World Boss เกิด..."
					if HUB.TriggerAutoWorldBoss then
						task.spawn(HUB.TriggerAutoWorldBoss)
					end
				end
			else
				label.Text = "สถานะ: ปิดใช้งาน"
				if HUB.CancelAutoWorldBossRoutine then
					HUB.CancelAutoWorldBossRoutine(false)
				end
			end
			if HUB.Config.autoSave then saveConfig() end
		end,
		nil,
		function(subPanel, _, _, setExpandHeight)
			if setExpandHeight then setExpandHeight(94, 178) end

			local infoLbl = Instance.new("TextLabel")
			infoLbl.Name = "WorldBossInfo"
			infoLbl.Size = UDim2.new(1, -16, 0, 34)
			infoLbl.Position = UDim2.new(0, 8, 0, 6)
			infoLbl.BackgroundTransparency = 1
			infoLbl.Text = "⚡ วาร์ปป๊อปอัป/เข้า Portal หน้าประตู -> ตายพากลับตีต่อจนจบ · 🏰 พักการทำงานอัตโนมัติเมื่ออยู่ในดันเจี้ยน\n🛡️ Auto Dodge ยึดตามสวิตช์หลัก · รองรับ Stormhorn (ลม) · Vesperbloom (ดิน) · Prismveil (น้ำ)"
			infoLbl.TextColor3 = Color3.fromRGB(205, 220, 240)
			infoLbl.TextSize = 11
			infoLbl.TextWrapped = true
			infoLbl.TextXAlignment = Enum.TextXAlignment.Left
			infoLbl.TextYAlignment = Enum.TextYAlignment.Top
			applyFont(infoLbl, false)
			infoLbl.Parent = subPanel

			local coatRow = Instance.new("Frame")
			coatRow.Name = "AutoElementCoatRow"
			coatRow.Size = UDim2.new(1, -16, 0, 42)
			coatRow.Position = UDim2.new(0, 8, 0, 44)
			coatRow.BackgroundColor3 = Color3.fromRGB(16, 26, 54)
			coatRow.BorderSizePixel = 0
			coatRow.Parent = subPanel
			local crCorner = Instance.new("UICorner")
			crCorner.CornerRadius = UDim.new(0, 6)
			crCorner.Parent = coatRow
			local crStroke = Instance.new("UIStroke")
			crStroke.Color = Color3.fromRGB(58, 92, 160)
			crStroke.Thickness = 1
			crStroke.Parent = coatRow

			local coatTitle = Instance.new("TextLabel")
			coatTitle.Name = "Title"
			coatTitle.Size = UDim2.new(1, -86, 0, 18)
			coatTitle.Position = UDim2.new(0, 10, 0, 4)
			coatTitle.BackgroundTransparency = 1
			coatTitle.Text = "🧪 ใช้คัมภีร์ธาตุชนะทางอัตโนมัติ (ตอนต่อสู้)"
			coatTitle.TextColor3 = Color3.fromRGB(245, 250, 255)
			coatTitle.TextSize = 12
			coatTitle.TextXAlignment = Enum.TextXAlignment.Left
			coatTitle.TextTruncate = Enum.TextTruncate.AtEnd
			applyFont(coatTitle, true)
			coatTitle.Parent = coatRow

			local coatSub = Instance.new("TextLabel")
			coatSub.Name = "Sub"
			coatSub.Size = UDim2.new(1, -86, 0, 14)
			coatSub.Position = UDim2.new(0, 10, 0, 23)
			coatSub.BackgroundTransparency = 1
			coatSub.Text = "ชนะทางอัตโนมัติ: Stormhorn→ดิน · Vesperbloom→ไฟ · Prismveil→ลม"
			coatSub.TextColor3 = Color3.fromRGB(168, 198, 235)
			coatSub.TextSize = 10
			coatSub.TextXAlignment = Enum.TextXAlignment.Left
			coatSub.TextTruncate = Enum.TextTruncate.AtEnd
			applyFont(coatSub, false)
			coatSub.Parent = coatRow

			local coatToggleBtn = Instance.new("TextButton")
			coatToggleBtn.Name = "BtnToggleWbElementCoat"
			coatToggleBtn.Size = UDim2.new(0, 66, 0, 26)
			coatToggleBtn.Position = UDim2.new(1, -74, 0.5, -13)
			coatToggleBtn.BorderSizePixel = 0
			coatToggleBtn.TextSize = 12
			applyFont(coatToggleBtn, true)
			coatToggleBtn.Parent = coatRow
			local ctCorner = Instance.new("UICorner")
			ctCorner.CornerRadius = UDim.new(0, 5)
			ctCorner.Parent = coatToggleBtn
			local ctStroke = Instance.new("UIStroke")
			ctStroke.Thickness = 1.2
			ctStroke.Parent = coatToggleBtn

			local function refreshCoatBtn()
				local active = (HUB.Config.autoWorldBossElementCoat ~= false)
				if active then
					coatToggleBtn.BackgroundColor3 = THEME.BtnGreen
					coatToggleBtn.TextColor3 = Color3.fromRGB(255, 255, 255)
					coatToggleBtn.Text = "ON"
					ctStroke.Color = THEME.BtnGreenStroke
				else
					coatToggleBtn.BackgroundColor3 = THEME.BtnOff
					coatToggleBtn.TextColor3 = THEME.TextDark
					coatToggleBtn.Text = "OFF"
					ctStroke.Color = THEME.BtnOffStroke
				end
			end
			refreshCoatBtn()

			HUB:AddConnection(coatToggleBtn.MouseButton1Click:Connect(function()
				HUB.Config.autoWorldBossElementCoat = not (HUB.Config.autoWorldBossElementCoat ~= false)
				refreshCoatBtn()
				if HUB.Config.autoSave then saveConfig() end
			end))
		end
	)
	HUB.UI.WorldBossStatusLabel = worldBossStatus

	-- ---------- 7.6 Cards ในแท็บ Settings ----------
	local _, afkStatusLabel = createCard(
		scrollSettings,
		"Anti-AFK (กันหลุด 20 นาที)",
		"รีเซ็ต idle อัตโนมัติในเบื้องหลังด้วย Silent VIM Pulse + Memory Sync ป้องกันเตะ 100%",
		HUB.Config.antiAfk,
		function(enabled, label)
			HUB.Config.antiAfk = enabled
			local idleSec = HUB.GetGroundTruthIdleSeconds and HUB.GetGroundTruthIdleSeconds() or 0
			label.Text = string.format("สถานะ: %s · รีเซ็ตแล้ว %d ครั้ง (Idle: %.1fs)", enabled and "เปิดใช้งาน" or "ปิดใช้งาน", HUB.Stats.afkCount, idleSec)
		end
	)
	HUB.UI.AfkStatusLabel = afkStatusLabel

	local _, rejoinStatusLabel = createCard(
		scrollSettings,
		"Auto Rejoin (เชื่อมต่อใหม่อัตโนมัติ)",
		"ตรวจจับการตัดการเชื่อมต่อและวาร์ปกลับเข้าเซิร์ฟเวอร์ทันที",
		HUB.Config.autoRejoin,
		function(enabled, label)
			HUB.Config.autoRejoin = enabled
			label.Text = "สถานะ: " .. (enabled and "พร้อมทำงาน" or "ปิดใช้งาน")
		end
	)
	HUB.UI.RejoinStatusLabel = rejoinStatusLabel

	-- Speed Boost: เปิด/ปิด + เลือกเปอร์เซ็นต์โบนัสความเร็ว (คำนวณจากค่าฐานจริงของเกม + ซิงค์กับ SprintClient)
	local function updateSpeedBoostLabel(label)
		local targetLabel = label or HUB.UI.SpeedBoostStatusLabel
		if not targetLabel then return end
		local pct = math.clamp(tonumber(HUB.Config.speedBoostPct) or 15, 0, 30)
		local stateText = "ปิดใช้งาน"
		if HUB.Config.speedBoostOn == true then
			if HUB.IsSpeedBoostFrozen == true then
				stateText = "พักชั่วคราว (แช่แข็ง)"
			else
				stateText = "เปิดใช้งาน"
			end
		end
		local wsText = ""
		if HUB.ComputeTrueNormalWalkSpeed then
			local base = HUB.ComputeTrueNormalWalkSpeed()
			if base and base > 0 then
				if HUB.Config.speedBoostOn == true then
					wsText = string.format(" · เป้า %.1f WS", base * (1 + pct / 100))
				else
					wsText = string.format(" · ปกติ %.1f WS", base)
				end
			end
		end
		targetLabel.Text = string.format("สถานะ: %s · โบนัส %d%%%s", stateText, pct, wsText)
	end
	HUB.UpdateSpeedBoostLabel = updateSpeedBoostLabel

	local _, speedBoostStatus = createCard(
			scrollSettings,
			"Speed Boost (วิ่งเร็วขึ้นตามค่าที่เซิร์ฟเวอร์อนุญาต)",
			"เพิ่มความเร็วเดินและสปรินต์จากค่าฐานจริงของเกมตามเปอร์เซ็นต์ที่เลือก (ปลด/คืนค่าอัตโนมัติทันที)",
			HUB.Config.speedBoostOn == true,
			function(enabled, label)
				HUB.Config.speedBoostOn = (enabled == true)
				updateSpeedBoostLabel(label)
				if HUB.ApplySpeedBoostNow then
					HUB.ApplySpeedBoostNow(true)
				end
			end,
			nil,
			function(subPanel, card, cStatus, setExpandHeight)
				setExpandHeight(64, 148)

				local lblPct = Instance.new("TextLabel")
				lblPct.Size = UDim2.new(1, -20, 0, 22)
				lblPct.Position = UDim2.new(0, 10, 0, 4)
				lblPct.BackgroundTransparency = 1
				lblPct.Text = "📈 โบนัสความเร็ว (เลือกเปอร์เซ็นต์):"
				lblPct.TextColor3 = Color3.fromRGB(255, 220, 100)
				lblPct.TextSize = 12
				lblPct.TextXAlignment = Enum.TextXAlignment.Left
				applyFont(lblPct, true)
				lblPct.Parent = subPanel

				local pctBtns = {}
				local function refreshPctBtns()
					local cur = math.clamp(tonumber(HUB.Config.speedBoostPct) or 15, 0, 30)
					for _, item in ipairs(pctBtns) do
						local on = (item.pct == cur)
						if on then
							item.btn.BackgroundColor3 = THEME.BtnGreen
							item.btn.TextColor3 = Color3.fromRGB(255, 255, 255)
							item.btn.Text = "✓ " .. tostring(item.pct) .. "%"
						else
							item.btn.BackgroundColor3 = THEME.BtnOff
							item.btn.TextColor3 = THEME.TextDark
							item.btn.Text = tostring(item.pct) .. "%"
						end
					end
				end

				for i, pct in ipairs({ 5, 10, 15, 20, 25, 30 }) do
					local b = Instance.new("TextButton")
					b.Size = UDim2.new(1 / 6, -6, 0, 26)
					b.Position = UDim2.new((i - 1) / 6, 3, 0, 32)
					b.BorderSizePixel = 0
					applyFont(b, true)
					b.TextSize = 11
					b.Parent = subPanel
					local bCorner = Instance.new("UICorner")
					bCorner.CornerRadius = UDim.new(0, 6)
					bCorner.Parent = b
					pctBtns[i] = { btn = b, pct = pct }
					HUB:AddConnection(b.MouseButton1Click:Connect(function()
						HUB.Config.speedBoostPct = pct
						refreshPctBtns()
						updateSpeedBoostLabel(cStatus)
						if HUB.Config.autoSave then saveConfig() end
						if HUB.ApplySpeedBoostNow then
							HUB.ApplySpeedBoostNow(true)
						end
					end))
				end
				refreshPctBtns()
				HUB.RefreshSpeedBoostPctBtns = refreshPctBtns
			end
		)
		HUB.UI.SpeedBoostStatusLabel = speedBoostStatus
		updateSpeedBoostLabel(speedBoostStatus)

	local _, fpsBoostStatusLabel = createCard(
		scrollSettings,
		"🚀 FPS Boost & Anti-Leak (แก้เกมแลค/แรมรั่ว)",
		"ตัดวงจร UiThemeClient รั่วบน UI ชั่วคราว + ปิด LootFly/ลดเอฟเฟกต์ (ปิดเพื่อคืนค่าเดิม)",
		HUB.Config.fpsBoost == true,
		function(enabled, label)
			HUB.Config.fpsBoost = (enabled == true)
			if HUB.SetFpsBoost then
				HUB.SetFpsBoost(enabled == true)
			else
				if enabled then
					label.Text = "สถานะ: เปิดใช้งาน"
				else
					label.Text = "สถานะ: ปิดใช้งาน"
				end
			end
			if HUB.Config.autoSave then
				saveConfig()
			end
		end
	)
	HUB.UI.FpsBoostStatusLabel = fpsBoostStatusLabel
	if HUB.Config.fpsBoost == true then
		fpsBoostStatusLabel.Text = "สถานะ: เปิดใช้งาน · กำลังเริ่มต้น..."
	else
		fpsBoostStatusLabel.Text = "สถานะ: ปิดใช้งาน"
	end

	local _, saveStatusLabel = createCard(
		scrollSettings,
		"Auto Save (บันทึกค่าลงไฟล์ JSON)",
		"บันทึกและโหลดค่าการตั้งค่าจาก workspace อัตโนมัติทุกรอบ",
		HUB.Config.autoSave,
		function(enabled, label)
			HUB.Config.autoSave = enabled
			if enabled then
				saveConfig()
				label.Text = "สถานะ: บันทึกล่าสุด " .. os.date("%H:%M:%S")
			end
		end
	)
	HUB.UI.SaveStatusLabel = saveStatusLabel

	-- ---------- 7.7 กลไกการย่อ/ขยายหน้าต่าง ----------
	local function setMinimized(minimized)
		if minimized then
			mainWindow.Visible = false
			floatHolder.Visible = true
		else
			floatHolder.Visible = false
			contentArea.Visible = true
			if leftBody and leftBody.Parent then leftBody.Parent.Visible = true end
			if rightBody and rightBody.Parent then rightBody.Parent.Visible = true end
			leftBody.Visible = true
			rightBody.Visible = true
			mainWindow.Visible = true
		end
	end
	HUB.SetMinimized = setMinimized
	HUB.UI.MainWindow = mainWindow
	HUB.UI.ScrollCombat = scrollCombat
	HUB.UI.ScrollItem = scrollItem
	HUB.UI.ScrollFarm = scrollCombat
	HUB.UI.ScrollSettings = scrollSettings

	HUB:AddConnection(minBtn.MouseButton1Click:Connect(function()
		setMinimized(true)
	end))

	HUB:AddConnection(closeBtn.MouseButton1Click:Connect(function()
		setMinimized(true)
	end))

	-- ---------- 7.8 Dragging System (พร้อมบันทึกตำแหน่งไอคอนอัตโนมัติ) ----------
	local function makeDraggable(handle, frame, onDragEnd)
		local dragging = false
		local dragStart, startPos = nil, nil
		local dragDistance = 0

		HUB:AddConnection(handle.InputBegan:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				dragging = true
				dragStart = UIS:GetMouseLocation()
				startPos = frame.Position
				dragDistance = 0
			end
		end))

		HUB:AddConnection(UIS.InputChanged:Connect(function(input)
			if dragging and (input.UserInputType == Enum.UserInputType.MouseMovement or input.UserInputType == Enum.UserInputType.Touch) then
				local currentMouse = UIS:GetMouseLocation()
				local delta = currentMouse - dragStart
				dragDistance = delta.Magnitude
				frame.Position = UDim2.new(
					startPos.X.Scale,
					startPos.X.Offset + delta.X,
					startPos.Y.Scale,
					startPos.Y.Offset + delta.Y
				)
			end
		end))

		local function endDrag()
			if dragging then
				dragging = false
				if onDragEnd then onDragEnd(frame.Position) end
			end
		end

		HUB:AddConnection(handle.InputEnded:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				endDrag()
			end
		end))
		HUB:AddConnection(UIS.InputEnded:Connect(function(input)
			if input.UserInputType == Enum.UserInputType.MouseButton1 or input.UserInputType == Enum.UserInputType.Touch then
				endDrag()
			end
		end))

		return function() return dragDistance end
	end

	makeDraggable(dragHandle, mainWindow)
	
	local getFloatDragDist = makeDraggable(floatHit, floatHolder, function(newPos)
		local cam = workspace.CurrentCamera
		local vp = cam and cam.ViewportSize or Vector2.new(1280, 720)
		local clampedX = math.clamp(newPos.X.Scale * vp.X + newPos.X.Offset, 0, vp.X - 38)
		local clampedY = math.clamp(newPos.Y.Scale * vp.Y + newPos.Y.Offset, 0, vp.Y - 38)
		local safePos = {
			ScaleX = 0,
			OffsetX = math.floor(clampedX),
			ScaleY = 0,
			OffsetY = math.floor(clampedY),
		}
		floatHolder.Position = UDim2.new(0, safePos.OffsetX, 0, safePos.OffsetY)
		HUB.Config.iconPos = safePos
		if HUB.Config.autoSave then
			saveConfig()
		end
	end)

	HUB:AddConnection(floatHit.MouseButton1Click:Connect(function()
		if getFloatDragDist() < 5 then
			setMinimized(false)
		end
	end))

	HUB:AddConnection(UIS.InputBegan:Connect(function(input, processed)
		if processed then return end
		if input.KeyCode == Enum.KeyCode.RightControl or input.KeyCode == Enum.KeyCode.Insert then
			if mainWindow.Visible then
				setMinimized(true)
			else
				setMinimized(false)
			end
		end
	end))

	-- บังคับเปิดหน้าต่างหลักตรงกลางหน้าจอเสมอเมื่อเริ่มต้น Execute สคริปต์
	setMinimized(false)
end

-- ===== 8. (Removed hookfunction on RemoteFunction.InvokeServer to prevent C-Closure corruption & crash on Rejoin) =====

-- ===== 9. Farm Automation Background Workers (Ground-Truth Verified) =====

local function getDetectRadius()
	local botJsonStr = LocalPlayer:GetAttribute("BotJson")
	if type(botJsonStr) == "string" then
		local ok, data = pcall(HttpService.JSONDecode, HttpService, botJsonStr)
		if ok and type(data) == "table" and type(data.Radius) == "number" and data.Radius > 0 then
			return data.Radius
		end
	end
	return 70 -- ระยะเริ่มต้นอิงตามระบบฟาร์มของเกม
end

local _lastMinibossCheck = 0
local _cachedMinibossCount = 0

local function countActiveMinibosses(farmRadius)
	local now = os.clock()
	if now - _lastMinibossCheck < 0.8 then
		return _cachedMinibossCount
	end
	_lastMinibossCheck = now

	local char = LocalPlayer.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not root then return _cachedMinibossCount end

	local count = 0
	local monsters = CollectionService:GetTagged("Monster")
	local myUserId = LocalPlayer.UserId

	for _, m in ipairs(monsters) do
		if m:IsA("Model") and m.Parent then
			local isMini = m:GetAttribute("IsMiniBoss") == true
			local isBoss = m:GetAttribute("IsBoss") == true
			local monsterId = tostring(m:GetAttribute("MonsterId") or "")
			local isBossType = isMini or isBoss or monsterId:sub(1, 5) == "boss_" or monsterId:sub(1, 8) == "bigboss_"

			if isBossType then
				local hum = m:FindFirstChildOfClass("Humanoid")
				local hp = tonumber(m:GetAttribute("HP")) or (hum and hum.Health) or 0
				if hp > 0 then
					local mPos = m.PrimaryPart and m.PrimaryPart.Position or (m:GetPivot() and m:GetPivot().Position)
					if mPos then
						local dist = (mPos - root.Position).Magnitude
						local threat = m:GetAttribute("ThreatUserId")
						local isMyThreat = (threat == myUserId)
						if isMyThreat or dist <= (farmRadius or 70) then
							count = count + 1
						end
					end
				end
			end
		end
	end
	_cachedMinibossCount = count
	return count
end

-- ตรวจสอบว่าผู้เล่นกำลังกดปุ่มเคลื่อนที่เอง (Manual Player Input: WASD / Arrows) หรือไม่
local function isPlayerManualInput()
	if UIS:GetFocusedTextBox() ~= nil then return false end
	return UIS:IsKeyDown(Enum.KeyCode.W)
		or UIS:IsKeyDown(Enum.KeyCode.A)
		or UIS:IsKeyDown(Enum.KeyCode.S)
		or UIS:IsKeyDown(Enum.KeyCode.D)
		or UIS:IsKeyDown(Enum.KeyCode.Up)
		or UIS:IsKeyDown(Enum.KeyCode.Down)
		or UIS:IsKeyDown(Enum.KeyCode.Left)
		or UIS:IsKeyDown(Enum.KeyCode.Right)
end

-- ควบคุมระบบวิ่ง (Sprint & Stamina) แท้ของเกมผ่าน LumiSprintLock
local function setSprinting(enabled)
	if HUB.BrazierSprintHold and enabled ~= true then return end
	pcall(function()
		LocalPlayer:SetAttribute("LumiSprintLock", enabled == true)
	end)
end

-- ตรวจสอบว่าระบบ Auto Attack ของตัวเกมเปิดใช้งานอยู่หรือไม่ (Ground-Truth จาก LumiAuto.AutoButton.C4On / AutoOn)
local function isGameAutoActive()
	return HUB.IsGameAutoActive()
end

-- ตรวจสอบว่าระบบ HomeWarp กำลังทำงานอยู่หรือไม่ (Ground-Truth)
local function isHomeWarpActive()
	return (HUB.IsHomeWarpActive and HUB.IsHomeWarpActive()) == true
end

-- ตรวจสอบว่าตัวละครกำลังมีมอนสเตอร์เป้าหมายและกำลังต่อสู้อยู่จริงหรือไม่
local function isPlayerInActiveCombat()
	local curTarget = LocalPlayer:FindFirstChild("CurrentTarget")
	local target = curTarget and curTarget.Value
	if target and target.Parent and (CollectionService:HasTag(target, "Monster") or target:GetAttribute("HP") ~= nil) then
		local hp = tonumber(target:GetAttribute("HP")) or 0
		return hp > 0
	end
	return false
end

-- ตรวจสอบว่ามีมอนสเตอร์ที่มีชีวิตอยู่ในรัศมีที่กำหนดหรือไม่ (ค่าเริ่มต้น 40 studs)
local function isMonsterWithinRadius(radius)
	if HUB.IsMonsterWithinRadius then
		return HUB.IsMonsterWithinRadius(radius or 40)
	end

	-- Guard: หากอยู่ในเมือง ให้คืนค่า false ทันที (ในเมืองไม่มีมอนสเตอร์ป่าเด็ดขาด มีเฉพาะ TrainingDummy)
	if HUB.IsInTown and HUB.IsInTown() then
		return false
	end

	local char = LocalPlayer.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not root then return false end

	radius = radius or 40
	local monsters = CollectionService:GetTagged("Monster")
	for _, m in ipairs(monsters) do
		if m:IsA("Model") and m.Parent then
			local mName = m.Name:lower()
			-- ไม่นับ TrainingDummy หรือหุ่นซ้อมในเมืองเป็นมอนสเตอร์เด็ดขาด
			if not mName:find("dummy") and not mName:find("training") and m:GetAttribute("IsDummy") ~= true then
				local hum = m:FindFirstChildOfClass("Humanoid")
				local hp = tonumber(m:GetAttribute("HP")) or (hum and hum.Health) or 0
				if hp > 0 then
					local mPos = m.PrimaryPart and m.PrimaryPart.Position or (m:GetPivot() and m:GetPivot().Position)
					if mPos then
						local mRadius = tonumber(m:GetAttribute("Radius")) or 0
						local edgeDist = math.max(0, (mPos - root.Position).Magnitude - mRadius)
						if edgeDist <= radius then
							return true
						end
					end
				end
			end
		end
	end
	return false
end

-- ค้นหามอนสเตอร์ที่มีชีวิตที่อยู่ใกล้จุดอ้างอิงที่สุด
local function findNearestLiveMonster(centerPos, maxRadius)
	if not centerPos then return nil, (1 / 0) end
	-- Guard: หากอยู่ในเมือง ให้คืนค่า nil ทันที
	if HUB.IsInTown and HUB.IsInTown() then
		return nil, (1 / 0)
	end
	local monsters = CollectionService:GetTagged("Monster")
	local bestMonster = nil
	local minD = maxRadius or 65
	for _, m in ipairs(monsters) do
		if m and m:IsA("Model") and m.Parent then
			local mName = m.Name:lower()
			if not mName:find("dummy") and not mName:find("training") then
				local hum = m:FindFirstChildOfClass("Humanoid")
				local hp = tonumber(m:GetAttribute("HP")) or (hum and hum.Health) or 0
				if hp > 0 then
					local mPos = m.PrimaryPart and m.PrimaryPart.Position or (m:GetPivot() and m:GetPivot().Position)
					if mPos then
						local dist = (mPos - centerPos).Magnitude
						if dist <= minD then
							minD = dist
							bestMonster = m
						end
					end
				end
			end
		end
	end
	return bestMonster, minD
end

-- ตรวจจับมอนสเตอร์ที่เกิด/โผล่ออกมาจากกล่องสมบัติโดยตรง (รัศมีประชิดจุดวางกล่อง <= 12.0 studs)
local function findMonsterFromBox(boxPos, maxRadius)
	if not boxPos then return nil end
	return findNearestLiveMonster(boxPos, maxRadius or 12.0)
end

-- ยิงเป้ามอนสเตอร์ให้ CombatClient ทันที 0 ms ผ่าน LumiLockTarget เพื่อข้ามคูลดาวน์ 1.5s ของเกม
local function instantResumeAutoCombat(centerPos)
	local lock = LocalPlayer:FindFirstChild("LumiLockTarget")
	if not lock or not lock:IsA("BindableEvent") then return false end
	local monster = findNearestLiveMonster(centerPos, 65)
	if monster then
		pcall(function()
			lock:Fire(monster)
		end)
		return true
	end
	return false
end

-- อัปเดต Farming Anchor: ถ้าผู้เล่นเดินไปจุดใหม่ และหยุดเดินนิ่ง ให้จำตำแหน่งใหม่เป็นจุดฟาร์ม (เฉพาะตอนเปิด Auto Play / Follow Party)
local _lastAnchorUpdate = 0
local _manualInputHoldStart = 0
local function checkManualFarmMemoryOverride(root)
	if not root then return false end
	if HUB.IsBossRoutineActive or HUB.IsWorldBossRoutineActive or HUB.IsSellingRoutineActive then
		_manualInputHoldStart = 0
		return false
	end

	local now = os.clock()
	if isPlayerManualInput() then
		if _manualInputHoldStart == 0 then
			if HUB._manualMoveInputAt and HUB._manualMoveInputAt > 0 then
				_manualInputHoldStart = HUB._manualMoveInputAt
			else
				_manualInputHoldStart = now
			end
		end
		HUB.LastManualMoveTime = now
		if (now - _manualInputHoldStart >= 0.25) or HUB.IsReturningToOrigin then
			if HUB.ClearFarmMemory then
				HUB.ClearFarmMemory("ManualMove")
			else
				HUB.OriginCFrame = nil
				HUB.OriginAutoOn = nil
				HUB.OriginFollowUserId = nil
				HUB.FarmAnchor = nil
			end
		end
		if HUB.Navigating then
			HUB.Navigating = false
			setSprinting(false)
		end
		return true
	end

	_manualInputHoldStart = 0
	HUB._manualMoveInputAt = 0
	return false
end

local function updateFarmingAnchor(root)
	if not root then return end
	-- GUARD: ห้ามบันทึกพิกัดในดันเจี้ยน, สนาม World Boss หรือในเมือง (Z > -300) เป็นจุดฟาร์มเด็ดขาด
	if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then return end
	if HUB.IsInWorldBoss and HUB.IsInWorldBoss() then return end
	if root.Position.Z > -300 then return end

	local now = os.clock()
	if isPlayerManualInput() then
		checkManualFarmMemoryOverride(root)
		return
	end

	-- Throttle update ทุก 0.5 วินาที เพื่อไม่ให้แย่งกันคำนวณซ้ำซ้อน
	if now - _lastAnchorUpdate < 0.5 then return end
	_lastAnchorUpdate = now

	-- บันทึก FarmAnchor เฉพาะเมื่อเปิด Auto Play หรือ Party Follow อยู่จริงเท่านั้น (หากปิด Auto Play แล้วห้ามแอบจำจุดฟาร์ม)
	local isAutoOrFollow = false
	if not HUB.UserDisabledAuto then
		if HUB.IsGameAutoActive and HUB.IsGameAutoActive() then
			isAutoOrFollow = true
		elseif HUB.IsFollowingParty and HUB.IsFollowingParty() then
			isAutoOrFollow = true
		end
	end
	if not isAutoOrFollow then return end

	-- หากผู้เล่นหยุดเดินเองเกิน 1.2 วินาที และไม่ได้อยู่ในโหมดนำทางหรือรูทีนบอส/ขายของ/World Boss/เดินทางกลับของ HUB
	if not HUB.Navigating and not HUB.IsBossRoutineActive and not HUB.IsSellingRoutineActive and not HUB.IsWorldBossRoutineActive and not HUB.IsReturningToOrigin and HUB.OriginCFrame == nil and (now - (HUB.LastManualMoveTime or 0) >= 1.2) then
		-- ห้ามบันทึกพิกัดหน้าเสาวาร์ป (<= 35 studs) หรือในลานบอส (<= 120 studs) ทับจุดฟาร์มเดิมเด็ดขาด
		local wpf = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("WarpPillars")
		if wpf then
			for _, p in ipairs(wpf:GetChildren()) do
				if (p:GetPivot().Position - root.Position).Magnitude <= 35.0 then
					return
				end
			end
		end
		for _, bDef in ipairs(BOSS_DEFS) do
			if (bDef.arenaPos - root.Position).Magnitude <= 120.0 then
				return
			end
		end
		if not HUB.FarmAnchor or (HUB.FarmAnchor - root.Position).Magnitude > 25 then
			HUB.FarmAnchor = root.Position
		end
	end
end

-- =========================================================================
-- Central Pathfinding Navigation Engine (Smart Navigation Engine v9.8)
-- ป้องกันเดินติดขอบเหว (Barrier_Sky), ซุ้มฟักทองจุดเกิด (EventBooth) และตรวจจับความเร็วจริงคำนวณทางใหม่ทันที
-- =========================================================================
local function snapToGround(pos, fallbackY)
	local rp = RaycastParams.new()
	rp.FilterType = Enum.RaycastFilterType.Exclude
	local char = LocalPlayer.Character
	if char then rp.FilterDescendantsInstances = {char} end
	local hit = workspace:Raycast(pos + Vector3.new(0, 6, 0), Vector3.new(0, -32, 0), rp)
	if hit and hit.Instance and hit.Instance.CanCollide then
		return Vector3.new(pos.X, hit.Position.Y + 2.5, pos.Z)
	end
	return Vector3.new(pos.X, fallbackY or pos.Y, pos.Z)
end

local function getWhiskerAvoidance(curPos, moveDir)
	if moveDir.Magnitude < 0.1 then return Vector3.zero end
	local rp = RaycastParams.new()
	rp.FilterType = Enum.RaycastFilterType.Exclude
	local char = LocalPlayer.Character
	if char then rp.FilterDescendantsInstances = {char} end

	local fRay = workspace:Raycast(curPos + Vector3.new(0, 0.5, 0), moveDir.Unit * 4.2, rp)
	if not fRay then return Vector3.zero end

	local leftDir = (CFrame.Angles(0, math.rad(45), 0):VectorToWorldSpace(moveDir.Unit)).Unit
	local rightDir = (CFrame.Angles(0, math.rad(-45), 0):VectorToWorldSpace(moveDir.Unit)).Unit
	local lRay = workspace:Raycast(curPos + Vector3.new(0, 0.5, 0), leftDir * 4.2, rp)
	local rRay = workspace:Raycast(curPos + Vector3.new(0, 0.5, 0), rightDir * 4.2, rp)

	if not lRay and rRay then
		return leftDir
	elseif not rRay and lRay then
		return rightDir
	elseif not lRay and not rRay then
		return leftDir
	end
	return Vector3.zero
end

local function navigatePath(goalPos, options)
	options = options or {}
	local stopDist = options.stopDistance or 4.0
	local timeout = options.timeout or 30.0
	local shouldAbort = options.shouldAbort
	local customReached = options.customReached
	local sprint = (options.sprint ~= false)
	local emulatePlayerMove = (options.emulatePlayerMove == true)

	local char = LocalPlayer.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not root or not hum or hum.Health <= 0 then return false end

	HUB.Navigating = true
	if sprint then setSprinting(true) end

	-- Simulated Player Movement (สำหรับจุดที่ต้องการจำลองทิศทางการเดินผ่าน RenderStep)
	local MANUAL_MOVE_BIND = "HuntingTogetherHub_SimulatedManualMove"
	local activeMoveDir = Vector3.zero
	local isManualMoveBound = false

	local function ensureManualMoveBound()
		if not isManualMoveBound then
			isManualMoveBound = true
			pcall(RunService.BindToRenderStep, RunService, MANUAL_MOVE_BIND, Enum.RenderPriority.Input.Value + 2, function()
				if activeMoveDir and activeMoveDir.Magnitude > 0.1 then
					local ch = LocalPlayer.Character
					local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
					local h = ch and ch:FindFirstChildOfClass("Humanoid")
					if h and h.Health > 0 and hrp and not hrp.Anchored and h.WalkSpeed > 0.01 then
						h:Move(activeMoveDir, false)
					end
				end
			end)
		end
	end

	local function cleanupManualMove()
		if isManualMoveBound then
			isManualMoveBound = false
			pcall(RunService.UnbindFromRenderStep, RunService, MANUAL_MOVE_BIND)
		end
		activeMoveDir = Vector3.zero
	end

	-- v9.74: HUB.CancelNavigation() เพิ่มค่า NavCancelSerial ⇒ การเดินทุกตัวที่เริ่มก่อนหน้านั้นหยุดทันที
	local myCancelSerial = HUB.NavCancelSerial or 0
	local function checkAbort()
		if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return true end
		if (HUB.NavCancelSerial or 0) ~= myCancelSerial then return true end
		if isPlayerManualInput() then return true end
		if shouldAbort and shouldAbort() then return true end
		char = LocalPlayer.Character
		root = char and char:FindFirstChild("HumanoidRootPart")
		hum = char and char:FindFirstChildOfClass("Humanoid")
		if not root or not hum or hum.Health <= 0 then return true end
		return false
	end

	local effectiveGoal = goalPos

	local function computeWaypoints(fromPos, toPos)
		local groundFrom = snapToGround(fromPos, fromPos.Y)
		local groundTo = snapToGround(toPos, toPos.Y)
		effectiveGoal = groundTo

		local function createAndRun(fP, tP)
			local path = PathfindingService:CreatePath({
				AgentRadius = 2.6,
				AgentHeight = 5.0,
				AgentCanJump = false,
				WaypointSpacing = 4.0,
			})
			local ok = pcall(function() path:ComputeAsync(fP, tP) end)
			local st = ok and path.Status
			local pts = (st == Enum.PathStatus.Success) and path:GetWaypoints() or nil
			pcall(path.Destroy, path)
			if pts and #pts > 1 then
				local list = {}
				for i = 1, #pts do
					list[i] = { Position = pts[i].Position, Action = pts[i].Action }
				end
				return list, st
			end
			return nil, st
		end

		-- ขั้นที่ 1: พยายามคำนวณเส้นทางสมบูรณ์ (Enum.PathStatus.Success เท่านั้น)
		local extracted, lastSt = createAndRun(groundFrom, groundTo)
		if extracted then return extracted end

		-- ขั้นที่ 2: Goal Sanitization (ขยับจุดเป้าหมาย 8 ทิศทางรอบด้าน 4.5 studs)
		local offsets = {
			Vector3.new(0, 0, -4.5), Vector3.new(0, 0, 4.5),
			Vector3.new(-4.5, 0, 0), Vector3.new(4.5, 0, 0),
			Vector3.new(-3.5, 0, -3.5), Vector3.new(3.5, 0, -3.5),
			Vector3.new(-3.5, 0, 3.5), Vector3.new(3.5, 0, 3.5),
		}
		for _, off in ipairs(offsets) do
			local testGoal = snapToGround(groundTo + off, groundTo.Y)
			extracted = createAndRun(groundFrom, testGoal)
			if extracted then
				effectiveGoal = testGoal
				return extracted
			end
		end

		-- ขั้นที่ 3: Start Sanitization (หากจุดเริ่มต้นชิดกำแพง/ขอบเหว ขยับจุดเริ่มต้น 4.5 studs)
		for _, off in ipairs(offsets) do
			local testStart = snapToGround(groundFrom + off, groundFrom.Y)
			extracted = createAndRun(testStart, groundTo)
			if extracted then
				return extracted
			end
		end

		-- ขั้นที่ 4: Bridge/Stairs Waypoint Check (หาบันไดและสะพานที่เชื่อมระหว่างพื้นที่ เพื่อเดินข้ามโซนผ่านบันได)
		local bf = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("BlockFields")
		if bf and math.abs(groundFrom.Z - groundTo.Z) >= 60.0 then
			local bridges = {}
			for _, field in ipairs(bf:GetChildren()) do
				local b = field:FindFirstChild("Bridge")
				if b then
					local p = b:GetPivot().Position
					if p.Z < -100 then
						table.insert(bridges, { z = p.Z, y = p.Y })
					end
				end
			end
			table.sort(bridges, function(a, b) return a.z < b.z end)

			local activePortals = { groundFrom }
			local walkingNorth = (groundFrom.Z < groundTo.Z)

			if walkingNorth then
				for _, b in ipairs(bridges) do
					if b.z > (groundFrom.Z + 25.0) and b.z < (groundTo.Z - 25.0) then
						local top = snapToGround(Vector3.new(0, b.y + 5.0, b.z), b.y)
						local bottom = snapToGround(Vector3.new(0, b.y - 15.0, b.z + 55.0), b.y)
						table.insert(activePortals, top)
						table.insert(activePortals, bottom)
					end
				end
			else
				for i = #bridges, 1, -1 do
					local b = bridges[i]
					if b.z < (groundFrom.Z - 25.0) and b.z > (groundTo.Z + 25.0) then
						local bottom = snapToGround(Vector3.new(0, b.y - 15.0, b.z + 55.0), b.y)
						local top = snapToGround(Vector3.new(0, b.y + 5.0, b.z), b.y)
						table.insert(activePortals, bottom)
						table.insert(activePortals, top)
					end
				end
			end
			table.insert(activePortals, groundTo)

			if #activePortals > 2 then
				local chainedWaypoints = {}
				for s = 1, #activePortals - 1 do
					local pA = activePortals[s]
					local pB = activePortals[s + 1]
					local segWps = createAndRun(pA, pB)
					if segWps and #segWps > 0 then
						for i = (s == 1 and 1 or 2), #segWps do
							table.insert(chainedWaypoints, segWps[i])
						end
					else
						-- Fallback บนตัวบันได/สะพาน (Linear bridge interpolation ตามแนว X = 0)
						local d = (pB - pA).Magnitude
						local steps = math.max(1, math.floor(d / 6.0))
						for step = 1, steps do
							local alpha = step / steps
							local mid = pA:Lerp(pB, alpha)
							table.insert(chainedWaypoints, { Position = mid, Action = Enum.PathWaypointAction.Walk })
						end
					end
				end

				if #chainedWaypoints > 0 then
					return chainedWaypoints
				end
			end
		end

		-- Fallback สุดท้าย: เดินตรงสู่เป้าหมาย
		return { { Position = groundTo, Action = Enum.PathWaypointAction.Walk } }
	end

	local function computeDetourWaypoints(fromPos, targetGoal, stuckPos, moveDir)
		local flatDir = Vector3.new(moveDir.X, 0, moveDir.Z)
		if flatDir.Magnitude < 0.1 then flatDir = Vector3.new(0, 0, 1) end
		flatDir = flatDir.Unit

		-- เวกเตอร์ตั้งฉาก ซ้าย / ขวา (90 องศา)
		local leftPerp = Vector3.new(-flatDir.Z, 0, flatDir.X)
		local rightPerp = Vector3.new(flatDir.Z, 0, -flatDir.X)

		-- ตรวจสอบด้วย Raycast ว่าด้านซ้ายหรือขวามีสิ่งกีดขวางน้อยกว่า (หาช่องทางโล่ง)
		local rp = RaycastParams.new()
		rp.FilterType = Enum.RaycastFilterType.Exclude
		local ch = LocalPlayer.Character
		if ch then rp.FilterDescendantsInstances = {ch} end

		local leftClearDist = 14.0
		local rightClearDist = 14.0
		local lHit = workspace:Raycast(stuckPos + Vector3.new(0, 1.5, 0), leftPerp * 14.0, rp)
		if lHit then leftClearDist = (lHit.Position - stuckPos).Magnitude end
		local rHit = workspace:Raycast(stuckPos + Vector3.new(0, 1.5, 0), rightPerp * 14.0, rp)
		if rHit then rightClearDist = (rHit.Position - stuckPos).Magnitude end

		-- เลือกด้านที่เปิดกว้างกว่า
		local chosenDir = (leftClearDist >= rightClearDist) and leftPerp or rightPerp
		local detourDist = math.max(6.0, math.min(13.0, math.max(leftClearDist, rightClearDist) - 1.5))

		-- วางจุดแวะเบี่ยง (Intermediate Detour Waypoint) ออกด้านข้างและถอยออกจากสิ่งกีดขวางเล็กน้อย
		local detourPoint = snapToGround(stuckPos + chosenDir * detourDist - flatDir * 2.5, fromPos.Y)

		-- คำนวณเส้นทาง 2 ช่วง (2-Leg Path)
		local leg1 = computeWaypoints(fromPos, detourPoint)
		local leg2 = computeWaypoints(detourPoint, targetGoal)

		if leg1 and #leg1 > 0 and leg2 and #leg2 > 0 then
			local combined = {}
			for _, wp in ipairs(leg1) do table.insert(combined, wp) end
			for i = 2, #leg2 do table.insert(combined, leg2[i]) end
			return combined, detourPoint, chosenDir
		elseif leg2 and #leg2 > 0 then
			return leg2, detourPoint, chosenDir
		end
		return computeWaypoints(fromPos, targetGoal), detourPoint, chosenDir
	end

	local waypoints = computeWaypoints(root.Position, goalPos)
	local wpIndex = (waypoints and #waypoints > 1) and 2 or 1

	local startTime = os.clock()
	local lastSampleTime = os.clock()
	local lastSamplePos = root.Position
	local stuckAccumTime = 0
	local lastStuckPos = nil
	local consecutiveStuckCount = 0
	local reached = false

	while (os.clock() - startTime < timeout) and not checkAbort() do
		local curPos = root.Position
		local distToGoal = math.min(
			Vector3.new(goalPos.X - curPos.X, 0, goalPos.Z - curPos.Z).Magnitude,
			Vector3.new(effectiveGoal.X - curPos.X, 0, effectiveGoal.Z - curPos.Z).Magnitude
		)
		if distToGoal <= stopDist or (customReached and customReached(curPos)) then
			reached = true
			break
		end

		-- เลื่อน Waypoint Index ตามระยะประชิด (รัศมี 2.6 studs ป้องกัน Corner Cutting เข้าขอบเหวหรือซุ้มฟักทอง)
		if waypoints and #waypoints > 0 then
			local curWp = waypoints[wpIndex]
			while curWp do
				local xzDist = Vector3.new(curWp.Position.X - curPos.X, 0, curWp.Position.Z - curPos.Z).Magnitude
				if xzDist < 2.6 then
					wpIndex = wpIndex + 1
					curWp = waypoints[wpIndex]
				else
					break
				end
			end
		end

		local nextTarget = (waypoints and waypoints[wpIndex] and waypoints[wpIndex].Position) or effectiveGoal
		local flatDelta = Vector3.new(nextTarget.X - curPos.X, 0, nextTarget.Z - curPos.Z)
		local moveDir = (flatDelta.Magnitude > 0.3) and flatDelta.Unit or Vector3.zero

		-- Real-time Whisker Avoidance: เบี่ยงเวกเตอร์เป้าหมายหลบสิ่งกีดขวางระดับลำตัวก่อนชน
		local whiskerOffset = getWhiskerAvoidance(curPos, moveDir)
		local steerTarget = nextTarget
		local finalDir = moveDir
		if whiskerOffset.Magnitude > 0 then
			steerTarget = nextTarget + whiskerOffset * 2.5
			local steerDelta = Vector3.new(steerTarget.X - curPos.X, 0, steerTarget.Z - curPos.Z)
			if steerDelta.Magnitude > 0.3 then
				finalDir = steerDelta.Unit
			end
		end

		local isExternallyLocked = (root.Anchored == true) or (hum.WalkSpeed <= 0.01)
		if isExternallyLocked then
			-- ถูกระบบเกมล็อคชั่วคราว (เช่น SafeLandClient / WarpLandClient): พักการนับ stuck และไม่คำนวณ Recover Tier 1-4
			if emulatePlayerMove then
				activeMoveDir = Vector3.zero
			end
			lastSamplePos = curPos
			lastSampleTime = os.clock()
			stuckAccumTime = 0
		else
			if emulatePlayerMove then
				ensureManualMoveBound()
				activeMoveDir = finalDir
			else
				hum:MoveTo(steerTarget)
			end

			-- Velocity-Based Stuck Detection: ตรวจจับการเคลื่อนที่แนวราบ XZ เทียบกับ WalkSpeed จริง
			local dt = os.clock() - lastSampleTime
			if dt >= 0.40 then
				local flatMoved = Vector3.new(curPos.X - lastSamplePos.X, 0, curPos.Z - lastSamplePos.Z).Magnitude
				local currentSpeed = hum.WalkSpeed
				if currentSpeed <= 0 then currentSpeed = 16 end
				local expectedDist = currentSpeed * dt

				if flatMoved < (expectedDist * 0.22) then
					stuckAccumTime = stuckAccumTime + dt

					if stuckAccumTime >= 0.80 then
						-- ตรวจสอบระยะห่างจากจุดติดครั้งก่อนหน้า
						if lastStuckPos and (curPos - lastStuckPos).Magnitude <= 8.5 then
							consecutiveStuckCount = consecutiveStuckCount + 1
						else
							consecutiveStuckCount = 1
							lastStuckPos = curPos
						end

						-- Tier 4: Max Retry Guard (หากติดซ้ำที่จุดเดิมเกิน 3 ครั้ง ให้ตัดจบลูปทันที เพื่อไม่ให้เกิด Ping-Pong Loop)
						if consecutiveStuckCount >= 4 then
							warn("[Hunting Together Hub] NavigatePath: ติดสิ่งกีดขวางที่พิกัดเดิมเกิน 3 ครั้ง — ตัดจบลูปตาม Max Retry Guard เพื่อป้องกันการเดินวน")
							break
						end

						local flatDir = (moveDir.Magnitude > 0.1) and moveDir.Unit or Vector3.new(0, 0, 1)
						local leftPerp = Vector3.new(-flatDir.Z, 0, flatDir.X)
						local rightPerp = Vector3.new(flatDir.Z, 0, -flatDir.X)

						-- ยิง Raycast เช็คทิศทางโล่งด้านข้าง
						local rp = RaycastParams.new()
						rp.FilterType = Enum.RaycastFilterType.Exclude
						local ch = LocalPlayer.Character
						if ch then rp.FilterDescendantsInstances = {ch} end

						local lHit = workspace:Raycast(curPos + Vector3.new(0, 1.5, 0), leftPerp * 10.0, rp)
						local rHit = workspace:Raycast(curPos + Vector3.new(0, 1.5, 0), rightPerp * 10.0, rp)
						local leftDist = lHit and (lHit.Position - curPos).Magnitude or 10.0
						local rightDist = rHit and (rHit.Position - curPos).Magnitude or 10.0
						local sideDir = (leftDist >= rightDist) and leftPerp or rightPerp

						if consecutiveStuckCount == 1 then
							-- Tier 1: ติดครั้งแรก -> Lateral Evasion (ฉากหลบออกด้านข้าง 90 องศา 6 studs ไม่ถอยหลังตรงๆ 180 องศา)
							pcall(function()
								local evadeTarget = curPos + sideDir * 6.0 - flatDir * 1.5
								if emulatePlayerMove then
									ensureManualMoveBound()
									activeMoveDir = (sideDir * 0.85 - flatDir * 0.25).Unit
								else
									hum:MoveTo(evadeTarget)
								end
								task.wait(0.25)
							end)
							char = LocalPlayer.Character
							root = char and char:FindFirstChild("HumanoidRootPart")
							if root then
								-- ข้าม Waypoint ปัจจุบันที่ติดไปยัง Waypoint ถัดไป
								if waypoints and wpIndex < #waypoints then
									wpIndex = wpIndex + 1
								end
								lastSamplePos = root.Position
								lastSampleTime = os.clock()
								stuckAccumTime = 0
							end
						else
							-- Tier 2 & 3: ติดซ้ำที่จุดเดิม (ครั้งที่ 2 หรือ 3) -> Dynamic 2-Leg Detour Pathfinding (สร้างเส้นทางอ้อมจริง)
							pcall(function()
								local evadeTarget = curPos + sideDir * 8.0 - flatDir * 3.0
								if emulatePlayerMove then
									ensureManualMoveBound()
									activeMoveDir = (sideDir * 0.85 - flatDir * 0.35).Unit
								else
									hum:MoveTo(evadeTarget)
								end
								task.wait(0.35)
							end)
							char = LocalPlayer.Character
							root = char and char:FindFirstChild("HumanoidRootPart")
							if root then
								local detourWps, detourPoint, chosenDir = computeDetourWaypoints(root.Position, goalPos, root.Position, flatDir)
								if detourWps and #detourWps > 0 then
									waypoints = detourWps
									wpIndex = (waypoints and #waypoints > 1) and 2 or 1
								else
									waypoints = computeWaypoints(root.Position, goalPos)
									wpIndex = (waypoints and #waypoints > 1) and 2 or 1
								end
								lastSamplePos = root.Position
								lastSampleTime = os.clock()
								stuckAccumTime = 0
							end
						end
					end
				else
					stuckAccumTime = math.max(0, stuckAccumTime - dt * 2)
					if (curPos - (lastStuckPos or curPos)).Magnitude > 12.0 then
						consecutiveStuckCount = 0
					end
					lastSamplePos = curPos
					lastSampleTime = os.clock()
				end
			end
		end

		task.wait(0.05)
	end

	-- Cleanup & Restore State
	if emulatePlayerMove then
		cleanupManualMove()
	end
	pcall(function()
		local c = LocalPlayer.Character
		local h = c and c:FindFirstChildOfClass("Humanoid")
		if h then
			h:Move(Vector3.zero, false)
		end
	end)
	if sprint then setSprinting(false) end
	HUB.Navigating = false

	return reached
end
HUB.NavigatePath = navigatePath
-- หยุดการเดินที่กำลังทำอยู่ทั้งหมด (ตัวที่เริ่มหลังจากเรียกฟังก์ชันนี้จะไม่ถูกกระทบ)
HUB.CancelNavigation = function()
	HUB.NavCancelSerial = (HUB.NavCancelSerial or 0) + 1
end

-- =========================================================================
-- Central Pillar Warp Synchronization Engine (Zero Silver Drain & Handshake Guaranteed)
-- =========================================================================
-- รอพื้นใต้ตัวละครโหลดเสร็จหลังวาร์ป (ไม่ยิงคำขอเข้า engine)
-- เดิมใช้ RequestStreamAroundAsync(root.Position, 3) ซึ่งซ้ำกับที่ engine โหลดรอบตัวละครให้อยู่แล้ว
-- และบางครั้งไม่คืนค่าเลย ⇒ คำขอค้างสะสมตลอดการฟาร์ม (v9.73 เลิกเรียกแล้ว)
-- คืน true เมื่อ raycast ลงไปเจอพื้นที่ชนได้ · false เมื่อหมดเวลา (ให้ทำงานต่อได้เลย)
HUB.WaitGroundReady = function(root, maxWait)
	local t0 = os.clock()
	local rp = RaycastParams.new()
	rp.FilterType = Enum.RaycastFilterType.Exclude
	while os.clock() - t0 < maxWait do
		if not root or not root.Parent then return false end
		rp.FilterDescendantsInstances = { root.Parent }
		local hit = workspace:Raycast(root.Position + Vector3.new(0, 2, 0), Vector3.new(0, -32, 0), rp)
		if hit and hit.Instance and hit.Instance.CanCollide then
			return true
		end
		task.wait(0.1)
	end
	return false
end

-- ปิดหน้าต่างของเกม (LumiPage) ให้สถานะตรงกับที่ LumiPage:SetOpen(false) ทำเอง — โดยไม่เรียกฟังก์ชันของ LumiPage
-- (วัดจริง 11/11/2026 · STRUCTURE §13)
--   · LumiPage:IsOpen() = Gui.Enabled และ SetOpen(x) return ทันทีถ้า Enabled == x
--     ⇒ ตั้ง Gui.Enabled = false อย่างเดียว ตัวนับของ PHKit ("lp_<ชื่อ>") ค้าง ⇒ PHWindowBlur เปิดค้าง (ภาพเบลอ)
--   · เรียก method ของ LumiPage (SetOpen/IsOpen) จากเธรด hub ⇒ เธรดถูกลดสิทธิ์จนกว่าจะ yield ครั้งถัดไป
--     ⇒ แตะ GUI ของ hub แล้ว error "lacking capability Plugin" (รูทีนบอสตายหลังวาร์ปทุกครั้งใน v10.01)
--   · PHKit.SetOpen ไม่ลดสิทธิ์ และ return เองถ้าสถานะตรงอยู่แล้ว (เรียกซ้ำได้)
local closeGamePage
do
	local _phKit = nil
	local function getPHKit()
		if _phKit then return _phKit end
		local shared = ReplicatedStorage:FindFirstChild("Shared")
		local mod = shared and shared:FindFirstChild("PHKit")
		if mod then
			local ok, res = pcall(require, mod)
			if ok and type(res) == "table" and type(res.SetOpen) == "function" then
				_phKit = res
			end
		end
		return _phKit
	end

	-- onlyIfStale = true: ซ่อมเฉพาะสถานะค้างจากรุ่นเก่า (Gui ปิดแล้วแต่ PHKit ยังนับว่าเปิด) ไม่ปิดหน้าต่างที่ผู้เล่นเปิดอยู่
	closeGamePage = function(guiName, onlyIfStale)
		pcall(function()
			local pg = LocalPlayer:FindFirstChild("PlayerGui")
			local gui = pg and pg:FindFirstChild(guiName)
			if gui and gui.Enabled then
				if onlyIfStale then return end
				gui.Enabled = false
			end
			local ph = getPHKit()
			if ph then
				pcall(ph.SetOpen, false, "lp_" .. guiName)
			end
			LocalPlayer:SetAttribute(guiName .. "Open", false)
		end)
	end
	HUB.CloseGamePage = closeGamePage

	task.defer(function()
		closeGamePage("HuntWarpPillar", true)
		closeGamePage("HuntDungeonSelect", true)
	end)
end

local function executePillarWarp(nearPillar, targetPillarId, shouldAbortFn)
	if not nearPillar or not targetPillarId then return false end
	local remotes = ReplicatedStorage:FindFirstChild("Remotes")
	local pillarWarp = remotes and remotes:FindFirstChild("PillarWarp")
	if not pillarWarp then return false end

	local char = LocalPlayer.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not root or not hum or hum.Health <= 0 then return false end

	local currentWarpId = nearPillar:GetAttribute("WarpId")
	local warpPillarsFolder = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("WarpPillars")
	local targetPillarModel = warpPillarsFolder and warpPillarsFolder:FindFirstChild("WarpPillar_" .. targetPillarId)

	-- 0. SAME-PILLAR SKIP: หากอยู่ที่เสาปลายทางอยู่แล้ว คืนค่า true ทันที ไม่ต้องกดเสาและไม่เสีย Silver
	if currentWarpId == targetPillarId then
		return true
	end
	if targetPillarModel then
		local dToTarget = (root.Position - targetPillarModel:GetPivot().Position).Magnitude
		if dToTarget <= 45.0 then
			return true
		end
	end

	-- 0.1 PRE-FLIGHT VALIDATION: ตรวจสอบความถูกต้องของเสาปลายทางก่อนเริ่มเดิน
	-- 0.1.1 ตรวจสอบว่าเสาปลายทางถูกปลดล็อคแล้วจริงหรือไม่
	if targetPillarId ~= "Town" then
		local unlockedStr = LocalPlayer:GetAttribute("WarpPillars") or ""
		local isUnlocked = false
		for pId in string.gmatch(unlockedStr, "([^,]+)") do
			if pId == targetPillarId then
				isUnlocked = true
				break
			end
		end
		if not isUnlocked then
			warn(string.format("[Hunting Together Hub] Pillar Warp: เสาปลายทาง %s ยังไม่ถูกปลดล็อค — ยกเลิกการวาร์ป", tostring(targetPillarId)))
			return false
		end
	end

	-- 0.1.2 ตรวจสอบ Silver ว่าพอจ่ายค่าวาร์ปหรือไม่
	local cost = (targetPillarId ~= "Town" and tonumber((string.match(targetPillarId, "(%d+)$"))) or 0) * 1000
	local silver = LocalPlayer:GetAttribute("Silver") or 0
	if cost > 0 and silver < cost then
		warn(string.format("[Hunting Together Hub] Pillar Warp: Silver ไม่พอวาร์ปไป %s (ต้องการ %d, มี %d) — ยกเลิก", tostring(targetPillarId), cost, silver))
		return false
	end

	-- 0.5 ปิด Auto Play และล้างเป้าก่อนเดินเข้าหาเสา 100% เพื่อไม่ให้ CombatClient ดึงตัวละครกลับไปตีมอนสเตอร์
	if HUB.DisableGameAutoPlay then
		HUB.DisableGameAutoPlay()
	end

	local fpp = EXEC.fireproximityprompt or rawget(getgenv(), "fireproximityprompt")
	local warpedOk = false
	local MAX_WARP_ATTEMPTS = 3

	for attempt = 1, MAX_WARP_ATTEMPTS do
		if shouldAbortFn and shouldAbortFn() then break end

		char = LocalPlayer.Character
		root = char and char:FindFirstChild("HumanoidRootPart")
		hum = char and char:FindFirstChildOfClass("Humanoid")
		if not root or not hum or hum.Health <= 0 then return false end

		-- 1. เข้าประชิดหน้าเสา (ห่างจากแกนเสา ~4.2 studs ในระยะ ProximityPrompt 12 studs เสมอ)
		-- หากเป็นการ Retry รอบที่ 2-3 หรือตัวละครถูกมอนสเตอร์ชนกระเด็น ให้เดินกลับมาแนบเสาใหม่เสมอ
		local piv = nearPillar:GetPivot().Position
		local flatDist = Vector3.new(root.Position.X - piv.X, 0, root.Position.Z - piv.Z).Magnitude
		if flatDist > 6.8 or attempt > 1 then
			if HUB.DisableGameAutoPlay then HUB.DisableGameAutoPlay() end
			local approachDir = (flatDist > 0.5) and Vector3.new(root.Position.X - piv.X, 0, root.Position.Z - piv.Z).Unit or Vector3.new(0, 0, -1)
			local standY = (currentWarpId == "Town") and 4.25 or (piv.Y + 2.0)
			local standPos = Vector3.new(piv.X + approachDir.X * 4.2, standY, piv.Z + approachDir.Z * 4.2)
			local walkTimeout = (attempt == 1) and math.max(25.0, math.ceil(flatDist / 12.0) + 15.0) or 8.0
			navigatePath(standPos, {
				stopDistance = 3.0,
				timeout = walkTimeout,
				sprint = true,
				shouldAbort = shouldAbortFn,
				customReached = function(curPos)
					return Vector3.new(curPos.X - piv.X, 0, curPos.Z - piv.Z).Magnitude <= 6.8
				end,
			})
			char = LocalPlayer.Character
			root = char and char:FindFirstChild("HumanoidRootPart")
			hum = char and char:FindFirstChildOfClass("Humanoid")
			if not root or not hum or hum.Health <= 0 then return false end
		end

		-- 2. หยุดความเร็วกายภาพตัวละครให้สนิท 100% (AssemblyLinearVelocity = 0) ป้องกัน Desync / Rubber-band
		setSprinting(false)
		pcall(function()
			hum:Move(Vector3.zero, false)
			hum:MoveTo(root.Position)
			root.AssemblyLinearVelocity = Vector3.zero
			root.AssemblyAngularVelocity = Vector3.zero
		end)
		task.wait(0.2)

		-- เช็ค Silver ก่อน เพื่อตรวจสอบผลกระทบจริง
		local silverBefore = LocalPlayer:GetAttribute("Silver") or 0

		-- กระตุ้น ProximityPrompt
		local prompt = nearPillar:FindFirstChildWhichIsA("ProximityPrompt", true)
		if prompt and type(fpp) == "function" then
			pcall(fpp, prompt, 0)
		end
		task.wait(0.2)

		-- ส่งคำสั่งวาร์ป แล้วปิดหน้าต่างเสา (ลำดับเดียวกับปุ่ม Warp ของเกม: FireServer → SetOpen(false))
		-- ถ้า PillarOpen มาถึงช้าหลังวาร์ป เกมปิดหน้าต่างเองเมื่อตัวละครห่างจุดที่เปิดเกิน 20 studs (WarpPillarClient)
		pillarWarp:FireServer(targetPillarId)
		closeGamePage("HuntWarpPillar")

		-- รอการเทเลพอร์ตทางกายภาพ (สูงสุด 4.5 วินาที)
		local wT0 = os.clock()
		while os.clock() - wT0 < 4.5 and not (shouldAbortFn and shouldAbortFn()) do
			task.wait(0.1)
			char = LocalPlayer.Character
			root = char and char:FindFirstChild("HumanoidRootPart")
			if root then
				if targetPillarId == "Town" then
					if root.Position.Z > -250 then
						warpedOk = true
						break
					end
				elseif targetPillarModel then
					local d = (root.Position - targetPillarModel:GetPivot().Position).Magnitude
					if d <= 60.0 then
						warpedOk = true
						break
					end
				end
			end
		end

		if warpedOk then break end

		-- หากยังไม่วาร์ป แต่เงิน Silver ถูกหักไปแล้ว แสดงว่า Server กำลังประมวลผล / กำลัง Replicate
		local silverNow = LocalPlayer:GetAttribute("Silver") or 0
		if cost > 0 and (silverBefore - silverNow >= cost) then
			-- เงินลดแล้ว! ห้ามยิงคำสั่งซ้ำเด็ดขาด รอ replicate อีก 2.5 วินาที
			local extraWait = os.clock()
			while os.clock() - extraWait < 2.5 and not (shouldAbortFn and shouldAbortFn()) do
				task.wait(0.1)
				char = LocalPlayer.Character
				root = char and char:FindFirstChild("HumanoidRootPart")
				if root then
					if targetPillarId == "Town" then
						if root.Position.Z > -250 then warpedOk = true break end
					elseif targetPillarModel then
						local d = (root.Position - targetPillarModel:GetPivot().Position).Magnitude
						if d <= 60.0 then warpedOk = true break end
					end
				end
			end
			if warpedOk then break end
			break -- ป้องกันการเสียเงินซ้ำเด็ดขาด
		end

		if attempt < MAX_WARP_ATTEMPTS then
			warn(string.format("[Hunting Together Hub] Pillar Warp: วาร์ปไปเสา %s ล้มเหลว (รอบที่ %d/%d) — กำลัง Re-approach และลองใหม่...", tostring(targetPillarId), attempt, MAX_WARP_ATTEMPTS))
			task.wait(0.4)
		end
	end

	if warpedOk then
		root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
		if root then
			if root.Anchored then
				local tWarpDone = os.clock()
				while (root.Anchored and os.clock() - tWarpDone < 1.8) do
					task.wait(0.08)
				end
				if root.Anchored then root.Anchored = false end
			end
			HUB.WaitGroundReady(root, 2.5)
			task.wait(0.15)
		end
	end

	return warpedOk
end
HUB.ExecutePillarWarp = executePillarWarp

local function warpToTown(shouldAbortFn, updateStatusFn)
	local char = LocalPlayer.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not root then return false end
	if root.Position.Z > -200 then return true end

	HUB.IsHomeWarping = true

	-- บันทึกและหยุด Party Follow ชั่วคราวเฉพาะตอนร่าย HomeWarp 5 วินาที (ป้องกันตัวละครเดินตามเพื่อนระหว่างร่าย)
	local curFollow = tonumber(LocalPlayer:GetAttribute("LumiFollowUserId"))
	if curFollow and curFollow > 0 then
		HUB.OriginFollowUserId = curFollow
		pcall(function()
			local followEv = LocalPlayer:FindFirstChild("LumiPartyFollow")
			if followEv and followEv:IsA("BindableEvent") then
				followEv:Fire("stop")
			end
		end)
	end

	-- 1. ปิด Auto-Hunt ชั่วคราวและปลดล็อกเป้าหมาย เพื่อไม่ให้ CombatClient ขัดจังหวะการร่าย HomeWarp 5 วินาที
	if HUB.DisableGameAutoPlay then
		HUB.DisableGameAutoPlay()
	end
	local ct = LocalPlayer:FindFirstChild("CurrentTarget")
	if ct and ct:IsA("ObjectValue") then
		ct.Value = nil
	end

	-- 2. ตัดขาดและล้างระบบ Dodge/Movement ทั้งหมดโดยเด็ดขาด ป้องกันการขยับระหว่างร่าย
	if HUB.CleanupDodge then
		pcall(HUB.CleanupDodge)
	end
	HUB.Dodging = false
	pcall(RunService.UnbindFromRenderStep, RunService, "HuntingTogetherHub_DodgeOverride")
	pcall(function()
		LocalPlayer:SetAttribute("BotReviveWalk", nil)
		LocalPlayer:SetAttribute("LumiSprintLock", nil)
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if hum then
			hum:Move(Vector3.zero, false)
			hum:MoveTo(root.Position)
		end
		root.AssemblyLinearVelocity = Vector3.zero
		root.AssemblyAngularVelocity = Vector3.zero
	end)

	local readyAt = tonumber(LocalPlayer:GetAttribute("HomeWarpReadyAt")) or 0
	local cdLeft = math.max(0, math.ceil(readyAt - workspace:GetServerTimeNow()))

	-- หากติดคูลดาวน์ HomeWarp ให้รอจนกระทั่งคูลดาวน์หมด
	if cdLeft > 0 then
		if updateStatusFn then
			updateStatusFn(string.format("สถานะ: รอ HomeWarp คูลดาวน์อีก %d วิ...", cdLeft))
		elseif HUB.IsSellingRoutineActive and HUB.UI.SellStatusLabel then
			HUB.UI.SellStatusLabel.Text = string.format("สถานะ: รอ HomeWarp คูลดาวน์อีก %d วิ...", cdLeft)
		end
		local tCdWait = os.clock()
		while (os.clock() - tCdWait < (cdLeft + 0.2)) and not (shouldAbortFn and shouldAbortFn()) do
			task.wait(0.2)
		end
		cdLeft = 0
	end

	-- ยิง HomeWarp เสมอ (ตามคำสั่งหลัก: ใช้ Home warp เสมอ)
	local reached = false
	if cdLeft == 0 and not (shouldAbortFn and shouldAbortFn()) then
		root.Anchored = true
		local remotes = ReplicatedStorage:FindFirstChild("Remotes")
		local homeWarp = remotes and remotes:FindFirstChild("HomeWarp")
		local LumiMenuToggle = LocalPlayer:FindFirstChild("LumiMenuToggle")
		if homeWarp then
			homeWarp:FireServer("start", "merchant")
		end
		if LumiMenuToggle then
			pcall(function() LumiMenuToggle:Fire("homeWarpMerchant") end)
		end
		local t0 = os.clock()
		while os.clock() - t0 < 8.5 and not (shouldAbortFn and shouldAbortFn()) do
			task.wait(0.1)
			char = LocalPlayer.Character
			root = char and char:FindFirstChild("HumanoidRootPart")
			if not root then break end
			if root.Position.Z > -200 then
				reached = true
				break
			end
		end
		if root then root.Anchored = false end
	end

	if reached then
		HUB.IsHomeWarping = false
		return true
	end

	-- Fallback ฉุกเฉิน: หาก HomeWarp ถูกขัดขวาง ให้ใช้เสาวาร์ปใกล้เคียงเพื่อเข้าสู่เมืองหลวง (Town Pillar: 0 Silver)
	if not (shouldAbortFn and shouldAbortFn()) then
		local localPillar = (HUB.GetNearbyBossPillar and HUB.GetNearbyBossPillar(root.Position)) or (getNearbyBossPillar and getNearbyBossPillar(root.Position))
		if localPillar then
			local ok = executePillarWarp(localPillar, "Town", shouldAbortFn)
			if ok then
				char = LocalPlayer.Character
				root = char and char:FindFirstChild("HumanoidRootPart")
				if root and root.Position.Z > -200 then
					HUB.IsHomeWarping = false
					return true
				end
			end
		end
	end
	HUB.IsHomeWarping = false
	return false
end
HUB.WarpToTown = warpToTown

-- =========================================================================
-- Central Origin & Return Synchronization Engine (Auto Sell & Auto Boss Shared)
-- =========================================================================
local function captureOriginIfNeeded()
	if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then return HUB.OriginCFrame end
	if HUB.IsInWorldBoss and HUB.IsInWorldBoss() then return HUB.OriginCFrame end
	local char = LocalPlayer.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	if not root then return end

	-- ห้ามจำพิกัดในเมือง (Z > -250) เป็นจุดฟาร์มเด็ดขาด ป้องกัน Origin ปนเปื้อน
	if root.Position.Z > -250 then return end

	-- ห้ามจำพิกัดหน้าเสาวาร์ป (ระยะ <= 35 studs จากเสาใดๆ) เป็นจุดฟาร์ม
	local warpPillarsFolder = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("WarpPillars")
	if warpPillarsFolder then
		for _, p in ipairs(warpPillarsFolder:GetChildren()) do
			if (p:GetPivot().Position - root.Position).Magnitude <= 35.0 then
				return
			end
		end
	end

	if HUB.OriginCFrame == nil then
		HUB.OriginCFrame = root.CFrame
		-- หากจุดเริ่มต้นอยู่ในโซนล่ามอนสเตอร์นอกเมือง (Z < -300) ให้ถือว่าต้องกลับมาเปิด Auto Play ฟาร์มต่อเสมอ
		HUB.OriginAutoOn = (root.Position.Z < -300) or (HUB.IsGameAutoActive and HUB.IsGameAutoActive()) or (LocalPlayer:GetAttribute("AutoOn") == true)
		-- จดจำสถานะ Party Follow ก่อนเริ่มรูทีน (เพื่อ Re-sync หลังเดินทางกลับ)
		HUB.OriginFollowUserId = tonumber(LocalPlayer:GetAttribute("LumiFollowUserId")) or HUB.FollowTargetUserId
	end
	return HUB.OriginCFrame
end
HUB.CaptureOriginIfNeeded = captureOriginIfNeeded

local function clearOrigin()
	HUB.OriginCFrame = nil
	HUB.OriginAutoOn = nil
	HUB.OriginFollowUserId = nil
end
HUB.ClearOrigin = clearOrigin

local function clearFarmMemory(reason)
	clearOrigin()
	HUB.FarmAnchor = nil
	HUB._manualMoveInputAt = 0
	if HUB.IsReturningToOrigin and HUB.CancelReturnToOrigin then
		pcall(HUB.CancelReturnToOrigin)
	end
end
HUB.ClearFarmMemory = clearFarmMemory

local function getNearbyBossPillar(pos)
	if not pos then return nil, math.huge, nil end
	local warpPillarsFolder = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("WarpPillars")
	if not warpPillarsFolder then return nil, math.huge, nil end

	for _, bDef in ipairs(BOSS_DEFS) do
		local pModel = warpPillarsFolder:FindFirstChild("WarpPillar_" .. bDef.pillarId)
		if pModel then
			local pPos = pModel:GetPivot().Position
			local dToPillar = (pos - pPos).Magnitude
			local dToArena = (pos - bDef.arenaPos).Magnitude
			-- หากอยู่ในรัศมี 240 studs จากเสา หรือ 160 studs จากห้องบอส ถือว่าอยู่ในโซนบอสนี้อย่างแน่นอน
			if dToPillar <= 240.0 or dToArena <= 160.0 then
				return pModel, dToPillar, bDef
			end
		end
	end
	return nil, math.huge, nil
end
HUB.GetNearbyBossPillar = getNearbyBossPillar

local function getNearestUnlockedPillar(pos)
	if not pos then return nil, math.huge end
	local warpPillarsFolder = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("WarpPillars")
	if not warpPillarsFolder then return nil, math.huge end
	local unlockedStr = LocalPlayer:GetAttribute("WarpPillars") or ""
	local unlockedSet = { Town = true }
	for pId in string.gmatch(unlockedStr, "([^,]+)") do
		unlockedSet[pId] = true
	end

	local nearestP, minD = nil, math.huge
	for _, p in ipairs(warpPillarsFolder:GetChildren()) do
		local warpId = p:GetAttribute("WarpId") or string.gsub(p.Name, "^WarpPillar_", "")
		if unlockedSet[warpId] == true then
			local d = (p:GetPivot().Position - pos).Magnitude
			if d < minD then
				minD = d
				nearestP = p
			end
		end
	end
	return nearestP, minD
end
HUB.GetNearestUnlockedPillar = getNearestUnlockedPillar

local function resumeFarmOrFollow(targetPos)
	local followUid = HUB.OriginFollowUserId or HUB.FollowTargetUserId
	local restoredFollow = false

	if followUid then
		local inMyParty = false
		pcall(function()
			local partyJson = LocalPlayer:GetAttribute("PartyJson")
			if type(partyJson) == "string" and #partyJson > 0 then
				local data = HttpService:JSONDecode(partyJson)
				if data and data.Members then
					for _, m in ipairs(data.Members) do
						if m.UserId == followUid then
							inMyParty = true
							break
						end
					end
				end
			end
		end)

		if inMyParty then
			local followEv = LocalPlayer:FindFirstChild("LumiPartyFollow")
			if followEv and followEv:IsA("BindableEvent") then
				followEv:Fire(followUid)
				restoredFollow = true
				HUB.FollowTargetUserId = followUid
				HUB.UserManuallyStoppedFollow = false
			end
		end
	end

	if not restoredFollow then
		HUB.BotPausingAuto = false
		local isDungeon = HUB.IsDungeonPlace and HUB.IsDungeonPlace()
		local hasMonster = HUB.IsMonsterWithinRadius and HUB.IsMonsterWithinRadius(80)
		local inMonsterZone = (targetPos and targetPos.Z <= -300)
		if isDungeon or hasMonster or (inMonsterZone and HUB.OriginAutoOn ~= false) then
			if HUB.EnsureGameAutoActive then
				HUB.EnsureGameAutoActive(6, 0.25, true)
			end
			if instantResumeAutoCombat and targetPos then
				instantResumeAutoCombat(targetPos)
			end
		end
	end
end

HUB._returnOriginSerial = HUB._returnOriginSerial or 0
function HUB.CancelReturnToOrigin()
	HUB._returnOriginSerial = (HUB._returnOriginSerial or 0) + 1
	HUB.IsReturningToOrigin = false
	if HUB.CancelNavigation then
		pcall(HUB.CancelNavigation)
	end
end

local function returnToOrigin(shouldAbortFn, updateStatusFn, customTarget, customAutoOn)
	if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then return false end
	if HUB.IsReturningToOrigin then return false end
	if HUB.UserDisabledAuto and not customTarget and customAutoOn == nil then
		clearFarmMemory("ReturnDisabledAuto")
		return false
	end
	local char = LocalPlayer.Character
	local root = char and char:FindFirstChild("HumanoidRootPart")
	local hum = char and char:FindFirstChildOfClass("Humanoid")
	if not root or not hum or hum.Health <= 0 then return false end

	local origin = customTarget or HUB.OriginCFrame or (HUB.FarmAnchor and HUB.FarmAnchor.Z <= -300 and CFrame.new(HUB.FarmAnchor))
	if not origin then
		return true
	end

	local originPos = nil
	if typeof(origin) == "CFrame" then
		originPos = origin.Position
	elseif typeof(origin) == "Vector3" then
		originPos = origin
		origin = CFrame.new(origin)
	end
	if not originPos then return true end

	HUB._returnOriginSerial = (HUB._returnOriginSerial or 0) + 1
	local myReturnId = HUB._returnOriginSerial
	local function abortReturn()
		if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return true end
		if HUB._returnOriginSerial ~= myReturnId then return true end
		if isPlayerManualInput() or HUB.UserDisabledAuto then
			clearFarmMemory("AbortReturnManual")
			return true
		end
		if shouldAbortFn and shouldAbortFn() then return true end
		return false
	end

	HUB.IsReturningToOrigin = true
	if HUB.IsBossRoutineActive then
		HUB.BossRoutineStartTime = os.clock()
	end

	local okRun, resRun = pcall(function()
		-- ปิด Auto Play ชั่วคราวก่อนเดินทางกลับ เพื่อไม่ให้ถูกมอนสเตอร์ระหว่างทางดึงตัวละครออกนอกเส้นทาง
		if HUB.DisableGameAutoPlay then
			HUB.DisableGameAutoPlay()
		end

		local distToOrigin = (root.Position - originPos).Magnitude

		-- 1. ถ้าอยู่ใกล้จุดหมายเดิมอยู่แล้ว (<= 250 studs เช่น อยู่ในเมืองอยู่แล้ว หรือฟาร์มหน้าห้องบอสที่เพิ่งตี)
		-- ไม่ต้องกดเสาวาร์ปใดๆ ทั้งสิ้น เดิน navigatePath กลับได้ทันที
		if distToOrigin <= 250.0 then
			if updateStatusFn then
				updateStatusFn("สถานะ: กำลังเดินกลับจุดเริ่มต้น...")
			end
			navigatePath(originPos, {
				stopDistance = 8.0,
				timeout = 45.0,
				sprint = true,
				shouldAbort = abortReturn,
			})
			char = LocalPlayer.Character
			root = char and char:FindFirstChild("HumanoidRootPart")
			if root and not abortReturn() then
				resumeFarmOrFollow(originPos)
				clearOrigin()
				return true
			end
			return false
		end

		-- 2. อยู่คนละโซน (> 250 studs): ต้องเดินทางผ่านเสาวาร์ป
		local warpPillarsFolder = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("WarpPillars")
		local unlockedStr = LocalPlayer:GetAttribute("WarpPillars") or ""
		local unlocked = {}
		for pId in string.gmatch(unlockedStr, "([^,]+)") do
			unlocked[pId] = true
		end

		-- หาเสาวาร์ปที่ใกล้จุด origin ที่สุด (อนุญาตเสา "Town" ด้วย)
		local returnPillarId = nil
		local minPillarDist = math.huge
		if warpPillarsFolder then
			for _, p in ipairs(warpPillarsFolder:GetChildren()) do
				local wId = p:GetAttribute("WarpId")
				if wId and (wId == "Town" or unlocked[wId]) then
					local d = (p:GetPivot().Position - originPos).Magnitude
					if d < minPillarDist then
						minPillarDist = d
						returnPillarId = wId
					end
				end
			end
		end

		-- Fallback ถ้าหาไม่เจอ
		if not returnPillarId then
			if originPos.Z > -250 then
				returnPillarId = "Town"
			elseif unlocked["Boss05"] then
				returnPillarId = "Boss05"
			elseif unlocked["Boss04"] then
				returnPillarId = "Boss04"
			else
				returnPillarId = "Boss01"
			end
		end

		-- หาเสาวาร์ปที่อยู่ใกล้ตัวละครปัจจุบัน (<= 350 studs ในโซนเดียวกัน)
		local nearestP, minD = nil, math.huge
		if warpPillarsFolder then
			for _, p in ipairs(warpPillarsFolder:GetChildren()) do
				local d = (p:GetPivot().Position - root.Position).Magnitude
				if d < minD then
					minD = d
					nearestP = p
				end
			end
		end

		-- ตรวจสอบเสาวาร์ปในโซนปัจจุบันด้วย Pillar-First Architecture (Zero Silver Drain & Zero Cooldown)
		local localPillar, distToLocal = getNearbyBossPillar(root.Position)
		local townPillar = warpPillarsFolder and warpPillarsFolder:FindFirstChild("WarpPillar_Town")

		-- หากไม่ได้ตรวจพบผ่าน getNearbyBossPillar แต่มีเสาใกล้ตัวในระยะ <= 240 studs (และไม่ใช่เสาเมืองขณะอยู่นอกเมือง)
		if not localPillar and nearestP and minD <= 240.0 then
			if root.Position.Z <= -200 and nearestP == townPillar then
				localPillar = nil
			else
				localPillar = nearestP
			end
		end

		local currentNearPillar = nil
		local remotes = ReplicatedStorage:FindFirstChild("Remotes")

		if localPillar then
			-- ลำดับ 1 (Pillar-First Priority): มีเสาวาร์ปอยู่หน้าห้องบอสหรือในโซนนี้
			-- ให้เดินไปใช้เสาวาร์ปนี้เดินทางไปยัง returnPillarId ทันที (แม้ returnPillarId จะเป็น "Town" ก็ตาม!)
			-- ข้อดีมหาศาล: เสีย 0 Silver เมื่อวาร์ปไป Town, ใช้เวลา 0.5s, และไม่ทำให้ปุ่ม HomeWarp ติดคูลดาวน์ 60 วินาที!
			currentNearPillar = localPillar
			if updateStatusFn then
				updateStatusFn(string.format("สถานะ: เดินไปเสาวาร์ปหน้าห้องเพื่อเดินทางไปยัง %s...", tostring(returnPillarId)))
			end
		elseif root.Position.Z > -200 and townPillar then
			-- ลำดับ 2: อยู่ในเมืองหลวงอยู่แล้ว ให้ใช้เสาเมืองหลวง
			currentNearPillar = townPillar
		else
			-- ลำดับ 3: อยู่ในทุ่งมอนสเตอร์ลึกๆ ที่ไม่มีเสาวาร์ปในระยะเดินถึง -> ร่าย HomeWarp กลับเมืองหลวง
			if updateStatusFn then updateStatusFn("สถานะ: วาร์ปเข้าเมืองเพื่อต่อเสาวาร์ป...") end

			-- เช็คคูลดาวน์ HomeWarp หากมีเศษคูลดาวน์สั้นๆ (<= 12 วิ) ให้รอให้พร้อมก่อน
			local readyAt = tonumber(LocalPlayer:GetAttribute("HomeWarpReadyAt")) or 0
			local cdLeft = math.max(0, math.ceil(readyAt - workspace:GetServerTimeNow()))
			if cdLeft > 0 and cdLeft <= 12 then
				if updateStatusFn then
					updateStatusFn(string.format("สถานะ: รอ HomeWarp คูลดาวน์อีก %d วิ...", cdLeft))
				end
				local cdT0 = os.clock()
				while (os.clock() - cdT0 < (cdLeft + 0.2)) and not abortReturn() do
					task.wait(0.2)
				end
				cdLeft = 0
			end

			local reachedTown = false
			if cdLeft == 0 and not abortReturn() then
				if root then root.Anchored = true end
				local homeWarp = remotes and remotes:FindFirstChild("HomeWarp")
				if homeWarp then
					homeWarp:FireServer("start", "merchant")
				else
					local LumiMenuToggle = LocalPlayer:FindFirstChild("LumiMenuToggle")
					if LumiMenuToggle then pcall(function() LumiMenuToggle:Fire("homeWarpMerchant") end) end
				end
				local t0 = os.clock()
				while os.clock() - t0 < 8.0 and not abortReturn() do
					task.wait(0.1)
					char = LocalPlayer.Character
					root = char and char:FindFirstChild("HumanoidRootPart")
					if root and root.Position.Z > -200 then
						reachedTown = true
						break
					end
				end
				if root then root.Anchored = false end
			end

			if reachedTown and townPillar then
				currentNearPillar = townPillar
			end
		end

		if abortReturn() then return false end
		char = LocalPlayer.Character
		root = char and char:FindFirstChild("HumanoidRootPart")
		if not root then return false end

		-- วาร์ปไปยัง returnPillarId (ถ้ายังไม่ได้อยู่ที่นั่น และมีเสาต้นทางที่ถูกต้อง)
		if currentNearPillar and returnPillarId then
			if updateStatusFn then
				updateStatusFn(string.format("สถานะ: วาร์ปไปยังเสา %s...", tostring(returnPillarId)))
			end
			local okWarp = executePillarWarp(currentNearPillar, returnPillarId, abortReturn)
			-- Caller-Level Smart Retry: หากวาร์ปกลับจุดฟาร์มไม่สำเร็จ ให้ค้นหาเสาใกล้ตัวใหม่และลองอีกครั้ง
			if not okWarp and not abortReturn() then
				task.wait(0.4)
				char = LocalPlayer.Character
				root = char and char:FindFirstChild("HumanoidRootPart")
				if root then
					local retryPillar = (root.Position.Z > -200 and townPillar) or getNearbyBossPillar(root.Position)
					if retryPillar then
						if updateStatusFn then
							updateStatusFn(string.format("สถานะ: วาร์ปไม่สำเร็จ — กำลังลองใหม่ไปยังเสา %s...", tostring(returnPillarId)))
						end
						executePillarWarp(retryPillar, returnPillarId, abortReturn)
					end
				end
			end
		end

		if abortReturn() then return false end
		char = LocalPlayer.Character
		root = char and char:FindFirstChild("HumanoidRootPart")
		if not root then return false end

		-- Same-Zone Navigation Guard (<= 500 studs):
		-- ห้ามสั่ง navigatePath วิ่งข้ามโซนเด็ดขาดถ้าตัวละครยังอยู่คนละโซน และห้ามล้าง OriginCFrame หรือเปิดฟาร์มผิดแมพ
		local postWarpDist = (root.Position - originPos).Magnitude
		if postWarpDist > 500.0 then
			warn(string.format("[Hunting Together Hub] ReturnToOrigin: ยังอยู่ห่างจากเป้าหมาย %.1f studs (ต่างโซน) — รักษาพิกัดจุดฟาร์มเดิมไว้และยกเลิกการวิ่งข้ามโซน", postWarpDist))
			return false
		end

		-- ปิด Auto Play อีกครั้งเผื่อถูกกระตุ้นระหว่างวาร์ป ก่อนเดินกลับจุดฟาร์มเดิม
		if HUB.DisableGameAutoPlay then
			HUB.DisableGameAutoPlay()
		end

		if abortReturn() then return false end
		-- เดินกลับสู่ originPos
		if updateStatusFn then
			updateStatusFn("สถานะ: ถึงโซนแล้ว กำลังเดินกลับจุดเริ่มต้น...")
		end
		navigatePath(originPos, {
			stopDistance = 8.0,
			timeout = 45.0,
			sprint = true,
			shouldAbort = abortReturn,
		})

		char = LocalPlayer.Character
		root = char and char:FindFirstChild("HumanoidRootPart")
		if root and not abortReturn() and (root.Position - originPos).Magnitude <= 250.0 then
			-- เมื่อกลับมาถึงโซนฟาร์มมอนสเตอร์ หรือเคยเปิด Auto Play ไว้ ให้สั่งเปิด Auto Play/Follow ทันที 100%!
			resumeFarmOrFollow(originPos)
			clearOrigin()
			return true
		end

		-- Self-Healing Fallback: ถ้าเดินไม่ถึงใน 45s หรือหลงทาง แต่ตัวละครอยู่ในโซนมอนสเตอร์แล้ว และไม่ได้ถูกยกเลิก ให้เปิด Auto Play/Follow และเคลียร์ Origin เพื่อไม่ให้ยืนแข็งทื่อ
		if root and not abortReturn() and root.Position.Z <= -300 and (root.Position - originPos).Magnitude <= 500.0 then
			resumeFarmOrFollow(root.Position)
			clearOrigin()
		end

		return false
	end)

	HUB.IsReturningToOrigin = false
	if not okRun then
		warn("[Hunting Together Hub] ReturnToOrigin Error: " .. tostring(resRun))
		return false
	end
	return resRun
end
HUB.ReturnToOrigin = returnToOrigin

-- 9.1 Auto Open LootBox Worker (วิ่งไปเปิดกล่องสมบัติในระยะฟาร์มของเกม — Cooperative Combat-Aware)
task.spawn(function()
	local remotes = ReplicatedStorage:WaitForChild("Remotes", 10)
	local openBox = remotes and remotes:FindFirstChild("OpenLootBox")
	local pickup = remotes and remotes:FindFirstChild("PickupDrop")

	local function isAlive()
		return HUB.Alive and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN and HUB.Config.autoOpenBox
	end

	while HUB.Alive and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN do
		task.wait(0.3)
		if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then break end

		local char = LocalPlayer.Character
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		local root = char and char:FindFirstChild("HumanoidRootPart")
		if root and hum and hum.Health > 0 and not HUB.IsBossRoutineActive and not HUB.IsWorldBossRoutineActive and not HUB.IsSellingRoutineActive then
			checkManualFarmMemoryOverride(root)
			updateFarmingAnchor(root)
		end

		if HUB.Config.autoOpenBox and not HUB.Navigating and not HUB.IsBossRoutineActive and not HUB.IsSellingRoutineActive then
			-- หากผู้เล่นกำลังกดเดินเอง หรือเพิ่งหยุดเดิน < 1.0 วิ ให้งดแทรกแซงการเดิน
			if isPlayerManualInput() or (os.clock() - (HUB.LastManualMoveTime or 0) < 1.0) then
				continue
			end

			if hum and root and hum.Health > 0 then
				local radius = getDetectRadius()
				local maxMiniboss = HUB.Config.maxLootBoxMiniboss or 1
				local activeMinibosses = countActiveMinibosses(radius)

				-- หากมี Mini-Boss ในระยะ >= โควต้าที่ตั้งไว้ ให้หยุดเปิดกล่องชั่วคราวเพื่อรอเคลียร์ก่อน
				if activeMinibosses >= maxMiniboss then
					if HUB.UI.BoxStatusLabel then
						HUB.UI.BoxStatusLabel.Text = string.format("สถานะ: รอเคลียร์ Mini-Boss (%d/%d ตัว) ก่อนเปิดกล่องต่อ", activeMinibosses, maxMiniboss)
					end
					task.wait(0.8)
					continue
				end

				local inCombat = isPlayerInActiveCombat()
				local gameAuto = isGameAutoActive()

				local now = workspace:GetServerTimeNow()
				local boxes = CollectionService:GetTagged("LootBox")

				local targetBox = nil
				local minDistance = radius
				for _, box in ipairs(boxes) do
					if box and box.Parent then
						local owner = box:GetAttribute("OwnerUserId")
						local freeAt = box:GetAttribute("FreeAt") or 0
						local canOpen = (owner == nil or owner == 0 or owner == LocalPlayer.UserId) or (now >= freeAt)

						if canOpen then
							local boxPos = box.Position or (box:IsA("Model") and box:GetPivot().Position)
							if boxPos then
								local dist = (boxPos - root.Position).Magnitude
								if dist <= minDistance then
									minDistance = dist
									targetBox = box
								end
							end
						end
					end
				end

				if targetBox and targetBox.Parent then
					local targetPos = targetBox.Position or (targetBox:IsA("Model") and targetBox:GetPivot().Position)
					if targetPos then
						local curDist = (targetPos - root.Position).Magnitude

						local prompt = targetBox:FindFirstChild("OpenPrompt", true) or targetBox:FindFirstChildOfClass("ProximityPrompt")
						local fpp = EXEC.fireproximityprompt or rawget(getgenv(), "fireproximityprompt")

						-- ฟังก์ชันช่วยเปิดกล่องและเก็บของ
						local function doOpenAndCollect()
							if prompt and prompt.Parent then
								if type(fpp) == "function" then
									pcall(fpp, prompt, 0)
								end
								pcall(function()
									prompt:InputHoldBegin()
									task.wait(0.05)
									if prompt.Parent then prompt:InputHoldEnd() end
								end)
							end
							if not openBox and remotes then
								openBox = remotes:FindFirstChild("OpenLootBox")
							end
							if openBox then
								pcall(function() openBox:FireServer(targetBox) end)
							end

							-- รอการเปิดกล่องและตรวจ Ground-Truth
							local t0 = os.clock()
							local opened = false
							while os.clock() - t0 < 0.6 do
								if not targetBox.Parent or targetBox:GetAttribute("OpenTitle") or not targetBox:FindFirstChild("OpenPrompt", true) then
									opened = true
									break
								end
								task.wait(0.05)
							end

							if opened or not targetBox.Parent then
								HUB.Stats.boxesOpened = HUB.Stats.boxesOpened + 1
								if HUB.UI.StatBoxCount then
									HUB.UI.StatBoxCount.Text = tostring(HUB.Stats.boxesOpened) .. " กล่อง"
								end
								if HUB.UI.BoxStatusLabel then
									local limit = HUB.Config.maxLootBoxMiniboss or 1
									HUB.UI.BoxStatusLabel.Text = string.format("สถานะ: เปิดใช้งาน · เปิดแล้ว %d (จำกัด Mini-Boss %d ตัว)", HUB.Stats.boxesOpened, limit)
								end
							end

							-- สั่งดูดไอเทมที่ดรอปจากกล่อง
							task.wait(0.12)
							if not pickup and remotes then
								pickup = remotes:FindFirstChild("PickupDrop")
							end
							if pickup then
								pcall(function() pickup:FireServer(true) end)
							end
						end

						-- ฟังก์ชันช่วยจัดการล็อกเป้าหมายหลังเปิดกล่องสมบัติ (Tiered Target Handoff 0 ms)
						local function handoffCombatAfterBox(originPos, targetPos)
							task.wait(0.15)
							char = LocalPlayer.Character
							root = char and char:FindFirstChild("HumanoidRootPart")
							if not root or not isAlive() or isPlayerManualInput() then return end

							-- ลำดับ 1 (ความสำคัญสูงสุด): ตรวจจับมอนสเตอร์ที่เกิด/โผล่ออกมาจากกล่องสมบัติโดยตรง (Mimic / Trap / Spawned Mob)
							local boxMonster = findMonsterFromBox(targetPos, 12.0)
							if boxMonster then
								local lock = LocalPlayer:FindFirstChild("LumiLockTarget")
								if lock and lock:IsA("BindableEvent") then
									lock:Fire(boxMonster)
								end
								return
							end

							-- ลำดับ 2: ถ้าไม่มีมอนสเตอร์จากกล่อง ให้ดูว่ามีมอนสเตอร์อื่นรอบตัวในระยะ <= 35 studs และอยู่ในโซนฟาร์ม (<= 40 studs จาก FarmAnchor)
							local curDistToAnchor = (originPos - root.Position).Magnitude
							local nearMonster = findNearestLiveMonster(root.Position, 35.0)
							if nearMonster and curDistToAnchor <= 40.0 then
								local lock = LocalPlayer:FindFirstChild("LumiLockTarget")
								if lock and lock:IsA("BindableEvent") then
									lock:Fire(nearMonster)
								end
								return
							end

							-- ลำดับ 3: หากกล่องพาหลุดโซน (> 40 studs) หรือไม่มีมอนสเตอร์รอบตัว ให้เดินกลับจุดฟาร์มเดิม
							if isAlive() and not isPlayerManualInput() and curDistToAnchor > 40.0 then
								navigatePath(originPos, {
									stopDistance = 5.0,
									timeout = 6.0,
									sprint = true,
									emulatePlayerMove = true,
									shouldAbort = function()
										return not isAlive() or isPlayerManualInput()
									end,
								})
							end

							-- ถึงจุดฟาร์มเดิมแล้ว ยิงเป้ามอนสเตอร์ในจุดฟาร์มทันที 0 ms ข้ามคูลดาวน์ 1.5s ของเกม
							char = LocalPlayer.Character
							root = char and char:FindFirstChild("HumanoidRootPart")
							if root and isAlive() and not isPlayerManualInput() then
								instantResumeAutoCombat(originPos)
							end
						end

						-- กรณี 1: กล่องอยู่ในระยะประชิด (<= 8.5 studs) เปิดได้ทันทีโดยไม่ต้องเดิน
						if curDist <= 8.5 then
							local originPos = HUB.FarmAnchor or root.Position
							doOpenAndCollect()
							handoffCombatAfterBox(originPos, targetPos)
						elseif not (LocalPlayer:GetAttribute("LumiFollowUserId") ~= nil or (HUB.FollowTargetUserId ~= nil and not HUB.UserManuallyStoppedFollow)) then
							-- กรณี 2: กล่องอยู่ไกล (> 8.5 studs) และไม่ได้ Follow เพื่อนอยู่ — เดินไปเปิดแบบจำลองคนกดเดิน (ไม่ปิด Auto Play และไม่ใช้ VIM 100%)
							local originPos = HUB.FarmAnchor or root.Position

							-- เฟส 1: วิ่งไปหากล่องสมบัติด้วย Smart Navigation (โหมด emulatePlayerMove ชนะ CombatClient อย่างเป็นธรรมชาติ)
							local arrived = navigatePath(targetPos, {
								stopDistance = 7.5,
								timeout = 7.0,
								sprint = true,
								emulatePlayerMove = true,
								shouldAbort = function()
									return not isAlive() or isPlayerManualInput() or not targetBox or not targetBox.Parent
								end,
							})

							-- เฟส 2: เปิดกล่องและดูดของ
							char = LocalPlayer.Character
							root = char and char:FindFirstChild("HumanoidRootPart")
							local boxLivePos = targetBox and targetBox.Parent and (targetBox.Position or (targetBox:IsA("Model") and targetBox:GetPivot().Position))
							local closeEnough = root and boxLivePos and (boxLivePos - root.Position).Magnitude <= 9.0
							if isAlive() and not isPlayerManualInput() and targetBox and targetBox.Parent and (arrived or closeEnough) then
								pcall(function()
									local h = char and char:FindFirstChildOfClass("Humanoid")
									if h then h:Move(Vector3.zero, false) end
								end)
								doOpenAndCollect()
							end

							-- เฟส 3: ส่งมอบเป้าหมายต่อสู้ทันที (0 ms) & จัดการระยะเดินกลับอัจฉริยะ
							handoffCombatAfterBox(originPos, targetPos)

							task.wait(0.15)
						end
					end
				end
			end
		end
	end
end)

-- ===== 9.2 Smart Event-Driven Auto Claim Engine (Zero Heavy Scan · Rate-Limit Safe · Side-Effect Verified) =====
-- สำรวจจริง (v10.15):
--   • Location-Independent (เคลมได้ทุกที่ ไม่เช็คระยะตัวละคร):
--       1) RewardAction: "online" (RewardData.Online = {5,15,30,60,120,180} นาที · เว้น ≥0.58s กัน server drop)
--       2) RewardAction: "c8" (8-Day Check-in) / "month" (Monthly Today) / "mile" (RewardData.Milestones)
--       3) MailAction: "claimall" (+ "deleteclaimed" เฉพาะหลังเคลมสำเร็จ)
--       4) AchieveAction: "claim", id, false (ตรวจจาก AchievementData.List + AchieveJson.C + Level)
--       5) QuestAction: "claim", id (ส่งเควสสำเร็จจาก QuestsJson.Active ผ่าน PageQuest ได้ทุกที่)
--       6) NewbieCampaign:InvokeServer("claim", ...) (เมื่อ NewbieActive == true)
--       7) BattlePassAction: "claimAll" / "missionAll" (ทำงานอัตโนมัติเมื่อ ComingSoon.Is("battlepass") == false)
--   • ยกเว้นจงใจ: EventNpcAction เช็คระยะ NPC บน Server ("Come closer to the Event NPC first")
--     และ DailyClaim/IntroGift เป็นของเก่าที่ถูกถอดออกจากไคลเอนต์แล้ว
do
	local modCache = {}
	local function getSharedModule(modName)
		if modCache[modName] ~= nil then return modCache[modName] end
		local sharedFolder = ReplicatedStorage:FindFirstChild("Shared")
		local mod = sharedFolder and sharedFolder:FindFirstChild(modName)
		if not mod or not mod:IsA("ModuleScript") then return nil end
		local ok, res = pcall(require, mod)
		if ok and res ~= nil then
			modCache[modName] = res
			return res
		end
		return nil
	end

	local lpdRef = nil
	local function getLumiPrivateData()
		if lpdRef and lpdRef.Parent then return lpdRef end
		local pgui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
		local found = pgui and pgui:FindFirstChild("LumiPrivateData")
		if found then
			lpdRef = found
		end
		return found
	end

	local function getPlayerAttr(attrName)
		local v = LocalPlayer:GetAttribute(attrName)
		if v ~= nil then return v end
		local lpd = getLumiPrivateData()
		if lpd then
			return lpd:GetAttribute(attrName)
		end
		return nil
	end

	local jsonCache = {}
	local function decodePlayerJson(attrName)
		local raw = getPlayerAttr(attrName)
		if type(raw) ~= "string" or raw == "" then
			jsonCache[attrName] = nil
			return nil, nil
		end
		local cached = jsonCache[attrName]
		if cached and cached.raw == raw then
			return cached.data, raw
		end
		local ok, decoded = pcall(HttpService.JSONDecode, HttpService, raw)
		if ok and type(decoded) == "table" then
			jsonCache[attrName] = { raw = raw, data = decoded }
			return decoded, raw
		end
		return nil, raw
	end

	local function getServerNow()
		local ok, t = pcall(workspace.GetServerTimeNow, workspace)
		if ok and type(t) == "number" and t > 0 then
			return t
		end
		return os.time()
	end

	local function getOnlineElapsedSec(onlineTbl)
		local sec = tonumber(onlineTbl.Sec) or 0
		if type(onlineTbl.At) == "number" and onlineTbl.At > 0 then
			local dt = math.clamp(getServerNow() - onlineTbl.At, 0, 75)
			sec = sec + dt
		end
		return sec
	end

	-- Backoff ต่อเนื่องเพื่อกันลูปยิงซ้ำเมื่อเซิร์ฟเวอร์ปฏิเสธ/กระเป๋าเต็ม/ติดเงื่อนไข
	local backoffUntil = {}
	local backoffStep = {}
	local BACKOFF_STEPS = { 15, 45, 120, 300 }

	local function clearBackoff(key)
		backoffUntil[key] = nil
		backoffStep[key] = nil
	end

	local function clearBackoffPrefix(prefix)
		for k in pairs(backoffUntil) do
			if string.sub(k, 1, #prefix) == prefix then
				backoffUntil[k] = nil
				backoffStep[k] = nil
			end
		end
	end

	local function markBackoff(key)
		local step = math.min((backoffStep[key] or 0) + 1, #BACKOFF_STEPS)
		backoffStep[key] = step
		backoffUntil[key] = os.clock() + BACKOFF_STEPS[step]
	end

	local function isBackedOff(key, nowClk, forceManual)
		if forceManual then return false end
		local t = backoffUntil[key]
		return t ~= nil and nowClk < t
	end

	-- Rate-limit spacing ตามข้อมูลจริงของแต่ละ Remote (กัน server drop)
	local lastRemoteFire = {}
	local function fireWithSpacing(remoteObj, minGapSec, ...)
		if not remoteObj then return false end
		local rName = remoteObj.Name
		local gap = os.clock() - (lastRemoteFire[rName] or 0)
		if gap < minGapSec then
			task.wait(minGapSec - gap)
		end
		if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then
			return false
		end
		lastRemoteFire[rName] = os.clock()
		local args = { ... }
		local ok, res = pcall(function()
			if remoteObj:IsA("RemoteFunction") then
				return remoteObj:InvokeServer(table.unpack(args))
			end
			remoteObj:FireServer(table.unpack(args))
			return true
		end)
		return ok, res
	end

	local function asTable(v)
		if type(v) == "table" then return v end
		return {}
	end

	local function snapshotAttrs(attrNames)
		local snap = {}
		for _, name in ipairs(attrNames) do
			local v = getPlayerAttr(name)
			snap[name] = if v == nil then "__NIL__" else tostring(v)
		end
		return snap
	end

	local function attrsChanged(snap, attrNames)
		for _, name in ipairs(attrNames) do
			local v = getPlayerAttr(name)
			local cur = if v == nil then "__NIL__" else tostring(v)
			if snap[name] ~= cur then
				return true
			end
		end
		return false
	end

	local function waitForAttrDelta(snap, attrNames, maxWaitSec)
		local deadline = os.clock() + (maxWaitSec or 0.75)
		while os.clock() < deadline do
			if attrsChanged(snap, attrNames) then
				return true
			end
			task.wait(0.05)
		end
		return attrsChanged(snap, attrNames)
	end

	local DEFAULT_ONLINE_SEC = { 300, 900, 1800, 3600, 7200, 10800 }
	local function getOnlineThresholds()
		local rewardData = getSharedModule("RewardData")
		if rewardData and type(rewardData.Online) == "table" and #rewardData.Online > 0 then
			local out = {}
			for i, entry in ipairs(rewardData.Online) do
				local mins = if type(entry) == "table" then tonumber(entry.Minutes) else tonumber(entry)
				out[i] = (mins or 5) * 60
			end
			return out, rewardData
		end
		return DEFAULT_ONLINE_SEC, rewardData
	end

	local function listContains(arr, val)
		if type(arr) ~= "table" then return false end
		for _, v in ipairs(arr) do
			if v == val then return true end
		end
		return false
	end

	local function allKindsSupported(rewards, supported)
		if type(supported) ~= "table" or type(rewards) ~= "table" then return true end
		for _, rw in ipairs(rewards) do
			if type(rw) == "table" and rw.kind ~= nil and not supported[rw.kind] then
				return false
			end
		end
		return true
	end

	-- 1. ฟังก์ชันตรวจจับของรางวัลจริงทุกหมวด (Zero Heavy Scan · Real Thresholds)
	local function detectClaimableRewards(forceManual)
		local nowClk = os.clock()
		local det = {
			any = false,
			reasons = {},
			nextWakeIn = nil,
			targets = {
				onlineSlots = {},
				c8 = false,
				month = false,
				milestones = {},
				mail = false,
				bpRewards = false,
				bpMissions = false,
				achieveIds = {},
				questIds = {},
				newbieItems = {},
			}
		}

		local function noteNextWake(sec)
			if type(sec) == "number" and sec > 0 then
				if det.nextWakeIn == nil or sec < det.nextWakeIn then
					det.nextWakeIn = sec
				end
			end
		end

		-- 1.1 Rewards: Online Playtime + C8 + Monthly Check-in + Milestones
		local rewardsTbl = decodePlayerJson("RewardsJson")
		local onlineThresholds, rewardData = getOnlineThresholds()
		if type(rewardsTbl) == "table" then
			if type(rewardsTbl.C8) == "table" and rewardsTbl.C8.Can == true then
				if not isBackedOff("reward:c8", nowClk, forceManual) then
					det.targets.c8 = true
					det.any = true
					table.insert(det.reasons, "8-Day Check-in")
				else
					noteNextWake((backoffUntil["reward:c8"] or nowClk) - nowClk)
				end
			end

			if type(rewardsTbl.Month) == "table" then
				local monthTbl = rewardsTbl.Month
				local today = tonumber(monthTbl.Today)
				if today and today > 0 and not listContains(monthTbl.Days, today) then
					if not isBackedOff("reward:month", nowClk, forceManual) then
						det.targets.month = true
						det.any = true
						table.insert(det.reasons, "Monthly Check-in")
					else
						noteNextWake((backoffUntil["reward:month"] or nowClk) - nowClk)
					end
				end

				if rewardData and type(rewardData.Milestones) == "table" and #rewardData.Milestones > 0 then
					local dayCount = if type(monthTbl.Days) == "table" then #monthTbl.Days else 0
					for _, ms in ipairs(rewardData.Milestones) do
						local reqDays = if type(ms) == "table" then tonumber(ms.Days) else tonumber(ms)
						if reqDays and dayCount >= reqDays and not listContains(monthTbl.Miles, reqDays) then
							local bKey = "reward:mile:" .. tostring(reqDays)
							if not isBackedOff(bKey, nowClk, forceManual) then
								table.insert(det.targets.milestones, reqDays)
								det.any = true
								table.insert(det.reasons, "Milestone " .. tostring(reqDays) .. "d")
							else
								noteNextWake((backoffUntil[bKey] or nowClk) - nowClk)
							end
						end
					end
				end
			end

			if type(rewardsTbl.Online) == "table" then
				local gotMap = {}
				if type(rewardsTbl.Online.Got) == "table" then
					for _, slot in ipairs(rewardsTbl.Online.Got) do
						gotMap[slot] = true
					end
				end
				local elapsed = getOnlineElapsedSec(rewardsTbl.Online)
				local readyOnlineCount = 0
				for slot, reqSec in ipairs(onlineThresholds) do
					if not gotMap[slot] then
						if elapsed >= reqSec then
							local bKey = "reward:online:" .. tostring(slot)
							if not isBackedOff(bKey, nowClk, forceManual) then
								table.insert(det.targets.onlineSlots, slot)
								readyOnlineCount = readyOnlineCount + 1
								det.any = true
							else
								noteNextWake((backoffUntil[bKey] or nowClk) - nowClk)
							end
						else
							noteNextWake((reqSec - elapsed) + 1.5)
						end
					end
				end
				if readyOnlineCount > 0 then
					table.insert(det.reasons, "Online (" .. tostring(readyOnlineCount) .. ")")
				end
			end
		end

		-- 1.2 Mailbox
		local mailUnclaimed = tonumber(getPlayerAttr("MailUnclaimed")) or 0
		local mailReady = mailUnclaimed > 0
		if not mailReady then
			local mails = decodePlayerJson("MailJson")
			if type(mails) == "table" then
				for _, m in ipairs(mails) do
					if type(m) == "table" and not m.Claimed then
						if m.Silver ~= nil or m.Items ~= nil or m.Crystal ~= nil or m.Product ~= nil
							or m.Mount ~= nil or m.Pet ~= nil or m.Gear ~= nil or m.Skin ~= nil or m.GiveTitle ~= nil then
							mailReady = true
							break
						end
					end
				end
			end
		end
		if mailReady then
			if not isBackedOff("mail:claimall", nowClk, forceManual) then
				det.targets.mail = true
				det.any = true
				local mailLbl = if mailUnclaimed > 0 then ("Mailbox (" .. tostring(mailUnclaimed) .. ")") else "Mailbox"
				table.insert(det.reasons, mailLbl)
			else
				noteNextWake((backoffUntil["mail:claimall"] or nowClk) - nowClk)
			end
		end

		-- 1.3 Battle Pass (ข้ามอัตโนมัติถ้า ComingSoon.Is("battlepass") == true)
		local comingSoon = getSharedModule("ComingSoon")
		local bpDisabled = comingSoon and type(comingSoon.Is) == "function" and comingSoon.Is("battlepass") == true
		if not bpDisabled then
			local bpData = getSharedModule("BattlePassData")
			local bpTbl = decodePlayerJson("BattlePassJson")
			if type(bpTbl) == "table" and bpData then
				local ppl = tonumber(bpData.PointsPerLevel) or 100
				local maxLvl = tonumber(bpData.MaxLevel) or 30
				local bpLvl = math.clamp(math.floor((tonumber(bpTbl.Points) or 0) / ppl), 0, maxLvl)
				local freeMap = asTable(bpTbl.Free)
				local paidMap = asTable(bpTbl.Paid)
				local hasPremium = bpTbl.Premium == true
				if type(bpData.Rewards) == "table" then
					for lv = 1, bpLvl do
						local rw = bpData.Rewards[lv]
						if rw then
							local k = "L" .. tostring(lv)
							if (rw.Free and not freeMap[k]) or (hasPremium and rw.Premium and not paidMap[k]) then
								if not isBackedOff("bp:claimAll", nowClk, forceManual) then
									det.targets.bpRewards = true
									det.any = true
								else
									noteNextWake((backoffUntil["bp:claimAll"] or nowClk) - nowClk)
								end
								break
							end
						end
					end
				end
				local dailyProg = asTable(bpTbl.Daily)
				local dailyDone = asTable(bpTbl.DailyDone)
				local weeklyProg = asTable(bpTbl.Weekly)
				local weeklyDone = asTable(bpTbl.WeeklyDone)
				local function hasReadyMission(list, prog, done)
					if type(list) ~= "table" then return false end
					for _, m in ipairs(list) do
						if not done[m.Id] and (tonumber(prog[m.Id]) or 0) >= (tonumber(m.Count) or 1) then
							return true
						end
					end
					return false
				end
				if hasReadyMission(bpData.Daily, dailyProg, dailyDone) or hasReadyMission(bpData.Weekly, weeklyProg, weeklyDone) then
					if not isBackedOff("bp:missionAll", nowClk, forceManual) then
						det.targets.bpMissions = true
						det.any = true
					else
						noteNextWake((backoffUntil["bp:missionAll"] or nowClk) - nowClk)
					end
				end
			elseif (tonumber(getPlayerAttr("BattlePassReady")) or 0) > 0 then
				if not isBackedOff("bp:claimAll", nowClk, forceManual) then
					det.targets.bpRewards = true
					det.targets.bpMissions = true
					det.any = true
				end
			end
			if det.targets.bpRewards or det.targets.bpMissions then
				table.insert(det.reasons, "Battle Pass")
			end
		end

		-- 1.4 Achievements
		local myLvl = tonumber(getPlayerAttr("Level")) or 1
		local achData = getSharedModule("AchievementData")
		local achTbl = decodePlayerJson("AchieveJson")
		if achData and type(achTbl) == "table" then
			local got = asTable(achTbl.Got)
			local counts = asTable(achTbl.C)
			local allAch = achData.List or {}
			for _, ach in ipairs(allAch) do
				if ach.Id and not got[ach.Id] then
					local val = if ach.Type == "level" then myLvl else (tonumber(counts[ach.Type]) or 0)
					if val >= (tonumber(ach.Count) or 1) then
						local bKey = "ach:" .. tostring(ach.Id)
						if not isBackedOff(bKey, nowClk, forceManual) then
							table.insert(det.targets.achieveIds, ach.Id)
							det.any = true
						else
							noteNextWake((backoffUntil[bKey] or nowClk) - nowClk)
						end
					end
				end
			end
			if #det.targets.achieveIds > 0 then
				table.insert(det.reasons, "Achieve (" .. tostring(#det.targets.achieveIds) .. ")")
			end
		end

		-- 1.5 Completed Active Quests (Turn In & Claim ผ่าน PageQuest ได้จากทุกที่)
		local questData = getSharedModule("QuestData")
		local questsTbl = decodePlayerJson("QuestsJson")
		if questData and type(questData.Quests) == "table" and type(questsTbl) == "table" and type(questsTbl.Active) == "table" then
			local itemsTbl = nil
			for qid, prog in pairs(questsTbl.Active) do
				local q = questData.Quests[qid]
				if q then
					local val = tonumber(prog) or 0
					if q.Type == "collect" then
						if itemsTbl == nil then
							itemsTbl = decodePlayerJson("ItemsJson") or {}
						end
						val = tonumber(itemsTbl[q.Target]) or 0
					elseif q.Type == "level" then
						val = myLvl
					end
					if val >= (tonumber(q.Count) or 1) then
						local bKey = "quest:" .. tostring(qid)
						if not isBackedOff(bKey, nowClk, forceManual) then
							table.insert(det.targets.questIds, qid)
							det.any = true
						else
							noteNextWake((backoffUntil[bKey] or nowClk) - nowClk)
						end
					end
				end
			end
			if #det.targets.questIds > 0 then
				table.insert(det.reasons, "Quests (" .. tostring(#det.targets.questIds) .. ")")
			end
		end

		-- 1.6 Newbie Campaign (เฉพาะบัญชีที่ NewbieActive == true)
		if getPlayerAttr("NewbieActive") == true then
			local nbData = getSharedModule("NewbieCampaignData")
			local nbTbl = decodePlayerJson("NewbieJson")
			if nbData and type(nbTbl) == "table" then
				local nbClaimed = asTable(nbTbl.claimed)
				local onlineMin = (tonumber(nbTbl.online) or 0) / 60
				local supported = nbData.SupportedKinds
				local function queueNb(kind, id, rewards)
					if not allKindsSupported(rewards, supported) then return end
					local bKey = "nb:" .. kind .. ":" .. tostring(id)
					if not isBackedOff(bKey, nowClk, forceManual) then
						table.insert(det.targets.newbieItems, { kind = kind, id = id, bKey = bKey })
						det.any = true
					else
						noteNextWake((backoffUntil[bKey] or nowClk) - nowClk)
					end
				end
				for _, pt in ipairs(nbData.PlayTime or {}) do
					if not nbClaimed["time:" .. tostring(pt.id)] and onlineMin >= (tonumber(pt.min) or 0) then
						queueNb("time", pt.id, pt.rewards)
					end
				end
				for _, lvItem in ipairs(nbData.Levels or {}) do
					if not nbClaimed["level:" .. tostring(lvItem.id)] and myLvl >= (tonumber(lvItem.lv) or 0) then
						queueNb("level", lvItem.id, lvItem.rewards)
					end
				end
				local nbMissions = asTable(nbTbl.missions)
				for _, ms in ipairs(nbData.Missions or {}) do
					if not nbClaimed["mission:" .. tostring(ms.id)] and nbMissions[ms.id] then
						queueNb("mission", ms.id, ms.rewards)
					end
				end
				local claimedDayCnt = 0
				for k in pairs(nbClaimed) do
					if string.sub(k, 1, 4) == "day:" then
						claimedDayCnt = claimedDayCnt + 1
					end
				end
				local nbDay = tonumber(nbTbl.day) or 0
				local checkInList = nbData.CheckIn or {}
				if claimedDayCnt < nbDay and claimedDayCnt < #checkInList then
					local nextDay = claimedDayCnt + 1
					local entry = checkInList[nextDay]
					if entry and not nbClaimed["day:" .. tostring(nextDay)] then
						queueNb("day", tostring(nextDay), entry.rewards)
					end
				end
				if #det.targets.newbieItems > 0 then
					table.insert(det.reasons, "Newbie (" .. tostring(#det.targets.newbieItems) .. ")")
				end
			end
		end

		return det
	end

	-- 2. ฟังก์ชันเคลมแบบเจาะจง + เว้นระยะกัน Rate-Limit + ยืนยันผลจาก State จริง
	local claimingNow = false
	local scheduleSmartWake

	local function claimAll(reason, forceManual)
		if claimingNow then return false, 0 end
		local rFolder = ReplicatedStorage:FindFirstChild("Remotes")
		if not rFolder then return false, 0 end

		local det = detectClaimableRewards(forceManual)
		if not det.any then
			if forceManual and HUB.UI.ClaimStatusLabel then
				HUB.UI.ClaimStatusLabel.Text = string.format("สถานะ: ไม่มีรางวัลที่พร้อมเคลมตอนนี้ (เคลมสำเร็จ %d รอบ)", HUB.Stats.rewardsClaimed)
			end
			if type(scheduleSmartWake) == "function" then
				scheduleSmartWake(det.nextWakeIn)
			end
			return false, 0
		end

		claimingNow = true
		local verifiedClaims = 0
		local attemptedClaims = 0
		local claimedSummary = {}

		local function updateClaimedStats(labelTag)
			verifiedClaims = verifiedClaims + 1
			table.insert(claimedSummary, labelTag)
		end

		local t = det.targets

		-- 2.1 RewardAction (เว้น ≥0.58s ต่อคำสั่ง ป้องกัน server rate-limit drop)
		local rewardAction = rFolder:FindFirstChild("RewardAction")
		if rewardAction then
			if t.c8 then
				attemptedClaims = attemptedClaims + 1
				local snap = snapshotAttrs({ "RewardsJson", "RewardsReady" })
				fireWithSpacing(rewardAction, 0.58, "c8", nil)
				if waitForAttrDelta(snap, { "RewardsJson", "RewardsReady" }, 0.75) then
					clearBackoff("reward:c8")
					updateClaimedStats("8-Day")
				else
					markBackoff("reward:c8")
				end
			end

			if t.month then
				attemptedClaims = attemptedClaims + 1
				local snap = snapshotAttrs({ "RewardsJson", "RewardsReady" })
				fireWithSpacing(rewardAction, 0.58, "month", nil)
				if waitForAttrDelta(snap, { "RewardsJson", "RewardsReady" }, 0.75) then
					clearBackoff("reward:month")
					updateClaimedStats("Monthly")
				else
					markBackoff("reward:month")
				end
			end

			for _, days in ipairs(t.milestones) do
				attemptedClaims = attemptedClaims + 1
				local bKey = "reward:mile:" .. tostring(days)
				local snap = snapshotAttrs({ "RewardsJson", "RewardsReady" })
				fireWithSpacing(rewardAction, 0.58, "mile", days)
				if waitForAttrDelta(snap, { "RewardsJson", "RewardsReady" }, 0.75) then
					clearBackoff(bKey)
					updateClaimedStats("Milestone " .. tostring(days) .. "d")
				else
					markBackoff(bKey)
				end
			end

			for _, slot in ipairs(t.onlineSlots) do
				attemptedClaims = attemptedClaims + 1
				local bKey = "reward:online:" .. tostring(slot)
				local snap = snapshotAttrs({ "RewardsJson", "RewardsReady" })
				fireWithSpacing(rewardAction, 0.58, "online", slot)
				if waitForAttrDelta(snap, { "RewardsJson", "RewardsReady" }, 0.75) then
					clearBackoff(bKey)
					updateClaimedStats("Online #" .. tostring(slot))
				else
					markBackoff(bKey)
				end
			end
		end

		-- 2.2 MailAction (เคลม + ลบเฉพาะจดหมายที่เคลมแล้วเมื่อเคลมจริงเท่านั้น)
		local mailAction = rFolder:FindFirstChild("MailAction")
		if mailAction and t.mail then
			attemptedClaims = attemptedClaims + 1
			local snap = snapshotAttrs({ "MailUnclaimed", "MailJson" })
			fireWithSpacing(mailAction, 0.30, "claimall")
			if waitForAttrDelta(snap, { "MailUnclaimed", "MailJson" }, 0.85) then
				clearBackoff("mail:claimall")
				updateClaimedStats("Mailbox")
				fireWithSpacing(mailAction, 0.25, "deleteclaimed")
			else
				markBackoff("mail:claimall")
			end
		end

		-- 2.3 BattlePassAction
		local bpAction = rFolder:FindFirstChild("BattlePassAction")
		if bpAction and (t.bpRewards or t.bpMissions) then
			if t.bpRewards then
				attemptedClaims = attemptedClaims + 1
				local snap = snapshotAttrs({ "BattlePassJson", "BattlePassReady" })
				fireWithSpacing(bpAction, 0.28, "claimAll")
				if waitForAttrDelta(snap, { "BattlePassJson", "BattlePassReady" }, 0.75) then
					clearBackoff("bp:claimAll")
					updateClaimedStats("BP Rewards")
				else
					markBackoff("bp:claimAll")
				end
			end
			if t.bpMissions then
				attemptedClaims = attemptedClaims + 1
				local snap = snapshotAttrs({ "BattlePassJson", "BattlePassReady" })
				fireWithSpacing(bpAction, 0.28, "missionAll")
				if waitForAttrDelta(snap, { "BattlePassJson", "BattlePassReady" }, 0.75) then
					clearBackoff("bp:missionAll")
					updateClaimedStats("BP Missions")
				else
					markBackoff("bp:missionAll")
				end
			end
		end

		-- 2.4 AchieveAction
		local achAction = rFolder:FindFirstChild("AchieveAction")
		if achAction and #t.achieveIds > 0 then
			local snap = snapshotAttrs({ "AchieveJson", "AchieveReady" })
			for _, achId in ipairs(t.achieveIds) do
				attemptedClaims = attemptedClaims + 1
				fireWithSpacing(achAction, 0.22, "claim", achId, false)
			end
			if waitForAttrDelta(snap, { "AchieveJson", "AchieveReady" }, 0.85) then
				local afterAch = decodePlayerJson("AchieveJson")
				local gotAfter = if afterAch then asTable(afterAch.Got) else {}
				local okCount = 0
				for _, achId in ipairs(t.achieveIds) do
					if gotAfter[achId] then
						clearBackoff("ach:" .. tostring(achId))
						okCount = okCount + 1
					else
						markBackoff("ach:" .. tostring(achId))
					end
				end
				if okCount > 0 then
					updateClaimedStats("Achieve x" .. tostring(okCount))
				end
			else
				for _, achId in ipairs(t.achieveIds) do
					markBackoff("ach:" .. tostring(achId))
				end
			end
		end

		-- 2.5 QuestAction ("claim", qid)
		local questAction = rFolder:FindFirstChild("QuestAction")
		if questAction and #t.questIds > 0 then
			local snap = snapshotAttrs({ "QuestsJson" })
			for _, qid in ipairs(t.questIds) do
				attemptedClaims = attemptedClaims + 1
				fireWithSpacing(questAction, 0.25, "claim", qid)
			end
			if waitForAttrDelta(snap, { "QuestsJson" }, 0.85) then
				local afterQ = decodePlayerJson("QuestsJson")
				local activeAfter = if afterQ then asTable(afterQ.Active) else {}
				local okCount = 0
				for _, qid in ipairs(t.questIds) do
					if activeAfter[qid] == nil then
						clearBackoff("quest:" .. tostring(qid))
						okCount = okCount + 1
					else
						markBackoff("quest:" .. tostring(qid))
					end
				end
				if okCount > 0 then
					updateClaimedStats("Quest x" .. tostring(okCount))
				end
			else
				for _, qid in ipairs(t.questIds) do
					markBackoff("quest:" .. tostring(qid))
				end
			end
		end

		-- 2.6 NewbieCampaign (InvokeServer คืนผล true/false ตรงจากเซิร์ฟเวอร์)
		local newbieRemote = rFolder:FindFirstChild("NewbieCampaign")
		if newbieRemote and #t.newbieItems > 0 then
			local nbOkCount = 0
			for _, item in ipairs(t.newbieItems) do
				attemptedClaims = attemptedClaims + 1
				local callOk, srvOk = fireWithSpacing(newbieRemote, 0.25, "claim", item.kind, item.id)
				if callOk and srvOk == true then
					clearBackoff(item.bKey)
					nbOkCount = nbOkCount + 1
				else
					markBackoff(item.bKey)
				end
			end
			if nbOkCount > 0 then
				updateClaimedStats("Newbie x" .. tostring(nbOkCount))
			end
		end

		-- อัปเดตสถิติเฉพาะเมื่อมีการเคลมสำเร็จจริงเท่านั้น!
		if verifiedClaims > 0 then
			HUB.Stats.rewardsClaimed = HUB.Stats.rewardsClaimed + verifiedClaims
			local sumStr = table.concat(claimedSummary, ", ")
			local modeWord = if HUB.Config.autoClaim then "ตรวจจับอัตโนมัติ" else "กำหนดเอง"
			if HUB.UI.ClaimStatusLabel then
				HUB.UI.ClaimStatusLabel.Text = string.format(
					"สถานะ: %s · เคลมสำเร็จ %d รอบ (%s) [%s]",
					modeWord,
					HUB.Stats.rewardsClaimed,
					os.date("%H:%M:%S"),
					sumStr
				)
			end
			if HUB.UI.StatRewardCount then
				HUB.UI.StatRewardCount.Text = tostring(HUB.Stats.rewardsClaimed) .. " รอบ"
			end
		elseif attemptedClaims > 0 and HUB.UI.ClaimStatusLabel then
			local infoTag = if reason and reason ~= "" then (" (" .. tostring(reason) .. ")") else ""
			HUB.UI.ClaimStatusLabel.Text = string.format(
				"สถานะ: รอเซิร์ฟเวอร์/คูลดาวน์%s · เคลมแล้ว %d รอบ",
				infoTag,
				HUB.Stats.rewardsClaimed
			)
		end

		claimingNow = false

		if HUB.Config.autoClaim and type(scheduleSmartWake) == "function" then
			local postDet = detectClaimableRewards(false)
			scheduleSmartWake(postDet.nextWakeIn)
		end

		return verifiedClaims > 0, verifiedClaims
	end

	HUB.ClaimAllRewards = claimAll
	HUB.DetectClaimableRewards = detectClaimableRewards

	-- 3. Adaptive Smart Timer (ปลุกเฉพาะตอนถึงเวลา Online Slot หรือหมด Backoff · ไม่ polling ถี่)
	local wakeGeneration = 0
	scheduleSmartWake = function(delaySec)
		wakeGeneration = wakeGeneration + 1
		local myGen = wakeGeneration
		if not HUB.Alive or not HUB.Config.autoClaim then return end
		if type(delaySec) ~= "number" or delaySec <= 0 then return end
		local cappedDelay = math.clamp(delaySec, 2, 180)
		task.delay(cappedDelay, function()
			if myGen ~= wakeGeneration or not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then
				return
			end
			if HUB.Config.autoClaim then
				claimAll("Timer")
			end
		end)
	end

	-- 4. Reactive Event Listeners (Debounce 0.25s · เชื่อมทั้ง LocalPlayer และ LumiPrivateData)
	local scheduled = false
	local lastItemQuestCheck = 0
	local function triggerReactiveClaim(attrName)
		if not HUB.Alive or not HUB.Config.autoClaim then return end
		if attrName == "RewardsJson" or attrName == "RewardsReady" then
			clearBackoffPrefix("reward:")
		elseif attrName == "MailJson" or attrName == "MailUnclaimed" then
			clearBackoffPrefix("mail:")
		elseif attrName == "BattlePassJson" or attrName == "BattlePassReady" then
			clearBackoffPrefix("bp:")
		elseif attrName == "AchieveJson" or attrName == "AchieveReady" then
			clearBackoffPrefix("ach:")
		elseif attrName == "QuestsJson" then
			clearBackoffPrefix("quest:")
		elseif attrName == "NewbieJson" or attrName == "NewbieActive" then
			clearBackoffPrefix("nb:")
		end
		if scheduled then return end
		scheduled = true
		task.delay(0.25, function()
			scheduled = false
			if not HUB.Alive or not HUB.Config.autoClaim or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
			local det = detectClaimableRewards(false)
			if det.any then
				claimAll(table.concat(det.reasons, ", "))
			else
				scheduleSmartWake(det.nextWakeIn)
			end
		end)
	end

	local function hasActiveCollectQuest()
		local qd = getSharedModule("QuestData")
		local qt = decodePlayerJson("QuestsJson")
		if not qd or type(qd.Quests) ~= "table" or type(qt) ~= "table" or type(qt.Active) ~= "table" then
			return false
		end
		for qid in pairs(qt.Active) do
			local q = qd.Quests[qid]
			if q and q.Type == "collect" then
				return true
			end
		end
		return false
	end

	local rewardSignals = {
		"RewardsReady",
		"RewardsJson",
		"MailUnclaimed",
		"MailJson",
		"BattlePassReady",
		"BattlePassJson",
		"AchieveReady",
		"AchieveJson",
		"QuestsJson",
		"NewbieActive",
		"NewbieJson",
		"Level",
	}

	local hookedTargets = {}
	local function bindRewardListenersOn(inst)
		if not inst or hookedTargets[inst] then return end
		hookedTargets[inst] = true
		for _, attr in ipairs(rewardSignals) do
			HUB:AddConnection(inst:GetAttributeChangedSignal(attr):Connect(function()
				triggerReactiveClaim(attr)
			end))
		end
		HUB:AddConnection(inst:GetAttributeChangedSignal("ItemsJson"):Connect(function()
			if not HUB.Alive or not HUB.Config.autoClaim then return end
			local nowClk = os.clock()
			if nowClk - lastItemQuestCheck < 0.8 then return end
			lastItemQuestCheck = nowClk
			if hasActiveCollectQuest() then
				triggerReactiveClaim("QuestsJson")
			end
		end))
	end

	bindRewardListenersOn(LocalPlayer)
	local initLpd = getLumiPrivateData()
	if initLpd then
		bindRewardListenersOn(initLpd)
	else
		local pgui = LocalPlayer:FindFirstChildOfClass("PlayerGui")
		if pgui then
			HUB:AddConnection(pgui.ChildAdded:Connect(function(ch)
				if ch.Name == "LumiPrivateData" then
					lpdRef = ch
					bindRewardListenersOn(ch)
				end
			end))
		end
	end

	-- 5. Initial Check on Startup / Boot
	task.defer(function()
		task.wait(2.0)
		if HUB.Alive and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN and HUB.Config.autoClaim then
			local det = detectClaimableRewards(false)
			if det.any then
				claimAll(table.concat(det.reasons, ", "))
			else
				scheduleSmartWake(det.nextWakeIn)
			end
		end
	end)
end

-- =========================================================================
-- 9.30 Auto Lock & Auto Sell Workers (Event-Driven, Zero Heavy Scan)
-- =========================================================================
do
	local _lockScanThread = nil
	local _lastAutoLockSig = nil
	local _lastAutoLockRawLocks = nil
	local _lastAutoLockFireAt = 0

	local function shouldItemBeLocked(id, data, wantTiers, wantStars, equipRules, specKeys, GearData, GearUtil)
		if type(data) ~= "table" then return false, "invalid_data" end
		local eval = HUB.ItemTier and HUB.ItemTier.EvaluateGear and HUB.ItemTier.EvaluateGear(id, data)
		if not eval then return false, "eval_nil" end

		GearData = GearData or HUB.GearData
		GearUtil = GearUtil or HUB.GearUtil
		if type(specKeys) ~= "table" or next(specKeys) == nil then
			specKeys = (GearData and GearData.SpecialKeys) or {}
		end

		-- ด่านที่ 1 (Main Tab): ไล่ตรวจสอบตามลำดับบนลงล่างของแท็บ Main (1. Grade → 2. Star → 3. GameTier → 4. Set)
		-- ทุกมิติที่ผู้ใช้เลือกต้องผ่านครบ (AND Logic) ก่อนส่งต่อไปกรองในแท็บย่อยตามประเภทอุปกรณ์
		local wantGameTiers = HUB.Config.autoLockGameTiers or {}
		local wantSets = HUB.Config.autoLockSets or {}
		local resolved = eval.Resolved or (GearUtil and GearUtil.Resolve and GearUtil.Resolve(id, { [id] = data }))
		local itemTier = tonumber(data.T) or (eval and tonumber(eval.Tier)) or (resolved and tonumber(resolved.Tier))
		local itemSetId = data.S or (eval and eval.SetId) or (resolved and resolved.SetId)

		-- ตรวจสอบว่ามีการเลือกตัวกรองในแต่ละมิติหรือไม่
		local hasGradeFilter = false
		for _, v in pairs(wantTiers or {}) do
			if v == true then hasGradeFilter = true break end
		end

		local hasStarFilter = false
		for _, v in pairs(wantStars or {}) do
			if v == true then hasStarFilter = true break end
		end

		local hasGameTierFilter = false
		for _, v in pairs(wantGameTiers) do
			if v == true then hasGameTierFilter = true break end
		end

		local hasSetFilter = false
		for _, v in pairs(wantSets) do
			if v == true then hasSetFilter = true break end
		end

		-- ถ้าไม่ได้เลือกเงื่อนไขใดๆ ในแท็บ Main เลย = ไม่ล็อค
		if not hasGradeFilter and not hasStarFilter and not hasGameTierFilter and not hasSetFilter then
			return false, "main_empty"
		end

		-- ลำดับที่ 1: ตรวจสอบเกรด Tierlist (F..SS)
		if hasGradeFilter then
			local matchGrade = (eval.Grade and wantTiers[eval.Grade] == true)
			if not matchGrade then
				return false, "main_grade"
			end
		end

		-- ลำดับที่ 2: ตรวจสอบระดับดาว (Silver, Gold, Rainbow)
		if hasStarFilter then
			local matchStar = (eval.Star and wantStars[eval.Star] == true)
			if not matchStar then
				return false, "main_star"
			end
		end

		-- ลำดับที่ 3: ตรวจสอบระดับ Tier ในเกม (I - VI)
		if hasGameTierFilter then
			local matchGameTier = false
			if itemTier and (wantGameTiers[itemTier] == true or wantGameTiers[tostring(itemTier)] == true) then
				matchGameTier = true
			end
			if not matchGameTier then
				return false, "main_gametier"
			end
		end

		-- ลำดับที่ 4: ตรวจสอบเซ็ตอุปกรณ์ (Equipment Sets)
		if hasSetFilter then
			local matchSet = false
			if wantSets.all == true then
				matchSet = true
			elseif itemSetId and wantSets[itemSetId] == true then
				matchSet = true
			elseif not itemSetId and wantSets.none == true then
				-- ไอเทมที่ไม่มีเซ็ต (อาวุธ, แหวน, เกราะ T1-T4)
				matchSet = true
			end
			if not matchSet then
				return false, "main_set"
			end
		end

		-- ด่านที่ 2 (Category Sub-Tab): กรองเงื่อนไขเฉพาะประเภทอุปกรณ์
		local grp = (resolved and GearData and type(GearData.GroupOf) == "function" and GearData.GroupOf(resolved))
		if grp == "WeaponPhys" then
			local idLower = string.lower(tostring(data.Id or (resolved and resolved.Id) or id or ""))
			if (resolved and (resolved.SubKind == "bow" or resolved.WeaponType == "bow" or resolved.IsRevolver == true or resolved.AttackType == "ranged"))
				or idLower:find("bow") or idLower:find("revolver") then
				grp = "WeaponPhysRanged"
			else
				grp = "WeaponPhysMelee"
			end
		end
		local rule = grp and equipRules and equipRules[grp]

		-- ถ้าไม่ได้เปิดใช้งานเงื่อนไขเฉพาะหมวดหมู่นี้ ([OFF]) = ผ่านทันทีตามเกณฑ์ Main Tab
		if not rule or rule.enabled ~= true then
			return true, "subtab_off_pass"
		end

		local options = data.O or {}

		-- ด่านย่อย 1: ตรวจสอบสเตตัสต้องห้าม (Forbidden Stats)
		if type(rule.forbidden) == "table" then
			for optK, isForb in pairs(rule.forbidden) do
				if isForb == true and options[optK] ~= nil then
					return false, "subtab_forbidden"
				end
			end
		end

		-- ด่านย่อย 2: ตรวจหา Special Option ของไอเทม
		local hasWantedTable = (type(rule.wantedSpecials) == "table")
		local specialSource = hasWantedTable and rule.wantedSpecials or (type(rule.special) == "table" and rule.special or nil)
		local hasWantedSpecialSelection = false
		if specialSource then
			for _, v in pairs(specialSource) do
				if v == true then hasWantedSpecialSelection = true break end
			end
		end

		local itemSpecialKey = nil
		for optK, _ in pairs(options) do
			if specKeys[optK] then
				itemSpecialKey = optK
				break
			end
		end

		if itemSpecialKey then
			-- กรณีไม่ได้ติ๊กเลือก Special Option ใดๆ เลยในหัวข้อที่ 1 (เช่น เปิดหมวดเพื่อกรองเฉพาะ Forbidden Stats) -> ผ่านทันที
			if not hasWantedSpecialSelection then
				return true, "subtab_pass"
			end

			-- ไอเทมมี Special Option: ตรวจสอบว่าผู้ใช้ติ๊กเลือกเก็บออปชันนี้ไว้ที่ด้านบนหรือไม่
			local isWanted = (specialSource ~= nil and specialSource[itemSpecialKey] == true)
			if not isWanted then
				return false, "subtab_special"
			end

			-- ตรวจสอบสเตตัสสุ่มของการ์ดออปชันนี้
			local sConf = rule.specialStats and rule.specialStats[itemSpecialKey]
			local wantStats = (sConf and sConf.stats) or {}
			local minMatch = (sConf and tonumber(sConf.minMatch)) or 0

			local hasStatSelection = false
			for _, w in pairs(wantStats) do
				if w == true then hasStatSelection = true break end
			end

			-- "ถ้าไม่เลือกก็จะไม่กรอง": หากไม่ได้เลือกสเตตัสสุ่มใดๆ หรือ minMatch <= 0 -> ล็อคทันที
			if not hasStatSelection or minMatch <= 0 then
				return true, "subtab_pass"
			end

			local matchCount = 0
			for optK, _ in pairs(options) do
				if not specKeys[optK] and wantStats[optK] == true then
					matchCount = matchCount + 1
				end
			end
			if matchCount >= minMatch then
				return true, "subtab_pass"
			end
			return false, "subtab_stats"
		else
			-- ไอเทมไม่มี Special Option เลย: หากผู้ใช้ระบุ Special Option ที่ต้องการไว้ จะไม่ผ่านเกณฑ์
			if hasWantedSpecialSelection then
				return false, "subtab_special"
			end
			return true, "subtab_pass"
		end
	end
	HUB.ShouldItemBeLocked = shouldItemBeLocked

	local function runAutoLockCheck()
		if not HUB.Alive or not HUB.Config.autoLock or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return false, 0 end
		local gearJson = HUB.GetDecodedAttrJson("GearJson", true)
		local locksJson, rawLocks = HUB.GetDecodedAttrJson("LocksJson", true)
		if type(gearJson) ~= "table" or type(locksJson) ~= "table" then return false, 0 end

		local wantTiers = HUB.Config.autoLockTiers or {}
		local wantStars = HUB.Config.autoLockStars or {}
		local equipRules = HUB.Config.autoLockEquipRules or {}
		local toLock = {}

		local GearData = HUB.GearData
		local GearUtil = HUB.GearUtil
		local specKeys = (GearData and GearData.SpecialKeys) or {}

		for id, data in pairs(gearJson) do
			if not locksJson[id] and type(data) == "table" then
				if shouldItemBeLocked(id, data, wantTiers, wantStars, equipRules, specKeys, GearData, GearUtil) then
					table.insert(toLock, id)
				end
			end
		end

		if #toLock > 0 then
			if not HUB.Config.autoLock or not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return false, 0 end
			table.sort(toLock)
			local sig = table.concat(toLock, ",")
			local nowClk = os.clock()
			if sig == _lastAutoLockSig and rawLocks == _lastAutoLockRawLocks and (nowClk - _lastAutoLockFireAt) < 1.2 then
				return false, 0
			end
			local rem = ReplicatedStorage:FindFirstChild("Remotes")
			local bagLock = rem and rem:FindFirstChild("BagLock")
			if bagLock then
				_lastAutoLockSig = sig
				_lastAutoLockRawLocks = rawLocks
				_lastAutoLockFireAt = nowClk
				bagLock:FireServer(toLock, true)
				if HUB.UI and HUB.UI.LockStatusLabel then
					HUB.UI.LockStatusLabel.Text = string.format("สถานะ: เปิดใช้งาน (ล็อคล่าสุด %d ชิ้น)", #toLock)
				end
				warn(string.format("[Hunting Together Hub] Auto Lock: ล็อคอุปกรณ์ %d ชิ้น สำเร็จ!", #toLock))
				return true, #toLock
			end
		end
		return false, 0
	end
	HUB.RunAutoLockCheck = runAutoLockCheck

	-- Event-driven watcher: ดักทั้ง GearJson (ได้ของใหม่) และ LocksJson (ปลดล็อคเองในกระเป๋า) ทั้งบน LocalPlayer และ LumiPrivateData
	local function scheduleAutoLockScan(delaySec)
		if not HUB.Alive or not HUB.Config.autoLock or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
		if _lockScanThread then
			pcall(task.cancel, _lockScanThread)
			_lockScanThread = nil
		end
		_lockScanThread = task.delay(delaySec or 0.35, function()
			_lockScanThread = nil
			if HUB.Alive and HUB.Config.autoLock and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN then
				runAutoLockCheck()
			end
		end)
	end

	local _boundLockContainers = setmetatable({}, { __mode = "k" })
	local function bindAutoLockSignalsOn(inst)
		if not inst or _boundLockContainers[inst] then return end
		_boundLockContainers[inst] = true
		HUB:AddConnection(inst:GetAttributeChangedSignal("GearJson"):Connect(function()
			scheduleAutoLockScan(0.35)
		end))
		HUB:AddConnection(inst:GetAttributeChangedSignal("LocksJson"):Connect(function()
			scheduleAutoLockScan(0.35)
		end))
	end

	bindAutoLockSignalsOn(LocalPlayer)
	local pguiLock = PlayerGui or LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if pguiLock then
		local lpdLock = pguiLock:FindFirstChild("LumiPrivateData")
		if lpdLock then
			bindAutoLockSignalsOn(lpdLock)
		end
		HUB:AddConnection(pguiLock.ChildAdded:Connect(function(ch)
			if ch.Name == "LumiPrivateData" then
				bindAutoLockSignalsOn(ch)
				scheduleAutoLockScan(0.35)
			end
		end))
	end

	-- Initial Startup Scan: สแกนล็อคของในกระเป๋าทันทีที่โหลดสคริปต์หากเปิด Auto Lock ไว้
	task.defer(function()
		task.wait(1.5)
		if HUB.Alive and HUB.Config.autoLock and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN then
			runAutoLockCheck()
		end
	end)

	-- -------------------- Auto Salvage Worker --------------------
	local _isSalvagingRoutine = false
	local _lastSalvageTime = 0

	local function refreshSalvageStatusLabel(customText)
		if not HUB.UI.SalvageStatusLabel then return end
		if customText then
			HUB.UI.SalvageStatusLabel.Text = customText
			return
		end
		local stats = getBagStats()
		local thresh = HUB.Config.autoSalvageThresholdPct or 85
		if HUB.Config.autoSalvage then
			HUB.UI.SalvageStatusLabel.Text = string.format("สถานะ: พร้อมทำงาน · ย่อยเมื่อเต็ม >= %d%% (ปัจจุบัน: %d%% [%d/%d])", thresh, stats.pct, stats.used, stats.max)
		else
			HUB.UI.SalvageStatusLabel.Text = string.format("สถานะ: ปิดใช้งาน (ความจุกระเป๋า: %d%% [%d/%d])", stats.pct, stats.used, stats.max)
		end
	end
	HUB.RefreshSalvageStatusLabel = refreshSalvageStatusLabel

	-- ปิดหน้าต่าง "Salvage Complete" (คลิกปุ่ม OK / KitButton) อัตโนมัติหลังย่อยของ
	local function dismissSalvageResultModal()
		pcall(function()
			local salvageGui = PlayerGui:FindFirstChild("LumiSalvageResult")
			if not salvageGui then return end
			local holder = salvageGui:FindFirstChild("Holder")
			if not holder then return end
			local popupLayer = holder:FindFirstChild("PopupLayer")
			if not popupLayer then return end
			local miniWindow = popupLayer:FindFirstChild("MiniWindow")
			local body = miniWindow and miniWindow:FindFirstChild("Body")
			local kitBtn = body and body:FindFirstChild("KitButton")
			if kitBtn then
				local FIRESIGNAL = rawget(EXEC.env, "firesignal")
				if type(FIRESIGNAL) == "function" then
					pcall(FIRESIGNAL, kitBtn.MouseButton1Click)
				end
				for _, conn in ipairs(getconnections(kitBtn.MouseButton1Click)) do
					pcall(function() conn:Fire() end)
				end
			end
			-- Fallback: ยิง connection ของ PopupLayer หากมีอยู่
			if holder:FindFirstChild("PopupLayer") then
				for _, conn in ipairs(getconnections(popupLayer.MouseButton1Click)) do
					pcall(function() conn:Fire() end)
				end
			end
		end)
	end

	-- Reactive Listener: ตรวจจับและปิดหน้าต่าง Salvage Complete ทันทีที่ PopupLayer ถูกสร้างขึ้นมา
	pcall(function()
		local salvageGui = PlayerGui:WaitForChild("LumiSalvageResult", 10)
		if salvageGui then
			local holder = salvageGui:WaitForChild("Holder", 5)
			if holder then
				HUB:AddConnection(holder.ChildAdded:Connect(function(child)
					if child.Name == "PopupLayer" then
						task.wait(0.08)
						dismissSalvageResultModal()
					end
				end))
			end
		end
	end)

	local function runAutoSalvageRoutine()
		if _isSalvagingRoutine or not HUB.Alive or not HUB.Config.autoSalvage or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
		_isSalvagingRoutine = true
		HUB.IsSalvagingRoutineActive = true

		local ok, err = pcall(function()
			-- 1. Safety Pre-Lock Gate: ตรวจสอบและล็อคไอเทมใหม่ตามเงื่อนไข Auto-Lock ก่อนเสมอ
			if HUB.Config.autoLock and runAutoLockCheck then
				local lockedAny, lockCount = runAutoLockCheck()
				if lockedAny and lockCount > 0 then
					task.wait(0.2)
				end
			end

			-- 2. ดึงข้อมูลกระเป๋าและไอเทมปัจจุบัน
			local gearJson = HUB.GetDecodedAttrJson("GearJson", true)
			local locksJson = HUB.GetDecodedAttrJson("LocksJson", true)
			local equipJson = HUB.GetDecodedAttrJson("EquipJson", true)

			if type(gearJson) ~= "table" or type(locksJson) ~= "table" then
				return
			end

			local equippedSet = {}
			local wepId = LocalPlayer:GetAttribute("WeaponId")
			if type(wepId) == "string" and wepId ~= "" then
				equippedSet[wepId] = true
			end
			if type(equipJson) == "table" then
				for _, eqId in pairs(equipJson) do
					if type(eqId) == "string" and eqId ~= "" then
						equippedSet[eqId] = true
					end
				end
			end

			local wantTiers = HUB.Config.autoLockTiers or {}
			local wantStars = HUB.Config.autoLockStars or {}
			local equipRules = HUB.Config.autoLockEquipRules or {}
			local GearData = HUB.GearData
			local GearUtil = HUB.GearUtil
			local specKeys = (GearData and GearData.SpecialKeys) or {}

			local salvageList = {}
			for id, data in pairs(gearJson) do
				if type(data) == "table" and not locksJson[id] and not equippedSet[id] then
					-- ดึงระดับ Tier ของไอเทม (ตัวเกมอนุญาตเฉพาะ Tier 1-5)
					local tier = tonumber(data.T)
					if not tier and GearUtil and GearUtil.Resolve then
						local resolved = GearUtil.Resolve(id, { [id] = data })
						tier = resolved and tonumber(resolved.Tier)
					end

					if tier and tier >= 1 and tier <= 5 then
						local isProtected = false
						if HUB.Config.autoLock and shouldItemBeLocked(id, data, wantTiers, wantStars, equipRules, specKeys, GearData, GearUtil) then
							isProtected = true
						end
						if not isProtected then
							table.insert(salvageList, id)
						end
					end
				end
			end

			if #salvageList > 0 then
				local rem = ReplicatedStorage:FindFirstChild("Remotes")
				local bagSalvage = rem and rem:FindFirstChild("BagSalvage")
				if bagSalvage then
					bagSalvage:FireServer(salvageList)
					warn(string.format("[Hunting Together Hub] Auto Salvage: ส่งคำสั่งย่อยอุปกรณ์ %d ชิ้น สำเร็จ!", #salvageList))
					_lastSalvageTime = os.clock()

					-- ปิดหน้าต่างผลลัพธ์ Salvage Complete (ปุ่ม OK) อัตโนมัติทันที
					task.spawn(function()
						local t0 = os.clock()
						while os.clock() - t0 < 2.0 and HUB.Alive do
							dismissSalvageResultModal()
							local salvageGui = PlayerGui:FindFirstChild("LumiSalvageResult")
							local holder = salvageGui and salvageGui:FindFirstChild("Holder")
							if not (holder and holder:FindFirstChild("PopupLayer")) then
								if os.clock() - t0 > 0.3 then break end
							end
							task.wait(0.1)
						end
					end)

					task.wait(0.3)
					local curStats = getBagStats()
					if HUB.UI.SalvageStatusLabel then
						HUB.UI.SalvageStatusLabel.Text = string.format("สถานะ: ย่อยสำเร็จ %d ชิ้น (กระเป๋า: %d%% [%d/%d])", #salvageList, curStats.pct, curStats.used, curStats.max)
					end
				end
			else
				local curStats = getBagStats()
				if HUB.UI.SalvageStatusLabel then
					HUB.UI.SalvageStatusLabel.Text = string.format("สถานะ: กระเป๋า %d%% แต่ไม่มีอุปกรณ์ T1-5 ที่ย่อยได้ (ล็อค/สวม/T6)", curStats.pct)
				end
			end
		end)

		if not ok and err then
			warn("[Hunting Together Hub] Auto Salvage Routine Error: " .. tostring(err))
		end

		_isSalvagingRoutine = false
		HUB.IsSalvagingRoutineActive = false
		task.delay(3.0, function()
			if not _isSalvagingRoutine then
				refreshSalvageStatusLabel()
			end
		end)
	end
	HUB.RunAutoSalvageRoutine = runAutoSalvageRoutine

	-- -------------------- Auto Sell Worker --------------------
	local _isSellingRoutine = false
	local _cancelSellRoutine = false
	local _lastSellCheck = 0

	local function cancelAutoSellRoutine()
		_cancelSellRoutine = true
		_isSellingRoutine = false
		HUB.IsSellingRoutineActive = false
		HUB.SellRoutineStartTime = nil
		pcall(function()
			local char = LocalPlayer.Character
			local root = char and char:FindFirstChild("HumanoidRootPart")
			local hum = char and char:FindFirstChildOfClass("Humanoid")
			if root then root.Anchored = false end
			if hum then hum:Move(Vector3.zero, false) end
			setSprinting(false)
		end)
		warn("[Hunting Together Hub] Auto Sell: ยกเลิกลูปขายของ")
		if not HUB.IsBossRoutineActive and not HUB.IsWorldBossRoutineActive and not (HUB.Config.autoWorldBoss and HUB.IsWorldBossEventActive and HUB.IsWorldBossEventActive()) then
			if not HUB.Config.autoFarmBoss then
				clearOrigin()
			end
		end
	end
	HUB.CancelAutoSellRoutine = cancelAutoSellRoutine

	local function runAutoSellRoutine(forceRun)
		if _isSellingRoutine or not HUB.Alive or HUB.IsBossRoutineActive or HUB.IsWorldBossRoutineActive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
		if HUB.IsWorldBossBusy() then
			if HUB.UI.SellStatusLabel and HUB.Config.autoSell then
				HUB.UI.SellStatusLabel.Text = "สถานะ: พักการทำงาน (กำลังลุย World Boss)"
			end
			return
		end
		if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then
			if HUB.UI.SellStatusLabel and HUB.Config.autoSell then
				HUB.UI.SellStatusLabel.Text = "สถานะ: พักการทำงาน (อยู่ในดันเจี้ยน)"
			end
			return
		end
		if not forceRun and not HUB.Config.autoSell then return end
		local char = LocalPlayer.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if not root or not hum or hum.Health <= 0 then return end

		-- 0. Salvage Pre-Check Gate: หากเปิด Auto Salvage ให้ย่อยอุปกรณ์กลางจุดฟาร์มก่อนเสมอ (Location-Independent)
		if not forceRun and HUB.Config.autoSalvage and runAutoSalvageRoutine and not _isSalvagingRoutine and not HUB.IsSalvagingRoutineActive then
			if HUB.UI.SellStatusLabel then
				HUB.UI.SellStatusLabel.Text = "สถานะ: ย่อยอุปกรณ์เบื้องหลังก่อนวาร์ป..."
			end
			runAutoSalvageRoutine()
			task.wait(0.4)
			-- ตรวจสอบว่ายังมีไอเทมที่เข้าเกณฑ์ขายหรือไม่ (Junk หรือ Gear ที่ไม่ได้ย่อย)
			local canSell = hasSellableItems()
			if not canSell then
				local afterStats = getBagStats()
				if HUB.UI.SellStatusLabel then
					HUB.UI.SellStatusLabel.Text = string.format("สถานะ: ย่อยอุปกรณ์สำเร็จ กระเป๋าว่างแล้ว (%d%%) · ไม่มีของต้องขาย ข้ามการวาร์ป", afterStats.pct)
				end
				return
			end
		else
			if HUB.Config.autoLock and runAutoLockCheck then
				local lockedAny, lockCount = runAutoLockCheck()
				if lockedAny and lockCount > 0 then
					task.wait(0.25)
				end
			end
			local canSell = hasSellableItems()
			if not canSell and not forceRun then
				return
			end
		end

		_isSellingRoutine = true
		_cancelSellRoutine = false
		HUB.IsSellingRoutineActive = true
		HUB.SellRoutineStartTime = os.clock()

		local success, err = pcall(function()
			local function shouldAbort()
				if not HUB.Alive or not HUB.Config.autoSell or _cancelSellRoutine or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return true end
				if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then return true end
				if HUB.IsWorldBossBusy() then return true end
				return false
			end

			if shouldAbort() then return end

			if HUB.UI.SellStatusLabel then
				HUB.UI.SellStatusLabel.Text = "สถานะ: เริ่มต้นลูปขายของ... กำลังเดินทางไป Merchant"
			end

			captureOriginIfNeeded()
			local LumiMenuToggle = LocalPlayer:FindFirstChild("LumiMenuToggle")
			local alreadyInTown = (root.Position.Z > -200)

			-- 1. ปิด Auto-Hunt ชั่วคราวและปลดล็อกเป้าหมายเพื่อให้วาร์ปและเดินในเมืองได้อย่างราบรื่น
			if HUB.DisableGameAutoPlay then
				HUB.DisableGameAutoPlay()
			elseif LocalPlayer:GetAttribute("AutoOn") == true and LumiMenuToggle then
				pcall(function() LumiMenuToggle:Fire("autoToggle") end)
				task.wait(0.1)
			end

			if shouldAbort() then return end

			-- 2. เดินทางกลับไปที่ร้าน Merchant (เฉพาะเมื่ออยู่นอกเมือง Z <= -200)
			if not alreadyInTown then
				if HUB.UI.SellStatusLabel then
					HUB.UI.SellStatusLabel.Text = "สถานะ: กำลังใช้ Home Warp กลับเมืองหลวง..."
				end
				local reachedTown = warpToTown(shouldAbort)
				if shouldAbort() or not root or not hum or hum.Health <= 0 then return end

				if not reachedTown then
					task.wait(1.0)
					if not shouldAbort() and root and hum and hum.Health > 0 and root.Position.Z <= -200 then
						reachedTown = warpToTown(shouldAbort)
					end
				end

				if not reachedTown then
					warn("[Hunting Together Hub] Auto Sell: วาร์ปเข้าเมืองไม่สำเร็จ — เลื่อนรอบการขายและเปิด Auto Play ต่อ")
					if HUB.UI.SellStatusLabel then
						HUB.UI.SellStatusLabel.Text = "สถานะ: วาร์ปเข้าเมืองไม่สำเร็จ — เลื่อนรอบการขาย"
					end
					if HUB.EnsureGameAutoActive and root.Position.Z <= -300 then
						HUB.EnsureGameAutoActive(4, 0.3)
					end
					return
				end

				-- รอ WarpLandClient ปล่อย Anchored และรอพื้นเมืองใต้ตัวโหลดเสร็จ
				local tWarpDone = os.clock()
				while (root and root.Anchored and os.clock() - tWarpDone < 1.8) do
					task.wait(0.08)
				end
				HUB.WaitGroundReady(root, 2.5)
				task.wait(0.15)
			end

			if shouldAbort() then return end

			if HUB.UI.SellStatusLabel then
				HUB.UI.SellStatusLabel.Text = "สถานะ: ถึงเมืองแล้ว กำลังขาย Junk & อุปกรณ์ที่ไม่ได้ล็อค..."
			end

			-- 3. เดินเข้าหาระยะ Merchant ด้วย Pathfinding Navigation (หลบสิ่งกีดขวางในเมือง)
			local merchantModel = nil
			local tFind = os.clock()
			while os.clock() - tFind < 4.0 and not shouldAbort() do
				merchantModel = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("NPCs") and workspace.Map.NPCs:FindFirstChild("merchant")
				if merchantModel then break end
				task.wait(0.2)
			end

			if merchantModel then
				local mPos = merchantModel:GetPivot().Position
				navigatePath(mPos, {
					stopDistance = 10.0,
					timeout = 10.0,
					sprint = true,
					shouldAbort = shouldAbort,
				})
			end

			if shouldAbort() then return end

			-- Merchant Proximity Check: ตรวจสอบและขยับเข้าใกล้ Merchant ให้แน่นอน (<= 14 studs)
			char = LocalPlayer.Character
			root = char and char:FindFirstChild("HumanoidRootPart")
			if merchantModel and root then
				local mPos = merchantModel:GetPivot().Position
				local distToM = (root.Position - mPos).Magnitude
				if distToM > 14.0 and not shouldAbort() then
					hum = char and char:FindFirstChildOfClass("Humanoid")
					if hum then
						hum:MoveTo(mPos)
						local tClose = os.clock()
						while (root.Position - mPos).Magnitude > 12.0 and os.clock() - tClose < 2.5 and not shouldAbort() do
							task.wait(0.1)
						end
					end
				end
			end

			if shouldAbort() then return end

			local rem = ReplicatedStorage:FindFirstChild("Remotes")

			-- ขาย Junk ทั้งหมด (ตาม config autoSellJunk)
			if HUB.Config.autoSellJunk ~= false then
				local shopSellJunk = rem and rem:FindFirstChild("ShopSellJunk")
				if shopSellJunk and not shouldAbort() then
					local preSilver = tonumber(LocalPlayer:GetAttribute("Silver")) or 0
					local preJunk = getJunkStats()

					if HUB.UI.SellStatusLabel then
						HUB.UI.SellStatusLabel.Text = string.format("สถานะ: กำลังขาย Junk %s ชิ้น ที่ Merchant...", formatComma(preJunk.count))
					end

					shopSellJunk:FireServer()

					-- Side-Effect Verification: รอจนกระทั่ง Silver เพิ่มขึ้น หรือจำนวน Junk ลดลง
					local tWaitSell = os.clock()
					while os.clock() - tWaitSell < 2.5 and not shouldAbort() do
						task.wait(0.15)
						local curSilver = tonumber(LocalPlayer:GetAttribute("Silver")) or 0
						local curJunk = getJunkStats()
						if curSilver > preSilver or curJunk.count < preJunk.count then
							break
						end
					end

					local postSilver = tonumber(LocalPlayer:GetAttribute("Silver")) or 0
					local postJunk = getJunkStats()
					local earnedSilver = postSilver - preSilver
					local soldCount = preJunk.count - postJunk.count
					if soldCount > 0 or earnedSilver > 0 then
						if HUB.UI.SellStatusLabel then
							HUB.UI.SellStatusLabel.Text = string.format("สถานะ: ขาย Junk สำเร็จ (%s ชิ้น · +%s Silver)", formatComma(soldCount), formatComma(earnedSilver))
						end
					end
					task.wait(0.2)
				end
			end

			if shouldAbort() then return end

			-- ขายอุปกรณ์ทั้งหมดที่ไม่ได้ล็อคและไม่ได้สวมใส่ (ตาม config autoSellGear)
			if HUB.Config.autoSellGear ~= false then
				-- ตรวจสอบและล็อคไอเทมใหม่ก่อนขายเสมอ (Safety Pre-Lock Gate)
				if HUB.Config.autoLock and runAutoLockCheck then
					local lockedAny, lockCount = runAutoLockCheck()
					if lockedAny and lockCount > 0 then
						task.wait(0.35)
					end
				end

				-- ขายอุปกรณ์ทั้งหมดที่ไม่ได้ล็อคและไม่ได้สวมใส่ (ข้ามหน้าต่างกดค้าง ValuableConfirm ของ Client ได้โดยตรง 100%)
				local gearJson = HUB.GetDecodedAttrJson("GearJson", true)
				local locksJson = HUB.GetDecodedAttrJson("LocksJson", true)
				local equipJson = HUB.GetDecodedAttrJson("EquipJson", true)
				if type(gearJson) == "table" and type(locksJson) == "table" then
					local equippedSet = {}
					local wepId = LocalPlayer:GetAttribute("WeaponId")
					if type(wepId) == "string" and wepId ~= "" then
						equippedSet[wepId] = true
					end
					if type(equipJson) == "table" then
						for _, eqId in pairs(equipJson) do
							if type(eqId) == "string" and eqId ~= "" then
								equippedSet[eqId] = true
							end
						end
					end

					local wantTiers = HUB.Config.autoLockTiers or {}
					local wantStars = HUB.Config.autoLockStars or {}
					local equipRules = HUB.Config.autoLockEquipRules or {}
					local GearData = HUB.GearData
					local GearUtil = HUB.GearUtil
					local specKeys = (GearData and GearData.SpecialKeys) or {}

					local sellList = {}
					for id, data in pairs(gearJson) do
						if not locksJson[id] and not equippedSet[id] then
							local isProtected = false
							if HUB.Config.autoLock and shouldItemBeLocked(id, data, wantTiers, wantStars, equipRules, specKeys, GearData, GearUtil) then
								isProtected = true
							end
							if not isProtected then
								table.insert(sellList, {id, 1})
							end
						end
					end
					if #sellList > 0 and not shouldAbort() then
						local shopSellMany = rem and rem:FindFirstChild("ShopSellMany")
						if shopSellMany then
							shopSellMany:FireServer(sellList)
							task.wait(0.25)
						end
						HUB.AllItemsProtectedAlert = false
					elseif #sellList == 0 then
						local curStats = getBagStats()
						local curThresh = HUB.Config.autoSellThresholdPct or 85
						if curStats.pct >= curThresh or curStats.isFull then
							HUB.AllItemsProtectedAlert = true
							if HUB.UI.SellStatusLabel then
								HUB.UI.SellStatusLabel.Text = string.format("สถานะ: กระเป๋า %d%% แต่ทุกชิ้นถูกล็อค/ป้องกัน (ไม่มีของขาย)", curStats.pct)
							end
						end
					end
				end
			end

			if shouldAbort() then return end

			-- 4. ตรวจสอบการส่งไม้ต่อให้ Auto Boss (Smart Handoff) หรือเดินทางกลับจุดเดิม (Return to Origin)
			if HUB.Config.autoFarmBoss and HUB.HasAliveSelectedBoss and HUB.HasAliveSelectedBoss() then
				if HUB.UI.SellStatusLabel then
					HUB.UI.SellStatusLabel.Text = "สถานะ: ขายของเสร็จสิ้น · ส่งไม้ต่อให้ Auto Boss ทันที"
				end
				_isSellingRoutine = false
				HUB.IsSellingRoutineActive = false
				HUB.SellRoutineStartTime = nil
				task.spawn(function()
					task.wait(0.2)
					if HUB.RunAutoBossRoutine then HUB.RunAutoBossRoutine() end
				end)
				return
			end

			returnToOrigin(shouldAbort, function(text)
				if HUB.UI.SellStatusLabel then HUB.UI.SellStatusLabel.Text = text end
			end)
		end)

		if not success and err then
			warn("[Hunting Together Hub] Auto Sell Routine Error: " .. tostring(err))
		end

		_isSellingRoutine = false
		HUB.IsSellingRoutineActive = false
		HUB.SellRoutineStartTime = nil
		if HUB.RefreshSellStatusLabel then
			HUB.RefreshSellStatusLabel()
		end
	end
	HUB.RunAutoSellRoutine = runAutoSellRoutine

	local function refreshSellStatusLabel(customText)
		if not HUB.UI.SellStatusLabel then return end
		if customText then
			HUB.UI.SellStatusLabel.Text = customText
			return
		end
		if HUB.AllItemsProtectedAlert then
			local stats = getBagStats()
			HUB.UI.SellStatusLabel.Text = string.format("สถานะ: กระเป๋า %d%% แต่ทุกชิ้นถูกล็อค/ป้องกัน (ไม่มีของขาย)", stats.pct)
			return
		end
		local stats = getBagStats()
		local thresh = HUB.Config.autoSellThresholdPct or 85
		if HUB.Config.autoSell then
			if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then
				HUB.UI.SellStatusLabel.Text = string.format("สถานะ: พักการขาย (อยู่ในดันเจี้ยน · กระเป๋า %d%%)", stats.pct)
				return
			end
			if HUB.Config.autoSellJunk == false and HUB.Config.autoSellGear == false then
				HUB.UI.SellStatusLabel.Text = string.format("สถานะ: เปิดใช้งาน แต่ปิดทั้งขยะและอุปกรณ์ (เลือกอย่างน้อย 1 อย่าง) [%d%%]", stats.pct)
			else
				local typeStr = "ขยะ+อุปกรณ์"
				if HUB.Config.autoSellJunk ~= false and HUB.Config.autoSellGear == false then
					typeStr = "ขยะ"
				elseif HUB.Config.autoSellJunk == false and HUB.Config.autoSellGear ~= false then
					typeStr = "อุปกรณ์"
				end
				local junk = getJunkStats()
				local junkStr = ""
				if HUB.Config.autoSellJunk ~= false and junk.count > 0 then
					junkStr = string.format(" · ขยะ %s ชิ้น (~%s)", formatComma(junk.count), formatComma(junk.silver))
				end
				HUB.UI.SellStatusLabel.Text = string.format("สถานะ: พร้อมทำงาน%s · ขาย%sเมื่อ >= %d%% (ปัจจุบัน: %d%% [%d/%d])", junkStr, typeStr, thresh, stats.pct, stats.used, stats.max)
			end
		else
			HUB.UI.SellStatusLabel.Text = string.format("สถานะ: ปิดใช้งาน (ความจุกระเป๋า: %d%% [%d/%d])", stats.pct, stats.used, stats.max)
		end
	end
	HUB.RefreshSellStatusLabel = refreshSellStatusLabel

	HUB.IsAutoSellNeeded = function(isTriggerCycle)
		if not HUB.Config.autoSell then return false end
		if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then return false end
		if HUB.IsWorldBossBusy() then return false end
		if HUB.Config.autoSellJunk == false and HUB.Config.autoSellGear == false then return false end

		-- ตรวจสอบก่อนว่ามีไอเทมที่ขายได้จริงหรือไม่
		local canSell = hasSellableItems()
		if not canSell then return false end

		-- หากอยู่ใน Trigger Cycle (เพิ่งย่อย Salvage จากการที่กระเป๋าถึงเกณฑ์มา)
		if isTriggerCycle then
			return true
		end

		local stats = getBagStats()
		local threshold = HUB.Config.autoSellThresholdPct or 85
		return (stats.pct >= threshold or (threshold == 100 and stats.isFull))
	end

	-- Event-driven reactive watcher: ซิงค์ % กระเป๋าและตรวจเช็ค Auto Salvage / Auto Sell ทันทีแบบ Real-time
	local _lastProtectedAlertTime = 0
	local function checkBagAndProcessLoot()
		if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
		HUB.AllItemsProtectedAlert = false -- มีการเปลี่ยนแปลงสล็อตในกระเป๋า รีเซ็ต alert
		if not _isSellingRoutine then
			refreshSellStatusLabel()
		end
		if not _isSalvagingRoutine then
			refreshSalvageStatusLabel()
		end

		local stats = getBagStats()
		local salvageThresh = HUB.Config.autoSalvageThresholdPct or 85
		local sellThresh = HUB.Config.autoSellThresholdPct or 85

		local hitSalvage = HUB.Config.autoSalvage and (stats.pct >= salvageThresh or (salvageThresh == 100 and stats.isFull))
		local hitSell = HUB.Config.autoSell and (stats.pct >= sellThresh or (sellThresh == 100 and stats.isFull))
		if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then
			hitSell = false
		elseif HUB.IsWorldBossBusy() then
			hitSell = false
		end

		-- 1. กรณีเปิดใช้งาน Auto Salvage (ย่อยอุปกรณ์กลางสนามฟาร์มก่อนเสมอ ไม่ขัดจังหวะฟาร์ม):
		--    หากเปิดใช้งาน Auto Sell ควบคู่ด้วย จะปล่อยให้ย่อยอุปกรณ์เสร็จก่อน จากนั้นส่งไม้ต่อให้ Auto Sell วาร์ปกลับไปขายของทันที
		if hitSalvage and not _isSalvagingRoutine and not HUB.IsSalvagingRoutineActive then
			task.spawn(function()
				runAutoSalvageRoutine()
				task.wait(0.4)
				-- หลัง Salvage เสร็จสิ้น หากเปิดใช้งาน Auto Sell อยู่ ให้ส่งไม้ต่อให้ Auto Sell เดินทางไปขายขยะ/ของที่เหลือทันที!
				if HUB.Config.autoSell and not HUB.IsWorldBossBusy() and not _isSellingRoutine and not HUB.IsSellingRoutineActive and not HUB.IsBossRoutineActive then
					local canSell = hasSellableItems()
					if canSell then
						task.spawn(function()
							runAutoSellRoutine(true)
						end)
					else
						local afterStats = getBagStats()
						if HUB.UI.SellStatusLabel then
							HUB.UI.SellStatusLabel.Text = string.format("สถานะ: ย่อยอุปกรณ์สำเร็จ กระเป๋าว่างแล้ว (%d%%) · ไม่มีของต้องขาย ข้ามการวาร์ป", afterStats.pct)
						end
					end
				end
			end)
			return
		end

		-- 2. กรณีไม่ได้เปิด Auto Salvage แต่เปิด Auto Sell (Standalone Auto Sell):
		--    Auto sell ทำงานด้วยตัวเองได้ 100% เมื่อกระเป๋าถึงเกณฑ์ จะใช้ Home warp เสมอกลับไปขายของ
		if hitSell and not _isSellingRoutine and not HUB.IsSellingRoutineActive and not HUB.IsBossRoutineActive and not HUB.IsWorldBossRoutineActive then
			local canSell = hasSellableItems()
			if canSell then
				task.spawn(function()
					runAutoSellRoutine(false)
				end)
			end
		end
	end

	HUB:AddConnection(LocalPlayer:GetAttributeChangedSignal("BagSlotsUsed"):Connect(checkBagAndProcessLoot))
	HUB:AddConnection(LocalPlayer:GetAttributeChangedSignal("BagSlotsMax"):Connect(checkBagAndProcessLoot))

	-- Periodic Backup Poller (ตรวจเช็คทุก 2.5 วินาที เพื่อการันตี 100% ว่าไม่พลาดการย่อย/ขายแม้กระเป๋าเต็มจนไม่มีสัญญาณยิง)
	task.spawn(function()
		while HUB.Alive and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN do
			task.wait(2.5)
			if not _isSellingRoutine and not HUB.IsSellingRoutineActive and not _isSalvagingRoutine and not HUB.IsSalvagingRoutineActive then
				if HUB.AllItemsProtectedAlert and (os.clock() - _lastProtectedAlertTime < 45.0) then
					-- ข้ามการสแปมรูทีนถ้าไอเทมทั้งหมดล็อคอยู่แล้ว และยังไม่ถึงรอบตรวจซ้ำ 45s
				else
					checkBagAndProcessLoot()
				end
			end
		end
	end)

	if HUB.Config.autoSalvage or HUB.Config.autoSell then
		task.delay(4.0, function()
			if HUB.Alive and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN then
				checkBagAndProcessLoot()
			end
		end)
	end
end

-- =========================================================================
-- 9.30 Auto Farm Boss Worker (ล่าบอสอัตโนมัติเมื่อเกิด & วาร์ปต่อเนื่อง & กลับจุดฟาร์มเดิม)
-- =========================================================================
do
	local remotes = ReplicatedStorage:WaitForChild("Remotes", 10)
	local _isBossRoutine = false
	local _cancelBossRoutine = false
	local _bossRunSerial = 0
	local _botModesModule = nil
	local _lastBotModesRetry = 0

	local function getBotModes()
		if _botModesModule then return _botModesModule end
		if tick() - _lastBotModesRetry < 2.5 then return nil end
		_lastBotModesRetry = tick()
		local shared = ReplicatedStorage:FindFirstChild("Shared")
		local bm = shared and shared:FindFirstChild("BotModes")
		if bm then
			local ok, mod = pcall(require, bm)
			if ok and type(mod) == "table" then
				_botModesModule = mod
				return _botModesModule
			end
		end
		return nil
	end

	local function isLootAllowedByBotCfg(lootSkip, dropKind, dropRarity)
		local bm = getBotModes()
		if bm and type(bm.LootAllowed) == "function" then
			local ok, res = pcall(bm.LootAllowed, lootSkip, dropKind, dropRarity)
			if ok then return res == true end
		end
		if type(lootSkip) ~= "table" or type(dropKind) ~= "string" then
			return true
		end
		if lootSkip[dropKind] == true then
			return false
		end
		if dropKind == "gear" then
			local rKey = "r" .. tostring(type(dropRarity) == "number" and dropRarity or 0)
			if lootSkip[rKey] == true then
				return false
			end
		end
		return true
	end

	local function flatDistXZ(a, b)
		if not a or not b then return math.huge end
		return Vector3.new(a.X - b.X, 0, a.Z - b.Z).Magnitude
	end

	local function getDesiredBossDrops(rootPos, arenaPos, maxRadius, deathPos, ignoredDrops)
		local botCfg = nil
		local rawBotJson = LocalPlayer:GetAttribute("BotJson")
		if type(rawBotJson) == "string" and #rawBotJson > 0 then
			local ok, decoded = pcall(function() return HttpService:JSONDecode(rawBotJson) end)
			if ok and type(decoded) == "table" then
				botCfg = decoded
			end
		end
		if botCfg and botCfg.Loot == false then
			return {}
		end

		local lootSkip = (botCfg and type(botCfg.LootSkip) == "table") and botCfg.LootSkip or {}
		local stats = getBagStats()
		local isBagFull = stats.isFull

		local CS = game:GetService("CollectionService")
		local myUserId = LocalPlayer.UserId
		local bossDropRadius = maxRadius or 65.0
		local results = {}

		for _, drop in ipairs(CS:GetTagged("Drop")) do
			if drop and drop.Parent and drop:IsA("BasePart") and drop:IsDescendantOf(workspace) then
				if drop:GetAttribute("Expired") ~= true and not (ignoredDrops and ignoredDrops[drop]) then
					local owner = tonumber(drop:GetAttribute("OwnerUserId")) or 0
					if owner == 0 or owner == myUserId then
						local kind = drop:GetAttribute("DropKind") or "gear"
						local rarity = tonumber(drop:GetAttribute("DropRarity")) or 0
						if (not isBagFull) or kind == "coin" then
							if isLootAllowedByBotCfg(lootSkip, kind, rarity) then
								local dRoot = flatDistXZ(drop.Position, rootPos)
								local dArena = flatDistXZ(drop.Position, arenaPos)
								local dDeath = flatDistXZ(drop.Position, deathPos)
								local inBossZone = false
								if dDeath <= bossDropRadius or dArena <= (bossDropRadius + 15.0) then
									inBossZone = true
								elseif not deathPos and not arenaPos and dRoot <= bossDropRadius then
									inBossZone = true
								end
								if inBossZone then
									table.insert(results, {
										part = drop,
										dist = dRoot,
										kind = kind,
										rarity = rarity,
									})
								end
							end
						end
					end
				end
			end
		end

		table.sort(results, function(a, b)
			return a.dist < b.dist
		end)
		return results
	end
	HUB.GetDesiredBossDrops = getDesiredBossDrops

	local function findLiveBossModel(bDef)
		if not bDef then return nil end
		local CS = game:GetService("CollectionService")
		for _, m in ipairs(CS:GetTagged("Monster")) do
			if m:GetAttribute("MonsterId") == bDef.id and (tonumber(m:GetAttribute("HP")) or 0) > 0 then
				return m
			end
		end
		return nil
	end

	local function isBossAlive(bDef)
		if not bDef then return false end
		local attr = workspace:GetAttribute("BossAlive_" .. bDef.id)
		if type(attr) == "boolean" then
			return attr
		end
		return findLiveBossModel(bDef) ~= nil
	end

	local function getBossCountdown(bDef)
		if not bDef then return 0 end
		local nextT = tonumber(workspace:GetAttribute("BossNext_" .. bDef.id)) or 0
		if nextT > 0 then
			return math.max(0, math.ceil(nextT - workspace:GetServerTimeNow()))
		end
		return 0
	end

	local function getNextCandidateBoss(excludeKey)
		if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then
			return nil, false, 0
		end
		if HUB.IsWorldBossBusy() then
			return nil, false, 0
		end
		local myLevel = LocalPlayer:GetAttribute("Level") or 1
		local preSpawnSec = HUB.Config.bossPreSpawnThreshold or 15

		-- ลำดับ 1: บอสที่เกิดอยู่แล้ว (Alive Now)
		for _, b in ipairs(BOSS_DEFS) do
			if b.key ~= excludeKey and HUB.Config.farmBossList and HUB.Config.farmBossList[b.key] == true then
				if myLevel >= (b.minLevel or 0) and isBossAlive(b) then
					return b, true, 0
				end
			end
		end

		-- ลำดับ 2: บอสที่กำลังจะเกิดใน <= 15 วินาที (Pre-Spawn Standby)
		local soonestBoss = nil
		local minCd = preSpawnSec + 0.1
		for _, b in ipairs(BOSS_DEFS) do
			if b.key ~= excludeKey and HUB.Config.farmBossList and HUB.Config.farmBossList[b.key] == true then
				if myLevel >= (b.minLevel or 0) then
					local cd = getBossCountdown(b)
					if cd > 0 and cd <= preSpawnSec then
						if cd < minCd then
							minCd = cd
							soonestBoss = b
						end
					end
				end
			end
		end

		if soonestBoss then
			return soonestBoss, false, minCd
		end

		return nil, false, 0
	end
	local getNextAliveSelectedBoss = getNextCandidateBoss
	HUB.GetNextCandidateBoss = getNextCandidateBoss
	HUB.HasAliveSelectedBoss = function()
		local b = getNextCandidateBoss()
		return b ~= nil
	end

	local function runAutoBossRoutine()
		if _isBossRoutine or not HUB.Alive or not HUB.Config.autoFarmBoss or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
		if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then
			if HUB.UI.BossStatusLabel and HUB.Config.autoFarmBoss then
				HUB.UI.BossStatusLabel.Text = "สถานะ: พักการทำงาน (อยู่ในดันเจี้ยน)"
			end
			return
		end
		if HUB.IsWorldBossBusy() then
			if HUB.UI.BossStatusLabel and HUB.Config.autoFarmBoss then
				HUB.UI.BossStatusLabel.Text = "สถานะ: พักชั่วคราว (หลีกทางให้ World Boss)"
			end
			return
		end
		local char = LocalPlayer.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if not root or not hum or hum.Health <= 0 then return end

		local targetBoss = getNextAliveSelectedBoss()
		if not targetBoss then
			if HUB.UI.BossStatusLabel and HUB.Config.autoFarmBoss then
				HUB.UI.BossStatusLabel.Text = "สถานะ: เปิดใช้งาน · สแตนด์บายรอบอสเกิด..."
			end
			return
		end

		_bossRunSerial = _bossRunSerial + 1
		local myRunId = _bossRunSerial
		_isBossRoutine = true
		_cancelBossRoutine = false
		HUB.IsBossRoutineActive = true
		HUB.BossRoutineStartTime = os.clock()
		HUB.CurrentTargetBoss = targetBoss and targetBoss.key

		local success, err = pcall(function()
			local function shouldAbort()
				if not HUB.Alive or not HUB.Config.autoFarmBoss or _cancelBossRoutine or _bossRunSerial ~= myRunId or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return true end
				if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then return true end
				if HUB.IsWorldBossBusy() then return true end
				if targetBoss and (not HUB.Config.farmBossList or HUB.Config.farmBossList[targetBoss.key] ~= true) then
					return true
				end
				return false
			end

			-- 6.1 เตรียมสลับไปบอสถัดไปทันที (v10.24): ไม่ยืนรอบอสตัวถัดไปค้างในห้องบอสเก่า
			-- คืน upcoming เพื่อเดินทางไปรอที่ห้องบอสถัดไปทันที (เฉพาะเมื่อไกลจุดฟาร์ม > 500 และบอสถัดไปไม่ได้อยู่โซนจุดฟาร์ม)
			local BOSS_LINGER_SEC = 30
			local function lingerForUpcomingBoss(excludeKey, preSpawnSec)
				local ch = LocalPlayer.Character
				local rt = ch and ch:FindFirstChild("HumanoidRootPart")
				if not rt then return nil end
				local origin = HUB.OriginCFrame or (HUB.FarmAnchor and HUB.FarmAnchor.Z <= -300 and CFrame.new(HUB.FarmAnchor))
				local originPos = origin and origin.Position
				if not originPos or (rt.Position - originPos).Magnitude <= 500.0 then return nil end

				local myLevel = LocalPlayer:GetAttribute("Level") or 1
				local upcoming, upCd = nil, math.huge
				for _, b in ipairs(BOSS_DEFS) do
					if b.key ~= excludeKey and HUB.Config.farmBossList and HUB.Config.farmBossList[b.key] == true and myLevel >= (b.minLevel or 0) then
						local cd = getBossCountdown(b)
						if cd > preSpawnSec and cd <= preSpawnSec + BOSS_LINGER_SEC and cd < upCd then
							upcoming, upCd = b, cd
						end
					end
				end
				if not upcoming or (upcoming.arenaPos - originPos).Magnitude <= 500.0 then return nil end

				return upcoming
			end

			-- 1. บันทึกจุดฟาร์มเดิมผ่าน Central Origin Engine (ถ้ายังไม่มี)
			captureOriginIfNeeded()
			local LumiMenuToggle = LocalPlayer:FindFirstChild("LumiMenuToggle")
			local LumiLockTarget = LocalPlayer:FindFirstChild("LumiLockTarget")

			-- ปิด Auto Play ทันทีตั้งแต่เริ่มรูทีนล่าบอส เพื่อไม่ให้ CombatClient แย่งเดินไปตีมอนสเตอร์ระหว่างวิ่งไปเสาวาร์ป (Fix v9.7)
			if HUB.DisableGameAutoPlay then
				HUB.DisableGameAutoPlay()
			end

			while targetBoss and not shouldAbort() do
				-- รีเฟรชเวลาเริ่มต้นของแต่ละตัว เพื่อไม่ให้ Watchdog 240s ตัดการทำงานเมื่อล่าบอสต่อเนื่องหลายตัวติดกัน
				HUB.BossRoutineStartTime = os.clock()

				-- ตรวจสอบว่าบอสตัวปัจจุบันถูกผู้ใช้กดปิดไปแล้วหรือไม่ หากถูกปิดให้หาบอสตัวเลือกอื่นทันที
				if not HUB.Config.farmBossList or HUB.Config.farmBossList[targetBoss.key] ~= true then
					local altBoss = getNextAliveSelectedBoss()
					if altBoss then
						targetBoss = altBoss
						HUB.CurrentTargetBoss = targetBoss.key
					else
						break
					end
				end

				if HUB.UI.BossStatusLabel then
					local cd = getBossCountdown(targetBoss)
					if isBossAlive(targetBoss) then
						HUB.UI.BossStatusLabel.Text = string.format("สถานะ: กำลังเดินทางไปล่า %s (%s)...", targetBoss.name, targetBoss.levelText)
					else
						HUB.UI.BossStatusLabel.Text = string.format("สถานะ: บอสจะเกิดใน %d วิ — เดินทางไปรอ %s (%s)...", cd, targetBoss.name, targetBoss.levelText)
					end
				end

				-- ยืนยันปิด Auto Play และปลดล็อกมอนสเตอร์ก่อนออกเดินไปเสาวาร์ปทุกครั้ง
				if HUB.DisableGameAutoPlay then
					HUB.DisableGameAutoPlay()
				end

				char = LocalPlayer.Character
				root = char and char:FindFirstChild("HumanoidRootPart")
				if not root then break end

				-- 2. เดินทางไปยังเสาของ targetBoss
				local warpPillarsFolder = workspace:FindFirstChild("Map") and workspace.Map:FindFirstChild("WarpPillars")
				local currentNearPillar = nil
				local inTown = (root.Position.Z > -200)
				local distToTargetArena = (root.Position - targetBoss.arenaPos).Magnitude
				local preSpawnSec = HUB.Config.bossPreSpawnThreshold or 15
				local maxWaitCd = preSpawnSec + BOSS_LINGER_SEC
				local bossKilledBeforeWarp = false

				local function shouldAbortWarpToBoss()
					if shouldAbort() then return true end
					local cdNow = getBossCountdown(targetBoss)
					if not isBossAlive(targetBoss) and not findLiveBossModel(targetBoss) and cdNow > maxWaitCd then
						bossKilledBeforeWarp = true
						return true
					end
					return false
				end

				-- หากตัวละครไม่ได้อยู่ที่ห้องบอสเป้าหมายอยู่แล้ว (ห่างเกิน 120 studs) จึงต้องเดินทางผ่านเสาวาร์ป
				if distToTargetArena > 120.0 then
					-- ค้นหาเสาวาร์ปที่ปลดล็อคแล้วที่อยู่ใกล้ตัวละครที่สุดโดยตรง (Direct Nearest Pillar Walk — Zero HomeWarp)
					local nearestP, minD = getNearestUnlockedPillar(root.Position)
					if nearestP then
						currentNearPillar = nearestP
						local nearPillarName = nearestP:GetAttribute("WarpId") or nearestP.Name
						if HUB.UI.BossStatusLabel then
							HUB.UI.BossStatusLabel.Text = string.format("สถานะ: เดินไปเสาวาร์ปใกล้สุด (%s) เพื่อไปล่า %s...", tostring(nearPillarName), targetBoss.name)
						end
					else
						currentNearPillar = warpPillarsFolder and warpPillarsFolder:FindFirstChild("WarpPillar_Town")
					end

					if shouldAbort() then break end

					-- 3. สั่งวาร์ปไปยังเสาของเป้าหมาย (targetBoss.pillarId) พร้อม Synchronization & Silver Guard
					local warpedToBoss = executePillarWarp(currentNearPillar, targetBoss.pillarId, shouldAbortWarpToBoss)

					-- Caller-Level Smart Retry: หากวาร์ปไปหาบอสไม่สำเร็จ ให้ Re-check เสาและลองใหม่อีก 1 รอบ
					if not warpedToBoss and not shouldAbortWarpToBoss() then
						task.wait(0.4)
						char = LocalPlayer.Character
						root = char and char:FindFirstChild("HumanoidRootPart")
						if root then
							local rePillar = getNearestUnlockedPillar(root.Position)
							if rePillar then
								if HUB.UI.BossStatusLabel then
									HUB.UI.BossStatusLabel.Text = string.format("สถานะ: วาร์ปไม่สำเร็จ — กำลังลองใหม่รอบที่ 2 ไปยัง %s...", targetBoss.name)
								end
								warpedToBoss = executePillarWarp(rePillar, targetBoss.pillarId, shouldAbortWarpToBoss)
							end
						end
					end

					if bossKilledBeforeWarp then
						local nextBossAfterKill = getNextAliveSelectedBoss(targetBoss.key)
						if nextBossAfterKill then
							targetBoss = nextBossAfterKill
							HUB.CurrentTargetBoss = targetBoss.key
							task.wait(0.1)
							continue
						else
							targetBoss = nil
							HUB.CurrentTargetBoss = nil
							break
						end
					end

					if not warpedToBoss then
						if HUB.UI.BossStatusLabel then
							HUB.UI.BossStatusLabel.Text = "สถานะ: วาร์ปไปหาบอสไม่สำเร็จ · กำลังเดินทางกลับจุดเดิม..."
						end
						break
					end
				end

				char = LocalPlayer.Character
				root = char and char:FindFirstChild("HumanoidRootPart")
				if not root or (root.Position - targetBoss.arenaPos).Magnitude > 500.0 then
					warn("[Hunting Together Hub] Auto Boss: ตัวละครอยู่ห่างจากห้องบอสเกิน 500 studs (วาร์ปไม่ถึง) — ยกเลิกการวิ่งชนกำแพง")
					break
				end

				-- 4. เดินจากเสาบอสเข้าสู่ห้องบอส (รองรับกรณีมีผู้เล่นอื่นกำลังสู้อยู่และบอสเดินออกห่างจุดเกิดหรือกำลังร่ายวงแดง)
				if HUB.UI.BossStatusLabel then
					local cd = getBossCountdown(targetBoss)
					if isBossAlive(targetBoss) then
						HUB.UI.BossStatusLabel.Text = string.format("สถานะ: ถึงโซนแล้ว กำลังเดินเข้าห้องบอส %s...", targetBoss.name)
					else
						HUB.UI.BossStatusLabel.Text = string.format("สถานะ: ถึงโซนแล้ว กำลังเดินไปรอ %s เกิด (อีก %d วิ)...", targetBoss.name, cd)
					end
				end

				local liveBossOnArrive = findLiveBossModel(targetBoss)
				local walkTargetPos = (liveBossOnArrive and liveBossOnArrive.PrimaryPart and liveBossOnArrive.PrimaryPart.Position) or targetBoss.arenaPos
				local bossRadiusOnArrive = (liveBossOnArrive and tonumber(liveBossOnArrive:GetAttribute("Radius"))) or 0

				local bossDiedOnWay = false

				navigatePath(walkTargetPos, {
					stopDistance = 26.0 + bossRadiusOnArrive,
					timeout = 16.0,
					sprint = true,
					shouldAbort = shouldAbort,
					customReached = function(rPos)
						-- ตรวจจับว่าบอสถูกคนอื่นฆ่าตายไประหว่างกำลังเดินหรือไม่ (cd > maxWaitCd)
						local cd = getBossCountdown(targetBoss)
						if not isBossAlive(targetBoss) and not findLiveBossModel(targetBoss) and cd > maxWaitCd then
							bossDiedOnWay = true
							return true -- ตัดจบการเดินทันที ไม่ต้องเดินเข้าไปยังห้องว่างเปล่า
						end
						local lb = findLiveBossModel(targetBoss)
						if lb and lb.PrimaryPart then
							local bPos = lb.PrimaryPart.Position
							local bRadius = tonumber(lb:GetAttribute("Radius")) or 0
							local dBossCenter = Vector3.new(bPos.X - rPos.X, 0, bPos.Z - rPos.Z).Magnitude
							local dBossEdge = math.max(0, dBossCenter - bRadius)
							if dBossEdge <= 34.0 then
								return true
							end
						end
						local dArena = Vector3.new(targetBoss.arenaPos.X - rPos.X, 0, targetBoss.arenaPos.Z - rPos.Z).Magnitude
						if dArena <= 32.0 then
							return true
						end
						-- หากเข้าใกล้ห้องบอสแล้ว (<= 75 studs) และเกิดวงแดงจน Smart Dodge ทำงาน ให้ตัดเข้าโหมดต่อสู้ทันทีเพื่อเปิด Auto Play
						if dArena <= 75.0 and HUB.Dodging then
							return true
						end
						return false
					end,
				})

				if shouldAbort() then break end

				local cdOnArrival = getBossCountdown(targetBoss)
				local isDeadOnArrival = bossDiedOnWay or (not isBossAlive(targetBoss) and not findLiveBossModel(targetBoss) and cdOnArrival > maxWaitCd)

				-- 4.5 Pre-Spawn Standby: หากบอสยังไม่เกิด ให้นั่ง/ยืนรอที่ห้องบอสเป้าหมาย จนกว่าบอสจะเกิดจริง
				if not isDeadOnArrival and not isBossAlive(targetBoss) and not findLiveBossModel(targetBoss) then
					local waitSpawnStart = os.clock()
					local maxWait = math.min(cdOnArrival + 2.5, maxWaitCd + 5.0)
					while not shouldAbort() and (os.clock() - waitSpawnStart < maxWait) do
						HUB.BossRoutineStartTime = os.clock()
						if isBossAlive(targetBoss) or findLiveBossModel(targetBoss) then
							break
						end
						local cd = getBossCountdown(targetBoss)
						if cd > maxWaitCd then
							isDeadOnArrival = true
							break
						end
						if HUB.UI.BossStatusLabel then
							HUB.UI.BossStatusLabel.Text = string.format("สถานะ: สแตนด์บายรอ %s เกิดใน %d วิ...", targetBoss.name, cd)
						end
						task.wait(0.3)
					end
				end

				if shouldAbort() then break end

				-- 5. สู้บอส:
				local bossDefeated = false
				local foughtBoss = false
				local lastBossPos = targetBoss.arenaPos

				if isDeadOnArrival then
					pcall(function()
						hum:Move(Vector3.zero, false)
						hum:MoveTo(root.Position)
					end)
					if HUB.UI.BossStatusLabel then
						HUB.UI.BossStatusLabel.Text = string.format("สถานะ: %s ถูกกำจัดไปแล้ว (เกิดใหม่อีก %d วิ) — กำลังสลับเป้าหมาย...", targetBoss.name, cdOnArrival)
					end
					task.wait(0.2)
				else
					-- ล็อกเป้าหมายบอสก่อน แล้วบังคับเปิด Auto Attack ทันที (forceInMonsterZone = true) เพื่อไม่ติดปัญหารัศมีกระดองบอสใหญ่ (เช่น Turtle King)
					local initialBossModel = findLiveBossModel(targetBoss)
					if initialBossModel then
						foughtBoss = true
						if initialBossModel.PrimaryPart then
							lastBossPos = initialBossModel.PrimaryPart.Position
						end
						local ct = LocalPlayer:FindFirstChild("CurrentTarget")
						if ct then
							pcall(function() ct.Value = initialBossModel end)
						end
						if LumiLockTarget then
							pcall(function() LumiLockTarget:Fire(initialBossModel) end)
						end
					end

					if HUB.EnsureGameAutoActive then
						HUB.EnsureGameAutoActive(6, 0.25, true)
					elseif LumiMenuToggle then
						pcall(function() LumiMenuToggle:Fire("autoToggle") end)
					end

					if HUB.UI.BossStatusLabel then
						HUB.UI.BossStatusLabel.Text = string.format("สถานะ: กำลังต่อสู้กับบอส %s...", targetBoss.name)
					end

					-- วนลูปรอสู้จนบอสตาย พร้อมรักษาล็อกเป้าหมายและ Auto Play ตลอดการต่อสู้
					local fightStart = os.clock()
					while os.clock() - fightStart < 180.0 and not shouldAbort() do
						task.wait(0.5)
						char = LocalPlayer.Character
						root = char and char:FindFirstChild("HumanoidRootPart")
						hum = char and char:FindFirstChildOfClass("Humanoid")
						if not root or not hum or hum.Health <= 0 then break end

						if not isBossAlive(targetBoss) then
							bossDefeated = true
							break
						end

						-- รักษาสถานะ Auto Play ให้เปิดอยู่เสมอระหว่างสู้บอส (ส่ง forceInMonsterZone = true เพื่อไม่พลาดเมื่อบอสตัวใหญ่)
						if not isHomeWarpActive() and not HUB.IsGameAutoActive() and HUB.EnsureGameAutoActive then
							HUB.EnsureGameAutoActive(3, 0.2, true)
						end

						-- ล็อกเป้าบอสผ่าน LumiLockTarget หากยังไม่ได้ล็อกบอส (ป้องกันกรณีมีคนอื่นถือ ThreatUserId แล้วบอทไม่ยอมตี)
						local liveBoss = findLiveBossModel(targetBoss)
						if liveBoss and liveBoss.PrimaryPart then
							foughtBoss = true
							local bPos = liveBoss.PrimaryPart.Position
							lastBossPos = bPos
							local ct = LocalPlayer:FindFirstChild("CurrentTarget")
							if not ct or ct.Value ~= liveBoss then
								if ct then
									pcall(function() ct.Value = liveBoss end)
								end
								if LumiLockTarget then
									pcall(function() LumiLockTarget:Fire(liveBoss) end)
								end
							end
							-- วัดระยะถึงขอบ Hitbox ของบอส (หัก Radius) เพื่อหยุดที่ระยะโจมตี ไม่บังคับเดินมุดเข้าจุดศูนย์กลางบอส
							local bRadius = tonumber(liveBoss:GetAttribute("Radius")) or 0
							local flatDist = Vector3.new(bPos.X - root.Position.X, 0, bPos.Z - root.Position.Z).Magnitude
							local flatEdgeDist = math.max(0, flatDist - bRadius)
							if flatEdgeDist > 28.0 and not HUB.Dodging then
								setSprinting(true)
								hum:MoveTo(bPos)
							end
						end
					end
				end

				if bossDefeated and foughtBoss then
					HUB.Stats.bossesDefeated = (HUB.Stats.bossesDefeated or 0) + 1
					local pickupDropRemote = remotes and remotes:FindFirstChild("PickupDrop")
					local currentTargetObj = LocalPlayer:FindFirstChild("CurrentTarget")
					local dropCenterPos = lastBossPos or targetBoss.arenaPos

					-- พักการหลบสกิลบอสที่ค้างหลังบอสตาย + ปิด Auto Play ชั่วคราว เพื่อไม่ให้หนีของดรอปหรือถูกลูกกระจ๊อกดึงออกห่าง
					HUB.IsCollectingBossDrops = true
					if HUB.DisableGameAutoPlay then
						HUB.DisableGameAutoPlay()
					elseif LumiMenuToggle and LocalPlayer:GetAttribute("AutoOn") == true then
						pcall(function() LumiMenuToggle:Fire("autoToggle") end)
					end
					if currentTargetObj and currentTargetObj.Value ~= nil then
						currentTargetObj.Value = nil
					end
					if HUB.CleanupDodge then
						pcall(HUB.CleanupDodge, true)
					end
					HUB.Dodging = false

					-- 5.1+5.2 วิ่งเข้าจุดบอสตาย + เก็บของดรอปด้วยสัตว์เลี้ยง/PickupDrop (ตัดจบไวเมื่อเก็บหมดหรือของเต็ม)
					if HUB.UI.BossStatusLabel then
						HUB.UI.BossStatusLabel.Text = string.format("สถานะ: ปราบ %s สำเร็จ! กำลังเก็บของดรอป...", targetBoss.name)
					end

					local lootPhaseStart = os.clock()
					local hadDropsSeen = false
					local emptyStreak = 0
					local lastPickupFire = 0
					local ignoredDrops = {}
					local hoverDrop = nil
					local hoverStartAt = 0

					while os.clock() - lootPhaseStart < 10.0 and not shouldAbort() do
						char = LocalPlayer.Character
						root = char and char:FindFirstChild("HumanoidRootPart")
						hum = char and char:FindFirstChildOfClass("Humanoid")
						if not root or not hum or hum.Health <= 0 then break end

						if HUB.Dodging then
							if HUB.CleanupDodge then
								pcall(HUB.CleanupDodge, true)
							end
							HUB.Dodging = false
						end
						if currentTargetObj and currentTargetObj.Value ~= nil then
							currentTargetObj.Value = nil
						end

						local now = os.clock()
						local elapsed = now - lootPhaseStart
						local desiredDrops = getDesiredBossDrops(root.Position, targetBoss.arenaPos, 65.0, dropCenterPos, ignoredDrops)

						if #desiredDrops > 0 then
							hadDropsSeen = true
							emptyStreak = 0
							if HUB.UI.BossStatusLabel then
								HUB.UI.BossStatusLabel.Text = string.format("สถานะ: ปราบ %s สำเร็จ! กำลังเก็บของดรอป (เหลือ %d ชิ้น)...", targetBoss.name, #desiredDrops)
							end

							local nearestDrop = desiredDrops[1]
							if nearestDrop and nearestDrop.part and nearestDrop.part.Parent then
								local dropPart = nearestDrop.part
								local dropPos = dropPart.Position
								local flatOffset = Vector3.new(dropPos.X - root.Position.X, 0, dropPos.Z - root.Position.Z)
								local flatDist = flatOffset.Magnitude

								setSprinting(true)
								if flatDist > 5.0 then
									hum:MoveTo(dropPos)
									hum:Move(flatOffset.Unit, false)
								elseif flatDist > 1.8 then
									hum:Move(flatOffset.Unit, false)
								else
									hum:Move(Vector3.zero, false)
								end

								if flatDist <= 14.0 and pickupDropRemote and (now - lastPickupFire >= 0.22) then
									lastPickupFire = now
									pcall(function()
										pickupDropRemote:FireServer(true)
									end)
								end

								-- Uncollectible Drop Guard: หากยืนทับระยะดูดแล้ว >= 1.15s แต่ของยังไม่หาย (เช่น สแต็กเต็ม) ให้ข้ามชิ้นนั้นทันที
								if flatDist <= 7.5 then
									if hoverDrop ~= dropPart then
										hoverDrop = dropPart
										hoverStartAt = now
									elseif (now - hoverStartAt) >= 1.15 then
										ignoredDrops[dropPart] = true
										hoverDrop = nil
									end
								elseif hoverDrop == dropPart then
									hoverDrop = nil
								end
							end
						else
							hoverDrop = nil
							local distToDropCenter = flatDistXZ(root.Position, dropCenterPos)
							if hadDropsSeen then
								emptyStreak = emptyStreak + 1
								if emptyStreak >= 2 then
									if pickupDropRemote then
										pcall(function()
											pickupDropRemote:FireServer(true)
										end)
									end
									break
								end
							elseif distToDropCenter > 10.0 and elapsed < 3.0 then
								setSprinting(true)
								hum:MoveTo(dropCenterPos)
								emptyStreak = 0
							elseif elapsed >= 1.35 then
								emptyStreak = emptyStreak + 1
								if emptyStreak >= 2 then
									break
								end
							end
						end

						task.wait(0.12)
					end

					HUB.IsCollectingBossDrops = false
					setSprinting(false)
					-- ย้ำปิด Auto-Hunt ก่อนเดินนำทาง/วาร์ปไปบอสตัวถัดไป
					if HUB.DisableGameAutoPlay then
						HUB.DisableGameAutoPlay()
					elseif LumiMenuToggle and LocalPlayer:GetAttribute("AutoOn") == true then
						pcall(function() LumiMenuToggle:Fire("autoToggle") end)
						task.wait(0.1)
					end
				else
					HUB.IsCollectingBossDrops = false
					setSprinting(false)
					if HUB.DisableGameAutoPlay then
						HUB.DisableGameAutoPlay()
					end
				end

				if shouldAbort() then break end

				-- 6. เช็คบอสตัวถัดไป (ไม่ต้องสั่งเดินซ้ำที่นี่ เพราะรอบถัดไป executePillarWarp จะเดินไปหาเสาที่ใกล้ที่สุดและกดวาร์ปให้ทันที)
				local nextBoss = getNextAliveSelectedBoss(targetBoss.key)
				if not nextBoss then
					nextBoss = lingerForUpcomingBoss(targetBoss.key, preSpawnSec)
				end
				if nextBoss then
					if HUB.UI.BossStatusLabel then
						HUB.UI.BossStatusLabel.Text = string.format("สถานะ: สลับไปล่าบอสตัวถัดไป: %s (%s)...", nextBoss.name, nextBoss.levelText)
					end
					targetBoss = nextBoss
					HUB.CurrentTargetBoss = targetBoss.key
					task.wait(0.1)
				else
					if HUB.UI.BossStatusLabel then
						HUB.UI.BossStatusLabel.Text = "สถานะ: ไม่มีบอสอื่นที่พร้อมล่า — กำลังเดินทางกลับจุดเดิม..."
					end
					targetBoss = nil
					HUB.CurrentTargetBoss = nil
				end
			end

			-- หากถูกร้องขอยกเลิกหรือตัวละครตายระหว่างรูทีน ให้หยุดทันที ห้ามหลุดลงไปแย่งเรียก returnToOrigin ซ้อนกับ CharacterAdded
			if shouldAbort() then return end

			-- 7. ตรวจสอบการย่อยอุปกรณ์ (Auto Salvage) หรือส่งไม้ต่อให้ Auto Sell (Smart Handoff)
			if HUB.Config.autoSalvage and HUB.RunAutoSalvageRoutine then
				local stats = getBagStats()
				local sThresh = HUB.Config.autoSalvageThresholdPct or 85
				if stats.pct >= sThresh or (sThresh == 100 and stats.isFull) then
					if HUB.UI.BossStatusLabel then
						HUB.UI.BossStatusLabel.Text = "สถานะ: ปราบครบแล้ว · ย่อยอุปกรณ์เบื้องหลัง..."
					end
					HUB.RunAutoSalvageRoutine()
					task.wait(0.3)
				end
			end

			if shouldAbort() then return end

			if HUB.IsAutoSellNeeded and HUB.IsAutoSellNeeded() then
				if HUB.UI.BossStatusLabel then
					HUB.UI.BossStatusLabel.Text = "สถานะ: ปราบครบแล้ว · กระเป๋าเต็มเกณฑ์ -> ส่งไม้ต่อให้ Auto Sell"
				end
				if _bossRunSerial == myRunId then
					_isBossRoutine = false
					HUB.IsBossRoutineActive = false
				end
				task.spawn(function()
					task.wait(0.2)
					if HUB.RunAutoSellRoutine then HUB.RunAutoSellRoutine() end
				end)
				return
			end

			-- รีเฟรชเวลาเริ่มต้นก่อนเดินทางกลับจุดฟาร์ม เพื่อไม่ให้ Watchdog 240s ตัดจังหวะขณะกำลังวาร์ปเสากลับ
			HUB.BossRoutineStartTime = os.clock()

			local function shouldAbortReturn()
				if not HUB.Alive or _cancelBossRoutine or not HUB.Config.autoFarmBoss or _bossRunSerial ~= myRunId or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return true end
				if HUB.IsWorldBossBusy() then return true end
				local ch = LocalPlayer.Character
				local h = ch and ch:FindFirstChildOfClass("Humanoid")
				if not h or h.Health <= 0 then return true end
				if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then return true end
				return false
			end

			returnToOrigin(shouldAbortReturn, function(text)
				if HUB.UI.BossStatusLabel and _bossRunSerial == myRunId then HUB.UI.BossStatusLabel.Text = text end
			end)
		end)

		if not success and err then
			warn("[Hunting Together Hub] Auto Boss Routine Error: " .. tostring(err))
		end

		if _bossRunSerial == myRunId then
			_isBossRoutine = false
			HUB.IsBossRoutineActive = false
			HUB.IsCollectingBossDrops = false
			HUB.BossRoutineStartTime = nil
			HUB.CurrentTargetBoss = nil
			if HUB.UI.BossStatusLabel then
				if HUB.Config.autoFarmBoss then
					HUB.UI.BossStatusLabel.Text = "สถานะ: พร้อมทำงาน · สแตนด์บายรอบอสเกิด..."
				else
					HUB.UI.BossStatusLabel.Text = "สถานะ: ปิดใช้งาน"
				end
			end
		end
	end

	HUB.RunAutoBossRoutine = runAutoBossRoutine
	HUB.CancelAutoBossRoutine = function(shouldReturn)
		_bossRunSerial = _bossRunSerial + 1
		_cancelBossRoutine = true
		_isBossRoutine = false
		HUB.IsBossRoutineActive = false
		HUB.IsCollectingBossDrops = false
		HUB.BossRoutineStartTime = nil
		HUB.CurrentTargetBoss = nil
		if HUB.CancelNavigation then
			pcall(HUB.CancelNavigation)
		end
		if not shouldReturn and not HUB.IsSellingRoutineActive and not HUB.IsWorldBossRoutineActive and HUB.CancelReturnToOrigin then
			pcall(HUB.CancelReturnToOrigin)
		end
		pcall(function()
			local char = LocalPlayer.Character
			local root = char and char:FindFirstChild("HumanoidRootPart")
			local hum = char and char:FindFirstChildOfClass("Humanoid")
			if root then root.Anchored = false end
			if hum and root then hum:MoveTo(root.Position) end
			setSprinting(false)
		end)
		if HUB.UI.BossStatusLabel and not HUB.Config.autoFarmBoss then
			HUB.UI.BossStatusLabel.Text = "สถานะ: ปิดใช้งาน"
		end
		if shouldReturn and HUB.Config.autoFarmBoss and not HUB.IsWorldBossBusy() then
			task.spawn(function()
				if HUB.ReturnToOrigin then
					HUB.ReturnToOrigin(function()
						if not HUB.Alive or not HUB.Config.autoFarmBoss or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then
							return true
						end
						return HUB.IsWorldBossBusy()
					end)
				end
			end)
		elseif not HUB.IsSellingRoutineActive and not HUB.IsWorldBossBusy() and not HUB.Config.autoFarmBoss then
			clearOrigin()
		end
	end
	HUB.IsBossAlive = isBossAlive
	HUB.GetBossCountdown = getBossCountdown
	HUB.CheckAndTriggerAutoBoss = function()
		if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then return end
		if HUB.IsWorldBossBusy() then return end
		if not _isBossRoutine and not HUB.IsReturningToOrigin and HUB.Config.autoFarmBoss then
			local candidate = getNextAliveSelectedBoss()
			if candidate and not HUB.Navigating and not HUB.Dodging and not HUB.IsSellingRoutineActive then
				task.spawn(runAutoBossRoutine)
			end
		end
	end

	-- Startup Grace Check: หากเปิดใช้งานไว้ตั้งแต่โหลดสคริปต์ ให้รอ 4.5s แล้วเช็คบอส
	if HUB.Config.autoFarmBoss then
		task.delay(4.5, function()
			if HUB.Alive and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN and HUB.Config.autoFarmBoss then
				HUB.CheckAndTriggerAutoBoss()
			end
		end)
	end

	-- Background Watcher: ตรวจจับบอสเกิดหรือกำลังจะเกิดล่วงหน้าเป็นระยะทุก 1 วินาที
	task.spawn(function()
		while HUB.Alive and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN do
			task.wait(1.0)
			if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then
				if HUB.UI.BossStatusLabel and HUB.Config.autoFarmBoss and not _isBossRoutine then
					HUB.UI.BossStatusLabel.Text = "สถานะ: พักการทำงาน (อยู่ในดันเจี้ยน)"
				end
			elseif HUB.IsWorldBossBusy() then
				if HUB.UI.BossStatusLabel and HUB.Config.autoFarmBoss and not _isBossRoutine then
					HUB.UI.BossStatusLabel.Text = "สถานะ: พักชั่วคราว (หลีกทางให้ World Boss)"
				end
			elseif HUB.Config.autoFarmBoss and not _isBossRoutine and not HUB.IsReturningToOrigin and not HUB.Navigating and not HUB.Dodging then
				local candidate = getNextAliveSelectedBoss()
				if candidate and not HUB.IsSellingRoutineActive then
					task.spawn(runAutoBossRoutine)
				end
			end
		end
	end)

	-- 9.30 Self-Healing Watchdog (ทุก 5 วินาที): ตรวจจับและปลดล็อค Flag / Routine ที่ค้างเกินเวลาแบบอัตโนมัติ
	task.spawn(function()
		local _stuckBossCount = 0
		local _stuckWbIdleCount = 0
		while HUB.Alive and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN do
			task.wait(5.0)
			local now = os.clock()

			-- 1. Boss Routine Watchdog: หากรูทีนล่าบอสค้างเกิน 240 วินาที ให้สั่ง Force-Reset ทันที
			if _isBossRoutine or HUB.IsBossRoutineActive then
				if HUB.BossRoutineStartTime and (now - HUB.BossRoutineStartTime > 240.0) then
					warn("[Hunting Together Hub] Watchdog: Auto Boss ค้างเกิน 240s — ปลดล็อคสถานะอัตโนมัติ")
					if HUB.CancelAutoBossRoutine then pcall(HUB.CancelAutoBossRoutine) end
					_isBossRoutine = false
					HUB.IsBossRoutineActive = false
					HUB.Navigating = false
					HUB.BossRoutineStartTime = nil
				end
			else
				HUB.BossRoutineStartTime = nil
			end

			-- 2. Sell Routine Watchdog: หากรูทีนขายของค้างเกิน 90 วินาที ให้สั่ง Force-Reset ทันที
			if HUB.IsSellingRoutineActive then
				if HUB.SellRoutineStartTime and (now - HUB.SellRoutineStartTime > 90.0) then
					warn("[Hunting Together Hub] Watchdog: Auto Sell ค้างเกิน 90s — ปลดล็อคสถานะอัตโนมัติ")
					if HUB.CancelAutoSellRoutine then pcall(HUB.CancelAutoSellRoutine) end
					HUB.IsSellingRoutineActive = false
					HUB.Navigating = false
					HUB.SellRoutineStartTime = nil
				end
			else
				HUB.SellRoutineStartTime = nil
			end

			-- 2.5 World Boss Routine Watchdog: หาก flag ค้างทั้งที่อยู่นอกสนามและกิจกรรมจบแล้วเกิน 30 วินาที ให้ปลดล็อคอัตโนมัติ
			if HUB.IsWorldBossRoutineActive and not HUB.IsInWorldBoss() and not (HUB.IsWorldBossEventActive and HUB.IsWorldBossEventActive()) then
				_stuckWbIdleCount = _stuckWbIdleCount + 1
				if _stuckWbIdleCount >= 6 then
					_stuckWbIdleCount = 0
					warn("[Hunting Together Hub] Watchdog: Auto World Boss flag ค้างนอกกิจกรรมเกิน 30s — ปลดล็อคสถานะอัตโนมัติ")
					if HUB.CancelAutoWorldBossRoutine then pcall(HUB.CancelAutoWorldBossRoutine, false) end
				end
			else
				_stuckWbIdleCount = 0
			end

			-- 3. Monster Zone Idle & Stranded Origin Self-Healing
			if not _isBossRoutine and not HUB.IsBossRoutineActive and not HUB.IsSellingRoutineActive and not HUB.IsWorldBossRoutineActive and not HUB.IsReturningToOrigin and not HUB.Navigating and not HUB.Dodging then
				local ch = LocalPlayer.Character
				local rt = ch and ch:FindFirstChild("HumanoidRootPart")
				local hm = ch and ch:FindFirstChildOfClass("Humanoid")
				local isDungeon = HUB.IsDungeonPlace and HUB.IsDungeonPlace()
				local inWorldBoss = HUB.IsInWorldBoss()
				local worldBossBusy = HUB.IsWorldBossBusy()
				if rt and hm and hm.Health > 0 and not isHomeWarpActive() then
					-- 3.1 หากมี OriginCFrame ค้างอยู่ (เฉพาะเมื่อมีรูทีนที่ควรกลับจริง, ผู้ใช้ไม่ได้กดปิด Auto Play เอง, และไม่อยู่ในช่วง World Boss)
					if not isDungeon and not worldBossBusy and HUB.OriginCFrame and not (HUB.Config.autoFarmBoss and HUB.HasAliveSelectedBoss and HUB.HasAliveSelectedBoss()) then
						if HUB.UserDisabledAuto then
							clearFarmMemory("WatchdogDisabledAuto")
						elseif not HUB.Config.autoFarmBoss and not HUB.IsSellingRoutineActive and not HUB.IsWorldBossRoutineActive then
							clearOrigin()
						else
							task.spawn(function()
								if HUB.ReturnToOrigin then
									HUB.ReturnToOrigin(function()
										if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then
											return true
										end
										if not HUB.Config.autoFarmBoss and not HUB.IsSellingRoutineActive then
											return true
										end
										return HUB.IsWorldBossBusy()
									end)
								end
							end)
						end
					else
						local hasNearbyMonster = HUB.IsMonsterWithinRadius and HUB.IsMonsterWithinRadius(40)
						if isDungeon or inWorldBoss or hasNearbyMonster then
							if not HUB.UserDisabledAuto and not HUB.IsGameAutoActive() then
								_stuckBossCount = _stuckBossCount + 1
								if _stuckBossCount >= 3 then -- ยืนนิ่งเกิน 15 วินาที
									_stuckBossCount = 0
									if HUB.EnsureGameAutoActive then
										HUB.EnsureGameAutoActive(4, 0.3, inWorldBoss)
									end
								end
							else
								_stuckBossCount = 0
							end
						else
							_stuckBossCount = 0
						end
					end
				else
					_stuckBossCount = 0
				end
			end
		end
	end)
end

-- 9.31 Auto World Boss Worker (ทิ้งฟาร์ม/Auto Boss -> วาร์ปด่วน -> สำรองกลับเมืองเข้า Portal -> ตายกลับไปตีต่อจนจบ -> กลับจุดเดิม)
do
	local WB_GATE_TOWN = Vector3.new(-14, 4.5, 62)
	local WB_GATE_ROAD = Vector3.new(-18, 1.25, 76)
	local WB_GATE_POS = Vector3.new(-27, 1.25, 89.5)
	local WB_FIGHT_SECONDS = 1200
	local WB_RETURN_DELAY = 10
	local WB_WARP_COOLDOWN = 3.2

	local _wbRunSerial = 0
	local _isWbRoutine = false
	local _cancelWbRoutine = false
	local _lastWbWarpFire = 0
	local _wbRemoteBound = nil
	local _boundResultGui = nil
	local _lastWbCoatUse = 0
	local _cachedMonsterData = nil
	local _lastMonsterDataRetry = 0
	local _cachedElementData = nil
	local _lastElementDataRetry = 0
	local _cachedWbModel = nil
	local _lastWbTargetLockAt = 0
	local _wbRelockTask = nil
	local _wbCurTargetBound = nil
	local _lastRawBuffs, _lastDecodedBuffs = nil, nil
	local _lastRawItems, _lastDecodedItems = nil, nil

	local FALLBACK_WINNING_ELEMENT = {
		wind = "earth",
		earth = "fire",
		fire = "water",
		water = "wind",
	}

	local function getMonsterDataTable()
		if _cachedMonsterData then
			return _cachedMonsterData
		end
		local nowClk = os.clock()
		if nowClk - _lastMonsterDataRetry < 2.5 then
			return nil
		end
		_lastMonsterDataRetry = nowClk
		local shared = ReplicatedStorage:FindFirstChild("Shared")
		local mdMod = shared and shared:FindFirstChild("MonsterData")
		if mdMod then
			local ok, md = pcall(require, mdMod)
			if ok and type(md) == "table" then
				_cachedMonsterData = md
				return md
			end
		end
		return nil
	end

	local function getElementDataTable()
		if _cachedElementData then
			return _cachedElementData
		end
		local nowClk = os.clock()
		if nowClk - _lastElementDataRetry < 2.5 then
			return nil
		end
		_lastElementDataRetry = nowClk
		local shared = ReplicatedStorage:FindFirstChild("Shared")
		local edMod = shared and shared:FindFirstChild("ElementData")
		if edMod then
			local ok, ed = pcall(require, edMod)
			if ok and type(ed) == "table" then
				_cachedElementData = ed
				return ed
			end
		end
		return nil
	end

	local function matchesWorldBossText(lowerText)
		if type(lowerText) ~= "string" or #lowerText == 0 then
			return false
		end
		if string.find(lowerText, "world boss", 1, true)
			or string.find(lowerText, "worldboss", 1, true)
			or string.find(lowerText, "stormhorn", 1, true)
			or string.find(lowerText, "vesperbloom", 1, true)
			or string.find(lowerText, "prismveil", 1, true) then
			return true
		end
		if HUB.GetWorldBossArenas then
			for _, arena in ipairs(HUB.GetWorldBossArenas()) do
				local aName = string.lower(tostring(arena.name or ""))
				local aId = string.lower(tostring(arena.id or ""))
				if (aName ~= "" and string.find(lowerText, aName, 1, true))
					or (aId ~= "" and string.find(lowerText, aId, 1, true)) then
					return true
				end
			end
		end
		return false
	end

	local function setWbStatus(text)
		if HUB.UI and HUB.UI.WorldBossStatusLabel then
			HUB.UI.WorldBossStatusLabel.Text = text
		end
	end

	local function getWorldBossRemote()
		local remotes = ReplicatedStorage:FindFirstChild("Remotes")
		local wb = remotes and remotes:FindFirstChild("WorldBoss")
		if wb and wb:IsA("RemoteEvent") then
			return wb
		end
		return nil
	end

	local function isExcludedTownObj(obj)
		if not obj then return true end
		for _, p in ipairs(Players:GetPlayers()) do
			if p.Character and (obj == p.Character or obj:IsDescendantOf(p.Character)) then
				return true
			end
		end
		local cur = obj
		while cur and cur ~= workspace do
			local nm = string.lower(cur.Name)
			if string.find(nm, "forge_weapon", 1, true)
				or nm == "oon"
				or string.find(nm, "dungeongate", 1, true)
				or string.find(nm, "warppillar", 1, true)
				or string.find(nm, "merchant", 1, true)
				or string.find(nm, "blacksmith", 1, true)
				or string.find(nm, "craft", 1, true)
				or string.find(nm, "dummy", 1, true)
				or string.find(nm, "lumibossfx", 1, true) then
				return true
			end
			if cur:IsA("Terrain") then
				return true
			end
			cur = cur.Parent
		end
		return false
	end

	local function findTownWorldBossPortal()
		local parts = nil
		pcall(function()
			parts = workspace:GetPartBoundsInRadius(WB_GATE_POS, 24.0)
		end)
		if not parts or #parts == 0 then
			return nil
		end

		local bestScore = -1
		local bestEntry = nil
		local seenContainers = {}

		for _, part in ipairs(parts) do
			if part and part:IsA("BasePart") and not isExcludedTownObj(part) then
				local pName = string.lower(part.Name)
				local sizeMax = math.max(part.Size.X, part.Size.Y, part.Size.Z)
				local isHugeFloor = (sizeMax > 36.0)
					or string.find(pName, "ground", 1, true)
					or string.find(pName, "floor", 1, true)
					or string.find(pName, "road", 1, true)
					or string.find(pName, "grass", 1, true)
					or string.find(pName, "terrain", 1, true)
				if not isHugeFloor then
					local container = part
					if part.Parent and part.Parent:IsA("Model") and part.Parent ~= workspace then
						container = part.Parent
					end
					if not seenContainers[container] then
						seenContainers[container] = true
						local cName = string.lower(container.Name)
						local prompt = container:FindFirstChildWhichIsA("ProximityPrompt", true)
						local clickDet = container:FindFirstChildWhichIsA("ClickDetector", true)
						local touchTx = container:FindFirstChildWhichIsA("TouchTransmitter", true)
						local isNamedPortal = string.find(cName, "worldboss", 1, true)
							or string.find(cName, "world_boss", 1, true)
							or string.find(cName, "bossgate", 1, true)
							or string.find(cName, "boss_gate", 1, true)
							or string.find(cName, "portal", 1, true)
							or (string.find(cName, "gate", 1, true) and not string.find(cName, "dungeongate", 1, true))
						local distToGate = (part.Position - WB_GATE_POS).Magnitude

						if isNamedPortal or prompt or clickDet or (touchTx and distToGate <= 18.0) then
							local score = 0
							if isNamedPortal then score = score + 50 end
							if prompt then score = score + 30 end
							if clickDet then score = score + 25 end
							if touchTx then score = score + 20 end
							score = score - distToGate
							if score > bestScore then
								bestScore = score
								local touchPart = part
								if touchTx and touchTx.Parent and touchTx.Parent:IsA("BasePart") then
									touchPart = touchTx.Parent
								end
								bestEntry = {
									container = container,
									part = touchPart,
									pos = touchPart.Position,
									prompt = prompt,
									clickDetector = clickDet,
									touchInterest = touchTx,
								}
							end
						end
					end
				end
			end
		end

		return bestEntry
	end

	local function clickNoticeWarpButton()
		local pg = LocalPlayer:FindFirstChild("PlayerGui")
		if not pg then return false end
		local fs = EXEC.firesignal or rawget(EXEC.env, "firesignal")
		local clickedAny = false

		local function scanGui(rootGui)
			if not rootGui then return end
			if rootGui:IsA("ScreenGui") and rootGui.Enabled == false then return end
			for _, desc in ipairs(rootGui:GetDescendants()) do
				if (desc:IsA("TextButton") or desc:IsA("ImageButton")) and desc.Visible == true then
					local nm = string.lower(desc.Name)
					local txt = ""
					if desc:IsA("TextButton") then
						txt = string.lower(desc.Text or "")
					end
					local matchesWarp = string.find(nm, "warp", 1, true)
						or string.find(txt, "warp", 1, true)
						or string.find(txt, "วาร์ป", 1, true)
					if matchesWarp then
						if type(fs) == "function" then
							pcall(fs, desc.MouseButton1Click)
							pcall(fs, desc.Activated)
							clickedAny = true
						end
					end
				end
			end
		end

		scanGui(pg:FindFirstChild("HuntWorldBossNotice"))
		local lumiUi = pg:FindFirstChild("LumiUI")
		if lumiUi then
			local confirm = lumiUi:FindFirstChild("Confirm", true)
			if confirm and (not confirm:IsA("GuiObject") or confirm.Visible == true) then
				local confirmTxt = ""
				for _, d in ipairs(confirm:GetDescendants()) do
					if d:IsA("TextLabel") then
						local lt = string.lower(d.Text or "")
						if matchesWorldBossText(lt) then
							confirmTxt = lt
							break
						end
					end
				end
				if #confirmTxt > 0 then
					scanGui(confirm)
				end
			end
		end
		return clickedAny
	end

	local function isNoticeGuiOpen()
		local pg = LocalPlayer:FindFirstChild("PlayerGui")
		if not pg then return false end
		local noticeGui = pg:FindFirstChild("HuntWorldBossNotice")
		if noticeGui then
			if noticeGui:IsA("ScreenGui") and noticeGui.Enabled == true then
				return true
			elseif noticeGui:IsA("GuiObject") and noticeGui.Visible == true then
				return true
			end
		end
		local lumiUi = pg:FindFirstChild("LumiUI")
		local confirm = lumiUi and lumiUi:FindFirstChild("Confirm", true)
		if confirm and (not confirm:IsA("GuiObject") or confirm.Visible == true) then
			for _, d in ipairs(confirm:GetDescendants()) do
				if d:IsA("TextLabel") then
					local lt = string.lower(d.Text or "")
					if matchesWorldBossText(lt) then
						return true
					end
				end
			end
		end
		return false
	end

	local function isNoticeWarpAvailable()
		if isNoticeGuiOpen() then
			return true
		end
		if HUB.IsInTown and HUB.IsInTown() then
			return false
		end
		local st = HUB.WorldBossState
		if st and st.noticeExpiresAt and os.clock() <= st.noticeExpiresAt then
			return true
		end
		return false
	end

	local function tryNoticeWarp(shouldAbort)
		if HUB.IsInWorldBoss() then return true end
		if not isNoticeWarpAvailable() then return false end

		local noticeWasOpen = isNoticeGuiOpen()
		if not noticeWasOpen and HUB.IsInTown() then
			return false
		end

		local wbRemote = getWorldBossRemote()
		if (os.clock() - _lastWbWarpFire) < WB_WARP_COOLDOWN then
			task.wait(0.25)
		end
		if shouldAbort() then return false end

		setWbStatus("สถานะ: พบ World Boss! กำลังกดวาร์ปด่วนเข้าสู่สนาม...")
		if HUB.CancelNavigation then
			pcall(HUB.CancelNavigation)
		end

		_lastWbWarpFire = os.clock()
		local clickedUi = clickNoticeWarpButton()
		if wbRemote then
			pcall(function()
				wbRemote:FireServer("warp")
			end)
		end

		local maxWait = (clickedUi or noticeWasOpen) and 3.2 or 1.8
		local waitStart = os.clock()
		while (os.clock() - waitStart < maxWait) and not shouldAbort() do
			if HUB.IsInWorldBoss() then
				return true
			end
			if HUB.IsInTown() and not clickedUi and (os.clock() - waitStart >= 0.85) then
				local c = LocalPlayer.Character
				local r = c and c:FindFirstChild("HumanoidRootPart")
				if not (r and r.Anchored) then
					break
				end
			end
			task.wait(0.12)
		end
		return HUB.IsInWorldBoss()
	end

	local function triggerPortalMechanisms(portal)
		local fs = EXEC.firesignal or rawget(EXEC.env, "firesignal")
		local fcd = rawget(EXEC.env, "fireclickdetector")
		local fti = rawget(EXEC.env, "firetouchinterest")
		local fpp = EXEC.fireproximityprompt or rawget(EXEC.env, "fireproximityprompt")

		local char = LocalPlayer.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		local hum = char and char:FindFirstChildOfClass("Humanoid")

		if portal then
			if portal.prompt and portal.prompt.Parent and portal.prompt.Enabled then
				if type(fpp) == "function" then
					pcall(fpp, portal.prompt, 0)
				end
				pcall(function()
					portal.prompt:InputHoldBegin()
					task.wait(math.clamp(tonumber(portal.prompt.HoldDuration) or 0.15, 0.08, 1.5))
					portal.prompt:InputHoldEnd()
				end)
			end
			if portal.clickDetector and portal.clickDetector.Parent and type(fcd) == "function" then
				pcall(fcd, portal.clickDetector)
			end
			if root and portal.part and portal.part.Parent then
				if type(fti) == "function" then
					pcall(function()
						fti(root, portal.part, 0)
						task.wait(0.05)
						fti(root, portal.part, 1)
					end)
				end
				if hum then
					pcall(function()
						local tPos = portal.part.Position
						hum:MoveTo(tPos)
					end)
				end
			end
		else
			-- แม้ยังไม่พบโมเดลเฉพาะ ให้เดินเหยียบพิกัด Gate.Position และลองยิง warp ที่หน้าประตูด้วย
			if hum and root then
				local stepOffset = Vector3.new(math.random(-2, 2), 0, math.random(-2, 2))
				pcall(function()
					hum:MoveTo(snapToGround(WB_GATE_POS + stepOffset, WB_GATE_POS.Y))
				end)
			end
		end

		if type(fs) == "function" then
			clickNoticeWarpButton()
		end
		local wbRemote = getWorldBossRemote()
		if wbRemote and (os.clock() - _lastWbWarpFire) >= WB_WARP_COOLDOWN then
			_lastWbWarpFire = os.clock()
			pcall(function()
				wbRemote:FireServer("warp")
			end)
		end
	end

	-- สร้างชุด Waypoint อ้อมสิ่งกีดขวางกลางเมือง (EventBooth X=[-11.7..11.7], Z=[23.8..50.5], เสาวาร์ป, บอร์ด)
	local function buildTownPortalWaypoints(startPos, gateTarget)
		local targetGate = snapToGround(gateTarget or WB_GATE_POS, WB_GATE_POS.Y)
		local wps = {}

		if math.abs(startPos.X) <= 13.5 and startPos.Z >= 22.0 and startPos.Z < 48.0 then
			-- เกิดหรือยืนอยู่ด้านหน้าภายในบูธ EventBooth -> ถอยออกด้านหน้าแล้วอ้อมฝั่งซ้าย
			table.insert(wps, snapToGround(Vector3.new(0, 2.5, 16), 2.5))
			table.insert(wps, snapToGround(Vector3.new(-20, 2.5, 18), 2.5))
			table.insert(wps, snapToGround(Vector3.new(-20, 2.5, 56), 2.5))
		elseif startPos.Z < 24.0 then
			-- อยู่ฝั่งใต้ของ EventBooth (เช่น SpawnLocation (0, 0.6, 12)) -> อ้อมทางเดินโล่งฝั่งซ้ายหรือขวา
			if startPos.X <= 8.0 then
				table.insert(wps, snapToGround(Vector3.new(-20, 2.5, 18), 2.5))
				table.insert(wps, snapToGround(Vector3.new(-20, 2.5, 56), 2.5))
			else
				table.insert(wps, snapToGround(Vector3.new(18, 2.5, 22), 2.5))
				table.insert(wps, snapToGround(Vector3.new(18, 2.5, 58), 2.5))
			end
		elseif startPos.Z < 54.0 then
			-- อยู่ข้างบูธฝั่งตะวันตก (เช่น Merchant) หรือฝั่งตะวันออก -> เดินตัดผ่านมุมขอบบูธก่อนขึ้นถนน
			if startPos.X < 0 then
				table.insert(wps, snapToGround(Vector3.new(-20, 2.5, 56), 2.5))
			else
				table.insert(wps, snapToGround(Vector3.new(18, 2.5, 58), 2.5))
			end
		end

		if startPos.Z < 64.0 then
			table.insert(wps, snapToGround(WB_GATE_TOWN, WB_GATE_TOWN.Y))
		end
		if startPos.Z < 78.0 then
			table.insert(wps, snapToGround(WB_GATE_ROAD, WB_GATE_ROAD.Y))
		end
		table.insert(wps, targetGate)
		return wps
	end
	HUB._buildTownPortalWaypoints = buildTownPortalWaypoints

	local function townSpherecastCheck(origin, radius, dirVec, distance, char)
		if dirVec.Magnitude < 0.05 or distance <= 0.1 then
			return nil
		end
		local unitDir = dirVec.Unit
		local excluded = {}
		if char then
			table.insert(excluded, char)
		end
		local rp = RaycastParams.new()
		rp.FilterType = Enum.RaycastFilterType.Exclude
		rp.RespectCanCollide = true

		for _ = 1, 3 do
			rp.FilterDescendantsInstances = excluded
			local hit = workspace:Spherecast(origin, radius, unitDir * distance, rp)
			if not hit then
				return nil
			end
			-- ข้ามพื้นทางเดินราบ/ทางลาดที่เดินเหยียบขึ้นได้ (Normal.Y > 0.75 และต่ำกว่าตัวละคร)
			if hit.Normal.Y > 0.75 and hit.Position.Y < (origin.Y - 0.6) then
				table.insert(excluded, hit.Instance)
			else
				return hit
			end
		end
		return nil
	end

	local function getTownAvoidanceTarget(curPos, targetWp, char, state)
		local flatDelta = Vector3.new(targetWp.X - curPos.X, 0, targetWp.Z - curPos.Z)
		local flatDist = flatDelta.Magnitude
		if flatDist <= 0.3 then
			return targetWp
		end
		local moveDir = flatDelta.Unit
		local origin = curPos + Vector3.new(0, 0.35, 0)
		local probeDist = math.min(flatDist, 9.5)

		local directHit = townSpherecastCheck(origin, 1.75, moveDir, probeDist, char)
		if not directHit then
			if state then
				state.lastAvoidSign = 0
			end
			return targetWp
		end

		local now = os.clock()
		local prefSign = 1
		if state and state.lastAvoidSign ~= 0 and (now - (state.lastAvoidAt or 0)) < 0.8 then
			prefSign = state.lastAvoidSign
		elseif directHit.Normal then
			-- เลือกด้านที่สอดคล้องกับระนาบสิ่งกีดขวางหรือทิศสู่เป้าหมาย
			local crossY = moveDir:Cross(Vector3.new(directHit.Normal.X, 0, directHit.Normal.Z)).Y
			if crossY < 0 then
				prefSign = -1
			else
				prefSign = 1
			end
		end

		local baseMagnitudes = { 28, 50, 72, 95, 125, 180 }
		local bestDir = nil
		local bestScore = -1e9
		local bestSign = prefSign

		for _, mag in ipairs(baseMagnitudes) do
			local signs
			if mag == 180 then
				signs = { 1 }
			else
				signs = { prefSign, -prefSign }
			end
			for _, sgn in ipairs(signs) do
				local ang = mag * sgn
				local candDir = CFrame.Angles(0, math.rad(ang), 0):VectorToWorldSpace(moveDir)
				candDir = Vector3.new(candDir.X, 0, candDir.Z).Unit
				local candHit = townSpherecastCheck(origin, 1.6, candDir, 8.5, char)
				local clearDist = 8.5
				if candHit then
					clearDist = candHit.Distance
				end
				if clearDist >= 4.5 or not candHit then
					local testPos = curPos + candDir * clearDist
					local remDist = Vector3.new(targetWp.X - testPos.X, 0, targetWp.Z - testPos.Z).Magnitude
					local alignScore = -remDist
					if not candHit then
						alignScore = alignScore + 12.0
					end
					if state and state.lastAvoidSign ~= 0 and sgn == state.lastAvoidSign then
						alignScore = alignScore + 1.5
					end
					if alignScore > bestScore then
						bestScore = alignScore
						bestDir = candDir
						bestSign = sgn
					end
				end
			end
		end

		if bestDir then
			if state then
				state.lastAvoidSign = bestSign
				state.lastAvoidAt = now
			end
			return snapToGround(curPos + bestDir * 8.5, targetWp.Y)
		end

		return targetWp
	end
	HUB._getTownAvoidanceTarget = getTownAvoidanceTarget

	local function findTownEscapePos(curPos, forwardDir, char, avoidState)
		local baseDir = Vector3.new(forwardDir.X, 0, forwardDir.Z)
		if baseDir.Magnitude < 0.05 then
			baseDir = Vector3.new(0, 0, 1)
		else
			baseDir = baseDir.Unit
		end
		local origin = curPos + Vector3.new(0, 0.35, 0)
		local angles = { 90, -90, 120, -120, 60, -60, 150, -150, 180 }
		local bestDir = -baseDir
		local bestDist = -1
		local bestSign = 1

		for _, ang in ipairs(angles) do
			local candDir = CFrame.Angles(0, math.rad(ang), 0):VectorToWorldSpace(baseDir)
			candDir = Vector3.new(candDir.X, 0, candDir.Z).Unit
			local hit = townSpherecastCheck(origin, 1.6, candDir, 10.0, char)
			local d = 10.0
			if hit then
				d = hit.Distance
			end
			if not hit then
				bestDir = candDir
				bestDist = 10.0
				if ang < 0 then
					bestSign = -1
				else
					bestSign = 1
				end
				break
			elseif d > bestDist then
				bestDist = d
				bestDir = candDir
				if ang < 0 then
					bestSign = -1
				else
					bestSign = 1
				end
			end
		end

		if avoidState then
			avoidState.lastAvoidSign = bestSign
			avoidState.lastAvoidAt = os.clock()
		end
		return snapToGround(curPos + bestDir * 8.0, curPos.Y)
	end

	-- เดินอ้อมสิ่งกีดขวางในเมือง (EventBooth / NPCs / Board / Pillar) สู่ประตู World Boss พร้อม Spherecast Avoidance & Stuck Recovery
	local function walkTownToWorldBossGate(initialGateTarget, shouldAbort)
		local st = HUB.WorldBossState
		local char = LocalPlayer.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if not root or not hum or hum.Health <= 0 then return "dead" end
		if HUB.IsInWorldBoss() then return "entered" end

		local gateTarget = snapToGround(initialGateTarget or WB_GATE_POS, WB_GATE_POS.Y)
		local wps = buildTownPortalWaypoints(root.Position, gateTarget)
		local wpIdx = 1

		setWbStatus("สถานะ: กำลังวิ่งหลบสิ่งกีดขวางไปหน้า Portal World Boss...")
		HUB.Navigating = true
		setSprinting(true)
		local myCancelSerial = HUB.NavCancelSerial or 0
		local moveElapsed = 0
		local lockWait = 0
		local lastStepAt = os.clock()
		local lastPortalScanAt = 0
		local movedClearedAttr = false
		local reached = false

		local avoidState = { lastAvoidSign = 0, lastAvoidAt = 0 }
		local lastSamplePos = root.Position
		local lastSampleAt = os.clock()
		local stuckTime = 0
		local detourPos = nil
		local detourUntil = 0

		while moveElapsed < 18.0 do
			if shouldAbort() then break end
			if (HUB.NavCancelSerial or 0) ~= myCancelSerial then break end
			if isPlayerManualInput() then break end
			if HUB.IsPlayerDeadOrRespawning and HUB.IsPlayerDeadOrRespawning() then break end
			if HUB.IsInWorldBoss() then
				reached = true
				break
			end
			if not HUB.IsInTown() then break end

			char = LocalPlayer.Character
			root = char and char:FindFirstChild("HumanoidRootPart")
			hum = char and char:FindFirstChildOfClass("Humanoid")
			if not root or not hum or hum.Health <= 0 then break end

			local now = os.clock()
			local dt = now - lastStepAt
			lastStepAt = now

			if root.Anchored or hum.WalkSpeed <= 0.01 then
				lockWait = lockWait + dt
				lastSamplePos = root.Position
				lastSampleAt = now
				stuckTime = 0
				if lockWait >= 6.5 then
					break
				end
				task.wait(0.03)
			else
				moveElapsed = moveElapsed + dt
				if not movedClearedAttr then
					movedClearedAttr = true
					pcall(function()
						if (tonumber(LocalPlayer:GetAttribute("MoveLockUntil")) or 0) > 0 then
							LocalPlayer:SetAttribute("MoveLockUntil", 0)
						end
					end)
				end

				if now - lastPortalScanAt >= 0.25 then
					lastPortalScanAt = now
					local portal = findTownWorldBossPortal()
					if portal then
						st.sawGateInTown = true
						st.gateMissingSince = 0
						gateTarget = snapToGround(portal.pos, WB_GATE_POS.Y)
						wps[#wps] = gateTarget
					end
				end

				local curPos = root.Position
				local flatDistToGate = Vector3.new(gateTarget.X - curPos.X, 0, gateTarget.Z - curPos.Z).Magnitude
				if flatDistToGate <= 4.5 then
					reached = true
					break
				end

				while wpIdx < #wps do
					local curWp = wps[wpIdx]
					local distWp = Vector3.new(curWp.X - curPos.X, 0, curWp.Z - curPos.Z).Magnitude
					local distWpGate = Vector3.new(gateTarget.X - curWp.X, 0, gateTarget.Z - curWp.Z).Magnitude
					if distWp <= 4.5 or (curWp.Z >= 58.0 and flatDistToGate <= distWpGate + 2.0) then
						wpIdx = wpIdx + 1
					else
						break
					end
				end

				local targetWp = wps[wpIdx]
				local sampleDt = now - lastSampleAt
				if sampleDt >= 0.25 then
					local movedXZ = Vector3.new(curPos.X - lastSamplePos.X, 0, curPos.Z - lastSamplePos.Z).Magnitude
					local expected = math.max(14.0, hum.WalkSpeed) * sampleDt
					if movedXZ < expected * 0.22 then
						stuckTime = stuckTime + sampleDt
						if stuckTime >= 0.50 then
							stuckTime = 0
							if avoidState.lastAvoidSign ~= 0 then
								avoidState.lastAvoidSign = -avoidState.lastAvoidSign
							else
								avoidState.lastAvoidSign = 1
							end
							avoidState.lastAvoidAt = now
							local fwd = Vector3.new(targetWp.X - curPos.X, 0, targetWp.Z - curPos.Z)
							detourPos = findTownEscapePos(curPos, fwd, char, avoidState)
							detourUntil = now + 0.55
						end
					else
						stuckTime = 0
					end
					lastSamplePos = curPos
					lastSampleAt = now
				end

				local steerTarget = nil
				if detourPos and now < detourUntil then
					local dDetour = Vector3.new(detourPos.X - curPos.X, 0, detourPos.Z - curPos.Z).Magnitude
					if dDetour > 2.0 then
						steerTarget = detourPos
					else
						detourPos = nil
					end
				end
				if not steerTarget then
					detourPos = nil
					steerTarget = getTownAvoidanceTarget(curPos, targetWp, char, avoidState)
				end

				pcall(function()
					hum:MoveTo(steerTarget)
				end)
				task.wait(0.05)
			end
		end

		pcall(function()
			local c = LocalPlayer.Character
			local h = c and c:FindFirstChildOfClass("Humanoid")
			if h then
				h:Move(Vector3.zero, false)
			end
		end)
		setSprinting(false)
		HUB.Navigating = false

		if HUB.IsInWorldBoss() then return "entered" end
		if HUB.IsPlayerDeadOrRespawning and HUB.IsPlayerDeadOrRespawning() then return "dead" end
		if shouldAbort() then return "aborted" end
		if reached then return "reached" end
		return "done"
	end

	local function enterViaTownPortal(shouldAbort)
		local st = HUB.WorldBossState
		if HUB.IsPlayerDeadOrRespawning and HUB.IsPlayerDeadOrRespawning() then
			return "dead"
		end
		local char = LocalPlayer.Character
		local root = char and char:FindFirstChild("HumanoidRootPart")
		local hum = char and char:FindFirstChildOfClass("Humanoid")
		if not root or not hum or hum.Health <= 0 then
			return "dead"
		end

		if HUB.IsInWorldBoss() then
			return "entered"
		end

		-- 1. หากยังอยู่นอกเมือง (และอยู่นอกสนาม World Boss จริง ๆ) ให้วาร์ปกลับเมืองก่อน (เสาวาร์ปใกล้ตัวก่อน -> สำรอง HomeWarp)
		if not HUB.IsInTown() then
			if HUB.IsInWorldBoss(root.Position) then
				return "entered"
			end
			if HUB.CancelNavigation then
				pcall(HUB.CancelNavigation)
			end
			if HUB.DisableGameAutoPlay then
				HUB.DisableGameAutoPlay("worldboss_exit")
			end
			local nearPillar, nearDist = getNearestUnlockedPillar(root.Position)
			if nearPillar and nearDist and nearDist <= 220.0 then
				local pWarpId = nearPillar:GetAttribute("WarpId") or string.gsub(nearPillar.Name, "^WarpPillar_", "")
				if pWarpId ~= "Town" then
					setWbStatus("สถานะ: กดวาร์ปไม่ทัน — กำลังใช้เสาวาร์ปกลับเมือง...")
					executePillarWarp(nearPillar, "Town", shouldAbort)
				end
			end
			if shouldAbort() then return "aborted" end
			if HUB.IsPlayerDeadOrRespawning and HUB.IsPlayerDeadOrRespawning() then return "dead" end
			if not HUB.IsInTown() and not HUB.IsInWorldBoss() then
				setWbStatus("สถานะ: กดวาร์ปไม่ทัน — กำลังร่าย HomeWarp กลับเมือง...")
				warpToTown(shouldAbort, setWbStatus)
			end
			if shouldAbort() then return "aborted" end
			if HUB.IsPlayerDeadOrRespawning and HUB.IsPlayerDeadOrRespawning() then return "dead" end
			if HUB.IsInWorldBoss() then return "entered" end
			if not HUB.IsInTown() then
				return "retry"
			end
		end

		-- 2. อยู่ในเมืองแล้ว -> วิ่งตรงตามถนนโล่งในเมืองสู่ World Boss Gate ทันที (0ms)
		local portal = findTownWorldBossPortal()
		if portal then
			st.sawGateInTown = true
			st.gateMissingSince = 0
		end
		local gateTarget = snapToGround((portal and portal.pos) or WB_GATE_POS, WB_GATE_POS.Y)

		local walkRes = walkTownToWorldBossGate(gateTarget, shouldAbort)
		if walkRes == "aborted" then return "aborted" end
		if walkRes == "dead" then return "dead" end
		if walkRes == "entered" or HUB.IsInWorldBoss() then return "entered" end

		-- ตรวจระยะจริงก่อนเข้า Trigger เสมอ (หากการเดินถูกขัดจังหวะกลางคัน ห้ามหยุดรอ ให้วิ่งซ้ำทันที)
		char = LocalPlayer.Character
		root = char and char:FindFirstChild("HumanoidRootPart")
		hum = char and char:FindFirstChildOfClass("Humanoid")
		if not root or not hum or hum.Health <= 0 or (HUB.IsPlayerDeadOrRespawning and HUB.IsPlayerDeadOrRespawning()) then
			return "dead"
		end

		portal = findTownWorldBossPortal()
		if portal then
			st.sawGateInTown = true
			st.gateMissingSince = 0
			gateTarget = snapToGround(portal.pos, WB_GATE_POS.Y)
		end

		if (root.Position - gateTarget).Magnitude > 14.0 then
			return "retry_fast"
		end

		setWbStatus("สถานะ: ถึงหน้าประตูเมืองแล้ว — กำลังเข้า Portal World Boss...")
		triggerPortalMechanisms(portal)

		local waitT0 = os.clock()
		while (os.clock() - waitT0 < 1.5) and not shouldAbort() do
			if HUB.IsInWorldBoss() then
				return "entered"
			end
			if HUB.IsPlayerDeadOrRespawning and HUB.IsPlayerDeadOrRespawning() then
				return "dead"
			end
			task.wait(0.1)
		end

		if not portal then
			local nowSrv = workspace:GetServerTimeNow()
			local endsAt = tonumber(workspace:GetAttribute("WorldBossEndsAt")) or 0
			if st.sawGateInTown then
				if st.gateMissingSince == 0 then
					st.gateMissingSince = os.clock()
				elseif (os.clock() - st.gateMissingSince) >= 6.0 and endsAt <= nowSrv then
					return "ended"
				end
			elseif endsAt == 0 and (os.clock() - (st.noticedAt or 0) > 60.0) and not isNoticeWarpAvailable() then
				return "ended"
			end
		end

		return "retry"
	end

	local function isValidWorldBossModel(m)
		if not m or not m:IsA("Model") or not m.Parent then return false end
		if m:GetAttribute("WorldBossMinion") == true then return false end
		if m:GetAttribute("AnimDead") == true then return false end
		local hp = tonumber(m:GetAttribute("HP"))
		if hp and hp <= 0 then return false end
		return true
	end

	local function findWorldBossModel()
		if isValidWorldBossModel(_cachedWbModel) then
			return _cachedWbModel
		end
		_cachedWbModel = nil
		local md = getMonsterDataTable()
		local arenas = HUB.GetWorldBossArenas and HUB.GetWorldBossArenas() or {}
		for _, m in ipairs(CollectionService:GetTagged("Monster")) do
			if m and m:IsA("Model") and m.Parent then
				local mId = tostring(m:GetAttribute("MonsterId") or "")
				local mIdLower = string.lower(mId)
				local info = (type(md) == "table" and mId ~= "") and md[mId] or nil
				local isMinion = (m:GetAttribute("WorldBossMinion") == true)
					or (info and info.WorldBossMinion == true)
					or (string.find(mIdLower, "minion", 1, true) ~= nil)
				if not isMinion then
					if info and info.WorldBoss == true then
						_cachedWbModel = m
						return m
					end
					local mNameLower = string.lower(m.Name or "")
					for _, arena in ipairs(arenas) do
						local aId = string.lower(tostring(arena.id or ""))
						local aName = string.lower(tostring(arena.name or ""))
						if (aId ~= "" and mIdLower == aId) or (aName ~= "" and string.find(mNameLower, aName, 1, true)) then
							_cachedWbModel = m
							return m
						end
					end
					if string.find(mIdLower, "worldboss_", 1, true) and not info then
						_cachedWbModel = m
						return m
					end
				end
			end
		end
		return nil
	end

	-- บังคับล็อคเป้า World Boss (กันเป้าหลุด/ค้างเมื่อผู้เล่นกด UI, ปุ่ม X, หรืออยู่นอกระยะ BotJson.Radius)
	local function ensureWorldBossTargetLock(wbModel, root, force)
		if not isValidWorldBossModel(wbModel) or not wbModel.PrimaryPart then
			return false, "no_boss"
		end
		if HUB.IsPlayerDeadOrRespawning and HUB.IsPlayerDeadOrRespawning() then
			return false, "dead"
		end
		if isHomeWarpActive() then
			return false, "homewarp"
		end
		if LocalPlayer:GetAttribute("ActionMode") == true then
			return false, "action_mode"
		end

		local ch = LocalPlayer.Character
		local useRoot = root or (ch and ch:FindFirstChild("HumanoidRootPart"))
		local hum = ch and ch:FindFirstChildOfClass("Humanoid")
		if not useRoot or not hum or hum.Health <= 0 then
			return false, "no_root"
		end

		-- CombatClient:5364 ตัด TargetLocked ทิ้งอัตโนมัติเมื่อระยะ > 150 studs
		local dist = (wbModel.PrimaryPart.Position - useRoot.Position).Magnitude
		if dist > 145.0 then
			if not HUB.Dodging then
				hum:MoveTo(wbModel.PrimaryPart.Position)
			end
			return false, "too_far"
		end

		local ct = LocalPlayer:FindFirstChild("CurrentTarget")
		local curVal = (ct and ct:IsA("ObjectValue")) and ct.Value or nil
		local isLocked = (LocalPlayer:GetAttribute("TargetLocked") == true)
		if curVal == wbModel and isLocked then
			return true, "already_locked"
		end

		local nowClk = os.clock()
		if not force and (nowClk - _lastWbTargetLockAt < 0.35) then
			return false, "throttled"
		end

		if ct and ct:IsA("ObjectValue") then
			pcall(function() ct.Value = wbModel end)
		end
		local lumiLock = LocalPlayer:FindFirstChild("LumiLockTarget")
		if lumiLock and lumiLock:IsA("BindableEvent") then
			pcall(function() lumiLock:Fire(wbModel) end)
		end
		_lastWbTargetLockAt = nowClk
		return true, "locked"
	end
	HUB.EnsureWorldBossTargetLock = ensureWorldBossTargetLock

	function HUB.GetWorldBossWinningCoat(bossElement)
		local defElem = string.lower(tostring(bossElement or ""))
		if defElem == "" then
			return nil, nil, nil
		end
		local winElem = nil
		local bestMult = 1.0
		local ed = getElementDataTable()
		local chart = (type(ed) == "table") and ed.Chart or nil
		if type(chart) == "table" then
			for atkElem, row in pairs(chart) do
				if type(row) == "table" then
					local mult = tonumber(row[defElem])
					if mult and mult > bestMult then
						bestMult = mult
						winElem = string.lower(tostring(atkElem))
					end
				end
			end
		end
		if not winElem then
			winElem = FALLBACK_WINNING_ELEMENT[defElem]
		end
		if not winElem then
			return nil, nil, nil
		end
		return winElem, "weapon_coat_" .. winElem, "coat_w_" .. winElem
	end

	function HUB.ResolveWorldBossElement(bossModel)
		if bossModel and bossModel.Parent then
			local attrElem = string.lower(tostring(bossModel:GetAttribute("Element") or ""))
			if attrElem ~= "" then
				return attrElem
			end
			local mId = tostring(bossModel:GetAttribute("MonsterId") or "")
			local md = getMonsterDataTable()
			local info = (type(md) == "table" and mId ~= "") and md[mId] or nil
			if info and type(info.Element) == "string" and #info.Element > 0 then
				return string.lower(info.Element)
			end
		end
		if HUB.IsInWorldBoss then
			local inWb, arena = HUB.IsInWorldBoss()
			if inWb and arena and type(arena.element) == "string" and #arena.element > 0 then
				return string.lower(arena.element)
			end
		end
		local st = HUB.WorldBossState
		local bName = string.lower(tostring((st and st.bossName) or ""))
		if bName ~= "" and HUB.GetWorldBossArenas then
			for _, arena in ipairs(HUB.GetWorldBossArenas()) do
				local aName = string.lower(tostring(arena.name or ""))
				if aName ~= "" and (bName == aName or string.find(bName, aName, 1, true) or string.find(aName, bName, 1, true)) then
					if type(arena.element) == "string" and #arena.element > 0 then
						return string.lower(arena.element)
					end
				end
			end
		end
		return nil
	end

	local function tryApplyWorldBossElementCoat(bossModel, dryRun)
		if HUB.Config.autoWorldBossElementCoat == false then
			return false, "disabled"
		end
		local bossElem = HUB.ResolveWorldBossElement(bossModel)
		if not bossElem or bossElem == "" then
			return false, "unknown_boss_element"
		end
		local winElem, coatItemId, buffId = HUB.GetWorldBossWinningCoat(bossElem)
		if not winElem or not coatItemId then
			return false, "no_counter"
		end

		local curElem = string.lower(tostring(LocalPlayer:GetAttribute("WeaponElement") or ""))
		local nowSrv = workspace:GetServerTimeNow()
		local winRemaining = 0
		local hasBuffEntry = false
		local rawBuffs = (HUB.GetPrivateAttr and HUB.GetPrivateAttr("BuffsJson")) or LocalPlayer:GetAttribute("BuffsJson")
		if type(rawBuffs) == "string" and #rawBuffs > 0 then
			local buffs = nil
			if rawBuffs == _lastRawBuffs and type(_lastDecodedBuffs) == "table" then
				buffs = _lastDecodedBuffs
			else
				local okJ, decodedB = pcall(HttpService.JSONDecode, HttpService, rawBuffs)
				if okJ and type(decodedB) == "table" then
					_lastRawBuffs = rawBuffs
					_lastDecodedBuffs = decodedB
					buffs = decodedB
				end
			end
			if type(buffs) == "table" then
				for _, b in ipairs(buffs) do
					if type(b) == "table" and tostring(b.Id or "") == buffId then
						hasBuffEntry = true
						local endsAt = tonumber(b.EndsAt) or 0
						winRemaining = math.max(winRemaining, endsAt - nowSrv)
					end
				end
			end
		end
		if curElem == winElem and ((not hasBuffEntry) or winRemaining > 10.0) then
			return false, "already_active", coatItemId, winElem, curElem
		end

		local holdUntil = tonumber(LocalPlayer:GetAttribute("BuffHoldUntil")) or 0
		if holdUntil > nowSrv then
			return false, "buff_hold", coatItemId, winElem, curElem
		end

		local count = 0
		local rawItems = (HUB.GetPrivateAttr and HUB.GetPrivateAttr("ItemsJson")) or LocalPlayer:GetAttribute("ItemsJson")
		if type(rawItems) == "string" and #rawItems > 0 then
			local items = nil
			if rawItems == _lastRawItems and type(_lastDecodedItems) == "table" then
				items = _lastDecodedItems
			else
				local okI, decodedI = pcall(HttpService.JSONDecode, HttpService, rawItems)
				if okI and type(decodedI) == "table" then
					_lastRawItems = rawItems
					_lastDecodedItems = decodedI
					items = decodedI
				end
			end
			if type(items) == "table" then
				count = tonumber(items[coatItemId]) or 0
			end
		end
		if count <= 0 then
			return false, "out_of_stock", coatItemId, winElem, curElem
		end

		if dryRun == true then
			return true, "dry_run_ready", coatItemId, winElem, curElem
		end

		if os.clock() - _lastWbCoatUse < 4.0 then
			return false, "cooldown", coatItemId, winElem, curElem
		end

		local remotes = ReplicatedStorage:FindFirstChild("Remotes")
		local useItem = remotes and remotes:FindFirstChild("UseItem")
		if not useItem or not useItem:IsA("RemoteEvent") then
			return false, "no_remote", coatItemId, winElem, curElem
		end

		local okFire = pcall(function()
			useItem:FireServer(coatItemId)
		end)
		if okFire then
			_lastWbCoatUse = os.clock()
			return true, "used", coatItemId, winElem, curElem
		end
		return false, "fire_error", coatItemId, winElem, curElem
	end

	HUB.TryApplyWorldBossElementCoat = tryApplyWorldBossElementCoat

	HUB.FindTownWorldBossPortal = findTownWorldBossPortal

	-- Auto-Close UI สรุปผล World Boss (HuntWorldBossResult.Holder.Window.Ok)
	-- ใช้ firesignal(MouseButton1Click) ตาม WorldBossResultClient:452 ก่อน เพื่อไม่แตะ LumiPage:SetOpen (กัน error lacking capability Plugin)
	local function closeWorldBossResultUi()
		local closed = false
		pcall(function()
			local pg = LocalPlayer:FindFirstChild("PlayerGui")
			local resGui = pg and pg:FindFirstChild("HuntWorldBossResult")
			if not resGui or not resGui:IsA("ScreenGui") or resGui.Enabled ~= true then
				return
			end
			local holder = resGui:FindFirstChild("Holder")
			local win = holder and holder:FindFirstChild("Window")
			local okBtn = win and win:FindFirstChild("Ok")
			if not okBtn then
				for _, desc in ipairs(resGui:GetDescendants()) do
					if desc:IsA("GuiButton") and string.lower(desc.Name) == "ok" and desc.Visible and desc.Active then
						okBtn = desc
						break
					end
				end
			end
			local fs = EXEC.firesignal or rawget(EXEC.env, "firesignal")
			if okBtn and type(fs) == "function" then
				pcall(fs, okBtn.MouseButton1Click)
				if resGui.Enabled then
					pcall(fs, okBtn.Activated)
				end
			end
			if not resGui.Enabled then
				closed = true
			elseif HUB.CloseGamePage then
				HUB.CloseGamePage("HuntWorldBossResult", false)
				closed = (resGui.Enabled ~= true)
			end
		end)
		return closed
	end
	HUB.CloseWorldBossResultUi = closeWorldBossResultUi

	local function bindWorldBossResultGui(pg)
		if not pg then return end
		local resGui = pg:FindFirstChild("HuntWorldBossResult")
		if resGui and resGui ~= _boundResultGui and resGui:IsA("ScreenGui") then
			_boundResultGui = resGui
			HUB:AddConnection(resGui:GetPropertyChangedSignal("Enabled"):Connect(function()
				if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
				if resGui.Enabled ~= true then return end
				local st = HUB.WorldBossState
				local recentlyDefeated = st and (st.bossDefeatedAt or 0) > 0 and ((os.clock() - st.bossDefeatedAt) <= 30.0)
				if HUB.Config.autoWorldBoss == true or recentlyDefeated then
					task.delay(0.2, function()
						if HUB.Alive and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN then
							closeWorldBossResultUi()
						end
					end)
				end
			end))
		end
	end

	bindWorldBossResultGui(PlayerGui)
	HUB:AddConnection(PlayerGui.ChildAdded:Connect(function(child)
		if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
		if child and child.Name == "HuntWorldBossResult" then
			bindWorldBossResultGui(PlayerGui)
			if child:IsA("ScreenGui") and child.Enabled == true and HUB.Config.autoWorldBoss == true then
				task.delay(0.2, function()
					if HUB.Alive and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN then
						closeWorldBossResultUi()
					end
				end)
			end
		end
	end))

	local function runAutoWorldBossRoutine(forceCheck)
		if _isWbRoutine or not HUB.Alive or not HUB.Config.autoWorldBoss or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then
			return
		end
		if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then
			setWbStatus("สถานะ: พักการทำงาน (อยู่ในดันเจี้ยน)")
			return
		end
		local eventActive = HUB.IsWorldBossEventActive and HUB.IsWorldBossEventActive()
		if not eventActive and HUB.IsInTown() and findTownWorldBossPortal() ~= nil then
			HUB.WorldBossState.active = true
			eventActive = true
		end
		if not eventActive then
			if forceCheck then
				setWbStatus("สถานะ: ยังไม่พบกิจกรรม World Boss ที่กำลังเกิดอยู่")
			end
			return
		end

		_wbRunSerial = _wbRunSerial + 1
		local myRunId = _wbRunSerial
		_isWbRoutine = true
		_cancelWbRoutine = false

		local function shouldAbort()
			if not HUB.Alive or not HUB.Config.autoWorldBoss or _cancelWbRoutine or _wbRunSerial ~= myRunId or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then
				return true
			end
			if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then
				return true
			end
			return false
		end

		-- 1. บันทึกจุดฟาร์มเดิมก่อนละทิ้งการฟาร์มและ Auto Farm Boss
		if HUB.OriginCFrame == nil and not HUB.IsInTown() and not HUB.IsInWorldBoss() then
			captureOriginIfNeeded()
		end
		if HUB.OriginCFrame == nil and HUB.FarmAnchor and HUB.FarmAnchor.Z <= -300 then
			HUB.OriginCFrame = CFrame.new(HUB.FarmAnchor)
		end

		HUB.IsWorldBossRoutineActive = true
		HUB.UserDisabledAuto = false
		HUB.BotPausingAuto = false

		-- หยุด Auto Farm Boss / Auto Sell / ReturnToOrigin ที่กำลังทำงานอยู่ทันที โดยไม่ล้าง OriginCFrame!
		if HUB.CancelAutoBossRoutine then
			pcall(HUB.CancelAutoBossRoutine, false)
		end
		if HUB.IsSellingRoutineActive and HUB.CancelAutoSellRoutine then
			pcall(HUB.CancelAutoSellRoutine)
		end
		if HUB.CancelReturnToOrigin then
			pcall(HUB.CancelReturnToOrigin)
		end

		local st = HUB.WorldBossState
		local recentlyDied = (st.lastDiedAt or 0) > 0 and ((os.clock() - st.lastDiedAt) <= 25.0)
		local attemptedNoticeThisLife = false
		if not isNoticeGuiOpen() then
			if HUB.IsInTown() or recentlyDied then
				attemptedNoticeThisLife = true
			end
		end

		local okRun, errRun = pcall(function()
			while not shouldAbort() and (HUB.IsWorldBossEventActive and HUB.IsWorldBossEventActive()) do
				local loopYielded = false
				local char = LocalPlayer.Character
				local root = char and char:FindFirstChild("HumanoidRootPart")
				local hum = char and char:FindFirstChildOfClass("Humanoid")

				-- ระหว่างตัวละครตาย/รอเกิด รอระบบ Event-Driven Auto Respawn พาไปเกิดใหม่ในเมือง (โพลถี่ 0.05s เพื่อออกตัววิ่งทันทีที่เกิด)
				if not root or not hum or HUB.IsPlayerDeadOrRespawning() or hum.Health <= 0 then
					attemptedNoticeThisLife = true
					setWbStatus("สถานะ: ตัวละครตาย — รอเกิดใหม่ในเมืองเพื่อกลับไปตี World Boss ต่อ...")
					task.wait(0.05)
					loopYielded = true
				elseif HUB.IsInWorldBoss() then
					st.active = true
					attemptedNoticeThisLife = true

					if st.bossDefeatedAt and st.bossDefeatedAt > 0 then
						setWbStatus("สถานะ: ปราบ World Boss สำเร็จ! รอออกจากสนามกลับจุดฟาร์มเดิม...")
						local leaveWait = os.clock()
						while HUB.IsInWorldBoss() and (os.clock() - leaveWait < WB_RETURN_DELAY + 5.0) and not shouldAbort() do
							closeWorldBossResultUi()
							task.wait(0.3)
							loopYielded = true
						end
						if HUB.IsInWorldBoss() and not shouldAbort() then
							local wbRemote = getWorldBossRemote()
							if wbRemote then
								pcall(function()
									wbRemote:FireServer("leave")
								end)
							end
							task.wait(1.0)
							loopYielded = true
						end
						if not HUB.IsInWorldBoss() then
							st.active = false
							st.bossName = ""
							break
						elseif not loopYielded then
							task.wait(0.25)
							loopYielded = true
						end
					else
						local wbModel = findWorldBossModel()
						local wbDead = false
						if wbModel then
							local mId = tostring(wbModel:GetAttribute("MonsterId") or "")
							local md = getMonsterDataTable()
							local mInfo = (type(md) == "table" and mId ~= "") and md[mId] or nil
							if mInfo and type(mInfo.Name) == "string" and #mInfo.Name > 0 then
								st.bossName = mInfo.Name
							end
							local hp = tonumber(wbModel:GetAttribute("HP"))
							if (hp and hp <= 0) or wbModel:GetAttribute("AnimDead") == true then
								wbDead = true
							end
						elseif HUB.IsInWorldBoss then
							local inWb, arena = HUB.IsInWorldBoss()
							if inWb and arena and type(arena.name) == "string" and #arena.name > 0 then
								st.bossName = arena.name
							end
						end

						if wbDead then
							closeWorldBossResultUi()
							setWbStatus("สถานะ: World Boss ตายแล้ว — รอสรุปผลและออกจากสนาม...")
							task.wait(0.4)
							loopYielded = true
						else
							local _, coatReason, coatItemId, winElem = tryApplyWorldBossElementCoat(wbModel)
							local coatHint = ""
							if coatReason == "used" or coatReason == "already_active" then
								coatHint = winElem and (" · ธาตุ " .. string.upper(winElem)) or ""
							elseif coatReason == "out_of_stock" and coatItemId then
								coatHint = " · คัมภีร์หมด"
							end
							local _, lockReason = ensureWorldBossTargetLock(wbModel, root, false)
							local lockHint = (lockReason == "action_mode") and " · ปิด ActionMode เพื่อให้ล็อคเป้า" or ""
							local displayBossName = (type(st.bossName) == "string" and #st.bossName > 0) and st.bossName or "World Boss"
							setWbStatus(string.format("สถานะ: กำลังสู้ %s (Auto Play ทำงานต่อเนื่อง%s%s)...", displayBossName, coatHint, lockHint))
							HUB.UserDisabledAuto = false
							HUB.BotPausingAuto = false
							if LocalPlayer:GetAttribute("ActionMode") ~= true and not (HUB.IsPlayerDeadOrRespawning and HUB.IsPlayerDeadOrRespawning()) and not isHomeWarpActive() and not HUB.IsGameAutoActive() and HUB.EnsureGameAutoActive then
								HUB.EnsureGameAutoActive(4, 0.25, true)
							end
							task.wait(0.25)
							loopYielded = true
						end
					end
				else
					-- นอกสนาม World Boss
					if st.bossDefeatedAt and st.bossDefeatedAt > 0 and (os.clock() - st.bossDefeatedAt >= 1.5) then
						closeWorldBossResultUi()
						st.active = false
						st.bossName = ""
						break
					end

					local entered = false
					if not attemptedNoticeThisLife and isNoticeWarpAvailable() then
						attemptedNoticeThisLife = true
						entered = tryNoticeWarp(shouldAbort)
					end

					if not entered and not shouldAbort() and not HUB.IsInWorldBoss() then
						local portalRes = enterViaTownPortal(shouldAbort)
						if portalRes == "ended" then
							st.active = false
							break
						elseif portalRes == "aborted" then
							break
						elseif portalRes == "retry_fast" then
							task.wait(0.05)
							loopYielded = true
						elseif portalRes == "retry" then
							task.wait(0.25)
							loopYielded = true
						else
							task.wait(0.08)
							loopYielded = true
						end
					end
				end

				-- Ironclad Yield Guard: ป้องกัน 0-yield loop ทุกกรณี (เช่น entered/dead/desync)
				if not loopYielded then
					task.wait(0.08)
				end
			end
		end)

		if not okRun and errRun then
			warn("[Hunting Together Hub] Auto World Boss Error: " .. tostring(errRun))
		end

		if _wbRunSerial == myRunId then
			_isWbRoutine = false
			HUB.IsWorldBossRoutineActive = false
			if _wbRelockTask then
				pcall(task.cancel, _wbRelockTask)
				_wbRelockTask = nil
			end
			_cachedWbModel = nil
			st.active = false
			st.phase = "idle"
			st.bossDefeatedAt = 0
			st.sawGateInTown = false
			st.gateMissingSince = 0

			if HUB.Alive and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN and not (HUB.IsDungeonPlace and HUB.IsDungeonPlace()) then
				if HUB.Config.autoWorldBoss and not _cancelWbRoutine then
					local targetOrigin = HUB.OriginCFrame or (HUB.FarmAnchor and HUB.FarmAnchor.Z <= -300 and CFrame.new(HUB.FarmAnchor))
					if targetOrigin and not HUB.IsInWorldBoss() then
						setWbStatus("สถานะ: จบ World Boss แล้ว — กำลังพากลับจุดฟาร์มเดิม...")
						if HUB.ReturnToOrigin then
							HUB.ReturnToOrigin(function()
								return not HUB.Alive or not HUB.Config.autoWorldBoss or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN
							end, setWbStatus, targetOrigin)
						end
					end
					if HUB.Config.autoWorldBoss then
						setWbStatus("สถานะ: พร้อมทำงาน · สแตนด์บายรอ World Boss เกิด...")
					else
						setWbStatus("สถานะ: ปิดใช้งาน")
					end
				elseif not HUB.Config.autoWorldBoss then
					setWbStatus("สถานะ: ปิดใช้งาน")
				end
			end
		end
	end

	HUB.TriggerAutoWorldBoss = function(forceCheck)
		if _isWbRoutine or not HUB.Alive or not HUB.Config.autoWorldBoss or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then
			return
		end
		if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then
			return
		end
		if forceCheck or (HUB.IsWorldBossEventActive and HUB.IsWorldBossEventActive()) then
			task.spawn(runAutoWorldBossRoutine, forceCheck)
		end
	end

	HUB.CancelAutoWorldBossRoutine = function(shouldReturn)
		_wbRunSerial = _wbRunSerial + 1
		_cancelWbRoutine = true
		_isWbRoutine = false
		HUB.IsWorldBossRoutineActive = false
		if _wbRelockTask then
			pcall(task.cancel, _wbRelockTask)
			_wbRelockTask = nil
		end
		_cachedWbModel = nil
		if HUB.CancelNavigation then
			pcall(HUB.CancelNavigation)
		end
		if not shouldReturn and not HUB.IsBossRoutineActive and not HUB.IsSellingRoutineActive and HUB.CancelReturnToOrigin then
			pcall(HUB.CancelReturnToOrigin)
		end
		pcall(function()
			local char = LocalPlayer.Character
			local root = char and char:FindFirstChild("HumanoidRootPart")
			local hum = char and char:FindFirstChildOfClass("Humanoid")
			if root then root.Anchored = false end
			if hum and root then hum:MoveTo(root.Position) end
			setSprinting(false)
		end)
		if not HUB.Config.autoWorldBoss then
			setWbStatus("สถานะ: ปิดใช้งาน")
		end
		if not shouldReturn and not HUB.IsSellingRoutineActive and not HUB.IsBossRoutineActive and not HUB.Config.autoFarmBoss and not HUB.Config.autoWorldBoss then
			clearOrigin()
		end
	end

	-- ผูก WorldBoss Remote & Attribute Listeners (Dynamic Retry รองรับ Auto-Execute ก่อน Remotes replicate)
	local function bindWorldBossRemote()
		local wb = getWorldBossRemote()
		if not wb or wb == _wbRemoteBound then return end
		_wbRemoteBound = wb
		HUB:AddConnection(wb.OnClientEvent:Connect(function(ev, a1, a2)
			if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
			local st = HUB.WorldBossState
			if ev == "notice" then
				_cachedWbModel = nil
				local dur = tonumber(a2) or 45
				st.active = true
				st.phase = "notice"
				_lastWbCoatUse = 0
				if type(a1) == "string" and #a1 > 0 then
					st.bossName = a1
				else
					st.bossName = "World Boss"
				end
				st.noticedAt = os.clock()
				st.noticeExpiresAt = os.clock() + dur
				st.endsAt = workspace:GetServerTimeNow() + dur + WB_FIGHT_SECONDS
				st.bossDefeatedAt = 0
				st.sawGateInTown = false
				st.gateMissingSince = 0
				if HUB.Config.autoWorldBoss then
					task.spawn(HUB.TriggerAutoWorldBoss)
				end
			elseif ev == "warped" then
				_cachedWbModel = nil
				st.active = true
				st.phase = "fighting"
				st.lastWarpedAt = os.clock()
				HUB.Stats.worldBossesJoined = (HUB.Stats.worldBossesJoined or 0) + 1
				HUB.UserDisabledAuto = false
				HUB.BotPausingAuto = false
			elseif ev == "result" or ev == "mvp" then
				st.bossDefeatedAt = os.clock()
				st.phase = "result"
				if ev == "result" then
					HUB.Stats.worldBossKills = (HUB.Stats.worldBossKills or 0) + 1
					if HUB.Config.autoWorldBoss == true then
						-- WorldBossResultClient แสดงตัวนับถอยหลัง HuntWorldBossResultWait ~5s ก่อนเปิด HuntWorldBossResult
						task.delay(5.3, function()
							if HUB.Alive and HUB.Config.autoWorldBoss == true and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN then
								closeWorldBossResultUi()
							end
						end)
					end
				end
			elseif ev == "back" then
				_cachedWbModel = nil
				local endsAt = tonumber(workspace:GetAttribute("WorldBossEndsAt")) or 0
				if (st.bossDefeatedAt and st.bossDefeatedAt > 0) or endsAt <= workspace:GetServerTimeNow() then
					st.active = false
					st.phase = "returning"
					st.bossName = ""
				end
			end
		end))
	end

	bindWorldBossRemote()

	HUB:AddConnection(workspace:GetAttributeChangedSignal("WorldBossEndsAt"):Connect(function()
		if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
		local st = HUB.WorldBossState
		local endsAt = tonumber(workspace:GetAttribute("WorldBossEndsAt")) or 0
		if endsAt > workspace:GetServerTimeNow() then
			st.active = true
			st.endsAt = endsAt
			st.bossDefeatedAt = 0
			if HUB.Config.autoWorldBoss then
				task.spawn(HUB.TriggerAutoWorldBoss)
			end
		elseif st.active and not HUB.IsInWorldBoss() and (os.clock() - (st.noticedAt or 0) > 60.0) then
			st.active = false
			st.bossName = ""
		end
	end))

	HUB:AddConnection(LocalPlayer:GetAttributeChangedSignal("InWorldBoss"):Connect(function()
		if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
		if LocalPlayer:GetAttribute("InWorldBoss") == true then
			local st = HUB.WorldBossState
			st.active = true
			st.phase = "fighting"
			st.lastWarpedAt = os.clock()
			HUB.UserDisabledAuto = false
			HUB.BotPausingAuto = false
			if HUB.Config.autoWorldBoss and not _isWbRoutine then
				task.spawn(HUB.TriggerAutoWorldBoss)
			end
		end
	end))

	-- Event-Driven Target Lock Recovery: กู้คืนเป้า World Boss ทันทีเมื่อผู้เล่นกด/เปิด UI, กด X ยกเลิกเป้า, หรือเป้าหลุดไปจับลูกสมุน
	local function scheduleWbRelock(delaySec)
		if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
		if not HUB.Config.autoWorldBoss or not HUB.IsWorldBossRoutineActive then return end
		if not (HUB.IsInWorldBoss and HUB.IsInWorldBoss()) then return end
		if _wbRelockTask then
			pcall(task.cancel, _wbRelockTask)
			_wbRelockTask = nil
		end
		_wbRelockTask = task.delay(delaySec or 0.15, function()
			_wbRelockTask = nil
			if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
			if not HUB.Config.autoWorldBoss or not HUB.IsWorldBossRoutineActive then return end
			if not (HUB.IsInWorldBoss and HUB.IsInWorldBoss()) then return end
			local wbModel = findWorldBossModel()
			if wbModel then
				local ch = LocalPlayer.Character
				local rt = ch and ch:FindFirstChild("HumanoidRootPart")
				ensureWorldBossTargetLock(wbModel, rt, true)
			end
			if LocalPlayer:GetAttribute("ActionMode") ~= true and not isHomeWarpActive() and not HUB.IsGameAutoActive() and HUB.EnsureGameAutoActive then
				HUB.EnsureGameAutoActive(2, 0.2, true)
			end
		end)
	end

	local function bindWbCurrentTarget()
		local ct = LocalPlayer:FindFirstChild("CurrentTarget")
		if ct and ct:IsA("ObjectValue") and ct ~= _wbCurTargetBound then
			_wbCurTargetBound = ct
			HUB:AddConnection(ct.Changed:Connect(function(newVal)
				if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
				if not HUB.Config.autoWorldBoss or not HUB.IsWorldBossRoutineActive then return end
				if not (HUB.IsInWorldBoss and HUB.IsInWorldBoss()) then return end
				local wbModel = findWorldBossModel()
				if wbModel and newVal ~= wbModel then
					scheduleWbRelock(0.15)
				end
			end))
		end
	end

	bindWbCurrentTarget()
	HUB:AddConnection(LocalPlayer:GetAttributeChangedSignal("TargetLocked"):Connect(function()
		if LocalPlayer:GetAttribute("TargetLocked") ~= true then
			scheduleWbRelock(0.15)
		end
	end))
	HUB:AddConnection(LocalPlayer:GetAttributeChangedSignal("LumiPageOpen"):Connect(function()
		scheduleWbRelock(0.15)
	end))

	-- Background Watcher (Retry ผูก Remote + ตรวจจับ World Boss กรณีสคริปต์โหลดกลางคันหรือกลับออกจากดันเจี้ยน + Auto-Close Result UI)
	task.spawn(function()
		task.wait(2.5)
		while HUB.Alive and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN do
			bindWorldBossRemote()
			bindWbCurrentTarget()
			bindWorldBossResultGui(LocalPlayer:FindFirstChild("PlayerGui"))
			if HUB.Config.autoWorldBoss then
				closeWorldBossResultUi()
				if HUB.IsDungeonPlace and HUB.IsDungeonPlace() then
					setWbStatus("สถานะ: พักการทำงาน (อยู่ในดันเจี้ยน)")
				elseif not _isWbRoutine then
					local activeNow = HUB.IsWorldBossEventActive and HUB.IsWorldBossEventActive()
					if not activeNow and HUB.IsInTown() and findTownWorldBossPortal() ~= nil then
						HUB.WorldBossState.active = true
						activeNow = true
					end
					if activeNow then
						task.spawn(runAutoWorldBossRoutine)
					end
				end
			end
			task.wait(1.5)
		end
	end)
end

-- 9.3 Auto Dodge Controller (สปริ้นต์หลบวงแดงบอส/มินิบอส/ลีดเดอร์ & เข้าโซนเขียวบอสแมพ — Stamina Sprint + Auto-Play Cooperation)
do
	local remotes = ReplicatedStorage:WaitForChild("Remotes", 10)
	local bossFx = remotes and remotes:FindFirstChild("BossFx")
	local activeBossSkills = {}
	local currentEscapePos = nil
	local currentEscapeWaypoints = nil
	local currentEscapeWpIndex = 1
	local currentSafeZone = nil

	-- ดึงค่าระยะเผื่อพ้นขอบวงแดง (Buffer) ที่ผู้ใช้ตั้งค่าไว้ในแท็บ Settings แบบ Realtime
	local function getDodgeBuffer()
		local val = tonumber(HUB.Config.dodgeBuffer)
		if val and val >= 2.0 and val <= 15.0 then
			return val
		end
		return 4.0
	end

	local function isPointInsideZone(point, zone, customBuffer)
		if zone.Safe then return false end
		local userBuf = getDodgeBuffer()
		local buffer = customBuffer or (userBuf * 0.75)
		local p2d = Vector3.new(point.X, 0, point.Z)

		if zone.Kind == "room" then
			-- Room สกิลต้องมี CFrame และขอบเขตจริงเท่านั้น ไม่ตีตราว่าทั้งโลกอันตราย
			if zone.CFrame and zone.Width and zone.Length then
				local localPt = zone.CFrame:PointToObjectSpace(point)
				local hw = (zone.Width / 2) + buffer
				local hl = (zone.Length / 2) + buffer
				return math.abs(localPt.X) <= hw and math.abs(localPt.Z) <= hl
			end
			return false
		elseif zone.Kind == "donut" and zone.Center then
			local c2d = Vector3.new(zone.Center.X, 0, zone.Center.Z)
			local d = (p2d - c2d).Magnitude
			local innerSafe = math.max(0, (zone.Inner or 15) - buffer)
			local outerDanger = (zone.Radius or 60) + buffer
			return d >= innerSafe and d <= outerDanger
		elseif zone.Kind == "circle" and zone.Center then
			local c2d = Vector3.new(zone.Center.X, 0, zone.Center.Z)
			return (p2d - c2d).Magnitude <= ((zone.Radius or 12) + buffer)
		elseif zone.Kind == "cone" and zone.Center and zone.Dir then
			local c2d = Vector3.new(zone.Center.X, 0, zone.Center.Z)
			local offset = p2d - c2d
			local dist = offset.Magnitude
			if dist <= ((zone.Radius or 35) + buffer) then
				if dist <= 1.0 then return true end
				local dir2d = (zone.Dir.Magnitude > 0.01) and Vector3.new(zone.Dir.X, 0, zone.Dir.Z).Unit or Vector3.new(0, 0, 1)
				local dot = math.clamp(offset.Unit:Dot(dir2d), -1, 1)
				local angle = math.acos(dot)
				local maxAngle = (zone.Half or 0.6) + 0.12
				return angle <= maxAngle
			end
		elseif (zone.Kind == "box" or zone.CFrame) and zone.CFrame then
			local localPt = zone.CFrame:PointToObjectSpace(point)
			local hw = ((zone.Width or 12) / 2) + buffer
			local hl = ((zone.Length or 35) / 2) + buffer
			return math.abs(localPt.X) <= hw and math.abs(localPt.Z) <= hl
		end
		return false
	end

	local function isCharacterInDanger(charPos, dangerZones)
		for _, z in ipairs(dangerZones) do
			if isPointInsideZone(charPos, z) then
				return true, z
			end
		end
		return false, nil
	end

	-- คำนวณจุดหลบออกจากขอบโซนแดงด้วยระยะทางที่สั้นที่สุดทางเรขาคณิต โดยอิงระยะเผื่อตามที่ผู้ใช้ตั้งไว้ใน Settings
	local function getShortestExitVector(charPos, badZone, customMargin)
		local userBuf = getDodgeBuffer()
		local margin = customMargin or userBuf
		local p2d = Vector3.new(charPos.X, 0, charPos.Z)

		-- 1. รูปทรงวงกลม (Circle)
		if badZone.Kind == "circle" and badZone.Center then
			local c2d = Vector3.new(badZone.Center.X, 0, badZone.Center.Z)
			local diff = p2d - c2d
			local d = diff.Magnitude
			local r = badZone.Radius or 12
			local dir = d > 0.05 and (diff / d) or Vector3.new(0, 0, 1)
			return c2d + dir * (r + margin)

		-- 2. รูปทรงกล่อง / พุ่งชน (Box)
		elseif (badZone.Kind == "box" or badZone.CFrame) and badZone.CFrame then
			local cf = badZone.CFrame
			local localPt = cf:PointToObjectSpace(charPos)
			local hw = (badZone.Width or 12) / 2
			local hl = (badZone.Length or 35) / 2

			local signX = localPt.X >= 0 and 1 or -1
			local signZ = localPt.Z >= 0 and 1 or -1
			local exitX = signX * (hw + margin)
			local exitZ = signZ * (hl + margin)
			local distToExitX = math.abs(exitX - localPt.X)
			local distToExitZ = math.abs(exitZ - localPt.Z)

			if distToExitX < distToExitZ then
				-- ออกด้านข้าง (Lateral) สั้นกว่า
				return cf:PointToWorldSpace(Vector3.new(exitX, 0, localPt.Z))
			else
				-- ออกด้านหน้า/หลัง สั้นกว่า
				return cf:PointToWorldSpace(Vector3.new(localPt.X, 0, exitZ))
			end

		-- 3. รูปทรงกรวย (Cone)
		elseif badZone.Kind == "cone" and badZone.Center and badZone.Dir then
			local c2d = Vector3.new(badZone.Center.X, 0, badZone.Center.Z)
			local dir2d = (badZone.Dir.Magnitude > 0.01) and Vector3.new(badZone.Dir.X, 0, badZone.Dir.Z).Unit or Vector3.new(0, 0, 1)
			local diff = p2d - c2d
			local d = diff.Magnitude
			local halfAngle = badZone.Half or 0.6
			local r = badZone.Radius or 35

			-- ทางเลือก ก: ถอยหลังพ้นโคนกรวย
			local candRear = c2d - dir2d * margin
			local distRear = (p2d - candRear).Magnitude

			-- ทางเลือก ข: ก้าวออกด้านข้างตั้งฉากกับแนวแกนกรวย (Side Step)
			local sideUnit = Vector3.new(-dir2d.Z, 0, dir2d.X).Unit
			local sideDot = diff:Dot(sideUnit)
			local sideSign = sideDot >= 0 and 1 or -1
			local tanHalf = math.tan(halfAngle)
			local forwardDist = math.clamp(diff:Dot(dir2d), 0, r)
			local halfWidthAtDist = forwardDist * tanHalf
			local candSide = c2d + (dir2d * forwardDist) + (sideUnit * sideSign * (halfWidthAtDist + margin))
			local distSide = (p2d - candSide).Magnitude

			-- ทางเลือก ค: พุ่งตรงไปข้างหน้าพ้นปลายกรวย
			local candFront = c2d + (dir2d * (r + margin))
			local distFront = (p2d - candFront).Magnitude

			if distSide <= distRear and distSide <= distFront then
				return candSide
			elseif distRear <= distFront then
				return candRear
			else
				return candFront
			end

		-- 4. รูปทรงโดนัท (Donut)
		elseif badZone.Kind == "donut" and badZone.Center then
			local c2d = Vector3.new(badZone.Center.X, 0, badZone.Center.Z)
			local diff = p2d - c2d
			local d = diff.Magnitude
			local dir = d > 0.05 and (diff / d) or Vector3.new(0, 0, 1)
			local rInner = badZone.Inner or 15
			local rOuter = badZone.Radius or 60
			local distToInner = d - rInner
			local distToOuter = rOuter - d

			if distToInner < distToOuter and distToInner > 0 then
				return c2d + dir * math.max(0, rInner - margin)
			else
				return c2d + dir * (rOuter + margin)
			end
		end

		return nil
	end

	-- Shared RaycastParams สำหรับ Auto Dodge (ลดการสร้าง RaycastParams.new() ซ้ำหลายร้อยครั้งต่อวินาที)
	local _sharedDodgeRp = RaycastParams.new()
	_sharedDodgeRp.FilterType = Enum.RaycastFilterType.Exclude
	_sharedDodgeRp.RespectCanCollide = true
	local _sharedDodgeFilter = {}
	local _cachedLosWalls = nil
	local _lastLosWallScan = 0
	local _sharedLosRp = RaycastParams.new()
	_sharedLosRp.FilterType = Enum.RaycastFilterType.Include
	_sharedLosRp.RespectCanCollide = true

	local function buildDodgeRayParams(character, bossFxFolder)
		table.clear(_sharedDodgeFilter)
		if character then table.insert(_sharedDodgeFilter, character) end
		local fx = bossFxFolder or workspace:FindFirstChild("LumiBossFx")
		if fx then table.insert(_sharedDodgeFilter, fx) end
		_sharedDodgeRp.FilterDescendantsInstances = _sharedDodgeFilter
		return _sharedDodgeRp
	end

	-- ตรวจสอบว่าเส้นทางจาก fromPos ไปยัง toPos โล่งและไม่ติดกำแพงหรือสิ่งกีดขวาง
	local function isPathClear(fromPos, toPos, character, sharedRp)
		local delta = toPos - fromPos
		local dist = delta.Magnitude
		if dist < 0.3 then return true end
		local dir = delta.Unit
		local rp = sharedRp or buildDodgeRayParams(character)

		local startPos = fromPos + Vector3.new(0, 1.5, 0)
		local centerHit = workspace:Raycast(startPos, dir * dist, rp)
		if centerHit and centerHit.Instance and centerHit.Instance.CanCollide then
			return false, centerHit
		end

		-- Whisker rays: ตรวจสอบความกว้างของตัวละคร (+/- 1.1 studs ด้านข้าง)
		local perp = Vector3.new(-dir.Z, 0, dir.X)
		if perp.Magnitude > 0.01 then
			perp = perp.Unit * 1.1
			local leftHit = workspace:Raycast(startPos + perp, dir * dist, rp)
			if leftHit and leftHit.Instance and leftHit.Instance.CanCollide then
				return false, leftHit
			end
			local rightHit = workspace:Raycast(startPos - perp, dir * dist, rp)
			if rightHit and rightHit.Instance and rightHit.Instance.CanCollide then
				return false, rightHit
			end
		end

		return true, nil
	end

	-- วัดระยะทางที่เดินได้จริงตามแนว flatDir ก่อนจะชนกำแพงหรือสิ่งกีดขวาง
	local function getClearDistance(fromPos, dir, maxRange, character)
		local flatDir = Vector3.new(dir.X, 0, dir.Z)
		if flatDir.Magnitude < 0.01 then return maxRange, nil end
		flatDir = flatDir.Unit

		local rp = RaycastParams.new()
		rp.FilterType = Enum.RaycastFilterType.Exclude
		rp.RespectCanCollide = true
		local filter = {}
		if character then table.insert(filter, character) end
		local bossFxFolder = workspace:FindFirstChild("LumiBossFx")
		if bossFxFolder then table.insert(filter, bossFxFolder) end
		rp.FilterDescendantsInstances = filter

		local startPos = fromPos + Vector3.new(0, 1.5, 0)
		local hit = workspace:Raycast(startPos, flatDir * maxRange, rp)
		if hit and hit.Instance and hit.Instance.CanCollide then
			local d = (hit.Position - startPos).Magnitude
			return math.max(0, d - 1.2), hit
		end
		return maxRange, nil
	end

	-- ตรวจสอบว่าพิกัดเป้าหมายมีพื้นผิวรองรับที่เดินได้ (ไม่ตกเหวหรือหลุดออกนอกแมพ)
	local function isGroundWalkable(pos, character, sharedRp)
		local rp = sharedRp or buildDodgeRayParams(character)

		local hit = workspace:Raycast(pos + Vector3.new(0, 3.5, 0), Vector3.new(0, -12.0, 0), rp)
		if hit and hit.Instance and hit.Instance.CanCollide then
			return true, hit.Position
		end
		return false, nil
	end

	-- ตรวจสอบว่าการเคลื่อนที่ระหว่าง p1 ไปยัง p2 ไม่ตัดผ่านโซนแดง
	local function isSegmentSafeFromDanger(p1, p2, dangerZones, customBuffer)
		local d = (p2 - p1).Magnitude
		if d <= 0.5 then
			for _, z in ipairs(dangerZones) do
				if isPointInsideZone(p2, z, customBuffer) then return false end
			end
			return true
		end
		local steps = math.max(2, math.ceil(d / 2.0))
		for i = 0, steps do
			local pt = p1:Lerp(p2, i / steps)
			for _, z in ipairs(dangerZones) do
				if isPointInsideZone(pt, z, customBuffer) then
					return false
				end
			end
		end
		return true
	end

	-- ค้นหา Model บอสหรือมอนสเตอร์ที่กำลังสู้อยู่ (อ่านจาก CurrentTarget ของเกมก่อนเสมอ · ใช้ monstersCache ร่วมกันลด GetTagged)
	local function getActiveCombatTarget(charPos, monstersCache)
		local curTarget = LocalPlayer:FindFirstChild("CurrentTarget")
		local target = curTarget and curTarget.Value
		if target and target.Parent and target:IsA("Model") and target.PrimaryPart then
			local hp = tonumber(target:GetAttribute("HP")) or 0
			if hp > 0 and not target:GetAttribute("AnimDead") then
				return target
			end
		end
		local nearest = nil
		local nearestDist = 80
		local list = monstersCache or CollectionService:GetTagged("Monster")
		for _, m in ipairs(list) do
			if m:IsA("Model") and m.Parent and m.PrimaryPart then
				local hp = tonumber(m:GetAttribute("HP")) or 0
				if hp > 0 and not m:GetAttribute("AnimDead") then
					local d = (m.PrimaryPart.Position - charPos).Magnitude
					if d < nearestDist then
						nearestDist = d
						nearest = m
					end
				end
			end
		end
		return nearest
	end

	-- คำนวณระยะโจมตีจริงของตัวละครตามสูตรของเกม (ReplicatedStorage.Shared.ClassRange & CombatClient)
	local function getPlayerCombatReach(targetMonster)
		local atkRange = tonumber(LocalPlayer:GetAttribute("AttackRange"))
		if not atkRange or atkRange <= 0 then
			local myJob = LocalPlayer:GetAttribute("Job") or "Archer"
			if myJob == "Archer" or myJob == "GunSlinger" then
				atkRange = 34
			elseif myJob == "Mage" or myJob == "Alchemist" or myJob == "Necromancer" or myJob == "SwordGod" then
				atkRange = 30
			elseif myJob == "Cleric" then
				atkRange = 24
			else
				atkRange = 7
			end
		end
		local reachCap = tonumber(LocalPlayer:GetAttribute("BotRangedReach"))
		if reachCap and reachCap > 0 then
			atkRange = math.min(atkRange, reachCap)
		end
		local monRad = 2.5
		if targetMonster and targetMonster:IsA("Model") then
			monRad = tonumber(targetMonster:GetAttribute("Radius")) or 2.5
		end
		local stopInside = (atkRange >= 10) and 2.5 or 1.5
		-- เผื่อระยะ 0.5 stud เพื่อให้อยู่ในโซน hold ของ Auto Play อย่างมั่นคง ไม่หลุดระยะ
		local maxReach = math.max(4.5, atkRange + monRad - stopInside - 0.5)
		return maxReach, atkRange, monRad
	end
	HUB.GetPlayerReach = getPlayerCombatReach

	-- ตรวจสอบว่ามีกำแพง DungeonLosWall บังแนวสายตาระหว่างผู้เล่นกับเป้าหมายหรือไม่ (เฉพาะในดันเจี้ยน · แคช TTL 3s)
	local function hasDungeonLos(fromPos, targetPos, character, targetMonster)
		if not workspace:GetAttribute("DungeonId") then
			return true
		end
		local nowClk = os.clock()
		if not _cachedLosWalls or (nowClk - _lastLosWallScan) > 3.0 then
			_lastLosWallScan = nowClk
			_cachedLosWalls = CollectionService:GetTagged("DungeonLosWall")
			if _cachedLosWalls and #_cachedLosWalls > 0 then
				_sharedLosRp.FilterDescendantsInstances = _cachedLosWalls
			end
		end
		if not _cachedLosWalls or #_cachedLosWalls == 0 then
			return true
		end
		local origin = fromPos + Vector3.new(0, 1.5, 0)
		local dest = targetPos + Vector3.new(0, 1.5, 0)
		local dir = dest - origin
		local hit = workspace:Raycast(origin, dir, _sharedLosRp)
		return hit == nil
	end

	-- ค้นหาจุดหลบที่ "ปลอดภัย + โจมตีถึง + วิ่งใกล้ที่สุด" (Tier 1: Attack-Reachable, Tier 2: Escape Fallback)
	local function findEscapePosition(charPos, dangerZones, safeZones, character, targetMonster)
		-- กรณี 1: มี Safe Zone (Green Show) บังคับต้องเข้าโซนเขียวเป็นอันดับแรก (Priority 1 สูงสุดตอนหลบ)
		if #safeZones > 0 then
			local bestSafe = nil
			local bestDist = math.huge
			for _, sz in ipairs(safeZones) do
				if sz.Center then
					local d = (charPos - sz.Center).Magnitude
					if d < bestDist and d <= 130 then
						bestDist = d
						bestSafe = sz
					end
				end
			end
			if bestSafe then
				local targetPos = (targetMonster and targetMonster.PrimaryPart) and targetMonster.PrimaryPart.Position or nil
				local maxReach = targetPos and getPlayerCombatReach(targetMonster) or 0
				local safeRad = math.max(7.0, bestSafe.Radius or 9.0)
				local innerSafeRad = safeRad * 0.70
				local bestSpot = bestSafe.Center

				-- หากมีมอนสเตอร์เป้าหมาย ให้ค้นหาจุดในโซนเขียวที่อยู่ในระยะโจมตีถึง และใกล้ผู้เล่นที่สุด
				if targetPos and maxReach > 0 then
					local bestScore = math.huge
					local testAngles = { 0, 45, 90, 135, 180, 225, 270, 315 }
					for _, deg in ipairs(testAngles) do
						local rad = math.rad(deg)
						for frac = 0.3, 0.9, 0.3 do
							local rOff = innerSafeRad * frac
							local spot = bestSafe.Center + Vector3.new(math.cos(rad) * rOff, 0, math.sin(rad) * rOff)
							local groundOk, gPos = isGroundWalkable(spot, character)
							if groundOk then
								spot = Vector3.new(spot.X, gPos.Y, spot.Z)
								local inAnyDanger = false
								for _, dz in ipairs(dangerZones) do
									if isPointInsideZone(spot, dz, 1.0) then
										inAnyDanger = true
										break
									end
								end
								if not inAnyDanger then
									local dToTarget = (Vector3.new(spot.X, 0, spot.Z) - Vector3.new(targetPos.X, 0, targetPos.Z)).Magnitude
									local dToChar = (Vector3.new(spot.X, 0, spot.Z) - Vector3.new(charPos.X, 0, charPos.Z)).Magnitude
									local isReachable = (dToTarget <= maxReach) and hasDungeonLos(spot, targetPos, character, targetMonster)
									local score = (isReachable and 0 or 1000) + dToChar
									if score < bestScore then
										bestScore = score
										bestSpot = spot
									end
								end
							end
						end
					end
				end

				local clear = isPathClear(charPos, bestSpot, character)
				if clear then
					return bestSpot, nil, bestSafe, true
				else
					local p = PathfindingService:CreatePath({
						AgentRadius = 2.4,
						AgentHeight = 5.0,
						AgentCanJump = false,
					})
					local ok = pcall(function() p:ComputeAsync(charPos, bestSpot) end)
					local pts = (ok and p.Status == Enum.PathStatus.Success) and p:GetWaypoints() or nil
					pcall(p.Destroy, p)
					if pts and #pts > 1 then
						local wps = {}
						for i = 2, #pts do
							table.insert(wps, { Position = pts[i].Position, Action = pts[i].Action })
						end
						return bestSpot, wps, bestSafe, true
					end
					return bestSpot, nil, bestSafe, true
				end
			end
		end

		local inDanger, badZone = isCharacterInDanger(charPos, dangerZones)
		if not inDanger and (#dangerZones == 0) then
			return nil, nil, nil, false
		end

		local userMargin = getDodgeBuffer()
		local targetPos = (targetMonster and targetMonster.PrimaryPart) and targetMonster.PrimaryPart.Position or nil
		local maxReach = targetPos and getPlayerCombatReach(targetMonster) or 0

		-- รวบรวมจุดผู้สมัคร (Candidates) ทั้งหมด
		local candidates = {}
		local function addCandidate(pt)
			if not pt then return end
			local key = string.format("%.1f_%.1f", pt.X, pt.Z)
			if not candidates[key] then
				candidates[key] = pt
			end
		end

		-- 1. ทางออกที่สั้นที่สุดทางเรขาคณิต (Shortest Exit Vectors)
		if badZone then
			local p1 = getShortestExitVector(charPos, badZone, userMargin)
			addCandidate(p1)
			local p2 = getShortestExitVector(charPos, badZone, userMargin + 2.5)
			addCandidate(p2)
			local p3 = getShortestExitVector(charPos, badZone, userMargin + 5.0)
			addCandidate(p3)
		end

		-- 2. รัศมีรอบตัวผู้เล่น (Radial Fan) 24 ทิศทาง
		for deg = 0, 345, 15 do
			local rad = math.rad(deg)
			local uDir = Vector3.new(math.cos(rad), 0, math.sin(rad))
			for _, dist in ipairs({ 3.5, 6.0, 9.5, 14.0, 19.0, 25.0, 32.0 }) do
				addCandidate(charPos + uDir * dist)
			end
		end

		-- 3. รัศมีรอบตัวมอนสเตอร์เป้าหมายในระยะโจมตี (Target Attack-Ring)
		-- ช่วยให้ตัวละครสามารถ Sidestep หลบกรวย/เส้นตรง/วงกลม แล้วยืนในระยะยิงได้ทันที
		if targetPos and maxReach > 0 then
			local currDist = (Vector3.new(charPos.X, 0, charPos.Z) - Vector3.new(targetPos.X, 0, targetPos.Z)).Magnitude
			local distLevels = {
				math.max(4.0, maxReach - 1.0),
				math.max(4.0, maxReach * 0.75),
				math.clamp(currDist, 4.5, maxReach - 0.5)
			}
			for deg = 0, 345, 15 do
				local rad = math.rad(deg)
				local uDir = Vector3.new(math.cos(rad), 0, math.sin(rad))
				for _, rDist in ipairs(distLevels) do
					addCandidate(targetPos + uDir * rDist)
				end
			end
		end

		-- คัดกรองทางคณิตศาสตร์ + เรียงตามระยะเดินก่อน แล้วค่อยยิง Raycast พร้อม Early-Break (ลด Raycast >90%)
		local sharedRp = buildDodgeRayParams(character, workspace:FindFirstChild("LumiBossFx"))
		local tier1List = {}
		local tier2List = {}
		for _, candPt in pairs(candidates) do
			local inDangerAny = false
			for _, dz in ipairs(dangerZones) do
				if isPointInsideZone(candPt, dz, 1.2) then
					inDangerAny = true
					break
				end
			end
			if not inDangerAny then
				local walkDist = Vector3.new(candPt.X - charPos.X, 0, candPt.Z - charPos.Z).Magnitude
				local inReachMath = false
				if targetPos and maxReach > 0 then
					local dToTarget = Vector3.new(candPt.X - targetPos.X, 0, candPt.Z - targetPos.Z).Magnitude
					if dToTarget <= maxReach then
						inReachMath = true
					end
				end
				if inReachMath then
					table.insert(tier1List, { pt = candPt, dist = walkDist })
				else
					table.insert(tier2List, { pt = candPt, dist = walkDist })
				end
			end
		end

		local function sortByDist(a, b)
			return a.dist < b.dist
		end
		if #tier1List > 1 then table.sort(tier1List, sortByDist) end
		if #tier2List > 1 then table.sort(tier2List, sortByDist) end

		local function validateCandidate(candPt, requireLos)
			local groundOk, groundPos = isGroundWalkable(candPt, character, sharedRp)
			if not groundOk then return nil end
			local validPt = Vector3.new(candPt.X, groundPos.Y, candPt.Z)
			if not isPathClear(charPos, validPt, character, sharedRp) then return nil end
			if not inDanger and not isSegmentSafeFromDanger(charPos, validPt, dangerZones, 0.8) then
				return nil
			end
			if requireLos and targetPos and not hasDungeonLos(validPt, targetPos, character, targetMonster) then
				return nil
			end
			return validPt
		end

		for _, entry in ipairs(tier1List) do
			local okPt = validateCandidate(entry.pt, true)
			if okPt then
				return okPt, nil, badZone, true
			end
		end

		for _, entry in ipairs(tier2List) do
			local okPt = validateCandidate(entry.pt, false)
			if okPt then
				return okPt, nil, badZone, false
			end
		end

		-- Fallback สุดท้าย: ใช้ PathfindingService นำทางหากเส้นตรงทุกมุมมีสิ่งกีดขวาง
		local shortestPos = badZone and getShortestExitVector(charPos, badZone, userMargin)
		if shortestPos then
			local p = PathfindingService:CreatePath({
				AgentRadius = 2.4,
				AgentHeight = 5.0,
				AgentCanJump = false,
			})
			local ok = pcall(function() p:ComputeAsync(charPos, shortestPos) end)
			local pts = (ok and p.Status == Enum.PathStatus.Success) and p:GetWaypoints() or nil
			pcall(p.Destroy, p)
			if pts and #pts > 1 then
				local wps = {}
				for i = 2, #pts do
					table.insert(wps, { Position = pts[i].Position, Action = pts[i].Action })
				end
				return shortestPos, wps, badZone, false
			end
		end

		return shortestPos or charPos, nil, badZone, false
	end
	HUB._findEscapePosition = findEscapePosition

	local dodgeWakeRequested = false
	local function hookLumiBossFxWake(folder)
		if not folder or folder:GetAttribute("HT_DodgeWakeHooked") then return end
		folder:SetAttribute("HT_DodgeWakeHooked", true)
		HUB:AddConnection(folder.ChildAdded:Connect(function()
			dodgeWakeRequested = true
		end))
	end
	hookLumiBossFxWake(workspace:FindFirstChild("LumiBossFx"))
	HUB:AddConnection(workspace.ChildAdded:Connect(function(ch)
		if ch and ch.Name == "LumiBossFx" then
			dodgeWakeRequested = true
			hookLumiBossFxWake(ch)
		end
	end))

	if bossFx then
		HUB:AddConnection(bossFx.OnClientEvent:Connect(function(action, monsterId, skillId, zones, duration)
			if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
			local isHomeWarping = (HUB.IsHomeWarpActive and HUB.IsHomeWarpActive()) == true
			if not HUB.Config.autoDodge or HUB.IsSellingRoutineActive or isHomeWarping then return end

			local key = tostring(monsterId) .. "_" .. tostring(skillId)
			if action == "warn" and type(zones) == "table" then
				local char = LocalPlayer.Character
				local root = char and char:FindFirstChild("HumanoidRootPart")
				if not root then return end
				local charPos = root.Position

				local isRelevant = false
				for _, z in ipairs(zones) do
					local p = z.Center or (z.CFrame and z.CFrame.Position)
					if p and (p - charPos).Magnitude <= 120 then
						isRelevant = true
						break
					end
				end
				if not isRelevant then return end

				local dur = (type(duration) == "number" and duration > 0) and duration or 3.0
				local hasSafe = false
				local safeCenter = nil
				local safeRadius = 10
				for _, z in ipairs(zones) do
					if z.Safe and z.Center then
						hasSafe = true
						safeCenter = z.Center
						safeRadius = z.Radius or 10
						break
					end
				end

				activeBossSkills[key] = {
					zones = zones,
					expiry = os.clock() + dur,
					hasSafe = hasSafe,
					safeCenter = safeCenter,
					safeRadius = safeRadius,
					monsterId = monsterId,
					skillId = skillId
				}
				dodgeWakeRequested = true
			elseif action == "hit" or action == "cancel" then
				activeBossSkills[key] = nil
				for k, info in pairs(activeBossSkills) do
					if info.monsterId == monsterId or info.skillId == skillId then
						activeBossSkills[k] = nil
					end
				end
			end
		end))
	end

	task.spawn(function()
		local isDodging = false
		local didDodgeCount = false
		local BIND_NAME = "HuntingTogetherHub_DodgeOverride"
		local isBound = false
		local lastMonsterScan = 0
		local cachedMonsters = {}
		local lastDodgeSamplePos = nil
		local lastDodgeSampleTime = os.clock()
		local dodgeStuckAccumTime = 0
		local lastDangerZones = {}
		local lastSafeZones = {}

		local function ensureOverrideBound()
			if not isBound then
				isBound = true
				pcall(RunService.BindToRenderStep, RunService, BIND_NAME, Enum.RenderPriority.Character.Value + 10, function()
					local isHomeWarping = (HUB.IsHomeWarpActive and HUB.IsHomeWarpActive()) == true
					if HUB.IsSellingRoutineActive or isHomeWarping or HUB.LightingCandle then
						return
					end
					if HUB.Dodging or (HUB.CollectingSkull and (HUB.Config.dungeonCollectSkulls ~= false) and HUB.ActiveSkullPos) then
						local ch = LocalPlayer.Character
						local r = ch and ch:FindFirstChild("HumanoidRootPart")
						local h = ch and ch:FindFirstChildOfClass("Humanoid")
						if r and h and h.Health > 0 then
							-- กรณีที่ 0: วิ่งเก็บหัวกะโหลกบอส (Priority 0 สูงสุดเหนือกว่าทั้ง Safe Zone และ Red Zone)
							if HUB.CollectingSkull and (HUB.Config.dungeonCollectSkulls ~= false) and HUB.ActiveSkullPos then
								local toSkull = Vector3.new(HUB.ActiveSkullPos.X - r.Position.X, 0, HUB.ActiveSkullPos.Z - r.Position.Z)
								if toSkull.Magnitude > 1.8 then
									local moveDir = toSkull.Unit
									local whisker = getWhiskerAvoidance(r.Position, moveDir)
									if whisker.Magnitude > 0.1 then
										h:Move((moveDir + whisker * 0.8).Unit, false)
									else
										h:Move(moveDir, false)
									end
								else
									h:Move(Vector3.zero, false)
								end

							-- กรณีที่ 1: มี Safe Zone (Green Show) บังคับอยู่ในพื้นที่สีเขียวเท่านั้น (Strict Containment Guard)
							elseif currentSafeZone and currentSafeZone.Center then
								local toCenter = Vector3.new(currentSafeZone.Center.X - r.Position.X, 0, currentSafeZone.Center.Z - r.Position.Z)
								local cDist = toCenter.Magnitude
								local maxInnerRad = (currentSafeZone.Radius or 9.0) * 0.70
								if cDist > maxInnerRad then
									-- กำลังอยู่หรือเคลื่อนที่ออกนอกโซนเขียว: สั่งดึงกลับเข้าหาศูนย์กลางโซนเขียวทันที
									local moveDir = (toCenter.Magnitude > 0.05) and toCenter.Unit or Vector3.zero
									local whisker = getWhiskerAvoidance(r.Position, moveDir)
									if whisker.Magnitude > 0.1 then
										h:Move((moveDir + whisker * 0.8).Unit, false)
									else
										h:Move(moveDir, false)
									end
								else
									-- อยู่ในพื้นที่สีเขียวอย่างปลอดภัยแล้ว:
									-- หากตัวละครพยายามจะก้าวออกนอกโซนเขียว ให้เบรกทันที
									if h.MoveDirection.Magnitude > 0.05 then
										local nextPos = r.Position + h.MoveDirection * 2.0
										local nextDist = Vector3.new(nextPos.X - currentSafeZone.Center.X, 0, nextPos.Z - currentSafeZone.Center.Z).Magnitude
										if nextDist > maxInnerRad then
											h:Move(Vector3.zero, false)
										end
									end
								end

							-- กรณีที่ 2: กำลังเคลื่อนที่ไปยังจุดหลบ (Moving to Escape Position)
							elseif currentEscapePos then
								if currentEscapeWaypoints and #currentEscapeWaypoints > 0 then
									local curWp = currentEscapeWaypoints[currentEscapeWpIndex]
									while curWp do
										local distToWp = Vector3.new(curWp.Position.X - r.Position.X, 0, curWp.Position.Z - r.Position.Z).Magnitude
										if distToWp < 2.5 and currentEscapeWpIndex < #currentEscapeWaypoints then
											currentEscapeWpIndex = currentEscapeWpIndex + 1
											curWp = currentEscapeWaypoints[currentEscapeWpIndex]
										else
											break
										end
									end
									if currentEscapeWaypoints[currentEscapeWpIndex] then
										currentEscapePos = currentEscapeWaypoints[currentEscapeWpIndex].Position
									end
								end

								local toDest = Vector3.new(currentEscapePos.X - r.Position.X, 0, currentEscapePos.Z - r.Position.Z)
								if toDest.Magnitude > 1.0 then
									local moveDir = toDest.Unit
									local whisker = getWhiskerAvoidance(r.Position, moveDir)
									if whisker.Magnitude > 0.1 then
										local steer = (moveDir + whisker * 0.8).Unit
										h:Move(steer, false)
									else
										h:Move(moveDir, false)
									end
								else
									h:Move(Vector3.zero, false)
								end

							-- กรณีที่ 3: ยืนในจุดปลอดภัยและโจมตีถึงแล้ว (Predictive Boundary Guard ไม่แย่งการควบคุมกับ Auto Play)
							else
								if h.MoveDirection.Magnitude > 0.05 then
									local nextPos = r.Position + h.MoveDirection * 2.2
									for _, dz in ipairs(lastDangerZones) do
										if isPointInsideZone(nextPos, dz, 0.8) then
											h:Move(Vector3.zero, false)
											break
										end
									end
								end
							end
						end
					end
				end)
			end
		end

		local dodgeLoopWasActive = true
		local function cleanupDodge(forceStopSprint)
			isDodging = false
			HUB.Dodging = false
			didDodgeCount = false
			currentSafeZone = nil
			currentEscapePos = nil
			currentEscapeWaypoints = nil
			currentEscapeWpIndex = 1
			dodgeStuckAccumTime = 0
			lastDodgeSamplePos = nil
			lastDangerZones = {}
			lastSafeZones = {}
			if isBound and not (HUB.CollectingSkull and (HUB.Config.dungeonCollectSkulls ~= false) and HUB.ActiveSkullPos) then
				isBound = false
				pcall(RunService.UnbindFromRenderStep, RunService, BIND_NAME)
			end
			pcall(function()
				LocalPlayer:SetAttribute("BotReviveWalk", nil)
			end)
			if forceStopSprint then
				if not HUB.Navigating and not HUB.CollectingSkull then
					setSprinting(false)
				end
			else
				local isAuto = isGameAutoActive()
				local autoPlayTargeting = (HUB.Config.targetSprint ~= false) and isAuto and isPlayerInActiveCombat()
				setSprinting(isAuto and autoPlayTargeting)
			end
			if HUB.UI.DodgeStatusLabel and HUB.Config.autoDodge then
				local buf = getDodgeBuffer()
				HUB.UI.DodgeStatusLabel.Text = string.format("สถานะ: เปิดใช้งาน · หลบแล้ว %d ครั้ง (ระยะเผื่อ %.1f studs)", HUB.Stats.dodgesPerformed, buf)
			end

			-- v9.87: กู้คืน Follow หลังจบการหลบสกิลอันตราย (Event-Driven: เฉพาะเมื่อก่อน Dodge เคย Follow อยู่และผู้ใช้ไม่ได้สั่งหยุดเอง)
			if not isHomeWarpActive() and HUB.FollowTargetUserId and not HUB.UserManuallyStoppedFollow then
				if HUB.IsUserInMyParty and HUB.IsUserInMyParty(HUB.FollowTargetUserId) then
					local curFollow = tonumber(LocalPlayer:GetAttribute("LumiFollowUserId"))
					if not curFollow or curFollow == 0 then
						local followEv = LocalPlayer:FindFirstChild("LumiPartyFollow")
						if followEv and followEv:IsA("BindableEvent") then
							followEv:Fire(HUB.FollowTargetUserId)
							print(string.format("[Hunting Together Hub] หลบสกิลเสร็จสิ้น — กู้คืน Party Follow ไปยัง UserId %s สำเร็จ 👥", tostring(HUB.FollowTargetUserId)))
						end
					end
				else
					HUB.FollowTargetUserId = nil
				end
			end
		end
		HUB.CleanupDodge = cleanupDodge

		local lastEscapeCalcAt = 0
		local lastZoneSig = ""
		local lastLoopHot = false
		local function buildZoneSig(dZones, sZones)
			if #dZones == 0 and #sZones == 0 then return "0_0" end
			local parts = { tostring(#dZones) .. "_" .. tostring(#sZones) }
			for i = 1, math.min(#dZones, 6) do
				local z = dZones[i]
				local p = z.Center or (z.CFrame and z.CFrame.Position)
				if p then
					table.insert(parts, string.format("%s:%d,%d", tostring(z.Kind), math.floor(p.X * 0.5), math.floor(p.Z * 0.5)))
				end
			end
			return table.concat(parts, ";")
		end

		while HUB.Alive and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN do
			local waitSec = (lastLoopHot or isDodging or dodgeWakeRequested) and 0.04 or 0.16
			task.wait(waitSec)
			dodgeWakeRequested = false
			if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then break end

			local isHomeWarping = (HUB.IsHomeWarpActive and HUB.IsHomeWarpActive()) == true
			if not HUB.Config.autoDodge or HUB.IsSellingRoutineActive or HUB.IsCollectingBossDrops or isHomeWarping or HUB.LightingCandle then
				if dodgeLoopWasActive or isDodging or isBound then
					cleanupDodge((not HUB.Config.autoDodge) or isHomeWarping)
					dodgeLoopWasActive = false
				elseif isHomeWarping and LocalPlayer:GetAttribute("LumiSprintLock") == true then
					setSprinting(false)
				end
				continue
			end
			dodgeLoopWasActive = true

			pcall(function()
				local char = LocalPlayer.Character
				local root = char and char:FindFirstChild("HumanoidRootPart")
				local hum = char and char:FindFirstChildOfClass("Humanoid")
				if not (root and hum and hum.Health > 0) then
					cleanupDodge(true)
					return
				end

				if isPlayerManualInput() then
					cleanupDodge(true)
					return
				end

				-- กรณี 0: วิ่งเก็บหัวกะโหลกบอส (Priority 0 สูงสุดเหนือกว่าทั้ง Safe Zone และ Red Zone)
				if (HUB.Config.dungeonCollectSkulls ~= false) and HUB.CollectingSkull and HUB.ActiveSkullPos then
					ensureOverrideBound()
					setSprinting(true)
					task.wait(0.03)
					return
				end

				-- สปริ้นต์อัตโนมัติ: สปริ้นต์ 100% เสมอขณะหลบ หรือเมื่อ Auto Play ต้องการสปริ้นต์เข้าหาเป้าหมาย
				local isAuto = isGameAutoActive()
				local autoPlayTargeting = (HUB.Config.targetSprint ~= false) and isAuto and isPlayerInActiveCombat()
				local shouldSprint = false
				if isDodging then
					shouldSprint = true
				elseif isAuto then
					if HUB.Navigating or autoPlayTargeting then
						shouldSprint = true
					end
				end
				setSprinting(shouldSprint)

				local now = os.clock()
				HUB.DodgeTick = now
				local serverNow = workspace:GetServerTimeNow()
				local allDangerZones = {}
				local allSafeZones = {}

				-- แหล่งที่ 1: BossFx Remote Event Data (Server-Authoritative Skill Zones)
				for k, info in pairs(activeBossSkills) do
					if now > info.expiry then
						activeBossSkills[k] = nil
					else
						for _, z in ipairs(info.zones) do
							if z.Safe and z.Center then
								if (z.Center - root.Position).Magnitude <= 130 then
									table.insert(allSafeZones, {
										Center = z.Center,
										Radius = z.Radius or 9
									})
								end
							else
								if z.Room and z.CFrame then
									table.insert(allDangerZones, {
										Kind = "box",
										CFrame = z.CFrame,
										Width = z.Width or 60,
										Length = z.Length or 60,
										Expiry = info.expiry
									})
								elseif z.Kind == "cone" or (z.Dir and (z.Half or z.Angle)) then
									local halfAngle = z.Half or (z.Angle and math.rad(z.Angle / 2)) or 0.6
									table.insert(allDangerZones, {
										Kind = "cone",
										Center = z.Center,
										Dir = z.Dir.Unit,
										Radius = z.Radius or 35,
										Half = halfAngle,
										Expiry = info.expiry
									})
								elseif (z.Inner and z.Inner > 0) or z.Shape == "donut" then
									table.insert(allDangerZones, {
										Kind = "donut",
										Center = z.Center,
										Radius = z.Radius or 60,
										Inner = z.Inner or 15,
										Expiry = info.expiry
									})
								elseif z.Kind == "circle" or (z.Center and z.Radius and not z.CFrame) then
									table.insert(allDangerZones, {
										Kind = "circle",
										Center = z.Center,
										Radius = z.Radius,
										Expiry = info.expiry
									})
								elseif z.CFrame or z.Length or z.Width or z.Shape == "charge" or z.Shape == "line" then
									table.insert(allDangerZones, {
										Kind = "box",
										CFrame = z.CFrame,
										Width = z.Width or 12,
										Length = z.Length or 35,
										Expiry = info.expiry
									})
								end
							end
						end
					end
				end

				-- แหล่งที่ 2: workspace.LumiBossFx (Parts ที่เกมสร้างขึ้นในฉากจริง)
				local bossFxFolder = workspace:FindFirstChild("LumiBossFx")
				if bossFxFolder then
					for _, part in ipairs(bossFxFolder:GetChildren()) do
						if part:IsA("BasePart") then
							local dist = (part.Position - root.Position).Magnitude
							if dist <= 130 and part.Transparency < 0.85 then
								local c = part.Color
								local maxSize = math.max(part.Size.X, part.Size.Z)
								if maxSize <= 120 then
									-- Green Show (Safe Zone)
									-- ตรวจจับสีเขียวเด่นชัด (c.G > 0.55 และ c.G > c.R * 1.3) หรือ (c.G > 0.65 และ c.R < 0.45)
									if ((c.G > 0.55 and c.G > c.R * 1.3) or (c.G > 0.65 and c.R < 0.45)) and not part:IsA("WedgePart") then
										local alreadyKnown = false
										for _, sz in ipairs(allSafeZones) do
											if (sz.Center - part.Position).Magnitude < 4.0 then
												alreadyKnown = true
												break
											end
										end
										if not alreadyKnown then
											local pRad = math.max(8.0, math.max(part.Size.X, part.Size.Y, part.Size.Z) / 2)
											table.insert(allSafeZones, {
												Center = part.Position,
												Radius = pRad,
												Part = part
											})
										end
									-- Red Show (Danger Zone)
									elseif (c.R > 0.6 and c.G < 0.5) or (part.Material == Enum.Material.Neon and c.R > 0.7) then
										if not part:IsA("WedgePart") then
											local isCyl = part:IsA("Part") and part.Shape == Enum.PartType.Cylinder
											local alreadyKnown = false
											for _, dz in ipairs(allDangerZones) do
												local pos = dz.Center or (dz.CFrame and dz.CFrame.Position)
												if pos and (pos - part.Position).Magnitude < 4.0 then
													alreadyKnown = true
													break
												end
											end
											if not alreadyKnown then
												if isCyl then
													table.insert(allDangerZones, {
														Kind = "circle",
														Center = part.Position,
														Radius = math.max(part.Size.Y, part.Size.Z) / 2,
														Expiry = now + 1.2
													})
												else
													table.insert(allDangerZones, {
														Kind = "box",
														CFrame = part.CFrame,
														Width = math.min(part.Size.X, part.Size.Z),
														Length = math.max(part.Size.X, part.Size.Z),
														Expiry = now + 1.2
													})
												end
											end
										end
									end
								end
							end
						end
					end
				end

				-- แหล่งที่ 3: Monster Attributes (Spin Attack วงแดงหมุนตัวรอบตัวมอนสเตอร์ — Throttled 0.4s)
				local monsterRefreshed = false
				if now - lastMonsterScan > 0.4 then
					lastMonsterScan = now
					cachedMonsters = CollectionService:GetTagged("Monster")
					monsterRefreshed = true
				end
				if monsterRefreshed or isDodging or (#allDangerZones > 0) or (#allSafeZones > 0) then
					for _, m in ipairs(cachedMonsters) do
						if m:IsA("Model") and m.Parent then
							local pp = m.PrimaryPart
							if pp and (pp.Position - root.Position).Magnitude <= 45 then
								local spinUntil = tonumber(m:GetAttribute("SpinUntil")) or 0
								if m:GetAttribute("SpinShowZone") == true and serverNow < spinUntil then
									local reach = tonumber(m:GetAttribute("SpinReach")) or 12
									local alreadyKnown = false
									for _, dz in ipairs(allDangerZones) do
										if dz.Center and (dz.Center - pp.Position).Magnitude < 3.0 then
											alreadyKnown = true
											break
										end
									end
									if not alreadyKnown then
										table.insert(allDangerZones, {
											Kind = "circle",
											Center = pp.Position,
											Radius = reach,
											Expiry = now + math.max(0.5, spinUntil - serverNow)
										})
									end
								end
							end
						end
					end
				end

				lastDangerZones = allDangerZones
				lastSafeZones = allSafeZones
				lastLoopHot = isDodging or (#allDangerZones > 0) or (#allSafeZones > 0) or (next(activeBossSkills) ~= nil)

				HUB.LastDangerCount = #allDangerZones
				HUB.LastSafeCount = #allSafeZones
				HUB.IsDodgingInternal = isDodging

				-- Fast Idle Exit: หากไม่มีโซนอันตราย/โซนเขียวและไม่ได้หลบอยู่ ไม่ต้องสแกน target หรือคำนวณหลบ
				if not lastLoopHot then
					lastZoneSig = "0_0"
					lastEscapeCalcAt = 0
					return
				end

				-- =========================================================================
				-- การควบคุมและหลบหลีก (Attack-Range-Aware Dodge State Machine)
				-- =========================================================================

				local zoneSig = buildZoneSig(allDangerZones, allSafeZones)
				local inDanger, badZone = isCharacterInDanger(root.Position, allDangerZones)
				local target = getActiveCombatTarget(root.Position, cachedMonsters)

				-- Real-time Stuck Detection: ตรวจจับหากตัวละครติดกำแพง/สิ่งกีดขวางขณะหลบ
				if isDodging and currentEscapePos then
					local nowDodgeTime = os.clock()
					local dtStuck = nowDodgeTime - (lastDodgeSampleTime or nowDodgeTime)
					if dtStuck >= 0.15 then
						local movedDist = lastDodgeSamplePos and Vector3.new(root.Position.X - lastDodgeSamplePos.X, 0, root.Position.Z - lastDodgeSamplePos.Z).Magnitude or 10
						local distToGoal = Vector3.new(currentEscapePos.X - root.Position.X, 0, currentEscapePos.Z - root.Position.Z).Magnitude
						if distToGoal > 2.0 and movedDist < 0.6 then
							dodgeStuckAccumTime = dodgeStuckAccumTime + dtStuck
							if dodgeStuckAccumTime >= 0.20 then
								if inDanger and badZone then
									local newEscPos, newEscWps = findEscapePosition(root.Position, allDangerZones, allSafeZones, char, target)
									if newEscPos then
										currentEscapePos = newEscPos
										currentEscapeWaypoints = newEscWps
										currentEscapeWpIndex = 1
									end
								end
								dodgeStuckAccumTime = 0
							end
						else
							dodgeStuckAccumTime = 0
						end
						lastDodgeSamplePos = root.Position
						lastDodgeSampleTime = nowDodgeTime
					end
				else
					lastDodgeSamplePos = root.Position
					lastDodgeSampleTime = os.clock()
					dodgeStuckAccumTime = 0
				end

				-- กรณี 1: มี Safe Zone (Green Show) บังคับต้องเข้าไปอยู่ในพื้นที่สีเขียวเท่านั้น (Mandatory Containment Guard)
				if (HUB.Config.dodgeGreenZones ~= false) and #allSafeZones > 0 then
					local bestSafe = nil
					local bestDist = math.huge
					for _, sz in ipairs(allSafeZones) do
						if sz.Center then
							local d = (root.Position - sz.Center).Magnitude
							if d < bestDist and d <= 130 then
								bestDist = d
								bestSafe = sz
							end
						end
					end

					if bestSafe then
						local distToSafe = (Vector3.new(root.Position.X, 0, root.Position.Z) - Vector3.new(bestSafe.Center.X, 0, bestSafe.Center.Z)).Magnitude
						local safeRad = math.max(7.0, bestSafe.Radius or 9.0)
						local innerSafeRad = safeRad * 0.70

						isDodging = true
						HUB.Dodging = true
						currentSafeZone = bestSafe

						if distToSafe > innerSafeRad then
							-- ยังอยู่นอกโซนเขียว: ค้นหาตำแหน่งที่ดีที่สุดในโซนเขียว (ที่โจมตีถึง) แล้ววิ่งเข้าทันที
							local targetSafePos, safeWps = findEscapePosition(root.Position, allDangerZones, allSafeZones, char, target)
							local targetMovePos = (safeWps and safeWps[1] and safeWps[1].Position) or targetSafePos or bestSafe.Center

							currentEscapePos = targetSafePos or bestSafe.Center
							currentEscapeWaypoints = safeWps
							currentEscapeWpIndex = 1

							if not didDodgeCount then
								HUB.Stats.dodgesPerformed = HUB.Stats.dodgesPerformed + 1
								didDodgeCount = true
							end

							setSprinting(true)
							hum:MoveTo(targetMovePos)
							local diff = Vector3.new(targetMovePos.X - root.Position.X, 0, targetMovePos.Z - root.Position.Z)
							if diff.Magnitude > 1.0 then
								hum:Move(diff.Unit, false)
							end
							LocalPlayer:SetAttribute("BotReviveWalk", targetMovePos)
							ensureOverrideBound()

							if HUB.UI.DodgeStatusLabel then
								HUB.UI.DodgeStatusLabel.Text = string.format("สถานะ: ต้องเข้าโซนเขียวเท่านั้น! กำลังสปริ้นต์เข้า green show (ระยะ %.1fm)", distToSafe)
							end
						else
							-- เข้ามาในโซนเขียวอย่างปลอดภัยแล้ว:
							currentEscapePos = nil
							currentEscapeWaypoints = nil
							currentEscapeWpIndex = 1

							local targetPos = (target and target.PrimaryPart) and target.PrimaryPart.Position or nil
							local maxReach = target and getPlayerCombatReach(target) or 0
							local inAttackReach = targetPos and ((Vector3.new(targetPos.X - root.Position.X, 0, targetPos.Z - root.Position.Z)).Magnitude <= maxReach)

							if inAttackReach then
								-- โจมตีถึงจากในโซนเขียว: ปลด BotReviveWalk ทันทีเพื่อให้ Auto Play โจมตีต่อเนื่อง
								LocalPlayer:SetAttribute("BotReviveWalk", nil)
								ensureOverrideBound()
								if HUB.UI.DodgeStatusLabel then
									HUB.UI.DodgeStatusLabel.Text = "สถานะ: อยู่ในพื้นที่สีเขียวอย่างปลอดภัย & โจมตีต่อเนื่อง (Auto Play)"
								end
							else
								-- อยู่นอกระยะโจมตี: ล็อคตำแหน่งให้อยู่ในโซนเขียว
								hum:Move(Vector3.zero, false)
								LocalPlayer:SetAttribute("BotReviveWalk", bestSafe.Center)
								ensureOverrideBound()
								if HUB.UI.DodgeStatusLabel then
									HUB.UI.DodgeStatusLabel.Text = "สถานะ: อยู่ในพื้นที่สีเขียวอย่างปลอดภัย (ล็อคตำแหน่งห้ามออกจนกว่าสกิลจะจบ...)"
								end
							end
						end
					else
						currentSafeZone = nil
						if isDodging and not inDanger then
							cleanupDodge()
						end
					end

				-- กรณี 2: ตัวเราอยู่ในโซนแดง (Red Show) -> วิ่งเข้าจุดที่ "ปลอดภัย + โจมตีถึง + วิ่งสั้นสุด" ทันที!
				elseif (HUB.Config.dodgeRedZones ~= false) and inDanger and badZone then
					currentSafeZone = nil
					local canReuseEscape = false
					if currentEscapePos and zoneSig == lastZoneSig and (now - lastEscapeCalcAt < 0.25) then
						if not isCharacterInDanger(currentEscapePos, allDangerZones) then
							canReuseEscape = true
						end
					end

					local escapePos, escapeWps, isAttackReachable
					if canReuseEscape then
						escapePos = currentEscapePos
						escapeWps = currentEscapeWaypoints
						isAttackReachable = true
					else
						local ePos, eWps, _, eReach = findEscapePosition(root.Position, allDangerZones, allSafeZones, char, target)
						escapePos = ePos
						escapeWps = eWps
						isAttackReachable = eReach
						lastEscapeCalcAt = now
						lastZoneSig = zoneSig
					end

					if escapePos then
						isDodging = true
						HUB.Dodging = true
						currentEscapePos = escapePos
						currentEscapeWaypoints = escapeWps
						if not canReuseEscape then
							currentEscapeWpIndex = 1
						end
						if not didDodgeCount then
							HUB.Stats.dodgesPerformed = HUB.Stats.dodgesPerformed + 1
							didDodgeCount = true
						end

						setSprinting(true)
						local targetMovePos = (escapeWps and escapeWps[1] and escapeWps[1].Position) or escapePos
						hum:MoveTo(targetMovePos)
						local diff = Vector3.new(targetMovePos.X - root.Position.X, 0, targetMovePos.Z - root.Position.Z)
						if diff.Magnitude > 1.0 then
							hum:Move(diff.Unit, false)
						end
						LocalPlayer:SetAttribute("BotReviveWalk", targetMovePos)
						ensureOverrideBound()

						local exitDist = (escapePos - root.Position).Magnitude
						if HUB.UI.DodgeStatusLabel then
							if isAttackReachable then
								HUB.UI.DodgeStatusLabel.Text = string.format("สถานะ: สปริ้นต์หลบเข้าจุดโจมตีถึงทันที (วิ่ง %.1fm | โจมตีต่อทันที)!", exitDist)
							else
								HUB.UI.DodgeStatusLabel.Text = string.format("สถานะ: สปริ้นต์หลบพ้นโซนแดงระยะสั้นสุด (วิ่ง %.1fm)!", exitDist)
							end
						end
					end

				-- กรณี 3: ตัวเราอยู่นอกโซนแดงแล้ว แต่สกิลบอสยังคงมีอยู่ในฉาก (Anti-Suicide & Attack-Range Cooperation)
				elseif isDodging and (#allDangerZones > 0) then
					currentSafeZone = nil
					local targetPos = (target and target.PrimaryPart) and target.PrimaryPart.Position or nil
					local maxReach = target and getPlayerCombatReach(target) or 0
					local distToTarget = targetPos and (Vector3.new(targetPos.X - root.Position.X, 0, targetPos.Z - root.Position.Z)).Magnitude or math.huge
					local inAttackReach = (distToTarget <= maxReach) and hasDungeonLos(root.Position, targetPos, char, target)

					if inAttackReach then
						-- ถึงจุดปลอดภัยและอยู่ในระยะโจมตีถึงแล้ว:
						-- ปลด BotReviveWalk ทันทีเพื่อให้ Auto Play โจมตีและกดสกิลได้อย่างราบรื่น ไม่แย่งการควบคุม!
						currentEscapePos = nil
						currentEscapeWaypoints = nil
						currentEscapeWpIndex = 1
						LocalPlayer:SetAttribute("BotReviveWalk", nil)
						ensureOverrideBound()
						setSprinting(false)

						if HUB.UI.DodgeStatusLabel then
							HUB.UI.DodgeStatusLabel.Text = "สถานะ: ยืนในจุดปลอดภัยและโจมตีถึงแล้ว (Auto Play กำลังโจมตีต่อเนื่อง)"
						end
					else
						-- อยู่นอกโซนแดง แต่ยังอยู่นอกระยะโจมตี: ค้นหาว่ามีจุดปลอดภัยที่โจมตีถึงและเดินไปได้หรือไม่
						local safeAttackPos, attackWps, _, canReach = findEscapePosition(root.Position, allDangerZones, allSafeZones, char, target)
						if safeAttackPos and canReach then
							currentEscapePos = safeAttackPos
							currentEscapeWaypoints = attackWps
							currentEscapeWpIndex = 1
							setSprinting(isAuto)
							hum:MoveTo(safeAttackPos)
							local diff = Vector3.new(safeAttackPos.X - root.Position.X, 0, safeAttackPos.Z - root.Position.Z)
							if diff.Magnitude > 1.2 then
								hum:Move(diff.Unit, false)
								LocalPlayer:SetAttribute("BotReviveWalk", safeAttackPos)
								ensureOverrideBound()
								if HUB.UI.DodgeStatusLabel then
									HUB.UI.DodgeStatusLabel.Text = "สถานะ: กำลังขยับเข้าจุดปลอดภัยที่โจมตีถึง..."
								end
							else
								currentEscapePos = nil
								LocalPlayer:SetAttribute("BotReviveWalk", nil)
								ensureOverrideBound()
							end
						else
							-- วงแดงคลุมมิดระยะโจมตีทั้งหมด: ปักหลักรอนอกโซนแดงอย่างปลอดภัย
							hum:Move(Vector3.zero, false)
							if currentEscapePos then
								LocalPlayer:SetAttribute("BotReviveWalk", currentEscapePos)
							end
							ensureOverrideBound()
							if HUB.UI.DodgeStatusLabel then
								HUB.UI.DodgeStatusLabel.Text = "สถานะ: ปักหลักรอนอกโซนแดงอย่างปลอดภัย (รอสกิลระเบิดเสร็จ...)"
							end
						end
					end

				else
					-- โซนแดงทั้งหมดระเบิดเสร็จสิ้นหรือไม่มีอันตรายแล้ว -> ปลดล็อคและคืนการควบคุมให้ Auto Play ตีบอสตามปกติ (ล้าง BotReviveWalk เสมอ 100%)
					cleanupDodge()
				end
			end)
		end

		cleanupDodge()
	end)
end

-- ===== 9.5 Combat Auto-Play Health & Respawn Lifecycle Worker =====
do
	-- คืนการทำงานตามธรรมชาติให้ CombatClient (ไม่ตั้ง RespawnKeepBot)
	pcall(function()
		LocalPlayer:SetAttribute("RespawnKeepBot", nil)
	end)

	local function isRespawnGuiOpen(guiObj)
		if not guiObj then return false end
		if guiObj:IsA("ScreenGui") then
			return guiObj.Enabled == true
		end
		if guiObj:IsA("GuiObject") then
			return guiObj.Visible == true
		end
		return false
	end

	local function clickRespawnTownFallback()
		pcall(function()
			local pgui = LocalPlayer:FindFirstChild("PlayerGui")
			if not pgui then return end
			local ui = pgui:FindFirstChild("LumiRespawn")
			if not ui then ui = pgui:FindFirstChild("HuntRespawn") end
			if not ui then return end
			local targetBtn = nil
			for _, desc in ipairs(ui:GetDescendants()) do
				if desc:IsA("TextButton") and desc.Visible and string.find(string.lower(desc.Text or ""), "respawn in town", 1, true) then
					targetBtn = desc
					break
				elseif desc:IsA("TextLabel") and string.find(string.lower(desc.Text or ""), "respawn in town", 1, true) then
					local cur = desc.Parent
					while cur and cur ~= ui do
						if cur:IsA("GuiButton") and cur.Visible then
							targetBtn = cur
							break
						end
						cur = cur.Parent
					end
					if targetBtn then break end
				end
			end
			if targetBtn then
				local fs = EXEC.firesignal or rawget(EXEC.env, "firesignal")
				if type(fs) == "function" then
					pcall(fs, targetBtn.MouseButton1Click)
					pcall(fs, targetBtn.Activated)
				end
			end
		end)
	end

	local function isWorldBossPriorityActive()
		if HUB.IsWorldBossRoutineActive == true then
			return true
		end
		if HUB.Config.autoWorldBoss == true and HUB.IsWorldBossEventActive and HUB.IsWorldBossEventActive() then
			if not (HUB.IsDungeonPlace and HUB.IsDungeonPlace()) then
				return true
			end
		end
		return false
	end

	local function fireRespawnTownNow()
		if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
		if HUB.IsInTown and HUB.IsInTown() then return end
		local remotes = ReplicatedStorage:FindFirstChild("Remotes")
		local respawnChoice = remotes and remotes:FindFirstChild("RespawnChoice")
		if respawnChoice then
			pcall(function()
				respawnChoice:FireServer("town")
			end)
		end
		clickRespawnTownFallback()
	end

	local function triggerAutoRespawn()
		task.spawn(function()
			-- รอ Grace Period สั้นๆ (สูงสุด 0.35s หรือตัดจบทันทีเมื่อเห็น HuntRespawnWaiting / หน้าต่าง Respawn)
			local tWait0 = os.clock()
			while HUB.CharacterDying and (os.clock() - tWait0 < 0.35) do
				if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
				if LocalPlayer:GetAttribute("HuntRespawnWaiting") == true then
					break
				end
				local pgui = LocalPlayer:FindFirstChild("PlayerGui")
				if pgui and (isRespawnGuiOpen(pgui:FindFirstChild("HuntRespawn")) or isRespawnGuiOpen(pgui:FindFirstChild("LumiRespawn"))) then
					break
				end
				task.wait(0.05)
			end
			local tries = 0
			while HUB.CharacterDying and tries < 15 do
				if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then break end
				if HUB.IsInTown and HUB.IsInTown() then
					local ch = LocalPlayer.Character
					local hm = ch and ch:FindFirstChildOfClass("Humanoid")
					if hm and hm.Health > 0 then break end
				end
				tries = tries + 1
				fireRespawnTownNow()
				task.wait(0.25)
			end
		end)
	end

	local function onCharacterDied()
		if HUB.CharacterDying then return end
		HUB.CharacterDying = true
		-- ปล่อยล็อค Auto Play และหยุดการเดินเก่าทันที เพื่อไม่ให้ EnsureGameAutoActive ค้างบนร่างที่ตาย
		HUB._autoPlayOpLock = false
		if HUB.CancelNavigation then
			pcall(HUB.CancelNavigation)
		end
		local wbRunning = isWorldBossPriorityActive()
		if wbRunning and HUB.WorldBossState then
			HUB.WorldBossState.lastDiedAt = os.clock()
		end
		if HUB.CancelAutoBossRoutine then
			if HUB.IsBossRoutineActive or not wbRunning then
				pcall(HUB.CancelAutoBossRoutine)
			end
		end
		if HUB.CancelAutoSellRoutine then pcall(HUB.CancelAutoSellRoutine) end
		HUB.IsSalvagingRoutineActive = false
		HUB.Navigating = false
		HUB.Dodging = false
		HUB.BrazierSprintHold = false
		setSprinting(false)
		triggerAutoRespawn()
	end

	-- Event-Driven Death Detection: รับสัญญาณ DeathPrompt / HuntRespawnWaiting จากเซิร์ฟเวอร์แล้วยิงกลับเมืองทันที 0ms
	task.spawn(function()
		local remotes = ReplicatedStorage:FindFirstChild("Remotes") or ReplicatedStorage:WaitForChild("Remotes", 15)
		local dp = remotes and remotes:FindFirstChild("DeathPrompt")
		if dp and dp:IsA("RemoteEvent") then
			HUB:AddConnection(dp.OnClientEvent:Connect(function()
				if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
				if not HUB.CharacterDying then
					onCharacterDied()
				end
				fireRespawnTownNow()
			end))
		end
	end)

	HUB:AddConnection(LocalPlayer:GetAttributeChangedSignal("HuntRespawnWaiting"):Connect(function()
		if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
		if LocalPlayer:GetAttribute("HuntRespawnWaiting") == true then
			if not HUB.CharacterDying then
				onCharacterDied()
			end
			fireRespawnTownNow()
		end
	end))

	-- v9.73: ไม่บล็อกการกระโดดอีกแล้ว (เลิก hook __newindex · เลิกล้าง hum.Jump ทุกเฟรม · เลิกปิด state Jumping)
	-- hub ไม่มีคำสั่งกระโดดเลย (Pathfinding ตั้ง AgentCanJump = false) และคำสั่งกระโดดเดียวของเกมอยู่ใน
	-- CombatClient.navStep (ระบบนำทางไปหา NPC เดินติดเกิน 1.2 วิ) ⇒ ไม่มีอะไรต้องบล็อก

	local function hookHumanoid(char)
		if not char then return end
		local hum = char:FindFirstChildOfClass("Humanoid")
		if not hum then
			local t0 = os.clock()
			repeat
				task.wait(0.1)
				hum = char:FindFirstChildOfClass("Humanoid")
			until hum ~= nil or (os.clock() - t0) > 10
		end
		if hum then
			HUB:AddConnection(hum.Died:Connect(onCharacterDied))
			HUB:AddConnection(hum.HealthChanged:Connect(function(hp)
				if hp <= 0 and not HUB.CharacterDying then
					onCharacterDied()
				end
			end))
			-- Anti-Ragdoll (ป้องกันสะดุดล้ม) — ไม่รวม Jumping
			local disabledStates = {
				Enum.HumanoidStateType.Ragdoll,
				Enum.HumanoidStateType.FallingDown,
				Enum.HumanoidStateType.PlatformStanding,
				Enum.HumanoidStateType.Physics,
			}
			for _, st in ipairs(disabledStates) do
				pcall(function() hum:SetStateEnabled(st, false) end)
			end
			-- คืนค่า Jumping ที่ hub เวอร์ชันก่อน v9.73 เคยปิดไว้บนตัวละครเดิม (กรณีโหลดทับในเซิร์ฟเดิม)
			pcall(function() hum:SetStateEnabled(Enum.HumanoidStateType.Jumping, true) end)

			-- Auto-Recovery ในเสี้ยววินาที: ดักจับ StateChanged กู้คืนสถานะเป็น Running ทันทีหากเอนจินพยายามเปลี่ยน State
			HUB:AddConnection(hum.StateChanged:Connect(function(old, new)
				if new == Enum.HumanoidStateType.Ragdoll 
					or new == Enum.HumanoidStateType.FallingDown 
					or new == Enum.HumanoidStateType.PlatformStanding 
					or new == Enum.HumanoidStateType.Physics then
					pcall(function()
						hum:ChangeState(Enum.HumanoidStateType.Running)
					end)
				end
			end))
		end
	end

	if LocalPlayer.Character then
		hookHumanoid(LocalPlayer.Character)
	end

	-- Dedicated Self-Healing Watchdog: ป้องกัน Orphaned BotReviveWalk & Auto Play Desync & Anti-Ragdoll
	local DISABLED_HUM_STATES = {
		Enum.HumanoidStateType.Ragdoll,
		Enum.HumanoidStateType.FallingDown,
		Enum.HumanoidStateType.PlatformStanding,
		Enum.HumanoidStateType.Physics,
	}
	task.spawn(function()
		while HUB.Alive and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN do
			task.wait(1.5)
			if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then break end

			pcall(function()
				-- 1. ตรวจสอบและล้าง BotReviveWalk ตกค้าง หากไม่ได้อยู่ในจังหวะหลบจริงหรือเก็บกะโหลกจริง
				if not HUB.Dodging and not HUB.CollectingSkull then
					if LocalPlayer:GetAttribute("BotReviveWalk") ~= nil then
						LocalPlayer:SetAttribute("BotReviveWalk", nil)
					end
				end

				-- 2. Anti-Ragdoll Self-Healing (ป้องกันกรณีตัวเกมพยายามเปิด State กลับมา — เรียก SetStateEnabled เฉพาะเมื่อ State หลุด)
				local char = LocalPlayer.Character
				local hum = char and char:FindFirstChildOfClass("Humanoid")
				if hum and hum.Health > 0 then
					local curSt = hum:GetState()
					if curSt == Enum.HumanoidStateType.Ragdoll
						or curSt == Enum.HumanoidStateType.FallingDown
						or curSt == Enum.HumanoidStateType.PlatformStanding
						or curSt == Enum.HumanoidStateType.Physics then
						for _, st in ipairs(DISABLED_HUM_STATES) do
							pcall(hum.SetStateEnabled, hum, st, false)
						end
						hum:ChangeState(Enum.HumanoidStateType.Running)
					end
				end

				-- 3. มอนสเตอร์อยู่รอบตัวหรืออยู่ในสนาม World Boss แต่ Auto Play ดับเอง (Continuous Auto Play Health Monitor)
				local inWorldBoss = HUB.IsInWorldBoss and HUB.IsInWorldBoss()
				local worldBossNavigating = HUB.IsWorldBossRoutineActive and not inWorldBoss
				if hum and hum.Health > 0 and not (HUB.IsPlayerDeadOrRespawning and HUB.IsPlayerDeadOrRespawning()) and not HUB.UserDisabledAuto and not HUB.BotPausingAuto and not HUB.IsBossRoutineActive and not HUB.IsSellingRoutineActive and not worldBossNavigating and not HUB.IsReturningToOrigin and not HUB.Navigating and not isHomeWarpActive() then
					if not HUB.IsGameAutoActive() then
						local isDungeon = HUB.IsDungeonPlace and HUB.IsDungeonPlace()
						local hasMonster = HUB.IsMonsterWithinRadius and HUB.IsMonsterWithinRadius(40)
						if isDungeon or inWorldBoss or hasMonster then
							HUB.EnsureGameAutoActive(2, 0.25, inWorldBoss)
						end
					end
				end
			end)
		end
	end)

	-- User Shutoff Guard: หาก Hub เคยเปิด Auto Play ให้ แล้วผู้ใช้กดปิดด้วยตนเอง จะไม่เปิดอัตโนมัติซ้ำอีก
	-- แต่ถ้าปิดเพราะตัวละครตาย เลือดหมด กำลังร่าย HomeWarp หรืออยู่ในลูป World Boss จะไม่นับว่าผู้ใช้สั่งปิดเองเด็ดขาด 100%
	HUB:AddConnection(LocalPlayer:GetAttributeChangedSignal("AutoOn"):Connect(function()
		if LocalPlayer:GetAttribute("AutoOn") ~= true then
			if HUB.CharacterDying or isHomeWarpActive() or HUB._autoPlayOpLock then return end
			if HUB.IsWorldBossRoutineActive then return end
			local ch = LocalPlayer.Character
			local h = ch and ch:FindFirstChildOfClass("Humanoid")
			if not h or h.Health <= 0 then return end

			if not HUB.BotPausingAuto and not HUB.IsBossRoutineActive and not HUB.IsSellingRoutineActive and not HUB.Navigating and not isHomeWarpActive() then
				HUB.UserDisabledAuto = true
				if HUB.ClearFarmMemory then
					HUB.ClearFarmMemory("UserDisabledAuto")
				end
				print("[Hunting Together Hub] ผู้ใช้กดปิด Auto Play ด้วยตนเอง — ล้างตำแหน่งฟาร์มเดิมและงดการเปิดอัตโนมัติซ้ำจนกว่าจะกดเปิดใหม่")
			end
		else
			-- เมื่อผู้ใช้กดเปิด Auto Play ด้วยตนเอง: ปลดล็อค UserDisabledAuto ทันที
			HUB.UserDisabledAuto = false
		end
	end))

	-- HomeWarp Triple-Layer Active Watcher (ดักจับการร่าย HomeWarp ทุกช่องทางเพื่อระงับการแย่งเปิด Auto Play 100%)
	HUB:AddConnection(LocalPlayer:GetAttributeChangedSignal("HomeWarpEndsAt"):Connect(function()
		local endsAt = tonumber(LocalPlayer:GetAttribute("HomeWarpEndsAt")) or 0
		if endsAt > workspace:GetServerTimeNow() then
			HUB.BotPausingAuto = true
			if not HUB.IsHomeWarping and not HUB.IsBossRoutineActive and not HUB.IsWorldBossRoutineActive and not HUB.IsSellingRoutineActive and not HUB.IsReturningToOrigin then
				if HUB.ClearFarmMemory then
					HUB.ClearFarmMemory("ManualHomeWarp")
				end
			end
			print("[Hunting Together Hub] ตรวจพบการเริ่มร่าย HomeWarp — ล็อคห้ามเปิด Auto Play และระงับงานนำทาง/บอส/ดันเจี้ยน 100%")
		else
			task.delay(0.5, function()
				local curEnds = tonumber(LocalPlayer:GetAttribute("HomeWarpEndsAt")) or 0
				if curEnds <= workspace:GetServerTimeNow() and not HUB.IsHomeWarping then
					HUB.BotPausingAuto = false
				end
			end)
		end
	end))

	-- ดักจับการกดปุ่ม H หรือปุ่มเดินเอง (WASD / Arrows) ของผู้เล่น (Zero-Latency Protection)
	local UserInputService = game:GetService("UserInputService")
	local MANUAL_MOVE_KEYS = {
		[Enum.KeyCode.W] = true,
		[Enum.KeyCode.A] = true,
		[Enum.KeyCode.S] = true,
		[Enum.KeyCode.D] = true,
		[Enum.KeyCode.Up] = true,
		[Enum.KeyCode.Down] = true,
		[Enum.KeyCode.Left] = true,
		[Enum.KeyCode.Right] = true,
	}
	HUB:AddConnection(UserInputService.InputBegan:Connect(function(input, gameProcessed)
		if gameProcessed or UserInputService:GetFocusedTextBox() then return end
		if input.KeyCode == Enum.KeyCode.H then
			HUB.LastHomeWarpTrigger = os.clock()
			HUB.BotPausingAuto = true
			if not HUB.IsHomeWarping and not HUB.IsBossRoutineActive and not HUB.IsWorldBossRoutineActive and not HUB.IsSellingRoutineActive then
				if HUB.ClearFarmMemory then
					HUB.ClearFarmMemory("ManualHomeWarp")
				end
			end
		elseif MANUAL_MOVE_KEYS[input.KeyCode] then
			if (HUB._manualMoveInputAt or 0) == 0 then
				HUB._manualMoveInputAt = os.clock()
			end
			if HUB.IsReturningToOrigin and not HUB.IsBossRoutineActive and not HUB.IsWorldBossRoutineActive and not HUB.IsSellingRoutineActive then
				if HUB.ClearFarmMemory then
					HUB.ClearFarmMemory("ManualMoveInput")
				end
			end
		end
	end))

	-- ดักจับการยิงผ่าน LumiMenuToggle BindableEvent
	local lmt = LocalPlayer:FindFirstChild("LumiMenuToggle")
	if lmt and lmt:IsA("BindableEvent") then
		HUB:AddConnection(lmt.Event:Connect(function(arg)
			if arg == "homeWarp" or arg == "homeWarpMerchant" then
				HUB.LastHomeWarpTrigger = os.clock()
				HUB.BotPausingAuto = true
				if not HUB.IsHomeWarping and not HUB.IsBossRoutineActive and not HUB.IsWorldBossRoutineActive and not HUB.IsSellingRoutineActive and not HUB.IsReturningToOrigin then
					if HUB.ClearFarmMemory then
						HUB.ClearFarmMemory("ManualHomeWarp")
					end
				end
			end
		end))
	end

	-- ดักจับการคลิกปุ่ม HomeWarpButton บน PlayerGui
	task.spawn(function()
		local pgui = LocalPlayer:WaitForChild("PlayerGui", 20)
		local hwScreen = pgui and pgui:WaitForChild("LumiHomeWarp", 15)
		local hwBtn = hwScreen and hwScreen:WaitForChild("HomeWarpButton", 10)
		if hwBtn and hwBtn:IsA("TextButton") then
			HUB:AddConnection(hwBtn.MouseButton1Click:Connect(function()
				HUB.LastHomeWarpTrigger = os.clock()
				HUB.BotPausingAuto = true
				if not HUB.IsHomeWarping and not HUB.IsBossRoutineActive and not HUB.IsWorldBossRoutineActive and not HUB.IsSellingRoutineActive then
					if HUB.ClearFarmMemory then
						HUB.ClearFarmMemory("ManualHomeWarp")
					end
				end
			end))
		end
	end)

	-- ตรวจสอบและข้ามหน้าจอ Press to Start / Intro Loading เมื่อเริ่มเกม
	task.spawn(function()
		if HUB.Config.autoStartGame ~= false then
			HUB.BypassStartScreen(45)
		end

		local pgui = LocalPlayer:WaitForChild("PlayerGui", 25)
		if pgui then
			pcall(function() pgui:WaitForChild("LumiAuto", 20) end)
		end
	end)

	-- เมื่อตัวละครเกิดใหม่ (Respawn): Lifecycle Self-Healing Engine กู้คืนสถานะทั้งหมด
	HUB:AddConnection(LocalPlayer.CharacterAdded:Connect(function(newChar)
		HUB.CharacterDying = false
		HUB._autoPlayOpLock = false
		HUB.UserDisabledAuto = false -- ปลดล็อค False UserDisabledAuto จากจังหวะตาย 100%
		if HUB.CancelNavigation then
			pcall(HUB.CancelNavigation)
		end
		HUB.Navigating = false
		HUB.Dodging = false
		HUB.IsCollectingBossDrops = false
		HUB.IsSalvagingRoutineActive = false
		HUB.BrazierSprintHold = false
		setSprinting(false)
		HUB.UserManuallyStoppedFollow = false -- ปลดล็อคสถานะ เพื่อให้ Guardian กู้คืน Follow หลังเกิดใหม่
		local wbRunning = isWorldBossPriorityActive()
		if HUB.CancelAutoBossRoutine then
			if HUB.IsBossRoutineActive or not wbRunning then
				pcall(HUB.CancelAutoBossRoutine)
			end
		end
		if HUB.CancelAutoSellRoutine then pcall(HUB.CancelAutoSellRoutine) end

		task.spawn(function()
			local root = newChar:FindFirstChild("HumanoidRootPart") or newChar:WaitForChild("HumanoidRootPart", 5)
			if root and not wbRunning then
				pcall(function() root.Anchored = false end)
			end
			hookHumanoid(newChar)
		end)
		if wbRunning and HUB.TriggerAutoWorldBoss and not HUB.IsWorldBossRoutineActive then
			task.spawn(HUB.TriggerAutoWorldBoss)
		end

		if not HUB.Alive then return end

		task.delay(2.5, function()
			if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then return end
			local ch = LocalPlayer.Character
			local root = ch and ch:FindFirstChild("HumanoidRootPart")
			if not root then return end

			-- กรณีเกิดในเมือง (Z > -200) แต่มีจุดฟาร์มมอนสเตอร์เดิมนอกเมือง (HUB.OriginCFrame หรือ HUB.FarmAnchor ที่ Z <= -300)
			-- จะเดินทางกลับเฉพาะเมื่อผู้ใช้ไม่ได้สั่งปิด Auto Play, ไม่ได้ติดรูทีน World Boss/บอส/ขายของ, และไม่มีบอสเป้าหมายกำลังเกิดรออยู่
			local worldBossActive = false
			if HUB.IsWorldBossRoutineActive then
				worldBossActive = true
			elseif HUB.Config.autoWorldBoss and HUB.IsWorldBossEventActive() then
				worldBossActive = true
			end
			local targetFarm = nil
			if not HUB.UserDisabledAuto then
				targetFarm = HUB.OriginCFrame or (HUB.FarmAnchor and HUB.FarmAnchor.Z <= -300 and CFrame.new(HUB.FarmAnchor))
			end
			if root.Position.Z > -200 and targetFarm and targetFarm.Position.Z <= -300 then
				if not worldBossActive and not HUB.IsBossRoutineActive and not HUB.IsSellingRoutineActive and not HUB.IsReturningToOrigin and not (HUB.Config.autoFarmBoss and HUB.HasAliveSelectedBoss and HUB.HasAliveSelectedBoss()) then
					task.spawn(function()
						if HUB.ReturnToOrigin then
							HUB.ReturnToOrigin(function()
								if not HUB.Alive or HUB.IsBossRoutineActive or HUB.IsSellingRoutineActive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then
									return true
								end
								return HUB.IsWorldBossBusy()
							end, nil, targetFarm)
						end
					end)
				end
				return
			end

			-- ถ้ามีมอนสเตอร์ใกล้ตัว (40 studs), อยู่ในดันเจี้ยน หรืออยู่ในสนาม World Boss ให้เปิด Auto Play ทันที (ยกเว้นกำลังร่าย HomeWarp)
			local isDungeon = HUB.IsDungeonPlace and HUB.IsDungeonPlace()
			local inWorldBoss = HUB.IsInWorldBoss()
			local hasMonster = HUB.IsMonsterWithinRadius and HUB.IsMonsterWithinRadius(40)
			if not isHomeWarpActive() then
				if isDungeon or inWorldBoss or hasMonster then
					local ok = HUB.EnsureGameAutoActive(5, 0.3, inWorldBoss)
					if ok then
						HUB.BotTurnedOnAuto = true
						print("[Hunting Together Hub] ตัวละครเกิดใหม่ — สั่งเปิดใช้งาน Auto Play ต่อเนื่องเรียบร้อย")
					end
				end
			end

			-- กู้คืนสถานะ Party Follow ไปยังเพื่อนในปาร์ตี้อัตโนมัติ (ข้ามระหว่างลุย World Boss เพื่อไม่ให้เดินตามเพื่อนคนอื่นในเมือง)
			if not worldBossActive and HUB.FollowTargetUserId and HUB.IsUserInMyParty(HUB.FollowTargetUserId) and not HUB.UserManuallyStoppedFollow then
				local followEv = LocalPlayer:FindFirstChild("LumiPartyFollow")
				if followEv and followEv:IsA("BindableEvent") then
					followEv:Fire(HUB.FollowTargetUserId)
					print(string.format("[Hunting Together Hub] ตัวละครเกิดใหม่ — กู้คืน Party Follow ไปยัง UserId %s สำเร็จ", tostring(HUB.FollowTargetUserId)))
				end
			end
		end)
	end))
end

-- ===== 9.9 Ground-Truth Speed Boost & SprintClient Sync Engine (v10.16) =====
-- คำนวณความเร็วฐานที่แท้จริงของเกมแบบ Real-time จาก GameConfig.BaseWalkSpeed * (1 + SpeedPct / 100)
-- รองรับการขี่ Mount (จับความเร็วเซิร์ฟเวอร์ช่วงเปลี่ยนสถานะ), TrickBatsSlow (*0.6), Freeze Guard ครบทุกสถานะของเกม
-- และซิงค์ฐานความเร็วเข้ากับ SprintClient อย่างปลอดภัย ไม่สู้เฟรมและไม่คูณ 1.4x ซ้ำซ้อน รวมถึงคืนค่าสะอาดทันทีเมื่อปิด OFF
do
	local SPRINT_MULT = 1.4
	local TRICK_BATS_MULT = 0.6
	local WALK_EPSILON = 0.05
	local SPRINT_SYNC_HOLD = 0.18
	local MOUNT_TRANSITION_HOLD = 0.45

	local GameConfigMod = nil
	local mountedNormalSpeed = nil
	local mountHoldUntil = 0
	local mountPrevAppliedWalk = nil
	local mountPrevAppliedSprint = nil
	local prevMountId = LocalPlayer:GetAttribute("MountId")

	local syncedTargetWalk = nil
	local syncPendingUntil = 0
	local lastWrittenWalk = nil
	local wasBoostOn = (HUB.Config.speedBoostOn == true)
	local needOffRestore = false
	local pendingAfterFreeze = false
	local wasFrozen = false
	local prevWantSprint = false
	local deferCheckScheduled = false
	local charConns = {}

	local function clearCharConns()
		for _, c in ipairs(charConns) do
			pcall(function() c:Disconnect() end)
		end
		table.clear(charConns)
	end

	local function getBaseWalkConstant()
		if not GameConfigMod then
			local shared = ReplicatedStorage:FindFirstChild("Shared")
			local gc = nil
			if shared then
				gc = shared:FindFirstChild("GameConfig")
			end
			if gc and gc:IsA("ModuleScript") then
				local ok, mod = pcall(require, gc)
				if ok and type(mod) == "table" then
					GameConfigMod = mod
				end
			end
		end
		if GameConfigMod then
			local bw = tonumber(GameConfigMod.BaseWalkSpeed)
			if bw and bw > 0 then
				return bw
			end
		end
		return 17.6
	end

	local function readBaseSpeed()
		local v = tonumber(LocalPlayer:GetAttribute("LumiBaseSpeed"))
		if v and v > 0 then
			return v
		end
		return nil
	end

	local function getBoostPct()
		return math.clamp(tonumber(HUB.Config.speedBoostPct) or 15, 0, 30)
	end

	local function boostFactor()
		if HUB.Config.speedBoostOn ~= true then
			return 1
		end
		return 1 + getBoostPct() / 100
	end

	local function stripTrickBatsSlow(rawSpeed, char)
		if not rawSpeed or rawSpeed <= 0 then
			return nil
		end
		local ch = char
		if not ch then
			ch = LocalPlayer.Character
		end
		if ch and ch:GetAttribute("TrickBatsSlow") == true then
			return rawSpeed / TRICK_BATS_MULT
		end
		return rawSpeed
	end

	local function computeUnmountedBase()
		local speedPct = tonumber(LocalPlayer:GetAttribute("SpeedPct")) or 0
		return getBaseWalkConstant() * (1 + speedPct / 100)
	end

	local function computeTrueNormalBase(char)
		local ch = char
		if not ch then
			ch = LocalPlayer.Character
		end
		local base = computeUnmountedBase()
		local mountId = LocalPlayer:GetAttribute("MountId")
		if mountId ~= nil and mountedNormalSpeed and mountedNormalSpeed > 0 then
			base = mountedNormalSpeed
		end
		if ch and ch:GetAttribute("TrickBatsSlow") == true then
			base = base * TRICK_BATS_MULT
		end
		return base
	end

	HUB.ComputeTrueNormalWalkSpeed = function()
		return computeTrueNormalBase(LocalPlayer.Character)
	end

	local function isScreenGuiEnabled(pgui, guiName)
		if not pgui then return false end
		local g = pgui:FindFirstChild(guiName)
		if g and g:IsA("ScreenGui") and g.Enabled == true then
			return true
		end
		return false
	end

	local function isPlayerMovementFrozen(char, hum, hrp)
		if not char or not hum or hum.Health <= 0 then return true end
		if hrp and hrp.Anchored then return true end
		if hum.WalkSpeed <= 0.01 then return true end
		if hum.Sit or hum.PlatformStand then return true end
		if LocalPlayer:GetAttribute("HuntGachaFXOpen") == true then return true end
		if LocalPlayer:GetAttribute("IntroCutscenePlaying") == true then return true end
		if LocalPlayer:GetAttribute("DungeonDowned") == true then return true end
		if LocalPlayer:GetAttribute("Sitting") == true then return true end
		local pgui = LocalPlayer:FindFirstChild("PlayerGui")
		if pgui then
			-- หมายเหตุ: ReturnWarpClient ไม่เคยล้าง Character.LumiWarpIn หลัง finish() จึงตรวจ ReturnWarpSkip GUI + WalkSpeed <= 0.01 แทน
			if pgui:FindFirstChild("ReturnWarpSkip") ~= nil then return true end
			if pgui:FindFirstChild("HuntCCLabel") ~= nil then return true end
			if pgui:FindFirstChild("IntroCutscene") ~= nil then return true end
			if pgui:FindFirstChild("IntroLoading") ~= nil and LocalPlayer:GetAttribute("IntroLoadingDone") ~= true then return true end
			if isScreenGuiEnabled(pgui, "IntroLoading") then return true end
			if isScreenGuiEnabled(pgui, "LumiCutscene") then return true end
			if isScreenGuiEnabled(pgui, "DownedShield") then return true end
		end
		return false
	end

	local function isWantingSprint()
		if UIS:GetFocusedTextBox() ~= nil then
			return false
		end
		if LocalPlayer:GetAttribute("LumiStaminaEmpty") == true then
			return false
		end
		if LocalPlayer:GetAttribute("LumiSprintLock") == true then
			return true
		end
		if LocalPlayer:GetAttribute("OptAutoRun") == true then
			return true
		end
		if UIS:IsKeyDown(Enum.KeyCode.LeftShift) then
			return true
		end
		return false
	end

	-- เขียน WalkSpeed ให้ SprintClient จับค่า u36 และ LumiBaseSpeed ใหม่ได้อย่างถูกต้อง (ปลดกับดัก u37 == targetWalk)
	local function writeWalkSpeedForSprintClient(hum, targetWalk, curLumiBase, forcePulse)
		if not hum or not targetWalk or targetWalk <= 0 then return end
		if math.abs(hum.WalkSpeed - targetWalk) <= 0.02 then
			if forcePulse or curLumiBase == nil or math.abs(curLumiBase - targetWalk) > 0.02 then
				hum.WalkSpeed = targetWalk + 0.025
			end
		end
		hum.WalkSpeed = targetWalk
	end

	local function tryCaptureMountSpeed(char, hum)
		local mountId = LocalPlayer:GetAttribute("MountId")
		if mountId == nil then
			mountedNormalSpeed = nil
			mountHoldUntil = 0
			return false
		end
		if mountedNormalSpeed and mountedNormalSpeed > 0 then
			return true
		end
		local lumiBase = readBaseSpeed()
		local curWS = 0
		if hum then
			curWS = hum.WalkSpeed
		end
		if curWS <= 0.01 then
			return false
		end
		local prevW = mountPrevAppliedWalk
		local prevS = mountPrevAppliedSprint
		local lumiChanged = false
		if lumiBase ~= nil then
			if prevW == nil or math.abs(lumiBase - prevW) > 0.15 then
				if not prevS or math.abs(lumiBase - prevS) > 0.15 then
					lumiChanged = true
				end
			end
		end
		local wsChanged = false
		if (prevW == nil or math.abs(curWS - prevW) > 0.15) and (prevS == nil or math.abs(curWS - prevS) > 0.15) then
			wsChanged = true
		end
		if lumiChanged then
			mountedNormalSpeed = stripTrickBatsSlow(lumiBase, char)
			mountHoldUntil = 0
			return true
		elseif wsChanged then
			local raw = curWS
			if isWantingSprint() then
				if lumiBase and math.abs(curWS - lumiBase * SPRINT_MULT) <= 0.15 then
					raw = lumiBase
				elseif prevW == nil then
					raw = curWS / SPRINT_MULT
				end
			end
			mountedNormalSpeed = stripTrickBatsSlow(raw, char)
			mountHoldUntil = 0
			return true
		end
		return false
	end

	local function applySpeedBoost(force)
		if not HUB.Alive then return end

		local char = LocalPlayer.Character
		local hum = nil
		local hrp = nil
		if char then
			hum = char:FindFirstChildOfClass("Humanoid")
			hrp = char:FindFirstChild("HumanoidRootPart")
		end

		local boostOn = (HUB.Config.speedBoostOn == true)
		if boostOn then
			wasBoostOn = true
			needOffRestore = false
		elseif wasBoostOn then
			wasBoostOn = false
			needOffRestore = true
		end

		-- ขณะปิด OFF และคืนค่าเสร็จแล้ว ไม่ต้องเขียนทับ WalkSpeed อีกเลย
		if not boostOn and not needOffRestore then
			HUB.IsSpeedBoostFrozen = false
			if wasFrozen then
				wasFrozen = false
			end
			if force and HUB.UpdateSpeedBoostLabel then
				pcall(HUB.UpdateSpeedBoostLabel)
			end
			return
		end

		local frozen = isPlayerMovementFrozen(char, hum, hrp)
		if frozen then
			local prevFrozen = wasFrozen
			wasFrozen = true
			if boostOn then
				pendingAfterFreeze = true
				HUB.IsSpeedBoostFrozen = true
			else
				needOffRestore = true
				HUB.IsSpeedBoostFrozen = false
			end
			if (force or prevFrozen ~= true) and HUB.UpdateSpeedBoostLabel then
				pcall(HUB.UpdateSpeedBoostLabel)
			end
			return
		end

		local justUnfroze = wasFrozen
		wasFrozen = false
		HUB.IsSpeedBoostFrozen = false

		local now = os.clock()
		local mountId = LocalPlayer:GetAttribute("MountId")
		if mountId ~= nil then
			if mountedNormalSpeed == nil then
				tryCaptureMountSpeed(char, hum)
				if mountedNormalSpeed == nil and mountHoldUntil > 0 and now < mountHoldUntil then
					return
				end
				if mountHoldUntil > 0 and now >= mountHoldUntil then
					mountHoldUntil = 0
				end
			end
		else
			mountedNormalSpeed = nil
			mountHoldUntil = 0
		end

		local trueNormal = computeTrueNormalBase(char)
		local curWS = hum.WalkSpeed
		local lumiBase = readBaseSpeed()
		local wantSprint = isWantingSprint()

		-- ปิด OFF (หรือเพิ่งปลดแช่แข็งขณะปิด OFF): คืนค่าฐานปกติให้ทั้ง WalkSpeed และ SprintClient 1 ครั้ง
		if not boostOn then
			if needOffRestore then
				needOffRestore = false
				pendingAfterFreeze = false
				syncedTargetWalk = nil
				syncPendingUntil = 0
				lastWrittenWalk = nil
				if math.abs(curWS - trueNormal) > 0.02 or (lumiBase ~= nil and math.abs(lumiBase - trueNormal) > 0.02) then
					writeWalkSpeedForSprintClient(hum, trueNormal, lumiBase)
				end
				if HUB.UpdateSpeedBoostLabel then
					pcall(HUB.UpdateSpeedBoostLabel)
				end
			end
			return
		end

		local f = boostFactor()
		local desiredWalk = trueNormal * f
		local desiredSprint = desiredWalk * SPRINT_MULT

		local shouldForce = (force == true) or pendingAfterFreeze or justUnfroze
		pendingAfterFreeze = false

		if not wantSprint then
			if prevWantSprint then
				prevWantSprint = false
			end
			local walkMismatch = math.abs(curWS - desiredWalk) > WALK_EPSILON
			local baseSyncMismatch = (lumiBase ~= nil) and (math.abs(lumiBase - desiredWalk) > WALK_EPSILON)
			if shouldForce or walkMismatch or baseSyncMismatch then
				if math.abs(curWS - desiredWalk) > 0.01 or (lumiBase ~= nil and math.abs(lumiBase - desiredWalk) > 0.02) then
					writeWalkSpeedForSprintClient(hum, desiredWalk, lumiBase, shouldForce)
				end
				syncedTargetWalk = desiredWalk
				syncPendingUntil = 0
				lastWrittenWalk = desiredWalk
			end
		else
			local justStartedSprint = (not prevWantSprint)
			prevWantSprint = true

			if justStartedSprint and not shouldForce and lumiBase ~= nil and math.abs(lumiBase - desiredWalk) <= WALK_EPSILON and math.abs(curWS - desiredWalk) <= WALK_EPSILON then
				syncedTargetWalk = desiredWalk
				syncPendingUntil = now + SPRINT_SYNC_HOLD
			end

			if math.abs(curWS - desiredSprint) > WALK_EPSILON then
				local targetChanged = (syncedTargetWalk == nil) or (math.abs(desiredWalk - syncedTargetWalk) > 0.01)
				local holdExpired = (now >= syncPendingUntil)
				local baseMismatch = (lumiBase == nil) or (math.abs(lumiBase - desiredWalk) > WALK_EPSILON) or (math.abs(curWS - desiredSprint) > WALK_EPSILON)
				if (shouldForce or targetChanged or holdExpired) and baseMismatch then
					writeWalkSpeedForSprintClient(hum, desiredWalk, lumiBase, shouldForce or holdExpired)
					syncedTargetWalk = desiredWalk
					syncPendingUntil = now + SPRINT_SYNC_HOLD
					lastWrittenWalk = desiredWalk
				end
			end
		end

		if (shouldForce or justUnfroze) and HUB.UpdateSpeedBoostLabel then
			pcall(HUB.UpdateSpeedBoostLabel)
		end
	end

	local function scheduleDeferredApply()
		if deferCheckScheduled or not HUB.Alive then return end
		deferCheckScheduled = true
		task.defer(function()
			deferCheckScheduled = false
			if not HUB.Alive then return end
			applySpeedBoost(false)
		end)
	end

	HUB.ApplySpeedBoostNow = function(force)
		if force == nil then force = true end
		if HUB.RefreshSpeedBoostPctBtns then
			pcall(HUB.RefreshSpeedBoostPctBtns)
		end
		applySpeedBoost(force)
	end

	HUB.RestoreSpeedOnUnload = function()
		clearCharConns()
		if not wasBoostOn and HUB.Config.speedBoostOn ~= true and not needOffRestore and lastWrittenWalk == nil then
			return
		end
		local char = LocalPlayer.Character
		local hum = nil
		local hrp = nil
		if char then
			hum = char:FindFirstChildOfClass("Humanoid")
			hrp = char:FindFirstChild("HumanoidRootPart")
		end
		if not char or not hum then return end
		if isPlayerMovementFrozen(char, hum, hrp) then return end
		local trueNormal = computeTrueNormalBase(char)
		local lumiBase = readBaseSpeed()
		if math.abs(hum.WalkSpeed - trueNormal) > 0.02 or (lumiBase ~= nil and math.abs(lumiBase - trueNormal) > 0.02) then
			writeWalkSpeedForSprintClient(hum, trueNormal, lumiBase)
		end
		needOffRestore = false
		wasBoostOn = false
		lastWrittenWalk = nil
	end

	local function bindHumanoidWalkSpeedSignal(char, hum)
		if not char or not hum or not HUB.Alive then return end
		local wsConn = hum:GetPropertyChangedSignal("WalkSpeed"):Connect(function()
			if not HUB.Alive then return end
			if LocalPlayer:GetAttribute("MountId") ~= nil and mountedNormalSpeed == nil and mountHoldUntil > 0 then
				if tryCaptureMountSpeed(char, hum) then
					scheduleDeferredApply()
					return
				end
			end
			if HUB.Config.speedBoostOn == true or needOffRestore then
				if hum.WalkSpeed > 0.01 then
					scheduleDeferredApply()
				end
			end
		end)
		table.insert(charConns, wsConn)
		HUB:AddConnection(wsConn)
	end

	local function bindCharacterSignals(char)
		clearCharConns()
		syncedTargetWalk = nil
		syncPendingUntil = 0
		lastWrittenWalk = nil
		prevWantSprint = false
		if LocalPlayer:GetAttribute("MountId") == nil then
			mountedNormalSpeed = nil
			mountHoldUntil = 0
		end
		if not char or not HUB.Alive then return end

		local tbConn = char:GetAttributeChangedSignal("TrickBatsSlow"):Connect(function()
			if not HUB.Alive then return end
			if HUB.Config.speedBoostOn == true or needOffRestore then
				applySpeedBoost(true)
			end
		end)
		table.insert(charConns, tbConn)
		HUB:AddConnection(tbConn)

		local hum = char:FindFirstChildOfClass("Humanoid")
		if hum then
			bindHumanoidWalkSpeedSignal(char, hum)
			if HUB.Config.speedBoostOn == true then
				applySpeedBoost(true)
			end
		else
			task.spawn(function()
				local h = char:WaitForChild("Humanoid", 10)
				if h and h:IsA("Humanoid") and HUB.Alive and LocalPlayer.Character == char then
					bindHumanoidWalkSpeedSignal(char, h)
					if HUB.Config.speedBoostOn == true then
						applySpeedBoost(true)
					end
				end
			end)
		end
	end

	HUB:AddConnection(LocalPlayer.CharacterAdded:Connect(function(newChar)
		if not HUB.Alive then return end
		bindCharacterSignals(newChar)
	end))

	HUB:AddConnection(LocalPlayer:GetAttributeChangedSignal("SpeedPct"):Connect(function()
		if not HUB.Alive then return end
		if HUB.Config.speedBoostOn == true or needOffRestore then
			applySpeedBoost(true)
		elseif HUB.UpdateSpeedBoostLabel then
			pcall(HUB.UpdateSpeedBoostLabel)
		end
	end))

	HUB:AddConnection(LocalPlayer:GetAttributeChangedSignal("MountId"):Connect(function()
		if not HUB.Alive then return end
		local newMountId = LocalPlayer:GetAttribute("MountId")
		if newMountId == nil then
			prevMountId = nil
			mountedNormalSpeed = nil
			mountHoldUntil = 0
			mountPrevAppliedWalk = nil
			mountPrevAppliedSprint = nil
			if HUB.Config.speedBoostOn == true or needOffRestore then
				applySpeedBoost(true)
			elseif HUB.UpdateSpeedBoostLabel then
				pcall(HUB.UpdateSpeedBoostLabel)
			end
		elseif newMountId ~= prevMountId then
			prevMountId = newMountId
			mountedNormalSpeed = nil
			mountHoldUntil = os.clock() + MOUNT_TRANSITION_HOLD
			if lastWrittenWalk then
				mountPrevAppliedWalk = lastWrittenWalk
			else
				mountPrevAppliedWalk = readBaseSpeed() or computeUnmountedBase()
			end
			mountPrevAppliedSprint = mountPrevAppliedWalk * SPRINT_MULT
			local ch = LocalPlayer.Character
			local h = nil
			if ch then
				h = ch:FindFirstChildOfClass("Humanoid")
			end
			if h and tryCaptureMountSpeed(ch, h) then
				if HUB.Config.speedBoostOn == true or needOffRestore then
					applySpeedBoost(true)
				end
			end
		end
	end))

	HUB:AddConnection(LocalPlayer:GetAttributeChangedSignal("LumiBaseSpeed"):Connect(function()
		if not HUB.Alive then return end
		if LocalPlayer:GetAttribute("MountId") ~= nil then
			local ch = LocalPlayer.Character
			local h = nil
			if ch then
				h = ch:FindFirstChildOfClass("Humanoid")
			end
			if mountedNormalSpeed == nil then
				if tryCaptureMountSpeed(ch, h) then
					if HUB.Config.speedBoostOn == true or needOffRestore then
						applySpeedBoost(true)
					end
				end
			elseif HUB.Config.speedBoostOn ~= true and not needOffRestore and not isPlayerMovementFrozen(ch, h, nil) then
				local lb = readBaseSpeed()
				if lb and lb > 0 then
					mountedNormalSpeed = stripTrickBatsSlow(lb, ch)
				end
			end
		end
	end))

	for _, freezeAttr in ipairs({ "HuntGachaFXOpen", "IntroCutscenePlaying", "IntroLoadingDone", "DungeonDowned", "Sitting" }) do
		HUB:AddConnection(LocalPlayer:GetAttributeChangedSignal(freezeAttr):Connect(function()
			if not HUB.Alive then return end
			scheduleDeferredApply()
		end))
	end

	local lastHbReconcile = 0
	HUB:AddConnection(RunService.Heartbeat:Connect(function()
		if not HUB.Alive then return end
		local nowHb = os.clock()
		if nowHb - lastHbReconcile < 0.12 then return end
		lastHbReconcile = nowHb
		applySpeedBoost(false)
	end))

	if LocalPlayer:GetAttribute("MountId") ~= nil then
		local lb = readBaseSpeed()
		local canTrustBase = (prev == nil) or (HUB.Config.speedBoostOn ~= true) or (type(prev) == "table" and prev.Version == VERSION)
		if lb and lb > 0 and canTrustBase then
			mountedNormalSpeed = stripTrickBatsSlow(lb, LocalPlayer.Character)
		end
	end

	if LocalPlayer.Character then
		bindCharacterSignals(LocalPlayer.Character)
	end
	applySpeedBoost(true)
	if HUB.UpdateSpeedBoostLabel then
		pcall(HUB.UpdateSpeedBoostLabel)
	end
end
-- ===== 10. Anti-AFK Background Worker (Hardware-Level VIM Pulse & Triple Protection) =====
do
	local UserInputService = game:GetService("UserInputService")
	local _cachedAfkFn = nil
	local _afkGcScanned = false

	-- 1. ฟังก์ชันส่ง Real Hardware-Level Input Pulse ผ่าน VirtualInputManager
	-- ขยับเม้าส์ระดับพิกัดปลอดภัย (1,1 -> 0,0) เท่านั้น โดยไม่ส่ง Key Event ใดๆ:
	-- ปลอดภัย 100%: ไม่ส่ง SendKeyEvent เพื่อป้องกันการชนกับ Toggle Key (RightControl/Insert) ของ Hub GUI
	-- ซึ่งจะทำให้หน้าต่างที่ยุบอยู่เด้งเปิดขึ้นมาเอง (Zero Ghost GUI Pop-up)
	-- รีเซ็ตทั้งตัวนับ Idle ของ Roblox C++ Engine และกระตุ้น UserInputService เพื่ออัปเดต u38 ของเกมจริง 100%
	-- สำคัญ: ไม่เรียก VirtualUser:CaptureController() เพื่อป้องกันการดึงหน้าต่างที่ยุบอยู่ขึ้นมา (Zero Window Steal)
	local function triggerHardwareAntiAfkPulse()
		local okPulse = false
		if VIM then
			pcall(function()
				VIM:SendMouseMoveEvent(1, 1, game)
				VIM:SendMouseMoveEvent(0, 0, game)
				okPulse = true
			end)
		end
		return okPulse
	end

	-- 2. ค้นหาฟังก์ชัน touched ของ AfkRejoinClient เพื่ออ่านและรีเซ็ต Upvalues ในระดับหน่วยความจำ (ใช้ filtergc ก่อน fallback getgc)
	local function getAfkClientFunction()
		if _cachedAfkFn or _afkGcScanned then return _cachedAfkFn end
		_afkGcScanned = true
		if type(EXEC.getinfo) == "function" then
			local list = nil
			if type(EXEC.filtergc) == "function" then
				local okF, res = pcall(EXEC.filtergc, "function", { IgnoreExecutor = true }, false)
				if okF and type(res) == "table" then
					list = res
				end
			elseif type(EXEC.getgc) == "function" then
				local okG, res = pcall(EXEC.getgc, false)
				if okG and type(res) == "table" then
					list = res
				end
			end
			if type(list) == "table" then
				local isExecClosure = rawget(EXEC.env, "isexecutorclosure")
				for _, obj in ipairs(list) do
					if type(obj) == "function" and not (type(isExecClosure) == "function" and isExecClosure(obj)) then
						local inf = EXEC.getinfo(obj)
						if inf and inf.source and inf.source:find("AfkRejoinClient") and inf.linedefined == 22 then
							_cachedAfkFn = obj
							break
						end
					end
				end
			end
		end
		return _cachedAfkFn
	end

	-- 3. อ่านระยะเวลา Idle ที่แท้จริงจาก AfkRejoinClient เพื่อแสดงผลบน UI ให้ผู้ใช้ตรวจสอบได้สดๆ
	function HUB.GetGroundTruthIdleSeconds()
		local fn = getAfkClientFunction()
		if fn and type(EXEC.getupvalues) == "function" then
			local ok, uvs = pcall(EXEC.getupvalues, fn)
			if ok and type(uvs) == "table" and type(uvs[1]) == "number" then
				return math.max(0, os.clock() - uvs[1])
			end
		end
		return math.max(0, tick() - (HUB.Stats.lastAfkTime or tick()))
	end

	local function onIdledEvent()
		if not HUB.Alive or not HUB.Config.antiAfk then return end
		if type(HUB.TriggerAfkReset) == "function" then
			HUB.TriggerAfkReset(true)
		end
	end

	-- 4. ปิดการทำงานของ Connection อื่นใน LocalPlayer.Idled (CoreScript & AfkRejoinClient)
	-- เพื่อป้องกันไม่ให้เกมหรือ Roblox ยิงสัญญาณเตือน Idle เตะผู้เล่น
	local function disableExternalIdledConnections()
		if type(EXEC.getconnections) == "function" then
			pcall(function()
				for _, conn in ipairs(EXEC.getconnections(LocalPlayer.Idled)) do
					if conn.Function ~= onIdledEvent then
						if type(conn.Disable) == "function" then
							conn:Disable()
						elseif type(conn.Disconnect) == "function" then
							conn:Disconnect()
						end
					end
				end
			end)
		end
	end

	-- 5. สั่งรีเซ็ต Idle ครบวงจร (VIM Pulse + Memory Sync + Connection Lock)
	local function executeAfkReset(fromIdledSignal)
		triggerHardwareAntiAfkPulse()

		local fn = getAfkClientFunction()
		if fn and type(EXEC.setupvalue) == "function" then
			pcall(EXEC.setupvalue, fn, 1, os.clock())
			pcall(EXEC.setupvalue, fn, 2, false)
		end

		if fromIdledSignal then
			disableExternalIdledConnections()
		end

		HUB.Stats.afkCount = HUB.Stats.afkCount + 1
		HUB.Stats.lastAfkTime = tick()

		local idleSec = HUB.GetGroundTruthIdleSeconds()
		if HUB.UI.AfkStatusLabel then
			HUB.UI.AfkStatusLabel.Text = string.format("สถานะ: เปิดใช้งาน · รีเซ็ตแล้ว %d ครั้ง (Idle: %.1fs)", HUB.Stats.afkCount, idleSec)
		end
		if HUB.UI.StatAfkCount then
			HUB.UI.StatAfkCount.Text = tostring(HUB.Stats.afkCount) .. " ครั้ง"
		end
	end
	HUB.TriggerAfkReset = executeAfkReset

	-- ลูป Background รันทุก 45 วินาที (สม่ำเสมอ ต่ำกว่าขีดจำกัด 1080s/1140s/1200s มาก)
	task.spawn(function()
		while HUB.Alive and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN do
			task.wait(45)
			if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then break end
			if HUB.Config.antiAfk then
				executeAfkReset()
			end
		end
	end)

	-- ดักฟังสัญญาณ Idled เพิ่มเติม หากเผลอถูกเรียก ให้รีเซ็ตทันที
	HUB:AddConnection(LocalPlayer.Idled:Connect(onIdledEvent))

	-- ปิด Connection อื่นทันทีตั้งแต่ตอนเริ่ม
	task.defer(disableExternalIdledConnections)
end

-- ===== 10.1 FPS Boost & Anti-Leak Engine (แก้เกมแลค/แรมรั่วจาก UiThemeClient & LumiLootFly) =====
do
	local StatsService = game:GetService("Stats")
	local TRANSIENT_THEME_GUIS = { "LumiLootFly", "LumiNotice", "LumiRareDrop" }

	local _savedOptAttrs = nil
	local _savedLootFlyEnabled = nil
	local _disabledThemeConns = {}
	local _disabledThemeConnSet = {}
	local _cachedThemeTables = nil
	local _themeScanAttempted = false
	local _pruningTheme = false

	local function getFnSource(fn)
		if type(fn) ~= "function" then return "" end
		if debug and debug.info then
			local ok, src = pcall(debug.info, fn, "s")
			if ok and type(src) == "string" then
				return src
			end
		end
		if type(EXEC.getinfo) == "function" then
			local ok, inf = pcall(EXEC.getinfo, fn)
			if ok and type(inf) == "table" and type(inf.source) == "string" then
				return inf.source
			end
		end
		return ""
	end

	local function findUiThemeLeakTables()
		if _cachedThemeTables ~= nil or _themeScanAttempted then
			return _cachedThemeTables
		end
		_themeScanAttempted = true
		if type(EXEC.getupvalues) ~= "function" then
			return nil
		end

		local fnList = nil
		if type(EXEC.filtergc) == "function" then
			local okF, res = pcall(EXEC.filtergc, "function", { IgnoreExecutor = true }, false)
			if okF and type(res) == "table" then
				fnList = res
			end
		elseif type(EXEC.getgc) == "function" then
			local okG, res = pcall(EXEC.getgc, false)
			if okG and type(res) == "table" then
				fnList = res
			end
		end
		if type(fnList) ~= "table" then
			return nil
		end

		local isExecClosure = rawget(EXEC.env, "isexecutorclosure")
		local seenTables = {}
		local foundTables = {}
		for _, fn in ipairs(fnList) do
			if type(fn) == "function" then
				local isExec = false
				if type(isExecClosure) == "function" then
					local okE, r = pcall(isExecClosure, fn)
					if okE and r == true then isExec = true end
				end
				if not isExec then
					local src = getFnSource(fn)
					if src:find("UiThemeClient", 1, true) then
						local okU, uvs = pcall(EXEC.getupvalues, fn)
						if okU and type(uvs) == "table" then
							for _, uv in pairs(uvs) do
								if type(uv) == "table" and not seenTables[uv] then
									local mt = getmetatable(uv)
									if type(mt) == "table" and rawget(mt, "__mode") == "k" then
										seenTables[uv] = true
										table.insert(foundTables, uv)
									end
								end
							end
						end
					end
				end
			end
		end

		if #foundTables > 0 then
			_cachedThemeTables = foundTables
		end
		return _cachedThemeTables
	end

	local function pruneUiThemeDeadEntries()
		if _pruningTheme then return 0 end
		_pruningTheme = true
		local totalRemoved = 0
		local okPrune = pcall(function()
			local tables = findUiThemeLeakTables()
			if type(tables) ~= "table" then return end
			for _, tbl in ipairs(tables) do
				if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then break end
				local deadKeys = {}
				local scanned = 0
				for k, _ in pairs(tbl) do
					scanned = scanned + 1
					if typeof(k) == "Instance" and k.Parent == nil then
						table.insert(deadKeys, k)
					end
					if scanned % 4000 == 0 then
						task.wait()
						if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then break end
					end
				end
				for i = 1, #deadKeys do
					tbl[deadKeys[i]] = nil
					totalRemoved = totalRemoved + 1
				end
			end
		end)
		if okPrune and totalRemoved > 0 then
			HUB.Stats.leakPrunedCount = (HUB.Stats.leakPrunedCount or 0) + totalRemoved
		end
		_pruningTheme = false
		return totalRemoved
	end

	local function disableUiThemeOnTransientGuis()
		if type(EXEC.getconnections) ~= "function" then return end
		local pg = PlayerGui or LocalPlayer:FindFirstChildOfClass("PlayerGui")
		if not pg then return end
		for _, guiName in ipairs(TRANSIENT_THEME_GUIS) do
			local gui = pg:FindFirstChild(guiName)
			if gui then
				local okC, conns = pcall(EXEC.getconnections, gui.DescendantAdded)
				if okC and type(conns) == "table" then
					for _, conn in ipairs(conns) do
						local fn = conn.Function
						local src = getFnSource(fn)
						if src:find("UiThemeClient", 1, true) then
							local isEnabled = true
							if conn.Enabled == false then isEnabled = false end
							if isEnabled then
								pcall(function() conn:Disable() end)
							end
							if not _disabledThemeConnSet[conn] then
								_disabledThemeConnSet[conn] = true
								table.insert(_disabledThemeConns, conn)
							end
						end
					end
				end
			end
		end
	end

	local function restoreUiThemeConns()
		for _, conn in ipairs(_disabledThemeConns) do
			pcall(function() conn:Enable() end)
		end
		table.clear(_disabledThemeConns)
		table.clear(_disabledThemeConnSet)
	end

	local function updateFpsBoostStatusLabel()
		local lbl = HUB.UI and HUB.UI.FpsBoostStatusLabel
		if not lbl then return end
		if HUB.Config.fpsBoost == true then
			local memMb = 0
			pcall(function()
				memMb = math.floor(StatsService:GetTotalMemoryUsageMb())
			end)
			local pruned = HUB.Stats.leakPrunedCount or 0
			lbl.Text = string.format("สถานะ: เปิดใช้งาน · RAM %s MB · ล้าง Leak %s ชิ้น", formatComma(memMb), formatComma(pruned))
		else
			lbl.Text = "สถานะ: ปิดใช้งาน"
		end
	end

	local function setFpsBoost(enabled)
		local on = (enabled == true)
		HUB.Config.fpsBoost = on
		local pg = PlayerGui or LocalPlayer:FindFirstChildOfClass("PlayerGui")
		if on then
			if _savedOptAttrs == nil then
				_savedOptAttrs = {
					OptFastMode = LocalPlayer:GetAttribute("OptFastMode"),
					OptHideOthersFx = LocalPlayer:GetAttribute("OptHideOthersFx"),
					OptShadows = LocalPlayer:GetAttribute("OptShadows"),
				}
			end
			pcall(function()
				LocalPlayer:SetAttribute("OptFastMode", true)
				LocalPlayer:SetAttribute("OptHideOthersFx", true)
				LocalPlayer:SetAttribute("OptShadows", false)
			end)
			local lootFly = pg and pg:FindFirstChild("LumiLootFly")
			if lootFly and lootFly:IsA("ScreenGui") then
				if _savedLootFlyEnabled == nil then
					_savedLootFlyEnabled = lootFly.Enabled
				end
				lootFly.Enabled = false
			end
			disableUiThemeOnTransientGuis()
			task.spawn(function()
				pruneUiThemeDeadEntries()
				updateFpsBoostStatusLabel()
			end)
		else
			if type(_savedOptAttrs) == "table" then
				pcall(function()
					for attrKey, prevVal in pairs(_savedOptAttrs) do
						LocalPlayer:SetAttribute(attrKey, prevVal)
					end
				end)
				_savedOptAttrs = nil
			end
			if _savedLootFlyEnabled ~= nil then
				local lootFly = pg and pg:FindFirstChild("LumiLootFly")
				if lootFly and lootFly:IsA("ScreenGui") then
					lootFly.Enabled = _savedLootFlyEnabled
				end
				_savedLootFlyEnabled = nil
			end
			restoreUiThemeConns()
		end
		updateFpsBoostStatusLabel()
	end
	HUB.SetFpsBoost = setFpsBoost

	function HUB.RestoreFpsBoostOnUnload()
		if _savedOptAttrs ~= nil or _savedLootFlyEnabled ~= nil or #_disabledThemeConns > 0 then
			setFpsBoost(false)
		end
	end

	local pgWatch = PlayerGui or LocalPlayer:FindFirstChildOfClass("PlayerGui")
	if pgWatch then
		HUB:AddConnection(pgWatch.ChildAdded:Connect(function(ch)
			if not HUB.Alive or HUB.Config.fpsBoost ~= true then return end
			for _, gName in ipairs(TRANSIENT_THEME_GUIS) do
				if ch.Name == gName then
					task.defer(function()
						if not HUB.Alive or HUB.Config.fpsBoost ~= true then return end
						if ch.Name == "LumiLootFly" and ch:IsA("ScreenGui") then
							if _savedLootFlyEnabled == nil then
								_savedLootFlyEnabled = ch.Enabled
							end
							ch.Enabled = false
						end
						disableUiThemeOnTransientGuis()
					end)
					break
				end
			end
		end))
	end

	task.spawn(function()
		local lastPruneAt = os.clock()
		while HUB.Alive and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN do
			task.wait(5)
			if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then break end
			if HUB.Config.fpsBoost == true then
				local pg = PlayerGui or LocalPlayer:FindFirstChildOfClass("PlayerGui")
				local lootFly = pg and pg:FindFirstChild("LumiLootFly")
				if lootFly and lootFly:IsA("ScreenGui") and lootFly.Enabled then
					lootFly.Enabled = false
				end
				disableUiThemeOnTransientGuis()
				local nowClk = os.clock()
				if (nowClk - lastPruneAt) >= 60 then
					lastPruneAt = nowClk
					task.spawn(pruneUiThemeDeadEntries)
				end
				updateFpsBoostStatusLabel()
			end
		end
	end)

	if HUB.Config.fpsBoost == true then
		task.defer(function()
			if HUB.Alive and HUB.Config.fpsBoost == true then
				setFpsBoost(true)
			end
		end)
	else
		updateFpsBoostStatusLabel()
	end
end

-- ===== 10.45 Party Follow Guardian Engine (Event-Driven & User-Intent First, v9.87) =====
do
	local UserInputService = game:GetService("UserInputService")
	local moveKeySet = {
		[Enum.KeyCode.W] = true,
		[Enum.KeyCode.A] = true,
		[Enum.KeyCode.S] = true,
		[Enum.KeyCode.D] = true,
		[Enum.KeyCode.Up] = true,
		[Enum.KeyCode.Down] = true,
		[Enum.KeyCode.Left] = true,
		[Enum.KeyCode.Right] = true,
	}

	-- 1. ดักฟัง BindableEvent LumiPartyFollow โดยตรง (ครอบคลุมทั้งการกดจาก Party GUI และการสั่งจากภายนอก)
	local function hookPartyFollowEvent()
		local followEv = LocalPlayer:FindFirstChild("LumiPartyFollow")
		if followEv and followEv:IsA("BindableEvent") then
			HUB:AddConnection(followEv.Event:Connect(function(arg)
				if type(arg) == "number" and arg > 0 then
					-- ผู้ใช้สั่ง Follow สมาชิกในปาร์ตี้
					HUB.FollowTargetUserId = arg
					HUB.UserManuallyStoppedFollow = false
				else
					-- ผู้ใช้สั่ง Unfollow (ส่ง nil, "stop", หรือค่าที่ไม่ใช่ตัวเลข)
					HUB.FollowTargetUserId = nil
					HUB.UserManuallyStoppedFollow = true
				end
			end))
		end
	end
	hookPartyFollowEvent()
	HUB:AddConnection(LocalPlayer.ChildAdded:Connect(function(child)
		if child.Name == "LumiPartyFollow" and child:IsA("BindableEvent") then
			hookPartyFollowEvent()
		end
	end))

	-- 2. ตรวจจับการเปลี่ยนแปลงของ Attribute LumiFollowUserId
	HUB:AddConnection(LocalPlayer:GetAttributeChangedSignal("LumiFollowUserId"):Connect(function()
		local curUid = tonumber(LocalPlayer:GetAttribute("LumiFollowUserId"))
		if curUid and curUid > 0 then
			HUB.FollowTargetUserId = curUid
			HUB.UserManuallyStoppedFollow = false
		else
			-- LumiFollowUserId กลายเป็น nil
			-- ถ้าเกิดขึ้นในขณะที่ไม่ได้ Dodge, ไม่ได้ตาย, และไม่ได้ HomeWarp -> แปลว่าผู้ใช้หรือเกมสั่งหยุด Follow อย่างตั้งใจ
			local ch = LocalPlayer.Character
			local hum = ch and ch:FindFirstChildOfClass("Humanoid")
			local isDead = (hum and hum.Health <= 0) or HUB.CharacterDying == true
			local isDodging = HUB.Dodging == true
			local isHoming = (HUB.IsHomeWarpActive and HUB.IsHomeWarpActive()) or HUB.IsHomeWarping == true
			if not isDodging and not isDead and not isHoming then
				HUB.FollowTargetUserId = nil
				HUB.UserManuallyStoppedFollow = true
			end
		end
	end))

	-- 3. ดักจับเมื่อผู้เล่นกดเดินเอง (WASD / Arrow Keys)
	HUB:AddConnection(UserInputService.InputBegan:Connect(function(input, gpe)
		if gpe then return end
		if moveKeySet[input.KeyCode] and not HUB.Dodging and not HUB.Navigating then
			if HUB.FollowTargetUserId ~= nil then
				HUB.UserManuallyStoppedFollow = true
				HUB.FollowTargetUserId = nil
			end
		end
	end))

	-- 4. ดักจับปุ่ม X บน GUI LumiFollowNotice (หากผู้ใช้กดปิด Follow เองที่หน้าจอ)
	local function hookFollowNoticeCloseBtn(noticeGui)
		if not noticeGui then return end
		local btn = noticeGui:FindFirstChild("TextButton", true)
		if btn and btn:IsA("TextButton") then
			HUB:AddConnection(btn.MouseButton1Click:Connect(function()
				HUB.UserManuallyStoppedFollow = true
				HUB.FollowTargetUserId = nil
			end))
		end
	end

	task.spawn(function()
		local pgui = LocalPlayer:WaitForChild("PlayerGui", 25)
		if not pgui then return end
		local existingNotice = pgui:FindFirstChild("LumiFollowNotice")
		if existingNotice then hookFollowNoticeCloseBtn(existingNotice) end
		HUB:AddConnection(pgui.ChildAdded:Connect(function(child)
			if child.Name == "LumiFollowNotice" then
				hookFollowNoticeCloseBtn(child)
			end
		end))
	end)
end

-- ===== 10.5.1 Auto Play Crypt Worker (Skull King's Crypt: Maze, Boss & Replay) =====
do
	local function getDungeonSpawnsFolder()
		for _, child in ipairs(workspace:GetChildren()) do
			if child:FindFirstChild("Spawns") then
				return child.Spawns
			end
		end
		return workspace:FindFirstChild("Spawns")
	end

	local function isBossChargingBraziers()
		if not (HUB.IsDungeonPlace and HUB.IsDungeonPlace()) then return false, nil end
		local hw = workspace:FindFirstChild("Halloween")
		local mFolder = (hw and hw:FindFirstChild("Monsters")) or workspace:FindFirstChild("Monsters")
		local boss = mFolder and (mFolder:FindFirstChild("Skull King") or mFolder:FindFirstChild("dgn_crypt_boss"))
		if not boss then
			for _, m in ipairs(CollectionService:GetTagged("Monster")) do
				if m:IsA("Model") and (m.Name == "Skull King" or m.Name == "dgn_crypt_boss") then
					boss = m
					break
				end
			end
		end
		if not boss then return false, nil end

		local skillName = boss:GetAttribute("AnimSkillName")
		if type(skillName) == "string" then
			local sLower = skillName:lower()
			if sLower:find("inferno") or sLower:find("judgment") or sLower:find("brazier") then
				return true, boss
			end
		end
		return false, boss
	end


	local function findActiveBossSkull()
		if not (HUB.IsDungeonPlace and HUB.IsDungeonPlace()) then return nil end
		local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
		if not root then return nil end

		local bestSkull = nil
		local minD = 350
		local seen = {}

		-- ลำดับ 1: ค้นหาจาก ProximityPrompt ใน workspace ด้วย C++ QueryDescendants (ลดแลคแทน GetDescendants)
		local okQ, prompts = pcall(workspace.QueryDescendants, workspace, "ProximityPrompt")
		if okQ and type(prompts) == "table" then
			for _, obj in ipairs(prompts) do
				if obj:IsA("ProximityPrompt") and obj.Enabled then
					local objText = obj.ObjectText:lower()
					local actText = obj.ActionText:lower()
					local pName = obj.Name:lower()
					local parName = obj.Parent and obj.Parent.Name:lower() or ""
					local parParName = (obj.Parent and obj.Parent.Parent) and obj.Parent.Parent.Name:lower() or ""

					local isSkullPrompt = objText:find("skull") or actText:find("kick")
						or parName:find("skull") or parName:find("pumpkin") or parName:find("demon")
						or parParName:find("skull") or parParName:find("pumpkin") or parParName:find("demon")
						or pName:find("skull")

					if isSkullPrompt then
						local part = obj.Parent
						local pos = nil
						if part:IsA("BasePart") then
							pos = part.Position
						elseif part:IsA("Model") then
							pos = part.PrimaryPart and part.PrimaryPart.Position or (part:GetPivot() and part:GetPivot().Position)
						end
						if pos then
							seen[part] = true
							local dist = (pos - root.Position).Magnitude
							if dist < minD then
								minD = dist
								bestSkull = { instance = part, prompt = obj, position = pos, distance = dist }
							end
						end
					end
				end
			end
		end

		if bestSkull then
			return bestSkull
		end

		-- ลำดับ 2: ค้นหาจาก Objects ใน Workspace / Halloween / Drops
		local candidates = {}
		for _, ch in ipairs(workspace:GetChildren()) do
			if not seen[ch] then
				local n = ch.Name:lower()
				if n:find("skull") or n:find("pumpkin") or n:find("demon") or ch:GetAttribute("IsSkull") or ch:GetAttribute("Skull") then
					table.insert(candidates, ch)
				end
			end
		end
		local hw = workspace:FindFirstChild("Halloween")
		if hw then
			for _, ch in ipairs(hw:GetChildren()) do
				if not seen[ch] and ch.Name ~= "_Templates" and ch.Name ~= "Decor" and ch.Name ~= "Throne" and ch.Name ~= "Wall" and ch.Name ~= "Blockers" and ch.Name ~= "Ground" and ch.Name ~= "Atmos" and ch.Name ~= "Spawns" and ch.Name ~= "BossDoor" then
					local n = ch.Name:lower()
					if n:find("skull") or n:find("pumpkin") or n:find("demon") or ch:GetAttribute("IsSkull") or ch:GetAttribute("Skull") then
						table.insert(candidates, ch)
					end
				end
			end
		end
		local drops = workspace:FindFirstChild("Drops")
		if drops then
			for _, ch in ipairs(drops:GetChildren()) do
				if not seen[ch] then
					local n = ch.Name:lower()
					if n:find("skull") or n:find("pumpkin") or ch:GetAttribute("IsSkull") or ch:GetAttribute("Skull") then
						table.insert(candidates, ch)
					end
				end
			end
		end
		for _, ch in ipairs(CollectionService:GetTagged("Skull")) do
			if not seen[ch] then table.insert(candidates, ch) end
		end
		for _, ch in ipairs(CollectionService:GetTagged("BossSkull")) do
			if not seen[ch] then table.insert(candidates, ch) end
		end

		for _, item in ipairs(candidates) do
			local pos = item:IsA("BasePart") and item.Position or (item:IsA("Model") and (item.PrimaryPart and item.PrimaryPart.Position or (item:GetPivot() and item:GetPivot().Position)))
			if pos then
				local dist = (pos - root.Position).Magnitude
				if dist < minD then
					minD = dist
					local prompt = item:FindFirstChildWhichIsA("ProximityPrompt", true)
					bestSkull = { instance = item, prompt = prompt, position = pos, distance = dist }
				end
			end
		end
		return bestSkull
	end

	-- v9.93: ลำดับจุดเกิดมอนสเตอร์ Halloween 20 จุด (Ground-Truth จาก Halloween.Spawns)
	-- จัดเรียงตามทิศทางความก้าวหน้าของดันเจี้ยน (Corridor -> Plaza -> Hallway -> Witch -> Boss)
	local HALLOWEEN_SPOTS_SEQUENCE = {
		-- ส่วนที่ 1: ทางเดินแรก (Corridor) - Z ลดลงจาก 214 -> 18, เลี้ยว X ที่ -3890
		{ id = 1,  name = "PackSpot",    pos = Vector3.new(-3842, 60, 214), step = 1 },
		{ id = 2,  name = "PackSpot",    pos = Vector3.new(-3842, 60, 150), step = 1 },
		{ id = 3,  name = "AmbushSpot",  pos = Vector3.new(-3842, 60, 118), step = 1 },
		{ id = 4,  name = "PackSpot",    pos = Vector3.new(-3842, 60, 86),  step = 1 },
		{ id = 5,  name = "PackSpot",    pos = Vector3.new(-3842, 60, 18),  step = 1 },
		{ id = 6,  name = "PackSpot",    pos = Vector3.new(-3890, 60, -20), step = 1 },

		-- ส่วนที่ 2: ลานพิธีและเสาพิธีกรรม (Plaza Pillars) - หลังบาเรีย SealCorridor (X = -3942)
		{ id = 7,  name = "PillarSpot",  pos = Vector3.new(-3972, 60, -7),  step = 2 },
		{ id = 8,  name = "PillarSpot",  pos = Vector3.new(-3994, 60, -46), step = 2 },
		{ id = 9,  name = "PillarSpot",  pos = Vector3.new(-4017, 60, -7),  step = 2 },

		-- ส่วนที่ 3: ทางเดินกลางมุ่งหน้าสู่ห้องแม่มด - หลังบาเรีย SealPlaza (X = -4054)
		{ id = 10, name = "PackSpot",    pos = Vector3.new(-4078, 60, -20), step = 3 },
		{ id = 11, name = "AmbushSpot",  pos = Vector3.new(-4098, 60, -20), step = 3 },
		{ id = 12, name = "PackSpot",    pos = Vector3.new(-4118, 60, -20), step = 3 },
		{ id = 13, name = "PackSpot",    pos = Vector3.new(-4158, 60, -20), step = 3 },

		-- ส่วนที่ 4: ห้องแม่มด (Witch Room) - หลังบาเรีย SealWitch (Z = -68)
		{ id = 14, name = "WitchSpot",   pos = Vector3.new(-4236, 60, -20), step = 3 },
		{ id = 15, name = "PackSpot",    pos = Vector3.new(-4226, 60, -112), step = 3 },
		{ id = 16, name = "AmbushSpot",  pos = Vector3.new(-4226, 60, -148), step = 3 },
		{ id = 17, name = "PackSpot",    pos = Vector3.new(-4226, 60, -184), step = 3 },

		-- ส่วนที่ 5: ห้องบอส (Boss Room) - หลังประตู Boss Door (X = -4090, Z = -260)
		{ id = 18, name = "AmbushSpot",  pos = Vector3.new(-4138, 60, -260), step = 4 },
		{ id = 19, name = "PackSpot",    pos = Vector3.new(-4168, 60, -260), step = 4 },
		{ id = 20, name = "BossSpot",    pos = Vector3.new(-3966, 60, -260), step = 4 },
	}

	local function getSpotSeqIndex(part)
		if not part or not part:IsA("BasePart") then return 999 end
		local pPos = part.Position
		for i, s in ipairs(HALLOWEEN_SPOTS_SEQUENCE) do
			if math.abs(pPos.X - s.pos.X) <= 10.0 and math.abs(pPos.Z - s.pos.Z) <= 10.0 then
				return i
			end
		end
		return 999
	end

	local function getPlayerProgressionIndex(myPos, dStep)
		local maxIdx = 1
		dStep = dStep or tonumber(workspace:GetAttribute("DungeonStep")) or 1
		if dStep == 2 then
			maxIdx = math.max(maxIdx, 7)
		elseif dStep == 3 then
			maxIdx = math.max(maxIdx, 10)
		elseif dStep >= 4 then
			maxIdx = math.max(maxIdx, 18)
		end

		for i, s in ipairs(HALLOWEEN_SPOTS_SEQUENCE) do
			local dist = (myPos - s.pos).Magnitude
			if dist <= 22.0 then
				maxIdx = math.max(maxIdx, i)
			end
		end

		-- ทิศทางเรขาคณิตเพิ่มเติม:
		if myPos.Z <= 18 and myPos.X > -3900 then
			maxIdx = math.max(maxIdx, 5)
		end
		if myPos.X <= -3880 and myPos.Z <= 0 then
			maxIdx = math.max(maxIdx, 6)
		end
		if myPos.X <= -3950 and myPos.Z <= 0 and myPos.Z >= -60 then
			maxIdx = math.max(maxIdx, 7)
		end
		if myPos.X <= -4060 and myPos.Z <= 0 and myPos.Z >= -60 then
			maxIdx = math.max(maxIdx, 10)
		end
		if myPos.X <= -4200 then
			maxIdx = math.max(maxIdx, 14)
		end
		if myPos.X >= -4090 and myPos.Z <= -200 then
			maxIdx = math.max(maxIdx, 18)
		end

		return maxIdx
	end

	-- v9.93: เลือกจุดเกิดมอนที่อยู่ "ข้างหน้าตามลำดับเส้นทาง" (Progression Sequence)
	-- ★ กฎเหล็ก Zero-Backtracking: ห้ามเดินย้อนกลับไปยังจุดทางเข้าเด็ดขาด!
	local function resolveNextDungeonSpot(step, visitedSpots, canReach)
		local spawns = getDungeonSpawnsFolder()
		if not spawns then return nil end
		visitedSpots = visitedSpots or {}

		local root = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
		if not root then return nil end
		local myPos = root.Position

		step = step or tonumber(workspace:GetAttribute("DungeonStep")) or 1
		local inBossRoom = step >= 4 and myPos.X >= -4090
		local currentProg = getPlayerProgressionIndex(myPos, step)

		local MOB_SPOTS = { PackSpot = true, AmbushSpot = true, PillarSpot = true, WitchSpot = true, BossSpot = true }
		local candidates = {}

		for _, ch in ipairs(spawns:GetChildren()) do
			if ch:IsA("BasePart") and MOB_SPOTS[ch.Name] then
				local seqIdx = getSpotSeqIndex(ch)
				-- ข้ามจุดที่อยู่ด้านหลังความก้าวหน้าปัจจุบันเด็ดขาด (Zero-Backtracking)
				if seqIdx >= currentProg and not visitedSpots[ch] then
					local d = (ch.Position - myPos).Magnitude
					if d <= 8.0 then
						visitedSpots[ch] = true -- ยืนอยู่ประชิดจุดนี้แล้ว
					elseif (not inBossRoom or ch.Position.X >= -4090) and (not canReach or canReach(ch.Position)) then
						table.insert(candidates, { part = ch, dist = d, seqIdx = seqIdx })
					end
				end
			end
		end

		if #candidates > 0 then
			table.sort(candidates, function(a, b)
				if a.seqIdx ~= b.seqIdx then
					return a.seqIdx < b.seqIdx
				end
				return a.dist < b.dist
			end)
			return candidates[1].part
		end

		return nil
	end

	-- กล่องจบดันเจี้ยนเป็นของแต่ละคน: Workspace.Halloween.BossChest_<UserId> (Model · ChestKind=boss)
	-- โผล่พร้อม DungeonState = "cleared" · เปิดแล้ว = attribute LidOpen = true และ BossChestPrompt ดับ (วัดจริง 05/11/2026)
	-- ★ หาเฉพาะชื่อของเจ้าของเท่านั้น — ห้ามหยิบกล่องของคนอื่นในปาร์ตี้
	local function findExitChestOf(userId)
		local chestName = "BossChest_" .. tostring(userId)
		local hw = workspace:FindFirstChild("Halloween")
		return (hw and hw:FindFirstChild(chestName)) or workspace:FindFirstChild(chestName)
	end

	local function isExitChestOpened(chest)
		if chest:GetAttribute("LidOpen") == true then return true end
		local prompt = chest:FindFirstChildWhichIsA("ProximityPrompt", true)
		return prompt ~= nil and not prompt.Enabled
	end

	-- ชื่อสมาชิกที่ยังไม่ได้เปิดกล่องจบดัน (เซิร์ฟดันเจี้ยน = ปาร์ตี้เดียวกัน เหมือนที่เกมนับ Party = #Players)
	-- graceOver = false: ยังไม่เห็นกล่องของใคร ให้ถือว่ายังรออยู่ (อาจยังโหลดไม่ถึง)
	-- graceOver = true: ไม่มีกล่อง = คนนั้นไม่ได้รับกล่อง ไม่ต้องรอ
	-- skipSelf = true: ผู้ใช้ปิดการเปิดกล่องอัตโนมัติ ⇒ ไม่รอกล่องของตัวเอง
	local function getPartyChestPending(graceOver, skipSelf)
		local pending = {}
		-- สมาชิกจาก PartyJson ({Id, Leader, Members = {{UserId, Name}}}) ที่อยู่ในเซิร์ฟนี้ · อ่านไม่ได้ = ทุกคนในเซิร์ฟดัน
		local members = {}
		local ok, party = pcall(function()
			return game:GetService("HttpService"):JSONDecode(LocalPlayer:GetAttribute("PartyJson"))
		end)
		if ok and type(party) == "table" and type(party.Members) == "table" then
			for _, m in ipairs(party.Members) do
				local p = type(m) == "table" and Players:GetPlayerByUserId(tonumber(m.UserId) or 0)
				if p then table.insert(members, p) end
			end
		end
		if #members == 0 then members = Players:GetPlayers() end
		for _, p in ipairs(members) do
			if skipSelf and p == LocalPlayer then continue end
			local c = findExitChestOf(p.UserId)
			if c then
				if not isExitChestOpened(c) then table.insert(pending, p.DisplayName) end
			elseif not graceOver then
				table.insert(pending, p.DisplayName)
			end
		end
		return pending
	end

	local function triggerPromptSafe(prompt)
		if not prompt then return end
		local fp = EXEC.fireproximityprompt or rawget(EXEC.env, "fireproximityprompt")
		if type(fp) == "function" then
			fp(prompt)
		else
			pcall(function()
				prompt:InputHoldBegin()
				task.wait(prompt.HoldDuration or 0.2)
				prompt:InputHoldEnd()
			end)
		end
	end

	-- ช่วงเวลาที่บอสชาร์จท่า Inferno Judgment: อ่านจาก MonsterData (Config ของ Server) — fallback 8 วิ
	-- แคชเฉพาะตอนอ่านสำเร็จ (AGENTS §1.6: ห้ามแคชความล้มเหลวถาวร)
	local brazierWindowCache = nil
	local function getBrazierWindow()
		if brazierWindowCache then return brazierWindowCache end
		local okRead, window = pcall(function()
			local shared = game:GetService("ReplicatedStorage"):FindFirstChild("Shared")
			local mdModule = shared and shared:FindFirstChild("MonsterData")
			local md = mdModule and require(mdModule)
			local skills = md and md.dgn_crypt_boss and md.dgn_crypt_boss.Skills or {}
			for _, sk in pairs(skills) do
				if type(sk) == "table" and sk.Shape == "braziers" and type(sk.Warn) == "number" then
					return sk.Warn
				end
			end
			return nil
		end)
		if okRead and type(window) == "number" then
			brazierWindowCache = window
			return window
		end
		return 8.0
	end

	-- ค่าคงที่ของการประสานงานเทียน (ไม่ต้องให้อีกฝั่งมี hub ไม่มีการสื่อสารระหว่างเครื่อง)
	local BRAZIER_PRESENCE_RANGE = 200 -- ผู้เล่นที่ไกลกว่านี้จากห้องบอสไม่นับ
	local BRAZIER_CLAIM_RANGE = 150 -- ผู้เล่นที่ไกลกว่านี้จากเทียนไม่ถือว่ากำลังไปเทียนนั้น
	local BRAZIER_CLAIM_COS = 0.7 -- ทิศการเคลื่อนที่ต้องชี้เข้าหาเทียนประมาณ 45 องศาขึ้นไป
	local BRAZIER_CLAIM_SPEED = 4 -- ความเร็วขั้นต่ำ (studs/s) ที่นับว่ากำลังเดินไปทางนั้น
	local BRAZIER_AT_RANGE = 8 -- ยืนใกล้เทียนระยะนี้ ถือว่ากำลังจัดการเทียนนั้น
	local BRAZIER_CLAIM_RECHECK = 0.25 -- ตรวจว่าเสียเป้าให้ใครทุกกี่วินาทีระหว่างเดิน
	local BRAZIER_CONTENDER_REFRESH = 0.5 -- รีเฟรชรายชื่อผู้เล่นใกล้เคียงทุกกี่วินาที
	local BRAZIER_CONFIRM_SEC = 0.35 -- ถ้า Server ยังไม่ดับเทียนภายในเวลานี้ จึงยิงซ้ำ
	local BRAZIER_MAX_TRIES = 3

	-- ดึงเทียนที่ยังไม่ติดจาก Server โดยตรง: ProximityPrompt.Enabled ใน Workspace.Halloween.Braziers
	-- เรียงบนแกน X ของแมพเสมอ (ค่าน้อยไปมาก = ซ้ายไปขวา) ไม่ขึ้นกับมุมกล้อง
	-- Folder มีแค่ไม่กี่ชิ้น จึงไม่สแกน workspace ทั้งแมพซ้ำในลูป (AGENTS §4.2 / §11)
	local function getBrazierTargets(myPos)
		local list = {}
		local hw = workspace:FindFirstChild("Halloween")
		local folder = hw and hw:FindFirstChild("Braziers")
		if not folder or not myPos then return list end

		for _, p in ipairs(folder:GetDescendants()) do
			local part = (p:IsA("ProximityPrompt") and p.Enabled and p.Parent) or nil
			if part then
				local pos = nil
				if part:IsA("BasePart") then
					pos = part.Position
				elseif part:IsA("Attachment") then
					pos = part.WorldPosition
				elseif part:IsA("Model") then
					pos = part:GetPivot().Position
				end
				if pos then
					table.insert(list, { prompt = p, part = part, position = pos })
				end
			end
		end

		table.sort(list, function(a, b)
			if a.position.X ~= b.position.X then return a.position.X < b.position.X end
			return a.position.Z < b.position.Z
		end)
		return list
	end

	-- ผู้เล่นที่อยู่ใกล้ห้องบอสตอนนี้ (มีตัวละคร เลือดเหลือ) ใช้เป็นรายชื่อคนที่อาจแย่งเทียนได้
	local function getBrazierContenders(centerPos)
		local list = {}
		for _, plr in ipairs(game:GetService("Players"):GetPlayers()) do
			local ch = plr.Character
			local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
			local hm = ch and ch:FindFirstChildOfClass("Humanoid")
			if hrp and hm and hm.Health > 0 and (hrp.Position - centerPos).Magnitude <= BRAZIER_PRESENCE_RANGE then
				table.insert(list, plr)
			end
		end
		return list
	end

	-- ผู้เล่นอีกคนกำลังจัดการเทียนนี้อยู่หรือไม่ ดูจากตำแหน่งและทิศการเคลื่อนที่ที่ Server replicate มา
	-- (ไม่ต้องรู้ว่าเขาใช้ hub หรือไม่ และไม่ต้องรู้ว่าเขาตั้งทิศไว้อย่างไร)
	local function brazierClaimedBy(plr, pos)
		local ch = plr.Character
		local hrp = ch and ch:FindFirstChild("HumanoidRootPart")
		if not hrp then return false end

		local rp = hrp.Position
		local toX, toZ = pos.X - rp.X, pos.Z - rp.Z
		local d = math.sqrt(toX * toX + toZ * toZ)
		if d <= BRAZIER_AT_RANGE then return true end
		if d > BRAZIER_CLAIM_RANGE then return false end

		local v = hrp.AssemblyLinearVelocity
		local speed = math.sqrt(v.X * v.X + v.Z * v.Z)
		if speed < BRAZIER_CLAIM_SPEED then return false end

		local dot = (v.X * toX + v.Z * toZ) / (speed * d)
		return dot >= BRAZIER_CLAIM_COS
	end

	-- ฉันชนะการแย่งเทียนนี้หรือไม่: ถ้ามีคนที่ UserId น้อยกว่าฉันกำลังไปทางนี้ ฉันยอมเปลี่ยนเป้า
	-- ทุกเครื่องเห็นการเคลื่อนที่เดียวกันจึงตัดสินตรงกัน โดยไม่ต้องคุยกัน
	local function iWinBrazier(contenders, pos)
		local myId = LocalPlayer.UserId
		for _, o in ipairs(contenders) do
			if o ~= LocalPlayer and o.UserId < myId and brazierClaimedBy(o, pos) then
				return false
			end
		end
		return true
	end

	-- เลือกเทียนถัดไปจากตำแหน่งปัจจุบันของตัวละคร: ใกล้สุดก่อน (nearest) หรือไกลสุดก่อน (farthest)
	-- ข้ามเทียนที่ติดแล้วหรือจัดการแล้ว และข้ามเทียนที่คนอื่นจับจองอยู่
	-- ถ้าเหลือแต่เทียนที่ถูกจับจองทั้งหมด ให้รับเทียนแรกในลำดับนั้นแบบแข่ง (isRace = true)
	local function pickBrazierTarget(queue, contenders, handled, order, fromPos)
		local cands = {}
		for _, t in ipairs(queue) do
			if not handled[t.prompt] and t.prompt.Parent and t.prompt.Enabled then
				t.distXZ = Vector3.new(t.position.X - fromPos.X, 0, t.position.Z - fromPos.Z).Magnitude
				table.insert(cands, t)
			end
		end
		if #cands == 0 then return nil, true end

		local farFirst = (order == "farthest")
		table.sort(cands, function(a, b)
			if farFirst then return a.distXZ > b.distXZ end
			return a.distXZ < b.distXZ
		end)

		local firstUnlit = cands[1]
		for _, t in ipairs(cands) do
			if iWinBrazier(contenders, t.position) then
				return t, false
			end
		end
		return firstUnlit, true
	end

	-- ระหว่างวิ่งจุดเทียน Auto Play ยังเปิดอยู่ แต่จะไม่ยอมให้มันพาตัวละครวิ่งไปหาเป้าหมายที่อยู่ไกล
	local BRAZIER_TARGET_KEEP = 14 -- เป้าหมายที่ไกลกว่านี้ (studs) จะถูกปล่อยระหว่างวิ่งจุดเทียน

	local function dropFarCombatTarget(root)
		local char = LocalPlayer.Character
		for _, holder in ipairs({ LocalPlayer, char }) do
			local ct = holder and holder:FindFirstChild("CurrentTarget")
			if ct and ct:IsA("ObjectValue") and ct.Value and ct.Value:IsA("Model") then
				local tp = ct.Value:GetPivot().Position
				if (tp - root.Position).Magnitude > BRAZIER_TARGET_KEEP then
					ct.Value = nil
				end
			end
		end
	end

	-- Brazier Sprint Engine: ลำดับความสำคัญสูงสุดระหว่างดันเจี้ยน
	-- พาตัวละครเดินตรงไปยืนในระยะ Prompt แล้วกดทันที และยืนยันทุกเฟรมจาก prompt.Enabled ของ Server
	-- ระหว่างนี้ Auto Play ยังเปิดอยู่ (EnsureGameAutoActive ถูกล็อกด้วย HUB.BrazierPriority เพื่อไม่ให้ระบบอื่นสลับสถานะ)
	local function runBrazierSession(root, hum)
		if not (root and hum) then return end
		local queue = getBrazierTargets(root.Position)
		local total = #queue
		if total == 0 then return end

		local t0 = os.clock()
		local deadline = t0 + getBrazierWindow() + 1.0
		local order = (HUB.Config.dungeonCandleOrder == "farthest") and "farthest" or "nearest"
		local orderTxt = (order == "farthest") and "ไกลสุดก่อน" or "ใกล้สุดก่อน"

		local cx, cz = 0, 0
		for _, t in ipairs(queue) do
			cx = cx + t.position.X
			cz = cz + t.position.Z
		end
		local center = Vector3.new(cx / total, root.Position.Y, cz / total)
		local contenders = getBrazierContenders(center)
		local contendersAt = os.clock()
		local lit, failed, yields = 0, 0, 0
		local handled = {}

		HUB.LightingCandle = true
		HUB.Dodging = false
		HUB.BrazierSprintHold = true
		setSprinting(true)

		while HUB.Alive and HUB.Config.autoPlayDungeon and os.clock() < deadline do
			if not (HUB.IsDungeonPlace and HUB.IsDungeonPlace()) or hum.Health <= 0 then break end
			if os.clock() - contendersAt >= BRAZIER_CONTENDER_REFRESH then
				contenders = getBrazierContenders(center)
				contendersAt = os.clock()
			end

			-- เลือกเทียนถัดไปจากตำแหน่งปัจจุบัน (คำนวณใหม่ทุกครั้งที่เลือก)
			local target, isRace = pickBrazierTarget(queue, contenders, handled, order, root.Position)
			if not target then break end -- เทียนติดหมดแล้ว ⇒ จบ session

			local prompt, pos = target.prompt, target.position
			local firedAt, tries, moveAt = nil, 0, 0
			local bestDist, bestAt = math.huge, os.clock()
			local nextRecheck = os.clock() + BRAZIER_CLAIM_RECHECK
			local yielded = false
			local innerRan = false

			while HUB.Alive and HUB.Config.autoPlayDungeon and prompt.Parent and prompt.Enabled and os.clock() < deadline do
				RunService.Heartbeat:Wait()
				innerRan = true
				if hum.Health <= 0 then break end

				-- กันไม่ให้ Auto Play ดึงตัวละครไปหาเป้าหมายที่อยู่ไกลระหว่างวิ่งจุดเทียน
				dropFarCombatTarget(root)

				-- ก่อนกดครั้งแรก ตรวจทุก 0.25 วิ: ถ้ามีคนที่ UserId น้อยกว่าเข้ามาจับเทียนนี้ ให้เปลี่ยนเป้า
				if (not isRace) and firedAt == nil and os.clock() >= nextRecheck then
					nextRecheck = os.clock() + BRAZIER_CLAIM_RECHECK
					contenders = getBrazierContenders(center)
					contendersAt = os.clock()
					if not iWinBrazier(contenders, pos) then
						yielded = true
						break
					end
				end

				local rp = root.Position
				local dist = Vector3.new(pos.X - rp.X, 0, pos.Z - rp.Z).Magnitude
				local reach = math.max(prompt.MaxActivationDistance - 0.5, 1.5)

				if dist <= reach then
					-- ถึงระยะแล้ว: เบรกทันทีและยิง Prompt ทันที (ไม่รอให้ลูปหลักวนรอบ)
					if (not firedAt) or (tries < BRAZIER_MAX_TRIES and os.clock() - firedAt >= BRAZIER_CONFIRM_SEC) then
						hum:MoveTo(rp)
						triggerPromptSafe(prompt)
						firedAt = os.clock()
						tries = tries + 1
					elseif os.clock() - firedAt >= BRAZIER_CONFIRM_SEC then
						break -- ยิงครบ 3 ครั้งแล้ว Server ยังไม่ดับ ⇒ ข้ามเป้านี้
					end
				else
					-- ยังไม่ถึงระยะ: เดินด้วย MoveTo ของ Humanoid เกม (C++) ไม่ใช้ CFrame ต่ออัปเดตทุก 0.2 วิ
					if os.clock() - moveAt >= 0.2 then
						moveAt = os.clock()
						hum:MoveTo(pos)
					end
					-- ไม่เข้าใกล้เพิ่มเลยนาน 1.2 วิ (ติดสิ่งกีดขวาง) ⇒ ให้ระบบนำทางของ HUB ช่วยหาทาง
					if dist < bestDist - 0.5 then
						bestDist, bestAt = dist, os.clock()
					elseif os.clock() - bestAt >= 1.2 then
						HUB.NavigatePath(pos, { stopDistance = math.max(reach - 0.5, 1.0), timeout = 2.5, sprint = true, emulatePlayerMove = true })
						bestDist, bestAt = math.huge, os.clock()
					end
				end
			end

			if yielded then
				-- เสียเป้าให้คนอื่น: ไม่นับว่าพลาด และยังไม่ทำเครื่องหมายว่าจัดการแล้ว เพราะเทียนยังไม่ติด
				yields = yields + 1
			else
				handled[prompt] = true
				if prompt.Parent and not prompt.Enabled then
					lit = lit + 1
					HUB.Stats.candlesLit = (HUB.Stats.candlesLit or 0) + 1
				elseif prompt.Parent then
					failed = failed + 1
					HUB.Stats.candlesFailed = (HUB.Stats.candlesFailed or 0) + 1
				end
			end
			if HUB.UI and HUB.UI.DungeonStatusLabel then
				HUB.UI.DungeonStatusLabel.Text = string.format("สถานะ: จุดเทียนบอส %d/%d (%s) 🕯️", lit, total, orderTxt)
			end
			if not innerRan then
				task.wait(0.05)
			end
		end

		HUB.LightingCandle = false
		HUB.BrazierSprintHold = false
		setSprinting(false)
		HUB.Stats.lastCandleSession = { lit = lit, failed = failed, yields = yields, total = total, order = order, contenders = #contenders, elapsed = os.clock() - t0 }
	end

	HUB.GetBrazierTargets = getBrazierTargets
	HUB.RunBrazierSession = runBrazierSession

	-- (ตัวช่วย Post-Clear / Replay ถูกย้ายไปเป็น HUB.ExecuteAfterClearAction ร่วมกับ Gold Worker แล้ว)
	local function getDungeonBossDoor()
		local hw = workspace:FindFirstChild("Halloween")
		if hw then
			local bd = hw:FindFirstChild("BossDoor")
			if bd then return bd end
		end
		for _, ch in ipairs(workspace:GetChildren()) do
			if ch.Name == "BossDoor" then return ch end
		end
		return nil
	end

	local function isBossDoorClosed(bossDoor)
		if not bossDoor then return false end
		local slab = bossDoor:FindFirstChild("Slab")
		if slab and (slab.CanCollide == true or slab.Position.Y > 50) then
			return true
		end
		local prompt = bossDoor:FindFirstChildWhichIsA("ProximityPrompt", true)
		if prompt and prompt.Enabled then
			return true
		end
		return false
	end

	local function findBossDoorPrompt(bossDoor)
		if not bossDoor then return nil end
		local prompt = bossDoor:FindFirstChildWhichIsA("ProximityPrompt", true)
		if prompt and prompt.Enabled then
			return prompt
		end
		local slab = bossDoor:FindFirstChild("Slab")
		local dPos = slab and slab.Position or Vector3.new(-4101.5, 46, -260)
		local okQ, prompts = pcall(workspace.QueryDescendants, workspace, "ProximityPrompt")
		if okQ and type(prompts) == "table" then
			for _, obj in ipairs(prompts) do
				if obj:IsA("ProximityPrompt") and obj.Enabled then
					local pPart = obj.Parent
					if pPart and pPart:IsA("BasePart") then
						if (pPart.Position - dPos).Magnitude <= 25 then
							return obj
						end
					end
				end
			end
		end
		return nil
	end

	local openedChests = {}
	local chestSeek = setmetatable({}, { __mode = "k" }) -- v9.83: เวลาที่พยายามไปเปิดกล่องลับแต่ละใบ

	-- v9.78: เลิกล็อคมอนทั่วไปที่ตีอยู่แต่เลือดไม่ลดเลย 10 วิ (เช่น มอนเกิดในกำแพง)
	-- โครงสร้างจริง (decompile PlayerScripts.CombatClient):
	--   · เป้าที่เกมตีอยู่ = LocalPlayer.CurrentTarget (ObjectValue) · ตั้ง nil = ปลดล็อค (Changed → SetTarget:FireServer(nil))
	--   · บอท Auto Play (findBotTarget) ข้ามมอนที่ IsDummy == true ⇒ ตั้ง IsDummy ฝั่ง client ให้บอทของเกมไม่กลับไปล็อคตัวนั้นอีก
	--   · ตัวจับ stuckHp ของเกมเองแค่ดันเข้าใกล้ทุก 2.5 วิ ไม่เปลี่ยนเป้า ⇒ ติดกำแพงไม่จบ
	-- ไม่แตะบอส/มินิบอส (IsBoss/IsMiniBoss) · เสาพิธีกรรม · มอนติดโล่ SealShield (เกมจัดการเอง)
	local STALL = { seconds = 10, maxDist = 40, marked = setmetatable({}, { __mode = "k" }), model = nil, hp = nil, since = 0, lastSample = 0 }
	function STALL.release(m)
		STALL.marked[m] = nil
		pcall(function()
			if m:GetAttribute("HT_StallSkip") == true then
				m:SetAttribute("HT_StallSkip", nil)
				m:SetAttribute("IsDummy", nil)
			end
		end)
	end
	function STALL.clearAll()
		local list = {}
		for m in pairs(STALL.marked) do list[#list + 1] = m end
		-- เครื่องหมายค้างจากรอบ inject ก่อน (ตารางเดิมหายไปแล้ว แต่ attribute ยังอยู่บนมอน)
		for _, m in ipairs(CollectionService:GetTagged("Monster")) do
			if m:GetAttribute("HT_StallSkip") == true then list[#list + 1] = m end
		end
		local hw = workspace:FindFirstChild("Halloween")
		for _, folder in pairs({ workspace:FindFirstChild("Monsters") or false, (hw and hw:FindFirstChild("Monsters")) or false }) do
			if folder then
				for _, m in ipairs(folder:GetChildren()) do
					if m:GetAttribute("HT_StallSkip") == true then list[#list + 1] = m end
				end
			end
		end
		for _, m in ipairs(list) do STALL.release(m) end
		STALL.model = nil
	end
	HUB.ClearStalledMobs = STALL.clearAll
	-- เรียกทุกรอบของลูปดัน · คืนชื่อมอนที่เพิ่งเลิกล็อค (ถ้ามี)
	function STALL.update(rootPos)
		local now = os.clock()
		for m, pos in pairs(STALL.marked) do
			if not m.Parent then
				STALL.marked[m] = nil
			elseif (m:GetPivot().Position - pos).Magnitude > 12 then
				STALL.release(m) -- มอนขยับออกจากจุดเดิมแล้ว = ไม่ได้ติดกำแพง ⇒ ให้ตีได้ตามปกติ
			end
		end
		local ctv = LocalPlayer:FindFirstChild("CurrentTarget")
		local m = ctv and ctv:IsA("ObjectValue") and ctv.Value or nil
		local gap = now - STALL.lastSample
		STALL.lastSample = now
		if not (m and m:IsA("Model") and m.Parent) then
			STALL.model = nil
			return nil
		end
		local hp = tonumber(m:GetAttribute("HP"))
		local mId = tostring(m:GetAttribute("MonsterId") or ""):lower()
		local exempt = m:GetAttribute("IsBoss") == true or m:GetAttribute("IsMiniBoss") == true
			or m:GetAttribute("SealShield") == true or mId == "dgn_ritual_pillar" or m.Name:lower():find("pillar") ~= nil
		local dist = (m:GetPivot().Position - rootPos).Magnitude
		-- เริ่มนับใหม่: เปลี่ยนเป้า · ยกเว้น · ยังไม่ถึงระยะสู้ (กำลังเดินไปหา) · ลูปขาดช่วง
		if exempt or not hp or hp <= 0 or dist > STALL.maxDist or gap > 2 or m ~= STALL.model then
			STALL.model, STALL.hp, STALL.since = m, hp, now
			return nil
		end
		if hp < STALL.hp then
			STALL.hp, STALL.since = hp, now -- เลือดลด = ตีเข้า ⇒ เริ่มนับใหม่
			return nil
		end
		STALL.hp = hp -- เลือดเพิ่มเอง (regen) ไม่นับเป็นดาเมจ แต่ใช้เป็นฐานใหม่
		if now - STALL.since < STALL.seconds then return nil end
		STALL.marked[m] = m:GetPivot().Position
		pcall(function()
			m:SetAttribute("HT_StallSkip", true)
			m:SetAttribute("IsDummy", true)
		end)
		if ctv.Value == m then pcall(function() ctv.Value = nil end) end
		STALL.model = nil
		HUB.Stats.dungeonStallUnlocks = (HUB.Stats.dungeonStallUnlocks or 0) + 1
		return tostring(m:GetAttribute("DisplayName") or m.Name)
	end

	local function isTargetReachable(myPos, targetPos, dStep)
		if not myPos or not targetPos then return false end

		-- ★ Proximity Bypass: หากมอนสเตอร์อยู่ในระยะประชิดตัว (<= 16.0 studs)
		-- ถือว่าเข้าถึงได้เสมอ 100%! มอนสเตอร์ระยะนี้ไม่มีทางอยู่คนละฟากของบาเรียข้ามห้อง
		-- ป้องกันบั๊กยืนมองมอนสเตอร์ตรงหน้าแล้วไม่ยอมตี หรือเดินหนีมอนตรงหน้าไปลาดตระเวน
		local flatDist = (Vector3.new(myPos.X - targetPos.X, 0, myPos.Z - targetPos.Z)).Magnitude
		if flatDist <= 16.0 then
			return true
		end

		local hw = workspace:FindFirstChild("Halloween")
		local barriers = hw and hw:FindFirstChild("Barriers")

		-- ตรวจสอบว่าบาเรียทางกายภาพกำลังปิดกั้นอยู่จริงหรือไม่ (CanCollide และไม่โปร่งใสจนทะลุ)
		local function isBarrierActive(bPart)
			if not bPart or not bPart.Parent then return false end
			return (bPart.CanCollide == true) and (bPart.Transparency < 0.9)
		end

		-- 1. บาเรียหน้าห้องแม่มด SealWitch (แกน Z ที่ -68)
		local sealWitch = barriers and barriers:FindFirstChild("SealWitch")
		if sealWitch and isBarrierActive(sealWitch) then
			if (myPos.Z > -68 and targetPos.Z <= -68) or (myPos.Z <= -68 and targetPos.Z > -68) then
				return false
			end
		end

		-- 2. บาเรียลานพิธี SealPlaza (แกน X ที่ -4054)
		local sealPlaza = barriers and barriers:FindFirstChild("SealPlaza")
		if sealPlaza and isBarrierActive(sealPlaza) then
			if (myPos.X > -4054 and targetPos.X <= -4054) or (myPos.X <= -4054 and targetPos.X > -4054) then
				return false
			end
		end

		-- 3. บาเรียห้องแรก SealCorridor (แกน X ที่ -3942)
		local sealCorridor = barriers and barriers:FindFirstChild("SealCorridor")
		if sealCorridor and isBarrierActive(sealCorridor) then
			if (myPos.X > -3942 and targetPos.X <= -3942) or (myPos.X <= -3942 and targetPos.X > -3942) then
				return false
			end
		end

		-- 4. ประตูห้องบอส Boss Door (แกน X ที่ -4090)
		if dStep and dStep >= 4 then
			local bossDoor = getDungeonBossDoor()
			local isDoorClosed = bossDoor and isBossDoorClosed(bossDoor)
			-- อยู่ในห้องบอสแล้ว (X >= -4090): ถ้าประตูปิด ห้ามเล็งเป้าหมายนอกห้องบอส (X < -4090)
			if isDoorClosed and myPos.X >= -4090 and targetPos.X < -4090 then
				return false
			end
			-- อยู่นอกห้องบอส (X < -4090): ถ้าประตูปิดอยู่ ห้ามเล็งเป้าหมายข้างในห้องบอส
			if isDoorClosed and myPos.X < -4090 and targetPos.X >= -4090 then
				return false
			end
		end

		return true
	end

	local function hasCorridorMonsters(myPos)
		local hw = workspace:FindFirstChild("Halloween")
		local mFolder = (hw and hw:FindFirstChild("Monsters")) or workspace:FindFirstChild("Monsters")
		local function checkMob(m)
			if m:IsA("Model") and m.Parent then
				local hum = m:FindFirstChildOfClass("Humanoid")
				local hp = tonumber(m:GetAttribute("HP")) or (hum and hum.Health) or 0
				if hp > 0 and not m:GetAttribute("AnimDead") and m:GetAttribute("IsDummy") ~= true then
					local pos = m:GetPivot().Position
					-- มอนสเตอร์อยู่ในทางเดินนอกห้องบอส (X < -4090) และสามารถเข้าถึงได้ใน Step 4
					-- มอนที่ Auto Play ตีอยู่แต่เลือดไม่ลด 10 วิ ถูก STALL.update ตั้ง IsDummy ไว้แล้ว ⇒ ข้ามด้วยเงื่อนไข IsDummy ข้างบน
					if pos.X < -4090 and isTargetReachable(myPos, pos, 4) then
						return true
					end
				end
			end
			return false
		end
		if mFolder then
			for _, m in ipairs(mFolder:GetChildren()) do
				if checkMob(m) then return true end
			end
		end
		for _, m in ipairs(CollectionService:GetTagged("Monster")) do
			if checkMob(m) then return true end
		end
		return false
	end

	local function getBossBackPosition(bossModel, playerReach)
		if not bossModel then return nil end
		local bRoot = bossModel:FindFirstChild("HumanoidRootPart") or bossModel.PrimaryPart or bossModel:FindFirstChildWhichIsA("BasePart")
		if not bRoot then return nil end

		local bLook = bRoot.CFrame.LookVector
		local flatLook = Vector3.new(bLook.X, 0, bLook.Z)
		if flatLook.Magnitude < 0.05 then
			flatLook = Vector3.new(0, 0, -1)
		else
			flatLook = flatLook.Unit
		end

		local bPos = bRoot.Position
		local offsetDist = math.clamp((playerReach or 8.0) * 0.65, 5.5, 14.0)
		local behindPos = bPos - (flatLook * offsetDist)
		return behindPos
	end

	local function isPlayerBehindBoss(bossModel, playerPos)
		if not bossModel or not playerPos then return false, 0 end
		local bRoot = bossModel:FindFirstChild("HumanoidRootPart") or bossModel.PrimaryPart or bossModel:FindFirstChildWhichIsA("BasePart")
		if not bRoot then return false, 0 end

		local bLook = bRoot.CFrame.LookVector
		local flatLook = Vector3.new(bLook.X, 0, bLook.Z)
		if flatLook.Magnitude < 0.05 then return false, 0 end
		flatLook = flatLook.Unit

		local bPos = bRoot.Position
		local toPlayer = Vector3.new(playerPos.X - bPos.X, 0, playerPos.Z - bPos.Z)
		if toPlayer.Magnitude < 0.5 then return false, 0 end
		toPlayer = toPlayer.Unit

		local dot = toPlayer:Dot(flatLook)
		return dot < -0.35, dot
	end

	local function isAreaSafeFromMonsters(centerPos, radius, dStep)
		if not centerPos then return true end
		radius = radius or 50
		dStep = dStep or tonumber(workspace:GetAttribute("DungeonStep")) or 1

		local candidates = {}
		local hw = workspace:FindFirstChild("Halloween")
		local mFolder = (hw and hw:FindFirstChild("Monsters")) or workspace:FindFirstChild("Monsters")

		if mFolder then
			for _, m in ipairs(mFolder:GetChildren()) do
				if m:IsA("Model") and m.Parent and m:GetAttribute("IsDummy") ~= true then
					local hum = m:FindFirstChildOfClass("Humanoid")
					local hp = tonumber(m:GetAttribute("HP")) or (hum and hum.Health) or 0
					if hp > 0 then
						table.insert(candidates, m)
					end
				end
			end
		end

		for _, m in ipairs(CollectionService:GetTagged("Monster")) do
			if m:IsA("Model") and m.Parent and m:GetAttribute("IsDummy") ~= true and not table.find(candidates, m) then
				local hum = m:FindFirstChildOfClass("Humanoid")
				local hp = tonumber(m:GetAttribute("HP")) or (hum and hum.Health) or 0
				if hp > 0 then
					table.insert(candidates, m)
				end
			end
		end

		for _, m in ipairs(candidates) do
			local mPos = m:GetPivot().Position
			if (mPos - centerPos).Magnitude <= radius then
				-- ต้องเป็นมอนสเตอร์ที่เข้าถึงได้จริง (ไม่ถูกประตูกั้น)
				if isTargetReachable(centerPos, mPos, dStep) then
					return false
				end
			end
		end
		return true
	end

	-- v9.83: ค้นกล่องลับทั้งดัน (เดิมแค่ 90 studs ⇒ กล่องที่เดินไม่ผ่านใกล้ ๆ ไม่เคยถูกเลือก)
	-- กล่องลับมี 4 ใบ อยู่ที่ Spawns.SecretChestSpot (probe จริง 05/11/2026) · บาเรีย/ประตูกั้นอยู่ = ข้าม (isTargetReachable)
	-- อยู่ในห้องบอสแล้ว (Step 4 · X >= -4090) ไม่ย้อนออกไปเปิดกล่องข้างนอก ⇒ ประตูบอสรอให้เปิดกล่องทางเดินครบก่อน (ข้อ 3.5)
	local CHEST_SEEK_RADIUS = 2000
	local function findNearestUnopenedChest(myPos, maxRadius, dStep)
		local hw = workspace:FindFirstChild("Halloween")
		if not hw then return nil, nil, nil end
		maxRadius = maxRadius or CHEST_SEEK_RADIUS
		dStep = dStep or tonumber(workspace:GetAttribute("DungeonStep")) or 1
		local inBossRoom = dStep >= 4 and myPos.X >= -4090
		local bestChest, bestPrompt, minD = nil, nil, maxRadius
		for _, ch in ipairs(hw:GetChildren()) do
			if ch.Name == "SecretChest" and not openedChests[ch] and ch:GetAttribute("LidOpen") ~= true then
				local prompt = ch:FindFirstChildWhichIsA("ProximityPrompt", true)
				if prompt and prompt.Enabled then
					local cPos = ch:GetPivot().Position
					local dist = (cPos - myPos).Magnitude
					if dist < minD and not (inBossRoom and cPos.X < -4090) then
						-- ต้องเป็นกล่องที่เดินไปถึงได้ ไม่ติดบาเรีย
						if isTargetReachable(myPos, cPos, dStep) then
							minD = dist
							bestChest = ch
							bestPrompt = prompt
						end
					end
				end
			end
		end
		return bestChest, bestPrompt, minD
	end

	local function findBestDungeonMonster(myPos, dStep)
		local candidates = {}
		local hw = workspace:FindFirstChild("Halloween")
		local mFolder = (hw and hw:FindFirstChild("Monsters")) or workspace:FindFirstChild("Monsters")

		if mFolder then
			for _, m in ipairs(mFolder:GetChildren()) do
				if m:IsA("Model") and m.Parent then
					local hum = m:FindFirstChildOfClass("Humanoid")
					local hp = tonumber(m:GetAttribute("HP")) or (hum and hum.Health) or 0
					if hp > 0 and not m:GetAttribute("AnimDead") and m:GetAttribute("IsDummy") ~= true then
						table.insert(candidates, m)
					end
				end
			end
		end

		for _, m in ipairs(CollectionService:GetTagged("Monster")) do
			if m:IsA("Model") and m.Parent and not table.find(candidates, m) then
				local hum = m:FindFirstChildOfClass("Humanoid")
				local hp = tonumber(m:GetAttribute("HP")) or (hum and hum.Health) or 0
				-- มอนที่ Auto Play ตีอยู่แต่เลือดไม่ลด 10 วิ ถูก STALL.update ตั้ง IsDummy ⇒ ไม่นับ ⇒ เหลือแต่ตัวแบบนี้ = "ไม่มีมอน"
				if hp > 0 and not m:GetAttribute("AnimDead") and m:GetAttribute("IsDummy") ~= true then
					table.insert(candidates, m)
				end
			end
		end

		if #candidates == 0 then return nil, nil, false, false, false, false end

		-- ★ ตรวจสอบว่ามีเสาพิธีกรรม (Ritual Pillars) ที่มีชีวิตอยู่ในห้องบอสหรือไม่
		local hasActivePillars = false
		for _, m in ipairs(candidates) do
			local mId = tostring(m:GetAttribute("MonsterId") or ""):lower()
			local nLower = m.Name:lower()
			if mId == "dgn_ritual_pillar" or nLower:find("ritual pillar") or (nLower:find("pillar") and not nLower:find("warp") and not nLower:find("spot")) then
				local hum = m:FindFirstChildOfClass("Humanoid")
				local hp = tonumber(m:GetAttribute("HP")) or (hum and hum.Health) or 0
				if hp > 0 and not m:GetAttribute("AnimDead") then
					hasActivePillars = true
					break
				end
			end
		end

		-- ★ v10.05 ตรวจสอบว่ามี Mini Boss และลูกน้อง (Minions) อยู่รอบตัว Mini Boss หรือไม่ (เช่น Potion Witch ดันเจี้ยน Halloween)
		local activeMiniBossPos = nil
		local hasActiveMiniBoss = false
		for _, m in ipairs(candidates) do
			local isMini = m:GetAttribute("IsMiniBoss") == true or m.Name:lower():find("witch")
			if isMini then
				local hum = m:FindFirstChildOfClass("Humanoid")
				local hp = tonumber(m:GetAttribute("HP")) or (hum and hum.Health) or 0
				if hp > 0 and not m:GetAttribute("AnimDead") then
					hasActiveMiniBoss = true
					activeMiniBossPos = m:GetPivot().Position
					break
				end
			end
		end

		local hasActiveMinionsNearMini = false
		if hasActiveMiniBoss and activeMiniBossPos then
			for _, m in ipairs(candidates) do
				local isMini = m:GetAttribute("IsMiniBoss") == true or m.Name:lower():find("witch")
				local isBoss = m:GetAttribute("IsBoss") == true or m.Name:lower():find("king") or m.Name:lower():find("boss")
				local mId = tostring(m:GetAttribute("MonsterId") or ""):lower()
				local nLower = m.Name:lower()
				local isPillar = (mId == "dgn_ritual_pillar") or nLower:find("ritual pillar") or (nLower:find("pillar") and not nLower:find("warp") and not nLower:find("spot"))
				if not isMini and not isBoss and not isPillar then
					local mDistToMini = (m:GetPivot().Position - activeMiniBossPos).Magnitude
					if mDistToMini <= 45.0 then
						hasActiveMinionsNearMini = true
						break
					end
				end
			end
		end

		local myUserId = LocalPlayer.UserId
		local ranked = {}
		for _, m in ipairs(candidates) do
			local mPos = m:GetPivot().Position
			-- คัดกรองความสามารถในการเข้าถึง: ต้องเข้าถึงได้ ไม่ถูกบาเรียขวาง
			if isTargetReachable(myPos, mPos, dStep) then
				local dist = (mPos - myPos).Magnitude
				local nameLower = m.Name:lower()
				local mId = tostring(m:GetAttribute("MonsterId") or ""):lower()
				local isPillar = (mId == "dgn_ritual_pillar") or nameLower:find("ritual pillar") or (nameLower:find("pillar") and not nameLower:find("warp") and not nameLower:find("spot"))
				local isImmuneShield = (m:GetAttribute("SealShield") == true)
				local isBoss = m:GetAttribute("IsBoss") == true or nameLower:find("king") or nameLower:find("boss")
				local isMini = m:GetAttribute("IsMiniBoss") == true or nameLower:find("witch")
				local isAggroOnMe = (m:GetAttribute("ThreatUserId") == myUserId)
				local isImmediateProximity = (dist <= 16.0)
				local isMinionOfMini = false
				if hasActiveMiniBoss and activeMiniBossPos and not isMini and not isBoss and not isPillar then
					local distToMini = (mPos - activeMiniBossPos).Magnitude
					if distToMini <= 45.0 then
						isMinionOfMini = true
					end
				end

				local weight = 100

				if isImmuneShield then
					-- มอนสเตอร์หรือบอสที่ติดบาเรียอมตะ SealShield: ไม่สามารถทำดาเมจได้เด็ดขาด ปรับความสำคัญต่ำสุด!
					weight = 999
				elseif hasActiveMiniBoss and hasActiveMinionsNearMini then
					-- ★ v10.05 Halloween Mini Boss Adds Priority:
					-- หากมี Mini Boss อยู่และมีลูกน้องอัญเชิญมารุมรอบตัว Mini Boss (<= 45 studs)
					-- ให้ลูกน้องรอบตัวได้รับ Priority สูงสุด เพื่อกำจัดลูกน้องก่อน ไม่ให้ผู้เล่นโดนรุมตีตาย!
					if isMini then
						weight = 20 -- ลด Priority มินิบอสลงชั่วคราว ให้เคลียร์ลูกน้องก่อน (แม้จะประชิดตัวหรือมี Aggro ก็ตาม!)
					elseif isMinionOfMini or isImmediateProximity or isAggroOnMe then
						if isImmediateProximity or isAggroOnMe then
							weight = 0 -- ลูกน้องที่ประชิดตัวเราหรือติด Aggro ต้องตายก่อนเป็นอันดับแรก
						else
							weight = 1 -- ลูกน้องรอบตัวมินิบอสตัวอื่นๆ ในระยะ
						end
					else
						weight = 50
					end
				elseif (isImmediateProximity or isAggroOnMe) then
					-- ★ Immediate Threat Override: หากมอนสเตอร์อยู่ในระยะประชิดตัว (<= 16 studs)
					-- หรือกำลังล็อกเป้าโจมตีเรา (ThreatUserId == myUserId)
					weight = 0
				elseif dStep >= 4 then
					if myPos.X < -4090 then
						-- อยู่นอกห้องบอส (ในทางเดิน): มอนสเตอร์ในทางเดินต้องได้ความสำคัญสูงสุด!
						if mPos.X < -4090 then
							if isMini then
								weight = 1
							else
								weight = 2
							end
						else
							-- บอสใหญ่หรือมอนในห้องบอส ได้ความสำคัญต่ำสุด เพื่อไม่ให้บอทเดินข้ามมอนทางเดินไปหา
							weight = 100
						end
					else
						-- อยู่ในห้องบอสแล้ว (X >= -4090):
						if hasActivePillars then
							-- ★ Ritual Pillar Priority: หากยังมีเสาพิธีกรรมอยู่ในห้อง เสาทุกต้นต้องถูกทำลายก่อน 100%!
							if isPillar then
								weight = 1 -- เสาพิธีกรรมได้รับ Priority 1 สูงสุดเหนือกว่าบอส
							else
								weight = 100 -- บอสหรือมอนอื่นได้รับความสำคัญต่ำ
							end
						else
							-- ไม่มีเสาพิธีกรรมแล้ว: โจมตีบอสใหญ่ตามปกติ
							if isBoss then
								weight = 1
							elseif isMini then
								weight = 2
							else
								weight = 10
							end
						end
					end
				elseif dStep == 3 then
					if isMini then
						weight = 1
					else
						weight = 10
					end
				else
					weight = 10
				end

				table.insert(ranked, {
					model = m,
					dist = dist,
					weight = weight,
					isPriority = ((isBoss == true or isMini == true) and not isPillar) == true,
					isImmediate = ((isImmediateProximity or isAggroOnMe) and not isImmuneShield) == true,
					isPillar = (isPillar == true),
					isMinionPriority = (hasActiveMiniBoss and hasActiveMinionsNearMini and (isMinionOfMini or isImmediateProximity or isAggroOnMe) and not isMini and not isBoss and not isPillar) == true
				})
			end
		end

		if #ranked == 0 then return nil, nil, false, false, false, false end

		table.sort(ranked, function(a, b)
			if a.weight ~= b.weight then
				return a.weight < b.weight
			end
			return a.dist < b.dist
		end)

		local best = ranked[1]
		return best.model, best.dist, best.isPriority, best.isImmediate, best.isPillar, best.isMinionPriority
	end

	task.spawn(function()
		local lastPatrolTime = 0
		local visitedSpots = {}
		local lastStep = nil
		local lastStuckPos = nil
		local stuckAccumTime = 0
		local lastStuckSampleTime = os.clock()

		while HUB.Alive and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN do
			task.wait(0.35)
			if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then break end

			if not HUB.Config.autoPlayDungeon then
				-- ปิด Auto Play Dungeon ⇒ คืนมอนที่เลิกล็อคไว้ ให้ผู้เล่น/Auto ของเกมตีได้ตามปกติ
				if next(STALL.marked) then STALL.clearAll() end
				task.wait(1.5)
				continue
			end

			if not (HUB.IsDungeonPlace and HUB.IsDungeonPlace()) then
				visitedSpots = {}
				lastStep = nil
				openedChests = {}
				STALL.model = nil
				lastStuckPos = nil
				stuckAccumTime = 0
				HUB.LastReplayState = nil
				HUB.LastDungeonSummary = nil
				HUB.LastDungeonReward = nil
				task.wait(2.0)
				continue
			end

			HUB.EnsureDungeonListeners()

			local currentDungeonId = workspace:GetAttribute("DungeonId")
			-- หากเป็น Gold Dungeon ให้ปล่อยให้ Gold Worker ทำงานเฉพาะทาง
			if currentDungeonId == "gold" or workspace:FindFirstChild("GoldDungeon") then
				visitedSpots = {}
				lastStep = nil
				task.wait(1.5)
				continue
			end

			local char = LocalPlayer.Character
			local root = char and char:FindFirstChild("HumanoidRootPart")
			local hum = char and char:FindFirstChildOfClass("Humanoid")
			if not root or not hum or hum.Health <= 0 then
				visitedSpots = {}
				task.wait(1.0)
				continue
			end

			-- 0. ดันเจี้ยนยังไม่เริ่ม (ยังไม่ running หรือมอนกองแรกยังไม่เกิด): ยืนรอ ไม่เปิด Auto Play ไม่เดิน ไม่ล็อคเป้า
			if not HUB.IsDungeonStarted() then
				if HUB.IsGameAutoActive() then HUB.DisableGameAutoPlay() end
				hum:Move(Vector3.zero, false)
				if HUB.UI and HUB.UI.DungeonStatusLabel then
					HUB.UI.DungeonStatusLabel.Text = "สถานะ: รอดันเจี้ยนเริ่ม (รอมอนกองแรกเกิด)... ⏳"
				end
				task.wait(0.3)
				continue
			end

			-- HomeWarp Guard: ถ้ากำลังร่าย HomeWarp ให้หยุดพักการทำงานของ Dungeon Worker และงดเปิด Auto Play ชั่วคราว 100%
			if HUB.IsHomeWarpActive and HUB.IsHomeWarpActive() then
				task.wait(0.2)
				continue
			end

			-- 1. ตรวจสอบและสั่งเปิด Auto Play ของเกมอัตโนมัติ
			if not HUB.IsGameAutoActive() then
				HUB.EnsureGameAutoActive(3, 0.25)
			end

			local dState = workspace:GetAttribute("DungeonState")
			if dState ~= "cleared" then
				HUB.ResetDungeonAfterClearState()
			end
			local dStep = tonumber(workspace:GetAttribute("DungeonStep")) or 1
			if dStep ~= lastStep then
				lastStep = dStep
				visitedSpots = {}
			end

			-- 1.5 เลิกล็อคมอนทั่วไปที่ตีแล้วเลือดไม่ลดเลย 10 วิ (มอนในกำแพง) — v9.78
			if dState ~= "cleared" then
				local unlockedName = STALL.update(root.Position)
				if unlockedName then
					if HUB.UI and HUB.UI.DungeonStatusLabel then
						HUB.UI.DungeonStatusLabel.Text = string.format("สถานะ: เลิกล็อค %s (ตี %d วิ เลือดไม่ลด) → หาเป้าใหม่ 🚫", unlockedName, STALL.seconds)
					end
					task.wait(0.35)
					continue
				end
			end

			-- 2. เมื่อเคลียร์ดันเจี้ยนสำเร็จ (State == 'cleared'): เปิดกล่องจบ → รอสัตว์เลี้ยงเก็บของ → ค่อยทำ action หลังจบ (Replay / Leave / รอ)
			if dState == "cleared" then
				HUB.EnsureDungeonListeners()
				local afterClear = HUB.Config.dungeonAfterClear or "wait"
				local ac = HUB.EnsureAfterClearState()
				local remaining = HUB.GetReplayRemaining()
				-- เวลาที่เหลือก่อนเกมส่งกลับเมือง (ถ้าไม่มี DungeonReturnAt ใช้ 60 วิจากตอนเคลียร์)
				local timeLeft = workspace:GetAttribute("DungeonReturnAt") ~= nil and remaining or (60 - (os.clock() - ac.startedAt))
				-- โอกาสสุดท้าย: ใกล้ถูกส่งกลับแล้ว กล่องที่ยังไม่เปิดจะหายอยู่ดี ⇒ เลิกรอแล้วทำ action
				local lastChance = timeLeft <= HUB.REPLAY_MIN_REMAINING + 1.5
				local CHEST_SPAWN_GRACE = 8
				local graceOver = (os.clock() - ac.startedAt) >= CHEST_SPAWN_GRACE
				local statusTxt = nil
				local popPre = nil
				if afterClear == "replay" then
					popPre = HUB.GetReplayPopup()
				end

				-- ตัวช่วย: มีของที่ตกอยู่ใกล้จุดนี้หรือไม่ (สัตว์เลี้ยงจะเก็บของจากจุดเหล่านี้)
				local function lootNearby(pos, radius)
					local drops = workspace:FindFirstChild("Drops")
					if not drops then return false end
					for _, d in ipairs(drops:GetChildren()) do
						local p = nil
						if d:IsA("BasePart") then
							p = d.Position
						elseif d:IsA("Model") then
							p = d:GetPivot().Position
						end
						if p and (p - pos).Magnitude <= radius then
							return true
						end
					end
					return false
				end

				-- B) เปิดกล่องจบดันเจี้ยนของตัวเองก่อนทุกอย่าง (BossChest_<UserId> เท่านั้น) — ข้ามทันทีถ้า ReplayPop เปิดแล้ว
				local chestFinished = true
				if HUB.Config.dungeonAutoExitChest ~= false and popPre == nil then
					local chest = findExitChestOf(LocalPlayer.UserId)
					if not chest then
						-- ยังไม่เห็นกล่อง: รอให้โผล่/โหลดถึงก่อน · พ้นช่วงรอแล้วยังไม่มี = รอบนี้ไม่ได้รับกล่อง
						chestFinished = graceOver
					elseif not isExitChestOpened(chest) then
						chestFinished = false
						local cPos = chest:GetPivot().Position
						local prompt = chest:FindFirstChildWhichIsA("ProximityPrompt", true)
						local promptPart = prompt and prompt.Parent
						if promptPart and promptPart:IsA("BasePart") then cPos = promptPart.Position end
						local dist = (cPos - root.Position).Magnitude
						-- บอสตายจบดันจริง (DungeonState = cleared + กล่องจบดันของเราโผล่แล้ว) ⇒ หยุดการเดินที่ค้าง 1 ครั้ง
						-- แล้วเดินไปกล่องทันที · ระหว่างดันไม่มีจุดไหนเรียก CancelNavigation
						if dist > 6.0 and not ac.navCancelled then
							ac.navCancelled = true
							if HUB.Navigating then HUB.CancelNavigation() end
						end
						if dist > 6.0 then
							if not HUB.Navigating then
								HUB.NavigatePath(cPos, {
									stopDistance = 5.0,
									timeout = 15.0,
									sprint = true,
									emulatePlayerMove = true,
									shouldAbort = function()
										local curAfterClear = HUB.Config.dungeonAfterClear or "wait"
										return not HUB.Alive or not HUB.Config.autoPlayDungeon
											or workspace:GetAttribute("DungeonState") ~= "cleared"
											or not chest.Parent or isExitChestOpened(chest)
											or (curAfterClear == "replay" and HUB.GetReplayPopup() ~= nil)
											or (workspace:GetAttribute("DungeonReturnAt") ~= nil and HUB.GetReplayRemaining() <= HUB.REPLAY_MIN_REMAINING + 1.5)
											or not (HUB.IsDungeonPlace and HUB.IsDungeonPlace())
									end
								})
							end
						elseif prompt and prompt.Enabled and os.clock() - ac.lastChestTrigger >= 1.0 then
							-- กดซ้ำทุก 1 วิจนกว่ากล่องจะเปิดจริง (LidOpen) — ไม่ใช้ตัวจับเวลาแทนผลจริง
							ac.lastChestTrigger = os.clock()
							triggerPromptSafe(prompt)
						end
					end
				end
				if lastChance then chestFinished = true end

				local popNow = HUB.GetReplayPopup()
				local replayImmediate = (afterClear == "replay") and (popNow ~= nil)

				-- C) รอให้สัตว์เลี้ยงเก็บของที่ตกหลังเปิดกล่องเสร็จ (หยุดเมื่อไม่มีของใกล้ตัว หรือครบ 8 วิ; ข้ามทันทีเมื่อ ReplayPop เปิด)
				local petFinished = false
				if chestFinished and not replayImmediate then
					ac.chestDoneAt = ac.chestDoneAt or os.clock()
					petFinished = lastChance or (not lootNearby(root.Position, 45)) or (os.clock() - ac.chestDoneAt >= 8)
				end
				if petFinished and not ac.petFinishedAt then
					ac.petFinishedAt = os.clock()
				end

				-- ระหว่างยังเปิดกล่อง/รอสัตว์เลี้ยง ห้ามให้ Auto Play พาวิ่งไปไหน (ปล่อยทันทีเมื่อ ReplayPop เปิด)
				HUB.DungeonClearHold = not (petFinished or replayImmediate)
				if HUB.DungeonClearHold and HUB.IsGameAutoActive() then
					HUB.DisableGameAutoPlay()
				end

				-- C2) ลงเป็นปาร์ตี้: รอเพื่อนเปิดกล่องเฉพาะเมื่อป๊อปอัป Replay ยังไม่เปิด และจำกัดเวลารอไม่ให้เลยโหวต 15 วิ
				local partyPending = {}
				local canWaitParty = (not replayImmediate)
					and petFinished
					and (not lastChance)
					and (popNow == nil)
					and (timeLeft > 22)
					and ((os.clock() - (ac.petFinishedAt or os.clock())) < 12)
				if canWaitParty then
					partyPending = getPartyChestPending(graceOver, HUB.Config.dungeonAutoExitChest == false)
				end

				-- D) action หลังจบดัน: ทำทันทีเมื่อ ReplayPop เปิดแล้ว (โหมด replay) หรือเมื่อเปิดกล่องและเก็บของเสร็จแล้ว
				if (not replayImmediate) and petFinished and #partyPending > 0 then
					statusTxt = string.format("สถานะ: รอเพื่อนเปิดกล่องจบดัน (%s) · เหลือ %d วิ 🎁", table.concat(partyPending, ", "), math.max(0, math.floor(timeLeft)))
				elseif replayImmediate or petFinished then
					statusTxt = HUB.ExecuteAfterClearAction(workspace:GetAttribute("DungeonId"), {
						pop = popNow or HUB.GetReplayPopup(),
						remaining = remaining,
					})
				elseif not chestFinished then
					statusTxt = "สถานะ: กำลังเปิดกล่องจบดันเจี้ยน... 🎁"
				else
					statusTxt = "สถานะ: รอสัตว์เลี้ยงเก็บของที่ตกอยู่ก่อนทำ action 🐾"
				end

				if HUB.UI and HUB.UI.DungeonStatusLabel and statusTxt then
					HUB.UI.DungeonStatusLabel.Text = statusTxt
				end
				continue
			end

			-- 2.8 จุดเทียนมินิเกมบอส (Brazier Sprint Engine v9.66) — ลำดับความสำคัญสูงสุดระหว่างดันเจี้ยน เมื่อมีเทียนให้จุด
			local candleOn = (HUB.Config.dungeonLightCandles ~= false) and (dStep >= 4)
			if candleOn and #getBrazierTargets(root.Position) > 0 then
				HUB.BrazierPriority = true
				local okBz, errBz = pcall(runBrazierSession, root, hum)
				HUB.BrazierPriority = false
				HUB.BrazierSprintHold = false
				if not okBz then
					HUB.LightingCandle = false
					setSprinting(false)
					warn("[Hunting Together] จุดเทียนบอสผิดพลาด: " .. tostring(errBz))
				end
				continue
			end
			HUB.LightingCandle = false

			-- 3. ตรวจจับหัวกะโหลกบอสเสก/ดรอป (Priority 1 สูงสุด)
			if HUB.Config.dungeonCollectSkulls ~= false then
				local skull = findActiveBossSkull()
				if skull and skull.instance and skull.position then
					HUB.CollectingSkull = true
					HUB.ActiveSkullPos = skull.position

					local prompt = skull.prompt or skull.instance:FindFirstChildWhichIsA("ProximityPrompt", true)
					local dist = (skull.position - root.Position).Magnitude
					local actDist = prompt and (prompt.MaxActivationDistance - 0.5) or 7.5

					if dist <= actDist then
						-- ถึงระยะเตะ/กดแล้ว
						if hum then hum:Move(Vector3.zero, false) end
						if prompt then
							triggerPromptSafe(prompt)
						end
						HUB.Stats.skullsCollected = (HUB.Stats.skullsCollected or 0) + 1
						HUB.CollectingSkull = false
						HUB.ActiveSkullPos = nil
						task.wait(0.25)
					else
						-- ยังไม่ถึงระยะ: สั่งวิ่งตรงเข้าหากะโหลกทันที (Fallback รองรับกรณีไม่ได้เปิด Auto Dodge)
						if not HUB.Navigating and not HUB.Dodging then
							if hum then
								local dir = Vector3.new(skull.position.X - root.Position.X, 0, skull.position.Z - root.Position.Z)
								if dir.Magnitude > 0.1 then
									hum:Move(dir.Unit, false)
								end
							end
						end
						if HUB.UI and HUB.UI.DungeonStatusLabel then
							HUB.UI.DungeonStatusLabel.Text = string.format("สถานะ: วิ่งไปเตะหัวกะโหลกบอส (%d studs)...", math.floor(dist))
						end
					end
					continue
				else
					HUB.CollectingSkull = false
					HUB.ActiveSkullPos = nil
				end
			else
				HUB.CollectingSkull = false
				HUB.ActiveSkullPos = nil
			end

			-- 3.5 ตรวจสอบและเปิดประตูห้องบอสอัตโนมัติ (เมื่อ Step >= 4)
			if dStep >= 4 then
				local bossDoor = getDungeonBossDoor()
				local doorFront = Vector3.new(-4112, 60, -260) -- จุดยืนหน้าประตูด้านนอก
				local bossRoomEntry = Vector3.new(-4040, 60, -260) -- จุดเป้าหมายใจกลางห้องบอส

				-- ถ้าผู้เล่นยังอยู่นอกห้องบอส (X < -4090)
				if root.Position.X < -4090 then
					-- ★ Safe Corridor Protocol: ตรวจสอบว่ายังมีมอนสเตอร์ในทางเดินหรือไม่
					-- หากยังมีมอนสเตอร์ในทางเดิน ห้ามเดินไปเปิดประตู และห้ามวิ่งเข้าห้องบอสเด็ดขาด!
					-- ปล่อยให้ตกไปที่ Section 4 เพื่อกำจัดมอนสเตอร์ทางเดินให้ปลอดภัย 100% ก่อน
					-- v9.83: ยังมีกล่องลับในทางเดินที่ไปถึงได้ ⇒ ยังไม่ไปประตู ให้ข้อ 4.5 พาไปเปิดก่อน
					-- (เดิมข้อนี้ทำก่อนข้อ 4.5 ⇒ ทางเดินโล่งเมื่อไรก็เข้าห้องบอสทันที กล่องหน้าประตูถูกทิ้ง · เจอจริง 05/11/2026 กล่องที่ -4174,-296)
					local isPartyFollowing = (LocalPlayer:GetAttribute("LumiFollowUserId") ~= nil) or (HUB.FollowTargetUserId ~= nil and not HUB.UserManuallyStoppedFollow)
					local chestFirst = false
					if HUB.Config.dungeonOpenChests ~= false then
						local cc = findNearestUnopenedChest(root.Position, CHEST_SEEK_RADIUS, dStep)
						chestFirst = cc ~= nil and cc:GetPivot().Position.X < -4090
					end
					if not chestFirst and not hasCorridorMonsters(root.Position) then
						local closed = bossDoor and isBossDoorClosed(bossDoor)
						if closed then
							local distToDoor = (doorFront - root.Position).Magnitude
							if distToDoor > 6.0 then
								if not isPartyFollowing and not HUB.Navigating and not HUB.Dodging then
									if HUB.UI and HUB.UI.DungeonStatusLabel then
										HUB.UI.DungeonStatusLabel.Text = "สถานะ: ทางเดินปลอดภัยแล้ว กำลังเดินไปเปิดประตูห้องบอส..."
									end
									task.spawn(function()
										HUB.NavigatePath(doorFront, {
											stopDistance = 4.0,
											timeout = 15.0,
											sprint = true,
											emulatePlayerMove = true,
											shouldAbort = function()
												if not HUB.Alive or not HUB.Config.autoPlayDungeon then return true end
												if not isBossDoorClosed(bossDoor) then return true end
												if not (HUB.IsDungeonPlace and HUB.IsDungeonPlace()) then return true end
												if hasCorridorMonsters(root.Position) then return true end
												return false
											end
										})
									end)
								end
								task.wait(0.5)
								continue
							else
								-- ถึงหน้าประตูแล้ว: ค้นหา Prompt และกดเปิด
								if hum then hum:Move(Vector3.zero, false) end
								if HUB.UI and HUB.UI.DungeonStatusLabel then
									HUB.UI.DungeonStatusLabel.Text = "สถานะ: กำลังเปิดประตูห้องบอส..."
								end
								local doorPrompt = findBossDoorPrompt(bossDoor)
								if doorPrompt then
									triggerPromptSafe(doorPrompt)
								else
									local slab = bossDoor:FindFirstChild("Slab")
									if slab then hum:MoveTo(slab.Position) end
								end
								task.wait(0.4)
								-- สั่งเดินเข้าห้องบอสหลังเปิดประตู (แต่ต้องไม่มีมอนทางเดิน และไม่ได้ Follow เพื่อนอยู่)
								if not isPartyFollowing and not HUB.Navigating and not hasCorridorMonsters(root.Position) then
									task.spawn(function()
										HUB.NavigatePath(bossRoomEntry, {
											stopDistance = 5.0,
											timeout = 10.0,
											sprint = true,
											emulatePlayerMove = true,
											shouldAbort = function()
												if hasCorridorMonsters(root.Position) then return true end
												return false
											end
										})
									end)
								end
								task.wait(0.5)
								continue
							end
						else
							-- ประตูเปิดแล้วและทางเดินปลอดภัย 100%: สั่งวิ่งทะลุเข้าห้องบอส! (ถ้าไม่ได้ Follow เพื่อนอยู่)
							if not isPartyFollowing and not HUB.Navigating and not HUB.Dodging then
								if HUB.UI and HUB.UI.DungeonStatusLabel then
									HUB.UI.DungeonStatusLabel.Text = "สถานะ: ทางเดินเคลียร์หมดแล้ว กำลังวิ่งเข้าห้องบอส..."
								end
								task.spawn(function()
									HUB.NavigatePath(bossRoomEntry, {
										stopDistance = 5.0,
										timeout = 10.0,
										sprint = true,
										emulatePlayerMove = true,
										shouldAbort = function()
											if hasCorridorMonsters(root.Position) then return true end
											return false
										end
									})
								end)
							end
							task.wait(0.5)
							continue
						end
					end
				end
				-- ถ้า root.Position.X >= -4090 หรือยังมีมอนสเตอร์ในทางเดิน: ให้ไหลลงไปต่อสู้ใน Section 4!
			end

			-- 4. ตรวจสอบมอนสเตอร์มีชีวิตในดันเจี้ยน (Live Monster Tracking & Universal Target Lock)
			local targetMob, mobDist, isPriorityTarget, isImmediateTarget, isPillarTarget, isMinionPriorityTarget = findBestDungeonMonster(root.Position, dStep)
			if targetMob and mobDist then
				-- ★ Universal Target Lock: ยิง LumiLockTarget และตั้ง CurrentTarget ให้มอนสเตอร์ทุกตัวเสมอ (0 ms)
				-- สิ่งนี้จะปลุก CombatClient (u2995 = true) ทันที ข้ามคูลดาวน์ 1.5s ของเกม ทำให้ตัวละครโจมตีทันทีไม่ยืนนิ่ง
				-- v10.05 แก้ไข: LumiLockTarget และ CurrentTarget อยู่ใต้ LocalPlayer (ไม่ใช่ Character)
				local charNow = LocalPlayer.Character
				local lumiLock = LocalPlayer:FindFirstChild("LumiLockTarget") or (charNow and charNow:FindFirstChild("LumiLockTarget"))
				if lumiLock and lumiLock:IsA("BindableEvent") then
					pcall(function() lumiLock:Fire(targetMob) end)
				end
				local ct = LocalPlayer:FindFirstChild("CurrentTarget") or (charNow and charNow:FindFirstChild("CurrentTarget"))
				if ct and ct:IsA("ObjectValue") then
					pcall(function() ct.Value = targetMob end)
				end

				-- ★ Zero-Wrestle Combat Handoff:
				-- เมื่อมอนสเตอร์/เสาพิธีกรรม/บอส อยู่ในระยะต่อสู้ (<= 25 studs) หรือเป็นภัยคุกคามประชิดตัว:
				-- HUB จะไม่แย่งการเดินหรือขัดขวาง Auto Play ของเกมโดยเด็ดขาด!
				-- ปล่อยให้ CombatClient ควบคุมการเคลื่อนที่, เดินเข้าหา, เล็งทิศทาง, ฟันคอมโบ และใช้สกิล 100%
				if mobDist <= 25.0 or isImmediateTarget then
					if HUB.Navigating then
						HUB.Navigating = false
					end
					if HUB.UI and HUB.UI.DungeonStatusLabel then
						local kindText = isPillarTarget and "มอบให้ Auto Play ทำลายเสาพิธีกรรม" or (isMinionPriorityTarget and "กำจัดลูกน้องรอบตัวมินิบอสก่อน" or (isPriorityTarget and "มอบให้ Auto Play จัดการบอส" or "มอบให้ Auto Play ต่อสู้"))
						local icon = isPillarTarget and "⚡🏛️" or (isMinionPriorityTarget and "🛡️⚔️" or "🔥⚔️")
						HUB.UI.DungeonStatusLabel.Text = string.format("สถานะ: %s (%s, %d studs)... %s", kindText, targetMob.Name, math.floor(mobDist), icon)
					end
					task.wait(0.25)
					continue
				end
			end

			-- 4.5 ตรวจสอบและเปิดกล่องลับตามทาง (Pathway Secret Chests)
			-- HUB จะเข้าควบคุมการเดินก็ต่อเมื่อเจอกล่อง และพื้นที่รอบตัวปลอดภัย (ไม่มีมอนสเตอร์ประชิด <= 25 studs)
			if (HUB.Config.dungeonOpenChests ~= false) and isAreaSafeFromMonsters(root.Position, 25, dStep) then
				local sChest, sPrompt, cDist = findNearestUnopenedChest(root.Position, CHEST_SEEK_RADIUS, dStep)
				if sChest and sPrompt then
					local cPos = sChest:GetPivot().Position
					-- ตรวจสอบว่าบริเวณรอบกล่องปลอดภัย ไม่มีมอนสเตอร์เฝ้าอยู่
					if isAreaSafeFromMonsters(cPos, 25, dStep) then
						-- v9.83: นับเวลาที่พยายามไปเปิดกล่องนี้จริง (ช่วงไปสู้มอนไม่นับ) · เกิน 45 วิยังเปิดไม่ได้ ⇒ ข้าม
						-- กันประตูบอสรอกล่องที่ไปไม่ถึง/กดไม่ติดตลอดกาล (ข้อ 3.5 รอกล่องทางเดินก่อนเปิดประตู)
						local seekNow = os.clock()
						local sk = chestSeek[sChest]
						if not sk then
							sk = { t = 0, last = seekNow }
							chestSeek[sChest] = sk
						end
						if seekNow - sk.last < 1.5 then sk.t = sk.t + (seekNow - sk.last) end
						sk.last = seekNow
						if sk.t >= 45 then
							openedChests[sChest] = true
							warn(string.format("[Hunting Together] ข้ามกล่องลับที่ (%d, %d) — พยายามไปเปิด 45 วิแล้วไม่สำเร็จ", cPos.X, cPos.Z))
							if HUB.UI and HUB.UI.DungeonStatusLabel then
								HUB.UI.DungeonStatusLabel.Text = "สถานะ: ข้ามกล่องลับที่ไปเปิดไม่ได้ 45 วิ → ทำต่อ ⏭️"
							end
							task.wait(0.35)
							continue
						end
						if cDist > 5.0 then
							if not isPartyFollowing and not HUB.Navigating and not HUB.Dodging then
								if HUB.UI and HUB.UI.DungeonStatusLabel then
									HUB.UI.DungeonStatusLabel.Text = string.format("สถานะ: เดินไปเปิดกล่องลับตามทาง (%d studs)... 🎁", math.floor(cDist))
								end
								task.spawn(function()
									HUB.NavigatePath(cPos, {
										stopDistance = 4.0,
										timeout = 12.0,
										sprint = true,
										emulatePlayerMove = true,
										shouldAbort = function()
											if not HUB.Alive or not HUB.Config.autoPlayDungeon then return true end
											if openedChests[sChest] or sChest:GetAttribute("LidOpen") == true or not sPrompt.Enabled then return true end
											-- หากมีมอนสเตอร์เข้าประชิดตัวในระยะ <= 22 studs: ยกเลิกเดินไปกล่องทันทีเพื่อส่งมอบให้ Auto Play เข้าสู้!
											local mob, d, _, isImm = findBestDungeonMonster(root.Position, dStep)
											if isImm or (d and d <= 22.0) then return true end
											if HUB.CollectingSkull or HUB.Dodging or HUB.LightingCandle then return true end
											return false
										end
									})
								end)
							end
							task.wait(0.35)
							continue
						else
							-- ถึงกล่องแล้ว: ทำการเปิดกล่อง
							if hum then hum:Move(Vector3.zero, false) end
							if HUB.UI and HUB.UI.DungeonStatusLabel then
								HUB.UI.DungeonStatusLabel.Text = "สถานะ: กำลังเปิดกล่องลับ... 🎁"
							end
							triggerPromptSafe(sPrompt)
							task.wait(0.65)
							-- ★ Ground-Truth Verification: มาร์กสำเร็จเฉพาะเมื่อเซิร์ฟเวอร์เปิดฝากล่องจริงเท่านั้น
							if sChest:GetAttribute("LidOpen") == true or not sPrompt.Enabled then
								openedChests[sChest] = true
								if HUB.UI and HUB.UI.DungeonStatusLabel then
									HUB.UI.DungeonStatusLabel.Text = "สถานะ: เปิดกล่องลับสำเร็จ! กำลังเก็บสมบัติ... ✨"
								end
							end
							task.wait(0.4)
							continue
						end
					end
				end
			end

			-- 4.8 ตรวจสอบกรณี Auto Play เดินไปหามอนสเตอร์ พร้อมระบบ Real-time Stuck Detection
			if targetMob then
				local nowClock = os.clock()
				local dtStuck = nowClock - (lastStuckSampleTime or nowClock)
				lastStuckSampleTime = nowClock

				local isTryingToReach = (mobDist and mobDist > 14.0) or (hum.MoveDirection.Magnitude > 0.1)
				local movedDist = lastStuckPos and (Vector3.new(root.Position.X - lastStuckPos.X, 0, root.Position.Z - lastStuckPos.Z)).Magnitude or 10.0
				lastStuckPos = root.Position

				if isTryingToReach and movedDist < 0.6 and not HUB.Navigating and not HUB.Dodging then
					stuckAccumTime = stuckAccumTime + dtStuck
				else
					stuckAccumTime = math.max(0, stuckAccumTime - dtStuck * 2)
				end

				-- หากตัวละครเดินติดกำแพง/เสา/สิ่งกีดขวาง ต่อเนื่องเกิน 1.5 วินาที:
				-- ให้ระบบนำทางอัจฉริยะ HUB.NavigatePath เข้ามาช่วยพาเดินอ้อมสิ่งกีดขวางทันที!
				if stuckAccumTime >= 1.5 and not HUB.Navigating and not HUB.Dodging then
					stuckAccumTime = 0
					local tPivot = targetMob:GetPivot()
					local tPos = tPivot and tPivot.Position
					if tPos then
						if HUB.UI and HUB.UI.DungeonStatusLabel then
							HUB.UI.DungeonStatusLabel.Text = string.format("สถานะ: ตรวจพบเดินติดสิ่งกีดขวาง ⚠️ กำลังนำทางอัจฉริยะพาอ้อมไปหา %s... 🧭", targetMob.Name)
						end
						task.spawn(function()
							HUB.NavigatePath(tPos, {
								stopDistance = 12.0,
								timeout = 6.0,
								sprint = true,
								emulatePlayerMove = true,
								shouldAbort = function()
									if not HUB.Alive or not HUB.Config.autoPlayDungeon then return true end
									if not targetMob.Parent then return true end
									local r = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
									-- เมื่อเดินอ้อมพ้นมุมเลี้ยวจนเข้าใกล้เป้าหมายในระยะ 14 studs (เข้าสู่ระยะโจมตี)
									-- ให้ยกเลิกการนำทางเพื่อคืนการควบคุมให้ Auto Play ของเกมโจมตีต่อเนื่องทันที
									if r and (r.Position - tPos).Magnitude <= 14.0 then return true end
									if HUB.CollectingSkull or HUB.Dodging or HUB.LightingCandle then return true end
									if not (HUB.IsDungeonPlace and HUB.IsDungeonPlace()) then return true end
									return false
								end
							})
						end)
						task.wait(0.4)
						continue
					end
				end

				if HUB.UI and HUB.UI.DungeonStatusLabel then
					HUB.UI.DungeonStatusLabel.Text = string.format("สถานะ: ปล่อยให้ Auto Play เดินไปหา %s (%d studs)... 🎮", targetMob.Name, math.floor(mobDist or 0))
				end
				task.wait(0.3)
				continue
			else
				-- ไม่มี targetMob: อัปเดต sample pos และลดตัวนับ stuck
				lastStuckPos = root.Position
				stuckAccumTime = 0
				lastStuckSampleTime = os.clock()
			end

			-- 5. ไม่มีมอนให้สู้ (นับเฉพาะมอนที่ยังตีได้ · ตัวที่ตีไม่ได้เกิน 10 วิ ไม่นับ): เดินไปจุดเกิดมอนที่ใกล้ที่สุด (เฉพาะเมื่อไม่ได้ Follow เพื่อนอยู่)
			local isPartyFollowing = (LocalPlayer:GetAttribute("LumiFollowUserId") ~= nil) or (HUB.FollowTargetUserId ~= nil and not HUB.UserManuallyStoppedFollow)
			if isPartyFollowing then
				if HUB.UI and HUB.UI.DungeonStatusLabel then
					HUB.UI.DungeonStatusLabel.Text = "สถานะ: กำลังเดินตามเพื่อนในปาร์ตี้... 👥"
				end
				task.wait(0.35)
				continue
			elseif not HUB.Navigating and not HUB.Dodging and (tick() - lastPatrolTime >= 1.0) then
				local checkMob = findBestDungeonMonster(root.Position, dStep)
				if not checkMob then
					local myPosNow = root.Position
					local nextSpot = resolveNextDungeonSpot(dStep, visitedSpots, function(pos)
						return isTargetReachable(myPosNow, pos, dStep)
					end)
					if nextSpot then
						lastPatrolTime = tick()
						HUB.Stats.dungeonPatrols = (HUB.Stats.dungeonPatrols or 0) + 1
						if HUB.UI and HUB.UI.DungeonStatusLabel then
							HUB.UI.DungeonStatusLabel.Text = string.format("สถานะ: ไม่มีมอนที่ตีได้ → เดินไปจุดเกิดมอนที่ใกล้สุด (%s, %d studs)... 🧭", nextSpot.Name, math.floor((nextSpot.Position - root.Position).Magnitude))
						end

						task.spawn(function()
							local arrived = HUB.NavigatePath(nextSpot.Position, {
								stopDistance = 5.0,
								timeout = 15.0,
								sprint = true,
								emulatePlayerMove = true,
								shouldAbort = function()
									if not HUB.Alive or not HUB.Config.autoPlayDungeon then return true end
									-- v9.81: เจอมอนที่ตีได้ (ระยะไหนก็ได้) ⇒ หยุดเดินทันที ปล่อยให้ Auto Play ของเกมเดินไปหาเอง ไม่แย่งกันเดิน
									if findBestDungeonMonster(root.Position, dStep) then return true end
									if (HUB.Config.dungeonOpenChests ~= false) and isAreaSafeFromMonsters(root.Position, 25, dStep) then
										local ch, pr = findNearestUnopenedChest(root.Position, CHEST_SEEK_RADIUS, dStep)
										if ch and pr and isAreaSafeFromMonsters(ch:GetPivot().Position, 25, dStep) then return true end
									end
									if HUB.CollectingSkull or HUB.Dodging or HUB.LightingCandle then return true end
									if not (HUB.IsDungeonPlace and HUB.IsDungeonPlace()) then return true end
									return false
								end
							})
							if arrived or (nextSpot.Position - root.Position).Magnitude <= 8.0 then
								visitedSpots[nextSpot] = true
							end
						end)
					end
				end
			end
		end
	end)
end

-- ===== 10.5.2 Auto Play Gold Dungeon Worker (Arena, Barrel Guardian & Goblin Priority) =====
do
	local function getActiveBarrels()
		local barrels = {}
		local gd = workspace:FindFirstChild("GoldDungeon")
		local searchRoots = { gd, workspace }
		for _, rootObj in ipairs(searchRoots) do
			if rootObj then
				for _, child in ipairs(rootObj:GetChildren()) do
					if child:IsA("Model") or child:IsA("BasePart") then
						local nLower = child.Name:lower()
						if nLower:find("barrel") then
							local pos = child:IsA("BasePart") and child.Position or (child:GetPivot() and child:GetPivot().Position)
							if pos then
								table.insert(barrels, { model = child, position = pos })
							end
						end
					end
				end
			end
		end
		return barrels
	end

	local function findBestGoldGoblin(myPos)
		local candidates = {}
		local gd = workspace:FindFirstChild("GoldDungeon")
		local mFolder = (gd and gd:FindFirstChild("Monsters")) or workspace:FindFirstChild("Monsters")

		local function addCandidate(m)
			if m:IsA("Model") and m.Parent and not m:GetAttribute("AnimDead") and m:GetAttribute("IsDummy") ~= true then
				local nLower = m.Name:lower()
				local mId = tostring(m:GetAttribute("MonsterId") or ""):lower()
				-- ★ กรองถังทอง (Barrels) ออกจากเป้าหมายมอนสเตอร์เด็ดขาด 100%
				if not nLower:find("barrel") and not mId:find("barrel") then
					local hum = m:FindFirstChildOfClass("Humanoid")
					local hp = tonumber(m:GetAttribute("HP")) or (hum and hum.Health) or 0
					if hp > 0 then
						table.insert(candidates, m)
					end
				end
			end
		end

		if mFolder then
			for _, m in ipairs(mFolder:GetChildren()) do
				addCandidate(m)
			end
		end

		for _, m in ipairs(CollectionService:GetTagged("Monster")) do
			if not table.find(candidates, m) then
				addCandidate(m)
			end
		end

		if #candidates == 0 then return nil, nil, false end

		local barrels = getActiveBarrels()
		local isNearestMonsterMode = (HUB.Config.dungeonGoldPriority == "nearest")
		local prioritizeBarrel = (not isNearestMonsterMode)
		local huntSpecial = (HUB.Config.dungeonGoldHuntSpecial ~= false)
		local ranked = {}

		for _, m in ipairs(candidates) do
			local mPos = m:GetPivot().Position
			local distToMe = (mPos - myPos).Magnitude
			local mId = tostring(m:GetAttribute("MonsterId") or ""):lower()
			local nameLower = m.Name:lower()
			local isGoldGoblin = (mId == "gd_goblin_gold") or nameLower:find("goblin_gold") or nameLower:find("gold goblin")

			-- ตรวจสอบระยะห่างจากถังทองที่ใกล้ที่สุด
			local minBarrelDist = 9999
			for _, b in ipairs(barrels) do
				local bDist = (mPos - b.position).Magnitude
				if bDist < minBarrelDist then
					minBarrelDist = bDist
				end
			end

			local isThreateningBarrel = (minBarrelDist <= 90.0)
			local weight = 100

			if isNearestMonsterMode then
				-- ★ โหมดมอนใกล้สุด: ล็อคมอนสเตอร์ที่ใกล้ที่สุด 100% ไม่รวมถังทอง (ไม่คิดระยะถังทอง)
				weight = distToMe
			elseif huntSpecial and isGoldGoblin then
				-- Priority สูงสุด: ก๊อบลินทองพิเศษ
				weight = 0
			elseif prioritizeBarrel and isThreateningBarrel then
				-- Priority สูง: ก๊อบลินที่อยู่ใกล้ถังทอง (ยิ่งใกล้ถัง น้ำหนักยิ่งน้อย)
				weight = 10 + math.clamp(minBarrelDist, 0, 80)
			else
				-- Priority ทั่วไป: เรียงตามระยะห่างจากผู้เล่น
				weight = 100 + math.clamp(distToMe, 0, 300)
			end

			table.insert(ranked, {
				model = m,
				dist = distToMe,
				weight = weight,
				isSpecial = isGoldGoblin,
				isThreateningBarrel = isThreateningBarrel
			})
		end

		table.sort(ranked, function(a, b)
			if a.weight ~= b.weight then
				return a.weight < b.weight
			end
			return a.dist < b.dist
		end)

		local best = ranked[1]
		return best.model, best.dist, best.isThreateningBarrel
	end

	task.spawn(function()
		local lastGoblinLock = 0
		local lastNavigateTime = 0

		while HUB.Alive and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN do
			task.wait(0.3)
			if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then break end

			if not HUB.Config.autoPlayDungeon then
				task.wait(1.5)
				continue
			end

			if not (HUB.IsDungeonPlace and HUB.IsDungeonPlace()) then
				task.wait(2.0)
				continue
			end

			local currentDungeonId = workspace:GetAttribute("DungeonId")
			local isGoldPlace = (currentDungeonId == "gold") or (workspace:FindFirstChild("GoldDungeon") ~= nil) or (workspace:GetAttribute("DungeonPartyGold") ~= nil)
			if not isGoldPlace then
				task.wait(2.0)
				continue
			end

			local char = LocalPlayer.Character
			local root = char and char:FindFirstChild("HumanoidRootPart")
			local hum = char and char:FindFirstChildOfClass("Humanoid")
			if not root or not hum or hum.Health <= 0 then
				task.wait(1.0)
				continue
			end

			-- HomeWarp Guard
			if HUB.IsHomeWarpActive and HUB.IsHomeWarpActive() then
				task.wait(0.2)
				continue
			end

			-- 1. ตรวจสอบสถานะจบดันเจี้ยน (Summary / Time up / Replay / Leave / Wait)
			local dObj = workspace:GetAttribute("DungeonObjective")
			local dState = workspace:GetAttribute("DungeonState")
			if dState ~= "cleared" and dObj ~= "Time up!" then
				HUB.ResetDungeonAfterClearState()
			end
			if dObj == "Time up!" or dState == "cleared" then
				HUB.EnsureDungeonListeners()
				HUB.DungeonClearHold = true
				if HUB.IsGameAutoActive() then HUB.DisableGameAutoPlay() end
				if HUB.Navigating then HUB.CancelNavigation() end
				if hum then hum:Move(Vector3.zero, false) end
				local totalGold = workspace:GetAttribute("DungeonPartyGold") or 0
				local statusTxt = nil
				if dState == "cleared" then
					statusTxt = HUB.ExecuteAfterClearAction(currentDungeonId or "gold", {
						remaining = HUB.GetReplayRemaining(),
						waitStatus = string.format("สถานะ: Gold Run สิ้นสุด! ได้รับทองรวม %s Gold · รอกลับเมือง... 💰", formatComma(totalGold)),
					})
				else
					statusTxt = string.format("สถานะ: Gold Run สิ้นสุด! ได้รับทองรวม %s Gold · กำลังสรุปผล... 💰", formatComma(totalGold))
				end
				if HUB.UI and HUB.UI.DungeonStatusLabel and statusTxt then
					HUB.UI.DungeonStatusLabel.Text = statusTxt
				end
				continue
			end

			-- 1.5 ดันเจี้ยนยังไม่เริ่ม (ยังไม่ running หรือมอนกองแรกยังไม่เกิด): ยืนรอ ไม่เปิด Auto Play ไม่ล็อคเป้า
			if not HUB.IsDungeonStarted() then
				if HUB.IsGameAutoActive() then HUB.DisableGameAutoPlay() end
				hum:Move(Vector3.zero, false)
				if HUB.UI and HUB.UI.DungeonStatusLabel then
					HUB.UI.DungeonStatusLabel.Text = "สถานะ: รอ Gold Run เริ่ม (รอมอนกองแรกเกิด)... ⏳"
				end
				task.wait(0.3)
				continue
			end

			-- 2. รักษาสถานะ Auto Play ของเกม
			if not HUB.IsGameAutoActive() then
				HUB.EnsureGameAutoActive(3, 0.25)
			end

			-- 3. อัปเดตสถิติและสถานะบนจอ
			local partyGold = workspace:GetAttribute("DungeonPartyGold") or 0
			local goldCombo = tonumber(workspace:GetAttribute("DungeonGoldCombo")) or 0
			local goldMode = HUB.Config.dungeonGoldPriority or "auto"
			if HUB.UI and HUB.UI.DungeonStatusLabel then
				local comboText = goldCombo >= 5 and string.format(" · Combo x%d 🔥", goldCombo) or ""
				local modeLabel = (goldMode == "auto") and "Auto Play กำลังฟาร์ม" or ((goldMode == "nearest") and "ล็อคเป้ามอนใกล้สุด" or "กำลังปกป้องถังทอง")
				HUB.UI.DungeonStatusLabel.Text = string.format("สถานะ: %s · ทองสะสม %s Gold%s", modeLabel, formatComma(partyGold), comboText)
			end

			-- โหมด Auto Play: ปล่อยให้ระบบ Auto Play ของตัวเกมจัดการเอง 100% ไม่ล็อคเป้าหมายและไม่แย่งการเดิน
			if goldMode == "auto" then
				task.wait(0.5)
				continue
			end

			-- 4. ค้นหาเป้าหมายก๊อบลินที่ดีที่สุด (เฉพาะโหมด barrel / nearest)
			local targetGoblin, targetDist, isThreat = findBestGoldGoblin(root.Position)
			if targetGoblin and targetGoblin.Parent then
				-- ส่งสัญญาณล็อกเป้าหมายให้เกมโจมตี
				if tick() - lastGoblinLock >= 0.8 then
					lastGoblinLock = tick()
					local curTarget = LocalPlayer:FindFirstChild("CurrentTarget")
					if not curTarget or curTarget.Value ~= targetGoblin then
						local lockEv = LocalPlayer:FindFirstChild("LumiLockTarget")
						if lockEv and lockEv:IsA("BindableEvent") then
							lockEv:Fire(targetGoblin)
						end
					end
				end

				-- 5. การเคลื่อนที่เข้าเสริมกำลัง (ถ้าผู้เล่นอยู่ไกลเกิน 32 studs และไม่ได้ Follow เพื่อนอยู่)
				local isFollowing = (HUB.IsFollowingParty and HUB.IsFollowingParty()) or (HUB.IsUserInPartyFollow and HUB.IsUserInPartyFollow())
				if not isFollowing and targetDist and targetDist > 32.0 and not HUB.Navigating and not HUB.Dodging then
					if tick() - lastNavigateTime >= 2.0 then
						lastNavigateTime = tick()
						local tPivot = targetGoblin:GetPivot()
						local tPos = tPivot and tPivot.Position
						if tPos then
							task.spawn(function()
								HUB.NavigatePath(tPos, {
									stopDistance = 18.0,
									timeout = 4.0,
									sprint = true,
									emulatePlayerMove = true,
									shouldAbort = function()
										if not HUB.Alive or not HUB.Config.autoPlayDungeon then return true end
										if not targetGoblin.Parent then return true end
										local r = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
										if r and (r.Position - tPos).Magnitude <= 22.0 then return true end
										return false
									end
								})
							end)
						end
					end
				end
			else
				-- ไม่มีก๊อบลินในบริเวณ: เดินลาดตระเวนไปใกล้ถังทอง (ถ้ามีถัง)
				local barrels = getActiveBarrels()
				local isFollowing = (HUB.IsFollowingParty and HUB.IsFollowingParty()) or (HUB.IsUserInPartyFollow and HUB.IsUserInPartyFollow())
				if not isFollowing and #barrels > 0 and not HUB.Navigating and not HUB.Dodging then
					local bPos = barrels[1].position
					local bDist = (root.Position - bPos).Magnitude
					if bDist > 28.0 and tick() - lastNavigateTime >= 3.0 then
						lastNavigateTime = tick()
						task.spawn(function()
							HUB.NavigatePath(bPos, {
								stopDistance = 16.0,
								timeout = 4.0,
								sprint = true,
								emulatePlayerMove = true,
								shouldAbort = function()
									if not HUB.Alive or not HUB.Config.autoPlayDungeon then return true end
									local m = findBestGoldGoblin(root.Position)
									if m then return true end
									local r = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
									if r and (r.Position - bPos).Magnitude <= 18.0 then return true end
									return false
								end
							})
						end)
					end
				end
			end
		end
	end)
end

-- ===== 10.6 Auto Join Dungeon Worker (Key Check & Buy + Party Role + Auto Ready) =====
do
	local function getDungeonActionRemote()
		local rs = game:GetService("ReplicatedStorage")
		local remotes = rs:FindFirstChild("Remotes")
		local da = remotes and remotes:FindFirstChild("DungeonAction")
		if da and da:IsA("RemoteEvent") then
			return da
		end
		return nil
	end

	local function getDungeonKeyCount()
		local raw = LocalPlayer:GetAttribute("ItemsJson") or "{}"
		local ok, items = pcall(HttpService.JSONDecode, HttpService, raw)
		if ok and type(items) == "table" then
			return tonumber(items.dungeon_key) or 0
		end
		return 0
	end

	local function hasFreeRuns(targetId)
		targetId = targetId or HUB.Config.dungeonSelected or "halloween"
		local info = nil
		if type(HUB.LastDungeonSelect) == "table" and type(HUB.LastDungeonSelect.data) == "table" then
			info = HUB.LastDungeonSelect.data
		end
		if info and type(info.Dungeons) == "table" then
			for _, d in ipairs(info.Dungeons) do
				if d.Id == targetId or tostring(d.Id):lower():find(targetId, 1, true) then
					local free = tonumber(d.Free) or 0
					local used = tonumber(d.Used) or 0
					if used < free then
						return true, (free - used), true
					end
					return false, 0, true
				end
			end
			return false, 0, true
		end
		-- หากยังไม่มีข้อมูล handshake: คืน hasHandshake = false เพื่อให้ระบบไปดึงข้อมูลจาก GateKeeper ก่อนตัดสินใจ
		return false, 0, false
	end

	local function findGateKeeperPrompt()
		local map = workspace:FindFirstChild("Map")
		local village = map and map:FindFirstChild("Village")
		local dgv = village and village:FindFirstChild("DungeonGate_Village")
		if not dgv then return nil end
		local gk = dgv:FindFirstChild("GateKeeper")
		if gk then
			local p = gk:FindFirstChildWhichIsA("ProximityPrompt", true)
			if p then return p end
		end
		return dgv:FindFirstChildWhichIsA("ProximityPrompt", true)
	end

	local function triggerPromptLocal(prompt)
		if not prompt then return end
		local fp = EXEC.fireproximityprompt or rawget(EXEC.env, "fireproximityprompt")
		if type(fp) == "function" then
			fp(prompt)
		else
			pcall(function()
				prompt:InputHoldBegin()
				task.wait(prompt.HoldDuration or 0.2)
				prompt:InputHoldEnd()
			end)
		end
	end

	local function buyDungeonKeySafe()
		local keyPrice = HUB.GetDungeonKeyPrice()
		local beforeSilver = tonumber(LocalPlayer:GetAttribute("Silver")) or 0
		if beforeSilver < keyPrice then
			return false, "silver_insufficient"
		end

		local beforeKeys = HUB.GetDungeonKeyCount()
		local sent = false
		local da = getDungeonActionRemote()
		-- ยิงเพียง 1 ช่องทางต่อ 1 ครั้ง เพื่อป้องกันการส่งคำสั่งซื้อเบิ้ลเมื่อเปิดหน้า HuntDungeonSelect อยู่
		if da then
			da:FireServer("selectBuyKey")
			sent = true
		else
			pcall(function()
				local pg = LocalPlayer:FindFirstChild("PlayerGui")
				local hds = pg and pg:FindFirstChild("HuntDungeonSelect")
				local buyBtn = hds and hds:FindFirstChild("BuyKey", true)
				if buyBtn then
					local fs = EXEC.firesignal or rawget(EXEC.env, "firesignal")
					if type(fs) == "function" then
						fs(buyBtn.MouseButton1Click)
						sent = true
					end
				end
			end)
		end

		if not sent then
			return false, "no_channel"
		end

		local t0 = os.clock()
		local verified = false
		while (os.clock() - t0) < 1.5 do
			task.wait(0.15)
			local nowKeys = HUB.GetDungeonKeyCount()
			local nowSilver = tonumber(LocalPlayer:GetAttribute("Silver")) or beforeSilver
			if nowKeys > beforeKeys or (beforeSilver - nowSilver) >= (keyPrice * 0.9) then
				verified = true
				break
			end
		end

		if verified then
			HUB.Stats.dungeonKeysBought = (HUB.Stats.dungeonKeysBought or 0) + 1
			return true, "ok"
		end
		return false, "unverified"
	end

	local function getPartyRoleInfo()
		local raw = LocalPlayer:GetAttribute("PartyJson") or "{}"
		local ok, party = pcall(HttpService.JSONDecode, HttpService, raw)
		if ok and type(party) == "table" and party.Id then
			local isLeader = (party.Leader == nil or party.Leader == LocalPlayer.UserId)
			return isLeader, true, party
		end
		return true, false, nil -- Solo: treated as leader
	end

	local function pressDungeonReady(rcHint)
		local rc = rcHint or (HUB.FindReadyCheckFrame and HUB.FindReadyCheckFrame())
		local pressed = false
		local da = getDungeonActionRemote()
		local readyId = HUB.LastReadyId

		-- ช่องทางหลัก 1: ส่งคำสั่งตรงผ่าน RemoteEvent da:ready เมื่อมี readyId (100% Guaranteed)
		if readyId and da then
			da:FireServer("ready", readyId, true)
			pressed = true
		end

		-- ช่องทางเสริม 2: กดปุ่ม "Ready" สีเขียวบน GUI (รองรับทุกปุ่ม GuiButton ที่มีข้อความ "Ready" เพื่อป้องกันพลาดโดน Not Ready)
		if (not pressed) and rc and rc.Visible then
			local readyBtn = HUB.FindReadyButtonInFrame and HUB.FindReadyButtonInFrame(rc)
			if readyBtn then
				local gc = EXEC.getconnections or rawget(EXEC.env, "getconnections")
				local conns = nil
				if type(gc) == "function" then
					conns = gc(readyBtn.Activated)
				end
				if conns and #conns > 0 then
					for _, c in ipairs(conns) do
						c:Fire()
						pressed = true
					end
				end
				if not pressed then
					local fs = EXEC.firesignal or rawget(EXEC.env, "firesignal")
					if type(fs) == "function" then
						fs(readyBtn.MouseButton1Click)
						fs(readyBtn.Activated)
						pressed = true
					end
				end
			end
		end

		return pressed
	end

	task.spawn(function()
		local DUNGEON_GATE_POS = Vector3.new(4.8, 4.82, 108.0) -- จุดยืนหน้า NPC GateKeeper พอดี (ระยะห่าง <= 4 studs)
		local lastEnterAttempt = 0
		local lastBuyAttempt = 0
		local lastReadyCheck = 0
		local lastPromptTrigger = 0
		local lastDungeonStatus = false
		local lobbyReturnTime = tick() -- เริ่มต้นนับ 20 วินาที เมื่อโหลดเข้า Lobby ครั้งแรก

		while HUB.Alive and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN do
			task.wait(0.5)
			if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then break end

			-- เปิด Auto Ready ให้ทำงานได้ตราบใดที่ระบบดันเจี้ยนฝั่งใดฝั่งหนึ่งเปิดอยู่ (Crypt/Gold Auto Play หรือ Auto Join)
			if (not HUB.Config.autoJoinDungeon) and (not HUB.Config.autoPlayDungeon) then
				task.wait(1.5)
				continue
			end

			HUB.EnsureDungeonListeners()

			-- หากอยู่ในดันเจี้ยนแล้ว: พักรอและส่งต่อให้ Auto Play Dungeon (ล้างแคช dungeonselect/ready เก่า)
			local inDungeon = HUB.IsDungeonPlace and HUB.IsDungeonPlace()
			if inDungeon then
				lastDungeonStatus = true
				HUB.LastDungeonSelect = nil
				HUB.LastReadyId = nil
				HUB.LastReadyData = nil
				task.wait(2.5)
				continue
			end

			-- ตรวจจับการเปลี่ยนผ่านจากดันเจี้ยนกลับสู่ Lobby
			if lastDungeonStatus == true then
				lastDungeonStatus = false
				lobbyReturnTime = tick()
				HUB.LastDungeonSelect = nil
			end

			-- 1. ตรวจจับหน้าต่าง Ready Check ก่อนเสมอ (รองรับทั้ง LumiReadyCheck ใหม่และ LumiDungeonWindows เดิม · ทั้งตอนเปิดและปิด Auto Join)
			local rc = HUB.FindReadyCheckFrame and HUB.FindReadyCheckFrame()
			if rc then
				if HUB.Config.dungeonAutoReady ~= false then
					local readyBtn = HUB.FindReadyButtonInFrame and HUB.FindReadyButtonInFrame(rc)
					local alreadyReady = HUB.IsSelfReadyInPayload and HUB.IsSelfReadyInPayload()
					if alreadyReady or ((not readyBtn) and HUB.LastReadyId ~= nil and type(HUB.LastReadyData) == "table") then
						if HUB.UI.JoinDungeonStatusLabel then
							HUB.UI.JoinDungeonStatusLabel.Text = "สถานะ: กด Ready แล้ว · รอสมาชิกในปาร์ตี้... ⏳"
						end
						task.wait(0.5)
						continue
					end

					local readyData = HUB.LastReadyData
					local readyDungeonId = (type(readyData) == "table" and readyData.DungeonId) or HUB.Config.dungeonSelected or "halloween"
					local isNoKey = (HUB.IsNoKeyDungeon and HUB.IsNoKeyDungeon(readyDungeonId)) or (readyDungeonId == "gold")
					local keyCount = getDungeonKeyCount()
					local freeAvailable, _, hasHandshake = hasFreeRuns(readyDungeonId)
					local keyPrice = HUB.GetDungeonKeyPrice()
					local silver = tonumber(LocalPlayer:GetAttribute("Silver")) or 0
					if (not isNoKey) and hasHandshake and (not freeAvailable) and keyCount <= 0 and HUB.Config.dungeonAutoBuyKey ~= false and silver >= keyPrice and (tick() - lastBuyAttempt >= 3.0) then
						lastBuyAttempt = tick()
						if HUB.UI.JoinDungeonStatusLabel then
							HUB.UI.JoinDungeonStatusLabel.Text = "สถานะ: ReadyCheck ขึ้นและกุญแจหมด -> กำลังซื้อกุญแจก่อนกด Ready... 🔑"
						end
						buyDungeonKeySafe()
					end
					if tick() - lastReadyCheck >= 1.0 then
						lastReadyCheck = tick()
						local ok = pressDungeonReady(rc)
						if ok then
							HUB.Stats.dungeonReadyChecks = (HUB.Stats.dungeonReadyChecks or 0) + 1
							if HUB.UI.JoinDungeonStatusLabel then
								HUB.UI.JoinDungeonStatusLabel.Text = "สถานะ: ตรวจพบหน้าต่าง Ready -> กด Ready สำเร็จ! ✅"
							end
						end
					end
				end
				task.wait(0.5)
				continue
			end

			-- หากปิด Auto Join (หรือ autoJoinDungeon == false) ให้พักรอเฉพาะ Auto Ready โดยไม่เดินไปหน้า GateKeeper
			if (not HUB.Config.autoJoinDungeon) or (HUB.Config.dungeonAutoJoin == false) then
				task.wait(0.8)
				continue
			end

			local char = LocalPlayer.Character
			local root = char and char:FindFirstChild("HumanoidRootPart")
			local hum = char and char:FindFirstChildOfClass("Humanoid")
			if not root or not hum or hum.Health <= 0 then
				task.wait(1.0)
				continue
			end

			-- 2. ตรวจสอบว่าอยู่นอกเขตเมืองหรือไม่ (Z <= -200): ต้องวาร์ปกลับเมืองก่อน
			if root.Position.Z <= -200 then
				if HUB.UI.JoinDungeonStatusLabel then
					HUB.UI.JoinDungeonStatusLabel.Text = "สถานะ: กำลังเดินทางกลับเมืองเพื่อไปประตูดันเจี้ยน... 🏛️"
				end
				if HUB.WarpToTown then
					HUB.WarpToTown(function()
						return not HUB.Alive or not HUB.Config.autoJoinDungeon or HUB.Config.dungeonAutoJoin == false or (HUB.IsDungeonPlace and HUB.IsDungeonPlace())
					end)
				end
				task.wait(1.0)
				continue
			end

			-- 3. ตรวจสอบสถานะปาร์ตี้, กุญแจ, และระยะห่างจาก GateKeeper
			local targetDungeon = HUB.Config.dungeonSelected or "halloween"
			local isGold = (targetDungeon == "gold")
			local isLeader, inParty, partyData = getPartyRoleInfo()
			local keyCount = getDungeonKeyCount()
			local freeAvailable, freeCount, hasHandshake = hasFreeRuns(targetDungeon)
			local silver = tonumber(LocalPlayer:GetAttribute("Silver")) or 0
			local keyPrice = HUB.GetDungeonKeyPrice()
			local diff = HUB.Config.dungeonDifficulty or "easy"
			local diffLabel = "Easy"
			if diff == "normal" then
				diffLabel = "Hard"
			end
			local gateDist = (root.Position - DUNGEON_GATE_POS).Magnitude

			-- หากเลือก Gold Dungeon และรอบฟรีหมดแล้ว (และมีข้อมูล handshake แล้ว) ให้แจ้งเตือนและพักรอ
			if isGold and hasHandshake and not freeAvailable then
				if HUB.UI.JoinDungeonStatusLabel then
					HUB.UI.JoinDungeonStatusLabel.Text = "สถานะ: รอบฟรี Gold Dungeon ครบแล้ว (3/3 รอบ) · พักรอ..."
				end
				task.wait(2.5)
				continue
			end

			-- ★ กฎเหล็ก: เมื่อกุญแจไม่พอ (keyCount <= 0) หรือกำลังจะเข้าดันเจี้ยน:
			-- ต้องเดินไปยืนที่หน้า GateKeeper (gateDist <= 8.0 studs) ก่อนเสมอ!
			if gateDist > 8.0 then
				if not HUB.Navigating then
					if HUB.UI.JoinDungeonStatusLabel then
						local reason = "ไปเข้าดันเจี้ยน"
						if isGold then
							reason = "ไปเข้า Gold Dungeon"
						elseif keyCount <= 0 and (not hasHandshake or not freeAvailable) then
							reason = "ไปเช็คสิทธิ์และซื้อกุญแจ"
						end
						HUB.UI.JoinDungeonStatusLabel.Text = string.format("สถานะ: เดินทางไปหา GateKeeper เพื่อ%s (ห่าง %.0fm)... 🏃", reason, gateDist / 3.57)
					end
					HUB.NavigatePath(DUNGEON_GATE_POS, {
						stopDistance = 4.0,
						timeout = 25.0,
						sprint = true,
						emulatePlayerMove = true,
						shouldAbort = function()
							if not HUB.Alive or not HUB.Config.autoJoinDungeon or HUB.Config.dungeonAutoJoin == false or (HUB.IsDungeonPlace and HUB.IsDungeonPlace()) then return true end
							local r = LocalPlayer.Character and LocalPlayer.Character:FindFirstChild("HumanoidRootPart")
							if r and (r.Position - DUNGEON_GATE_POS).Magnitude <= 6.0 then return true end
							return false
						end
					})
				end
				task.wait(0.5)
				continue
			end

			-- 4. เมื่ออยู่ในระยะหน้า NPC GateKeeper (gateDist <= 8.0 studs):
			-- ก) ส่ง Handshake ผ่าน ProximityPrompt เฉพาะเมื่อยังไม่มีข้อมูลสด (หรือหัวตี้เตรียมเปิดห้อง) แล้วปิดหน้าต่างไม่ให้บังจอ
			local needHandshake = not hasHandshake
			if isLeader and (not needHandshake) and (type(HUB.LastDungeonSelect) ~= "table" or (os.clock() - (HUB.LastDungeonSelect.receivedAt or 0)) > 10.0) then
				needHandshake = true
			end
			if needHandshake and (tick() - lastPromptTrigger >= 3.0) then
				lastPromptTrigger = tick()
				local prompt = findGateKeeperPrompt()
				if prompt then
					local triggerTime = os.clock()
					triggerPromptLocal(prompt)
					local waitStart = os.clock()
					while (os.clock() - waitStart) < 1.0 do
						if type(HUB.LastDungeonSelect) == "table" and (HUB.LastDungeonSelect.receivedAt or 0) >= triggerTime then
							break
						end
						task.wait(0.1)
					end
					closeGamePage("HuntDungeonSelect")
				end
			else
				local hds = pg and pg:FindFirstChild("HuntDungeonSelect")
				if hds and hds.Enabled then
					closeGamePage("HuntDungeonSelect")
				end
			end

			-- รีเฟรชข้อมูลล่าสุดหลัง Handshake
			keyCount = getDungeonKeyCount()
			freeAvailable, freeCount, hasHandshake = hasFreeRuns(targetDungeon)
			silver = tonumber(LocalPlayer:GetAttribute("Silver")) or 0
			keyPrice = HUB.GetDungeonKeyPrice()

			if not hasHandshake then
				if HUB.UI.JoinDungeonStatusLabel then
					HUB.UI.JoinDungeonStatusLabel.Text = "สถานะ: กำลังดึงข้อมูลสิทธิ์รอบฟรีจาก GateKeeper... ⏳"
				end
				task.wait(0.5)
				continue
			end

			if isGold and not freeAvailable then
				if HUB.UI.JoinDungeonStatusLabel then
					HUB.UI.JoinDungeonStatusLabel.Text = "สถานะ: รอบฟรี Gold Dungeon ครบแล้ว (3/3 รอบ) · พักรอ..."
				end
				task.wait(2.5)
				continue
			end

			-- ข) ตรวจสอบและดำเนินการ "ซื้อกุญแจอัตโนมัติ" (เฉพาะ Crypt เท่านั้น — Gold Dungeon ฟรี 100% ไม่ต้องใช้กุญแจ)
			if not isGold and not freeAvailable and keyCount <= 0 then
				if HUB.Config.dungeonAutoBuyKey ~= false then
					if silver >= keyPrice then
						if tick() - lastBuyAttempt >= 2.5 then
							lastBuyAttempt = tick()
							if HUB.UI.JoinDungeonStatusLabel then
								HUB.UI.JoinDungeonStatusLabel.Text = string.format("สถานะ: กุญแจไม่พอ -> กำลังซื้อกุญแจดันเจี้ยนที่ GateKeeper (%s Silver)... 🔑", formatComma(keyPrice))
							end
							local okBuy = buyDungeonKeySafe()
							if not okBuy then
								task.wait(0.5)
							end
							-- ตรวจสอบผลการซื้อกุญแจจริงจาก ItemsJson
							keyCount = getDungeonKeyCount()
							if keyCount > 0 then
								if HUB.UI.JoinDungeonStatusLabel then
									HUB.UI.JoinDungeonStatusLabel.Text = string.format("สถานะ: ซื้อกุญแจสำเร็จ! (มีกุญแจ x%d) กำลังเตรียมเข้าดันเจี้ยน... ✨", keyCount)
								end
							end
							closeGamePage("HuntDungeonSelect")
						end
						task.wait(0.5)
						continue
					else
						if HUB.UI.JoinDungeonStatusLabel then
							HUB.UI.JoinDungeonStatusLabel.Text = string.format("สถานะ: กุญแจไม่พอ และ Silver ไม่พอซื้อ (มี %s / %s)", formatComma(silver), formatComma(keyPrice))
						end
						task.wait(2.5)
						continue
					end
				else
					if HUB.UI.JoinDungeonStatusLabel then
						HUB.UI.JoinDungeonStatusLabel.Text = "สถานะ: กุญแจหมดและไม่มีรอบฟรี (ปิดระบบซื้อกุญแจอัตโนมัติ)"
					end
					task.wait(2.5)
					continue
				end
			end

			-- ค) ตรวจสอบบทบาทปาร์ตี้ (Leader vs Member)
			if not isLeader then
				-- กรณีเป็นสมาชิกปาร์ตี้ (Member): มีกุญแจ/รอบฟรีพร้อมแล้ว -> รอหัวหน้ากดสร้างห้อง
				if HUB.UI.JoinDungeonStatusLabel then
					local partyCount = "?"
					if partyData and partyData.Members then
						partyCount = #partyData.Members
					end
					local keyMsg = string.format("กุญแจ x%d", keyCount)
					if isGold then
						keyMsg = "รอบฟรีพร้อม"
					elseif freeAvailable then
						keyMsg = string.format("รอบฟรี x%d", freeCount)
					end
					HUB.UI.JoinDungeonStatusLabel.Text = string.format("สถานะ: สมาชิกปาร์ตี้ (%s คน) · %s · รอหัวหน้ากดเริ่ม... ⏳", tostring(partyCount), keyMsg)
				end
				task.wait(1.0)
				continue
			end

			-- ง) กรณีเป็นหัวหน้าปาร์ตี้ หรือเล่นคนเดียว (Solo Leader): สั่งสร้างห้องเริ่มเล่น!
			-- ★ Lobby Join Delay Guard: หน่วงเวลารอตามที่ตั้งค่าไว้ (0วิ / 10วิ / 20วิ) แยกตามดันเจี้ยน เพื่อรอสมาชิกโหลดครบ
			local delaySec = tonumber(HUB.Config.dungeonCryptJoinDelay) or 10
			if isGold then
				delaySec = tonumber(HUB.Config.dungeonGoldJoinDelay) or 10
			end
			local elapsedLobby = tick() - lobbyReturnTime
			if delaySec > 0 and elapsedLobby < delaySec then
				local waitLeft = math.ceil(delaySec - elapsedLobby)
				if HUB.UI.JoinDungeonStatusLabel then
					local dungLabel = "ดันเจี้ยน"
					if isGold then
						dungLabel = "Gold Dungeon"
					end
					HUB.UI.JoinDungeonStatusLabel.Text = string.format("สถานะ: กลับถึง Lobby · รอสมาชิกโหลดครบอีก %d วิ ก่อนเปิดห้อง %s... ⏳", waitLeft, dungLabel)
				end
				task.wait(1.0)
				continue
			end

			if tick() - lastEnterAttempt >= 3.5 then
				lastEnterAttempt = tick()
				local da = getDungeonActionRemote()
				if da then
					local enterTarget = "halloween"
					local enterDiff = diff
					if isGold then
						enterTarget = "gold"
						enterDiff = "easy"
					end
					da:FireServer("selectEnter", enterTarget, enterDiff)
					HUB.Stats.dungeonRoomsEntered = (HUB.Stats.dungeonRoomsEntered or 0) + 1
					if not inParty then
						if HUB.UI.JoinDungeonStatusLabel then
							local msg = string.format("สถานะ: สั่งเข้าแบบ Solo (%s) สำเร็จ! รอนับถอยหลังเข้าดันเจี้ยน... ⚔️", diffLabel)
							if isGold then
								msg = "สถานะ: สั่งเข้า Gold Dungeon แบบ Solo สำเร็จ! รอนับถอยหลัง... 💰"
							end
							HUB.UI.JoinDungeonStatusLabel.Text = msg
						end
					else
						if HUB.UI.JoinDungeonStatusLabel then
							local msg = string.format("สถานะ: สั่งเข้าดันเจี้ยน (%s) แล้ว! รอ Ready... ⚔️", diffLabel)
							if isGold then
								msg = "สถานะ: สั่งเข้า Gold Dungeon แล้ว! รอ Ready... 💰"
							end
							HUB.UI.JoinDungeonStatusLabel.Text = msg
						end
					end
					-- ปิดหน้าต่าง HuntDungeonSelect ไม่ให้บดบังจอ
					closeGamePage("HuntDungeonSelect")
					task.wait(1.5)
				end
			end
		end
	end)
end

-- ===== 11. Auto Rejoin Worker (GuiService Error Monitoring) =====
do
	local isRejoining = false
	HUB:AddConnection(GuiService.ErrorMessageChanged:Connect(function(msg)
		if not HUB.Alive or not HUB.Config.autoRejoin or isRejoining then return end
		if not msg or msg == "" then return end

		local errCodeName = ""
		pcall(function()
			errCodeName = GuiService:GetErrorCode().Name
		end)

		if errCodeName == "DisconnectDuplicatePlayer" or errCodeName == "DisconnectDuplicateTicket" then
			warn("[Hunting Together Hub] ตรวจพบบัญชีซ้ำซ้อน — งดการ Rejoin อัตโนมัติ")
			return
		end

		isRejoining = true
		HUB.Stats.rejoinAttempts = HUB.Stats.rejoinAttempts + 1
		warn(string.format("[Hunting Together Hub] ตรวจพบการตัดการเชื่อมต่อ (%s: %s) — เตรียมเชื่อมต่อใหม่ใน 3 วินาที...", errCodeName, tostring(msg)))

		task.wait(3)
		local ok, err = pcall(function()
			TeleportService:Teleport(game.PlaceId, LocalPlayer)
		end)
		if not ok then
			task.wait(8)
			isRejoining = false
			pcall(function()
				TeleportService:Teleport(game.PlaceId, LocalPlayer)
			end)
		end
	end))
end

-- ===== 12. Periodic Auto-Save & Clean Maintenance Engine =====
task.spawn(function()
	while HUB.Alive and EXEC.env.HuntingTogetherHub_Token == MY_TOKEN do
		task.wait(30)
		if not HUB.Alive or EXEC.env.HuntingTogetherHub_Token ~= MY_TOKEN then break end
		if HUB.Config.autoSave then
			saveConfig()
		end
		-- Background Clean Maintenance: กวาดล้าง Dead Connections และคืนหน่วยความจำอัตโนมัติ (เงียบสนิท ไม่แสดงใน UI)
		if HUB.PruneConnections then
			pcall(function()
				HUB:PruneConnections()
			end)
		end
	end
end)

print(string.format("[Hunting Together Hub] v%s โหลดสำเร็จเรียบร้อย — Ground-Truth Farm Automation", VERSION))
return HUB
