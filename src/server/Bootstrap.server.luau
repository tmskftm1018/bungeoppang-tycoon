local ReplicatedStorage = game:GetService("ReplicatedStorage")
local ServerStorage = game:GetService("ServerStorage")
local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local HttpService = game:GetService("HttpService")
local MarketplaceService = game:GetService("MarketplaceService")
local DataStoreService = game:GetService("DataStoreService")

local server = script.Parent
local contract = require(ReplicatedStorage:WaitForChild("TycoonShared"):WaitForChild("Contract"))
local economy = server:WaitForChild("Economy")
local Profile = require(economy.Profile)
local Profiles = require(economy.Profiles)
local Catalog = require(economy.Catalog)
local Operations = require(economy.Operations)
local Commerce = require(economy.Commerce)
local Transfers = require(economy.Transfers)
local Rankings = require(economy.Rankings)
local Maintenance = require(economy.Maintenance)
local Stores = require(economy.Stores)
local Router = require(economy.Router)
local Actions = require(economy.Actions)
local deployment = require(economy.Deployment)

local function guid()
	return HttpService:GenerateGUID(false)
end

local function log(message)
	warn("[BungeoppangTycoon] " .. message)
end

local function container(parent, name, class)
	local value = parent:FindFirstChild(name)
	if value then
		assert(value.ClassName == class, name .. " has the wrong class")
		return value
	end
	value = Instance.new(class)
	value.Name = name
	value.Parent = parent
	return value
end

local remotes = container(ReplicatedStorage, contract.remotesFolder, "Folder")
local actionRemote = container(remotes, contract.actionRemote, "RemoteEvent")
local updateRemote = container(remotes, contract.updateRemote, "RemoteEvent")
local active, loading, closing = {}, {}, {}
local dirty, revisions, nextSale, sentCatalogs = {}, {}, {}, {}
local committed = {}
local admitted, loadingCount = 0, 0
local saves = Maintenance.new(45, 36, 4)
local rankWrites = Maintenance.new(90, 75, 2)
local subscribers, providers = {}, {}
local accepting, shuttingDown = false, false
local random = Random.new()

local function push(player, topic, data)
	if player.Parent == Players then
		updateRemote:FireClient(player, topic, data)
	end
end

local function subscribe(name, handler)
	assert(contract.Events[name] and type(handler) == "function", "Invalid event subscription")
	subscribers[name] = subscribers[name] or {}
	table.insert(subscribers[name], handler)
end

local function emit(name, data)
	for _, handler in ipairs(subscribers[name] or {}) do
		local called, message = pcall(handler, data)
		if not called then
			log("Event " .. name .. " failed: " .. tostring(message))
		end
	end
end

local function publish(name, data)
	assert(contract.Events[name], "Unknown event " .. tostring(name))
	task.defer(emit, name, Profile.copy(data))
end

local function changed(userId)
	if not active[userId] then
		return
	end
	dirty[userId] = dirty[userId] or (os.clock() + 0.2)
	committed[userId] = true
end

local harnessModule = RunService:IsStudio() and ServerStorage:FindFirstChild("TycoonAStudioHarness")
local persistent = deployment.persistentPlaceIds[game.PlaceId] == true and not harnessModule
local stores = if persistent then Stores.roblox(DataStoreService, deployment.storePrefix, task.wait, log) else Stores.memory(Profile.copy)
local profiles = Profiles.new(Profile, { now = os.time, guid = guid, store = stores.profiles, onChanged = changed })
local paidProtectionEnabled = persistent and deployment.paidProtectionPlaceIds[game.PlaceId] == true
local commerce = Commerce.new(Catalog, deployment, persistent and deployment.paidProductPlaceIds[game.PlaceId] == true, paidProtectionEnabled)
local transfers = Transfers.new({
	enabled = not persistent or deployment.materialTransferPlaceIds[game.PlaceId] == true,
	profiles = profiles, journal = stores.journal, queue = stores.queue, now = os.time, log = log,
	getMaterial = function(id)
		return Catalog.materials[id]
	end,
	materialSpace = function(profile, id)
		return Operations.materialSpace(Catalog, profile, id)
	end,
})

local function hasProfileBudget(reserve)
	return not persistent or (
		DataStoreService:GetRequestBudgetForRequestType(Enum.DataStoreRequestType.StandardRead) > reserve
		and DataStoreService:GetRequestBudgetForRequestType(Enum.DataStoreRequestType.StandardWrite) > reserve
	)
end

local names = {}
local rankings = Rankings.new({
	ordered = stores.leaderboards, clock = os.clock,
	canWrite = function()
		return DataStoreService:GetRequestBudgetForRequestType(Enum.DataStoreRequestType.OrderedWrite) > 12
	end,
	nameFor = function(userId)
		if names[userId] then
			return names[userId]
		end
		local ok, name = pcall(Players.GetNameFromUserIdAsync, Players, userId)
		if ok then
			names[userId] = name
		end
		return if ok then name else ("#" .. tostring(userId))
	end,
})

local ctx = {
	economy = {
		getRecipe = function(id) return Catalog.recipes[id] end,
		getMaterial = function(id) return Catalog.materials[id] end,
		getLimits = Catalog.limits,
		spendMoney = Operations.spendMoney,
		spendDiamonds = Operations.spendDiamonds,
		grantExperience = Operations.addXp,
		getWorkerSlotPrice = function(profile)
			return Catalog.extraWorkerSlotCosts[(profile.growth.extraWorkerSlots or 0) + 1]
		end,
	},
	data = {
		read = function(id)
			local visible = profiles.read(id)
			if visible then
				visible.internal = nil
			end
			return visible
		end,
		mutate = function(id, fn)
			return profiles.mutate(id, function(draft)
				local internal = draft.internal
				draft.internal = nil
				local ok, value = fn(draft)
				draft.internal = internal
				return ok, value
			end)
		end,
		transferMaterials = transfers.transfer,
	},
	growth = {},
	world = {},
	publish = publish,
	subscribe = subscribe,
	push = push,
	broadcast = function(topic, data)
		assert(topic == contract.Topics.PublicWorld or topic == contract.Topics.WorldDelta or topic == contract.Topics.SaleFx,
			"Private topic cannot be broadcast")
		updateRemote:FireAllClients(topic, data)
	end,
}

local function publicQuests(quests)
	local result = {}
	for id, quest in pairs(quests) do
		if type(id) == "string" and id:sub(1, 1) ~= "_" and type(quest) == "table" then
			local entry = {}
			for _, field in ipairs({ "progress", "count", "target", "claimed", "completed", "resetAt", "cycleId", "lastClaimAt" }) do
				local value = quest[field]
				if type(value) == "number" or type(value) == "boolean" or type(value) == "string" then
					entry[field] = value
				end
			end
			result[id] = entry
		end
	end
	return result
end

local function sameCatalogValue(a, b)
	if a == b then return true end
	if type(a) ~= "table" or type(b) ~= "table" then return false end
	for key, value in pairs(a) do
		if not sameCatalogValue(value, b[key]) then return false end
	end
	for key in pairs(b) do
		if a[key] == nil then return false end
	end
	return true
end

local function sendSnapshot(player, fullCatalog)
	local userId = player.UserId
	local profile = profiles.read(userId)
	if not profile then
		return
	end
	local now = os.time()
	local operations = Operations.describe(Catalog, profile, now, workspace:GetServerTimeNow(),
		ctx.growth.getEffects(profile, profile.recipes.selectedId))
	local catalog = {}
	for section, provide in pairs(providers) do
		catalog[section] = provide(profile)
	end
	local previous = sentCatalogs[userId]
	local previousRevision = revisions[userId]
	local catalogUpdate = catalog
	if not fullCatalog and previous then
		catalogUpdate = {}
		for section, value in pairs(catalog) do
			if not sameCatalogValue(previous[section], value) then catalogUpdate[section] = value end
		end
	end
	sentCatalogs[userId] = catalog
	revisions[userId] = (previousRevision or 0) + 1
	profile.growth.questProgress = publicQuests(profile.growth.questProgress)
	local growth = profile.growth
	push(player, contract.Topics.Snapshot, {
		contractVersion = contract.contractVersion, revision = revisions[userId], serverNow = now,
		catalog = catalogUpdate,
		catalogBaseRevision = if catalogUpdate ~= catalog then previousRevision else nil,
		self = {
			wallet = profile.wallet, progression = profile.progression, recipes = profile.recipes, inventory = profile.inventory,
			franchise = profile.franchise, commerce = { entitlements = profile.commerce.entitlements }, world = profile.world,
			stats = { totalSold = profile.stats.totalSold or 0, totalSales = profile.stats.totalSales or 0, raids = profile.stats.raids or 0 },
			growth = {
				securityLevel = growth.securityLevel, workersByUid = growth.workersByUid, equippedBySlot = growth.equippedBySlot,
				discoveredWorkerIds = growth.discoveredWorkerIds, luckLevel = growth.luckLevel, raidUpgrades = growth.raidUpgrades,
				raidEquippedBySlot = growth.raidEquippedBySlot, questProgress = growth.questProgress,
				extraWorkerSlots = growth.extraWorkerSlots or 0, raidMasteryById = growth.raidMasteryById or {},
				raidMasteryUpgradeById = growth.raidMasteryUpgradeById or {},
			},
			operations = operations,
		},
	})
end

local router = Router.new(contract, {
	clock = os.clock, send = push, log = log,
	isReady = function(player)
		return accepting and active[player.UserId] == player and profiles.isReady(player.UserId)
	end,
})
actionRemote.OnServerEvent:Connect(router.dispatch)

local function context(owner, section)
	local env = table.clone(ctx)
	env.registerAction = function(name, handler)
		router.register(owner, name, handler)
	end
	env.registerCatalog = function(name, provider)
		assert(section == name and not providers[name] and type(provider) == "function", "Invalid catalog registration")
		providers[name] = provider
	end
	return env
end

local function findService(folderName)
	local folder = server:FindFirstChild(folderName)
	local service = folder and folder:FindFirstChild("Service")
	return if service and service:IsA("ModuleScript") then require(service) else nil
end

local harness = if harnessModule then require(harnessModule) else nil
local growth = if harness then harness.Growth else findService("Growth")
local world = if harness then harness.World else findService("World")
local envA, envB, envC = context("A", "economy"), context("B", "growth"), context("C", "world")
envA.registerCatalog("economy", Catalog.public)

local actions = Actions.register(envA, {
	catalog = Catalog, operations = Operations, profiles = profiles, now = os.time, guid = guid,
	random = function() return random:NextNumber() end,
	sendSnapshot = sendSnapshot, rankings = rankings, commerce = commerce,
	canUsePaidProtection = function(player)
		return paidProtectionEnabled and ctx.growth.canUsePaidRandom ~= nil and ctx.growth.canUsePaidRandom(player)
	end,
})

if not growth or not world then
	print("[BungeoppangTycoon] Contract v2 ready. Waiting for Growth/Service and World/Service to open player sessions.")
	return
end

growth.register(envB)
world.register(envC)
world.start(envC)
growth.start(envB)

if not persistent then
	local function refreshTestRank(data)
		local profile = profiles.read(data.userId)
		local player = active[data.userId]
		if profile and player then rankings.update(profile, ctx.growth.getWorkerScore(profile), player.Name) end
	end
	subscribe("ProfileReady", refreshTestRank)
	subscribe("ProfileCommitted", refreshTestRank)
end

assert(type(ctx.growth.getEffects) == "function" and type(ctx.growth.awardWorker) == "function"
	and type(ctx.growth.getWorkerScore) == "function", "Growth v2 context is incomplete")
assert(type(ctx.world.getPlotById) == "function" and type(ctx.world.getPlotForUser) == "function"
	and type(ctx.world.getBalloonEffects) == "function" and type(ctx.world.sendPublicWorld) == "function", "World v2 context is incomplete")

subscribe("RaidSucceeded", function(data)
	if type(data.eventId) ~= "string" then
		return
	end
	profiles.mutate(data.userId, function(draft)
		local seen = draft.internal.raidEvents
		if seen[data.eventId] then
			return false, "CONFLICT"
		end
		seen[data.eventId] = true
		draft.stats.raids += 1
		return true
	end)
end)

local function grantPerk(player, perk)
	profiles.mutate(player.UserId, function(draft)
		draft.commerce.entitlements[perk] = true
		return true
	end)
end

local function refreshPasses(player)
	if player.UserId < 1 then
		return
	end
	for id, perk in pairs(commerce.passPerks) do
		local ok, owns = pcall(MarketplaceService.UserOwnsGamePassAsync, MarketplaceService, player.UserId, id)
		if ok and owns and player == active[player.UserId] then
			grantPerk(player, perk)
		end
	end
end

MarketplaceService.PromptGamePassPurchaseFinished:Connect(function(player, passId, purchased)
	local perk = commerce.passPerks[passId]
	if purchased and perk and player == active[player.UserId] then
		grantPerk(player, perk)
	end
end)

MarketplaceService.ProcessReceipt = function(receipt)
	local userId = receipt.PlayerId
	if not active[userId] or not profiles.isReady(userId) then
		return Enum.ProductPurchaseDecision.NotProcessedYet
	end
	local ok = profiles.durable(userId, function(draft)
		return commerce.applyReceipt(draft, receipt.PurchaseId, receipt.ProductId)
	end, false)
	return if ok then Enum.ProductPurchaseDecision.PurchaseGranted else Enum.ProductPurchaseDecision.NotProcessedYet
end

local closePlayer
local capacity = ctx.world.capacity or 50

local function openPlayer(player)
	local userId = player.UserId
	if loading[userId] or active[userId] or player.Parent ~= Players or shuttingDown then return end
	if admitted >= capacity then
		player:Kick("이 서버의 가게 " .. capacity .. "자리가 모두 찼습니다. 다른 서버에 접속해 주세요.")
		return
	end
	admitted += 1
	loading[userId] = true
	local ok, reason
	local deadline = os.clock() + 60
	for attempt = 1, 4 do
		while player.Parent == Players and not shuttingDown and os.clock() < deadline
			and (loadingCount >= 4 or not hasProfileBudget(0)) do
			task.wait(0.2)
		end
		if player.Parent ~= Players or shuttingDown or os.clock() >= deadline then break end
		loadingCount += 1
		ok, reason = profiles.load(userId)
		loadingCount -= 1
		if ok then break end
		task.wait(attempt)
	end
	loading[userId] = nil
	if not ok then
		admitted -= 1
		if player.Parent == Players and not shuttingDown then
			player:Kick("저장 데이터를 불러오지 못했습니다. 잠시 뒤 다시 접속해 주세요.")
		end
		if reason then
			log("Profile preparation did not finish for " .. tostring(userId) .. ": " .. reason)
		end
		return
	end
	if player.Parent ~= Players or shuttingDown then
		admitted -= 1
		profiles.beginClose(userId)
		profiles.save(userId, true)
		return
	end
	active[userId] = player
	names[userId] = player.Name
	emit("ProfileReady", { userId = userId, eventId = guid() })
	if active[userId] ~= player then return end
	local plot = ctx.world.getPlotForUser(userId)
	if not plot then
		closePlayer(player)
		player:Kick("가게를 배정하지 못했습니다. 다른 서버에 접속해 주세요.")
		return
	end
	local now = os.clock()
	local slot = tonumber(plot.plotId:match("^plot_(%d+)$")) or 1
	nextSale[userId] = now + ((slot - 1) % 10) * 0.4
	saves.add(player, slot, capacity, now)
	if persistent then rankWrites.add(player, slot, capacity, now) end
	ctx.world.sendPublicWorld(player)
	dirty[userId] = now
	task.spawn(refreshPasses, player)
end

function closePlayer(player)
	local userId = player.UserId
	if active[userId] ~= player or closing[userId] then
		return
	end
	closing[userId] = true
	profiles.beginClose(userId)
	active[userId], dirty[userId], revisions[userId], nextSale[userId] = nil, nil, nil, nil
	sentCatalogs[userId], committed[userId] = nil, nil
	saves.remove(player)
	rankWrites.remove(player)
	rankings.remove(userId)
	router.remove(userId)
	actions.remove(userId)
	emit("ProfileClosing", { userId = userId, eventId = guid() })
	admitted -= 1
	for attempt = 1, 6 do
		local ok = profiles.save(userId, true)
		if ok or not profiles.hasSession(userId) then
			break
		end
		task.wait(math.min(3, attempt))
	end
	if profiles.hasSession(userId) then
		log("Profile release is awaiting storage for " .. tostring(userId))
	end
	closing[userId] = nil
end

local function operate(userId, elapsed, now)
	local saleDue = now >= (nextSale[userId] or 0)
	local producing = profiles.hasProductionSelection(userId)
	if not producing and not saleDue then return end
	local plot = ctx.world.getPlotForUser(userId)
	if not plot then return end
	local profile = profiles.read(userId)
	if not profile then return end

	local moved
	if producing then
		local effects = ctx.growth.getEffects(profile, profile.recipes.selectedId)
		local step
		moved, step = profiles.mutate(userId, function(draft)
			return Operations.advanceProduction(Catalog, draft, elapsed, os.time(), effects)
		end, true)
		if moved and step.step ~= "running" then
			changed(userId)
			if step.step == "completed" then
				publish("ProductionCommitted", { eventId = guid(), userId = userId, recipeId = step.recipeId, quantity = step.quantity })
			end
		end
	end

	if not saleDue then return end
	local updated = if moved then profiles.read(userId) else profile
	if not updated then
		return
	end
	local balloon = ctx.world.getBalloonEffects(updated)
	nextSale[userId] = now + Operations.arrivalSeconds(balloon, updated.progression.houseLevel)
	local recipeId = Operations.findStock(Catalog, updated)
	if not recipeId then
		return
	end
	local effects = ctx.growth.getEffects(updated, recipeId)
	local rolls = { customer = random:NextNumber(), bonus = random:NextNumber(), rare = random:NextNumber() }
	local sold, sale = profiles.mutate(userId, function(draft)
		return Operations.sell(Catalog, draft, recipeId, effects, balloon, rolls)
	end)
	if sold then
		local saleId = guid()
		publish("SalesCommitted", {
			eventId = saleId, userId = userId, recipeId = sale.recipeId, quantity = sale.quantity,
			mainRevenue = sale.mainRevenue, franchiseRevenue = sale.franchiseRevenue,
		})
		local fx = {
			saleId = saleId, plotId = plot.plotId, assignmentId = plot.assignmentId,
			customerTierId = sale.customerTierId, quantity = sale.quantity,
		}
		if ctx.world.sendSaleFx then
			ctx.world.sendSaleFx(active, plot, fx)
		else
			ctx.broadcast(contract.Topics.SaleFx, fx)
		end
	end
end

accepting = true
Players.PlayerAdded:Connect(openPlayer)
Players.PlayerRemoving:Connect(closePlayer)
for _, player in ipairs(Players:GetPlayers()) do
	task.spawn(openPlayer, player)
end

task.spawn(function()
	local previous = os.clock()
	while not shuttingDown do
		task.wait(0.5)
		local now = os.clock()
		local elapsed = math.min(2, now - previous)
		previous = now
		for userId, player in pairs(active) do
			local ok, message = pcall(operate, userId, elapsed, now)
			if not ok then
				log("Shop update failed: " .. tostring(message))
			end
			if committed[userId] and profiles.isReady(userId) then
				committed[userId] = nil
				emit("ProfileCommitted", { userId = userId, eventId = guid() })
			end
			if dirty[userId] and dirty[userId] <= now and profiles.isReady(userId) then
				dirty[userId] = nil
				local sent, issue = pcall(sendSnapshot, player)
				if not sent then
					log("Snapshot failed: " .. tostring(issue))
				end
			end
		end
	end
end)

local function startMaintenance(scheduler, now, operation)
	local entry = scheduler.take(now)
	if not entry then return end
	task.spawn(function()
		local player = entry.key
		local ok, result = pcall(operation, player)
		scheduler.finish(entry, ok and result == true, os.clock())
		if not ok then log("Background maintenance failed: " .. tostring(result)) end
	end)
end

local function saveProfile(player)
	if active[player.UserId] ~= player then return true end
	return profiles.save(player.UserId, false)
end

local function writeRankings(player)
	local id = player.UserId
	if active[id] ~= player then return true end
	local profile = profiles.read(id)
	if not profile then return false end
	rankings.update(profile, ctx.growth.getWorkerScore(profile), player.Name)
	return rankings.flush(id)
end

task.spawn(function()
	while not shuttingDown do
		task.wait(0.5)
		if shuttingDown then break end
		local now = os.clock()
		if hasProfileBudget(8) then startMaintenance(saves, now, saveProfile) end
		if persistent and DataStoreService:GetRequestBudgetForRequestType(Enum.DataStoreRequestType.OrderedWrite) > 12 then
			startMaintenance(rankWrites, now, writeRankings)
		end
	end
end)

task.spawn(function()
	while not shuttingDown do
		task.wait(10)
		transfers.recover()
	end
end)

game:BindToClose(function()
	shuttingDown, accepting = true, false
	for _, player in pairs(table.clone(active)) do
		task.spawn(closePlayer, player)
	end
	local deadline = os.clock() + 25
	while (next(closing) or next(loading)) and os.clock() < deadline do
		task.wait(0.1)
	end
end)

print("[BungeoppangTycoon] Contract v2 started. Storage: " .. (if persistent then "DataStore" else "test memory"))
