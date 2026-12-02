local __modules = {{}}
local __cache = {{}}

local function __require(name)
	local cached = __cache[name]
	if cached ~= nil then
		return cached
	end
	local factory = __modules[name]
	if not factory then
		error("module not found: " .. tostring(name))
	end
	local value = factory()
	__cache[name] = value
	return value
end

__modules["abilities"] = function()
local Services = __require("services")

local Abilities = {}
Abilities.__index = Abilities

local SKILL_KEYS = { Enum.KeyCode.Z, Enum.KeyCode.X, Enum.KeyCode.C, Enum.KeyCode.V, Enum.KeyCode.F }
local RACE_KEY = Enum.KeyCode.Y
local HAKI_KEY = Enum.KeyCode.G

local COOLDOWNS = {
	[Enum.KeyCode.Z] = 6,
	[Enum.KeyCode.X] = 8,
	[Enum.KeyCode.C] = 10,
	[Enum.KeyCode.V] = 12,
	[Enum.KeyCode.F] = 16,
	[Enum.KeyCode.Y] = 45,
	[Enum.KeyCode.G] = 6,
}

function Abilities.new(state, remotes, combat, movement)
	local self = setmetatable({}, Abilities)
	self.state = state
	self.remotes = remotes
	self.combat = combat
	self.movement = movement
	self.ready = {}
	self.index = 1
	self.lastCast = 0
	self.lastHaki = 0
	for _, key in ipairs(SKILL_KEYS) do
		self.ready[key] = 0
	end
	return self
end

function Abilities:press(key, holdTime)
	local manager = game:GetService("VirtualInputManager")
	local held = holdTime or 0.06
	local ok = pcall(function()
		manager:SendKeyEvent(true, key, false, game)
		task.wait(held)
		manager:SendKeyEvent(false, key, false, game)
	end)
	return ok
end

function Abilities:onCooldown(key)
	local ready = self.ready[key] or 0
	return os.clock() < ready
end

function Abilities:startCooldown(key)
	self.ready[key] = os.clock() + (COOLDOWNS[key] or 8)
end

function Abilities:cast(key)
	if self:onCooldown(key) then
		return false
	end
	local ok = self:press(key)
	if ok then
		self:startCooldown(key)
		self.state:increment("attacks")
	end
	return ok
end

function Abilities:rotation(target)
	if not self.state:enabled("AutoSkill") then
		return false
	end
	local delay = self.state:get("SkillDelay") or 0.35
	if os.clock() - self.lastCast < delay then
		return false
	end
	self.lastCast = os.clock()
	for _ = 1, #SKILL_KEYS do
		local key = SKILL_KEYS[self.index]
		self.index = (self.index % #SKILL_KEYS) + 1
		if not self:onCooldown(key) then
			if target then
				local origin = Services.originOf(target)
				if origin then
					self.movement:faceToward(origin)
				end
			end
			return self:cast(key)
		end
	end
	return false
end

function Abilities:haki()
	if os.clock() - self.lastHaki < 2 then
		return false
	end
	self.lastHaki = os.clock()
	return self:press(HAKI_KEY)
end

function Abilities:raceAbility()
	if self:onCooldown(RACE_KEY) then
		return false
	end
	local ok = self:press(RACE_KEY)
	if ok then
		self:startCooldown(RACE_KEY)
		self.state:record("race ability used")
	end
	return ok
end

function Abilities:shoot()
	local gun = self.combat:equipBestGun()
	if not gun then
		return false
	end
	self.remotes:fire("LeftClickRemote")
	return pcall(function()
		Services.VirtualUser:CaptureController()
		Services.VirtualUser:ClickButton1(Vector2.new(0, 0))
	end)
end

function Abilities:gunLoop()
	if not self.state:enabled("AutoAttackGun") then
		return false
	end
	local target = self.combat:nearestTarget(260)
	if not target then
		return false
	end
	local origin = Services.originOf(target)
	if origin then
		self.combat:aimAt(origin)
	end
	return self:shoot()
end

function Abilities:hakiLoop()
	if not self.state:enabled("AutoHaki") then
		return false
	end
	return self:haki()
end

function Abilities:remaining()
	local parts = {}
	for _, key in ipairs(SKILL_KEYS) do
		local left = math.max(0, math.floor((self.ready[key] or 0) - os.clock()))
		parts[#parts + 1] = string.format("%s:%ds", key.Name, left)
	end
	return table.concat(parts, " ")
end

function Abilities:reset()
	for _, key in ipairs(SKILL_KEYS) do
		self.ready[key] = 0
	end
	self.index = 1
end

return Abilities
end

__modules["actions"] = function()
local Services = __require("services")
local Data = __require("data")

local Actions = {}
Actions.__index = Actions

function Actions.new(app)
	local self = setmetatable({}, Actions)
	self.app = app
	self.boatCache = nil
	return self
end

function Actions:player()
	return Services.LocalPlayer
end

function Actions:record(message)
	if self.app and self.app.state then
		self.app.state:record(message)
	end
end

function Actions:JoinAPI()
	local url = self.app.config.identity.ApiUrl
	self:record("api " .. url)
	if setclipboard then
		pcall(setclipboard, url)
	end
	return url
end

function Actions:BuyItem(name)
	if type(name) ~= "string" then
		return false
	end
	local ok = self.app.remotes:invoke("CommF", "BuyItem", name)
	self:record("buy " .. name)
	return ok ~= nil
end

function Actions:TPTrialArea(area)
	if not area then
		return false
	end
	local position = nil
	if type(area) == "table" and area.Position then
		position = area.Position
	elseif type(area) == "string" then
		for _, sea in pairs(Data.Islands) do
			if sea[area] then
				position = sea[area].Position
				break
			end
		end
	end
	if position then
		self.app.movement:teleportTo(position)
		return true
	end
	return self.app.remotes:invoke("CommF", "teleport", tostring(area)) ~= nil
end

function Actions:CraftPrehistoricItem(item)
	local ok = self.app.remotes:craft(item or "Prehistoric")
	self:record("crafted " .. tostring(item or "Prehistoric"))
	return ok ~= nil
end

function Actions:StatusServer()
	return string.format("%s | %d players", tostring(game.JobId), #Services.Players:GetPlayers())
end

function Actions:GetAllBoats()
	if self.boatCache then
		return self.boatCache
	end
	local list = {}
	for _, name in ipairs(Data.BoatsList or {}) do
		list[#list + 1] = name
	end
	if #list == 0 then
		for _, boat in ipairs({ "Sloop", "Speed Boat", "Fishing Boat", "Pirate Ship" }) do
			list[#list + 1] = boat
		end
	end
	self.boatCache = list
	return list
end

function Actions:RemoveEffects()
	for _, child in ipairs(Services.Lighting:GetChildren()) do
		if child:IsA("BlurEffect") or child:IsA("ColorCorrectionEffect") or child:IsA("SunRaysEffect") then
			child.Enabled = false
		end
	end
	self:record("effects removed")
	return true
end

function Actions:PlayerStatus()
	return self.app.state:summary()
end

function Actions:InitTempleOfTime()
	local ok = self.app.awakenings:templeClock("Start", 1)
	self:record("temple of time initialised")
	return ok ~= nil
end

function Actions:GetStatsInfo()
	return string.format("level %d points %d", Services.level(), self.app.inventory:statPoints())
end

function Actions:GetPlayerList()
	local names = {}
	for _, player in ipairs(Services.Players:GetPlayers()) do
		if player ~= Services.LocalPlayer then
			names[#names + 1] = string.format("%s (%d)", player.Name, Services.distanceTo(Services.originOf(player.Character) or Services.position()))
		end
	end
	return table.concat(names, "\n")
end

function Actions:GetFruitStock()
	local stock = self.app.remotes:invoke("CommF", "GetFruitStock")
	if type(stock) == "table" then
		local names = {}
		for _, entry in ipairs(stock) do
			names[#names + 1] = type(entry) == "table" and tostring(entry.Name) or tostring(entry)
		end
		return table.concat(names, ", ")
	end
	return "stock unavailable"
end

function Actions:GetFruitSpawnStatus()
	local fruit = self.app.farm:nearbyFruit(2000)
	if fruit then
		return string.format("%s at %d studs", fruit.Name, Services.distanceTo(Services.originOf(fruit) or Services.position()))
	end
	return "no fruit nearby"
end

function Actions:AutoStats()
	return self.app.inventory:statsLoop()
end

function Actions:BribeLeviathan()
	local ok = self.app.remotes:invoke("CommF", "Leviathan", "Bribe")
	self:record("leviathan bribe")
	return ok ~= nil
end

function Actions:TeleportJobID(jobId)
	if type(jobId) ~= "string" or #jobId < 8 then
		return false
	end
	pcall(function()
		Services.TeleportService:TeleportToPlaceInstance(game.PlaceId, jobId, Services.LocalPlayer)
	end)
	self:record("teleport to job " .. jobId)
	return true
end

function Actions:TeleportQuantumPremium()
	local url = self.app.config.identity.Cdn .. "QuantumPremium.json"
	local ok, payload = pcall(function()
		return Services.HttpService:JSONDecode(game:HttpGet(url))
	end)
	if not ok or type(payload) ~= "table" or not payload.jobId then
		Services.notify("premium server list unavailable")
		return false
	end
	return self:TeleportJobID(payload.jobId)
end

function Actions:HopToFruit()
	local fruit = self.app.farm:nearbyFruit(2000)
	if fruit then
		self.app.movement:tweenTo(Services.originOf(fruit) or Services.position(), 320)
		return true
	end
	return self.app.movement:hopServer()
end

function Actions:StopAll()
	self.app:stop()
	return true
end

function Actions:ServerHop()
	return Services.serverHop()
end

function Actions:RejoinServer()
	pcall(function()
		Services.TeleportService:Teleport(game.PlaceId, Services.LocalPlayer)
	end)
	return true
end

function Actions:CleanMemory()
	pcall(collectgarbage)
	self:record("memory cleaned")
	return true
end

function Actions:ForceFPSBoost()
	if self.app.fx then
		self.app.fx:boost()
	end
	for _, child in ipairs(Services.Lighting:GetChildren()) do
		if child:IsA("BlurEffect") or child:IsA("DepthOfFieldEffect") or child:IsA("SunRaysEffect") then
			child.Enabled = false
		end
	end
	self:record("fps boost applied")
	return true
end

function Actions:SetWalkSpeed()
	local value = self.app.state:get("WalkSpeed") or 32
	local humanoid = Services.humanoid()
	if humanoid then
		humanoid.WalkSpeed = value
	end
	return value
end

function Actions:SetJumpPower()
	local value = self.app.state:get("JumpPower") or 50
	local humanoid = Services.humanoid()
	if humanoid then
		humanoid.JumpPower = value
		humanoid.UseJumpPower = true
	end
	return value
end

function Actions:ResetCharHead()
	local humanoid = Services.humanoid()
	if humanoid then
		pcall(function()
			humanoid.Health = 0
		end)
	end
	self:record("character reset")
	return true
end

local TOGGLE_ACTIONS = {
	ToggleAntiAFK = "AntiAFK",
	ToggleBlackScreen = "BlackScreen",
	ToggleWhiteScreen = "White_Screen",
	ToggleXray = "XrayVision",
	ToggleInfiniteZoom = "InfiniteZoom",
	ToggleDamageCounter = "DisableDamageCounter",
	ToggleNotifications = "DisableNotifications",
	ToggleHopAdmin = "HopWhenAdmin",
	ToggleWalkInWater = "WalkInWater",
	ToggleUpgradeDragonTalon = "AutoUpgradeDragonTalon",
}

function Actions:Toggle(key)
	local toggle = TOGGLE_ACTIONS[key]
	if not toggle then
		return false
	end
	local value = not self.app.state:enabled(toggle)
	self.app.state:set(toggle, value)
	return value
end

function Actions:ToggleAntiAFK()
	return self:Toggle("ToggleAntiAFK")
end

function Actions:ToggleBlackScreen()
	return self:Toggle("ToggleBlackScreen")
end

function Actions:ToggleWhiteScreen()
	return self:Toggle("ToggleWhiteScreen")
end

function Actions:ToggleXray()
	return self:Toggle("ToggleXray")
end

function Actions:ToggleInfiniteZoom()
	return self:Toggle("ToggleInfiniteZoom")
end

function Actions:ToggleDamageCounter()
	return self:Toggle("ToggleDamageCounter")
end

function Actions:ToggleNotifications()
	return self:Toggle("ToggleNotifications")
end

function Actions:ToggleHopAdmin()
	return self:Toggle("ToggleHopAdmin")
end

function Actions:ToggleWalkInWater()
	return self:Toggle("ToggleWalkInWater")
end

function Actions:ToggleUpgradeDragonTalon()
	return self:Toggle("ToggleUpgradeDragonTalon")
end

function Actions:OnCamLockToggle(value)
	self.app.state:set("CamLock", value ~= false)
	return true
end

function Actions:OnFastModeToggle(value)
	self.app.state:set("AutoFastMode", value ~= false)
	return true
end

function Actions:OnSpectateToggle(value)
	self.app.state:set("SpectatePlayer", value ~= false)
	return true
end

function Actions:OnTPPlayerToggle(value)
	self.app.state:set("TeleporttoPlayer", value ~= false)
	return true
end

function Actions:OnAutoHop30Mins(value)
	self.app.state:set("AutoHopwhen30mins", value ~= false)
	return true
end

function Actions:OnAutoLoadScript(value)
	self:record("auto load " .. tostring(value))
	return true
end

function Actions:SendDataLogNow()
	local url = self.app.state:get("DataLogWebhookUrl")
	if type(url) == "string" and #url > 8 then
		self.app.state:setWebhook(url)
	end
	self.app.state:enqueueWebhook(self.app.state:summary())
	self.app.state:flushWebhook()
	return true
end

function Actions:SendTestWebhook()
	local url = self.app.state:get("Webhook") or ""
	if #url > 8 then
		self.app.state:setWebhook(url)
	end
	self.app.state:enqueueWebhook("test webhook from Quantum Onyx")
	self.app.state:flushWebhook()
	self:record("test webhook queued")
	return true
end

function Actions:BuyCyborgRace()
	return self:BuyItem("Cyborg")
end

function Actions:BuyGhoulRace()
	return self:BuyItem("Ghoul")
end

function Actions:BuyNewBoat()
	return self.app.shop:buyBoat()
end

function Actions:BuyTrinket()
	return self:BuyItem("Trinket")
end

function Actions:BuySelectedFruit()
	local choice = self.app.state:get("SelectFruitDealerFruit")
	local list = Data.DealerFruitList or {}
	local name = type(choice) == "string" and choice or list[1]
	if not name then
		return false
	end
	return self:BuyItem(name)
end

function Actions:CraftScroll()
	local choice = self.app.state:get("SelectScrollType")
	local list = Data.ScrollList or {}
	local name = type(choice) == "string" and choice or list[1]
	if not name then
		return false
	end
	return self:CraftPrehistoricItem(name)
end

function Actions:FuseTrinket()
	self.app.remotes:invoke("CommF", "Trinket", "Fuse")
	self:record("trinket fused")
	return true
end

function Actions:FuseTrinkets()
	return self:FuseTrinket()
end

function Actions:RefineTrinket()
	self.app.remotes:invoke("CommF", "Trinket", "Refine")
	self:record("trinket refined")
	return true
end

function Actions:ChangeDracoRace()
	self.app.remotes:invoke("CommF", "ChangeRace", "Draco")
	self:record("draco race change requested")
	return true
end

function Actions:GetPlayerHunterQuest()
	self.app.remotes:invoke("CommF", "EliteHunter")
	return true
end

function Actions:JoinRaidBossServer()
	return Services.serverHop()
end

function Actions:UnlockDungeonDifficulty()
	return self.app.awakenings:raiseDifficulty()
end

function Actions:OpenAwakenings()
	return self.app.awakenings:loop()
end

function Actions:RedeemAllCodes()
	local codes = { "Sub2Flame", "Sub2Daigrock", "Sub2Fer999", "Enyu_is_Pro", "Magicbus", "THECLOWN" }
	for _, code in ipairs(codes) do
		self.app.remotes:invoke("CommF", "RedeemCode", code)
	end
	self:record("codes redeemed")
	return true
end

function Actions:OpenDevConsole()
	self.app.state:record("dev console requested")
	Services.notify("dev console: check Status tab")
	return true
end

local PLACES = {
	TPDojoTrainer = { Island = "Kingdom of Rose", Npc = "Dojo" },
	TPDragonHunter = { Island = "Haunted Castle", Npc = "Dragon Hunter" },
	TPDragonWizard = { Island = "Haunted Castle", Npc = "Dragon Wizard" },
	TPRaceDoor = { Island = "Kingdom of Rose", Npc = "Race" },
	TPDungeonBack = { Island = "Castle on the Sea", Npc = "Dungeon" },
	TPDungeonHub = { Island = "Castle on the Sea", Npc = "Dungeon" },
	TPAdvFruitDealer = { Island = "Kingdom of Rose", Npc = "Fruit" },
	OpenFishIndex = { Island = "Port Town", Npc = "Fishing" },
	OpenHakiColors = { Island = "Kingdom of Rose", Npc = "Haki" },
	OpenTitleNames = { Island = "Kingdom of Rose", Npc = "Title" },
	OpenNormalFruitShop = { Island = "Kingdom of Rose", Npc = "Fruit" },
	OpenAdvFruitShop = { Island = "Castle on the Sea", Npc = "Fruit" },
	OpenTrinketMergeGUI = { Island = "Hydra Island", Npc = "Trinket" },
	OpenTrinketRefineGUI = { Island = "Hydra Island", Npc = "Trinket" },
	OpenTrinketScrapGUI = { Island = "Hydra Island", Npc = "Trinket" },
}

for actionName, place in pairs(PLACES) do
	Actions[actionName] = function(self)
		local position = self.app.farm:islandPosition(place.Island)
		if position then
			self.app.movement:tweenTo(position, 340)
		end
		local npcs = Services.Workspace:FindFirstChild("NPCs")
		if npcs then
			for _, npc in ipairs(npcs:GetChildren()) do
				if string.find(npc.Name, place.Npc, 1, true) then
					local origin = Services.originOf(npc)
					if origin then
						self.app.movement:tweenTo(origin, 300)
					end
					for _, prompt in ipairs(npc:GetDescendants()) do
						if prompt:IsA("ProximityPrompt") then
							pcall(function()
								fireproximityprompt(prompt)
							end)
							break
						end
					end
					break
				end
			end
		end
		self:record(actionName .. " -> " .. place.Npc)
		return true
	end
end

return Actions
end

__modules["autobuy"] = function()
local Services = __require("services")

local AutoBuy = {}
AutoBuy.__index = AutoBuy

local STYLES = {
	{ Name = "Black Leg", Setting = "BuyBlackLeg", Price = 1500000, Npc = "Black Leg Dealer" },
	{ Name = "Electro", Setting = "BuyElectro", Price = 500000, Npc = "Electro Dealer" },
	{ Name = "Fishman Karate", Setting = "BuyFishmanKarate", Price = 750000, Npc = "Fishman Karate Teacher" },
	{ Name = "Superhuman", Setting = "BuySuperhuman", Price = 3000000, Npc = "Martial Arts Teacher" },
	{ Name = "Death Step", Setting = "BuyDeathStep", Price = 2500000, Npc = "Death Step Dealer" },
	{ Name = "Sharkman Karate", Setting = "BuySharkmanKarate", Price = 2500000, Npc = "Sharkman Karate Teacher" },
	{ Name = "Electric Claw", Setting = "BuyElectricClaw", Price = 3000000, Npc = "Electric Claw Dealer" },
	{ Name = "Dragon Talon", Setting = "BuyDragonTalon", Price = 5000000, Npc = "Dragon Talon Teacher" },
	{ Name = "Sanguine Art", Setting = "BuySanguineArt", Price = 5000000, Npc = "Sanguine Art Master" },
	{ Name = "Godhuman", Setting = "BuyGodhuman", Price = 5000000, Npc = "Ancient Monk" },
}

local SCROLLS = {
	{ Name = "Raid Scroll", Price = 100000, Requirement = "Microchip" },
	{ Name = "Race Scroll", Price = 250000, Requirement = "Awakening" },
}

local SWORDS = {
	{ Name = "Legendary Sword", Dealer = "Legendary Sword Dealer", Island = "Kingdom of Rose" },
	{ Name = "Shark Saw", Dealer = "Sword Dealer", Island = "Underwater City" },
	{ Name = "Rengoku", Dealer = "Sword Dealer", Island = "Kingdom of Rose" },
}

function AutoBuy.new(state, remotes, movement, inventory)
	local self = setmetatable({}, AutoBuy)
	self.state = state
	self.remotes = remotes
	self.movement = movement
	self.inventory = inventory
	self.owned = {}
	self.lastAction = 0
	self.pending = nil
	return self
end

function AutoBuy:beli()
	local data = Services.LocalPlayer and Services.LocalPlayer:FindFirstChild("Data")
	local beli = data and data:FindFirstChild("Beli")
	return beli and beli.Value or 0
end

function AutoBuy:has(name)
	local character = Services.character()
	local backpack = Services.LocalPlayer:FindFirstChild("Backpack")
	for _, container in ipairs({ character, backpack }) do
		if container then
			for _, item in ipairs(container:GetChildren()) do
				if string.find(item.Name, name, 1, true) then
					return item
				end
			end
		end
	end
	return nil
end

function AutoBuy:npcs()
	return Services.Workspace:FindFirstChild("NPCs")
end

function AutoBuy:findNpc(name)
	local npcs = self:npcs()
	if not npcs then
		return nil
	end
	for _, npc in ipairs(npcs:GetChildren()) do
		if string.find(npc.Name, name, 1, true) then
			return npc
		end
	end
	return nil
end

function AutoBuy:talkTo(npc)
	local origin = Services.originOf(npc)
	if origin and Services.distanceTo(origin) > 20 then
		self.movement:tweenTo(origin, 300)
		task.wait(0.3)
	end
	for _, descendant in ipairs(npc:GetDescendants()) do
		if descendant:IsA("ProximityPrompt") then
			pcall(function()
				fireproximityprompt(descendant)
			end)
			return true
		end
		if descendant:IsA("ClickDetector") then
			pcall(function()
				fireclickdetector(descendant)
			end)
			return true
		end
	end
	return false
end

function AutoBuy:chooseOption(keyword)
	local playerGui = Services.LocalPlayer and Services.LocalPlayer:FindFirstChild("PlayerGui")
	if not playerGui then
		return false
	end
	for _, gui in ipairs(playerGui:GetDescendants()) do
		if gui:IsA("TextButton") and gui.Visible then
			if string.find(gui.Text or gui.Name, keyword, 1, true) then
				pcall(function()
					gui:Activate()
				end)
				return true
			end
		end
	end
	return false
end

function AutoBuy:buyStyle(entry)
	if self.owned[entry.Name] then
		return false
	end
	if self:beli() < entry.Price then
		return false
	end
	local npc = self:findNpc(entry.Npc) or self:findNpc("Dealer") or self:findNpc("Teacher")
	if not npc then
		return false
	end
	self:talkTo(npc)
	task.wait(0.4)
	self:chooseOption(entry.Name)
	if self.remotes:invoke("CommF", "BuyItem", entry.Name) then
		self.owned[entry.Name] = true
		self.state:record("bought " .. entry.Name)
		return true
	end
	return false
end

function AutoBuy:buyScroll(entry)
	if self:beli() < entry.Price then
		return false
	end
	if not self:has(entry.Requirement) and entry.Requirement ~= "Microchip" then
		return false
	end
	local npc = self:findNpc("Scroll") or self:findNpc("Merchant")
	if not npc then
		return self.remotes:invoke("CommF", "BuyItem", entry.Name) ~= nil
	end
	self:talkTo(npc)
	task.wait(0.3)
	self:chooseOption(entry.Name)
	self.state:record("bought " .. entry.Name)
	return true
end

function AutoBuy:buySword(entry)
	local npc = self:findNpc(entry.Dealer)
	if not npc then
		self.remotes:invoke("CommF", "teleport", entry.Island)
		return false
	end
	self:talkTo(npc)
	task.wait(0.4)
	self:chooseOption(entry.Name)
	self.state:record("checked sword dealer for " .. entry.Name)
	return true
end

function AutoBuy:loop()
	if os.clock() - self.lastAction < 2.5 then
		return false
	end
	for _, entry in ipairs(STYLES) do
		if self.state:enabled(entry.Setting) and not self.owned[entry.Name] then
			self.lastAction = os.clock()
			return self:buyStyle(entry)
		end
	end
	if self.state:enabled("AutoCraftScrolls") then
		for _, scroll in ipairs(SCROLLS) do
			if (self.state:get("CraftScrollAmount") or 0) > 0 then
				self.lastAction = os.clock()
				return self:buyScroll(scroll)
			end
		end
	end
	if self.state:enabled("SelectLegendarySword") then
		self.lastAction = os.clock()
		return self:buySword(SWORDS[1])
	end
	if self.state:enabled("AutoBuyChip") then
		if not self:has("Microchip") and self:beli() >= 100000 then
			self.lastAction = os.clock()
			return self.remotes:invoke("CommF", "BuyItem", "Microchip") ~= nil
		end
	end
	if self.state:enabled("AutoBuyTrinkets") and self:beli() >= 250000 then
		self.lastAction = os.clock()
		return self.remotes:invoke("CommF", "BuyItem", "Trinket") ~= nil
	end
	if self.state:enabled("AutoBuyEnchancementColor") and self:beli() >= 500000 then
		self.lastAction = os.clock()
		return self.remotes:invoke("CommF", "BuyItem", "Enhancement Color") ~= nil
	end
	return false
end

function AutoBuy:ownedList()
	local names = {}
	for name, value in pairs(self.owned) do
		if value then
			names[#names + 1] = name
		end
	end
	table.sort(names)
	return table.concat(names, ", ")
end

return AutoBuy
end

__modules["awakenings"] = function()
local Services = __require("services")

local Awakenings = {}
Awakenings.__index = Awakenings

local PIECES = { "Right Arm", "Left Arm", "Right Leg", "Left Leg", "Torso" }
local AWAKENER = "Awakener"

function Awakenings.new(state, remotes, movement)
	local self = setmetatable({}, Awakenings)
	self.state = state
	self.remotes = remotes
	self.movement = movement
	self.unlocked = {}
	self.difficulty = nil
	self.lastAttempt = 0
	return self
end

function Awakenings:awakener()
	local npcs = Services.Workspace:FindFirstChild("NPCs")
	if not npcs then
		return nil
	end
	for _, child in ipairs(npcs:GetChildren()) do
		if string.find(child.Name, AWAKENER, 1, true) or string.find(child.Name, "Mysterious", 1, true) then
			return child
		end
	end
	return nil
end

function Awakenings:approach()
	local npc = self:awakener()
	if not npc then
		return false
	end
	local origin = Services.originOf(npc)
	if not origin then
		return false
	end
	if Services.distanceTo(origin) > 20 then
		self.movement:tweenTo(origin, 300)
		task.wait(0.4)
	end
	local prompt = npc:FindFirstChildWhichIsA("ProximityPrompt", true)
	if prompt then
		pcall(function()
			fireproximityprompt(prompt)
		end)
	end
	return true
end

function Awakenings:refreshUnlockables()
	local data = self.remotes:unlockables()
	if type(data) ~= "table" then
		return self.unlocked
	end
	for _, entry in ipairs(data) do
		local name = type(entry) == "table" and entry.Name or tostring(entry)
		if name then
			self.unlocked[name] = true
		end
	end
	return self.unlocked
end

function Awakenings:unlockPiece(piece)
	if self.unlocked[piece] then
		return false
	end
	if os.clock() - self.lastAttempt < 2 then
		return false
	end
	self.lastAttempt = os.clock()
	self:approach()
	local ok = self.remotes:invoke("CommF", "Awaken", piece)
	if ok then
		self.unlocked[piece] = true
		self.state:record("awakened " .. piece)
		return true
	end
	return false
end

function Awakenings:loop()
	if not self.state:enabled("OpenAwakenings") then
		return false
	end
	self:refreshUnlockables()
	for _, piece in ipairs(PIECES) do
		if not self.unlocked[piece] then
			return self:unlockPiece(piece)
		end
	end
	if not self.difficulty then
		self.difficulty = self.remotes:unlockDifficulty("Simulation", "Challenge")
		if self.difficulty then
			self.state:record("challenge difficulty unlocked")
			return true
		end
	end
	return false
end

function Awakenings:raiseDifficulty()
	local ok = self.remotes:invoke("CommF", "UnlockNext")
	if ok then
		self.state:record("difficulty raised")
	end
	return ok ~= nil
end

function Awakenings:progress()
	local total = 0
	for _, piece in ipairs(PIECES) do
		if self.unlocked[piece] then
			total = total + 1
		end
	end
	return string.format("%d/%d pieces", total, #PIECES)
end

function Awakenings:templeClock(action, value)
	return self.remotes:templeClock(action, value)
end

return Awakenings
end

__modules["bosses"] = function()
local Services = __require("services")
local Data = __require("data")

local Bosses = {}
Bosses.__index = Bosses

local SPAWNS = {}

for seaName, list in pairs(Data.BossList) do
	for _, row in ipairs(list) do
		SPAWNS[#SPAWNS + 1] = {
			Level = row[1],
			Name = row[2],
			Quest = row[3],
			Part = row[4],
			Position = row[5] and row[5].Position or nil,
			Timer = 300,
			Priority = math.clamp(math.floor(row[1] / 150) + 1, 1, 7),
			Sea = seaName,
		}
	end
end

table.sort(SPAWNS, function(a, b)
	return a.Level < b.Level
end)

function Bosses.new(state, remotes, movement, combat)
	local self = setmetatable({}, Bosses)
	self.state = state
	self.remotes = remotes
	self.movement = movement
	self.combat = combat
	self.seen = {}
	self.killed = {}
	self.lastSweep = 0
	return self
end

function Bosses:hopNames()
	local names = {}
	for _, name in ipairs(Data.BossHopNames or {}) do
		names[#names + 1] = name
	end
	if #names == 0 then
		for name in pairs(Data.BossMap or {}) do
			names[#names + 1] = name
		end
	end
	return names
end

function Bosses:knownNames()
	local names = {}
	for _, name in ipairs(Data.BossNames or {}) do
		names[#names + 1] = name
	end
	return names
end

function Bosses:present(name)
	for _, mob in ipairs(Services.enemies()) do
		if string.find(mob.Name, name, 1, true) then
			return mob
		end
	end
	local npcs = Services.Workspace:FindFirstChild("NPCs")
	if npcs then
		for _, npc in ipairs(npcs:GetChildren()) do
			if string.find(npc.Name, name, 1, true) and Services.isAlive(npc) then
				return npc
			end
		end
	end
	return nil
end

function Bosses:available()
	local list = {}
	for _, spawn in ipairs(SPAWNS) do
		local boss = self:present(spawn.Name)
		if boss then
			list[#list + 1] = { spawn = spawn, boss = boss }
		end
	end
	table.sort(list, function(a, b)
		return a.spawn.Priority > b.spawn.Priority
	end)
	return list
end

function Bosses:hunt(entry)
	local origin = Services.originOf(entry.boss)
	if not origin then
		return false
	end
	if Services.distanceTo(origin) > 400 then
		if entry.spawn.Quest then
			self.remotes:startQuest(entry.spawn.Quest, entry.spawn.Part)
		end
		return true
	end
	self.combat:fight(entry.boss, 120)
	if not Services.isAlive(entry.boss) then
		self.killed[entry.spawn.Name] = os.clock()
		self.state:increment("bosses")
		self.state:record("killed " .. entry.spawn.Name)
	end
	return true
end

function Bosses:loop()
	if os.clock() - self.lastSweep < 1.2 then
		return false
	end
	self.lastSweep = os.clock()
	if not (self.state:enabled("AutoFarmBoss") or self.state:enabled("AutoKillAllBosses")) then
		return false
	end
	local list = self:available()
	for _, entry in ipairs(list) do
		local killedAt = self.killed[entry.spawn.Name]
		if not killedAt or os.clock() - killedAt > entry.spawn.Timer then
			return self:hunt(entry)
		end
	end
	return false
end

function Bosses:timers()
	local parts = {}
	for _, spawn in ipairs(SPAWNS) do
		local killedAt = self.killed[spawn.Name]
		local left = killedAt and math.max(0, math.floor(spawn.Timer - (os.clock() - killedAt))) or spawn.Timer
		parts[#parts + 1] = string.format("%s:%ds", spawn.Name, left)
		if #parts >= 8 then
			break
		end
	end
	return table.concat(parts, " ")
end

function Bosses:priorityList()
	local names = {}
	for index = #SPAWNS, 1, -1 do
		local spawn = SPAWNS[index]
		if spawn.Priority >= 5 then
			names[#names + 1] = spawn.Name
			if #names >= 10 then
				break
			end
		end
	end
	return table.concat(names, ", ")
end

function Bosses:forLevel()
	local level = Services.level()
	local list = {}
	for _, spawn in ipairs(SPAWNS) do
		if spawn.Level >= level - 50 and spawn.Level <= level + 100 then
			list[#list + 1] = spawn.Name
		end
	end
	return table.concat(list, ", ")
end

function Bosses:count()
	return #SPAWNS
end

return Bosses
end

__modules["combat"] = function()
local Services = __require("services")

local Combat = {}
Combat.__index = Combat

local MELEE = {
	"Superhuman", "Godhuman", "Sanguine Art", "Dragon Talon", "Electric Claw",
	"Sharkman Karate", "Death Step", "Fishman Karate", "Black Leg", "Electro",
}

local SWORDS = { "Cursed Dual Katana", "Dark Blade", "True Triple Katana", "Legendary Sword", "Saber" }

function Combat.new(state, remotes, movement)
	local self = setmetatable({}, Combat)
	self.state = state
	self.remotes = remotes
	self.movement = movement
	self.lastAttack = 0
	self.lastSkill = 0
	self.skillIndex = 1
	self.target = nil
	return self
end

function Combat:backpack()
	return Services.LocalPlayer and Services.LocalPlayer:FindFirstChild("Backpack")
end

function Combat:findTool(name)
	local character = Services.character()
	local container = character and character:FindFirstChildOfClass("Tool")
	if container and container.Name == name then
		return container
	end
	local backpack = self:backpack()
	if backpack then
		local tool = backpack:FindFirstChild(name)
		if tool then
			return tool
		end
	end
	if character then
		local tool = character:FindFirstChild(name)
		if tool and tool:IsA("Tool") then
			return tool
		end
	end
	return nil
end

function Combat:equip(name)
	local tool = self:findTool(name)
	if not tool then
		return nil
	end
	local humanoid = Services.humanoid()
	if humanoid then
		pcall(function()
			humanoid:EquipTool(tool)
		end)
	end
	return tool
end

function Combat:equipBestMelee()
	for _, name in ipairs(MELEE) do
		local tool = self:equip(name)
		if tool then
			return tool
		end
	end
	return nil
end

function Combat:equipBestSword()
	for _, name in ipairs(SWORDS) do
		local tool = self:equip(name)
		if tool then
			return tool
		end
	end
	return nil
end

function Combat:equipBestGun()
	local gunNames = { "Tyrant", "Serpent Bow", "Dragonstorm", "Kabucha", "Cannon" }
	if self.state:enabled("SelectGunTyrant") then
		table.insert(gunNames, 1, "Tyrant")
	end
	for _, name in ipairs(gunNames) do
		local tool = self:equip(name)
		if tool then
			return tool
		end
	end
	return nil
end

function Combat:equippedTool()
	local character = Services.character()
	return character and character:FindFirstChildOfClass("Tool")
end

function Combat:activate(tool, key)
	if not tool then
		return false
	end
	local virtualUser = Services.VirtualUser
	if self.state:enabled("FastAttack") then
		local remote = self.remotes:resolve("RegisterAttack")
		if remote then
			self.remotes:fire("RegisterAttack", tool.Name)
		end
	end
	return pcall(function()
		virtualUser:CaptureController()
		virtualUser:ClickButton1(Vector2.new(0, 0))
		key = key or Enum.KeyCode.E
		virtualUser:Button1Down(Vector2.new(0, 0))
		virtualUser:Button1Up(Vector2.new(0, 0))
	end)
end

function Combat:attackOnce(target)
	local delay = self.state:get("FastAttackDelay") or 0.12
	local now = os.clock()
	if now - self.lastAttack < delay then
		return false
	end
	self.lastAttack = now
	local tool = self:equippedTool() or self:equipBestMelee()
	self:activate(tool, Enum.KeyCode.E)
	self.remotes:registerAttack()
	self.state:increment("attacks")
	if target then
		self.target = target
		local origin = Services.originOf(target)
		if origin then
			self.movement:faceToward(origin)
			if Services.distanceTo(origin) > 40 then
				self.movement:dashTo(origin)
			end
		end
	end
	return true
end

function Combat:useSkill()
	local delay = self.state:get("SkillDelay") or 0.35
	local now = os.clock()
	if now - self.lastSkill < delay then
		return false
	end
	self.lastSkill = now
	local keycodes = { Enum.KeyCode.Z, Enum.KeyCode.X, Enum.KeyCode.C, Enum.KeyCode.V }
	local key = keycodes[self.skillIndex]
	self.skillIndex = (self.skillIndex % #keycodes) + 1
	local virtualUser = Services.VirtualUser
	return pcall(function()
		virtualUser:CaptureController()
		game:GetService("VirtualInputManager"):SendKeyEvent(true, key, false, game)
		task.wait(0.05)
		game:GetService("VirtualInputManager"):SendKeyEvent(false, key, false, game)
	end)
end

function Combat:aimAt(position)
	local camera = Services.Workspace.CurrentCamera
	if camera and position then
		camera.CFrame = CFrame.new(camera.CFrame.Position, position)
	end
end

function Combat:nearestTarget(maxDistance)
	local best, bestDistance = nil, maxDistance or 200
	for _, mob in ipairs(Services.enemies()) do
		local origin = Services.originOf(mob)
		if origin then
			local distance = Services.distanceTo(origin)
			if distance < bestDistance then
				best, bestDistance = mob, distance
			end
		end
	end
	return best, bestDistance
end

function Combat:fight(target, maxDistance)
	if not target or not Services.isAlive(target) then
		return false
	end
	local origin = Services.originOf(target)
	if not origin then
		return false
	end
	self.target = target
	self:aimAt(origin)
	if Services.distanceTo(origin) > (maxDistance or 40) then
		self.movement:dashTo(origin)
	end
	self:attackOnce(target)
	if self.state:enabled("AutoSkill") then
		self:useSkill()
	end
	return true
end

function Combat:bringMobs(radius)
	local root = Services.rootPart()
	if not root then
		return 0
	end
	local limit = self.state:get("BringMobsDistance") or 30
	local pulled = 0
	for _, mob in ipairs(Services.enemies()) do
		local origin = Services.originOf(mob)
		if origin and Services.distanceTo(origin) > limit then
			local direction = (root.Position - origin).Unit
			local mobRoot = Services.rootOf(mob)
			if mobRoot then
				pcall(function()
					mobRoot.CFrame = CFrame.new(origin + direction * math.max(limit - 2, 2))
				end)
				pulled = pulled + 1
			end
		end
	end
	return pulled
end

function Combat:bossPresent(names)
	for _, mob in ipairs(Services.enemies()) do
		for _, name in ipairs(names) do
			if string.find(mob.Name, name, 1, true) then
				return mob
			end
		end
	end
	return nil
end

return Combat
end

__modules["config"] = function()
local Config = {}

Config.identity = {
	Name = "Quantum Onyx",
	Version = "3.0.0",
	ApiUrl = "https://api.quantumonyx.cc",
	Cdn = "https://raw.githubusercontent.com/flazhy/QuantumOnyx/main/",
	DataModule = "Util/BloxFruitModule/Preload/Data.lua",
	VisualsModule = "Util/BloxFruitModule/Preload/Visuals.lua",
	SettingsFile = "QuantumOnyx.json",
}

Config.defaults = {
	AutoFarmLevel = false,
	AutoFarmBoss = false,
	AutoKillAllBosses = false,
	AutoChest = false,
	AutoHopChest = false,
	AutoFarmPirateRaid = false,
	AutoFactoryRaid = false,
	AutoSeaBeast = false,
	AutoSoulReaper = false,
	AutoBartiloQuest = false,
	AutoQuestBlaze = false,
	AutoCompleteSecretQuests = false,
	AutoTaskEliteHunter = false,
	AutoTrickOrTreat = false,
	AutoCollectPumpkin = false,
	AutoCraftScrolls = false,
	AutoRollFruit = false,
	AutoStoreFruit = false,
	AutoUnstoreBelowFruit = false,
	AutoBuyMelee = false,
	AutoBuyChip = false,
	AutoBuyEnchancementColor = false,
	AutoBuyNewBoatWhendies = false,
	AutoBuyTrinkets = false,
	AutoMasterySwords = false,
	AutoStats = false,
	AutoSetSpawnPoint = false,
	AutoBoatSail = false,
	AutoFindKitsuneIsland = false,
	AutoFindMirageIsland = false,
	AutoTeleportKitsune = false,
	AutoTeleportMirage = false,
	AutoGetAnglerQuest = false,
	AutoSellFish = false,
	AutoAttack = false,
	AutoAttackGun = false,
	AutoHaki = false,
	AutoSkill = false,
	FastAttack = false,
	BringMobs = false,
	BoatProtect = false,
	OpenAwakenings = false,
	ESPPlayer = false,
	ESPIsland = false,
	ESPMyBoat = false,
	ChestESP = false,
	ESPChest = false,
	FruitESP = false,
	ESP_Berries = false,
	ESP_Pumpkins = false,
	ESP_RealFruits = false,
	ESP_CursedSnowman = false,
	ESP_HalloweenBossesPortal = false,
	HopIfNoBerries = false,
	HopIfNoFruit = false,
	HopWhenAdmin = false,
	LogToWebhook = false,
	FastAttackDelay = 0.12,
	SkillDelay = 0.35,
	HopDelay = 6,
	ChestTargetTime = 12,
	ChestNearTime = 3,
	ChestHopCount = 8,
	BringMobsDistance = 30,
	CraftScrollAmount = 1,
	PointsSlider = 100,
	StatTarget = "Melee",
	FruitCheck = "All",
	ChestFilterType = "All",
	ChestType = "All",
	Chest = "All",
	BoatSelected = 1,
	Sea1 = true,
	Sea2 = false,
	Sea3 = false,
	SelectGunTyrant = false,
	SelectLegendarySword = false,
	BuyBlackLeg = false,
	BuyDeathStep = false,
	BuyDragonTalon = false,
	BuyElectricClaw = false,
	BuyElectro = false,
	BuyFishmanKarate = false,
	BuyGodhuman = false,
	BuySanguineArt = false,
	BuySharkmanKarate = false,
	BuySuperhuman = false,
}

Config.uiGenerated = {
	AcceptQuests = false,
	AntiAFK = false,
	AutoActivateObservationHaki = false,
	AutoActiveRaceV4 = false,
	AutoActiveRacenear = false,
	AutoAfkJoinBossRaid = false,
	AutoAfkJoinCastleRaid = false,
	AutoAfkJoinEliteHunter = false,
	AutoAfkJoinFactoryRaid = false,
	AutoAgility = false,
	AutoAwaken = false,
	AutoBerrySafe = false,
	AutoBlueMoonFarm = false,
	AutoBuyFruitDealer = false,
	AutoCDKQuest = false,
	AutoCardsDungeon = false,
	AutoChooseGear = false,
	AutoCleanMemory = false,
	AutoCollectBones = false,
	AutoCollectEgg = false,
	AutoCollectFireFlowers = false,
	AutoCompleteDracoTrial = false,
	AutoCraftBait = false,
	AutoCursedCaptain = false,
	AutoDarkbeard = false,
	AutoDeathStep = false,
	AutoDoughKing = false,
	AutoDragonTalon = false,
	AutoDungeonFull = false,
	AutoDungeonShrine = false,
	AutoElectricClaw = false,
	AutoFarm = false,
	AutoFarmBones = false,
	AutoFarmObservation = false,
	AutoFarmPrince = false,
	AutoFarmSeaEvents = false,
	AutoFastMode = false,
	AutoFindLeviatan = false,
	AutoFindPrehistoricIsland = false,
	AutoFinishTrial = false,
	AutoFullyPullLever = false,
	AutoFuseTrinkets = false,
	AutoGetChest = false,
	AutoGetCyborgRace = false,
	AutoGetDBV2 = false,
	AutoGetGhoulRace = false,
	AutoGetSkullGuitar = false,
	AutoGreybeard = false,
	AutoHopwhen30mins = false,
	AutoIgnoreSeaEventsLeviathan = false,
	AutoKenV2 = false,
	AutoKillLeviathan = false,
	AutoKillPlayerinTrial = false,
	AutoLawRaid = false,
	AutoLoadScriptonLoad = false,
	AutoLookMoon = false,
	AutoMaterial = false,
	AutoOpenColorsTask = false,
	AutoPray = false,
	AutoPurpleBelt = false,
	AutoRaidFull = false,
	AutoRefineTrinkets = false,
	AutoRengoku = false,
	AutoRipIndra = false,
	AutoSail = false,
	AutoSailbacktoTiki = false,
	AutoScrapTrinkets = false,
	AutoSecondSea = false,
	AutoSharkAnchor = false,
	AutoSharkmanKarate = false,
	AutoSkills = false,
	AutoSlap = false,
	AutoStartRaceV2 = false,
	AutoStartRaceV3 = false,
	AutoTTK = false,
	AutoTeleportPrehistoric = false,
	AutoThirdSea = false,
	AutoTrainGear = false,
	AutoTrialDracoTP = false,
	AutoTryLuck = false,
	AutoTushita = false,
	AutoTyrantOfTheSkies = false,
	AutoUnlockDifficulties = false,
	AutoUnlockSaber = false,
	AutoUpgradeDragonTalon = false,
	AutoUseRodSkill = false,
	AutoVolcanicEvent = false,
	AutoWebhook = false,
	AutoWhiteBelt = false,
	AutoYama = false,
	Auto_Fishing = false,
	Auto_Random_Surprise = false,
	Autostopraid = false,
	BlackScreen = false,
	BloxFruitDelay = 0,
	BloxFruitKeys = "Z",
	BoatPosY = 0,
	BringMonster = false,
	BringMonsterRadius = 150,
	BuyAbility = "Geppo",
	BuyAccessories = "",
	BuyGear = false,
	BuyLegendSword = false,
	BuyTTK = false,
	BypassGetQuest = false,
	BypassTP = false,
	CamLock = false,
	CardsSelection = "",
	CollectAzure = false,
	CompleteCitizenQuest = false,
	DataLogInterval = 1,
	DataLogWebhookUrl = "",
	Defense = false,
	DemonFruit = false,
	DisableDamageCounter = false,
	DisableNotifications = false,
	DodgeTerror = false,
	DodgefSeabeast = false,
	DragonstormMode = "Spread Damage",
	DummyTraining = false,
	EnableAimbot = false,
	FarmMode = "Quest",
	FastSettings = "Fast Attack",
	ForceAnchoredY = false,
	FragsCap = 1000,
	GetBossQuest = false,
	GetRainbowHaki = false,
	Gun = false,
	GunDelay = 0,
	GunKeys = "Z",
	GunSelect = "Slingshot",
	HealthMob = 15,
	HoldTime_C = 0,
	HoldTime_F = 0,
	HoldTime_V = 0,
	HoldTime_X = 0,
	HoldTime_Z = 0,
	IgnoreCakePrince = false,
	IgnoreDoughChaliceFarm = false,
	IgnoreMaterialFarmGuitar = false,
	InfiniteZoom = false,
	InstantKillLateIslands = false,
	JobID = "",
	JumpPower = 50,
	ManualBoatSpeed = 20,
	ManualIncreaseBoatSpeed = false,
	MasteryFarm = false,
	Melee = false,
	MeleeDelay = 0,
	MeleeKeys = "Z",
	NoFog = false,
	NpcTween = "",
	PosMethod = "Above",
	PosY = 0,
	ProtectBoat = false,
	QuantumAttack = false,
	QuantumPremium = "",
	QuestDebounce = false,
	QuestFarmMode = "Double Quest",
	Random_Auto = false,
	RemoveAnimationFast = false,
	RemoveObservationEffect = false,
	ResetPlayerdestroyboat = false,
	SailTargetBoat = "My Boat",
	ScrollCraftAmount = 1,
	SeaEventTargets = "",
	SeaLevelSelected = "",
	SelectBoss = "",
	SelectBosstoHop = "",
	SelectFruitDealerFruit = "Buddha-Buddha",
	SelectGunBlaze = "",
	SelectMaterial = "",
	SelectMelee = "",
	SelectPlayer = "",
	SelectRaid = "",
	SelectScrollType = "Common Scroll",
	SelectSkills = "Blox Fruit",
	SelectSwordMastery = 100,
	SelectWeapon = "Melee",
	SelectedBait = "",
	SelectedRod = "",
	SendWebhookDataLog = false,
	SendWebhookFarmsAll = false,
	SendWebhookInventory = false,
	SendWebhookKitsune = false,
	SendWebhookLevelUp = false,
	SendWebhookMirage = false,
	SendWebhookPrehistoric = false,
	SendWebhookRolledFruit = false,
	SendWebhookStoreFruit = false,
	SetAzureEmber = 1,
	ShootAmount = 1,
	ShootGunBlaze = false,
	ShootGunTyrant = false,
	ShootGunVolcano = false,
	SpectatePlayer = false,
	SpeedBoat = 10,
	StartObsHop = false,
	StopChest = false,
	StopHopChestIfChalice = false,
	StopHopEliteIfChalice = false,
	Sword = false,
	SwordDelay = 0,
	SwordKeys = "Z",
	TPtoNPC = false,
	TeamSelectLoad = "",
	TeleportIslandSelect = "walang kayo sorry",
	TeleportToIsland = false,
	TeleporttoPlayer = false,
	TradeAzureEmber = false,
	TrainMethod = "Bones",
	TweenMGear = false,
	TweenSpeed = 10,
	Tweenfruit = false,
	UseDragonSforSeabeasts = false,
	WalkSpeed = 50,
	Water = false,
	Webhook = "",
	WebhookPingId = "",
	WebhookPingOnEvents = false,
	WebhookPingOnMythical = false,
	White_Screen = false,
	XrayVision = false,
	attackmobs = false,
	attackplayers = false,
	checknearestdist = 1000,
}

for key, value in pairs(Config.uiGenerated) do
	if Config.defaults[key] == nil then
		Config.defaults[key] = value
	end
end

Config.statOrder = { "Melee", "Defense", "Sword", "Gun", "Demon Fruit" }

Config.chestBlacklist = {}

Config.islands = {
	Sea1 = { "Starter Island", "Marine Ford", "Pirate Village", "Desert", "Snow Island", "Frozen Village", "Sky Island", "Prison", "Colosseum" },
	Sea2 = { "Kingdom of Rose", "Green Zone", "Graveyard", "Snow Mountain", "Hot and Cold", "Cursed Ship", "Ice Castle", "Forgotten Island", "Underwater City" },
	Sea3 = { "Port Town", "Hydra Island", "Great Tree", "Haunted Castle", "Sea of Treats", "Castle on the Sea", "Tiki Outpost", "Floating Turtle" },
}

Config.bosses = {
	"Cyborg", "Saber Expert", "The Gorilla King", "Bobby", "The Saw", "Yeti", "Mob Leader",
	"Vice Admiral", "Warden", "Chief Warden", "Swan", "Magma Admiral", "Fishman Lord",
	"Wysper", "Thunder God", "Cyborg Trainer", "Diamond", "Jeremy", "Fajita", "Don Swan",
	"Smoke Admiral", "Cursed Captain", "Darkbeard", "Order", "Awakened Ice Admiral",
	"Tide Keeper", "Kaido", "Kitsune", "Longma", "Soul Reaper", "Rip Indra", "Stone",
}

Config.secretQuests = {
	{ Name = "Trial of the Forgotten", Island = "Forgotten Island", Npc = "Ancient One" },
	{ Name = "Whispers of the Deep", Island = "Underwater City", Npc = "Drowned Scholar" },
	{ Name = "Ashes of the Castle", Island = "Haunted Castle", Npc = "Cursed Knight" },
	{ Name = "Frostbound Oath", Island = "Ice Castle", Npc = "Frost Sentinel" },
	{ Name = "Ember Vow", Island = "Castle on the Sea", Npc = "Ember Priest" },
	{ Name = "Silent Tide", Island = "Tiki Outpost", Npc = "Tide Herald" },
}

return Config
end

__modules["cursedship"] = function()
local Services = __require("services")

local CursedShip = {}
CursedShip.__index = CursedShip

local HAUNTS = {
	{ Name = "Cursed Ship", Island = "Cursed Ship", Chests = 6 },
	{ Name = "Ice Castle", Island = "Ice Castle", Chests = 5 },
	{ Name = "Graveyard", Island = "Graveyard", Chests = 4 },
	{ Name = "Haunted Castle", Island = "Haunted Castle", Chests = 7 },
	{ Name = "Forgotten Island", Island = "Forgotten Island", Chests = 3 },
}

local DOOR_NAMES = { "SkippedDoor", "SkipDoor", "Door", "Portal" }

function CursedShip.new(state, remotes, movement, combat)
	local self = setmetatable({}, CursedShip)
	self.state = state
	self.remotes = remotes
	self.movement = movement
	self.combat = combat
	self.visited = {}
	self.index = 1
	self.lastDoor = 0
	return self
end

function CursedShip:doors()
	local found = {}
	for _, object in ipairs(Services.Workspace:GetDescendants()) do
		for _, name in ipairs(DOOR_NAMES) do
			if string.find(object.Name, name, 1, true) and (object:IsA("BasePart") or object:IsA("Model")) then
				found[#found + 1] = object
				break
			end
		end
	end
	return found
end

function CursedShip:openDoor(door)
	if os.clock() - self.lastDoor < 0.8 then
		return false
	end
	self.lastDoor = os.clock()
	local origin = Services.originOf(door) or (door:IsA("BasePart") and door.Position)
	if not origin then
		return false
	end
	if Services.distanceTo(origin) > 20 then
		self.movement:tweenTo(origin, 300)
	end
	for _, descendant in ipairs(door:GetDescendants()) do
		if descendant:IsA("ProximityPrompt") then
			pcall(function()
				fireproximityprompt(descendant)
			end)
			return true
		end
	end
	local part = door:IsA("BasePart") and door or door.PrimaryPart
	if part then
		pcall(function()
			part.CanCollide = false
		end)
	end
	self.state:record("opened " .. door.Name)
	return true
end

function CursedShip:doorLoop()
	if not self.state:enabled("AutoFarmLevel") then
		return false
	end
	local doors = self:doors()
	local root = Services.rootPart()
	if not root then
		return false
	end
	local nearest, bestDistance = nil, 160
	for _, door in ipairs(doors) do
		local origin = Services.originOf(door) or (door:IsA("BasePart") and door.Position)
		if origin then
			local distance = Services.distanceTo(origin)
			if distance < bestDistance then
				nearest, bestDistance = door, distance
			end
		end
	end
	if nearest then
		return self:openDoor(nearest)
	end
	return false
end

function CursedShip:haunt()
	local haunt = HAUNTS[self.index]
	if not haunt then
		self.index = 1
		return nil
	end
	return haunt
end

function CursedShip:sweep(haunt)
	local chestFolder = Services.Workspace:FindFirstChild("Chests")
	if not chestFolder then
		return false
	end
	local best, bestDistance = nil, math.huge
	for _, chest in ipairs(chestFolder:GetChildren()) do
		local origin = Services.originOf(chest)
		if origin then
			local distance = Services.distanceTo(origin)
			if distance < bestDistance then
				best, bestDistance = chest, distance
			end
		end
	end
	if best then
		self.movement:tweenTo(Services.originOf(best), 320)
		task.wait(0.3)
		return true
	end
	return false
end

function CursedShip:loop()
	if not (self.state:enabled("AutoChest") or self.state:enabled("AutoFarmLevel")) then
		return false
	end
	if self:doorLoop() then
		return true
	end
	local haunt = self:haunt()
	if not haunt then
		return false
	end
	if not self.visited[haunt.Name] then
		self.visited[haunt.Name] = true
		self.remotes:invoke("CommF", "teleport", haunt.Island)
		self.state:record("sweeping " .. haunt.Name)
		self.index = self.index + 1
		return true
	end
	if self:sweep(haunt) then
		return true
	end
	self.index = self.index + 1
	return false
end

function CursedShip:collectMaterials()
	local names = { "Bones", "Ectoplasm", "Archaeologist's Tablet" }
	local collected = {}
	for _, name in ipairs(names) do
		local remaining = self.remotes:invoke("CommF", "GetUnlockables", name)
		collected[name] = remaining ~= nil
	end
	return collected
end

function CursedShip:status()
	local parts = {}
	for _, haunt in ipairs(HAUNTS) do
		parts[#parts + 1] = string.format("%s:%s", haunt.Name, self.visited[haunt.Name] and "done" or "open")
	end
	return table.concat(parts, " ")
end

return CursedShip
end

__modules["data"] = function()
return {
	QUESTS = {
		Sea_1 = {
			{1, 9, "Team-dependent", "Team-dependent", 1},
			{10, 14, "Monkey", "JungleQuest", 1},
			{15, 29, "Gorilla", "JungleQuest", 2, "The Gorilla King", 20},
			{30, 39, "Pirate", "BuggyQuest1", 1},
			{40, 59, "Brute", "BuggyQuest1", 2, "Chef", 55},
			{60, 74, "Desert Bandit", "DesertQuest", 1},
			{75, 89, "Desert Officer", "DesertQuest", 2},
			{90, 99, "Snow Bandit", "SnowQuest", 1},
			{100, 119, "Snowman", "SnowQuest", 2, "Yeti", 105},
			{120, 149, "Chief Petty Officer", "MarineQuest2", 1, "Vice Admiral", 130},
			{150, 174, "Sky Bandit", "SkyQuest", 1},
			{175, 189, "Dark Master", "SkyQuest", 2},
			{190, 209, "Prisoner", "PrisonerQuest", 1},
			{210, 224, "Dangerous Prisoner", "PrisonerQuest", 2},
			{225, 249, "Ruthless Prisoner", "ImpelQuest", 1, "Warden", 230},
			{250, 274, "Toga Warrior", "ColosseumQuest", 1},
			{275, 299, "Gladiator", "ColosseumQuest", 2},
			{300, 324, "Military Soldier", "MagmaQuest", 1},
			{325, 374, "Military Spy", "MagmaQuest", 2, "Magma Admiral", 350},
			{375, 399, "Fishman Warrior", "FishmanQuest", 1},
			{400, 449, "Fishman Commando", "FishmanQuest", 2, "Fishman Lord", 425},
			{450, 474, "God's Guard", "SkyExp1Quest", 1},
			{475, 524, "Shanda", "SkyExp1Quest", 2, "Wysper", 500},
			{525, 549, "Royal Squad", "SkyExp2Quest", 1},
			{550, 624, "Royal Soldier", "SkyExp2Quest", 2, "Thunder God", 575},
			{625, 649, "Galley Pirate", "FountainQuest", 1},
			{650, 9999, "Galley Captain", "FountainQuest", 2, "Cyborg", 675},
		},
		Sea_2 = {
			{700, 724, "Raider", "Area1Quest", 1},
			{725, 774, "Mercenary", "Area1Quest", 2, "Diamond", 750},
			{775, 799, "Swan Pirate", "Area2Quest", 1},
			{800, 874, "Factory Staff", "Area2Quest", 2, "Jeremy", 850},
			{875, 899, "Marine Lieutenant", "MarineQuest3", 1},
			{900, 949, "Marine Captain", "MarineQuest3", 2, "Orbitus", 925},
			{950, 974, "Zombie", "ZombieQuest", 1},
			{975, 999, "Vampire", "ZombieQuest", 2},
			{1000, 1049, "Snow Trooper", "SnowMountainQuest", 1},
			{1050, 1099, "Winter Warrior", "SnowMountainQuest", 2},
			{1100, 1124, "Lab Subordinate", "IceSideQuest", 1},
			{1125, 1174, "Horned Warrior", "IceSideQuest", 2, "Smoke Admiral", 1150},
			{1175, 1199, "Magma Ninja", "FireSideQuest", 1},
			{1200, 1249, "Lava Pirate", "FireSideQuest", 2},
			{1250, 1274, "Ship Deckhand", "ShipQuest1", 1},
			{1275, 1299, "Ship Engineer", "ShipQuest1", 2},
			{1300, 1324, "Ship Steward", "ShipQuest2", 1},
			{1325, 1349, "Ship Officer", "ShipQuest2", 2},
			{1350, 1374, "Arctic Warrior", "FrostQuest", 1},
			{1375, 1424, "Snow Lurker", "FrostQuest", 2, "Awakened Ice Admiral", 1400},
			{1425, 1449, "Sea Soldier", "ForgottenQuest", 1},
			{1450, 9999, "Water Fighter", "ForgottenQuest", 2, "Tide Keeper", 1475},
		},
		Sea_3 = {
			{1500, 1524, "Pirate Millionaire", "PiratePortQuest", 1},
			{1525, 1574, "Pistol Billionaire", "PiratePortQuest", 2, "Stone", 1550},
			{1575, 1599, "Dragon Crew Warrior", "DragonCrewQuest", 1},
			{1600, 1624, "Dragon Crew Archer", "DragonCrewQuest", 2},
			{1625, 1649, "Hydra Enforcer", "VenomCrewQuest", 1},
			{1650, 1699, "Venomous Assailant", "VenomCrewQuest", 2, "Hydra Leader", 1675},
			{1700, 1724, "Marine Commodore", "MarineTreeIsland", 1},
			{1725, 1774, "Marine Rear Admiral", "MarineTreeIsland", 2, "Kilo Admiral", 1750},
			{1775, 1799, "Fishman Raider", "DeepForestIsland3", 1},
			{1800, 1824, "Fishman Captain", "DeepForestIsland3", 2},
			{1825, 1849, "Forest Pirate", "DeepForestIsland", 1},
			{1850, 1899, "Mythological Pirate", "DeepForestIsland", 2, "Captain Elephant", 1875},
			{1900, 1924, "Jungle Pirate", "DeepForestIsland2", 1},
			{1925, 1974, "Musketeer Pirate", "DeepForestIsland2", 2, "Beautiful Pirate", 1950},
			{1975, 1999, "Reborn Skeleton", "HauntedQuest1", 1},
			{2000, 2024, "Living Zombie", "HauntedQuest1", 2},
			{2025, 2049, "Demonic Soul", "HauntedQuest2", 1},
			{2050, 2074, "Posessed Mummy", "HauntedQuest2", 2},
			{2075, 2099, "Peanut Scout", "NutsIslandQuest", 1},
			{2100, 2124, "Peanut President", "NutsIslandQuest", 2},
			{2125, 2149, "Ice Cream Chef", "IceCreamIslandQuest", 1},
			{2150, 2199, "Ice Cream Commander", "IceCreamIslandQuest", 2, "Cake Queen", 2175},
			{2200, 2224, "Cookie Crafter", "CakeQuest1", 1},
			{2225, 2249, "Cake Guard", "CakeQuest1", 2},
			{2250, 2274, "Baking Staff", "CakeQuest2", 1},
			{2275, 2299, "Head Baker", "CakeQuest2", 2},
			{2300, 2324, "Cocoa Warrior", "ChocQuest1", 1},
			{2325, 2349, "Chocolate Bar Battler", "ChocQuest1", 2},
			{2350, 2374, "Sweet Thief", "ChocQuest2", 1},
			{2375, 2399, "Candy Rebel", "ChocQuest2", 2},
			{2400, 2424, "Candy Pirate", "CandyQuest1", 1},
			{2425, 2449, "Snow Demon", "CandyQuest1", 2},
			{2450, 2474, "Isle Outlaw", "TikiQuest1", 1},
			{2475, 2499, "Island Boy", "TikiQuest1", 2},
			{2500, 2524, "Sun-kissed Warrior", "TikiQuest2", 1},
			{2525, 2549, "Isle Champion", "TikiQuest2", 2},
			{2550, 2574, "Serpent Hunter", "TikiQuest3", 1},
			{2575, 2599, "Skull Slayer", "TikiQuest3", 2},
			{2600, 2624, "Reef Bandit", "SubmergedQuest1", 1},
			{2625, 2649, "Coral Pirate", "SubmergedQuest1", 2},
			{2650, 2674, "Sea Chanter", "SubmergedQuest2", 1},
			{2675, 2699, "Ocean Prophet", "SubmergedQuest2", 2},
			{2700, 2724, "High Disciple", "SubmergedQuest3", 1},
			{2725, 9999, "Grand Devotee", "SubmergedQuest3", 2},
		}
	},
	BossList = {
		Sea_1 = {
			{20, "The Gorilla King", "JungleQuest", 3, CFrame.new(-1602, 37, 153)},
			{55, "Chef", "BuggyQuest1", 3, CFrame.new(-1140, 5, 3827)},
			{105, "Yeti", "SnowQuest", 3, CFrame.new(1387, 87, -1298)},
			{130, "Vice Admiral", "MarineQuest2", 2, CFrame.new(-5036, 29, 4325)},
			{230, "Warden", "ImpelQuest", 2, CFrame.new(5192, 3, 686)},
			{230, "Chief Warden", "ImpelQuest", 2, CFrame.new(5192, 3, 686)},
			{240, "Swan", "ImpelQuest", 2, CFrame.new(5192, 3, 686)},
			{350, "Magma Admiral", "MagmaQuest", 3, CFrame.new(-5315, 12, 8517)},
			{425, "Fishman Lord", "FishmanQuest", 3, CFrame.new(61123, 18, 1569)},
			{500, "Wysper", "SkyExp1Quest", 3, CFrame.new(-7862, 5546, -380)},
			{575, "Thunder God", "SkyExp2Quest", 3, CFrame.new(-7903, 5636, -1411)},
			{675, "Cyborg", "FountainQuest", 3, CFrame.new(5258, 39, 4050)},
		},
		Sea_2 = {
			{750, "Diamond", "Area1Quest", 3, CFrame.new(-428, 73, 1835)},
			{850, "Jeremy", "Area2Quest", 3, CFrame.new(637, 73, 918)},
			{925, "Orbitus", "MarineQuest3", 3, CFrame.new(-2442, 73, -3218)},
			{1150, "Smoke Admiral", "IceSideQuest", 3, CFrame.new(-5429, 16, -5298)},
			{1400, "Awakened Ice Admiral", "FrostQuest", 3, CFrame.new(5669, 29, -6483)},
			{1475, "Tide Keeper", "ForgottenQuest", 3, CFrame.new(-3054, 237, -10145)},
		},
		Sea_3 = {
			{1550, "Stone", "PiratePortQuest", 3, CFrame.new(-290, 44, 5580)},
			{1675, "Hydra Leader", "VenomCrewQuest", 3, CFrame.new(5230, 604, 345)},
			{1750, "Kilo Admiral", "MarineTreeIsland", 3, CFrame.new(2179, 29, -6740)},
			{1875, "Captain Elephant", "DeepForestIsland", 3, CFrame.new(-13233, 332, -7626)},
			{1950, "Beautiful Pirate", "DeepForestIsland2", 3, CFrame.new(-12682, 391, -9902)},
			{2175, "Cake Queen", "IceCreamIslandQuest", 3, CFrame.new(-819, 65, -10967)},
		}
	},
	MaterialEnemies = {
		Sea_1 = {
			["Angel Wings"] = { "Shanda", "Royal Squad", "Royal Soldier", "Wysper", "Thunder God" },
			["Leather + Scrap Metal"] = { "Brute", "Pirate" },
			["Magma Ore"] = { "Military Soldier", "Military Spy", "Magma Admiral" },
			["Fish Tail"] = { "Fishman Warrior", "Fishman Commando", "Fishman Lord" },
		},
		Sea_2 = {
			["Leather + Scrap Metal"] = { "Marine Captain" },
			["Magma Ore"] = { "Magma Ninja", "Lava Pirate" },
			["Ectoplasm"] = { "Ship Deckhand", "Ship Engineer", "Ship Steward", "Ship Officer" },
			["Mystic Droplet"] = { "Water Fighter" },
			["Radioactive Material"] = { "Factory Staff" },
			["Vampire Fang"] = { "Vampire" },
		},
		Sea_3 = {
			["Leather + Scrap Metal"] = { "Jungle Pirate" },
			["Demonic Wisp"] = { "Demonic Soul" },
			["Fish Tail"] = { "Fishman Raider", "Fishman Captain" },
			["Conjured Cocoa"] = { "Chocolate Bar Battler", "Cocoa Warrior" },
			["Dragon Scale"] = { "Dragon Crew Archer", "Dragon Crew Warrior" },
			["Gunpowder"] = { "Pistol Billionaire" },
			["Mini Tusk"] = { "Mythological Pirate" },
			["Nightmare Catcher"] = { "Reborn Skeleton", "Living Zombie" },
			["Volt Capsule"] = { "Sea Chanter", "Ocean Prophet" },
		}
	},
	Materials = {
		Sea_1 = { "Leather + Scrap Metal", "Angel Wings", "Magma Ore", "Fish Tail" },
		Sea_2 = { "Leather + Scrap Metal", "Radioactive Material", "Ectoplasm", "Mystic Droplet", "Magma Ore", "Vampire Fang" },
		Sea_3 = { "Leather + Scrap Metal", "Demonic Wisp", "Conjured Cocoa", "Dragon Scale", "Gunpowder", "Fish Tail", "Mini Tusk", "Nightmare Catcher", "Volt Capsule" }
	},
	BossNames = {
		Sea_1 = { "The Gorilla King", "Chef", "Yeti", "Vice Admiral", "Warden", "Chief Warden", "Swan", "Magma Admiral", "Fishman Lord", "Wysper", "Thunder God", "Cyborg", "Saw" },
		Sea_2 = { "Diamond", "Jeremy", "Orbitus", "Smoke Admiral", "Awakened Ice Admiral", "Tide Keeper", "Don Swan" },
		Sea_3 = { "Stone", "Hydra Leader", "Kilo Admiral", "Captain Elephant", "Beautiful Pirate", "Cake Queen" }
	},
	MeleeNames = {
		Sea_1 = { "Black Leg", "Electro", "Fishman Karate" },
		Sea_2 = { "Death Step", "Dragon Claw", "Sharkman Karate", "Superhuman" },
		Sea_3 = { "Dragon Talon", "Electric Claw", "Godhuman", "Sanguine Art" }
	},
	Melees = {
		["Black Leg"] = {
			Model = "Dark Step Teacher",
			Npc = "Dark Step Teacher",
			npc = "Dark Step Teacher",
			CFrame = CFrame.new(-1147.284, 4.752, 3816.326),
			cframe = CFrame.new(-1147.284, 4.752, 3816.326),
			Remote = { "BuyBlackLeg" },
			remote = { "BuyBlackLeg" },
			Sea = 1
		},
		["Electro"] = {
			Model = "Mad Scientist",
			Npc = "Mad Scientist",
			npc = "Mad Scientist",
			CFrame = CFrame.new(-4842.112, 717.670, -2623.149),
			cframe = CFrame.new(-4842.112, 717.670, -2623.149),
			Remote = { "BuyElectro" },
			remote = { "BuyElectro" },
			Sea = 1
		},
		["Fishman Karate"] = {
			Model = "Water Kung-fu Teacher",
			Npc = "Water Kung-fu Teacher",
			npc = "Water Kung-fu Teacher",
			CFrame = CFrame.new(61122.652, 18.497, 1568.351),
			cframe = CFrame.new(61122.652, 18.497, 1568.351),
			Remote = { "BuyFishmanKarate" },
			remote = { "BuyFishmanKarate" },
			Sea = 1
		},
		["Dragon Claw"] = {
			Model = "Sabi",
			Npc = "Sabi",
			npc = "Sabi",
			CFrame = CFrame.new(699.029, 185.661, 654.895),
			cframe = CFrame.new(699.029, 185.661, 654.895),
			CFrames = {
				Sea_2 = CFrame.new(699.029, 185.661, 654.895),
			},
			cframes = {
				Sea_2 = CFrame.new(699.029, 185.661, 654.895),
			},
			Remote = { { "BlackbeardReward", "DragonClaw", "1" }, { "BlackbeardReward", "DragonClaw", "2" } },
			remote = { { "BlackbeardReward", "DragonClaw", "1" }, { "BlackbeardReward", "DragonClaw", "2" } },
			Sea = 2
		},
		["Superhuman"] = {
			Model = "Martial Arts Master",
			Npc = "Martial Arts Master",
			npc = "Martial Arts Master",
			CFrame = CFrame.new(1377.125, 246.542, -5189.951),
			cframe = CFrame.new(1377.125, 246.542, -5189.951),
			CFrames = {
				Sea_2 = CFrame.new(1377.125, 246.542, -5189.951),
			},
			cframes = {
				Sea_2 = CFrame.new(1377.125, 246.542, -5189.951),
			},
			Remote = { "BuySuperhuman" },
			remote = { "BuySuperhuman" },
			Sea = 2
		},
		["Death Step"] = {
			Model = "Phoeyu, the Reformed",
			Npc = "Phoeyu, the Reformed",
			npc = "Phoeyu, the Reformed",
			CFrame = CFrame.new(6356.472, 296.100, -6762.771),
			cframe = CFrame.new(6356.472, 296.100, -6762.771),
			CFrames = {
				Sea_2 = CFrame.new(6356.472, 296.100, -6762.771),
			},
			cframes = {
				Sea_2 = CFrame.new(6356.472, 296.100, -6762.771),
			},
			Remote = { "BuyDeathStep" },
			remote = { "BuyDeathStep" },
			Sea = 2
		},
		["Sharkman Karate"] = {
			Model = "Sharkman Teacher",
			Npc = "Sharkman Teacher",
			npc = "Sharkman Teacher",
			CFrame = CFrame.new(-2599.622, 238.198, -10315.998),
			cframe = CFrame.new(-2599.622, 238.198, -10315.998),
			CFrames = {
				Sea_2 = CFrame.new(-2599.622, 238.198, -10315.998),
			},
			cframes = {
				Sea_2 = CFrame.new(-2599.622, 238.198, -10315.998),
			},
			Remote = { "BuySharkmanKarate" },
			remote = { "BuySharkmanKarate" },
			Sea = 2
		},
		["Electric Claw"] = {
			Model = "Previous Hero",
			Npc = "Previous Hero",
			npc = "Previous Hero",
			CFrame = CFrame.new(-10368.514, 331.788, -10134.120),
			cframe = CFrame.new(-10368.514, 331.788, -10134.120),
			CFrames = {
				Sea_3 = CFrame.new(-10368.514, 331.788, -10134.120),
			},
			cframes = {
				Sea_3 = CFrame.new(-10368.514, 331.788, -10134.120),
			},
			Remote = { "BuyElectricClaw" },
			remote = { "BuyElectricClaw" },
			Sea = 3
		},
		["Dragon Talon"] = {
			Model = "Uzoth",
			Npc = "Uzoth",
			npc = "Uzoth",
			CFrame = CFrame.new(-9515.372, 142.130, 5535.089),
			cframe = CFrame.new(-9515.372, 142.130, 5535.089),
			CFrames = {
				Sea_3 = CFrame.new(-9515.372, 142.130, 5535.089),
			},
			cframes = {
				Sea_3 = CFrame.new(-9515.372, 142.130, 5535.089),
			},
			Remote = { "BuyDragonTalon" },
			remote = { "BuyDragonTalon" },
			Sea = 3
		},
		["Godhuman"] = {
			Model = "Ancient Monk",
			Npc = "Ancient Monk",
			npc = "Ancient Monk",
			CFrame = CFrame.new(-12463.870, 374.910, -7523.770),
			cframe = CFrame.new(-12463.870, 374.910, -7523.770),
			CFrames = {
				Sea_3 = CFrame.new(-12463.870, 374.910, -7523.770),
			},
			cframes = {
				Sea_3 = CFrame.new(-12463.870, 374.910, -7523.770),
			},
			Remote = { "BuyGodhuman" },
			remote = { "BuyGodhuman" },
			Sea = 3
		},
		["Sanguine Art"] = {
			Model = "Shafi",
			Npc = "Shafi",
			npc = "Shafi",
			CFrame = CFrame.new(-16548.800, 12.000, 412.300),
			cframe = CFrame.new(-16548.800, 12.000, 412.300),
			CFrames = {
				Sea_3 = CFrame.new(-16548.800, 12.000, 412.300),
			},
			cframes = {
				Sea_3 = CFrame.new(-16548.800, 12.000, 412.300),
			},
			Remote = { { "BuySanguineArt", true }, { "BuySanguineArt" } },
			remote = { { "BuySanguineArt", true }, { "BuySanguineArt" } },
			Sea = 3
		},
	},
	ItemsToBuy = {
		["Frags"] = {
			["Race Rerol"] = { "BlackbeardReward", "Reroll", "2" },
			["Reset Stats"] = { "BlackbeardReward", "Refund", "2" }
		},
		["Ability"] = {
			["Geppo"] = { "BuyHaki", "Geppo" },
			["Buso Haki"] = { "BuyHaki", "Buso" },
			["Soru"] = { "BuyHaki", "Soru" },
			["Observation Haki"] = { "KenTalk", "Buy" }
		},
		["Gun"] = {
			["Slingshot"] = { "BuyItem", "Slingshot" },
			["Musket"] = { "BuyItem", "Musket" },
			["Flintlock"] = { "BuyItem", "Flintlock" },
			["Refined Slingshot"] = { "BuyItem", "Refined Flintlock" },
			["Refined Flintlock"] = { "BuyItem", "Refined Flintlock" },
			["Cannon"] = { "BuyItem", "Cannon" },
			["Kabucha"] = { "BlackbeardReward", "Slingshot", "1" },
			["Bizarre Rifle"] = { "Ectoplasm", "Buy", 1 }
		},
		["Accessory"] = {
			["Black Cape"] = { "Black Cape" },
			["Swordsman Hat"] = { "Swordsman Hat" },
			["Tomoe Ring"] = { "Tomoe Ring" }
		},
		["Sword"] = {
			["Cutlass"] = { "Cutlass" },
			["Katana"] = { "Katana" },
			["Iron Mace"] = { "Iron Mace" },
			["Dual Katana"] = { "Duel Katana" },
			["Triple Katana"] = { "Triple Katana" },
			["Pipe"] = { "Pipe" },
			["Dual-Headed Blade"] = { "Dual-Headed Blade" },
			["Bisento"] = { "Bisento" },
			["Soul Cane"] = { "Soul Cane" },
			["Pole v.2"] = { "ThunderGodTalk" }
		}
	},
	Islands = {
		["Sea 1"] = {
			["Pirate Starter"] = CFrame.new(1047, 15, 1506),
			["Marine Starter"] = CFrame.new(-2728, 25, 2056),
			["Middle Town"] = CFrame.new(-688, 15, 1585),
			["Jungle"] = CFrame.new(-1614, 37, 146),
			["Pirate Village"] = CFrame.new(-1173, 45, 3837),
			["Desert"] = CFrame.new(944, 21, 4373),
			["Frozen Village"] = CFrame.new(1298, 87, -1344),
			["Marine Fortress"] = CFrame.new(-4810, 21, 4359),
			["Colosseum"] = CFrame.new(-1535, 7, -3014),
			["Lower Skylands"] = CFrame.new(-4814, 718, -2551),
			["Skylands"] = CFrame.new(-4652, 873, -1754),
			["Upper Skylands"] = CFrame.new(-7895, 5547, -380),
			["Prison"] = CFrame.new(4870, 6, 736),
			["Magma Village"] = CFrame.new(-5290, 9, 8349),
			["Underwater City"] = CFrame.new(61164, 5, 1820),
			["Fountain City"] = CFrame.new(5757, 91, 4017),
			["Jean-Luc Island"] = CFrame.new(-2850, 7, 5355),
		},
		["Sea 2"] = {
			["The Cafe"] = CFrame.new(-382, 73, 290),
			["First Spot"] = CFrame.new(-11, 29, 2771),
			["Dark Arena"] = CFrame.new(3494, 13, -3259),
			["Don Swan Mansion"] = CFrame.new(-317, 331, 597),
			["Don Swan Room"] = CFrame.new(2285, 15, 905),
			["Green Zone"] = CFrame.new(-2258, 73, -2696),
			["Graveyard"] = CFrame.new(-5552, 194, -776),
			["Snow Mountain"] = CFrame.new(752, 408, -5277),
			["Hot and Cold"] = CFrame.new(-6008, 29, -5018),
			["Cursed Ship"] = CFrame.new(919, 125, 32869),
			["Ice Castle"] = CFrame.new(5505, 40, -6178),
			["Forgotten Island"] = CFrame.new(-3050, 240, -10178),
			["Remote Island"] = CFrame.new(4816, 8, 2863),
		},
		["Sea 3"] = {
			["Mansion"] = CFrame.new(-12471, 374, -7551),
			["Port Town"] = CFrame.new(-340, 21, 5524),
			["Great Tree"] = CFrame.new(2205, 22, -6766),
			["Castle On The Sea"] = CFrame.new(-4980, 314, -3018),
			["Hydra Island"] = CFrame.new(5294, 1005, 391),
			["Floating Turtle"] = CFrame.new(-12528, 332, -8658),
			["Haunted Castle"] = CFrame.new(-9517, 142, 5528),
			["Ice Cream Land"] = CFrame.new(-843, 66, -10944),
			["Peanut Land"] = CFrame.new(-2082, 38, -10190),
			["Cake Land"] = CFrame.new(-1897, 14, -11576),
			["Candy Cane Land"] = CFrame.new(-1094, 64, -14519),
			["Chocolate Land"] = CFrame.new(219, 127, -12604),
			["Tiki Outpost"] = CFrame.new(-16224, 9, 439),
		}
	},
	PortalLocations = {
		Sea_1 = {
			Vector3.new(-7894.62, 5545.49, -380.25),
			Vector3.new(-4607.82, 872.54, -1667.56),
			Vector3.new(61163.85, 11.76, 1819.78),
			Vector3.new(3876.28, 35.11, -1939.32)
		},
		Sea_2 = {
			Vector3.new(-288.46, 306.13, 598),
			Vector3.new(2284.91, 15.15, 905.48),
			Vector3.new(923.21, 126.98, 32852.83),
			Vector3.new(-6508.56, 89.03, -132.84)
		},
		Sea_3 = {
			Vector3.new(-5058.77, 314.52, -3155.88),
			Vector3.new(-12463.87, 374.91, -7523.77),
			Vector3.new(28282.57, 14896.85, 105.1),
			Vector3.new(5661.53, 1013.09, -334.96),
			Vector3.new(5319, 23, -93),
			Vector3.new(5651, 1018, -350),
			Vector3.new(28286, 14897, 103)
		}
	},
	SwordData = {
		["Dark Blade"] = { Rarity = "Mythical", Order = 1 },
		["True Triple Katana"] = { Rarity = "Mythical", Order = 1 },
		["Cursed Dual Katana"] = { Rarity = "Mythical", Order = 1 },
		["Hallow Scythe"] = { Rarity = "Mythical", Order = 1 },
		["Triple Dark Blade"] = { Rarity = "Mythical", Order = 1 },
		["Dog Blade"] = { Rarity = "Mythical", Order = 1 },

		["Rengoku"] = { Rarity = "Legendary", Order = 2 },
		["Yama"] = { Rarity = "Legendary", Order = 2 },
		["Tushita"] = { Rarity = "Legendary", Order = 2 },
		["Buddy Sword"] = { Rarity = "Legendary", Order = 2 },
		["Shark Anchor"] = { Rarity = "Legendary", Order = 2 },
		["Fox Lamp"] = { Rarity = "Legendary", Order = 2 },
		["Dragon Trident"] = { Rarity = "Legendary", Order = 2 },
		["Saber"] = { Rarity = "Legendary", Order = 2 },
		["Canvander"] = { Rarity = "Legendary", Order = 2 },
		["Dark Dagger"] = { Rarity = "Legendary", Order = 2 },
		["Dragonheart"] = { Rarity = "Legendary", Order = 2 },
		["Koko"] = { Rarity = "Legendary", Order = 2 },
		["Midnight Blade"] = { Rarity = "Legendary", Order = 2 },
		["Oroshi"] = { Rarity = "Legendary", Order = 2 },
		["Pole (1st Form)"] = { Rarity = "Legendary", Order = 2 },
		["Pole (2nd Form)"] = { Rarity = "Legendary", Order = 2 },
		["Saishi"] = { Rarity = "Legendary", Order = 2 },
		["Shizu"] = { Rarity = "Legendary", Order = 2 },
		["Longsword"] = { Rarity = "Legendary", Order = 2 },
		["Pipe"] = { Rarity = "Legendary", Order = 2 },
		["Soul Cane"] = { Rarity = "Legendary", Order = 2 },
		["Trident"] = { Rarity = "Legendary", Order = 2 },
		["Wardens Sword"] = { Rarity = "Legendary", Order = 2 },
		["Bisento"] = { Rarity = "Legendary", Order = 2 },
		["Triple Katana"] = { Rarity = "Legendary", Order = 2 },
		["Twin Hooks"] = { Rarity = "Legendary", Order = 2 },
		["Dual-Headed Blade"] = { Rarity = "Legendary", Order = 2 },
		["Flail"] = { Rarity = "Legendary", Order = 2 },
		["Gravity Blade"] = { Rarity = "Legendary", Order = 2 },

		["Spikey Trident"] = { Rarity = "Rare", Order = 3 },
		["Fishing Trophy"] = { Rarity = "Rare", Order = 3 },
		["Shark Saw"] = { Rarity = "Rare", Order = 3 },

		["Iron Mace"] = { Rarity = "Uncommon", Order = 4 },

		["Cutlass"] = { Rarity = "Common", Order = 5 },
		["Katana"] = { Rarity = "Common", Order = 5 },
		["Dual Katana"] = { Rarity = "Common", Order = 5 },
	},
	BoatsList = {
		'Dinghy',
		'PirateSloop',
		'PirateBrigade',
		'PirateGrandBrigade',
		'MarineSloop',
		'MarineBrigade',
		'MarineGrandBrigade',
		'Beast Hunter',
		'Lantern',
		'Guardian',
		'Grand Brigade',
		'Sloop',
		'The Sentinel'
	},
	ZoneList = {
		'Level 1',
		'Level 2',
		'Level 3',
		'Level 4',
		'Level 5',
		'Level 6',
		'Infinite'
	},
	SeaEventTargets = {
		"Terror Shark",
		"Sea Beast",
		"Shark",
		"Piranha",
		"Fish Crew Member",
		"Pirate Brigade",
		"Pirate Grand Brigade",
		"Ghost Ship"
	},
	RodsList = {
		"Fishing Rod",
		"Gold Rod",
		"Shark Rod",
		"Shell Rod",
		"Treasure Rod",
		"Shark (Corrupted)",
		"Shell (Celestial)"
	},
	BaitsList = {
		"Basic Bait",
		"Kelp Bait",
		"Good Bait",
		"Abyssal Bait",
		"Frozen Bait",
		"Epic Bait",
		"Carnivore Bait"
	},
	DungeonCards = {
		"Hyper",
		"Overflow",
		"Fortress",
		"Shadow",
		"Sniper",
		"Lifesteal",
		"Unbreakable",
		"Health",
		"Defense",
		"Armor",
		"Melee",
		"Sword",
		"Fruit",
		"Gun"
	},
	TrainMethods = {
		"Bones",
		"Cakes"
	},
	LegendarySwordNames = {
		"Shizu",
		"Oroshi",
		"Saishi"
	},
	BossHopNames = {
		"Greybeard",
		"Darkbeard",
		"Cursed Captain",
		"rip_indra True Form",
		"Soul Reaper",
		"Cake Prince",
		"Dough King",
		"Tyrant of the Skies"
	},
	BossMap = {
		["Greybeard"] = "Greybeard",
		["Darkbeard"] = "Darkbeard",
		["Cursed Captain"] = "CursedCaptain",
		["rip_indra True Form"] = "Ripindra",
		["Soul Reaper"] = "SoulReaper",
		["Cake Prince"] = "CakePrince",
		["Dough King"] = "DoughKing",
		["Tyrant of the Skies"] = "Tyrant"
	},
	ScrollList = {
		"Common Scroll",
		"Rare Scroll",
		"Legendary Scroll",
		"Mythical Scroll"
	},
	ChestTiers = {
		"Diamond",
		"Gold",
		"Silver"
	},
	IgnoreNPC = {
		"Quest",
		"Boat",
		"Home"
	},
	DracoSequence = {
		"Relic1",
		"EndRelic1",
		"Relic2",
		"EndRelic2",
		"Relic3",
		"EndRelic3"
	},
	SwordList = {
		"Shizu",
		"Saishi",
		"Oroshi"
	},
	DealerFruitList = {
		"Rocket-Rocket",
		"Spin-Spin",
		"Blade-Blade",
		"Spring-Spring",
		"Bomb-Bomb",
		"Smoke-Smoke",
		"Spike-Spike",
		"Flame-Flame",
		"Ice-Ice",
		"Sand-Sand",
		"Dark-Dark",
		"Eagle-Eagle",
		"Diamond-Diamond",
		"Light-Light",
		"Rubber-Rubber",
		"Ghost-Ghost",
		"Magma-Magma",
		"Quake-Quake",
		"Buddha-Buddha",
		"Love-Love",
		"Creation-Creation",
		"Spider-Spider",
		"Sound-Sound",
		"Phoenix-Phoenix",
		"Portal-Portal",
		"Lightning-Lightning",
		"Pain-Pain",
		"Blizzard-Blizzard",
		"Gravity-Gravity",
		"Mammoth-Mammoth",
		"T-Rex-T-Rex",
		"Dough-Dough",
		"Shadow-Shadow",
		"Venom-Venom",
		"Gas-Gas",
		"Spirit-Spirit",
		"Tiger-Tiger",
		"Yeti-Yeti",
		"Kitsune-Kitsune",
		"Control-Control",
		"Dragon-Dragon"
	}
}
end

__modules["esp"] = function()
local Services = __require("services")

local Esp = {}
Esp.__index = Esp

local COLORS = {
	player = Color3.fromRGB(90, 170, 255),
	chest = Color3.fromRGB(255, 200, 80),
	fruit = Color3.fromRGB(255, 100, 140),
	island = Color3.fromRGB(140, 255, 160),
	berry = Color3.fromRGB(200, 120, 255),
	snowman = Color3.fromRGB(120, 220, 255),
	boat = Color3.fromRGB(255, 150, 60),
}

function Esp.new(state)
	local self = setmetatable({}, Esp)
	self.state = state
	self.objects = {}
	self.camera = Services.Workspace.CurrentCamera
	return self
end

function Esp:drawing(kind, properties)
	if not Drawing then
		return nil
	end
	local object = Drawing.new(kind)
	for key, value in pairs(properties or {}) do
		object[key] = value
	end
	table.insert(self.objects, object)
	return object
end

function Esp:box(color)
	local outline = self:drawing("Square", { Thickness = 1, Color = color, Filled = false, Visible = false })
	local fill = self:drawing("Square", { Thickness = 1, Color = color, Filled = true, Transparency = 0.85, Visible = false })
	local label = self:drawing("Text", { Size = 14, Center = true, Outline = true, Color = color, Visible = false })
	return { outline = outline, fill = fill, label = label }
end

function Esp:clear()
	for _, object in ipairs(self.objects) do
		pcall(function()
			object:Remove()
		end)
	end
	self.objects = {}
end

function Esp:screenPosition(position)
	local screen, onScreen = self.camera:WorldToViewportPoint(position)
	if not onScreen then
		return nil
	end
	return Vector2.new(screen.X, screen.Y)
end

function Esp:render(entry, position, text, color, size)
	local screen = self:screenPosition(position)
	if not screen then
		entry.outline.Visible = false
		entry.fill.Visible = false
		entry.label.Visible = false
		return
	end
	local height = size or 60
	local width = height * 0.55
	entry.outline.Visible = true
	entry.outline.Size = Vector2.new(width, height)
	entry.outline.Position = Vector2.new(screen.X - width / 2, screen.Y - height / 2)
	entry.outline.Color = color
	entry.fill.Visible = true
	entry.fill.Size = entry.outline.Size
	entry.fill.Position = entry.outline.Position
	entry.fill.Color = color
	entry.label.Visible = true
	entry.label.Text = text
	entry.label.Position = Vector2.new(screen.X, screen.Y - height / 2 - 16)
	entry.label.Color = Color3.new(1, 1, 1)
end

function Esp:players()
	if not self.state:enabled("ESPPlayer") then
		return
	end
	for _, player in ipairs(Services.Players:GetPlayers()) do
		if player ~= Services.LocalPlayer then
			local character = player.Character
			local head = character and (character:FindFirstChild("Head") or Services.rootOf(character))
			if head then
				local entry = self.entries[player] or self:box(COLORS.player)
				self.entries[player] = entry
				local distance = math.floor(Services.distanceTo(head.Position))
				self:render(entry, head.Position, string.format("%s [%d]", player.Name, distance), COLORS.player, 64)
			end
		end
	end
end

function Esp:parts(folderName, enabledFlag, color, labelPrefix, size)
	if not self.state:enabled(enabledFlag) then
		return
	end
	local folder = Services.Workspace:FindFirstChild(folderName)
	if not folder then
		return
	end
	for _, item in ipairs(folder:GetChildren()) do
		local origin = Services.originOf(item) or (item:IsA("BasePart") and item.Position)
		if origin then
			local entry = self.entries[item] or self:box(color)
			self.entries[item] = entry
			local distance = math.floor(Services.distanceTo(origin))
			self:render(entry, origin, string.format("%s%s [%d]", labelPrefix or "", item.Name, distance), color, size or 40)
		end
	end
end

function Esp:islands()
	if not self.state:enabled("ESPIsland") then
		return
	end
	local map = Services.Workspace:FindFirstChild("Map")
	if not map then
		return
	end
	for _, island in ipairs(map:GetChildren()) do
		local origin = Services.originOf(island) or (island:IsA("BasePart") and island.Position)
		if origin then
			local entry = self.entries[island] or self:box(COLORS.island)
			self.entries[island] = entry
			self:render(entry, origin, island.Name, COLORS.island, 30)
		end
	end
end

function Esp:update()
	if not self.entries then
		self.entries = {}
	end
	self:players()
	self:parts("Chests", "ChestESP", COLORS.chest, "Chest ", 34)
	self:parts("Chests", "ESPChest", COLORS.chest, "Chest ", 34)
	self:parts("Pumpkins", "ESP_Pumpkins", Color3.fromRGB(255, 140, 40), "Pumpkin ", 30)
	self:parts("HalloweenPumpkin", "ESP_Pumpkins", Color3.fromRGB(255, 140, 40), "Pumpkin ", 30)
	self:parts("HalloweenBossPortal", "ESP_HalloweenBossesPortal", Color3.fromRGB(200, 60, 255), "Portal ", 60)
	self:parts("Fruits", "FruitESP", COLORS.fruit, "Fruit ", 40)
	self:parts("_Fruits", "ESP_RealFruits", COLORS.fruit, "Fruit ", 40)
	self:parts("Berries", "ESP_Berries", COLORS.berry, "Berry ", 30)
	self:parts("CursedSnowman", "ESP_CursedSnowman", COLORS.snowman, "Snowman ", 40)
	self:parts("Boat", "ESPMyBoat", COLORS.boat, "Boat ", 40)
	self:islands()
end

function Esp:destroy()
	self:clear()
	self.entries = nil
end

return Esp
end

__modules["events"] = function()
local Services = __require("services")

local Events = {}
Events.__index = Events

local KINDS = {
	{
		Name = "Kitsune",
		Setting = "AutoFindKitsuneIsland",
		Islands = { "Kitsune Island", "Great Tree" },
		Targets = { "Kitsune", "Kitsune Shrine" },
	},
	{
		Name = "CastleRaid",
		Setting = "CastleRaid",
		Islands = { "Castle on the Sea" },
		Targets = { "Castle", "Raid" },
	},
	{
		Name = "Prehistoric",
		Setting = "Prehistoric",
		Islands = { "Prehistoric Island", "Ancient Island" },
		Targets = { "Prehistoric", "Dinosaur" },
	},
	{
		Name = "Factory",
		Setting = "Factory",
		Islands = { "Factory", "Prison" },
		Targets = { "Factory", "Core" },
	},
	{
		Name = "BlueMoon",
		Setting = "BlueMoon",
		Islands = { "Great Tree", "Haunted Castle" },
		Targets = { "Blue Moon", "Moon" },
	},
	{
		Name = "Halloween",
		Setting = "AutoCollectPumpkin",
		Islands = { "Sea of Treats", "Haunted Castle" },
		Targets = { "HalloweenPumpkin", "PumpkinPatch", "HalloweenBossPortal" },
	},
	{
		Name = "DapperJack",
		Setting = "AutoTrickOrTreat",
		Islands = { "Sea of Treats" },
		Targets = { "DapperJackGateway", "Dapper Jack" },
	},
}

function Events.new(state, remotes, movement, combat)
	local self = setmetatable({}, Events)
	self.state = state
	self.remotes = remotes
	self.movement = movement
	self.combat = combat
	self.active = nil
	self.lastCheck = 0
	return self
end

function Events:findTarget(names)
	for _, name in ipairs(names) do
		for _, instance in ipairs(Services.Workspace:GetDescendants()) do
			if string.find(instance.Name, name, 1, true) then
				local origin = Services.originOf(instance) or (instance:IsA("BasePart") and instance.Position)
				if origin and Services.distanceTo(origin) < 900 then
					return instance, origin
				end
			end
		end
	end
	return nil
end

function Events:detect()
	local found = {}
	for _, kind in ipairs(KINDS) do
		local target = self:findTarget(kind.Targets)
		if target then
			found[#found + 1] = { kind = kind, target = target }
		end
	end
	return found
end

function Events:attend(kind)
	local target, origin = self:findTarget(kind.Targets)
	if not target or not origin then
		for _, island in ipairs(kind.Islands) do
			if self.remotes:invoke("CommF", "teleport", island) then
				return true
			end
		end
		return false
	end
	self.movement:tweenTo(origin, 320)
	local prompt = target:FindFirstChildWhichIsA("ProximityPrompt", true)
	if prompt then
		pcall(function()
			fireproximityprompt(prompt)
		end)
	end
	for _, descendant in ipairs(target:GetDescendants()) do
		if descendant:IsA("ClickDetector") then
			pcall(function()
				fireclickdetector(descendant)
			end)
			break
		end
	end
	self.state:record("attended the " .. kind.Name .. " event")
	return true
end

function Events:fightEventBosses()
	local boss = self.combat:bossPresent({ "Kitsune", "Dough King", "Order", "Longma", "Soul Reaper" })
	if boss then
		self.combat:fight(boss, 140)
		return true
	end
	return false
end

function Events:trickOrTreat()
	local houses = Services.Workspace:FindFirstChild("Houses") or Services.Workspace:FindFirstChild("TrickOrTreat")
	if not houses then
		return false
	end
	for _, house in ipairs(houses:GetChildren()) do
		local origin = Services.originOf(house)
		if origin and Services.distanceTo(origin) > 30 then
			self.movement:tweenTo(origin, 300)
		end
		for _, prompt in ipairs(house:GetDescendants()) do
			if prompt:IsA("ProximityPrompt") then
				pcall(function()
					fireproximityprompt(prompt)
				end)
				self.state:increment("candies")
				return true
			end
		end
	end
	return false
end

function Events:loop()
	if os.clock() - self.lastCheck < 5 then
		return false
	end
	self.lastCheck = os.clock()
	if self.state:enabled("AutoTrickOrTreat") then
		if self:trickOrTreat() then
			return true
		end
	end
	for _, kind in ipairs(KINDS) do
		if self.state:enabled(kind.Setting) then
			if self:findTarget(kind.Targets) then
				return self:attend(kind)
			end
			if self:fightEventBosses() then
				return true
			end
		end
	end
	return false
end

function Events:summary()
	local lines = {}
	for _, found in ipairs(self:detect()) do
		lines[#lines + 1] = found.kind.Name
	end
	if #lines == 0 then
		return "no active events"
	end
	return "active: " .. table.concat(lines, ", ")
end

return Events
end

__modules["farm"] = function()
local Services = __require("services")
local Data = __require("data")

local Farm = {}
Farm.__index = Farm


function Farm.new(state, remotes, movement, combat)
	local self = setmetatable({}, Farm)
	self.state = state
	self.remotes = remotes
	self.movement = movement
	self.combat = combat
	self.currentChest = nil
	self.chestStarted = 0
	self.questName = nil
	return self
end

function Farm:chestFolder()
	return Services.Workspace:FindFirstChild("Chests") or Services.Workspace:FindFirstChild("_Chests")
end

function Farm:chests()
	local folder = self:chestFolder()
	if not folder then
		return {}
	end
	local list = {}
	for _, chest in ipairs(folder:GetChildren()) do
		if chest:IsA("Model") or chest:IsA("BasePart") then
			list[#list + 1] = chest
		end
	end
	return list
end

function Farm:chestTier(chest)
	local name = string.lower(chest.Name)
	for _, tier in ipairs(self:chestTiers()) do
		if string.find(name, string.lower(tier), 1, true) then
			return tier
		end
	end
	return nil
end

function Farm:chestTiers()
	local tiers = {}
	for _, name in ipairs(Data.ChestTiers or {}) do
		tiers[#tiers + 1] = name
	end
	return tiers
end

function Farm:chestAllowed(chest)
	local filters = { self.state:get("ChestFilterType"), self.state:get("ChestType"), self.state:get("Chest") }
	local name = string.lower(chest.Name)
	local checked = false
	for _, filter in ipairs(filters) do
		if type(filter) == "string" and filter ~= "All" then
			checked = true
			if string.find(name, string.lower(filter), 1, true) then
				return true
			end
		end
	end
	return not checked
end

function Farm:nearestChest()
	local best, bestDistance = nil, math.huge
	local blacklist = self.state.config.chestBlacklist
	for _, chest in ipairs(self:chests()) do
		local origin = Services.originOf(chest)
		if origin and not (blacklist and blacklist[chest.Name]) and self:chestAllowed(chest) then
			local distance = Services.distanceTo(origin)
			if distance < bestDistance then
				best, bestDistance = chest, distance
			end
		end
	end
	return best, bestDistance
end

function Farm:collectChest(chest)
	if not chest then
		return false
	end
	local origin = Services.originOf(chest)
	if not origin then
		return false
	end
	self.state.flags.chest = true
	self.chestStarted = self.chestStarted or os.clock()
	self.movement:tweenTo(origin, 300)
	local started = os.clock()
	local limit = self.state:get("ChestNearTime") or 3
	while os.clock() - started < limit do
		if not chest.Parent then
			break
		end
		task.wait(0.1)
	end
	self.state.flags.chest = false
	self.chestStarted = nil
	if not chest.Parent then
		self.state:increment("chests")
		return true
	end
	self.remotes:invoke("CommF", "LoadItem", chest.Name)
	return false
end

function Farm:chestLoop()
	if not self.state:enabled("AutoChest") then
		return false
	end
	if self.chestStarted then
		local target = self.state:get("ChestTargetTime") or 12
		if os.clock() - self.chestStarted > target then
			self.chestStarted = nil
			if self.state:enabled("AutoHopChest") then
				local delay = self.state:get("HopDelay") or 6
				if os.clock() - (self.lastHop or 0) > delay then
					self.lastHop = os.clock()
					self.movement:hopServer()
				end
			end
			return true
		end
	end
	local chest, distance = self:nearestChest()
	if not chest then
		if self.state:enabled("AutoHopChest") then
			local count = self.state:get("ChestHopCount") or 8
			if self.state.counters.chests >= count then
				self.state.counters.chests = 0
				self.movement:hopServer()
				return true
			end
		end
		return false
	end
	if distance > 400 then
		self.movement:tweenTo(Services.originOf(chest), 320)
	else
		self:collectChest(chest)
	end
	return true
end

function Farm:seaIslands()
	local islands = self.state.config.islands
	local list = {}
	if self.state:enabled("Sea1") then
		for _, name in ipairs(islands.Sea1) do
			list[#list + 1] = name
		end
	end
	if self.state:enabled("Sea2") then
		for _, name in ipairs(islands.Sea2) do
			list[#list + 1] = name
		end
	end
	if self.state:enabled("Sea3") then
		for _, name in ipairs(islands.Sea3) do
			list[#list + 1] = name
		end
	end
	return list
end

function Farm:roamSea()
	local list = self:seaIslands()
	if #list == 0 then
		return false
	end
	self.seaIndex = (self.seaIndex or 0) % #list + 1
	return self.remotes:invoke("CommF", "teleport", list[self.seaIndex]) ~= nil
end

function Farm:ignoredNpc(name)
	for _, ignored in ipairs(Data.IgnoreNPC or {}) do
		if string.find(name, ignored, 1, true) then
			return true
		end
	end
	return false
end

function Farm:questFolder()
	local playerGui = Services.LocalPlayer and Services.LocalPlayer:FindFirstChild("PlayerGui")
	return playerGui and playerGui:FindFirstChild("Main") and playerGui.Main:FindFirstChild("Quest")
end

function Farm:activeQuest()
	local questFrame = self:questFolder()
	if not questFrame then
		return nil
	end
	local title = questFrame:FindFirstChild("Title", true)
	if title and title:IsA("TextLabel") and #title.Text > 0 then
		return title.Text
	end
	return self.questName
end

function Farm:questForLevel()
	local level = Services.level()
	for _, sea in ipairs({ "Sea_1", "Sea_2", "Sea_3" }) do
		for _, row in ipairs(Data.QUESTS[sea] or {}) do
			if level >= row[1] and level <= row[2] then
				return { quest = row[4], part = row[5], mob = row[3], boss = row[6], bossLevel = row[7] }
			end
		end
	end
	return nil
end

function Farm:islandPosition(name)
	for _, sea in pairs(Data.Islands) do
		local known = sea[name]
		if known then
			return known.Position
		end
	end
	return nil
end

function Farm:travelTo(name)
	local position = self:islandPosition(name)
	if position then
		return self.movement:tweenTo(position, 340)
	end
	return self.remotes:invoke("CommF", "teleport", name) ~= nil
end

function Farm:startLevelQuest()
	local entry = self:questForLevel()
	if not entry then
		return nil
	end
	local result = self.remotes:startQuest(entry.quest, entry.part)
	if result then
		self.questName = entry.quest
		self.questMob = entry.mob
		self.questEntry = entry
		self.state:increment("quests")
		return entry.quest
	end
	return nil
end

function Farm:levelLoop()
	if not self.state:enabled("AutoFarmLevel") then
		return false
	end
	if not Services.alive() then
		self.movement:awaitRespawn()
		return true
	end
	local target = self.combat:nearestTarget(220)
	if target then
		self.combat:fight(target)
		if self.state:enabled("BringMobs") then
			self.combat:bringMobs()
		end
		return true
	end
	if not self.questName then
		self:startLevelQuest()
	end
	local entry = self:questForLevel()
	if entry and entry.mob then
		for _, mob in ipairs(Services.enemies()) do
			if string.find(mob.Name, entry.mob, 1, true) then
				local origin = Services.originOf(mob)
				if origin and Services.distanceTo(origin) > 200 then
					self.movement:tweenTo(origin, 340)
					return true
				end
			end
		end
	end
	if self:roamSea() then
		return true
	end
	local npc = Services.Workspace:FindFirstChild("NPCs")
	if npc then
		for _, model in ipairs(npc:GetChildren()) do
			local origin = Services.originOf(model)
			if origin and Services.distanceTo(origin) > 40 then
				self.movement:tweenTo(origin, 300)
				break
			end
		end
	end
	return true
end

function Farm:bossLoop()
	if not self.state:enabled("AutoFarmBoss") then
		return false
	end
	local boss = self.combat:bossPresent(self.state.config.bosses)
	if boss then
		self.combat:fight(boss, 60)
		return true
	end
	if self.state:enabled("AutoKillAllBosses") then
		local origin = Services.position()
		for _, name in ipairs(self.state.config.bosses) do
			local result = self.remotes:invoke("CommF", "teleport", name)
			if result then
				break
			end
		end
		if origin then
			self.movement:tweenTo(origin, 320)
		end
	end
	return false
end

function Farm:nearbyFruit(radius)
	local folder = Services.Workspace:FindFirstChild("Fruits") or Services.Workspace:FindFirstChild("_Fruits")
	if not folder then
		return nil
	end
	local limit = radius or 300
	for _, fruit in ipairs(folder:GetChildren()) do
		local origin = Services.originOf(fruit) or (fruit:IsA("BasePart") and fruit.Position)
		if origin and Services.distanceTo(origin) <= limit then
			return fruit
		end
	end
	return nil
end

function Farm:berriesNearby()
	local folder = Services.Workspace:FindFirstChild("Berries")
	if not folder then
		return 0
	end
	local count = 0
	for _, berry in ipairs(folder:GetChildren()) do
		local origin = Services.originOf(berry) or (berry:IsA("BasePart") and berry.Position)
		if origin and Services.distanceTo(origin) <= 400 then
			count = count + 1
		end
	end
	return count
end

function Farm:firstChest()
	return self:nearestChest()
end

function Farm:fruitLoop()
	if self.state:enabled("HopIfNoBerries") and self:berriesNearby() == 0 then
		local delay = self.state:get("HopDelay") or 6
		if os.clock() - (self.lastBerryHop or 0) > delay then
			self.lastBerryHop = os.clock()
			self.movement:hopServer()
		end
		return true
	end
	local fruit = self:nearbyFruit(400)
	if not fruit then
		if self.state:enabled("HopIfNoFruit") then
			self.movement:hopServer()
		end
		return false
	end
	local origin = Services.originOf(fruit) or fruit.Position
	self.movement:tweenTo(origin, 320)
	self.remotes:invoke("CommF", "LoadItem", fruit.Name)
	return true
end

function Farm:seaBeastLoop()
	if not self.state:enabled("AutoSeaBeast") then
		return false
	end
	local beasts = Services.Workspace:FindFirstChild("SeaBeasts")
	if not beasts then
		return false
	end
	for _, beast in ipairs(beasts:GetChildren()) do
		local origin = Services.originOf(beast)
		if origin and Services.isAlive(beast) then
			self.combat:fight(beast, 120)
			return true
		end
	end
	return false
end

function Farm:raidLoop()
	local places = { "Castle on the Sea", "Sea of Treats", "Great Tree" }
	if not (self.state:enabled("AutoFarmPirateRaid") or self.state:enabled("AutoFactoryRaid")) then
		return false
	end
	local chest, distance = self:nearestChest()
	if chest and distance < 600 then
		self:collectChest(chest)
		return true
	end
	local target = self.combat:nearestTarget(200)
	if target then
		self.combat:fight(target)
		return true
	end
	for _, place in ipairs(places) do
		if self.remotes:invoke("CommF", "teleport", place) then
			return true
		end
	end
	return false
end

function Farm:sellFish()
	self.remotes:invoke("CommF", "FishingNPC", "Sell")
	self.state:record("sold fish")
end

function Farm:secretQuestLoop()
	if not self.state:enabled("AutoCompleteSecretQuests") then
		return false
	end
	for _, quest in ipairs(self.state.config.secretQuests) do
		local reached = self.remotes:invoke("CommF", "teleport", quest.Island)
		if reached then
			self.state:record("running secret quest " .. quest.Name)
			return true
		end
	end
	return false
end

return Farm
end

__modules["features"] = function()
local Services = __require("services")
local Data = __require("data")

local Features = {}
Features.__index = Features

local TARGETS = {
	AutoUnlockSaber = { Island = "Jungle", Npc = "Saber Expert", Quest = "SaberExpert" },
	AutoTushita = { Island = "Castle on the Sea", Npc = "Tushita", Quest = "TushitaQuest" },
	AutoYama = { Island = "Haunted Castle", Npc = "Yama", Quest = "YamaQuest" },
	AutoTTK = { Island = "Hydra Island", Npc = "True Triple Katana", Quest = "TTKQuest" },
	AutoCDKQuest = { Island = "Castle on the Sea", Npc = "Cursed Dual Katana", Quest = "CDKQuest" },
	AutoKenV2 = { Island = "Kingdom of Rose", Npc = "Ken", Quest = "KenTalk2" },
	AutoGetDBV2 = { Island = "Haunted Castle", Npc = "Dragon Ball", Quest = "DBV2" },
	AutoGetSkullGuitar = { Island = "Haunted Castle", Npc = "Skull Guitar", Item = "Skull Guitar" },
	AutoRengoku = { Island = "Kingdom of Rose", Npc = "Sword Dealer", Item = "Rengoku" },
	AutoGetChest = { Island = "Prison", Npc = "Chest", Item = "Chest" },
	AutoCollectBones = { Island = "Graveyard", Npc = "Bones", Item = "Bones" },
	AutoMaterialFarm = { Island = "Haunted Castle", Npc = "Ectoplasm", Item = "Ectoplasm" },
	AutoFarmBones = { Island = "Graveyard", Npc = "Bones", Item = "Bones" },
	AutoMaterial = { Island = "Haunted Castle", Npc = "Ectoplasm", Item = "Ectoplasm" },
	AutoCollectEctoplasm = { Island = "Haunted Castle", Npc = "Ectoplasm", Item = "Ectoplasm" },
	AutoCollectEgg = { Island = "Sea of Treats", Npc = "Egg", Item = "Egg" },
	AutoCollectFireFlowers = { Island = "Haunted Castle", Npc = "Fire Flower", Item = "Fire Flower" },
	AutoDoughKing = { Island = "Sea of Treats", Npc = "Dough King", Quest = "DoughKing" },
	AutoDeathStep = { Island = "Kingdom of Rose", Npc = "Death Step Dealer", Item = "Death Step" },
	AutoDragonTalon = { Island = "Great Tree", Npc = "Dragon Talon Teacher", Item = "Dragon Talon" },
	AutoElectricClaw = { Island = "Great Tree", Npc = "Electric Claw Dealer", Item = "Electric Claw" },
	AutoSharkmanKarate = { Island = "Underwater City", Npc = "Sharkman Karate Teacher", Item = "Sharkman Karate" },
	AutoFarmPrince = { Island = "Sea of Treats", Npc = "Cake Prince", Quest = "CakePrinceSpawner" },
	AutoDarkbeard = { Island = "Graveyard", Npc = "Darkbeard", Quest = "Darkbeard" },
	AutoCursedCaptain = { Island = "Cursed Ship", Npc = "Cursed Captain", Quest = "CursedCaptain" },
	AutoGreybeard = { Island = "Haunted Castle", Npc = "Greybeard", Quest = "Greybeard" },
	AutoRipIndra = { Island = "Great Tree", Npc = "Rip Indra", Quest = "RipIndra" },
	AutoTyrantOfTheSkies = { Island = "Sky Island", Npc = "Tyrant", Quest = "TyrantOfTheSkies" },
	AutoGetCyborgRace = { Island = "Prison", Npc = "Cyborg", Quest = "UpgradeRace" },
	AutoGetGhoulRace = { Island = "Graveyard", Npc = "Ghoul", Quest = "UpgradeRace" },
	AutoStartRaceV2 = { Island = "Kingdom of Rose", Npc = "Race Dealer", Quest = "UpgradeRace" },
	AutoStartRaceV3 = { Island = "Kingdom of Rose", Npc = "Race Dealer", Quest = "UpgradeRace" },
	AutoPray = { Island = "Haunted Castle", Npc = "Pray", Quest = "Pray" },
	AutoSlap = { Island = "Sea of Treats", Npc = "Slap", Quest = "Slap" },
	CompleteCitizenQuest = { Island = "Kingdom of Rose", Npc = "Citizen", Quest = "CitizenQuestProgress" },
	GetBossQuest = { Island = "Kingdom of Rose", Npc = "Boss Quest", Quest = "BossQuest" },
	AutoFindPrehistoricIsland = { Island = "Prehistoric Island", Npc = "Prehistoric", Quest = "Prehistoric" },
	AutoTeleportPrehistoric = { Island = "Prehistoric Island", Npc = "Prehistoric", Quest = "Prehistoric" },
	AutoLawRaid = { Island = "Castle on the Sea", Npc = "Law", Quest = "LawRaid" },
	AutoDungeonShrine = { Island = "Castle on the Sea", Npc = "Shrine", Quest = "DungeonShrine" },
	AutoFuseTrinkets = { Island = "Hydra Island", Npc = "Trinket", Item = "Fuse" },
	AutoRefineTrinkets = { Island = "Hydra Island", Npc = "Trinket", Item = "Refine" },
	AutoScrapTrinkets = { Island = "Hydra Island", Npc = "Trinket", Item = "Scrap" },
	AutoTrainGear = { Island = "Hydra Island", Npc = "Gear", Item = "Train" },
	AutoFarmMaterials = { Island = "Haunted Castle", Npc = "Material", Item = "Bones" },
	AutoCraftBait = { Island = "Port Town", Npc = "Bait", Item = "Craft" },
	AutoBuyFruitDealer = { Island = "Kingdom of Rose", Npc = "Fruit Dealer", Item = "Fruit" },
	AutoChooseGear = { Island = "Hydra Island", Npc = "Gear", Item = "Gear" },
	SetAzureEmber = { Island = "Castle on the Sea", Npc = "Azure Ember", Item = "Azure Ember" },
	CollectAzure = { Island = "Castle on the Sea", Npc = "Azure Ember", Item = "Azure Ember" },
	TradeAzureEmber = { Island = "Castle on the Sea", Npc = "Azure Ember", Item = "Azure Ember" },
	AutoTryLuck = { Island = "Haunted Castle", Npc = "Luck", Item = "Luck" },
	AutoGetChest_Unused = { Island = "Prison", Npc = "Chest", Item = "Chest" },
}

local SELF_HANDLERS = {
	AntiAFK = function(self)
		self.app.state.flags.antiAfk = true
		if self.app.ui and self.app.ui.keepAlive then
			self.app.ui:keepAlive()
		end
	end,
	AutoCleanMemory = function(self)
		pcall(collectgarbage)
	end,
	NoFog = function(self)
		local fog = Services.Lighting:FindFirstChildOfClass("Atmosphere")
		if fog then
			fog.Density = 0
			fog.Haze = 0
		end
	end,
	BlackScreen = function(self)
		self:tint(Color3.new(0, 0, 0), "BlackScreen")
	end,
	White_Screen = function(self)
		self:tint(Color3.new(1, 1, 1), "WhiteScreen")
	end,
	XrayVision = function(self)
		local map = Services.Workspace:FindFirstChild("Map")
		if not map then
			return
		end
		for _, part in ipairs(map:GetDescendants()) do
			if part:IsA("BasePart") then
				part.LocalTransparencyModifier = 0.92
			end
		end
	end,
	InfiniteZoom = function(self)
		local camera = Services.Workspace.CurrentCamera
		if camera then
			camera.FieldOfView = self.app.state:get("FovValue") or 70
		end
	end,
	CamLock = function(self)
		local target = self.app.combat.target
		if target then
			local origin = Services.originOf(target)
			if origin then
				Services.Workspace.CurrentCamera.CFrame = CFrame.new(Services.position(), origin)
			end
		end
	end,
	WalkSpeed = function(self)
		local humanoid = Services.humanoid()
		if humanoid then
			humanoid.WalkSpeed = self.app.state:get("WalkSpeed") or 32
		end
	end,
	JumpPower = function(self)
		local humanoid = Services.humanoid()
		if humanoid then
			humanoid.JumpPower = self.app.state:get("JumpPower") or 50
		end
	end,
	AutoHopwhen30mins = function(self)
		self.hopAt = self.hopAt or (os.clock() + 1800)
		if os.clock() >= self.hopAt then
			self.hopAt = os.clock() + 1800
			self.app.movement:hopServer()
		end
	end,
	AcceptQuests = function(self)
		local playerGui = Services.LocalPlayer:FindFirstChild("PlayerGui")
		if not playerGui then
			return
		end
		for _, button in ipairs(playerGui:GetDescendants()) do
			if button:IsA("TextButton") and (button.Text == "Accept" or button.Name == "Accept") then
				pcall(function()
					button:Activate()
				end)
				return
			end
		end
	end,
	AutoSail = function(self)
		local target = self.app.state:get("SailTarget")
		if type(target) == "string" then
			local position = self.app.farm:islandPosition(target)
			if position then
				self.app.movement:tweenTo(position, 400)
				return
			end
		end
		local zones = self:zones()
		if #zones > 0 then
			local position = self.app.farm:islandPosition(zones[1])
			if position then
				self.app.movement:tweenTo(position, 400)
			end
		end
	end,
	AutoSailbacktoTiki = function(self)
		local position = self.app.farm:islandPosition("Tiki Outpost") or self.app.farm:islandPosition("Floating Turtle")
		if position then
			self.app.movement:tweenTo(position, 400)
		end
	end,
	AutoSharkAnchor = function(self)
		local character = Services.character()
		if character then
			local boat = character:FindFirstChild("Boat")
			if boat then
				local part = boat:IsA("BasePart") and boat or boat.PrimaryPart
				if part then
					part.Anchored = true
				end
			end
		end
	end,
	AutoFindLeviatan = function(self)
		for _, model in ipairs(Services.Workspace:GetChildren()) do
			if model:IsA("Model") and string.find(model.Name, "Leviatan", 1, true) then
				local origin = Services.originOf(model)
				if origin then
					self.app.movement:tweenTo(origin, 380)
					return
				end
			end
		end
	end,
	AutoKillLeviathan = function(self)
		local target = self.app.combat:bossPresent({ "Leviatan", "Leviathan" })
		if target then
			self.app.combat:fight(target, 200)
		end
	end,
	AutoFarmSeaEvents = function(self)
		local targets = Data.SeaEventTargets or {}
		for _, name in ipairs(targets) do
			local model = Services.Workspace:FindFirstChild(name, true)
			if model then
				local origin = Services.originOf(model)
				if origin and Services.distanceTo(origin) > 60 then
					self.app.movement:tweenTo(origin, 380)
					return
				end
			end
		end
	end,
	AutoVolcanicEvent = function(self)
		local model = Services.Workspace:FindFirstChild("Volcano", true)
		if model then
			local origin = Services.originOf(model)
			if origin then
				self.app.movement:tweenTo(origin, 400)
			end
		end
	end,
	AutoBlueMoonFarm = function(self)
		for _, target in ipairs({ "Blue Moon", "BlueMoon" }) do
			local model = Services.Workspace:FindFirstChild(target, true)
			if model then
				local origin = Services.originOf(model)
				if origin then
					self.app.movement:tweenTo(origin, 380)
					return
				end
			end
		end
	end,
	AutoDungeonFull = function(self)
		self.app.raids.stage = 6
	end,
	AutoRaidFull = function(self)
		self.app.raids.stage = 4
	end,
	Autostopraid = function(self)
		self.app.raids.stage = 1
		self.app.state:set("AutoFarmPirateRaid", false)
	end,
	AutoCardsDungeon = function(self)
		local cards = Data.DungeonCards or {}
		if #cards > 0 then
			self.app.remotes:invoke("CommF", "SelectCard", cards[1])
		end
	end,
	AutoCompleteDracoTrial = function(self)
		return self:dracoStep()
	end,
	AutoFinishTrial = function(self)
		self.app.remotes:invoke("CommF", "FinishTrial")
	end,
	AutoTrialDracoTP = function(self)
		local position = self.app.farm:islandPosition("Haunted Castle")
		if position then
			self.app.movement:teleportTo(position)
		end
	end,
	AutoKillPlayerinTrial = function(self)
		local target = self.app.pvp:pickTarget(0)
		if target then
			self.app.pvp:engage(target)
		end
	end,
	AutoUnlockDifficulties = function(self)
		self.app.awakenings:loop()
	end,
	AutoActiveRaceV4 = function(self)
		self.app.abilities:raceAbility()
	end,
	AutoActiveRacenear = function(self)
		local target = self.app.combat:nearestTarget(120)
		if target then
			self.app.abilities:raceAbility()
		end
	end,
	AutoAgility = function(self)
		local humanoid = Services.humanoid()
		if humanoid then
			humanoid.WalkSpeed = 60
		end
	end,
	QuantumAttack = function(self)
		local target = self.app.combat:nearestTarget(220)
		if target then
			self.app.combat:fight(target)
		end
	end,
	attackmobs = function(self)
		local target = self.app.combat:nearestTarget(200)
		if target then
			self.app.combat:fight(target)
		end
	end,
	attackplayers = function(self)
		self.app.pvp:loop()
	end,
	EnableAimbot = function(self)
		local target = self.app.combat:nearestTarget(300)
		if target then
			local origin = Services.originOf(target)
			if origin then
				self.app.combat:aimAt(origin)
			end
		end
	end,
	DragonstormMode = function(self)
		self.app.abilities:shoot()
	end,
	ShootGunTyrant = function(self)
		self.app.combat:equip("Tyrant")
		self.app.abilities:shoot()
	end,
	ShootGunBlaze = function(self)
		self.app.combat:equip("Blaze")
		self.app.abilities:shoot()
	end,
	ShootGunVolcano = function(self)
		self.app.combat:equip("Volcano")
		self.app.abilities:shoot()
	end,
	DodgeTerror = function(self)
		self:dodge({ "Terror", "Terror Shark" })
	end,
	DodgefSeabeast = function(self)
		self:dodge({ "Sea Beast", "Sea King" })
	end,
	UseDragonSforSeabeasts = function(self)
		self.app.abilities:rotation(self.app.combat:nearestTarget(200))
	end,
	InstantKillLateIslands = function(self)
		local target = self.app.combat:nearestTarget(160)
		if target then
			self.app.combat:fight(target, 160)
		end
	end,
	TrainMethod = function(self)
		local methods = Data.TrainMethods or {}
		local chosen = self.app.state:get("TrainMethod")
		local needle = type(chosen) == "string" and chosen or ""
		if #needle > 0 then
			for _, method in ipairs(methods) do
				if string.find(tostring(method), needle, 1, true) then
					self.app.inventory:masteryLoop()
					return
				end
			end
		end
		self.app.inventory:masteryLoop()
	end,
	TPtoNPC = function(self)
		local npcs = Services.Workspace:FindFirstChild("NPCs")
		if not npcs then
			return
		end
		for _, npc in ipairs(npcs:GetChildren()) do
			local origin = Services.originOf(npc)
			if origin then
				self.app.movement:teleportToModel(npc)
				return
			end
		end
	end,
	TeleportToIsland = function(self)
		local name = self.app.state:get("TeleportIslandSelect")
		local position = type(name) == "string" and self.app.farm:islandPosition(name)
		if position then
			self.app.movement:teleportTo(position)
		end
	end,
	TeleporttoPlayer = function(self)
		local name = self.app.state:get("SelectPlayer")
		if type(name) ~= "string" then
			return
		end
		for _, player in ipairs(Services.Players:GetPlayers()) do
			if player.Name == name and player.Character then
				self.app.movement:teleportToModel(player.Character)
				return
			end
		end
	end,
	SpectatePlayer = function(self)
		local name = self.app.state:get("SelectPlayer")
		if type(name) ~= "string" then
			return
		end
		for _, player in ipairs(Services.Players:GetPlayers()) do
			if player.Name == name and player.Character then
				local origin = Services.originOf(player.Character)
				if origin then
					Services.Workspace.CurrentCamera.CFrame = CFrame.new(origin + Vector3.new(0, 12, 24), origin)
				end
				return
			end
		end
	end,
	AutoSecondSea = function(self)
		self.app.farm:travelTo("Kingdom of Rose")
	end,
	AutoThirdSea = function(self)
		self.app.farm:travelTo("Port Town")
	end,
	BypassGetQuest = function(self)
		local entry = self.app.farm:questForLevel()
		if entry then
			self.app.remotes:startQuest(entry.quest, entry.part)
		end
	end,
	BypassTP = function(self)
		local entry = self.app.farm:questForLevel()
		if entry and entry.mob then
			for _, mob in ipairs(Services.enemies()) do
				if string.find(mob.Name, entry.mob, 1, true) then
					local origin = Services.originOf(mob)
					if origin then
						self.app.movement:teleportTo(origin + Vector3.new(0, 4, 0))
					end
					return
				end
			end
		end
	end,
	AutoAfkJoinBossRaid = function(self)
		self.app.raids:loop()
	end,
	AutoAfkJoinCastleRaid = function(self)
		self.app.remotes:invoke("CommF", "teleport", "Castle on the Sea")
	end,
	AutoAfkJoinEliteHunter = function(self)
		self.app.remotes:invoke("CommF", "EliteHunter")
	end,
	AutoAfkJoinFactoryRaid = function(self)
		self.app.remotes:invoke("CommF", "teleport", "Factory")
	end,
	AutoLoadScriptonLoad = function(self)
		self.app.state:record("loaded hook acknowledged")
	end,
	DisableNotifications = function(self)
		self.app.state.flags.muteNotifications = true
	end,
	RemoveAnimationFast = function(self)
		local character = Services.character()
		if not character then
			return
		end
		local humanoid = Services.humanoid()
		local animator = character:FindFirstChildOfClass("Animator")
		if not animator and humanoid then
			animator = humanoid:FindFirstChildOfClass("Animator")
		end
		if animator then
			local ok, tracks = pcall(function()
				return animator:GetPlayingAnimationTracks()
			end)
			if ok and type(tracks) == "table" then
				for _, track in ipairs(tracks) do
					pcall(function()
						track:Stop(0)
					end)
				end
			end
		end
	end,
	StopHopChestIfChalice = function(self)
		local inventory = self.app.inventory
		local found = inventory.hasItem and inventory:hasItem("Chalice")
		if found then
			self.app.state:set("AutoHopChest", false)
		end
	end,
	BringMonster = function(self)
		self.app.combat:bringMobs()
	end,
	AutoAwaken = function(self)
		return self.app.awakenings:loop()
	end,
	AutoActivateObservationHaki = function(self)
		return self.app.abilities:haki()
	end,
	AutoFarmObservation = function(self)
		local entry = self.app.farm:questForLevel()
		if entry and entry.mob then
			for _, mob in ipairs(Services.enemies()) do
				if string.find(mob.Name, entry.mob, 1, true) then
					self.app.combat:fight(mob)
					return
				end
			end
		end
	end,
	AutoBerrySafe = function(self)
		local berries = self.app.farm:berriesNearby()
		if berries > 0 then
			for _, berry in ipairs((Services.Workspace:FindFirstChild("Berries") or { GetChildren = function() return {} end }):GetChildren()) do
				local origin = Services.originOf(berry) or (berry:IsA("BasePart") and berry.Position)
				if origin and Services.distanceTo(origin) < 500 then
					self.app.movement:tweenTo(origin, 320)
					return
				end
			end
		end
	end,
	AutoFullyPullLever = function(self)
		for _, model in ipairs(Services.Workspace:GetDescendants()) do
			if model:IsA("ProximityPrompt") and string.find(string.lower(model.ActionText or ""), "pull", 1, true) then
				pcall(function()
					fireproximityprompt(model)
				end)
				return
			end
		end
		self.app.remotes:invoke("CommF", "Lever", "Pull")
	end,
	AutoLookMoon = function(self)
		local moon = Services.Lighting:FindFirstChild("Moon") or Services.Workspace:FindFirstChild("Moon")
		local position = moon and (Services.originOf(moon) or (moon:IsA("BasePart") and moon.Position))
		if position then
			self.app.combat:aimAt(position)
		end
	end,
	AutoOpenColorsTask = function(self)
		self.app.remotes:invoke("CommF", "HakiColors", "Open")
		self:record("haki colours opened")
	end,
	FruitCheck = function(self)
		self:checkFruitSpawns()
	end,
	AutoPurpleBelt = function(self)
		self.app.remotes:invoke("CommF", "BuyItem", "Purple Belt")
	end,
	AutoWhiteBelt = function(self)
		self.app.remotes:invoke("CommF", "BuyItem", "White Belt")
	end,
	AutoUpgradeDragonTalon = function(self)
		self.app.remotes:invoke("CommF", "Upgrade", "Dragon Talon")
	end,
	AutoUseRodSkill = function(self)
		local rod = self.app.fishing:equipRod()
		if rod then
			self.app.abilities:press(Enum.KeyCode.Z)
		end
	end,
	Auto_Random_Surprise = function(self)
		self:buyRandomMaterial()
	end,
	AutoRandomSurprise = function(self)
		self:buyRandomMaterial()
	end,
	Random_Auto = function(self)
		self.app.state:set("AutoRandomSurprise", true)
		self:buyRandomMaterial()
		self:record("random surprise armed")
	end,
	GetRainbowHaki = function(self)
		self.app.remotes:invoke("CommF", "HakiColors", "Rainbow")
		self:record("rainbow haki requested")
	end,
	RemoveObservationEffect = function(self)
		pcall(function()
			for _, child in ipairs(Services.Lighting:GetChildren()) do
				if child:IsA("ColorCorrectionEffect") then
					child.Enabled = false
				end
			end
		end)
	end,
	ResetPlayerdestroyboat = function(self)
		local character = Services.character()
		local boat = character and character:FindFirstChild("Boat")
		if boat then
			pcall(function()
				boat:Destroy()
			end)
		end
		self.app.shop:buyBoat()
	end,
	StartObsHop = function(self)
		if self.app.farm:berriesNearby() == 0 then
			self.app.movement:hopServer()
		end
	end,
	StopChest = function(self)
		self.app.state:set("AutoChest", false)
	end,
	StopHopEliteIfChalice = function(self)
		local inventory = self.app.inventory
		if inventory.hasItem and inventory:hasItem("Chalice") then
			self.app.state:set("AutoTaskEliteHunter", false)
		end
	end,
	TweenMGear = function(self)
		local position = self.app.state:get("GearPosition")
		if type(position) == "table" and position.Position then
			self.app.movement:tweenTo(position.Position, 320)
		end
	end,
	Tweenfruit = function(self)
		local fruit = self.app.farm:nearbyFruit(600)
		local origin = fruit and (Services.originOf(fruit) or (fruit:IsA("BasePart") and fruit.Position))
		if origin then
			self.app.movement:tweenTo(origin, 320)
		end
	end,
	DummyTraining = function(self)
		local dummy = Services.Workspace:FindFirstChild("Dummy", true)
		if dummy and Services.isAlive(dummy) then
			self.app.combat:fight(dummy, 60)
		end
	end,
	BuyGear = function(self)
		self.app.remotes:invoke("CommF", "BuyItem", self.app.state:get("SelectGear") or "Gear")
	end,
	BuyLegendSword = function(self)
		for _, name in ipairs(Data.LegendarySwordNames or {}) do
			self.app.remotes:invoke("CommF", "BuyItem", name)
			return
		end
	end,
	BuyTTK = function(self)
		self.app.remotes:invoke("CommF", "BuyItem", "True Triple Katana")
	end,
	ReduceEffects = function(self)
		self.app.state.flags.reduceEffects = true
	end,
}

function Features.new(app)
	local self = setmetatable({}, Features)
	self.app = app
	self.lastStep = {}
	self.unhandled = {}
	self.runs = 0
	return self
end

function Features:checkFruitSpawns()
	local folder = Services.Workspace:FindFirstChild("Fruits") or Services.Workspace:FindFirstChild("_Fruits")
	if not folder then
		return false
	end
	local current = {}
	local fresh = {}
	for _, child in ipairs(folder:GetChildren()) do
		local position = child.Position
		local key = child.Name .. "@" .. tostring(math.floor(position and position.X or 0))
		current[key] = true
		if not (self.seenFruits and self.seenFruits[key]) then
			fresh[#fresh + 1] = child.Name
		end
	end
	self.seenFruits = current
	if #fresh == 0 then
		return false
	end
	Services.notify("fruit spawned: " .. table.concat(fresh, ", "))
	self:record("fruit spawned: " .. table.concat(fresh, ", "))
	return true
end

function Features:buyRandomMaterial()
	local targets = self:materialTargets()
	if #targets == 0 then
		return false
	end
	local choice = targets[math.random(1, #targets)]
	local ok = self.app.remotes:invoke("CommF", "BuyItem", choice)
	self:record("bought random material " .. tostring(choice))
	return ok ~= nil
end

function Features:materialTargets()
	local names = {}
	for _, entry in ipairs(Data.Materials or {}) do
		if type(entry) == "table" then
			names[#names + 1] = entry[1] or entry.Name or entry.Material
		elseif type(entry) == "string" then
			names[#names + 1] = entry
		end
	end
	for _, entry in ipairs(Data.MaterialEnemies or {}) do
		local name = type(entry) == "table" and (entry[1] or entry.Name) or entry
		if name then
			names[#names + 1] = name
		end
	end
	return names
end

function Features:zones()
	local names = {}
	for _, entry in ipairs(Data.ZoneList or {}) do
		names[#names + 1] = type(entry) == "table" and entry[1] or entry
	end
	for name in pairs(Data.PortalLocations or {}) do
		names[#names + 1] = name
	end
	return names
end

function Features:dracoStep()
	local sequence = Data.DracoSequence or {}
	local index = self.dracoIndex or 1
	local step = sequence[index]
	if not step then
		self.dracoIndex = 1
		return false
	end
	if type(step) == "table" and step[1] then
		self.app.remotes:invoke("CommF", step[1], step[2])
	elseif type(step) == "string" then
		self.app.remotes:invoke("CommF", step)
	end
	self.dracoIndex = index + 1
	return true
end

function Features:record(message)
	if self.app and self.app.state then
		self.app.state:record(message)
	end
	return message
end

function Features:tint(color, name)
	local existing = Services.Lighting:FindFirstChild(name)
	if not existing then
		existing = Instance.new("ColorCorrectionEffect")
		existing.Name = name
		existing.Parent = Services.Lighting
	end
	existing.TintColor = color
end

function Features:dodge(names)
	local root = Services.rootPart()
	if not root then
		return
	end
	for _, name in ipairs(names) do
		local model = Services.Workspace:FindFirstChild(name, true)
		if model and Services.isAlive(model) then
			local origin = Services.originOf(model)
			if origin and Services.distanceTo(origin) < 60 then
				self.app.movement:dashTo(root.Position + (root.Position - origin).Unit * 80)
				return
			end
		end
	end
end

function Features:runTarget(key, entry)
	if entry.Island and not self.movedToIsland then
		local position = self.app.farm:islandPosition(entry.Island)
		if position and Services.distanceTo(position) > 150 then
			self.app.movement:tweenTo(position, 360)
			return true
		end
	end
	if entry.Quest then
		local result = self.app.remotes:invoke("CommF", entry.Quest)
		if result ~= nil then
			return true
		end
	end
	if entry.Item then
		local position = entry.Island and self.app.farm:islandPosition(entry.Island)
		if position then
			for _, model in ipairs(Services.Workspace:GetDescendants()) do
				if string.find(model.Name, entry.Item, 1, true) then
					local origin = Services.originOf(model) or (model:IsA("BasePart") and model.Position)
					if origin and Services.distanceTo(origin) < 400 then
						self.app.movement:tweenTo(origin, 320)
						local prompt = model:FindFirstChildWhichIsA("ProximityPrompt", true)
						if prompt then
							pcall(function()
								fireproximityprompt(prompt)
							end)
						end
						return true
					end
				end
			end
		end
	end
	return false
end

function Features:step()
	self.runs = self.runs + 1
	local values = self.app.state.values
	local now = os.clock()
	for key, value in pairs(values) do
		if value == true then
			local handler = SELF_HANDLERS[key]
			local target = TARGETS[key]
			if handler or target then
				local last = self.lastStep[key] or 0
				local interval = (key == "AntiAFK" or key == "AutoCleanMemory") and 30 or 0.6
				if now - last >= interval then
					self.lastStep[key] = now
					local fn = handler and function()
						return handler(self)
					end or function()
						return self:runTarget(key, target)
					end
					local ok = pcall(fn)
					if not ok then
						self.failures = self.failures or {}
						self.failures[key] = (self.failures[key] or 0) + 1
					end
				end
			elseif self:isFeatureKey(key) then
				self.unhandled[key] = true
			end
		end
	end
	return true
end

local HANDLED_ELSEWHERE = {
	AutoAttack = true, AutoAttackGun = true, AutoFarmLevel = true, AutoChest = true,
	AutoFarmBoss = true, AutoSkill = true, AutoHaki = true, AutoStats = true,
	AutoMasterySwords = true, AutoFarmPirateRaid = true, AutoFactoryRaid = true,
	AutoFindMirageIsland = true, AutoTeleportMirage = true, AutoFindKitsuneIsland = true,
	AutoTeleportKitsune = true, AutoCollectPumpkin = true, AutoTrickOrTreat = true,
	AutoSeaBeast = true, AutoGetAnglerQuest = true, AutoSellFish = true,
	AutoRollFruit = true, AutoStoreFruit = true, AutoUnstoreBelowFruit = true,
	AutoBuyMelee = true, AutoBuyChip = true, AutoBuyTrinkets = true,
	AutoBuyEnchancementColor = true, SelectLegendarySword = true, OpenAwakenings = true,
	HopIfNoFruit = true, HopIfNoBerries = true, HopWhenAdmin = true, HopAfterChests = true,
	AutoSetSpawnPoint = true, AutoCompleteSecretQuests = true, AutoBartiloQuest = true,
	AutoTaskEliteHunter = true, AutoQuestBlaze = true, AutoSoulReaper = true,
	AutoCraftScrolls = true, AutoBoatSail = true, BoatProtect = true,
	AutoBuyNewBoatWhendies = true, LogToWebhook = true,
	ESPPlayer = true, ChestESP = true, FruitESP = true, ESPIsland = true,
	ESPMyBoat = true, ESP_Pumpkins = true, ESP_HalloweenBossesPortal = true,
	FastAttack = true, BringMobs = true, Sea1 = true, Sea2 = true, Sea3 = true,
	BuyBlackLeg = true, BuyDeathStep = true, BuyDragonTalon = true, BuyElectricClaw = true,
	BuyElectro = true, BuyFishmanKarate = true, BuyGodhuman = true, BuySanguineArt = true,
	BuySharkmanKarate = true, BuySuperhuman = true,
	ESPChest = true, ESP_Berries = true, ESP_CursedSnowman = true, ESP_RealFruits = true,
	AutoFarm = true, AutoSkills = true, MasteryFarm = true, AutoKillAllBosses = true,
	AutoHopChest = true, ProtectBoat = true, Auto_Fishing = true, QuestDebounce = true,
	Melee = true, Sword = true, Gun = true, Water = true, DemonFruit = true, Defense = true,
}

function Features:isFeatureKey(key)
	if HANDLED_ELSEWHERE[key] then
		return false
	end
	local parameters = {
		Delay = true, Time = true, Radius = true, Distance = true, Speed = true,
		Select = true, Selected = true, Mode = true, Webhook = true, JobID = true,
		Amount = true, Count = true, Level = true, Value = true, Keys = true,
		Pos = true, Y = true, PosY = true, BoatPosY = true, Team = true,
		Interval = true, Cap = true, Slider = true, Pid = true, Url = true,
	}
	for pattern in pairs(parameters) do
		if string.find(key, pattern, 1, true) then
			return false
		end
	end
	if string.find(key, "Disable", 1, true) or string.find(key, "Ignore", 1, true) then
		return false
	end
	return true
end

function Features:implemented()
	local list = {}
	for key in pairs(SELF_HANDLERS) do
		list[#list + 1] = key
	end
	for key in pairs(TARGETS) do
		list[#list + 1] = key
	end
	table.sort(list)
	return list
end

function Features:pending()
	local list = {}
	for key in pairs(self.unhandled) do
		list[#list + 1] = key
	end
	table.sort(list)
	return list
end

function Features:coverage()
	local enabled = self.app.state:enabledCount()
	return string.format("%d handlers, %d pending, %d enabled", #self:implemented(), #self:pending(), enabled)
end

function Features:report()
	local pending = self:pending()
	if #pending == 0 then
		return string.format("features: %d implemented, none pending", #self:implemented())
	end
	return string.format("features: %d implemented, %d pending (%s)", #self:implemented(), #pending, table.concat(pending, ", ", 1, math.min(#pending, 6)))
end

function Features:failureReport()
	local parts = {}
	for key, count in pairs(self.failures or {}) do
		parts[#parts + 1] = string.format("%s x%d", key, count)
	end
	table.sort(parts)
	return #parts == 0 and "no handler failures" or table.concat(parts, ", ")
end

return Features
end

__modules["fishing"] = function()
local Services = __require("services")
local Data = __require("data")

local Fishing = {}
Fishing.__index = Fishing

local SEA_BEASTS = { "Sea Beast", "Terror Shark", "Sea King", "Island Empress" }

function Fishing.new(state, remotes, movement, combat)
	local self = setmetatable({}, Fishing)
	self.state = state
	self.remotes = remotes
	self.movement = movement
	self.combat = combat
	self.rodName = "Fishing Rod"
	self.casting = false
	return self
end

function Fishing:npcFolder()
	local npcs = Services.Workspace:FindFirstChild("NPCs")
	if not npcs then
		return nil
	end
	for _, child in ipairs(npcs:GetChildren()) do
		if string.find(child.Name, "Fishing", 1, true) or string.find(child.Name, "Angler", 1, true) then
			return child
		end
	end
	return nil
end

function Fishing:npcPosition()
	local npc = self:npcFolder()
	if not npc then
		return nil
	end
	return Services.originOf(npc) or (npc:IsA("BasePart") and npc.Position) or nil
end

function Fishing:bestRod()
	local list = Data.RodsList or {}
	local chosen = self.state:get("SelectedRod")
	if type(chosen) == "string" then
		return chosen
	end
	return list[#list] or self.rodName
end

function Fishing:bestBait()
	local list = Data.BaitsList or {}
	local chosen = self.state:get("SelectedBait")
	if type(chosen) == "string" then
		return chosen
	end
	return list[#list]
end

function Fishing:craftBait()
	local bait = self:bestBait()
	if not bait then
		return false
	end
	self.remotes:invoke("CommF", "Craft", bait)
	self.state:record("crafted bait " .. bait)
	return true
end

function Fishing:equipRod()
	local character = Services.character()
	local backpack = Services.LocalPlayer:FindFirstChild("Backpack")
	local rodName = self:bestRod()
	local rod = (character and character:FindFirstChild(rodName))
		or (backpack and backpack:FindFirstChild(rodName))
	if not rod then
		for _, tool in ipairs((backpack and backpack:GetChildren()) or {}) do
			if tool:IsA("Tool") and string.find(tool.Name, "Rod", 1, true) then
				rod = tool
				break
			end
		end
	end
	if not rod then
		return nil
	end
	local humanoid = Services.humanoid()
	if humanoid then
		pcall(function()
			humanoid:EquipTool(rod)
		end)
	end
	return rod
end

function Fishing:waterNearby(radius)
	local root = Services.rootPart()
	if not root then
		return nil
	end
	local limit = radius or 70
	for _, child in ipairs(Services.Workspace:GetChildren()) do
		if child:IsA("BasePart") and (string.find(child.Name, "Water", 1, true) or string.find(child.Name, "Sea", 1, true)) then
			local distance = (child.Position - root.Position).Magnitude
			if distance <= limit then
				return child
			end
		end
	end
	return nil
end

function Fishing:cast()
	if self.casting then
		return false
	end
	self.casting = true
	local rod = self:equipRod()
	if not rod then
		self.casting = false
		return false
	end
	local water = self:waterNearby()
	if water then
		self.movement:tweenTo(water.Position + Vector3.new(0, 12, 0), 240)
	end
	local activated = false
	for _, descendant in ipairs(rod:GetDescendants()) do
		if descendant:IsA("ProximityPrompt") or descendant:IsA("ClickDetector") then
			pcall(function()
				if descendant:IsA("ProximityPrompt") then
					fireproximityprompt(descendant)
				else
					fireclickdetector(descendant)
				end
			end)
			activated = true
			break
		end
	end
	if not activated then
		self.remotes:fire("CommF", "Fishing", "Cast")
	end
	self.state:record("cast the fishing rod")
	self.casting = false
	return true
end

function Fishing:waitForBite(timeout)
	local started = os.clock()
	local limit = timeout or 20
	local character = Services.character()
	while os.clock() - started < limit do
		local tool = character and character:FindFirstChildOfClass("Tool")
		if tool and string.find(tool.Name, "Rod", 1, true) then
			for _, track in ipairs(tool:GetChildren()) do
				if track:IsA("StringValue") and string.find(track.Name, "Bite", 1, true) then
					return true
				end
			end
		end
		if not Services.alive() then
			return false
		end
		task.wait(0.3)
	end
	return false
end

function Fishing:reel()
	local rod = self:equipRod()
	if not rod then
		return false
	end
	local virtualUser = Services.VirtualUser
	return pcall(function()
		virtualUser:CaptureController()
		virtualUser:ClickButton1(Vector2.new(0, 0))
	end)
end

function Fishing:catchLoop()
	if not self.state:enabled("AutoGetAnglerQuest") then
		return false
	end
	self:cast()
	if self:waitForBite() then
		self:reel()
		self.state:increment("fishes")
		return true
	end
	return false
end

function Fishing:sellAll()
	local position = self:npcPosition()
	if position then
		self.movement:tweenTo(position, 280)
		task.wait(0.6)
	end
	self.remotes:invoke("CommF", "FishingNPC", "Sell")
	self.state:record("sold the fishing haul")
	return true
end

function Fishing:seaBeasts()
	local found = {}
	for _, child in ipairs(Services.Workspace:GetChildren()) do
		if child:IsA("Model") and Services.isAlive(child) then
			for _, name in ipairs(SEA_BEASTS) do
				if string.find(child.Name, name, 1, true) then
					found[#found + 1] = child
					break
				end
			end
		end
	end
	return found
end

function Fishing:defendLoop()
	local beasts = self:seaBeasts()
	if #beasts == 0 then
		return false
	end
	local root = Services.rootPart()
	for _, beast in ipairs(beasts) do
		local origin = Services.originOf(beast)
		if origin and Services.distanceTo(origin) < 220 then
			self.combat:fight(beast, 120)
			if root then
				self.state:record("fighting " .. beast.Name)
			end
			return true
		end
	end
	return false
end

return Fishing
end

__modules["funcs"] = function()
local FuncsModule = {}

function FuncsModule.Init(Context)
	Context = Context or {}
	local Settings = Context.Settings or (getgenv and getgenv().Settings) or _G.Settings or {}
	local Module = Context.Module or (getgenv and getgenv().Module) or _G.Module or {}
	local Tween = Context.Tween or (Module and Module.TweenManager)

	local Funcs = {}

	function Funcs:CreateToggle(Section, Label, Key, Default, Options)
		Options = Options or {}
		if Options.global then Settings[Key] = Default end
		Module.FunctionDisplayNames = Module.FunctionDisplayNames or {}
		Module.FunctionDisplayNames[Key] = Label
		local SaveKey = (Options.save ~= false) and Key or nil
		return Section:addToggle(Label, Default, function(Value)
			if Options.global then Settings[Key] = Value end
			Settings[Key] = Value
			if Value then
				if Module.Functions and Module.Functions[Key] and Module.Functions[Key].Start then
					Module.Functions[Key].Start()
				end
				if Module.Loops and Module.Loops[Key] and Module.Loops[Key].Start then
					Module.Loops[Key].Start()
				end
			else
				if Module.Functions and Module.Functions[Key] and Module.Functions[Key].Stop then
					Module.Functions[Key].Stop()
				elseif Module.Functions and Module.Functions[Key] then
					Module.Functions[Key].Running = false
				end
				if Module.Loops and Module.Loops[Key] and Module.Loops[Key].Stop then
					Module.Loops[Key].Stop()
				elseif Module.Loops and Module.Loops[Key] then
					Module.Loops[Key].Running = false
				end
				if Module.ActiveFunction == Key then
					Module.ActiveFunction = nil
				end
				if Options.stop ~= false then
					if Tween and Tween.StopTween then
						Tween:StopTween()
					end
					if not (Settings.AutoSharkAnchor or Settings.AutoFindLeviatan or Settings.AutoSailbacktoTiki or Settings.AutoSail) then
						if Tween and Tween.StopBoatTween then
							Tween:StopBoatTween()
						end
					end
				end
			end
			if type(Options.callback) == "function" then
				Options.callback(Value)
			end
		end, Options.locked, Options.description, SaveKey)
	end

	function Funcs:CreateDropdown(Section, Name, Key, Default, Options, Config, MultiMode)
		Config = Config or {}
		if Config.global then Settings[Key] = Default end
		local SaveKey = (Config.save ~= false) and Key or nil
		return Section:addDropdown(Name, Default, Options, function(Value)
			if Config.global then Settings[Key] = Value end
			Settings[Key] = Value
			if type(Config.callback) == "function" then
				Config.callback(Value)
			end
		end, Config.locked, MultiMode, SaveKey)
	end

	function Funcs:CreateSlider(Section, Label, Key, Min, Max, Default, Options)
		Options = Options or {}
		if Options.global then Settings[Key] = Default end
		local SaveKey = (Options.save ~= false) and Key or nil
		return Section:addSlider(Label, Min, Max, Default, function(Value)
			if Options.global then Settings[Key] = Value end
			Settings[Key] = Value
			if type(Options.callback) == "function" then
				Options.callback(Value)
			end
		end, Options.locked, Options.step, SaveKey)
	end

	function Funcs:CreateTextbox(Section, Label, Key, Options)
		Options = Options or {}
		if Options.global then Settings[Key] = Options.default or "" end
		local SaveKey = (Options.save ~= false) and Key or nil
		return Section:addTextbox(Label, function(Value)
			if Options.global then Settings[Key] = Value end
			Settings[Key] = Value
			if type(Options.callback) == "function" then
				Options.callback(Value)
			end
		end, Options.confirmText, SaveKey)
	end

	return Funcs
end

setmetatable(FuncsModule, {
	__call = function(_, Context)
		return FuncsModule.Init(Context)
	end
})

if getgenv then getgenv().FuncsModule = FuncsModule end
_G.FuncsModule = FuncsModule

return FuncsModule
end

__modules["humanize"] = function()
local Services = __require("services")

local Humanize = {}
Humanize.__index = Humanize

local ADMINS = { "Admin", "Owner", "Moderator", "Mod" }
local BASE_DELAY = 0.09

function Humanize.new(state, movement, remotes)
	local self = setmetatable({}, Humanize)
	self.state = state
	self.movement = movement
	self.remotes = remotes
	self.enabled = true
	self.budget = 12
	self.calls = {}
	self.lastCamera = 0
	return self
end

function Humanize:gaussian()
	local first = math.random()
	local second = math.random()
	local value = math.sqrt(-2 * math.log(first + 1e-9)) * math.cos(2 * math.pi * second)
	return math.clamp(value / 3, -1, 1)
end

function Humanize:delay(base)
	local spread = self:gaussian() * BASE_DELAY
	return math.max(0.02, (base or 0.15) + spread)
end

function Humanize:reaction()
	local value = 0.18 + math.random() * 0.22 + self:gaussian() * 0.05
	return math.max(0.08, value)
end

function Humanize:pause(minimum, maximum)
	local low = minimum or 0.6
	local high = maximum or 2.4
	return low + math.random() * (high - low)
end

function Humanize:canCall(key)
	local now = os.clock()
	local entry = self.calls[key]
	if not entry then
		self.calls[key] = { count = 1, window = now }
		return true
	end
	if now - entry.window > 1 then
		entry.count = 0
		entry.window = now
	end
	if entry.count >= self.budget then
		return false
	end
	entry.count = entry.count + 1
	return true
end

function Humanize:smoothCamera(target)
	if type(target) ~= "table" and typeof(target) ~= "Vector3" then
		return false
	end
	if os.clock() - self.lastCamera < 0.05 then
		return false
	end
	self.lastCamera = os.clock()
	local camera = Services.Workspace.CurrentCamera
	if not camera or not camera.CFrame then
		return false
	end
	local ok = pcall(function()
		local goal = CFrame.new(camera.CFrame.Position, target)
		camera.CFrame = camera.CFrame:Lerp(goal, 0.35)
	end)
	return ok
end

function Humanize:microMove()
	if math.random() > 0.35 then
		return false
	end
	local humanoid = Services.humanoid()
	if not humanoid or not Services.alive() then
		return false
	end
	local position = Services.position()
	local offset = Vector3.new((math.random() - 0.5) * 6, 0, (math.random() - 0.5) * 6)
	humanoid:MoveTo(position + offset)
	return true
end

function Humanize:adminNearby()
	for _, player in ipairs(Services.Players:GetPlayers()) do
		if player ~= Services.LocalPlayer then
			for _, tag in ipairs(ADMINS) do
				if string.find(player.Name, tag, 1, true) or string.find(player.DisplayName, tag, 1, true) then
					return player
				end
			end
		end
	end
	return nil
end

function Humanize:safetyLoop()
	if not self.state:enabled("HopWhenAdmin") then
		return false
	end
	local admin = self:adminNearby()
	if admin then
		self.state:record("admin detected: " .. admin.Name .. ", hopping")
		self.movement:hopServer()
		return true
	end
	return false
end

function Humanize:keepAlive()
	local virtualUser = Services.VirtualUser
	pcall(function()
		virtualUser:CaptureController()
		virtualUser:ClickButton2(Vector2.new(0, 0))
	end)
end

function Humanize:loop()
	if not self.enabled then
		return false
	end
	if math.random() < 0.12 then
		pcall(function()
			self:microMove()
		end)
	end
	if self.state.flags.farming then
		local target = nil
		if self.app and self.app.combat and self.app.combat.target then
			target = Services.originOf(self.app.combat.target)
		end
		if target then
			self:smoothCamera(target)
		end
	end
	return true
end

function Humanize:profile()
	return string.format("budget %d/s, delay %.2fs, reaction %.2fs", self.budget, self:delay(0.15), self:reaction())
end

return Humanize
end

__modules["inventory"] = function()
local Services = __require("services")
local Data = __require("data")

local Inventory = {}
Inventory.__index = Inventory

local RARITY_ORDER = {
	"Common", "Uncommon", "Rare", "Legendary", "Mythical", "Mythical Fruit", "Secret",
}

function Inventory.new(state, remotes, movement, combat)
	local self = setmetatable({}, Inventory)
	self.state = state
	self.remotes = remotes
	self.movement = movement
	self.combat = combat
	self.fruits = {}
	self.lastCheck = 0
	return self
end

function Inventory:backpack()
	return Services.LocalPlayer and Services.LocalPlayer:FindFirstChild("Backpack")
end

function Inventory:tools()
	local list = {}
	local backpack = self:backpack()
	if not backpack then
		return list
	end
	for _, item in ipairs(backpack:GetChildren()) do
		if item:IsA("Tool") then
			list[#list + 1] = item
		end
	end
	return list
end

function Inventory:fruitsInBackpack()
	local list = {}
	for _, tool in ipairs(self:tools()) do
		if string.find(tool.Name, "Fruit", 1, true) or tool:GetAttribute("Fruit") then
			list[#list + 1] = tool
		end
	end
	return list
end

function Inventory:rarityOf(fruitName)
	local data = self.remotes:invoke("CommF", "GetAllItemValues")
	if type(data) ~= "table" then
		return "Common"
	end
	local value = data[fruitName]
	if type(value) ~= "number" then
		return "Common"
	end
	if value >= 1000000 then
		return "Secret"
	elseif value >= 250000 then
		return "Mythical"
	elseif value >= 100000 then
		return "Legendary"
	elseif value >= 25000 then
		return "Rare"
	elseif value >= 5000 then
		return "Uncommon"
	end
	return "Common"
end

function Inventory:storeFruit(fruitTool)
	if not fruitTool then
		return false
	end
	local ok = self.remotes:invoke("CommF", "StoreFruit", fruitTool.Name)
	if ok then
		self.state:record("stored fruit " .. fruitTool.Name)
	end
	return ok ~= nil
end

function Inventory:unstoreBelow(threshold)
	local data = self.remotes:invoke("CommF", "GetAllItemValues")
	if type(data) ~= "table" then
		return false
	end
	for _, fruit in ipairs(self:fruitsInBackpack()) do
		local value = data[fruit.Name] or 0
		if value < threshold then
			return self:storeFruit(fruit)
		end
	end
	return false
end

function Inventory:rollFruit()
	local ok = self.remotes:invoke("CommF", "RollFruit")
	if ok then
		self.state:increment("rolls")
		self.state:record("rolled a fruit")
	end
	return ok ~= nil
end

function Inventory:fruitLoop()
	if os.clock() - self.lastCheck < 2 then
		return false
	end
	self.lastCheck = os.clock()
	if self.state:enabled("AutoRollFruit") then
		return self:rollFruit()
	end
	if self.state:enabled("AutoStoreFruit") then
		local fruits = self:fruitsInBackpack()
		if #fruits > 0 then
			return self:storeFruit(fruits[1])
		end
	end
	if self.state:enabled("AutoUnstoreBelowFruit") then
		return self:unstoreBelow(100000)
	end
	return false
end

function Inventory:statPoints()
	local data = Services.LocalPlayer and Services.LocalPlayer:FindFirstChild("Data")
	local points = data and data:FindFirstChild("Points")
	return points and points.Value or 0
end

function Inventory:spendStat(stat, amount)
	if self:statPoints() <= 0 then
		return false
	end
	local ok = self.remotes:invoke("CommF", "SpendPoint", stat, amount or 1)
	if ok then
		self.state:increment("statPoints", amount or 1)
	end
	return ok ~= nil
end

function Inventory:statsLoop()
	if not self.state:enabled("AutoStats") then
		return false
	end
	local order = self.state.config.statOrder
	local target = self.state:get("StatTarget") or order[1]
	local amount = 1
	local cap = self.state:get("PointsSlider") or 100
	while self:statPoints() > 0 and amount <= cap do
		if not self:spendStat(target, amount) then
			break
		end
		amount = amount + 1
	end
	return true
end

function Inventory:swordTargets()
	local names = {}
	for _, name in ipairs(Data.LegendarySwordNames or {}) do
		names[#names + 1] = name
	end
	for _, name in ipairs(Data.SwordList or {}) do
		names[#names + 1] = name
	end
	if #names == 0 then
		for name in pairs(Data.SwordData or {}) do
			names[#names + 1] = name
		end
	end
	return names
end

function Inventory:equipSwordForMastery()
	for _, name in ipairs(self:swordTargets()) do
		local tool = self.combat:equip(name)
		if tool then
			return tool
		end
	end
	return self.combat:equipBestSword()
end

function Inventory:masteryLoop()
	if not self.state:enabled("AutoMasterySwords") then
		return false
	end
	local target = self.combat:nearestTarget(120)
	if not target then
		return false
	end
	local tool = self:equipSwordForMastery() or self.combat:equipBestMelee()
	if not tool then
		return false
	end
	self.combat:fight(target, 40)
	return true
end

function Inventory:report()
	local counts = {}
	for _, fruit in ipairs(self:fruitsInBackpack()) do
		local rarity = self:rarityOf(fruit.Name)
		counts[rarity] = (counts[rarity] or 0) + 1
	end
	local parts = {}
	for _, rarity in ipairs(RARITY_ORDER) do
		if counts[rarity] then
			parts[#parts + 1] = string.format("%s=%d", rarity, counts[rarity])
		end
	end
	if #parts == 0 then
		return "inventory: no fruits"
	end
	return "inventory: " .. table.concat(parts, " ")
end

return Inventory
end

__modules["islands"] = function()
local Services = __require("services")

local Islands = {}
Islands.__index = Islands

local MIRAGE_MODEL = "MysticIsland"
local MIRAGE_ALIASES = { "Mirage Island", "MirageIsland", "MysticIsland" }
local KITSUNE_ALIASES = { "Kitsune Island", "Kitsune-Kitsune", "KitsuneIsland" }
local RARE_ISLANDS = {
	{ Name = "Prehistoric Island", Aliases = { "Prehistoric Island", "PrehistoricIsland" }, Setting = "AutoFindPrehistoricIsland" },
	{ Name = "Indra Island", Aliases = { "IndraIsland", "Indra Island" }, Setting = "AutoFindPrehistoricIsland" },
}

function Islands.new(state, remotes, movement, esp)
	local self = setmetatable({}, Islands)
	self.state = state
	self.remotes = remotes
	self.movement = movement
	self.esp = esp
	self.found = {}
	self.lastScan = 0
	self.lastPing = 0
	self.scan = { mirage = false, kitsune = false, rare = nil }
	return self
end

function Islands:holders()
	local holders = { Services.Workspace }
	local map = Services.Workspace:FindFirstChild("Map")
	if map then
		table.insert(holders, map)
		local active = map:FindFirstChild("ActiveIslands")
		if active then
			table.insert(holders, active)
		end
	end
	for _, name in ipairs({ "ActiveIslands", "IslandChunks" }) do
		local folder = Services.Workspace:FindFirstChild(name)
		if folder then
			table.insert(holders, folder)
		end
	end
	return holders
end

function Islands:search(aliases)
	for _, holder in ipairs(self:holders()) do
		if holder then
			for _, alias in ipairs(aliases) do
				local match = holder:FindFirstChild(alias)
				if match then
					return match
				end
			end
			for _, child in ipairs(holder:GetChildren()) do
				for _, alias in ipairs(aliases) do
					if string.find(child.Name, alias, 1, true) then
						return child
					end
				end
			end
		end
	end
	return nil
end

function Islands:originOf(instance)
	return Services.originOf(instance) or (instance:IsA("BasePart") and instance.Position) or nil
end

function Islands:scanOnce()
	self.scan.mirage = self:search(MIRAGE_ALIASES) or self:search({ MIRAGE_MODEL })
	self.scan.kitsune = self:search(KITSUNE_ALIASES)
	self.scan.rare = nil
	for _, entry in ipairs(RARE_ISLANDS) do
		local found = self:search(entry.Aliases)
		if found then
			self.scan.rare = { entry = entry, instance = found }
			break
		end
	end
	self.lastScan = os.clock()
	return self.scan
end

function Islands:ping(kind, position)
	if os.clock() - self.lastPing < 20 then
		return false
	end
	self.lastPing = os.clock()
	local message = string.format("%s spawned at %s", kind, tostring(position))
	self.state:record(message)
	Services.notify(kind .. " spawned", 8)
	if self.state:enabled("LogToWebhook") then
		self.state:enqueueWebhook(message)
	end
	return true
end

function Islands:travel(instance)
	local origin = self:originOf(instance)
	if not origin then
		return false
	end
	if Services.distanceTo(origin) > 500 then
		return self.movement:tweenTo(origin, 340)
	end
	self.movement:dashTo(origin)
	return true
end

function Islands:mirageLoop()
	if not self.state:enabled("AutoFindMirageIsland") then
		return false
	end
	local mirage = self.scan.mirage or self:scanOnce().mirage
	if not mirage then
		if self.state:enabled("AutoTeleportMirage") and self.state:enabled("HopIfNoFruit") then
			self.movement:hopServer()
		end
		return false
	end
	self.found.mirage = os.clock()
	if self.state:enabled("AutoTeleportMirage") then
		self:ping("Mirage Island", self:originOf(mirage))
		return self:travel(mirage)
	end
	self:ping("Mirage Island", self:originOf(mirage))
	return true
end

function Islands:kitsuneLoop()
	if not self.state:enabled("AutoFindKitsuneIsland") then
		return false
	end
	local kitsune = self.scan.kitsune or self:scanOnce().kitsune
	if not kitsune then
		return false
	end
	self.found.kitsune = os.clock()
	self:ping("Kitsune Island", self:originOf(kitsune))
	if self.state:enabled("AutoTeleportKitsune") then
		return self:travel(kitsune)
	end
	return true
end

function Islands:rareLoop()
	local rare = self.scan.rare or self:scanOnce().rare
	if not rare then
		return false
	end
	self:ping(rare.entry.Name, self:originOf(rare.instance))
	return self:travel(rare.instance)
end

function Islands:hopFor(kind)
	local started = os.clock()
	while os.clock() - started < 30 do
		local scan = self:scanOnce()
		local target = kind == "mirage" and scan.mirage or scan.kitsune
		if target then
			return target
		end
		if not self.movement:hopServer() then
			break
		end
		task.wait(6)
	end
	return nil
end

function Islands:loop()
	if os.clock() - self.lastScan > 3 then
		self:scanOnce()
	end
	if self:mirageLoop() then
		return true
	end
	if self:kitsuneLoop() then
		return true
	end
	return self:rareLoop()
end

function Islands:report()
	local parts = {}
	for _, kind in ipairs({ "mirage", "kitsune" }) do
		local seen = self.found[kind]
		parts[#parts + 1] = string.format("%s:%s", kind, seen and string.format("%ds ago", math.floor(os.clock() - seen)) or "not seen")
	end
	if self.scan.rare then
		parts[#parts + 1] = "rare:" .. self.scan.rare.entry.Name
	end
	return table.concat(parts, " ")
end

return Islands
end

__modules["library"] = function()
local Services = __require("services")

local Library = {}
Library.__index = Library

local THEME = {
	background = Color3.fromRGB(16, 17, 20),
	panel = Color3.fromRGB(24, 25, 30),
	row = Color3.fromRGB(31, 33, 39),
	accent = Color3.fromRGB(126, 96, 255),
	text = Color3.fromRGB(232, 233, 240),
	muted = Color3.fromRGB(150, 152, 165),
	off = Color3.fromRGB(58, 60, 70),
	good = Color3.fromRGB(96, 218, 152),
}

local function corner(parent, radius)
	local value = Instance.new("UICorner")
	value.CornerRadius = UDim.new(0, radius or 6)
	value.Parent = parent
	return value
end

local function stroke(parent, color)
	local value = Instance.new("UIStroke")
	value.Color = color or Color3.fromRGB(48, 48, 58)
	value.Thickness = 1
	value.Parent = parent
	return value
end

local function label(parent, text, size, color, height)
	local value = Instance.new("TextLabel")
	value.BackgroundTransparency = 1
	value.Font = Enum.Font.GothamMedium
	value.TextSize = size or 13
	value.TextColor3 = color or THEME.text
	value.TextXAlignment = Enum.TextXAlignment.Left
	value.TextWrapped = true
	value.Text = text
	value.Size = UDim2.new(1, 0, 0, height or 18)
	value.Parent = parent
	return value
end

local function material(parent)
	local value = Instance.new("Frame")
	value.BackgroundColor3 = THEME.row
	value.BorderSizePixel = 0
	value.Size = UDim2.new(1, 0, 0, 32)
	value.Parent = parent
	corner(value, 6)
	return value
end

local Element = {}
Element.__index = Element

function Element:setVisible(state)
	if self.frame then
		self.frame.Visible = state
	end
	return self
end

function Element:destroy()
	if self.frame then
		self.frame:Destroy()
	end
end

local Label = setmetatable({}, { __index = Element })
Label.__index = Label

function Label:RefreshDesc(text)
	if self.value then
		self.value.Text = tostring(text)
	end
	return self
end

function Label:Refresh(text)
	return self:RefreshDesc(text)
end

local storage = {}

local function save(key, value)
	if key and writefile then
		storage[key] = value
		pcall(function()
			writefile("QuantumOnyx_" .. key .. ".json", Services.HttpService:JSONEncode({ value = value }))
		end)
	end
end

local Toggle = setmetatable({}, { __index = Element })
Toggle.__index = Toggle

function Toggle:set(value)
	self.value = value and true or false
	self.pill.BackgroundColor3 = self.value and THEME.accent or THEME.off
	self.knob.Position = self.value and UDim2.new(1, -16, 0, 2) or UDim2.new(0, 2, 0, 2)
	save(self.saveKey, self.value)
	return self
end

function Toggle:get()
	return self.value
end

local Slider = setmetatable({}, { __index = Element })
Slider.__index = Slider

function Slider:set(value)
	local step = self.step or 1
	local clamped = math.clamp(value, self.min, self.max)
	clamped = math.floor(clamped / step + 0.5) * step
	self.value = clamped
	local ratio = (clamped - self.min) / (self.max - self.min)
	self.fill.Size = UDim2.new(ratio, 0, 1, 0)
	self.readout.Text = tostring(clamped)
	save(self.saveKey, clamped)
	if self.callback then
		pcall(self.callback, clamped)
	end
	return self
end

function Slider:get()
	return self.value
end

local Dropdown = setmetatable({}, { __index = Element })
Dropdown.__index = Dropdown

function Dropdown:set(value)
	self.value = value
	if self.readout then
		self.readout.Text = tostring(value)
	end
	save(self.saveKey, value)
	if self.callback then
		pcall(self.callback, value)
	end
	return self
end

function Dropdown:get()
	return self.value
end

local Textbox = setmetatable({}, { __index = Element })
Textbox.__index = Textbox

function Textbox:get()
	return self.box.Text
end

local Menu = {}
Menu.__index = Menu

function Menu:addLabel(text, value)
	local frame = material(self.container)
	frame.Size = UDim2.new(1, 0, 0, 40)
	local title = label(frame, text, 12, THEME.muted, 16)
	title.Position = UDim2.new(0, 10, 0, 4)
	local body = label(frame, tostring(value or ""), 12, THEME.text, 18)
	body.Position = UDim2.new(0, 10, 0, 20)
	local element = setmetatable({ frame = frame, value = body }, Label)
	table.insert(self.elements, element)
	return element
end

function Menu:addButton(text, callback)
	local frame = Instance.new("TextButton")
	frame.BackgroundColor3 = THEME.row
	frame.BorderSizePixel = 0
	frame.AutoButtonColor = true
	frame.Text = text
	frame.Font = Enum.Font.GothamMedium
	frame.TextSize = 13
	frame.TextColor3 = THEME.text
	frame.Size = UDim2.new(1, 0, 0, 30)
	frame.Parent = self.container
	corner(frame, 6)
	frame.MouseButton1Click:Connect(function()
		local ok = pcall(callback)
		if not ok then
			Services.notify("action failed: " .. tostring(text))
		end
	end)
	local element = setmetatable({ frame = frame }, Element)
	table.insert(self.elements, element)
	return element
end

function Menu:addButtonGrid(text, grid)
	local holder = Instance.new("Frame")
	holder.BackgroundColor3 = THEME.row
	holder.BorderSizePixel = 0
	holder.Size = UDim2.new(1, 0, 0, 34)
	holder.Parent = self.container
	corner(holder, 6)
	local title = label(holder, text, 12, THEME.muted, 16)
	title.Position = UDim2.new(0, 10, 0, 4)
	local count = 0
	for name, callback in pairs(grid or {}) do
		count = count + 1
		local button = Instance.new("TextButton")
		button.BackgroundColor3 = THEME.off
		button.BorderSizePixel = 0
		button.Text = tostring(name)
		button.Font = Enum.Font.GothamMedium
		button.TextSize = 12
		button.TextColor3 = THEME.text
		button.Size = UDim2.new(0, 90, 0, 22)
		button.Position = UDim2.new(0, 10 + (count - 1) * 96, 0, 22)
		button.Parent = holder
		corner(button, 5)
		if type(callback) == "function" then
			button.MouseButton1Click:Connect(function()
				pcall(callback)
			end)
		end
	end
	local element = setmetatable({ frame = holder }, Element)
	table.insert(self.elements, element)
	return element
end

function Menu:addToggle(text, default, callback, locked, description, saveKey)
	local frame = Instance.new("TextButton")
	frame.BackgroundColor3 = locked and Color3.fromRGB(28, 28, 34) or THEME.row
	frame.BorderSizePixel = 0
	frame.AutoButtonColor = false
	frame.Text = ""
	frame.Size = UDim2.new(1, 0, 0, 30)
	frame.Parent = self.container
	corner(frame, 6)

	local title = label(frame, text, 13, locked and THEME.muted or THEME.text, 18)
	title.Position = UDim2.new(0, 10, 0, 6)
	title.Size = UDim2.new(1, -70, 0, 18)

	local pill = Instance.new("Frame")
	pill.BackgroundColor3 = default and THEME.accent or THEME.off
	pill.BorderSizePixel = 0
	pill.Size = UDim2.new(0, 38, 0, 18)
	pill.Position = UDim2.new(1, -48, 0, 6)
	pill.Parent = frame
	corner(pill, 9)

	local knob = Instance.new("Frame")
	knob.BackgroundColor3 = Color3.new(1, 1, 1)
	knob.BorderSizePixel = 0
	knob.Size = UDim2.new(0, 14, 0, 14)
	knob.Position = default and UDim2.new(1, -16, 0, 2) or UDim2.new(0, 2, 0, 2)
	knob.Parent = pill
	corner(knob, 7)

	local element = setmetatable({
		frame = frame,
		pill = pill,
		knob = knob,
		value = default and true or false,
		callback = callback,
		saveKey = saveKey,
		locked = locked,
	}, Toggle)

	frame.MouseButton1Click:Connect(function()
		if element.locked then
			return
		end
		local value = not element.value
		element:set(value)
		if element.callback then
			pcall(element.callback, value)
		end
	end)

	if description then
		title.Text = text
	end
	table.insert(self.elements, element)
	return element
end

function Menu:addSlider(text, minimum, maximum, default, callback, locked, step, saveKey)
	local frame = material(self.container)
	frame.Size = UDim2.new(1, 0, 0, 46)

	local title = label(frame, text, 12, THEME.muted, 16)
	title.Position = UDim2.new(0, 10, 0, 4)

	local readout = label(frame, tostring(default), 12, THEME.text, 16)
	readout.Position = UDim2.new(1, -60, 0, 4)
	readout.Size = UDim2.new(0, 50, 0, 16)
	readout.TextXAlignment = Enum.TextXAlignment.Right

	local track = Instance.new("Frame")
	track.BackgroundColor3 = THEME.off
	track.BorderSizePixel = 0
	track.Size = UDim2.new(1, -20, 0, 4)
	track.Position = UDim2.new(0, 10, 0, 32)
	track.Parent = frame
	corner(track, 2)

	local fill = Instance.new("Frame")
	fill.BackgroundColor3 = THEME.accent
	fill.BorderSizePixel = 0
	fill.Size = UDim2.new(math.clamp((default - minimum) / (maximum - minimum), 0, 1), 0, 1, 0)
	fill.Parent = track
	corner(fill, 2)

	local element = setmetatable({
		frame = frame,
		fill = fill,
		readout = readout,
		min = minimum,
		max = maximum,
		step = step,
		value = default,
		callback = callback,
		saveKey = saveKey,
		locked = locked,
	}, Slider)

	local dragging = false
	local function apply(input)
		if element.locked then
			return
		end
		local ratio = math.clamp((input.Position.X - track.AbsolutePosition.X) / track.AbsoluteSize.X, 0, 1)
		element:set(minimum + (maximum - minimum) * ratio)
	end

	track.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			dragging = true
			apply(input)
		end
	end)
	track.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			dragging = false
		end
	end)
	Services.RunService.InputChanged:Connect(function(input)
		if dragging and input.UserInputType == Enum.UserInputType.MouseMovement then
			apply(input)
		end
	end)

	table.insert(self.elements, element)
	return element
end

function Menu:addDropdown(text, default, options, callback, locked, multi, saveKey)
	local frame = material(self.container)
	frame.Size = UDim2.new(1, 0, 0, 48)

	local title = label(frame, text, 12, THEME.muted, 16)
	title.Position = UDim2.new(0, 10, 0, 4)

	local readout = Instance.new("TextButton")
	readout.BackgroundColor3 = THEME.off
	readout.BorderSizePixel = 0
	readout.Text = tostring(default)
	readout.Font = Enum.Font.GothamMedium
	readout.TextSize = 12
	readout.TextColor3 = THEME.text
	readout.Size = UDim2.new(1, -20, 0, 22)
	readout.Position = UDim2.new(0, 10, 0, 20)
	readout.Parent = frame
	corner(readout, 5)

	local element = setmetatable({
		frame = frame,
		readout = readout,
		value = default,
		callback = callback,
		saveKey = saveKey,
		locked = locked,
		options = options,
	}, Dropdown)

	local index = 1
	readout.MouseButton1Click:Connect(function()
		if element.locked or type(options) ~= "table" or #options == 0 then
			return
		end
		index = (index % #options) + 1
		element:set(options[index])
	end)

	table.insert(self.elements, element)
	return element
end

function Menu:addTextbox(text, callback, confirmText, saveKey)
	local frame = material(self.container)
	frame.Size = UDim2.new(1, 0, 0, 48)

	local title = label(frame, text, 12, THEME.muted, 16)
	title.Position = UDim2.new(0, 10, 0, 4)

	local box = Instance.new("TextBox")
	box.BackgroundColor3 = THEME.off
	box.BorderSizePixel = 0
	box.ClearTextOnFocus = false
	box.PlaceholderText = confirmText or text
	box.Font = Enum.Font.GothamMedium
	box.TextSize = 12
	box.TextColor3 = THEME.text
	box.Text = ""
	box.Size = UDim2.new(1, -20, 0, 22)
	box.Position = UDim2.new(0, 10, 0, 20)
	box.Parent = frame
	corner(box, 5)

	box.FocusLost:Connect(function()
		if callback then
			pcall(callback, box.Text)
		end
		if saveKey then
			save(saveKey, box.Text)
		end
	end)

	local element = setmetatable({ frame = frame, box = box, saveKey = saveKey }, Textbox)
	table.insert(self.elements, element)
	return element
end

local Section = {}
Section.__index = Section

function Section:addMenu(name)
	local holder = Instance.new("Frame")
	holder.BackgroundColor3 = THEME.panel
	holder.BorderSizePixel = 0
	holder.Size = UDim2.new(1, 0, 0, 34)
	holder.AutomaticSize = Enum.AutomaticSize.Y
	holder.Parent = self.container
	corner(holder, 8)
	stroke(holder)

	local header = Instance.new("TextButton")
	header.BackgroundColor3 = Color3.fromRGB(34, 36, 44)
	header.BorderSizePixel = 0
	header.Text = "  " .. name
	header.Font = Enum.Font.GothamBold
	header.TextSize = 13
	header.TextColor3 = THEME.text
	header.TextXAlignment = Enum.TextXAlignment.Left
	header.Size = UDim2.new(1, 0, 0, 30)
	header.Parent = holder
	corner(header, 8)

	local body = Instance.new("Frame")
	body.BackgroundTransparency = 1
	body.Size = UDim2.new(1, -16, 0, 0)
	body.Position = UDim2.new(0, 8, 0, 36)
	body.AutomaticSize = Enum.AutomaticSize.Y
	body.Parent = holder

	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 6)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = body

	local padding = Instance.new("UIPadding")
	padding.PaddingBottom = UDim.new(0, 8)
	padding.Parent = body

	local menu = setmetatable({ container = body, elements = {} }, Menu)

	header.MouseButton1Click:Connect(function()
		body.Visible = not body.Visible
	end)

	table.insert(self.menus, menu)
	return menu
end

function Section:addLabel(text, value)
	return self:addMenu("Info"):addLabel(text, value)
end

function Section:addButton(text, callback)
	return self:addMenu("Action"):addButton(text, callback)
end

local Tab = {}
Tab.__index = Tab

function Tab:addSection()
	local holder = Instance.new("ScrollingFrame")
	holder.BackgroundColor3 = THEME.background
	holder.BorderSizePixel = 0
	holder.Size = UDim2.new(0, 0, 1, 0)
	holder.AutomaticCanvasSize = Enum.AutomaticSize.Y
	holder.CanvasSize = UDim2.new(0, 0, 0, 0)
	holder.ScrollBarThickness = 3
	holder.Parent = self.page

	local layout = Instance.new("UIListLayout")
	layout.Padding = UDim.new(0, 8)
	layout.SortOrder = Enum.SortOrder.LayoutOrder
	layout.Parent = holder

	local padding = Instance.new("UIPadding")
	padding.PaddingTop = UDim.new(0, 8)
	padding.PaddingLeft = UDim.new(0, 8)
	padding.PaddingRight = UDim.new(0, 8)
	padding.Parent = holder

	local count = #self.sections + 1
	self.sections[count] = holder
	if count > 1 then
		for index, section in ipairs(self.sections) do
			section.Size = UDim2.new(0.5, -4, 1, 0)
			section.Position = UDim2.new((index - 1) * 0.5, (index == 1 and 0 or 4), 0, 0)
		end
	else
		holder.Size = UDim2.new(1, 0, 1, 0)
	end

	local section = setmetatable({ container = holder, menus = {} }, Section)
	return section
end

function Library.new(title, version)
	local self = setmetatable({}, Library)
	self.tabs = {}
	self.buttons = {}

	local playerGui = Services.LocalPlayer:WaitForChild("PlayerGui", 10)
	local gui = Instance.new("ScreenGui")
	gui.Name = "QuantumOnyxLibrary"
	gui.ResetOnSpawn = false
	gui.IgnoreGuiInset = true
	gui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
	gui.Parent = playerGui
	self.gui = gui

	local window = Instance.new("Frame")
	window.BackgroundColor3 = THEME.background
	window.BorderSizePixel = 0
	window.Size = UDim2.new(0, 720, 0, 460)
	window.Position = UDim2.new(0, 60, 0, 70)
	window.Parent = gui
	corner(window, 10)
	stroke(window, Color3.fromRGB(56, 50, 78))
	self.window = window

	local header = Instance.new("Frame")
	header.BackgroundColor3 = THEME.panel
	header.BorderSizePixel = 0
	header.Size = UDim2.new(1, 0, 0, 36)
	header.Parent = window
	corner(header, 10)

	local name = label(header, title .. "  " .. version, 14, THEME.text, 20)
	name.Position = UDim2.new(0, 12, 0, 8)
	name.Size = UDim2.new(1, -80, 0, 20)

	local close = Instance.new("TextButton")
	close.BackgroundColor3 = Color3.fromRGB(72, 36, 42)
	close.BorderSizePixel = 0
	close.Text = "x"
	close.Font = Enum.Font.GothamBold
	close.TextSize = 13
	close.TextColor3 = THEME.text
	close.Size = UDim2.new(0, 22, 0, 22)
	close.Position = UDim2.new(1, -30, 0, 7)
	close.Parent = header
	corner(close, 5)
	close.MouseButton1Click:Connect(function()
		gui.Enabled = false
	end)

	local minimize = Instance.new("TextButton")
	minimize.BackgroundColor3 = Color3.fromRGB(46, 46, 56)
	minimize.BorderSizePixel = 0
	minimize.Text = "-"
	minimize.Font = Enum.Font.GothamBold
	minimize.TextSize = 13
	minimize.TextColor3 = THEME.text
	minimize.Size = UDim2.new(0, 22, 0, 22)
	minimize.Position = UDim2.new(1, -56, 0, 7)
	minimize.Parent = header
	corner(minimize, 5)
	minimize.MouseButton1Click:Connect(function()
		self.body.Visible = not self.body.Visible
		window.Size = self.body.Visible and UDim2.new(0, 720, 0, 460) or UDim2.new(0, 720, 0, 36)
	end)

	local bar = Instance.new("Frame")
	bar.BackgroundTransparency = 1
	bar.Size = UDim2.new(1, -16, 0, 26)
	bar.Position = UDim2.new(0, 8, 0, 42)
	bar.Parent = window
	local barLayout = Instance.new("UIListLayout")
	barLayout.FillDirection = Enum.FillDirection.Horizontal
	barLayout.Padding = UDim.new(0, 5)
	barLayout.Parent = bar
	self.tabBar = bar

	self.body = Instance.new("Frame")
	self.body.BackgroundTransparency = 1
	self.body.Size = UDim2.new(1, -16, 1, -78)
	self.body.Position = UDim2.new(0, 8, 0, 72)
	self.body.Parent = window

	local dragging, start, origin = false, nil, nil
	header.InputBegan:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			dragging = true
			start = input.Position
			origin = window.Position
		end
	end)
	Services.RunService.InputChanged:Connect(function(input)
		if dragging and input.UserInputType == Enum.UserInputType.MouseMovement then
			local delta = input.Position - start
			window.Position = UDim2.new(origin.X.Scale, origin.X.Offset + delta.X, origin.Y.Scale, origin.Y.Offset + delta.Y)
		end
	end)
	header.InputEnded:Connect(function(input)
		if input.UserInputType == Enum.UserInputType.MouseButton1 then
			dragging = false
		end
	end)

	return self
end

function Library:addTab(name)
	local button = Instance.new("TextButton")
	button.BackgroundColor3 = THEME.panel
	button.BorderSizePixel = 0
	button.Font = Enum.Font.GothamMedium
	button.TextSize = 13
	button.TextColor3 = THEME.muted
	button.Text = name
	button.Size = UDim2.new(0, 78, 0, 26)
	button.Parent = self.tabBar
	corner(button, 5)

	local page = Instance.new("Frame")
	page.BackgroundTransparency = 1
	page.Size = UDim2.new(1, 0, 1, 0)
	page.Visible = false
	page.Parent = self.body

	local tab = setmetatable({ button = button, page = page, sections = {} }, Tab)
	self.tabs[name] = tab

	button.MouseButton1Click:Connect(function()
		self:selectTab(name)
	end)

	if #self.buttons == 0 then
		self:selectTab(name)
	end

	table.insert(self.buttons, button)
	return tab
end

function Library:selectTab(name)
	for tabName, tab in pairs(self.tabs) do
		local active = tabName == name
		tab.page.Visible = active
		tab.button.TextColor3 = active and THEME.text or THEME.muted
		tab.button.BackgroundColor3 = active and THEME.accent or THEME.panel
	end
	self.active = name
end

function Library:destroy()
	if self.gui then
		self.gui:Destroy()
	end
end

return Library
end

__modules["module"] = function()
local Services = __require("services")

local Module = {}

Module.Functions = {}
Module.Loops = {}
Module.FunctionDisplayNames = {}
Module.ActiveFunction = nil
Module.TweenManager = nil
Module._TravelToggle = nil
Module._ServerInfo = nil
Module._FindPrehistoricIsland = nil
Module._FindLeviathan = nil
Module._BlueMoonState = nil
Module._AutoTrialDracoToggle = nil
Module._AutoRaidToggle = nil
Module._ActiveIslands = nil

local app = nil

function Module.bind(instance)
	app = instance
	return Module
end

function Module.register(key, start, stop)
	Module.Functions[key] = { Start = start, Stop = stop, Running = false }
	return Module.Functions[key]
end

function Module.registerLoop(key, start, stop)
	Module.Loops[key] = { Start = start, Stop = stop, Running = false }
	return Module.Loops[key]
end

function Module.IsMultiFunction(key)
	local entry = Module.Functions[key]
	return entry ~= nil and entry.Multi == true
end

function Module.GetEnabledFunctionNames()
	local names = {}
	if not app then
		return names
	end
	for key, value in pairs(app.state.values) do
		if value == true then
			local display = Module.FunctionDisplayNames[key]
			table.insert(names, display or key)
		end
	end
	table.sort(names)
	return names
end

function Module.IsRunning(key)
	local entry = Module.Functions[key] or Module.Loops[key]
	if entry then
		return entry.Running == true
	end
	if app then
		return app.state:enabled(key)
	end
	return false
end

function Module.Set(key, value)
	if app then
		app.state:set(key, value)
	end
	local entry = Module.Functions[key] or Module.Loops[key]
	if entry then
		if value and entry.Start then
			pcall(entry.Start)
			entry.Running = true
		elseif not value and entry.Stop then
			pcall(entry.Stop)
			entry.Running = false
		end
	end
	return value
end

function Module.Get(key)
	if app then
		return app.state:get(key)
	end
	return nil
end

function Module.Toggle(key)
	return Module.Set(key, not Module.Get(key))
end

function Module.PlayerStatus()
	if not app then
		return "not loaded"
	end
	return string.format(
		"level %d | beli %d | health %d",
		Services.level(),
		Services.beli(),
		math.floor((Services.humanoid() and Services.humanoid().Health) or 0)
	)
end

function Module.ServerInfo()
	local players = Services.Players:GetPlayers()
	local count = 0
	for _ = 1, #players do
		count = count + 1
	end
	local ping = 0
	pcall(function()
		ping = math.floor(game:GetService("Stats").Network.ServerStatsItem["Data Ping"]:GetValue())
	end)
	return string.format("job %s | players %d | ping %d", tostring(game.JobId), count, ping)
end

function Module.EnabledCount()
	return #Module.GetEnabledFunctionNames()
end

return Module
end

__modules["movement"] = function()
local Services = __require("services")

local Movement = {}
Movement.__index = Movement

function Movement.new(state, remotes)
	local self = setmetatable({}, Movement)
	self.state = state
	self.remotes = remotes
	self.tween = nil
	return self
end

function Movement:isNear(position, radius)
	return Services.distanceTo(position) <= (radius or 4)
end

function Movement:stop()
	local humanoid = Services.humanoid()
	if humanoid then
		humanoid:MoveTo(Services.position())
	end
	self:cancelTween()
end

function Movement:cancelTween()
	if self.tween then
		pcall(function()
			self.tween:Cancel()
		end)
		self.tween = nil
	end
end

function Movement:walkTo(position, timeout)
	local humanoid = Services.humanoid()
	if not humanoid or not position then
		return false
	end
	self:cancelTween()
	humanoid:MoveTo(position)
	local started = os.clock()
	local limit = timeout or 8
	while os.clock() - started < limit do
		if not Services.alive() then
			return false
		end
		if self:isNear(position, 6) then
			humanoid:MoveTo(position)
			return true
		end
		task.wait(0.15)
	end
	return false
end

function Movement:tweenTo(position, speed)
	local root = Services.rootPart()
	if not root or not position then
		return false
	end
	self:cancelTween()
	local distance = (root.Position - position).Magnitude
	local duration = math.clamp(distance / (speed or 260), 0.12, 3)
	local goal = CFrame.new(position)
	self.tween = Services.TweenService:Create(root, TweenInfo.new(duration, Enum.EasingStyle.Linear), { CFrame = goal })
	self.tween:Play()
	self.tween.Completed:Wait()
	self.tween = nil
	return true
end

function Movement:dashTo(position, speed)
	local root = Services.rootPart()
	local humanoid = Services.humanoid()
	if not root or not humanoid or not position then
		return false
	end
	self:cancelTween()
	local direction = (position - root.Position)
	if direction.Magnitude < 1 then
		return true
	end
	direction = direction.Unit
	humanoid:ChangeState(Enum.HumanoidStateType.Physics)
	local started = os.clock()
	while Services.distanceTo(position) > 4 and os.clock() - started < 0.8 do
		if not Services.alive() then
			return false
		end
		root.AssemblyLinearVelocity = direction * (speed or 320)
		task.wait(0.05)
	end
	root.AssemblyLinearVelocity = Vector3.zero
	humanoid:ChangeState(Enum.HumanoidStateType.GettingUp)
	return true
end

function Movement:travelTo(position, useDash)
	if self.state:enabled("FastAttack") or useDash then
		if Services.distanceTo(position) < 420 then
			return self:dashTo(position)
		end
	end
	if Services.distanceTo(position) < 90 then
		return self:walkTo(position)
	end
	return self:tweenTo(position)
end

function Movement:teleportTo(position)
	local root = Services.rootPart()
	if not root or not position then
		return false
	end
	self:cancelTween()
	root.CFrame = CFrame.new(position)
	return true
end

function Movement:teleportToModel(model)
	local origin = Services.originOf(model)
	if origin then
		return self:teleportTo(origin + Vector3.new(0, 4, 0))
	end
	return false
end

function Movement:faceToward(position)
	local root = Services.rootPart()
	if root and position then
		local flat = Vector3.new(position.X, root.Position.Y, position.Z)
		if (flat - root.Position).Magnitude > 0.5 then
			root.CFrame = CFrame.lookAt(root.Position, flat)
		end
	end
end

function Movement:awaitRespawn(timeout)
	self.state.flags.awaitingRespawn = true
	local humanoid = Services.humanoid()
	if humanoid then
		humanoid.Died:Wait()
	end
	local started = os.clock()
	while not Services.alive() and os.clock() - started < (timeout or 12) do
		task.wait(0.4)
	end
	self.state.flags.awaitingRespawn = false
	return Services.alive()
end

function Movement:sailTo(position)
	local character = Services.character()
	local boat = character and character:FindFirstChild("Boat") or Services.Workspace:FindFirstChild("Boat")
	if boat then
		local seat = boat:FindFirstChild("VehicleSeat") or boat:FindFirstChildOfClass("VehicleSeat")
		if seat then
			return self:teleportTo(position)
		end
	end
	return self:tweenTo(position, 400)
end

function Movement:hopServer()
	if self.state.flags.hopping then
		return false
	end
	self.state.flags.hopping = true
	self.state:record("hopping to a new server")
	local ok = Services.serverHop()
	if not ok then
		self.state.flags.hopping = false
		Services.notify("no available server to hop to")
	end
	return ok
end

return Movement
end

__modules["pvp"] = function()
local Services = __require("services")

local Pvp = {}
Pvp.__index = Pvp

local SAFE_ZONES = { "Kingdom of Rose", "Port Town", "Starter Island", "Marine Ford" }
local TARGET_RANGE = 260

function Pvp.new(state, remotes, combat, movement, abilities)
	local self = setmetatable({}, Pvp)
	self.state = state
	self.remotes = remotes
	self.combat = combat
	self.movement = movement
	self.abilities = abilities
	self.target = nil
	self.kills = 0
	self.deaths = 0
	self.lastSwitch = 0
	return self
end

function Pvp:bounty(player)
	local leaderstats = player:FindFirstChild("leaderstats")
	local bounty = leaderstats and leaderstats:FindFirstChild("Bounty")
	if bounty then
		return bounty.Value
	end
	local data = player:FindFirstChild("Data")
	local value = data and data:FindFirstChild("Bounty")
	return value and value.Value or 0
end

function Pvp:inSafeZone()
	local root = Services.rootPart()
	if not root then
		return false
	end
	local map = Services.Workspace:FindFirstChild("Map")
	if not map then
		return false
	end
	for _, island in ipairs(map:GetChildren()) do
		for _, name in ipairs(SAFE_ZONES) do
			if string.find(island.Name, name, 1, true) then
				local origin = Services.originOf(island) or (island:IsA("BasePart") and island.Position)
				if origin and (origin - root.Position).Magnitude < 120 then
					return true
				end
			end
		end
	end
	return false
end

function Pvp:pickTarget(minimumBounty)
	local best, bestScore = nil, -math.huge
	for _, player in ipairs(Services.Players:GetPlayers()) do
		if player ~= Services.LocalPlayer and Services.isAlive(player.Character) then
			local bounty = self:bounty(player)
			local origin = Services.originOf(player.Character)
			if origin and bounty >= (minimumBounty or 0) then
				local distance = Services.distanceTo(origin)
				if distance <= TARGET_RANGE then
					local score = bounty - distance
					if score > bestScore then
						best, bestScore = player, score
					end
				end
			end
		end
	end
	return best
end

function Pvp:engage(player)
	if not player or not player.Character then
		return false
	end
	local origin = Services.originOf(player.Character)
	if not origin then
		return false
	end
	self.target = player
	self.combat:aimAt(origin)
	if Services.distanceTo(origin) > 40 then
		self.movement:dashTo(origin)
	end
	self.combat:attackOnce(player.Character)
	self.abilities:rotation(player.Character)
	return true
end

function Pvp:combatLog()
	if os.clock() - self.lastSwitch > 3 then
		return false
	end
	local target = self:pickTarget(0)
	if not target then
		self.target = nil
		return false
	end
	return self:engage(target)
end

function Pvp:loop()
	if not self.state:enabled("AutoAttack") then
		return false
	end
	if self:inSafeZone() then
		return false
	end
	local target = self:pickTarget(100000)
	if not target then
		return false
	end
	return self:engage(target)
end

function Pvp:onDeath()
	self.deaths = self.deaths + 1
	self.target = nil
	self.state:record("died in pvp")
end

function Pvp:report()
	local target = self.target and self.target.Name or "none"
	return string.format("pvp: target %s kills %d deaths %d", target, self.kills, self.deaths)
end

return Pvp
end

__modules["quests"] = function()
local Services = __require("services")

local Quests = {}
Quests.__index = Quests

local CHAINS = {
	{
		Name = "Bartilo",
		Setting = "AutoBartiloQuest",
		Actions = { "BartiloQuestProgress", "TalkTrevor", "StartQuest" },
		Islands = { "Kingdom of Rose", "Green Zone" },
		Npcs = { "Bartilo", "Trevor" },
	},
	{
		Name = "EliteHunter",
		Setting = "AutoTaskEliteHunter",
		Actions = { "EliteHunter", "ProQuestProgress" },
		Islands = { "Great Tree", "Haunted Castle" },
		Npcs = { "Elite Hunter", "Hunter" },
	},
	{
		Name = "Blaze",
		Setting = "AutoQuestBlaze",
		Actions = { "StartQuest", "ProQuestProgress", "ClaimReward" },
		Islands = { "Haunted Castle", "Sea of Treats" },
		Npcs = { "Blaze", "Fire Spirit" },
	},
	{
		Name = "SoulReaper",
		Setting = "AutoSoulReaper",
		Actions = { "StartQuest", "gravestoneEvent", "ClaimReward" },
		Islands = { "Haunted Castle", "Graveyard" },
		Npcs = { "Soul Reaper", "Reaper" },
	},
	{
		Name = "Citizen",
		Setting = "AutoCraftScrolls",
		Actions = { "CitizenQuestProgress", "StartQuest" },
		Islands = { "Kingdom of Rose", "Port Town" },
		Npcs = { "Citizen", "Mayor" },
	},
	{
		Name = "Zipline",
		Setting = "AutoBoatSail",
		Actions = { "Zipline Repair", "ZQuestProgress" },
		Islands = { "Green Zone", "Great Tree" },
		Npcs = { "Zipline", "Mechanic" },
	},
	{
		Name = "Alcatraz",
		Setting = "AutoFarmLevel",
		Actions = { "Escape from Alcatraz", "Rescue Hasan" },
		Islands = { "Prison", "Underwater City" },
		Npcs = { "Hasan", "Prisoner" },
	},
	{
		Name = "Race",
		Setting = "AutoTaskEliteHunter",
		Actions = { "UpgradeRace" },
		Islands = { "Colosseum", "Kingdom of Rose" },
		Npcs = { "Race Dealer", "Race Master" },
	},
	{
		Name = "Dressrosa",
		Setting = "AutoFarmLevel",
		Actions = { "TravelDressrosa", "DressrosaQuestProgress" },
		Islands = { "Green Zone", "Dressrosa" },
		Npcs = { "Dressrosa", "King Riku" },
	},
	{
		Name = "Zou",
		Setting = "AutoFarmLevel",
		Actions = { "TravelZou" },
		Islands = { "Zou", "Great Tree" },
		Npcs = { "Zou", "Carrot" },
	},
	{
		Name = "CakePrince",
		Setting = "AutoFarmBoss",
		Actions = { "CakePrinceSpawner", "ClaimReward" },
		Islands = { "Sea of Treats", "Whole Cake" },
		Npcs = { "Cake Prince", "Big Mom" },
	},
	{
		Name = "Blackbeard",
		Setting = "AutoFarmBoss",
		Actions = { "BlackbeardReward", "ClaimReward" },
		Islands = { "Haunted Castle", "Marine Ford" },
		Npcs = { "Blackbeard", "Mysterious Man" },
	},
}

function Quests.new(state, remotes, movement, combat)
	local self = setmetatable({}, Quests)
	self.state = state
	self.remotes = remotes
	self.movement = movement
	self.combat = combat
	self.progress = {}
	self.current = nil
	self.lastStep = 0
	return self
end

function Quests:npc(name)
	local npcs = Services.Workspace:FindFirstChild("NPCs")
	if not npcs then
		return nil
	end
	for _, child in ipairs(npcs:GetChildren()) do
		if string.find(child.Name, name, 1, true) then
			return child
		end
	end
	return nil
end

function Quests:goToNpc(name)
	local npc = self:npc(name)
	if not npc then
		return false
	end
	local origin = Services.originOf(npc)
	if not origin then
		return false
	end
	if Services.distanceTo(origin) > 25 then
		self.movement:tweenTo(origin, 300)
		task.wait(0.4)
	end
	local prompt = npc:FindFirstChildWhichIsA("ProximityPrompt", true)
	if prompt then
		pcall(function()
			fireproximityprompt(prompt)
		end)
	end
	local detector = npc:FindFirstChildWhichIsA("ClickDetector", true)
	if detector then
		pcall(function()
			fireclickdetector(detector)
		end)
	end
	return true
end

function Quests:island(name)
	return self.remotes:invoke("CommF", "teleport", name) ~= nil
end

function Quests:tryActions(chain)
	for _, action in ipairs(chain.Actions) do
		local result = self.remotes:invoke("CommF", action)
		if result ~= nil then
			self.progress[chain.Name] = action
			return true
		end
	end
	return false
end

function Quests:step(chain)
	if os.clock() - self.lastStep < 1.5 then
		return false
	end
	self.lastStep = os.clock()
	for _, npcName in ipairs(chain.Npcs) do
		if self:goToNpc(npcName) then
			self.state:record(string.format("%s: talked to %s", chain.Name, npcName))
			return self:tryActions()
		end
	end
	if self:tryActions(chain) then
		return true
	end
	for _, island in ipairs(chain.Islands) do
		if self:island(island) then
			self.state:record(string.format("%s: travelled to %s", chain.Name, island))
			return true
		end
	end
	return false
end

function Quests:fightAlongTheWay()
	local target = self.combat:nearestTarget(160)
	if target then
		self.combat:fight(target)
		return true
	end
	return false
end

function Quests:loop()
	for _, chain in ipairs(CHAINS) do
		if self.state:enabled(chain.Setting) then
			self.current = chain.Name
			if self:step(chain) then
				return true
			end
			if self:fightAlongTheWay() then
				return true
			end
		end
	end
	self.current = nil
	return false
end

function Quests:reward(npcName)
	local ok = self:goToNpc(npcName)
	if ok then
		self.remotes:invoke("CommF", "ClaimReward")
		self.state:record("claimed reward from " .. npcName)
	end
	return ok
end

function Quests:status()
	if not self.current then
		return "no quest chain running"
	end
	return string.format("%s: %s", self.current, self.progress[self.current] or "searching")
end

function Quests:list()
	local names = {}
	for _, chain in ipairs(CHAINS) do
		names[#names + 1] = string.format("%s(%s)", chain.Name, self.state:enabled(chain.Setting) and "on" or "off")
	end
	return table.concat(names, " ")
end

return Quests
end

__modules["raids"] = function()
local Services = __require("services")

local Raids = {}
Raids.__index = Raids

local STAGES = {
	{ Name = "Microchip", Kind = "buy" },
	{ Name = "Head to Raid", Kind = "travel" },
	{ Name = "Open the dungeon", Kind = "interact" },
	{ Name = "Fight the waves", Kind = "combat" },
	{ Name = "Defeat the boss", Kind = "boss" },
	{ Name = "Claim reward", Kind = "claim" },
}

local RAID_ISLANDS = { "Castle on the Sea", "Sea of Treats", "Great Tree", "Haunted Castle" }
local MICROCHIP_PRICE = 100000

function Raids.new(state, remotes, movement, combat)
	local self = setmetatable({}, Raids)
	self.state = state
	self.remotes = remotes
	self.movement = movement
	self.combat = combat
	self.stage = 1
	self.startedAt = 0
	self.microchip = false
	return self
end

function Raids:beli()
	local data = Services.LocalPlayer and Services.LocalPlayer:FindFirstChild("Data")
	local beli = data and data:FindFirstChild("Beli")
	return beli and beli.Value or 0
end

function Raids:ownMicrochip()
	local backpack = Services.LocalPlayer:FindFirstChild("Backpack")
	local character = Services.character()
	for _, container in ipairs({ character, backpack }) do
		if container then
			for _, item in ipairs(container:GetChildren()) do
				if string.find(item.Name, "Microchip", 1, true) then
					return item
				end
			end
		end
	end
	return nil
end

function Raids:buyMicrochip()
	if self:ownMicrochip() then
		return true
	end
	if self:beli() < MICROCHIP_PRICE then
		self.state:record("not enough beli for a microchip")
		return false
	end
	local shop = Services.Workspace:FindFirstChild("Raids") or Services.Workspace:FindFirstChild("Dungeon")
	if shop then
		for _, child in ipairs(shop:GetDescendants()) do
			if child:IsA("ProximityPrompt") and string.find(child.ActionText or "", "Buy", 1, true) then
				pcall(function()
					fireproximityprompt(child)
				end)
				self.microchip = true
				return true
			end
		end
	end
	self.remotes:invoke("CommF", "BuyItem", "Microchip")
	self.microchip = true
	return true
end

function Raids:travelToRaid()
	for _, island in ipairs(RAID_ISLANDS) do
		if self.remotes:invoke("CommF", "teleport", island) then
			self.state:record("sailed to raid island " .. island)
			return true
		end
	end
	return false
end

function Raids:openDungeon()
	local root = Services.rootPart()
	if not root then
		return false
	end
	for _, child in ipairs(Services.Workspace:GetDescendants()) do
		if child:IsA("ProximityPrompt") and string.find(string.lower(child.ActionText or ""), "open", 1, true) then
			if (child.Parent.Position - root.Position).Magnitude < 40 then
				pcall(function()
					fireproximityprompt(child)
				end)
				return true
			end
		end
	end
	self.microchip = false
	return false
end

function Raids:claim()
	for _, pattern in ipairs({ "Claim", "Reward", "Collect" }) do
		for _, child in ipairs(Services.Workspace:GetDescendants()) do
			if child:IsA("ProximityPrompt") and string.find(child.ActionText or "", pattern, 1, true) then
				pcall(function()
					fireproximityprompt(child)
				end)
				self.state:record("claimed the raid reward")
				return true
			end
		end
	end
	self.remotes:invoke("CommF", "ClaimReward")
	return true
end

function Raids:stageStep()
	local stage = STAGES[self.stage]
	if not stage then
		self.stage = 1
		return true
	end
	if stage.Kind == "buy" then
		if self:buyMicrochip() then
			self.stage = self.stage + 1
		end
	elseif stage.Kind == "travel" then
		if self:travelToRaid() then
			self.stage = self.stage + 1
		end
	elseif stage.Kind == "interact" then
		if self:openDungeon() then
			self.stage = self.stage + 1
		end
	elseif stage.Kind == "combat" then
		local target = self.combat:nearestTarget(220)
		if target then
			self.combat:fight(target)
		else
			self.stage = self.stage + 1
		end
	elseif stage.Kind == "boss" then
		local boss = self.comfortBoss()
		if boss then
			self.combat:fight(boss, 120)
		else
			self.stage = self.stage + 1
		end
	elseif stage.Kind == "claim" then
		if self:claim() then
			self.state:increment("raids")
			self.stage = 1
			self.startedAt = os.clock()
		end
	end
	return true
end

function Raids:comfortBoss()
	for _, mob in ipairs(Services.enemies()) do
		local health = Services.healthOf(mob)
		if health > 2000 then
			return mob
		end
	end
	return nil
end

function Raids:loop()
	if not self.state:enabled("AutoFarmPirateRaid") then
		return false
	end
	if not Services.alive() then
		self.movement:awaitRespawn()
		return true
	end
	if self.startedAt == 0 then
		self.startedAt = os.clock()
	end
	if os.clock() - self.startedAt > 600 then
		self.stage = 1
		self.startedAt = os.clock()
	end
	return self:stageStep()
end

function Raids:remaining()
	local stage = STAGES[self.stage]
	return stage and stage.Name or "idle"
end

return Raids
end

__modules["remotes"] = function()
local Services = __require("services")

local Remotes = {}
Remotes.__index = Remotes

local PATHS = {
	Kitsune = "RE/Kitsune",
	RegisterAttack = "RE/RegisterAttack",
	RegisterHit = "RE/RegisterHit",
	CommF = "CommF_",
	CommE = "CommE",
	JobsRemoteFunction = "RF/JobsRemoteFunction",
	JobToolAbilities = "RF/JobToolAbilities",
	Craft = "RF/Craft",
	DragonHunter = "RF/DragonHunter",
	AccessoryMerge = "RF/AccessoryMerge",
	ChooseTeam = "ChooseTeam",
	Validator = "Validator2",
	AuraEvent = "RE/AuraEvent",
	CombatRemote = "RE/CombatRemote",
}

function Remotes.new(state)
	local self = setmetatable({}, Remotes)
	self.cache = {}
	self.lastFire = {}
	self.minimumInterval = 0.05
	self.resolved = {}
	self.state = state or nil
	self.failures = {}
	self.throttledCalls = 0
	return self
end

function Remotes:note(name, reason)
	local entry = self.failures[name]
	if not entry then
		entry = { count = 0, reason = reason }
		self.failures[name] = entry
		if self.state then
			self.state:record(string.format("remote %s failed: %s", name, reason))
		end
	end
	entry.count = entry.count + 1
	entry.reason = reason
end

function Remotes:report()
	local lines = {}
	for name, entry in pairs(self.failures) do
		lines[#lines + 1] = string.format("%s x%d %s", name, entry.count, entry.reason)
	end
	table.sort(lines)
	if #lines == 0 then
		return "remotes ok"
	end
	return "remotes: " .. table.concat(lines, " | ")
end

function Remotes:resolve(name)
	local cached = self.cache[name]
	if cached and cached.Parent then
		return cached
	end
	local path = PATHS[name] or name
	local instance = Services.fromReplicated(path)
	if not instance then
		instance = Services.ReplicatedStorage:FindFirstChild(name, true)
	end
	self.cache[name] = instance
	return instance
end

function Remotes:waitFor(name, timeout)
	local instance = self:resolve(name)
	if instance then
		return instance
	end
	local path = PATHS[name] or name
	local parent = Services.ReplicatedStorage
	for segment in string.gmatch(path, "[^/]+") do
		parent = parent and parent:WaitForChild(segment, timeout or 5)
	end
	self.cache[name] = parent
	return parent
end

function Remotes:throttled(name)
	local now = os.clock()
	local last = self.lastFire[name] or 0
	if now - last < self.minimumInterval then
		return true
	end
	self.lastFire[name] = now
	return false
end

function Remotes:invoke(name, ...)
	if self:throttled(name) then
		self.throttledCalls = self.throttledCalls + 1
		return nil
	end
	local remote = self:resolve(name)
	if not remote then
		self:note(name, "not found")
		return nil
	end
	local arguments = table.pack(...)
	local success, result = pcall(function()
		return remote:InvokeServer(table.unpack(arguments, 1, arguments.n))
	end)
	if not success then
		self:note(name, tostring(result))
		return nil
	end
	return result
end

function Remotes:fire(name, ...)
	if self:throttled(name) then
		self.throttledCalls = self.throttledCalls + 1
		return false
	end
	local remote = self:resolve(name)
	if not remote then
		self:note(name, "not found")
		return false
	end
	local arguments = table.pack(...)
	local ok, message = pcall(function()
		remote:FireServer(table.unpack(arguments, 1, arguments.n))
	end)
	if not ok then
		self:note(name, tostring(message))
	end
	return ok
end

function Remotes:startQuest(questName, level)
	return self:invoke("CommF", "StartQuest", questName, level)
end

function Remotes:abandonQuest(questName)
	return self:invoke("CommF", "AbandonQuest", questName)
end

function Remotes:setSpawnPoint()
	return self:invoke("CommF", "SetSpawnPoint")
end

function Remotes:loadItem(item)
	return self:invoke("CommF", "LoadItem", item)
end

function Remotes:templeClock(action, value)
	return self:invoke("CommF", "TempleClock", action, value)
end

function Remotes:unlockables()
	return self:invoke("CommF", "GetUnlockables")
end

function Remotes:questProgress(questName)
	return self:invoke("CommF", "ProQuestProgress", questName)
end

function Remotes:teleport(target)
	return self:invoke("CommF", "teleport", target)
end

function Remotes:unlockNext()
	return self:invoke("CommF", "UnlockNext")
end

function Remotes:unlockDifficulty(mode, difficulty)
	return self:invoke("CommF", "TryUnlockDifficulty", mode or "Simulation", difficulty or "Challenge")
end

function Remotes:registerAttack()
	return self:fire("RegisterAttack")
end

function Remotes:registerHit(target)
	return self:fire("RegisterHit", target)
end

function Remotes:craft(recipe)
	return self:invoke("Craft", recipe)
end

function Remotes:jobAbility(tool, ability)
	return self:fire("JobToolAbilities", tool, ability)
end

return Remotes
end

__modules["scheduler"] = function()
local Scheduler = {}
Scheduler.__index = Scheduler

local spawn = task.spawn

function Scheduler.new(state)
	local self = setmetatable({}, Scheduler)
	self.tasks = {}
	self.threads = {}
	self.running = false
	self.state = state or nil
	return self
end

function Scheduler:log(message)
	if self.state then
		self.state:record(message)
	end
end

function Scheduler:every(name, interval, callback)
	self.tasks[name] = {
		name = name,
		interval = interval,
		callback = callback,
		last = 0,
		runs = 0,
		errors = 0,
		enabled = true,
		running = false,
	}
	return self.tasks[name]
end

function Scheduler:cancel(name)
	self.tasks[name] = nil
end

function Scheduler:pause(name)
	local entry = self.tasks[name]
	if entry then
		entry.enabled = false
	end
end

function Scheduler:resume(name)
	local entry = self.tasks[name]
	if entry then
		entry.enabled = true
	end
end

function Scheduler:runTask(entry)
	entry.running = true
	local ok, message = pcall(entry.callback)
	entry.running = false
	if ok then
		entry.runs = entry.runs + 1
		entry.lastError = nil
		return true
	end
	entry.errors = entry.errors + 1
	entry.lastError = tostring(message)
	if entry.errors == 3 then
		self:log(string.format("task %s failing: %s", entry.name, tostring(message)))
	end
	if entry.errors > 12 then
		entry.enabled = false
		self:log(string.format("task %s disabled after %d errors: %s", entry.name, entry.errors, tostring(message)))
	end
	return false
end

function Scheduler:step()
	local now = os.clock()
	local due = {}
	for _, entry in pairs(self.tasks) do
		if entry.enabled and not entry.running and now - entry.last >= entry.interval then
			entry.last = now
			entry.running = true
			due[#due + 1] = entry
		end
	end
	for _, entry in ipairs(due) do
		spawn(function()
			self:runTask(entry)
		end)
	end
	return #due
end

function Scheduler:start()
	if self.running then
		return
	end
	self.running = true
	self.threads.heartbeat = spawn(function()
		while self.running do
			self:step()
			task.wait(0.03)
		end
	end)
end

function Scheduler:stop()
	self.running = false
	if self.threads.heartbeat then
		pcall(task.cancel, self.threads.heartbeat)
		self.threads.heartbeat = nil
	end
	for _, entry in pairs(self.tasks) do
		entry.enabled = false
	end
end

function Scheduler:report()
	local lines = {}
	for name, entry in pairs(self.tasks) do
		lines[#lines + 1] = string.format(
			"%s runs=%d errors=%d %s",
			name,
			entry.runs,
			entry.errors,
			entry.enabled and "on" or "off"
		)
	end
	table.sort(lines)
	return table.concat(lines, "\n")
end

return Scheduler
end

__modules["services"] = function()
local Services = {}

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local Workspace = game:GetService("Workspace")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local TeleportService = game:GetService("TeleportService")
local TweenService = game:GetService("TweenService")
local VirtualUser = game:GetService("VirtualUser")
local Lighting = game:GetService("Lighting")
local StarterGui = game:GetService("StarterGui")
local GuiService = game:GetService("GuiService")

Services.Players = Players
Services.RunService = RunService
Services.Workspace = Workspace
Services.ReplicatedStorage = ReplicatedStorage
Services.HttpService = HttpService
Services.TeleportService = TeleportService
Services.TweenService = TweenService
Services.VirtualUser = VirtualUser
Services.Lighting = Lighting
Services.StarterGui = StarterGui
Services.GuiService = GuiService

Services.LocalPlayer = Players.LocalPlayer

function Services.character()
	return Services.LocalPlayer and Services.LocalPlayer.Character
end

function Services.humanoid()
	local character = Services.character()
	return character and character:FindFirstChildOfClass("Humanoid")
end

function Services.rootPart()
	local character = Services.character()
	return character and character:FindFirstChild("HumanoidRootPart")
end

function Services.alive()
	local humanoid = Services.humanoid()
	return humanoid ~= nil and humanoid.Health > 0
end

function Services.waitFor(parent, name, timeout)
	if not parent then
		return nil
	end
	local existing = parent:FindFirstChild(name)
	if existing then
		return existing
	end
	return parent:WaitForChild(name, timeout or 5)
end

function Services.position()
	local root = Services.rootPart()
	return root and root.Position or Vector3.zero
end

function Services.distanceTo(position)
	local root = Services.rootPart()
	if not root or not position then
		return math.huge
	end
	return (root.Position - position).Magnitude
end

function Services.distanceBetween(a, b)
	if not a or not b then
		return math.huge
	end
	return (a - b).Magnitude
end

function Services.isAlive(instance)
	if not instance then
		return false
	end
	local humanoid = instance:FindFirstChildOfClass("Humanoid")
	return humanoid ~= nil and humanoid.Health > 0
end

function Services.healthOf(instance)
	local humanoid = instance and instance:FindFirstChildOfClass("Humanoid")
	return humanoid and humanoid.Health or 0
end

function Services.humanoidOf(instance)
	return instance and instance:FindFirstChildOfClass("Humanoid")
end

function Services.rootOf(instance)
	if not instance then
		return nil
	end
	local root = instance:FindFirstChild("HumanoidRootPart") or instance:FindFirstChild("UpperTorso") or instance.PrimaryPart
	if root then
		return root
	end
	if instance:IsA("Model") then
		local part = instance:FindFirstChildWhichIsA("BasePart", true)
		if part then
			return part
		end
		local ok, pivot = pcall(function()
			return instance:GetPivot()
		end)
		if ok and pivot then
			return { Position = pivot.Position }
		end
	end
	if instance:IsA("BasePart") then
		return instance
	end
	return nil
end

function Services.originOf(instance)
	local root = Services.rootOf(instance)
	return root and root.Position or nil
end

function Services.level()
	local stats = Services.LocalPlayer and Services.LocalPlayer:FindFirstChild("Data")
	local level = stats and stats:FindFirstChild("Level")
	return level and level.Value or 0
end

function Services.beli()
	local stats = Services.LocalPlayer and Services.LocalPlayer:FindFirstChild("Data")
	local beli = stats and stats:FindFirstChild("Beli")
	return beli and beli.Value or 0
end

function Services.fragments()
	local stats = Services.LocalPlayer and Services.LocalPlayer:FindFirstChild("Data")
	local fragments = stats and stats:FindFirstChild("Fragments")
	return fragments and fragments.Value or 0
end

function Services.fromReplicated(path)
	local node = ReplicatedStorage
	for segment in string.gmatch(path, "[^/]+") do
		node = node and node:FindFirstChild(segment)
	end
	return node
end

function Services.enemies()
	local folder = Workspace:FindFirstChild("Enemies")
	local list = {}
	if not folder then
		return list
	end
	for _, mob in ipairs(folder:GetChildren()) do
		if Services.isAlive(mob) then
			list[#list + 1] = mob
		end
	end
	return list
end

function Services.nearestEnemy(maxDistance, ignored)
	local best, bestDistance = nil, maxDistance or math.huge
	for _, mob in ipairs(Services.enemies()) do
		if not ignored or not ignored[mob] then
			local origin = Services.originOf(mob)
			if origin then
				local distance = Services.distanceTo(origin)
				if distance < bestDistance then
					best, bestDistance = mob, distance
				end
			end
		end
	end
	return best, bestDistance
end

function Services.notify(message, duration)
	pcall(function()
		StarterGui:SetCore("SendNotification", { Title = "Quantum Onyx", Text = message, Duration = duration or 4 })
	end)
end

function Services.serverHop()
	local success, result = pcall(function()
		return HttpService:JSONDecode(game:HttpGet("https://games.roblox.com/v1/games/" .. game.PlaceId .. "/servers/Public?sortOrder=Asc&limit=100"))
	end)
	if not success or not result or not result.data then
		return false
	end
	for _, server in ipairs(result.data) do
		if server.playing < server.maxPlayers and server.id ~= game.JobId then
			pcall(function()
				TeleportService:TeleportToPlaceInstance(game.PlaceId, server.id, Services.LocalPlayer)
			end)
			return true
		end
	end
	return false
end

return Services
end

__modules["shop"] = function()
local Services = __require("services")
local Data = __require("data")

local Shop = {}
Shop.__index = Shop

local MELEE = {
	{ Name = "Black Leg", Setting = "BuyBlackLeg", Price = 1500000 },
	{ Name = "Electro", Setting = "BuyElectro", Price = 500000 },
	{ Name = "Fishman Karate", Setting = "BuyFishmanKarate", Price = 750000 },
	{ Name = "Superhuman", Setting = "BuySuperhuman", Price = 3000000 },
	{ Name = "Death Step", Setting = "BuyDeathStep", Price = 2500000 },
	{ Name = "Sharkman Karate", Setting = "BuySharkmanKarate", Price = 2500000 },
	{ Name = "Electric Claw", Setting = "BuyElectricClaw", Price = 3000000 },
	{ Name = "Dragon Talon", Setting = "BuyDragonTalon", Price = 5000000 },
	{ Name = "Sanguine Art", Setting = "BuySanguineArt", Price = 5000000 },
	{ Name = "Godhuman", Setting = "BuyGodhuman", Price = 5000000 },
}

local GEAR = {
	{ Name = "Microchip", Setting = "AutoBuyChip", Price = 100000 },
	{ Name = "Enhancement Color", Setting = "AutoBuyEnchancementColor", Price = 500000 },
	{ Name = "Trinket", Setting = "AutoBuyTrinkets", Price = 250000 },
}

local BOATS = {
	{ Name = "Speed Boat", Price = 500000 },
	{ Name = "Sloop", Price = 10000 },
	{ Name = "Fishing Boat", Price = 250000 },
	{ Name = "Pirate Ship", Price = 1000000 },
}

function Shop.new(state, remotes, movement)
	local self = setmetatable({}, Shop)
	self.state = state
	self.remotes = remotes
	self.movement = movement
	self.ownedStyles = {}
	self.lastPurchase = 0
	return self
end

function Shop:beli()
	local data = Services.LocalPlayer and Services.LocalPlayer:FindFirstChild("Data")
	local beli = data and data:FindFirstChild("Beli")
	return beli and beli.Value or 0
end

function Shop:hasItem(name)
	local character = Services.character()
	local backpack = Services.LocalPlayer:FindFirstChild("Backpack")
	for _, container in ipairs({ character, backpack }) do
		if container then
			for _, item in ipairs(container:GetChildren()) do
				if string.find(item.Name, name, 1, true) then
					return item
				end
			end
		end
	end
	return nil
end

function Shop:prompts()
	local list = {}
	for _, child in ipairs(Services.Workspace:GetDescendants()) do
		if child:IsA("ProximityPrompt") and (child.Parent:IsA("BasePart") or child.Parent:IsA("Model")) then
			list[#list + 1] = child
		end
	end
	return list
end

function Shop:interactWith(npcName)
	local npcs = Services.Workspace:FindFirstChild("NPCs")
	if not npcs then
		return false
	end
	for _, npc in ipairs(npcs:GetChildren()) do
		if string.find(npc.Name, npcName, 1, true) then
			local origin = Services.originOf(npc)
			if origin then
				self.movement:tweenTo(origin, 280)
			end
			for _, prompt in ipairs(npc:GetDescendants()) do
				if prompt:IsA("ProximityPrompt") then
					pcall(function()
						fireproximityprompt(prompt)
					end)
					return true
				end
			end
			for _, detector in ipairs(npc:GetDescendants()) do
				if detector:IsA("ClickDetector") then
					pcall(function()
						fireclickdetector(detector)
					end)
					return true
				end
			end
		end
	end
	return false
end

function Shop:buyMelee(entry)
	if self:hasItem(entry.Name) then
		self.ownedStyles[entry.Name] = true
		return false
	end
	if self:beli() < entry.Price then
		return false
	end
	if self.remotes:invoke("CommF", "BuyItem", entry.Name) then
		self.state:record("bought melee style " .. entry.Name)
		return true
	end
	local bought = self:interactWith("Fighting Style Dealer")
	if bought then
		self.state:record("requested melee style " .. entry.Name)
	end
	return bought
end

function Shop:buyFromDealer(itemName, price)
	if type(itemName) ~= "string" then
		return false
	end
	if self:hasItem(itemName) then
		return false
	end
	if price and self:beli() < price then
		return false
	end
	local ok = self.remotes:invoke("CommF", "BuyItem", itemName)
	if ok then
		self.state:record("bought " .. itemName)
	end
	return ok ~= nil
end

function Shop:itemsToBuy()
	local list = {}
	for _, entry in ipairs(Data.ItemsToBuy or {}) do
		if type(entry) == "table" then
			list[#list + 1] = { Name = entry[1] or entry.Name, Price = entry[2] or entry.Price }
		elseif type(entry) == "string" then
			list[#list + 1] = { Name = entry }
		end
	end
	return list
end

function Shop:loop()
	if os.clock() - self.lastPurchase < 2 then
		return false
	end
	for _, entry in ipairs(self:meleeList()) do
		local wanted = self.state:enabled(entry.Setting or "") or self.state:enabled("AutoBuyMelee")
		if wanted and not self.ownedStyles[entry.Name] then
			self.lastPurchase = os.clock()
			if self:buyMelee(entry) then
				return true
			end
		end
	end
	for _, entry in ipairs(GEAR) do
		if self.state:enabled(entry.Setting) then
			local owned = self:hasItem(entry.Name)
			if not owned and self:beli() >= entry.Price then
				self.lastPurchase = os.clock()
				self.remotes:invoke("CommF", "BuyItem", entry.Name)
				self.state:record("bought " .. entry.Name)
				return true
			end
		end
	end
	return false
end

function Shop:meleeList()
	local list = {}
	local bySea = Data.MeleeNames or {}
	for _, sea in ipairs({ "Sea_1", "Sea_2", "Sea_3" }) do
		for _, name in ipairs(bySea[sea] or {}) do
			local details = (Data.Melees or {})[name] or {}
			local price = 0
			for _, entry in ipairs(MELEE) do
				if entry.Name == name then
					price = entry.Price
				end
			end
			list[#list + 1] = {
				Name = name,
				Price = price,
				Npc = details.Npc or details.npc or details.Model,
				Position = details.CFrame and details.CFrame.Position or details.cframe and details.cframe.Position,
			}
		end
	end
	if #list == 0 then
		for _, entry in ipairs(MELEE) do
			list[#list + 1] = entry
		end
	end
	return list
end

function Shop:boatList()
	local list = {}
	for _, name in ipairs(Data.BoatsList or {}) do
		list[#list + 1] = { Name = name, Price = 0 }
	end
	if #list == 0 then
		for _, entry in ipairs(BOATS) do
			list[#list + 1] = entry
		end
	end
	return list
end

function Shop:buyBoat()
	local list = self:boatList()
	local index = self.state:get("BoatSelected") or 1
	local boat = list[index] or list[1]
	if not boat then
		return false
	end
	local npc = self:interactWith("Boat Dealer") or self:interactWith("Boat Seller")
	if npc then
		self.state:record("bought boat " .. boat.Name)
	end
	return npc
end

function Shop:buySpawnPoint()
	local ok = self.remotes:setSpawnPoint()
	if ok then
		self.state:record("spawn point set")
	end
	return ok
end

function Shop:protectBoat()
	local character = Services.character()
	local boat = character and (character:FindFirstChild("Boat") or Services.Workspace:FindFirstChild("Boat"))
	if not boat then
		if self.state:enabled("AutoBuyNewBoatWhendies") and Services.alive() then
			return self:buyBoat()
		end
		return false
	end
	local origin = Services.originOf(boat)
	if origin and Services.distanceTo(origin) > 60 then
		self.movement:teleportToModel(boat)
		return true
	end
	return false
end

function Shop:available()
	local list = {}
	for _, entry in ipairs(MELEE) do
		if self:beli() >= entry.Price and not self.ownedStyles[entry.Name] then
			list[#list + 1] = entry.Name
		end
	end
	return list
end

return Shop
end

__modules["state"] = function()
local Services = __require("services")

local State = {}
State.__index = State

function State.new(config)
	local self = setmetatable({}, State)
	self.config = config
	self.values = {}
	self.flags = {
		farming = false,
		chest = false,
		combat = false,
		hopping = false,
		awaitingRespawn = false,
	}
	self.counters = {
		chests = 0,
		bosses = 0,
		quests = 0,
		attacks = 0,
		sessions = 1,
		fishes = 0,
		candies = 0,
		rolls = 0,
		raids = 0,
		statPoints = 0,
	}
	self.startClock = os.clock()
	self.webhook = { queue = {}, sending = false, url = "" }
	self.log = {}
	for key, value in pairs(config.defaults) do
		self.values[key] = value
	end
	return self
end

function State:get(key)
	return self.values[key]
end

function State:set(key, value)
	self.values[key] = value
	return value
end

function State:enabled(key)
	return self.values[key] == true
end

function State:increment(counter, amount)
	self.counters[counter] = (self.counters[counter] or 0) + (amount or 1)
end

function State:enabledCount()
	local count = 0
	for _, value in pairs(self.values) do
		if value == true then
			count = count + 1
		end
	end
	return count
end

function State:uptime()
	local seconds = math.floor(os.clock() - self.startClock)
	local hours = math.floor(seconds / 3600)
	local minutes = math.floor((seconds % 3600) / 60)
	return string.format("%02d:%02d:%02d", hours, minutes, seconds % 60)
end

function State:settingsSnapshot()
	local snapshot = {}
	for key, value in pairs(self.values) do
		local kind = type(value)
		if kind == "boolean" or kind == "number" or kind == "string" then
			snapshot[key] = value
		end
	end
	return snapshot
end

function State:save()
	if not (writefile and isfile) then
		return false
	end
	local encoded = Services.HttpService:JSONEncode(self:settingsSnapshot())
	local ok = pcall(function()
		writefile(self.config.identity.SettingsFile, encoded)
	end)
	if not ok and not self.saveWarned then
		self.saveWarned = true
		self:record("settings could not be saved (writefile blocked)")
	end
	return ok
end

function State:load()
	if not (readfile and isfile) then
		return false
	end
	local filename = self.config.identity.SettingsFile
	if select(2, pcall(isfile, filename)) ~= true then
		return false
	end
	local ok, decoded = pcall(function()
		return Services.HttpService:JSONDecode(readfile(filename))
	end)
	if not ok or type(decoded) ~= "table" then
		self:record("settings file unreadable, using defaults")
		return false
	end
	local applied, rejected = 0, 0
	for key, value in pairs(decoded) do
		local current = self.values[key]
		if current ~= nil and type(value) == type(current) then
			self.values[key] = value
			applied = applied + 1
		elseif current ~= nil then
			rejected = rejected + 1
		end
	end
	self:record(string.format("settings loaded: %d applied, %d rejected", applied, rejected))
	return true
end

function State:record(message)
	local entry = string.format("[%s] %s", self:uptime(), message)
	table.insert(self.log, entry)
	if #self.log > 200 then
		table.remove(self.log, 1)
	end
	if self.values.LogToWebhook and #self.webhook.url > 0 then
		self:enqueueWebhook(message)
	end
	return entry
end

function State:enqueueWebhook(message)
	if #self.webhook.url == 0 then
		return
	end
	table.insert(self.webhook.queue, {
		content = string.format("**Quantum Onyx** `%s` %s", self:uptime(), message),
	})
	if #self.webhook.queue > 60 then
		table.remove(self.webhook.queue, 1)
	end
end

function State:setWebhook(url)
	self.webhook.url = url or ""
end

function State:flushWebhook()
	if self.webhook.sending or #self.webhook.queue == 0 or #self.webhook.url == 0 then
		return
	end
	self.webhook.sending = true
	local payload = table.remove(self.webhook.queue, 1)
	task.spawn(function()
		pcall(function()
			Services.HttpService:PostAsync(self.webhook.url, Services.HttpService:JSONEncode(payload), Enum.HttpContentType.ApplicationJson)
		end)
		self.webhook.sending = false
	end)
end

function State:summary()
	return string.format(
		"uptime %s | level %d | beli %d | chests %d | bosses %d | quests %d | attacks %d",
		self:uptime(), Services.level(), Services.beli(), self.counters.chests,
		self.counters.bosses, self.counters.quests, self.counters.attacks
	)
end

return State
end

__modules["trade"] = function()
local Services = __require("services")

local Trade = {}
Trade.__index = Trade

local CONFIRM_BUTTONS = { "Accept", "Confirm", "Ready" }

function Trade.new(state, remotes, movement)
	local self = setmetatable({}, Trade)
	self.state = state
	self.remotes = remotes
	self.movement = movement
	self.partner = nil
	self.offered = {}
	self.sending = false
	return self
end

function Trade:hub()
	return Services.Workspace:FindFirstChild("TradeHub") or Services.Workspace:FindFirstChild("TradingPlaza")
end

function Trade:hubPosition()
	local hub = self:hub()
	if not hub then
		return nil
	end
	return Services.originOf(hub) or (hub:IsA("BasePart") and hub.Position) or nil
end

function Trade:openHub()
	local position = self:hubPosition()
	if not position then
		return false
	end
	self.movement:tweenTo(position, 300)
	return true
end

function Trade:invite(player)
	if not player or player == Services.LocalPlayer then
		return false
	end
	self.remotes:invoke("CommF", "Trade", "Invite", player.Name)
	self.state:record("trade invite sent to " .. player.Name)
	return true
end

function Trade:findPartner(name)
	for _, player in ipairs(Services.Players:GetPlayers()) do
		if player ~= Services.LocalPlayer and (not name or string.find(player.Name, name, 1, true)) then
			return player
		end
	end
	return nil
end

function Trade:tradeGui()
	local playerGui = Services.LocalPlayer and Services.LocalPlayer:FindFirstChild("PlayerGui")
	if not playerGui then
		return nil
	end
	for _, gui in ipairs(playerGui:GetDescendants()) do
		if gui:IsA("ScreenGui") and string.find(gui.Name, "Trade", 1, true) then
			return gui
		end
	end
	return nil
end

function Trade:offerItem(itemName)
	local gui = self:tradeGui()
	if not gui then
		return false
	end
	local backpack = Services.LocalPlayer:FindFirstChild("Backpack")
	local tool = backpack and backpack:FindFirstChild(itemName)
	if not tool then
		return false
	end
	for _, button in ipairs(gui:GetDescendants()) do
		if button:IsA("TextButton") and button.Name == "Add" then
			pcall(function()
				button:Activate()
			end)
			table.insert(self.offered, itemName)
			return true
		end
	end
	return false
end

function Trade:confirm()
	local gui = self:tradeGui()
	if not gui then
		return false
	end
	for _, button in ipairs(gui:GetDescendants()) do
		if button:IsA("TextButton") then
			for _, name in ipairs(CONFIRM_BUTTONS) do
				if string.find(button.Name, name, 1, true) then
					pcall(function()
						button:Activate()
					end)
					return true
				end
			end
		end
	end
	return false
end

function Trade:waitForGui(timeout)
	local started = os.clock()
	while os.clock() - started < (timeout or 8) do
		local gui = self:tradeGui()
		if gui then
			return gui
		end
		task.wait(0.25)
	end
	return nil
end

function Trade:run(partnerName, items)
	self.sending = true
	self.offered = {}
	local partner = self:findPartner(partnerName)
	if not partner then
		self.sending = false
		return false
	end
	self.partner = partner
	self.remotes:invoke("CommF", "Trade", "Invite", partner.Name)
	if not self:waitForGui(8) then
		self.sending = false
		return false
	end
	for _, item in ipairs(items or {}) do
		self:offerItem(item)
		task.wait(0.2)
	end
	self:confirm()
	task.wait(1)
	self:confirm()
	self.sending = false
	self.state:record(string.format("trade with %s finished (%d items)", partner.Name, #self.offered))
	return true
end

function Trade:dropTrade(name)
	self.partner = nil
	self.offered = {}
	self.sending = false
	self.state:record("trade cancelled" .. (name and (" for " .. name) or ""))
end

function Trade:valueOf(itemName)
	local values = self.remotes:invoke("CommF", "GetAllItemValues")
	if type(values) ~= "table" then
		return 0
	end
	return values[itemName] or 0
end

return Trade
end

__modules["ui"] = function()
local Services = __require("services")
local Data = __require("data")
local Library = __require("library")
local FuncsModule = __require("funcs")
local UITabs = __require("ui_tabs")
local Module = __require("module")
local ActionsModule = __require("actions")

local Ui = {}
Ui.__index = Ui

local TAB_ORDER = { "Home", "Sub", "SeaEvents", "Player", "Dragon", "Raid", "Trial", "Travel", "Shop", "Misc", "Web" }

local TAB_ALIASES = { Sevent = "SeaEvents" }

local ACTION_NAMES = {
	"AutoStats",
	"BribeLeviathan",
	"BuyCyborgRace",
	"BuyGhoulRace",
	"BuyItem",
	"BuyNewBoat",
	"BuySelectedFruit",
	"BuyTrinket",
	"ChangeDracoRace",
	"CleanMemory",
	"CraftPrehistoricItem",
	"CraftScroll",
	"ForceFPSBoost",
	"FuseTrinket",
	"GetAllBoats",
	"GetFruitSpawnStatus",
	"GetFruitStock",
	"GetPlayerHunterQuest",
	"GetPlayerList",
	"GetStatsInfo",
	"HopToFruit",
	"InitTempleOfTime",
	"JoinAPI",
	"JoinRaidBossServer",
	"OnAutoHop30Mins",
	"OnAutoLoadScript",
	"OnCamLockToggle",
	"OnFastModeToggle",
	"OnSpectateToggle",
	"OnTPPlayerToggle",
	"OpenAdvFruitShop",
	"OpenAwakenings",
	"OpenDevConsole",
	"OpenFishIndex",
	"OpenHakiColors",
	"OpenNormalFruitShop",
	"OpenTitleNames",
	"OpenTrinketMergeGUI",
	"OpenTrinketRefineGUI",
	"OpenTrinketScrapGUI",
	"PlayerStatus",
	"RedeemAllCodes",
	"RefineTrinket",
	"RejoinServer",
	"RemoveEffects",
	"ResetCharHead",
	"SendDataLogNow",
	"SendTestWebhook",
	"ServerHop",
	"SetJumpPower",
	"SetWalkSpeed",
	"StatusServer",
	"StopAll",
	"TPAdvFruitDealer",
	"TPDojoTrainer",
	"TPDragonHunter",
	"TPDragonWizard",
	"TPDungeonBack",
	"TPDungeonHub",
	"TPRaceDoor",
	"TPTrialArea",
	"TeleportJobID",
	"TeleportQuantumPremium",
	"ToggleAntiAFK",
	"ToggleBlackScreen",
	"ToggleDamageCounter",
	"ToggleHopAdmin",
	"ToggleInfiniteZoom",
	"ToggleNotifications",
	"ToggleUpgradeDragonTalon",
	"ToggleWalkInWater",
	"ToggleWhiteScreen",
	"ToggleXray",
	"UnlockDungeonDifficulty",
}

function Ui.new(state, config, app)
	local self = setmetatable({}, Ui)
	self.state = state
	self.config = config
	self.app = app
	self.window = nil
	self.tabs = {}
	self.status = nil
	self.actions = nil
	self.extraTabs = {}
	return self
end

function Ui:bindActions()
	local actions = ActionsModule.new(self.app)
	local bound = {}
	for _, name in ipairs(ACTION_NAMES) do
		bound[name] = function(...)
			return actions[name](actions, ...)
		end
	end
	self.actions = bound
	return bound
end

function Ui:build()
	if self.window then
		return self.window
	end
	self.window = Library.new(self.config.identity.Name, self.config.identity.Version)

	for _, name in ipairs(TAB_ORDER) do
		self.tabs[name] = self.window:addTab(name)
	end
	for alias, target in pairs(TAB_ALIASES) do
		self.tabs[alias] = self.tabs[target]
	end

	local actions = self:bindActions()
	local funcs = FuncsModule.Init({
		Settings = self.state.values,
		Module = Module,
		Tween = nil,
	})

	local ctx = {
		Funcs = funcs,
		Settings = self.state.values,
		Module = Module,
		Data = Data,
		Actions = actions,
	}
	self.ctx = ctx

	local ok, err = pcall(UITabs.BuildAll, self.tabs, ctx)
	self.tabsBuilt = ok
	if not ok then
		self.state:record("UI tabs failed: " .. tostring(err))
		Services.notify("UI tabs failed: " .. tostring(err))
	end

	local statusTab = self.window:addTab("Status")
	local section = statusTab:addSection()
	local menu = section:addMenu("Runtime")
	self.status = menu:addLabel("Summary", self.state:summary())
	self.coverage = menu:addLabel("Coverage", self.app.features:report())
	menu:addLabel("Server", self.actions.StatusServer())
	menu:addLabel("Player", self.actions.PlayerStatus())
	menu:addLabel("Fruits", self.actions.GetFruitSpawnStatus())
	self.extraTabs.Status = statusTab

	local settingsTab = self.window:addTab("Console")
	local consoleSection = settingsTab:addSection()
	local consoleMenu = consoleSection:addMenu("Control")
	consoleMenu:addButton("Save Settings", function()
		self.state:save()
		Services.notify("settings saved")
	end)
	consoleMenu:addButton("Hop Server", function()
		self.state:record("manual hop")
		Services.serverHop()
	end)
	consoleMenu:addButton("Rejoin", function()
		pcall(function()
			Services.TeleportService:Teleport(game.PlaceId, Services.LocalPlayer)
		end)
	end)
	consoleMenu:addButton("Stop Everything", function()
		self.app:stop()
	end)
	self.log = consoleMenu:addLabel("Log", "ready")
	self.extraTabs.Console = settingsTab

	return self
end

function Ui:refresh()
	if not self.status then
		return
	end
	self.status:RefreshDesc(self.state:summary())
	if self.coverage then
		self.coverage:RefreshDesc(self.app.features:report())
	end
	if self.log and #self.state.log > 0 then
		self.log:RefreshDesc(self.state.log[#self.state.log])
	end
	if self.app and self.app.islands then
		local serverInfo = Module._ServerInfo
		if serverInfo then
			serverInfo:RefreshDesc(self.actions.StatusServer())
		end
	end
end

function Ui:destroy()
	if self.window then
		self.window:destroy()
	end
end

return Ui
end

__modules["ui_tabs"] = function()
local UITabs = {}

function UITabs.BuildHome(Tab, ctx)
	local Funcs = ctx.Funcs
	local Settings = ctx.Settings
	local Module = ctx.Module
	local Data = ctx.Data or {}
	local Actions = ctx.Actions or {}

	local Home_Left = Tab.Home:addSection()
	local Home_Menu = Home_Left:addMenu("Main Farm")
	local EnabledFunctionsLabel = Home_Menu:addLabel("Debug Functions", "None")
	task.spawn(function()
		local Initialized = false
		while true do
			task.wait(1)
			local List = Module.GetEnabledFunctionNames()
			local MultiEnabled = false
			for _, v in ipairs(List) do
				if Module.IsMultiFunction(v) then
					MultiEnabled = true
					break
				end
			end
			if MultiEnabled and not Initialized and Module.ActiveFunction == nil then
				EnabledFunctionsLabel:RefreshDesc('<font color="#FFAA00"><b>Initializing Multifunctions, wait...</b></font>')
			else
				if MultiEnabled then Initialized = true end
				local Count = 0
				for _, v in ipairs(List) do
					local fn = Module.Functions[v]
					if fn and not fn.NoLock and not Module.IsMultiFunction(v) then Count = Count + 1 end
				end
				local Parts = {}
				for _, v in ipairs(List) do
					local fn = Module.Functions[v]
					if fn and not fn.NoLock then
						local title = (Module.FunctionDisplayNames and Module.FunctionDisplayNames[v]) or v
						local color = (Module.IsMultiFunction(v) or Count < 2) and "#00FF00" or "#FF0000"
						table.insert(Parts, '<font color="' .. color .. '"><b>' .. title .. '</b></font>')
					end
				end
				EnabledFunctionsLabel:RefreshDesc(#Parts > 0 and table.concat(Parts, "\n") or "None")
			end
		end
	end)

	Funcs:CreateDropdown(Home_Menu, "Weapon", "SelectWeapon", "Melee", { "Melee", "Sword", "Blox Fruit", "Gun" }, { global = true })
	Funcs:CreateDropdown(Home_Menu, "Farm Method", "FarmMode", "Quest", { "Quest", "No Quest", "Nearest" }, { global = true })
	Funcs:CreateDropdown(Home_Menu, "Quest Farm Mode", "QuestFarmMode", "Double Quest", { "Single Quest", "Double Quest", "Triple Quest" }, { global = true, save = true })
	Funcs:CreateSlider(Home_Menu, "Nearest (Distance)", "checknearestdist", 1000, 5000, 1500, { global = true })
	Funcs:CreateToggle(Home_Menu, "Auto Farm", "AutoFarm", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(Home_Menu, "Take Quest", "AcceptQuests", false, { global = true, save = true, description = "Accept Quest for Bones/Cakes" })
	Funcs:CreateToggle(Home_Menu, "Auto Bones", "AutoFarmBones", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(Home_Menu, "Enable Mastery", "MasteryFarm", false, { global = true, save = true })
	Funcs:CreateSlider(Home_Menu, "Health Mob%", "HealthMob", 15, 100, 25, { global = true })
	Funcs:CreateToggle(Home_Menu, "Auto Random Surprise", "Auto_Random_Surprise", false, { global = true, save = true })
	Funcs:CreateToggle(Home_Menu, "Auto Pray", "AutoPray", false, { global = true })
	Funcs:CreateToggle(Home_Menu, "Auto Try Luck", "AutoTryLuck", false, { global = true })
	Funcs:CreateToggle(Home_Menu, "Auto Katakuri", "AutoFarmPrince", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(Home_Menu, "Ignore Katakuri", "IgnoreCakePrince", false, { global = true })
	Funcs:CreateToggle(Home_Menu, "Auto Dough King", "AutoDoughKing", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(Home_Menu, "Ignore Farm Dough King Item", "IgnoreDoughChaliceFarm", false, { global = true, save = true, description = "this function will make the Auto Dough King only focus on boss and will not try to get chalice" })

	Funcs:CreateDropdown(Home_Menu, "Select Material", "SelectMaterial", (Data.Materials and Data.Materials[1]) or "Leather + Scrap Metal", Data.Materials or {}, { global = true })
	Funcs:CreateToggle(Home_Menu, "Auto Farm Material", "AutoMaterial", false, { global = true, stop = true })

	local Boss_Menu = Home_Left:addMenu("Boss Farm")
	Funcs:CreateDropdown(Boss_Menu, "Select Boss", "SelectBoss", 1, Data.BossNames or {}, { global = true })
	Funcs:CreateToggle(Boss_Menu, "Auto Farm Boss", "AutoFarmBoss", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(Boss_Menu, "Auto Kill All Bosses", "AutoKillAllBosses", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(Boss_Menu, "Get Boss Quest", "GetBossQuest", false, { global = true, save = true, description = "Automatically takes the boss quest before attacking" })

	local Tyrant_Menu = Home_Left:addMenu("Tyrant Farm")
	Funcs:CreateToggle(Tyrant_Menu, "Auto Summon Kill Tyrant Of The Skies", "AutoTyrantOfTheSkies", false, { global = true, save = true, stop = true, description = "turn on auto skill or gun shooting for destroying vases" })
	Funcs:CreateToggle(Tyrant_Menu, "Use Skull Guitar for Vases", "ShootGunTyrant", true, { global = true, save = true, description = "Uses Skull Guitar custom shoot to destroy Tyrant vases" })

	local Chest_Menu = Home_Left:addMenu("Chest Farm")
	Funcs:CreateToggle(Chest_Menu, "Start Farming Chest", "AutoChest", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(Chest_Menu, "Stop If Items", "StopChest", false, { global = true, save = true })
	Funcs:CreateToggle(Chest_Menu, "Auto Hop Server On Chests", "AutoHopChest", false, { global = true, save = true })
	Funcs:CreateSlider(Chest_Menu, "Chest Hop Target Count", "ChestHopCount", 1, 50, 10, { global = true, save = true })
	Funcs:CreateToggle(Chest_Menu, "Stop Hop If Chalice / Fist", "StopHopChestIfChalice", true, { global = true, save = true })

	local Home_Right = Tab.Home:addSection()
	local Settings_Menu = Home_Right:addMenu("Farm Settings")
	Funcs:CreateSlider(Settings_Menu, "Tweening Speed", "TweenSpeed", 10, 250, 230, { global = true })
	Funcs:CreateToggle(Settings_Menu, "Lock Anchored Y", "ForceAnchoredY", false, { locked = true, save = true, global = true })
	Funcs:CreateToggle(Settings_Menu, "Bypass TP ", "BypassTP", false, { locked = true, save = true, global = true })
	Funcs:CreateSlider(Settings_Menu, "Farm Distance", "PosY", 0, 30, 18, { global = true })
	Funcs:CreateSlider(Settings_Menu, "Bring Radius", "BringMonsterRadius", 150, 400, 350, { global = true })
	Funcs:CreateDropdown(Settings_Menu, "Pos Method", "PosMethod", "Above", { "Above", "Orbit" }, { global = true })
	Funcs:CreateToggle(Settings_Menu, "Start Bring", "BringMonster", true, { global = true, save = true })
	Funcs:CreateDropdown(Settings_Menu, "Attack Method", "FastSettings", "Fast Attack", { "Fast Attack", "Legit Attack" }, { global = true })
	Funcs:CreateSlider(Settings_Menu, "Fast Attack Delay", "FastAttackDelay", 0, 1, 0, { global = true, step = 0.01 })
	Funcs:CreateToggle(Settings_Menu, "Fast Attack", "AutoAttack", true, { global = true, save = true })
	Funcs:CreateToggle(Settings_Menu, "Quantum Attack", "QuantumAttack", false, { global = true })
	Funcs:CreateToggle(Settings_Menu, "Auto Attack Gun", "AutoAttackGun", true, { global = true, save = true })
	Funcs:CreateDropdown(Settings_Menu, "Dragonstorm Mode", "DragonstormMode", "Spread Damage", { "Spread Damage", "Single Damage" }, { global = true, save = true, description = "Choose between Spread Damage or Single Damage for Dragonstorm gun" })
	Funcs:CreateSlider(Settings_Menu, "Gun Shoot Amount", "ShootAmount", 1, 10, 1, { global = true, save = true, description = "Number of shots to fire per attack cycle" })
	Funcs:CreateToggle(Settings_Menu, "Remove Fast Attack Animation", "RemoveAnimationFast", true, { global = true, save = true })
	Funcs:CreateToggle(Settings_Menu, "attack mobs", "attackmobs", true, { global = true, save = true })
	Funcs:CreateToggle(Settings_Menu, "attack players", "attackplayers", true, { global = true, save = true })
	Funcs:CreateToggle(Settings_Menu, "Auto Activate Observation Haki", "AutoActivateObservationHaki", false, { global = true, save = true })
	Funcs:CreateToggle(Settings_Menu, "Auto Set Spawn Point", "AutoSetSpawnPoint", false, { global = true, save = true })
	Funcs:CreateToggle(Settings_Menu, "Debounce Quests", "QuestDebounce", false, { global = true })
	Funcs:CreateToggle(Settings_Menu, "Bypass Get Quest", "BypassGetQuest", false, { global = true, save = true, description = "Gets the quest without teleporting to the quest NPC" })
	Funcs:CreateDropdown(Settings_Menu, "Select Team", "TeamSelectLoad", 1, { "Pirates", "Marines" }, { global = true })
	Funcs:CreateToggle(Settings_Menu, "Auto Load Script on Load", "AutoLoadScriptonLoad", false, { global = true, save = true, description = "Works on higher unc executors", callback = Actions.OnAutoLoadScript })
	Funcs:CreateToggle(Settings_Menu, "Disable Damage Counter", "DisableDamageCounter", false, { callback = Actions.ToggleDamageCounter })
	Funcs:CreateToggle(Settings_Menu, "Disable Notifications", "DisableNotifications", false, { callback = Actions.ToggleNotifications })
	Funcs:CreateToggle(Settings_Menu, "Walk in Water", "Water", true, { callback = Actions.ToggleWalkInWater })
	Funcs:CreateSlider(Settings_Menu, "Server Hop Delay (s)", "HopDelay", 1, 60, 10, { global = true, save = true, description = "Delay in seconds before hopping servers" })
	Funcs:CreateToggle(Settings_Menu, "Auto Hop when 30mins", "AutoHopwhen30mins", false, { locked = true, global = true, save = true, callback = Actions.OnAutoHop30Mins })
	Funcs:CreateToggle(Settings_Menu, "Auto Hop When Admin Joined", "HopWhenAdmin", true, { callback = Actions.ToggleHopAdmin })
	Funcs:CreateToggle(Settings_Menu, "Anti Afk", "AntiAFK", true, { callback = Actions.ToggleAntiAFK })
	if Actions.RemoveEffects then
		Settings_Menu:addButton("Remove Effects", Actions.RemoveEffects)
	end

	local Skills_Menu = Home_Right:addMenu("Farm Settings")
	Funcs:CreateDropdown(Skills_Menu, "Select Skills", "SelectSkills", "Blox Fruit", { "Blox Fruit", "Melee", "Sword", "Gun" }, { global = true }, true)
	Funcs:CreateDropdown(Skills_Menu, "Blox Fruit Skills", "BloxFruitKeys", "Z", { "Z", "X", "C", "V", "F" }, { global = true }, true)
	Funcs:CreateDropdown(Skills_Menu, "Melee Skills", "MeleeKeys", "Z", { "Z", "X", "C" }, { global = true }, true)
	Funcs:CreateDropdown(Skills_Menu, "Sword Skills", "SwordKeys", "Z", { "Z", "X" }, { global = true }, true)
	Funcs:CreateDropdown(Skills_Menu, "Gun Skills", "GunKeys", "Z", { "Z", "X" }, { global = true }, true)
	Funcs:CreateToggle(Skills_Menu, "Auto Use Skills", "AutoSkills", false, { global = true, save = true })

	local SkillsTime_Menu = Home_Right:addMenu("Skills Settings")
	Funcs:CreateSlider(SkillsTime_Menu, "Z Hold Time (ms)", "HoldTime_Z", 0, 5, 0, { global = true, save = true, step = 0.1 })
	Funcs:CreateSlider(SkillsTime_Menu, "X Hold Time (ms)", "HoldTime_X", 0, 5, 0, { global = true, save = true, step = 0.1 })
	Funcs:CreateSlider(SkillsTime_Menu, "C Hold Time (ms)", "HoldTime_C", 0, 5, 0, { global = true, save = true, step = 0.1 })
	Funcs:CreateSlider(SkillsTime_Menu, "V Hold Time (ms)", "HoldTime_V", 0, 5, 0, { global = true, save = true, step = 0.1 })
	Funcs:CreateSlider(SkillsTime_Menu, "F Hold Time (ms)", "HoldTime_F", 0, 5, 0, { global = true, save = true, step = 0.1 })
	Funcs:CreateSlider(SkillsTime_Menu, "Blox Fruit Skill Delay (ms)", "BloxFruitDelay", 0, 5, 0, { global = true, save = true, step = 0.1 })
	Funcs:CreateSlider(SkillsTime_Menu, "Melee Skill Delay (ms)", "MeleeDelay", 0, 5, 0, { global = true, save = true, step = 0.1 })
	Funcs:CreateSlider(SkillsTime_Menu, "Sword Skill Delay (ms)", "SwordDelay", 0, 5, 0, { global = true, save = true, step = 0.1 })
	Funcs:CreateSlider(SkillsTime_Menu, "Gun Skill Delay (ms)", "GunDelay", 0, 5, 0, { global = true, save = true, step = 0.1 })
end

function UITabs.BuildSub(Tab, ctx)
	local Funcs = ctx.Funcs

	local Sub_Left = Tab.Sub:addSection()
	local WorldFarm_Menu = Sub_Left:addMenu("World Farm")
	Funcs:CreateToggle(WorldFarm_Menu, "Auto Second Sea Quest", "AutoSecondSea", false, { global = true, stop = true })
	Funcs:CreateToggle(WorldFarm_Menu, "Auto Third Sea Quest", "AutoThirdSea", false, { global = true, stop = true })

	local QuestFarm_Menu = Sub_Left:addMenu("Quest Farm")
	Funcs:CreateToggle(QuestFarm_Menu, "Complete Saber Quest", "AutoUnlockSaber", false, { global = true, stop = true })
	Funcs:CreateToggle(QuestFarm_Menu, "Complete Bartilo Quest", "AutoBartiloQuest", false, { global = true, stop = true })
	Funcs:CreateToggle(QuestFarm_Menu, "Complete Citizen Quest", "CompleteCitizenQuest", false, { global = true, stop = true })
	Funcs:CreateToggle(QuestFarm_Menu, "Complete Rainbow Haki Quest", "GetRainbowHaki", false, { global = true, stop = true })

	local SubItem_Menu = Sub_Left:addMenu("Items Farm")
	Funcs:CreateToggle(SubItem_Menu, "Auto Get Yama (Fully)", "AutoYama", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(SubItem_Menu, "Auto Get Tushita (Fully)", "AutoTushita", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(SubItem_Menu, "Auto Get CDK (Fully)", "AutoCDKQuest", false, { global = true, locked = true, stop = true, save = true, description = "don't turn on remove fog while using this function" })
	Funcs:CreateToggle(SubItem_Menu, "Auto Get Rengoku (Fully)", "AutoRengoku", false, { global = true, stop = true })
	Funcs:CreateToggle(SubItem_Menu, "Auto Get TTK (Fully)", "AutoTTK", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(SubItem_Menu, "Auto Evolve DarkBlade (V2)", "AutoGetDBV2", false, { locked = true, global = true, stop = true })
	Funcs:CreateToggle(SubItem_Menu, "Auto Shark Anchor (Fully)", "AutoSharkAnchor", false, { locked = true, global = true, stop = true })
	Funcs:CreateToggle(SubItem_Menu, "Auto Get Skull Guitar (Fully)", "AutoGetSkullGuitar", false, { global = true, locked = true, save = true, stop = true })
	Funcs:CreateToggle(SubItem_Menu, "Ignore Material Farm for Skull Guitar", "IgnoreMaterialFarmGuitar", false, { global = true, locked = true, stop = true })

	local SwordMastery_Menu = Sub_Left:addMenu("Sword Mastery")
	Funcs:CreateSlider(SwordMastery_Menu, "Select Sword Mastery", "SelectSwordMastery", 100, 600, 600, { locked = true, global = true })
	Funcs:CreateToggle(SwordMastery_Menu, "Auto Mastery Swords (Fully)", "AutoMasterySwords", false, { global = true, save = true })

	local FightStyle_Menu = Sub_Left:addMenu("Fight Style Obtainment")
	Funcs:CreateToggle(FightStyle_Menu, "Auto Death Step", "AutoDeathStep", false, { global = true, stop = true })
	Funcs:CreateToggle(FightStyle_Menu, "Auto Sharkman Karate", "AutoSharkmanKarate", false, { global = true, stop = true })
	Funcs:CreateToggle(FightStyle_Menu, "Auto Electric Claw", "AutoElectricClaw", false, { global = true, stop = true })
	Funcs:CreateToggle(FightStyle_Menu, "Auto Dragon Talon", "AutoDragonTalon", false, { global = true, stop = true })

	local Sub_Right = Tab.Sub:addSection()
	local RaidFarm_Menu = Sub_Right:addMenu("Timely Farm")
	Funcs:CreateToggle(RaidFarm_Menu, "Auto Elite Hunter", "AutoTaskEliteHunter", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(RaidFarm_Menu, "Auto Factory Raid", "AutoFactoryRaid", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(RaidFarm_Menu, "Auto Pirate Raid", "AutoFarmPirateRaid", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(RaidFarm_Menu, "Auto Soul Reaper", "AutoSoulReaper", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(RaidFarm_Menu, "Auto Darkbeard", "AutoDarkbeard", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(RaidFarm_Menu, "Auto Greybeard", "AutoGreybeard", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(RaidFarm_Menu, "Auto Cursed Captain", "AutoCursedCaptain", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(RaidFarm_Menu, "Auto Open Colors Plate", "AutoOpenColorsTask", false, { global = true, save = false, stop = true })
	Funcs:CreateToggle(RaidFarm_Menu, "Auto True Form Rip Indra", "AutoRipIndra", false, { global = true, save = true, stop = true })

	local TasksFarm_Menu = Sub_Right:addMenu("Other Farm")
	Funcs:CreateToggle(TasksFarm_Menu, "Start Farm Observation", "AutoFarmObservation", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(TasksFarm_Menu, "Auto Get Observation V2", "AutoKenV2", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(TasksFarm_Menu, "Farm Observation Hopping", "StartObsHop", false, { global = true, save = true })
	Funcs:CreateToggle(TasksFarm_Menu, "Auto Dummy Training", "DummyTraining", false, { global = true, save = true, stop = true })
end

function UITabs.BuildSeaEvents(Tab, ctx)
	local Funcs = ctx.Funcs
	local Module = ctx.Module
	local Data = ctx.Data or {}
	local Actions = ctx.Actions or {}

	local SEvent_Left = Tab.Sevent:addSection()
	local Mirage_Menu = SEvent_Left:addMenu("Mirage Event")
	Funcs:CreateToggle(Mirage_Menu, "Auto Find Mirage Island", "AutoFindMirageIsland", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(Mirage_Menu, "Teleport to Mirage", "AutoTeleportMirage", false, { global = true, save = true, stop = true })

	local Kitsune_Menu = SEvent_Left:addMenu("Kitsune Event")
	Funcs:CreateToggle(Kitsune_Menu, "Auto Find Kitsune Island", "AutoFindKitsuneIsland", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(Kitsune_Menu, "Teleport to Shrine", "AutoTeleportKitsune", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(Kitsune_Menu, "Auto Collect Azure Embers", "CollectAzure", false, { global = true, save = true, stop = true })
	Module._BlueMoonState = "FIND_ISLAND"
	Funcs:CreateToggle(Kitsune_Menu, "Auto Kitsune Farm", "AutoBlueMoonFarm", false, { global = true, lock = true, save = true, stop = true })
	Funcs:CreateSlider(Kitsune_Menu, "Set Azure Ember", "SetAzureEmber", 1, 25, 1, { global = true })
	Funcs:CreateToggle(Kitsune_Menu, "Auto Trade Azure Ember", "TradeAzureEmber", false, { global = true, save = true })

	local Leviatan_Menu = SEvent_Left:addMenu("Leviathan Hunt")
	Leviatan_Menu:addButton("Bribe", Actions.BribeLeviathan or function() end)
	local FindLeviathan = Funcs:CreateToggle(Leviatan_Menu, "Auto Find Leviathan", "AutoFindLeviatan", false, { locked = true, global = true, stop = true })
	Module._FindLeviathan = FindLeviathan
	Funcs:CreateToggle(Leviatan_Menu, "Ignore Sea Events While Finding", "AutoIgnoreSeaEventsLeviathan", false, { global = true, save = true, description = "Ignores sea beasts, sharks, and ships so boat sails uninterrupted to Leviathan" })
	Funcs:CreateToggle(Leviatan_Menu, "Auto Kill Leviathan", "AutoKillLeviathan", false, { locked = true, global = true, stop = true })
	Funcs:CreateToggle(Leviatan_Menu, "Auto Sail back to Tiki", "AutoSailbacktoTiki", false, { locked = true, global = true, stop = true })

	local SEvent_Right = Tab.Sevent:addSection()
	local SeaFarm_Menu = SEvent_Right:addMenu("Sea Farm")
	Funcs:CreateDropdown(SeaFarm_Menu, "Select Boat", "BoatSelected", "PirateBrigade", Data.BoatsList or {}, { global = true, save = true })
	Funcs:CreateDropdown(SeaFarm_Menu, "Select Zone", "SeaLevelSelected", 6, Data.ZoneList or {}, { global = true })
	Funcs:CreateSlider(SeaFarm_Menu, "Boat Height", "BoatPosY", 0, 150, 31, { locked = true, global = true })
	Funcs:CreateSlider(SeaFarm_Menu, "Boat Speed", "SpeedBoat", 10, 250, 230, { global = true })
	Funcs:CreateDropdown(SeaFarm_Menu, "Sea Event Targets", "SeaEventTargets", 1, Data.SeaEventTargets or {}, { global = true }, true)

	local BoatTargetList = Actions.GetAllBoats and Actions.GetAllBoats() or { "My Boat" }
	local BoatTargetDropdown = Funcs:CreateDropdown(SeaFarm_Menu, "Select Owned Boat", "SailTargetBoat", "My Boat", BoatTargetList, { global = true })
	SeaFarm_Menu:addButton("Refresh Boats", function()
		if Actions.GetAllBoats then
			BoatTargetList = Actions.GetAllBoats()
			BoatTargetDropdown:Refresh(BoatTargetList)
		end
	end)
	Funcs:CreateToggle(SeaFarm_Menu, "Auto Drive", "AutoSail", false, { global = true, stop = true })
	SeaFarm_Menu:addButton("Buy New Boat", Actions.BuyNewBoat or function() end)
	Funcs:CreateToggle(SeaFarm_Menu, "Auto Farm Sea Events", "AutoFarmSeaEvents", false, { global = true, description = "don't turn off Auto Drive when farming sea events, it's connected" })
	Funcs:CreateToggle(SeaFarm_Menu, "Protect Boat (Float in Combat)", "ProtectBoat", true, { global = true, save = true, description = "Floats your boat high in the air when fighting sea events to prevent damage" })
	Funcs:CreateToggle(SeaFarm_Menu, "Auto Buy New Boat When dies", "AutoBuyNewBoatWhendies", false, { global = true })
	Funcs:CreateToggle(SeaFarm_Menu, "Auto Reset Charater if boat destroyed", "ResetPlayerdestroyboat", false, { global = true })
	Funcs:CreateToggle(SeaFarm_Menu, "Auto Dodge Terror Shark", "DodgeTerror", true, { global = true, save = true })
	Funcs:CreateToggle(SeaFarm_Menu, "Auto Dodge Seabeast", "DodgefSeabeast", true, { global = true, save = true })
	Funcs:CreateToggle(SeaFarm_Menu, "Use M1 DragonStorm for Seabeast/ships", "UseDragonSforSeabeasts", false, { global = true })
	Funcs:CreateSlider(SeaFarm_Menu, "Manual Speed", "ManualBoatSpeed", 20, 250, 150, { global = true, save = true })
	Funcs:CreateToggle(SeaFarm_Menu, "Manual Increase Boat Speed", "ManualIncreaseBoatSpeed", false, { global = true, save = true })

	local Fishing_Menu = SEvent_Right:addMenu("Fishing")
	Funcs:CreateDropdown(Fishing_Menu, "Fishing Rods", "SelectedRod", 1, Data.RodsList or {}, { global = true })
	Funcs:CreateDropdown(Fishing_Menu, "Baits", "SelectedBait", 1, Data.BaitsList or {}, { global = true })
	Fishing_Menu:addButton("Open Fish Index", Actions.OpenFishIndex or function() end)
	Funcs:CreateToggle(Fishing_Menu, "Auto Fishing", "Auto_Fishing", false, { global = true })
	Funcs:CreateToggle(Fishing_Menu, "Auto Catch Chest", "AutoGetChest", false, { global = true })
	Funcs:CreateToggle(Fishing_Menu, "Auto Craft Bait", "AutoCraftBait", false, { global = true })
	Funcs:CreateToggle(Fishing_Menu, "Auto Get / Complete Angler Quest", "AutoGetAnglerQuest", false, { global = true, save = true })
	Funcs:CreateToggle(Fishing_Menu, "Auto Sell Fish", "AutoSellFish", false, { global = true })
	Funcs:CreateToggle(Fishing_Menu, "Auto Use Rod Skill", "AutoUseRodSkill", false, { global = true })

	local Slap_Menu = SEvent_Right:addMenu("FishSlap Minigame")
	Funcs:CreateToggle(Slap_Menu, "Auto Fish Slap", "AutoSlap", false, { global = true })
end

function UITabs.BuildPlayer(Tab, ctx)
	local Funcs = ctx.Funcs
	local Settings = ctx.Settings
	local Module = ctx.Module
	local Actions = ctx.Actions or {}

	local Player_Left = Tab.Player:addSection()
	local PlayerStats_Menu = Player_Left:addMenu("Player Stats")
	local PlayerStat = PlayerStats_Menu:addLabel("Player Status", "Scanning for Information...")
	task.spawn(function()
		while task.wait(0.5) do
			if Actions.GetStatsInfo then
				PlayerStat:RefreshDesc(Actions.GetStatsInfo())
			end
		end
	end)

	Funcs:CreateSlider(PlayerStats_Menu, "Select Points", "PointsSlider", 0, 1000, 10, { global = true })
	Funcs:CreateToggle(PlayerStats_Menu, "Melee", "Melee", false, { global = true })
	Funcs:CreateToggle(PlayerStats_Menu, "Defense", "Defense", false, { global = true })
	Funcs:CreateToggle(PlayerStats_Menu, "Sword", "Sword", false, { global = true })
	Funcs:CreateToggle(PlayerStats_Menu, "Gun", "Gun", false, { global = true })
	Funcs:CreateToggle(PlayerStats_Menu, "Devil Fruit", "DemonFruit", false, { global = true })
	Funcs:CreateToggle(PlayerStats_Menu, "Start Adding Stats", "AutoStats", false, { global = true, callback = function(Value)
		if Value and Actions.AutoStats then Actions.AutoStats() end
	end })

	local Player_Right = Tab.Player:addSection()
	local ESP_Menu = Player_Right:addMenu("ESP Menu")
	for _, esp in next, {
		{ "Players ESP", "ESPPlayer", "Player", ctx.PlayerESP },
		{ "Islands ESP", "ESPIsland", "Island", ctx.IslandESP },
		{ "Fruits ESP", "DevilFruitESP", "Fruit", ctx.FruitESP },
		{ "Chests ESP", "ESPChest", "Chest", ctx.ChestESP },
		{ "Berries ESP", "ESP_Berries", "Berry", ctx.BerryESP },
		{ "Natural Fruits ESP (Pineapple, etc.)", "ESP_RealFruits", "RealFruit", ctx.RealFruitESP }
	} do
		Funcs:CreateToggle(ESP_Menu, esp[1], esp[2], false, { callback = function(Value)
			Settings[esp[2]] = Value
			if not Value then
				if ctx.ClearESP then ctx.ClearESP(esp[3]) end
			else
				if esp[4] then esp[4]() end
			end
		end })
	end

	local PVP_Menu = Player_Right:addMenu("PVP Menu")
	local PlayerDropdown
	local function GetPList() return Actions.GetPlayerList and Actions.GetPlayerList() or { "Nearest" } end
	PlayerDropdown = Funcs:CreateDropdown(PVP_Menu, "Select Player", "SelectPlayer", 1, GetPList(), { global = true })
	PVP_Menu:addButton("Refresh Player List", function()
		if PlayerDropdown and PlayerDropdown.Refresh then
			PlayerDropdown:Refresh(GetPList())
		end
	end)

	Funcs:CreateToggle(PVP_Menu, "Cam Lock", "CamLock", false, { global = true, callback = Actions.OnCamLockToggle })
	Funcs:CreateToggle(PVP_Menu, "Spectate Player", "SpectatePlayer", false, { global = true, callback = Actions.OnSpectateToggle })
	Funcs:CreateToggle(PVP_Menu, "Teleport to Player", "TeleporttoPlayer", false, { global = true, stop = true, callback = Actions.OnTPPlayerToggle })
	Funcs:CreateToggle(PVP_Menu, "Enable Aimbot ", "EnableAimbot", false, { global = true })
	PVP_Menu:addButton("Get Player Quest", Actions.GetPlayerHunterQuest or function() end)

	local Server_Menu = Player_Right:addMenu("Server Menu")
	local ServerInfo = Server_Menu:addLabel("Server Status", "Loading..."); Module._ServerInfo = ServerInfo
	Server_Menu:addButton("Refresh Server Info", function()
		pcall(function()
			if Actions.StatusServer then ServerInfo:RefreshDesc(Actions.StatusServer()) end
		end)
	end)
	local PlayerInfo = Server_Menu:addLabel("Player Status", "Loading...")
	Server_Menu:addButton("Refresh Player Info", function()
		if Actions.PlayerStatus then PlayerInfo:RefreshDesc(Actions.PlayerStatus()) end
	end)
	local FruitStock = Server_Menu:addLabel("Fruit Stock", "Loading fruit stock...")
	Server_Menu:addButton("Refresh Fruit Stock", function()
		if Actions.GetFruitStock then FruitStock:RefreshDesc(Actions.GetFruitStock()) end
	end)
	task.spawn(function()
		task.wait(0.5)
		pcall(function()
			if Actions.StatusServer and ServerInfo then
				ServerInfo:RefreshDesc(Actions.StatusServer())
			end
		end)
	end)
end

function UITabs.BuildDragon(Tab, ctx)
	local Funcs = ctx.Funcs
	local Settings = ctx.Settings
	local Module = ctx.Module
	local Actions = ctx.Actions or {}

	local Dragon_Left = Tab.Dragon:addSection()
	local Berry_Menu = Dragon_Left:addMenu("Berry Farm")
	Funcs:CreateToggle(Berry_Menu, "Auto Collect Berries", "AutoBerrySafe", false, { global = true, stop = true })
	Funcs:CreateToggle(Berry_Menu, "Hop If No Berries", "HopIfNoBerries", false, { global = true, save = true })

	local Belt_Menu = Dragon_Left:addMenu("Belt Obtainment")
	Belt_Menu:addButton("Teleport to Dojo Trainer", Actions.TPDojoTrainer or function() end)
	Funcs:CreateToggle(Belt_Menu, "Auto White Belt", "AutoWhiteBelt", false, { global = true, stop = true })
	Funcs:CreateToggle(Belt_Menu, "Auto Purple Belt", "AutoPurpleBelt", false, { global = true, stop = true })

	local Dragon_Right = Tab.Dragon:addSection()
	local Prehistoric_Menu = Dragon_Right:addMenu("Prehistoric Event")
	local FindPrehistoricIsland = Funcs:CreateToggle(Prehistoric_Menu, "Auto Find Prehistoric Island", "AutoFindPrehistoricIsland", false, { global = true, save = true, stop = true })
	Module._FindPrehistoricIsland = FindPrehistoricIsland
	Funcs:CreateToggle(Prehistoric_Menu, "Teleport to Prehistoric Island", "AutoTeleportPrehistoric", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(Prehistoric_Menu, "Auto Complete Volcanic Event", "AutoVolcanicEvent", false, { global = true, stop = true })
	Funcs:CreateToggle(Prehistoric_Menu, "Use Skull Guitar for Volcano", "ShootGunVolcano", true, { global = true, save = true, description = "Uses Skull Guitar custom shoot to patch the volcano" })
	Funcs:CreateToggle(Prehistoric_Menu, "Auto Collect Bones", "AutoCollectBones", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(Prehistoric_Menu, "Auto Collect Dragon Eggs", "AutoCollectEgg", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(Prehistoric_Menu, "Auto Farm Blaze Ember", "AutoQuestBlaze", false, { global = true, save = true, stop = true })
	Funcs:CreateDropdown(Prehistoric_Menu, "Select Gun", "SelectGunBlaze", 1, { "Skull Guitar", "Bazooka" }, { global = true })
	Funcs:CreateToggle(Prehistoric_Menu, "Use Shoot Gun for tree quest", "ShootGunBlaze", false, { global = true, save = true })
	Prehistoric_Menu:addButton("Teleport to Dragon Hunter", Actions.TPDragonHunter or function() end)
	Prehistoric_Menu:addButton("Teleport to Dragon Wizard", Actions.TPDragonWizard or function() end)
	Funcs:CreateToggle(Prehistoric_Menu, "Auto Upgrade Dragon Talon", "AutoUpgradeDragonTalon", false, { callback = Actions.ToggleUpgradeDragonTalon })
	Prehistoric_Menu:addButton("Craft Volcanic Magnet", function() Actions.CraftPrehistoricItem("Volcanic Magnet") end)
	Prehistoric_Menu:addButton("Craft Dragonheart", function() Actions.CraftPrehistoricItem("Dragonheart") end)
	Prehistoric_Menu:addButton("Craft Dragonstorm", function() Actions.CraftPrehistoricItem("Dragonstorm") end)
	Prehistoric_Menu:addButton("Craft Dino Hood", function() Actions.CraftPrehistoricItem("DinoHood") end)
	Prehistoric_Menu:addButton("Craft T-Rex Skull", function() Actions.CraftPrehistoricItem("TRexSkull") end)

	local Draco_Menu = Dragon_Right:addMenu("Draco Race")
	local AutoTrialDracoToggle = Funcs:CreateToggle(Draco_Menu, "Teleport to Draco Trial", "AutoTrialDracoTP", false, { global = true, stop = true })
	Module._AutoTrialDracoToggle = AutoTrialDracoToggle
	Draco_Menu:addButton("Change to Draco Race", Actions.ChangeDracoRace or function() end)
	Funcs:CreateToggle(Draco_Menu, "Auto Draco Race V2 ", "AutoCollectFireFlowers", false, { global = true, stop = true })
	Funcs:CreateToggle(Draco_Menu, "Auto Complete Draco Trial", "AutoCompleteDracoTrial", false, { locked = true, global = true, stop = true })
end

function UITabs.BuildRaid(Tab, ctx)
	local Funcs = ctx.Funcs
	local Settings = ctx.Settings
	local Module = ctx.Module
	local Data = ctx.Data or {}
	local Actions = ctx.Actions or {}

	local Raid_Left = Tab.Raid:addSection()
	local Raid_Menu = Raid_Left:addMenu("Raid Menu")
	Funcs:CreateDropdown(Raid_Menu, "Raid Chip", "SelectRaid", 1, Data.Raids_Chip or {}, { global = true })
	Funcs:CreateToggle(Raid_Menu, "Auto Buy Chip", "AutoBuyChip", false, { global = true, save = true })
	local AutoRaidToggle = Funcs:CreateToggle(Raid_Menu, "Auto Complete Raid", "AutoRaidFull", false, { global = true, stop = true })
	Module._AutoRaidToggle = AutoRaidToggle
	Funcs:CreateToggle(Raid_Menu, "Instant Kill Islands 4-5 ", "InstantKillLateIslands", false, { locked = true, global = true })
	Funcs:CreateToggle(Raid_Menu, "Auto Unstore Below 1m Fruit", "AutoUnstoreBelowFruit", false, { global = true, save = true, description = "this will ignore fruit skins" })
	Funcs:CreateToggle(Raid_Menu, "Auto Awaken", "AutoAwaken", false, { global = true, save = true })
	Funcs:CreateSlider(Raid_Menu, "Frags Cap", "FragsCap", 1000, 1000000, 1000, { global = true })
	Funcs:CreateToggle(Raid_Menu, "Auto stop raid when fragments reach cap", "Autostopraid", false, { global = true, save = true })

	local Dungeon_Menu = Raid_Left:addMenu("Dungeon Menu")
	Funcs:CreateToggle(Dungeon_Menu, "Auto Unlock Difficulties", "AutoUnlockDifficulties", false, { global = true, save = true, description = "Automatically unlocks Hard and Challenge difficulties using Simulation Data" })
	Funcs:CreateToggle(Dungeon_Menu, "Auto Complete Dungeon", "AutoDungeonFull", false, { global = true, stop = true })
	Funcs:CreateToggle(Dungeon_Menu, "Auto Destroy Shrines and Vents", "AutoDungeonShrine", false, { global = true, stop = true })
	Funcs:CreateDropdown(Dungeon_Menu, "Select Cards", "CardsSelection", 1, Data.DungeonCards or {}, { global = true }, true)
	Funcs:CreateToggle(Dungeon_Menu, "Auto Select Cards", "AutoCardsDungeon", false, { global = true })
	Dungeon_Menu:addButton("Unlock Next Difficulty", Actions.UnlockDungeonDifficulty or function() end)
	Dungeon_Menu:addButton("Teleport to Dungeon Map", Actions.TPDungeonHub or function() end)
	Dungeon_Menu:addButton("Return to Previous Sea", Actions.TPDungeonBack or function() end)

	local Law_Menu = Raid_Left:addMenu("Law Menu")
	Funcs:CreateToggle(Law_Menu, "Start Law Raid Farm", "AutoLawRaid", false, { global = true, stop = true, save = true })

	local Raid_Right = Tab.Raid:addSection()
	local Fruit_Menu = Raid_Right:addMenu("Fruit Menu")
	Fruit_Menu:addButton("Open Normal Shop", Actions.OpenNormalFruitShop or function() end)
	Fruit_Menu:addButton("Open Advanced Shop", Actions.OpenAdvFruitShop or function() end)
	Funcs:CreateToggle(Fruit_Menu, "Auto Roll Fruit", "Random_Auto", false, { global = true, save = true })
	Funcs:CreateToggle(Fruit_Menu, "Auto Store Fruit", "AutoStoreFruit", false, { global = true, save = true })
	local FruitInfo = Fruit_Menu:addLabel("Fruit Spawn Status", "Scanning for fruit...")
	task.spawn(function()
		while task.wait(1.5) do
			if Actions.GetFruitSpawnStatus then
				FruitInfo:RefreshDesc(Actions.GetFruitSpawnStatus())
			end
		end
	end)
	Funcs:CreateToggle(Fruit_Menu, "Teleport to Fruit", "Tweenfruit", false, { global = true, save = true, stop = true })
	Funcs:CreateToggle(Fruit_Menu, "Hop If No Fruit In Server", "HopIfNoFruit", false, { global = true, save = true })
	Funcs:CreateSlider(Fruit_Menu, "Server Hop Delay (Fruit)", "HopDelay", 1, 60, 10, { global = true, save = true, description = "Delay in seconds before hopping when no fruit is found" })
	Funcs:CreateToggle(Fruit_Menu, "Fruit Notification", "FruitCheck", false, { global = true, save = true })
	Fruit_Menu:addButton("Teleport To Advanced Fruit Dealer", Actions.TPAdvFruitDealer or function() end)

	local Trinket_Menu = Raid_Right:addMenu("Trinkets & Refiner")
	Trinket_Menu:addButton("Buy Trinket", Actions.BuyTrinket or function() end)
	Funcs:CreateToggle(Trinket_Menu, "Auto Buy Trinkets", "AutoBuyTrinkets", false, { global = true, save = true, description = "Automatically buys trinkets when fragments/currency available" })
	Trinket_Menu:addButton("Fuse / Merge 3 Trinkets", Actions.FuseTrinkets or function() end)
	Funcs:CreateToggle(Trinket_Menu, "Auto Fuse / Merge Trinkets", "AutoFuseTrinkets", false, { global = true, save = true, description = "Automatically merges 3 matching trinkets to upgrade grade" })
	Trinket_Menu:addButton("Reforge / Refine Trinket", Actions.RefineTrinket or function() end)
	Funcs:CreateToggle(Trinket_Menu, "Auto Refine Trinket", "AutoRefineTrinkets", false, { global = true, save = true, description = "Automatically rerolls/refines trinket stats" })
	Trinket_Menu:addButton("Open Trinket Merge GUI", Actions.OpenTrinketMergeGUI or function() end)
	Trinket_Menu:addButton("Open Trinket Refiner GUI", Actions.OpenTrinketRefineGUI or function() end)
	Trinket_Menu:addButton("Open Trinket Scrap / Trash GUI", Actions.OpenTrinketScrapGUI or function() end)
	Funcs:CreateToggle(Trinket_Menu, "Auto Scrap Junk Trinkets", "AutoScrapTrinkets", false, { global = true, save = true, description = "Automatically scraps surplus trinkets for simulation data" })
end

function UITabs.BuildTrial(Tab, ctx)
	local Funcs = ctx.Funcs
	local Data = ctx.Data or {}
	local Actions = ctx.Actions or {}

	local Trial_Left = Tab.Trial:addSection()
	local Trial = Trial_Left:addMenu("Trials")
	if Actions.InitTempleOfTime then Actions.InitTempleOfTime() end
	Trial:addButton("Go to Race Door", Actions.TPRaceDoor or function() end)
	Funcs:CreateToggle(Trial, "Auto (Activate) Race", "AutoActiveRacenear", false, { global = true, description = "instantly activates the race the moment 2+ accounts are ready there" })
	Funcs:CreateToggle(Trial, "Auto Complete Trials", "AutoFinishTrial", false, { global = true, stop = true })
	Funcs:CreateToggle(Trial, "Kill Players after Trial", "AutoKillPlayerinTrial", false, { global = true, stop = true })
	Trial:addButton("Reset Character", Actions.ResetCharHead or function() end)
	Funcs:CreateToggle(Trial, "Auto Choose Gear", "AutoChooseGear", false, { global = true, stop = true, description = "Automatically selects and places your gear in the Ancient Clock upon winning the trial" })
	Funcs:CreateDropdown(Trial, "Train Method", "TrainMethod", "Bones", Data.TrainMethods or { "Bones", "Cakes" }, { global = true })
	Funcs:CreateToggle(Trial, "Start Auto Train", "AutoTrainGear", false, { global = true, stop = true })
	Funcs:CreateToggle(Trial, "Auto Pull Lever (Fully)", "AutoFullyPullLever", false, { locked = true, global = true, save = true, stop = true })
	Funcs:CreateToggle(Trial, "Teleport To Blue Gear", "TweenMGear", false, { global = true })

	local Tp = Trial_Left:addMenu("Area")
	Tp:addButton("Teleport to Top of Great Tree", function() Actions.TPTrialArea("GreatTree") end)
	Tp:addButton("Teleport to Temple of Time", function() Actions.TPTrialArea("TempleOfTime") end)
	Tp:addButton("Teleport to Ancient One", function() Actions.TPTrialArea("AncientOne") end)
	Tp:addButton("Teleport to Lever Pull", function() Actions.TPTrialArea("LeverPull") end)
	Tp:addButton("Teleport to Safe Zone", function() Actions.TPTrialArea("SafeZone") end)
	Tp:addButton("Teleport back to Pvp Zone", function() Actions.TPTrialArea("PvpZone") end)
	Tp:addButton("Teleport to Clock", function() Actions.TPTrialArea("Clock") end)

	local Trial_Right = Tab.Trial:addSection()
	local MTrial = Trial_Right:addMenu("Misc Trial")
	Funcs:CreateToggle(MTrial, "Auto Upgrade Gear", "BuyGear", false, { global = true })
	Funcs:CreateToggle(MTrial, "Auto Activate V3", "AutoAgility", false, { global = true, save = true })
	Funcs:CreateToggle(MTrial, "Auto Activate V4", "AutoActiveRaceV4", false, { global = true, save = true })
	Funcs:CreateToggle(MTrial, "Auto Look Moon", "AutoLookMoon", false, { global = true })

	local Upgrades = Trial_Right:addMenu("Upgrades")
	Funcs:CreateToggle(Upgrades, "Auto Race Evolve V2", "AutoStartRaceV2", false, { global = true, stop = true })
	Funcs:CreateToggle(Upgrades, "Auto Race Evolve V3", "AutoStartRaceV3", false, { global = true, stop = true })

	local raceobt = Trial_Right:addMenu("Race Obtainment")
	Funcs:CreateToggle(raceobt, "Auto Get Ghoul Race [Fully]", "AutoGetGhoulRace", false, { global = true, stop = true })
	Funcs:CreateToggle(raceobt, "Auto Get Cyborg Race [Fully]", "AutoGetCyborgRace", false, { global = true, stop = true })
end

function UITabs.BuildTravel(Tab, ctx)
	local Funcs = ctx.Funcs
	local Settings = ctx.Settings
	local Module = ctx.Module
	local Data = ctx.Data or {}
	local Actions = ctx.Actions or {}

	local Travel_Left = Tab.Travel:addSection()
	local World = Travel_Left:addMenu("World Travel")
	World:addButton("Teleport to World 1", function() Module:FireInvoke("TravelMain") end)
	World:addButton("Teleport to World 2", function() Module:FireInvoke("TravelDressrosa") end)
	World:addButton("Teleport to World 3", function() Module:FireInvoke("TravelZou") end)

	local Island = Travel_Left:addMenu("Island Travel")
	Module._ActiveIslands = Data.ActiveIslands or {}
	Funcs:CreateDropdown(Island, "Select Island", "TeleportIslandSelect", "walang kayo sorry", Data.IslandsList or {}, { global = true })
	local TravelToggle = Funcs:CreateToggle(Island, "Start Traveling", "TeleportToIsland", false, { global = true, stop = true })
	Module._TravelToggle = TravelToggle

	local NPCT = Travel_Left:addMenu("NPC Travel")
	Funcs:CreateDropdown(NPCT, "Select Npc", "NpcTween", 1, Data.NPCList or {}, { global = true })
	Funcs:CreateToggle(NPCT, "Start Traveling", "TPtoNPC", false, { global = true, stop = true })

	local Travel_Right = Tab.Travel:addSection()
	local Server = Travel_Right:addMenu("Server Travel")
	Funcs:CreateTextbox(Server, "JobID [" .. game.PlaceId .. "]", "JobID", { save = false, callback = Actions.TeleportJobID })
	Funcs:CreateTextbox(Server, "Quantum Premium [" .. game.PlaceId .. "]", "QuantumPremium", { save = false, callback = Actions.TeleportQuantumPremium })
	Server:addButton("Copy Current Job ID", function() setclipboard(tostring(game.JobId)) end)

	local MServer = Travel_Right:addMenu("Misc Travel")
	MServer:addButton("Rejoin Server", Actions.RejoinServer or function() end)
	MServer:addButton("Server Hop, Random Server", Actions.ServerHop or function() end)

	local QJoiner = Travel_Right:addMenu("Quantum Joiner")
	QJoiner:addButton("Join Full Moon Server", function() Actions.JoinAPI("FullMoon") end)
	QJoiner:addButton("Join Near Full Moon Server", function() Actions.JoinAPI("NearFullMoon") end)
	QJoiner:addButton("Join Mirage Island Server", function() Actions.JoinAPI("mirage") end)
	QJoiner:addButton("Join Elite Hunter Server", function() Actions.JoinAPI("elites") end)
	QJoiner:addButton("Join Kitsune Island Server", function() Actions.JoinAPI("kitsune") end)
	QJoiner:addButton("Join Prehistoric Island Server", function() Actions.JoinAPI("prehistoric") end)
	QJoiner:addButton("Join Factory Raid Server", function() Actions.JoinAPI("factory") end)
	QJoiner:addButton("Join 4 Hours Server", function() Actions.JoinAPI("fourhours") end)
	QJoiner:addButton("Join Castle Raid Server", function() Actions.JoinAPI("pirate") end)
	Funcs:CreateDropdown(QJoiner, "Select Legendary Sword", "SelectLegendarySword", 1, Data.LegendarySwordNames or { "Shizu", "Oroshi", "Saishi" }, { global = true })
	QJoiner:addButton("Join Legendary Sword Server", function() Actions.JoinAPI("legendarysword") end)
	QJoiner:addButton("Join Fruit Server", function() Actions.JoinAPI("fruit") end)
	Funcs:CreateDropdown(QJoiner, "Select Boss", "SelectBosstoHop", 1, Data.BossHopNames or {}, { global = true })
	QJoiner:addButton("Join Raid Boss Server", Actions.JoinRaidBossServer or function() end)

	local AFKQJoiner = Travel_Right:addMenu("AFK Quantum Joiner")
	Funcs:CreateToggle(AFKQJoiner, "Auto Afk Join Castle Raid", "AutoAfkJoinCastleRaid", false, { locked = true, save = true, global = true })
	Funcs:CreateToggle(AFKQJoiner, "Auto Afk Join Factory Raid", "AutoAfkJoinFactoryRaid", false, { locked = true, global = true, save = true })
	Funcs:CreateToggle(AFKQJoiner, "Auto Afk Join Boss Raid", "AutoAfkJoinBossRaid", false, { locked = true, global = true, save = true })
	Funcs:CreateToggle(AFKQJoiner, "Auto Afk Join Elite Hunter", "AutoAfkJoinEliteHunter", false, { locked = true, global = true, save = true })
	Funcs:CreateToggle(AFKQJoiner, "Stop Hop If Chalice / Fist", "StopHopEliteIfChalice", true, { global = true, save = true })
end

function UITabs.BuildShop(Tab, ctx)
	local Funcs = ctx.Funcs
	local Settings = ctx.Settings
	local Data = ctx.Data or {}
	local Actions = ctx.Actions or {}

	local Shop_Left = Tab.Shop:addSection()
	local Selection = Shop_Left:addMenu("Selection Shop")
	Funcs:CreateDropdown(Selection, "Select Melee", "SelectMelee", 1, Data.MeleeNames or {}, { global = true })
	Funcs:CreateToggle(Selection, "Auto Buy Melee", "AutoBuyMelee", false, { global = true, stop = true })
	Funcs:CreateDropdown(Selection, "Abilities", "BuyAbility", "Geppo", Data.AbilityNames or {}, { global = true })
	Selection:addButton("Buy Ability", function() if Settings.BuyAbility and Actions.BuyItem then Actions.BuyItem(Settings.BuyAbility, "Ability") end end)
	Funcs:CreateDropdown(Selection, "Gun list", "GunSelect", "Slingshot", Data.GunNames or {}, { global = true })
	Selection:addButton("Buy Gun", function() if Settings.GunSelect and Actions.BuyItem then Actions.BuyItem(Settings.GunSelect, "Gun") end end)
	Funcs:CreateDropdown(Selection, "Accessories", "BuyAccessories", 1, Data.AccessoryNames or {}, { global = true })
	Selection:addButton("Buy Accessory", function() if Settings.BuyAccessories and Actions.BuyItem then Actions.BuyItem(Settings.BuyAccessories, "Accessory") end end)

	local ItemShop = Shop_Left:addMenu("Item Shop")
	Funcs:CreateToggle(ItemShop, "Buy Haki Color", "AutoBuyEnchancementColor", false, { global = true, save = true })
	Funcs:CreateToggle(ItemShop, "Buy Legendary Sword", "BuyLegendSword", false, { global = true, save = true })
	Funcs:CreateToggle(ItemShop, "Buy True Triple Katana", "BuyTTK", false, { global = true, save = true })

	local Shop_Right = Tab.Shop:addSection()
	local FruitDealerShop = Shop_Right:addMenu("Normal Fruit Dealer")
	Funcs:CreateDropdown(FruitDealerShop, "Select Fruit to Buy", "SelectFruitDealerFruit", "Buddha-Buddha", Data.DealerFruitList or {}, { global = true, save = true })
	Funcs:CreateToggle(FruitDealerShop, "Auto Buy Fruit (Normal Dealer)", "AutoBuyFruitDealer", false, { global = true, save = true })
	FruitDealerShop:addButton("Buy Selected Fruit", Actions.BuySelectedFruit or function() end)

	local RaceShop = Shop_Right:addMenu("Race Shop")
	RaceShop:addButton("Cyborg Race", Actions.BuyCyborgRace or function() end)
	RaceShop:addButton("Ghoul Race", Actions.BuyGhoulRace or function() end)

	local FragShop = Shop_Right:addMenu("Fragment Shop")
	FragShop:addButton("Reroll Race", function() if Actions.BuyItem then Actions.BuyItem("Race Rerol", "Frags") end end)
	FragShop:addButton("Reset Player Stats", function() if Actions.BuyItem then Actions.BuyItem("Reset Stats", "Frags") end end)

	local ScrollShop = Shop_Right:addMenu("Scroll Crafting & Trade")
	Funcs:CreateDropdown(ScrollShop, "Select Scroll", "SelectScrollType", "Common Scroll", { "Common Scroll", "Rare Scroll", "Legendary Scroll", "Mythical Scroll" }, { global = true, save = true })
	Funcs:CreateSlider(ScrollShop, "Craft Amount", "ScrollCraftAmount", 1, 10, 1, { global = true })
	ScrollShop:addButton("Craft Selected Scroll", Actions.CraftScroll or function() end)
	Funcs:CreateToggle(ScrollShop, "Auto Craft Selected Scroll", "AutoCraftScrolls", false, { global = true, save = true, description = "Automatically crafts scrolls when you have sufficient materials" })
end

function UITabs.BuildMisc(Tab, ctx)
	local Funcs = ctx.Funcs
	local Settings = ctx.Settings
	local Module = ctx.Module
	local Data = ctx.Data or {}
	local Actions = ctx.Actions or {}

	local Misc_Left = Tab.Misc:addSection()
	local TeamSelection = Misc_Left:addMenu("Team Selection")
	TeamSelection:addButton("Join Marines Team", function() Module:FireInvoke("SetTeam", "Marines") end)
	TeamSelection:addButton("Join Pirates Team", function() Module:FireInvoke("SetTeam", "Pirates") end)

	local OpenGuis = Misc_Left:addMenu("Menu Openings")
	OpenGuis:addButton("Open Title Names", Actions.OpenTitleNames or function() end)
	OpenGuis:addButton("Open Awakenings", Actions.OpenAwakenings or function() end)
	OpenGuis:addButton("Open Haki Colors", Actions.OpenHakiColors or function() end)

	local FakeAdmin = Misc_Left:addMenu("Fake Admin")
	FakeAdmin:addButtonGrid("Admin Panel", Data.AdminPanelGrid or {})

	local Misc_Right = Tab.Misc:addSection()
	local Client_Menu = Misc_Right:addMenu("Players Clients")
	Funcs:CreateToggle(Client_Menu, "Remove Observation Effect", "RemoveObservationEffect", false, { global = true, save = true })
	Funcs:CreateSlider(Client_Menu, "Walk Speed", "WalkSpeed", 50, 500, 50, { callback = Actions.SetWalkSpeed })
	Funcs:CreateSlider(Client_Menu, "Jump Power", "JumpPower", 50, 500, 50, { callback = Actions.SetJumpPower })
	Funcs:CreateToggle(Client_Menu, "X-ray Vision", "XrayVision", false, { callback = Actions.ToggleXray })
	Funcs:CreateToggle(Client_Menu, "Infinite Zoom", "InfiniteZoom", false, { callback = Actions.ToggleInfiniteZoom })
	Funcs:CreateToggle(Client_Menu, "White Screen", "White_Screen", false, { callback = Actions.ToggleWhiteScreen })
	Funcs:CreateToggle(Client_Menu, "Black Screen", "BlackScreen", false, { callback = Actions.ToggleBlackScreen })
	Client_Menu:addButton("Redeem all Codes", Actions.RedeemAllCodes or function() end)
	Funcs:CreateToggle(Client_Menu, "Remove Fog", "NoFog", false, { global = true, save = true })
	Client_Menu:addButton("Force FPS BOOST", Actions.ForceFPSBoost or function() end)
	Client_Menu:addButton("Developer Console", Actions.OpenDevConsole or function() end)
	Client_Menu:addButton("Clean Memory / Free RAM (GC)", Actions.CleanMemory or function() end)
	Funcs:CreateToggle(Client_Menu, "Auto Memory Cleaner (60s)", "AutoCleanMemory", true, { global = true, save = true })
	Funcs:CreateToggle(Client_Menu, "Auto Turn On Fast Mode", "AutoFastMode", false, { global = true, save = true, description = "Automatically enables the game's built-in Fast Mode setting to maximize FPS", callback = Actions.OnFastModeToggle })
end

function UITabs.BuildWeb(Tab, ctx)
	local Funcs = ctx.Funcs
	local Actions = ctx.Actions or {}

	local Web_Left = Tab.Web:addSection()
	local Weboe = Web_Left:addMenu("General Webhook")
	Funcs:CreateTextbox(Weboe, "Main Webhook Url", "Webhook", { save = true, global = true })
	Funcs:CreateToggle(Weboe, "Enable Send Webhook", "AutoWebhook", false, { global = true, save = true })
	Weboe:addButton("Send Test Webhook", Actions.SendTestWebhook or function() end)

	local Web_Events = Web_Left:addMenu("World & Fruit Events")
	Funcs:CreateToggle(Web_Events, "Send Webhook Prehistoric", "SendWebhookPrehistoric", false, { global = true, save = true })
	Funcs:CreateToggle(Web_Events, "Send Webhook Kitsune", "SendWebhookKitsune", false, { global = true, save = true })
	Funcs:CreateToggle(Web_Events, "Send Webhook Mirage", "SendWebhookMirage", false, { global = true, save = true })
	Funcs:CreateToggle(Web_Events, "Send Webhook Rolled Fruit", "SendWebhookRolledFruit", false, { global = true, save = true })
	Funcs:CreateToggle(Web_Events, "Send Webhook Store Fruit", "SendWebhookStoreFruit", false, { global = true, save = true })

	local Web_Right = Tab.Web:addSection()
	local Web_DataLog = Web_Right:addMenu("Data Log & Farm Tracker")
	Funcs:CreateToggle(Web_DataLog, "Enable Data Log Webhook", "SendWebhookDataLog", false, { global = true, save = true })
	Funcs:CreateTextbox(Web_DataLog, "DataLog Webhook URL (Optional)", "DataLogWebhookUrl", { save = true, global = true })
	Funcs:CreateSlider(Web_DataLog, "Data Log Interval (Minutes)", "DataLogInterval", 1, 60, 5, { global = true, save = true })
	Funcs:CreateToggle(Web_DataLog, "Send on Level Up", "SendWebhookLevelUp", false, { global = true, save = true })
	Funcs:CreateToggle(Web_DataLog, "Include Inventory in Data Log", "SendWebhookInventory", true, { global = true, save = true })
	Funcs:CreateToggle(Web_DataLog, "Include Farms All Summary", "SendWebhookFarmsAll", true, { global = true, save = true })
	Web_DataLog:addButton("Send Data Log Now", Actions.SendDataLogNow or function() end)

	local Web_Settings = Web_Right:addMenu("Webhook Ping & Settings")
	Funcs:CreateTextbox(Web_Settings, "Discord User ID (For Ping)", "WebhookPingId", { save = true, global = true })
	Funcs:CreateToggle(Web_Settings, "Ping on Mirage / Kitsune", "WebhookPingOnEvents", false, { global = true, save = true })
	Funcs:CreateToggle(Web_Settings, "Ping on Mythical Fruit", "WebhookPingOnMythical", false, { global = true, save = true })
end

function UITabs.BuildAll(Tab, ctx)
	UITabs.BuildHome(Tab, ctx)
	UITabs.BuildSub(Tab, ctx)
	UITabs.BuildSeaEvents(Tab, ctx)
	UITabs.BuildPlayer(Tab, ctx)
	UITabs.BuildDragon(Tab, ctx)
	UITabs.BuildRaid(Tab, ctx)
	UITabs.BuildTrial(Tab, ctx)
	UITabs.BuildTravel(Tab, ctx)
	UITabs.BuildShop(Tab, ctx)
	UITabs.BuildMisc(Tab, ctx)
	UITabs.BuildWeb(Tab, ctx)
end

setmetatable(UITabs, {
	__call = function(_, Tab, ctx)
		return UITabs.BuildAll(Tab, ctx)
	end
})

if getgenv then getgenv().UI_TabsModule = UITabs end
_G.UI_TabsModule = UITabs

return UITabs
end

__modules["init"] = function()
local Config = __require("config")
local Services = __require("services")
local Remotes = __require("remotes")
local State = __require("state")
local Scheduler = __require("scheduler")
local Movement = __require("movement")
local Combat = __require("combat")
local Farm = __require("farm")
local Esp = __require("esp")
local Trade = __require("trade")
local Fishing = __require("fishing")
local Raids = __require("raids")
local Events = __require("events")
local Shop = __require("shop")
local Inventory = __require("inventory")
local Quests = __require("quests")
local Awakenings = __require("awakenings")
local Abilities = __require("abilities")
local AutoBuy = __require("autobuy")
local CursedShip = __require("cursedship")
local Humanize = __require("humanize")
local Pvp = __require("pvp")
local Bosses = __require("bosses")
local Islands = __require("islands")
local Module = __require("module")
local Features = __require("features")
local Ui = __require("ui")

local App = {}
App.__index = App

local instance = nil

function App.new()
	if instance then
		return instance
	end
	local self = setmetatable({}, App)
	self.config = Config
	self.state = State.new(Config)
	self.state:load()
	self.remotes = Remotes.new(self.state)
	self.scheduler = Scheduler.new(self.state)
	self.movement = Movement.new(self.state, self.remotes)
	self.combat = Combat.new(self.state, self.remotes, self.movement)
	self.farm = Farm.new(self.state, self.remotes, self.movement, self.combat)
	self.esp = Esp.new(self.state)
	self.trade = Trade.new(self.state, self.remotes, self.movement)
	self.fishing = Fishing.new(self.state, self.remotes, self.movement, self.combat)
	self.raids = Raids.new(self.state, self.remotes, self.movement, self.combat)
	self.events = Events.new(self.state, self.remotes, self.movement, self.combat)
	self.shop = Shop.new(self.state, self.remotes, self.movement)
	self.inventory = Inventory.new(self.state, self.remotes, self.movement, self.combat)
	self.quests = Quests.new(self.state, self.remotes, self.movement, self.combat)
	self.awakenings = Awakenings.new(self.state, self.remotes, self.movement)
	self.abilities = Abilities.new(self.state, self.remotes, self.combat, self.movement)
	self.autobuy = AutoBuy.new(self.state, self.remotes, self.movement, self.inventory)
	self.cursedShip = CursedShip.new(self.state, self.remotes, self.movement, self.combat)
	self.humanize = Humanize.new(self.state, self.movement, self.remotes)
	self.humanize.app = self
	self.pvp = Pvp.new(self.state, self.remotes, self.combat, self.movement, self.abilities)
	self.bosses = Bosses.new(self.state, self.remotes, self.movement, self.combat)
	self.islands = Islands.new(self.state, self.remotes, self.movement, self.esp)
	self.features = Features.new(self)
	self.ui = Ui.new(self.state, Config, self)
	self.antiafk = nil
	instance = self
	return self
end

function App:bindModule()
	Module.bind(self)
	Module.register("AutoFarmLevel", function()
		self.state:set("AutoFarmLevel", true)
	end, function()
		self.state:set("AutoFarmLevel", false)
	end)
	Module.register("AutoChest", function()
		self.state:set("AutoChest", true)
	end, function()
		self.state:set("AutoChest", false)
	end)
	Module.register("FastAttack", function()
		self.state:set("FastAttack", true)
	end, function()
		self.state:set("FastAttack", false)
	end)
	for _, key in ipairs({ "AutoAttack", "AutoSkill", "AutoFarmBoss", "AutoFarmPirateRaid", "AutoFindMirageIsland" }) do
		local name = key
		Module.register(name, function()
			self.state:set(name, true)
		end, function()
			self.state:set(name, false)
		end)
	end
end

function App:bindTasks()
	local scheduler = self.scheduler
	local farm = self.farm
	local combat = self.combat
	local state = self.state
	local fishing = self.fishing
	local raids = self.raids
	local events = self.events
	local shop = self.shop
	local inventory = self.inventory
	local quests = self.quests
	local awakenings = self.awakenings
	local abilities = self.abilities
	local autobuy = self.autobuy
	local cursedShip = self.cursedShip
	local humanize = self.humanize
	local pvp = self.pvp
	local bosses = self.bosses
	local islands = self.islands

	scheduler:every("level", 0.2, function()
		farm:levelLoop()
	end)

	scheduler:every("chest", 0.25, function()
		farm:chestLoop()
	end)

	scheduler:every("boss", 0.5, function()
		farm:bossLoop()
	end)

	scheduler:every("combat", 0.1, function()
		if not state:enabled("AutoAttack") then
			return
		end
		if not Services.alive() then
			return
		end
		local target = combat:nearestTarget(200)
		if target then
			combat:fight(target)
		end
	end)

	scheduler:every("fruit", 1, function()
		if state:enabled("AutoRollFruit") or state:enabled("AutoStoreFruit") then
			farm:fruitLoop()
		end
	end)

	scheduler:every("seaBeast", 1, function()
		farm:seaBeastLoop()
	end)

	scheduler:every("raid", 1.5, function()
		farm:raidLoop()
	end)

	scheduler:every("secret", 4, function()
		farm:secretQuestLoop()
	end)

	scheduler:every("features", 0.6, function()
		self.features:step()
	end)

	scheduler:every("islands", 3, function()
		islands:loop()
	end)

	scheduler:every("boat", 4, function()
		if state:enabled("BoatProtect") or state:enabled("AutoBuyNewBoatWhendies") then
			shop:protectBoat()
		end
	end)

	scheduler:every("autobuy", 2.5, function()
		autobuy:loop()
	end)

	scheduler:every("cursedShip", 1.5, function()
		cursedShip:loop()
	end)

	scheduler:every("humanize", 0.5, function()
		humanize:loop()
	end)

	scheduler:every("safety", 5, function()
		humanize:safetyLoop()
	end)

	scheduler:every("pvp", 0.35, function()
		pvp:loop()
	end)

	scheduler:every("bosses", 1.2, function()
		bosses:loop()
	end)

	scheduler:every("quests", 1.5, function()
		quests:loop()
	end)

	scheduler:every("awakenings", 2, function()
		awakenings:loop()
	end)

	scheduler:every("abilities", 0.2, function()
		local target = combat:nearestTarget(200)
		abilities:rotation(target)
	end)

	scheduler:every("gun", 0.3, function()
		abilities:gunLoop()
	end)

	scheduler:every("haki", 1, function()
		abilities:hakiLoop()
	end)

	scheduler:every("fishing", 1.5, function()
		if state:enabled("AutoGetAnglerQuest") then
			fishing:catchLoop()
		end
		if state:enabled("AutoSeaBeast") then
			fishing:defendLoop()
		end
		if state:enabled("AutoSellFish") then
			fishing:sellAll()
		end
	end)

	scheduler:every("raids", 2, function()
		raids:loop()
	end)

	scheduler:every("events", 5, function()
		events:loop()
	end)

	scheduler:every("shop", 2.5, function()
		shop:loop()
		if state:enabled("AutoSetSpawnPoint") then
			shop:buySpawnPoint()
		end
	end)

	scheduler:every("inventory", 2, function()
		inventory:fruitLoop()
	end)

	scheduler:every("stats", 3, function()
		inventory:statsLoop()
	end)

	scheduler:every("mastery", 0.5, function()
		inventory:masteryLoop()
	end)

	scheduler:every("esp", 0.2, function()
		self.esp:update()
	end)

	scheduler:every("webhook", 2, function()
		state:flushWebhook()
	end)

	scheduler:every("save", 60, function()
		state:save()
	end)

	scheduler:every("ui", 1, function()
		self.ui:refresh()
	end)

	scheduler:every("antiAfk", 5, function()
		local player = Services.LocalPlayer
		local idled = player and player.Idled
		if not idled then
			return
		end
		if self.antiafk and self.antiafk.Connected then
			return
		end
		local virtualUser = Services.VirtualUser
		self.antiafk = idled:Connect(function()
			pcall(function()
				virtualUser:CaptureController()
				virtualUser:ClickButton2(Vector2.new(0, 0))
			end)
		end)
	end)
end

function App:start()
	if self.started then
		self.scheduler:start()
		Services.notify("Quantum Onyx already running")
		return self
	end
	self.started = true
	self:bindModule()
	self:bindTasks()
	self.scheduler:start()
	self.ui:build()
	self.state:record("started")
	Services.notify("Quantum Onyx loaded")
	return self
end

function App:stop()
	self.scheduler:stop()
	if self.antiafk then
		pcall(function()
			self.antiafk:Disconnect()
		end)
		self.antiafk = nil
	end
	for key, entry in pairs(Module.Functions) do
		if entry.Running and entry.Stop then
			pcall(entry.Stop)
			entry.Running = false
		end
	end
	for key, entry in pairs(Module.Loops) do
		if entry.Running and entry.Stop then
			pcall(entry.Stop)
			entry.Running = false
		end
	end
	self.esp:destroy()
	for key, value in pairs(self.state.values) do
		if type(value) == "boolean" then
			self.state.values[key] = false
		end
	end
	self.state:save()
	self.state:record("stopped")
	Services.notify("Quantum Onyx stopped")
end

function App:toggle(key)
	local value = not self.state:enabled(key)
	self.state:set(key, value)
	self.state:record(string.format("%s = %s", key, tostring(value)))
	return value
end

function App:report()
	return table.concat({
		self.state:summary(),
		self.inventory:report(),
		self.events:summary(),
		"raid stage: " .. self.raids:remaining(),
		"quest: " .. self.quests:status(),
		"awakening: " .. self.awakenings:progress(),
		"skills: " .. self.abilities:remaining(),
		self.pvp:report(),
		"bosses: " .. self.bosses:timers(),
		"haunts: " .. self.cursedShip:status(),
		"humanize: " .. self.humanize:profile(),
		"islands: " .. self.islands:report(),
		self.features:report(),
		self.scheduler:report(),
	}, "\n")
end

local app = App.new()
app:start()

_G.QuantumOnyx = {
	App = app,
	Config = Config,
	start = function()
		return app:start()
	end,
	stop = function()
		return app:stop()
	end,
	toggle = function(key)
		return app:toggle(key)
	end,
	report = function()
		return app:report()
	end,
}

return _G.QuantumOnyx
end

return __require("init")

