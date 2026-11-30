--!strict
-- ServerScriptService/TycoonServer/StandaloneTestBootstrap.server.luau
-- [C 단독 실행용 테스트 부트스트랩]
-- A의 Bootstrap.server.luau 및 B의 Growth/Service.luau와 통합할 때는 이 스크립트를 제거/비활성화하세요.

local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local Workspace = game:GetService("Workspace")

local WorldService = require(script.Parent.World.Service)

local CONTRACT_VERSION = 2

-- 1. RemoteEvent 생성 (A Bootstrap 규격과 동일)
local remotesFolder = ReplicatedStorage:FindFirstChild("TycoonRemotes")
if not remotesFolder then
	remotesFolder = Instance.new("Folder")
	remotesFolder.Name = "TycoonRemotes"
	remotesFolder.Parent = ReplicatedStorage
end

local actionRemote = remotesFolder:FindFirstChild("Action") :: RemoteEvent?
if not actionRemote then
	actionRemote = Instance.new("RemoteEvent")
	actionRemote.Name = "Action"
	actionRemote.Parent = remotesFolder
end

local updateRemote = remotesFolder:FindFirstChild("Update") :: RemoteEvent?
if not updateRemote then
	updateRemote = Instance.new("RemoteEvent")
	updateRemote.Name = "Update"
	updateRemote.Parent = remotesFolder
end

-- 2. 테스트용 경제/성장 상수 (Contract v2 기준)
local MATERIALS = {
	flour = { id = "flour", labelKey = "밀가루", price = { currency = "money", amount = 20 }, minRaidRemaining = 2 },
	red_bean_paste = { id = "red_bean_paste", labelKey = "팥 앙금", price = { currency = "money", amount = 35 }, minRaidRemaining = 2 },
	custard = { id = "custard", labelKey = "슈크림", price = { currency = "money", amount = 55 }, minRaidRemaining = 2 },
}

local RECIPES = {
	red_bean = {
		id = "red_bean",
		labelKey = "팥 붕어빵",
		tierId = "basic",
		sellPrice = 120,
		unlockCost = 0,
		ingredientsById = { flour = 1, red_bean_paste = 1 },
	},
	custard = {
		id = "custard",
		labelKey = "슈크림 붕어빵",
		tierId = "mid",
		sellPrice = 240,
		unlockCost = 1500,
		ingredientsById = { flour = 1, custard = 1 },
	},
}

local HOUSE_UPGRADE_COSTS = { [1] = 1000, [2] = 2500, [3] = 6000, [4] = 15000, [5] = 35000, [6] = 80000, [7] = 200000 }
local CUSTOMER_TIERS = { "normal", "normal", "normal", "good", "good", "vip", "legendary", "hidden" }

-- 3. 인메모리 프로필 & 상태
local profiles: { [number]: any } = {}
local revisions: { [number]: number } = {}
local operationsByUser: { [number]: any } = {}
local quotesByUser: { [number]: { [string]: { kind: string, cost: number, chance: number, nextLevel: number } } } = {}
local activeRaidsById: { [string]: { userId: number, plotId: string, kind: string, targetId: string, state: string } } = {}
local processedRequests: { [string]: any } = {}

local actions: { [string]: (Player, any, string) -> (boolean, any?, string?) } = {}
local catalogProviders: { [string]: (any) -> any } = {}
local subscribers: { [string]: { (any) -> () } } = {}
local seq = 0

local function nextId(prefix: string): string
	seq += 1
	return string.format("%s_%d", prefix, seq)
end

local function deepCopy(v: any): any
	if typeof(v) ~= "table" then
		return v
	end
	local out = {}
	for k, val in pairs(v) do
		out[k] = deepCopy(val)
	end
	return out
end

local function makeDefaultProfile(userId: number, isNeighborNpc: boolean?): any
	return {
		schemaVersion = 1,
		userId = userId,
		wallet = { money = if isNeighborNpc then 120000 else 3000, diamonds = 30 },
		progression = { level = 1, xp = 0, houseLevel = if isNeighborNpc then 4 else 1 },
		recipes = {
			selectedId = "red_bean",
			permanentById = if isNeighborNpc
				then { red_bean = { level = 3 }, custard = { level = 2 } }
				else { red_bean = { level = 1 } },
			temporaryById = {},
		},
		inventory = {
			materialsById = { flour = 15, red_bean_paste = 15, custard = if isNeighborNpc then 20 else 5 },
			stockByRecipeId = { red_bean = 3 },
		},
		franchise = { openedCount = 0, protectionTickets = 1 },
		commerce = { entitlements = {}, paidLinkedMoney = 0 },
		stats = { totalSold = 0 },
		growth = {
			securityLevel = if isNeighborNpc then 2 else 1,
			workersByUid = if isNeighborNpc
				then { w_npc_1 = { workerId = "cook", rarityId = "epic", level = 2 } }
				else {},
			equippedBySlot = if isNeighborNpc then { slot_1 = "w_npc_1" } else {},
			discoveredWorkerIds = if isNeighborNpc then { cook = true } else {},
			luckLevel = 1,
			raidUpgrades = {},
			raidEquippedBySlot = {},
			questProgress = {
				q_first_sale = { completed = false, claimed = false },
				q_place_balloon = { completed = false, claimed = false },
			},
		},
		world = {
			balloonOwnedById = if isNeighborNpc then { dancing_air_sign = { level = 2 } } else {},
			balloonEquippedBySlot = if isNeighborNpc then { balloon_1 = "dancing_air_sign" } else {},
			cosmetics = { ownedById = {}, appliedByTargetId = {} },
		},
	}
end

-- 4. 공용 ctx 구성 (Contract v2)
local ctx: any = {
	world = {},
	economy = {},
	growth = {},
	data = {},
}

function ctx.push(player: Player, topic: string, data: any)
	(updateRemote :: RemoteEvent):FireClient(player, topic, data)
end

function ctx.broadcast(topic: string, data: any)
	(updateRemote :: RemoteEvent):FireAllClients(topic, data)
end

function ctx.registerAction(name: string, handler: (Player, any, string) -> (boolean, any?, string?))
	actions[name] = handler
end

function ctx.registerCatalog(section: string, provider: (any) -> any)
	catalogProviders[section] = provider
end

function ctx.subscribe(name: string, handler: (any) -> ())
	subscribers[name] = subscribers[name] or {}
	table.insert(subscribers[name], handler)
end

function ctx.publish(name: string, data: any)
	local list = subscribers[name]
	if not list then
		return
	end
	if name == "ProfileClosing" then
		-- 퇴장 정리는 동기 호출
		for _, fn in ipairs(list) do
			fn(data)
		end
	else
		task.defer(function()
			for _, fn in ipairs(list) do
				fn(data)
			end
		end)
	end
end

function ctx.data.read(userId: number)
	return deepCopy(profiles[userId])
end

function ctx.data.mutate(userId: number, fn: (any) -> (boolean, any?))
	local current = profiles[userId]
	if not current then
		return false, "NOT_READY"
	end
	local draft = deepCopy(current)
	local ok, res = fn(draft)
	if not ok then
		return false, res
	end
	profiles[userId] = draft
	ctx.publish("ProfileCommitted", { eventId = nextId("ev_commit"), userId = userId })
	return true, res
end

function ctx.economy.getRecipe(recipeId: string)
	return RECIPES[recipeId]
end

function ctx.economy.getMaterial(materialId: string)
	return MATERIALS[materialId]
end

function ctx.economy.getLimits(profile: any)
	local hl = (profile and profile.progression and profile.progression.houseLevel) or 1
	local balloonSlots = { "balloon_1" }
	if hl >= 3 then table.insert(balloonSlots, "balloon_2") end
	if hl >= 5 then table.insert(balloonSlots, "balloon_3") end
	if hl >= 7 then table.insert(balloonSlots, "balloon_4") end

	local workerSlots = { "slot_1" }
	if hl >= 2 then table.insert(workerSlots, "slot_2") end
	if hl >= 5 then table.insert(workerSlots, "slot_3") end

	return {
		materialPerId = 200 + hl * 50,
		stockPerRecipe = 20 + hl * 10,
		workerSlotIds = workerSlots,
		workerBagCapacity = 30,
		balloonSlotIds = balloonSlots,
	}
end

function ctx.economy.spendMoney(draft: any, amount: number, _purpose: string)
	if amount < 0 or typeof(draft.wallet) ~= "table" then
		return false, "BAD_REQUEST"
	end
	if (draft.wallet.money or 0) < amount then
		return false, "NOT_ENOUGH"
	end
	draft.wallet.money -= amount
	return true, nil
end

function ctx.growth.getWorkerScore(profile: any): number
	local count = 0
	for _ in pairs((profile.growth and profile.growth.workersByUid) or {}) do
		count += 1
	end
	return count * 100
end

function ctx.growth.getEffects(_profile: any, _recipeId: string?)
	return {
		productionMultiplier = 1,
		saleMultiplier = 1,
		materialCostMultiplier = 1,
		customerTierWeights = {},
		saleBonusChance = 0,
		rareMaterialChance = 0,
		franchiseChanceBonus = 0,
	}
end

-- Snapshot 빌드 및 푸시
local function pushSnapshot(player: Player)
	local profile = profiles[player.UserId]
	if not profile then
		return
	end
	revisions[player.UserId] = (revisions[player.UserId] or 0) + 1

	local catalog = {}
	for section, provider in pairs(catalogProviders) do
		catalog[section] = provider(profile)
	end

	local selfView = {
		wallet = deepCopy(profile.wallet),
		progression = deepCopy(profile.progression),
		recipes = deepCopy(profile.recipes),
		inventory = deepCopy(profile.inventory),
		franchise = deepCopy(profile.franchise),
		commerce = { entitlements = deepCopy(profile.commerce.entitlements) },
		stats = deepCopy(profile.stats),
		growth = deepCopy(profile.growth),
		world = deepCopy(profile.world),
		operations = deepCopy(operationsByUser[player.UserId] or { status = "idle" }),
	}

	ctx.push(player, "Snapshot", {
		contractVersion = CONTRACT_VERSION,
		revision = revisions[player.UserId],
		serverNow = os.time(),
		self = selfView,
		catalog = catalog,
	})
end

-- 5. A/B 테스트용 카탈로그 등록
ctx.registerCatalog("economy", function(profile: any)
	local hl = profile.progression.houseLevel or 1
	local mats = {}
	for _, m in pairs(MATERIALS) do
		table.insert(mats, { id = m.id, labelKey = m.labelKey, available = true, price = m.price })
	end
	table.sort(mats, function(a, b) return a.id < b.id end)

	local recs = {}
	for _, r in pairs(RECIPES) do
		table.insert(recs, {
			id = r.id,
			labelKey = r.labelKey,
			available = true,
			price = { currency = "money", amount = r.unlockCost },
			ingredientsById = r.ingredientsById,
		})
	end
	table.sort(recs, function(a, b) return a.id < b.id end)

	return {
		materials = mats,
		recipes = recs,
		houseLevels = {
			{ id = "next_house", labelKey = "다음 단계", available = hl < 8, price = { currency = "money", amount = HOUSE_UPGRADE_COSTS[hl] or 0 } },
		},
	}
end)

ctx.registerCatalog("growth", function(profile: any)
	local limits = ctx.economy.getLimits(profile)
	local workerSlots = {}
	for _, sid in ipairs(limits.workerSlotIds) do
		table.insert(workerSlots, { id = sid, labelKey = sid, available = true })
	end
	return {
		workers = {},
		recruitPools = {
			{
				id = "standard_pool",
				labelKey = "일반 알바 모집 (500원)",
				available = true,
				quoteId = "q_recruit_std",
				price = { currency = "money", amount = 500 },
				outcomes = {
					{ workerId = "cook", rarityId = "common", chance = 0.5 },
					{ workerId = "seller", rarityId = "rare", chance = 0.35 },
					{ workerId = "manager", rarityId = "epic", chance = 0.15 },
				},
			},
		},
		workerSlots = workerSlots,
		securityLevels = {},
		raidUpgrades = {
			{ id = "crowbar_1", labelKey = "약탈 지렛대", available = true, slotId = "tool", price = { currency = "money", amount = 600 } },
			{ id = "stealth_gloves", labelKey = "은밀한 장갑", available = true, slotId = "gloves", price = { currency = "money", amount = 900 } },
		},
		quests = {
			{ id = "q_first_sale", labelKey = "첫 붕어빵 판매 달성 (보상 +1,000원)", available = true },
			{ id = "q_place_balloon", labelKey = "가게 앞 풍선 설치하기 (보상 +1,500원)", available = true },
		},
	}
end)

-- 6. C의 실제 WorldService 등록
WorldService.register(ctx)

-- 7. A/B 테스트용 액션 등록
ctx.registerAction("State.Get", function(player: Player, payload: any)
	if typeof(payload) ~= "table" or payload.contractVersion ~= CONTRACT_VERSION then
		return false, nil, "PROTOCOL_MISMATCH"
	end
	if not profiles[player.UserId] then
		return false, nil, "NOT_READY"
	end
	task.defer(function()
		pushSnapshot(player)
		ctx.world.sendPublicWorld(player)
	end)
	return true, { ok = true }, nil
end)

ctx.registerAction("Shop.BuyMaterial", function(player: Player, payload: any)
	local mat = payload and MATERIALS[payload.materialId]
	local qty = payload and tonumber(payload.quantity) or 0
	if not mat or qty <= 0 then return false, nil, "BAD_REQUEST" end
	return ctx.data.mutate(player.UserId, function(draft)
		local paid, err = ctx.economy.spendMoney(draft, mat.price.amount * qty, "standard")
		if not paid then return false, err end
		draft.inventory.materialsById[mat.id] = (draft.inventory.materialsById[mat.id] or 0) + qty
		return true, { materialId = mat.id, quantity = qty }
	end)
end)

ctx.registerAction("Recipe.Select", function(player: Player, payload: any)
	local rec = payload and RECIPES[payload.recipeId]
	if not rec then return false, nil, "BAD_REQUEST" end
	return ctx.data.mutate(player.UserId, function(draft)
		local perm = draft.recipes.permanentById[rec.id]
		local temp = draft.recipes.temporaryById[rec.id]
		if not perm and not (temp and temp.expiresAt > os.time()) then
			return false, "FORBIDDEN"
		end
		draft.recipes.selectedId = rec.id
		return true, { recipeId = rec.id }
	end)
end)

ctx.registerAction("Recipe.Unlock", function(player: Player, payload: any)
	local rec = payload and RECIPES[payload.recipeId]
	if not rec then return false, nil, "BAD_REQUEST" end
	return ctx.data.mutate(player.UserId, function(draft)
		if draft.recipes.permanentById[rec.id] then return false, "CONFLICT" end
		local paid, err = ctx.economy.spendMoney(draft, rec.unlockCost, "standard")
		if not paid then return false, err end
		draft.recipes.permanentById[rec.id] = { level = 1 }
		return true, { recipeId = rec.id }
	end)
end)

ctx.registerAction("Recipe.Upgrade", function(player: Player, payload: any)
	local rec = payload and RECIPES[payload.recipeId]
	if not rec then return false, nil, "BAD_REQUEST" end
	return ctx.data.mutate(player.UserId, function(draft)
		local perm = draft.recipes.permanentById[rec.id]
		if not perm then return false, "FORBIDDEN" end
		local cost = 300 * perm.level
		local paid, err = ctx.economy.spendMoney(draft, cost, "standard")
		if not paid then return false, err end
		perm.level += 1
		return true, { recipeId = rec.id, level = perm.level }
	end)
end)

ctx.registerAction("House.Upgrade", function(player: Player)
	return ctx.data.mutate(player.UserId, function(draft)
		local cur = draft.progression.houseLevel or 1
		if cur >= 8 then return false, "CONFLICT" end
		local cost = HOUSE_UPGRADE_COSTS[cur] or 50000
		local paid, err = ctx.economy.spendMoney(draft, cost, "standard")
		if not paid then return false, err end
		draft.progression.houseLevel = cur + 1
		return true, { houseLevel = cur + 1 }
	end)
end)

ctx.registerAction("Security.Upgrade", function(player: Player)
	return ctx.data.mutate(player.UserId, function(draft)
		local cur = draft.growth.securityLevel or 1
		local cost = 500 * cur
		local paid, err = ctx.economy.spendMoney(draft, cost, "standard")
		if not paid then return false, err end
		draft.growth.securityLevel = cur + 1
		return true, { securityLevel = cur + 1 }
	end)
end)

ctx.registerAction("Franchise.Preview", function(player: Player)
	local p = profiles[player.UserId]
	local nextLv = (p.franchise.openedCount or 0) + 1
	local cost = 1500 * nextLv
	local chance = math.max(0.25, 0.8 - nextLv * 0.08)
	local qid = nextId("fq")
	quotesByUser[player.UserId] = quotesByUser[player.UserId] or {}
	quotesByUser[player.UserId][qid] = { kind = "franchise", cost = cost, chance = chance, nextLevel = nextLv }
	return true, {
		quoteId = qid,
		nextLevel = nextLv,
		cost = cost,
		chance = chance,
		protectionAvailable = (p.franchise.protectionTickets or 0) > 0,
		canAttempt = p.wallet.money >= cost,
		reasonCode = if p.wallet.money < cost then "NOT_ENOUGH" else nil,
	}, nil
end)

ctx.registerAction("Franchise.Attempt", function(player: Player, payload: any)
	local q = quotesByUser[player.UserId] and quotesByUser[player.UserId][payload.quoteId]
	if not q or q.kind ~= "franchise" then return false, nil, "CONFLICT" end
	quotesByUser[player.UserId][payload.quoteId] = nil
	local rolledSuccess = math.random() <= q.chance
	return ctx.data.mutate(player.UserId, function(draft)
		local paid, err = ctx.economy.spendMoney(draft, q.cost, "standard")
		if not paid then return false, err end
		local usedProt = false
		if payload.useProtection and (draft.franchise.protectionTickets or 0) > 0 then
			draft.franchise.protectionTickets -= 1
			usedProt = true
		end
		if rolledSuccess then
			draft.franchise.openedCount += 1
			return true, { outcome = "succeeded", newLevel = draft.franchise.openedCount, paidAmount = q.cost, protectionUsed = usedProt }
		end
		local refund = if usedProt then math.floor(q.cost * 0.5) else 0
		draft.wallet.money += refund
		return true, { outcome = "failed", newLevel = draft.franchise.openedCount, paidAmount = q.cost, refundedAmount = refund, protectionUsed = usedProt }
	end)
end)

ctx.registerAction("Franchise.BuyProtection", function(player: Player, payload: any)
	local qty = math.max(1, tonumber(payload and payload.quantity) or 1)
	return ctx.data.mutate(player.UserId, function(draft)
		local paid, err = ctx.economy.spendMoney(draft, 800 * qty, "standard")
		if not paid then return false, err end
		draft.franchise.protectionTickets = (draft.franchise.protectionTickets or 0) + qty
		return true, { protectionTickets = draft.franchise.protectionTickets }
	end)
end)

ctx.registerAction("Luck.Preview", function(player: Player)
	local p = profiles[player.UserId]
	local nextLv = (p.growth.luckLevel or 1) + 1
	local cost = 600 * nextLv
	local chance = math.max(0.3, 0.85 - nextLv * 0.05)
	local qid = nextId("lq")
	quotesByUser[player.UserId] = quotesByUser[player.UserId] or {}
	quotesByUser[player.UserId][qid] = { kind = "luck", cost = cost, chance = chance, nextLevel = nextLv }
	return true, {
		quoteId = qid,
		nextLevel = nextLv,
		cost = cost,
		chance = chance,
		canAttempt = p.wallet.money >= cost,
		reasonCode = if p.wallet.money < cost then "NOT_ENOUGH" else nil,
	}, nil
end)

ctx.registerAction("Luck.Upgrade", function(player: Player, payload: any)
	local q = quotesByUser[player.UserId] and quotesByUser[player.UserId][payload.quoteId]
	if not q or q.kind ~= "luck" then return false, nil, "CONFLICT" end
	quotesByUser[player.UserId][payload.quoteId] = nil
	local rolledSuccess = math.random() <= q.chance
	return ctx.data.mutate(player.UserId, function(draft)
		local paid, err = ctx.economy.spendMoney(draft, q.cost, "standard")
		if not paid then return false, err end
		if rolledSuccess then
			draft.growth.luckLevel += 1
			return true, { outcome = "succeeded", newLevel = draft.growth.luckLevel, paidAmount = q.cost }
		end
		return true, { outcome = "failed", newLevel = draft.growth.luckLevel, paidAmount = q.cost }
	end)
end)

ctx.registerAction("Worker.Recruit", function(player: Player)
	local roll = math.random()
	local wid, rid = "cook", "common"
	if roll > 0.85 then wid, rid = "manager", "epic"
	elseif roll > 0.5 then wid, rid = "seller", "rare" end
	local uid = nextId("w")
	return ctx.data.mutate(player.UserId, function(draft)
		local paid, err = ctx.economy.spendMoney(draft, 500, "standard")
		if not paid then return false, err end
		draft.growth.workersByUid[uid] = { workerId = wid, rarityId = rid, level = 1 }
		draft.growth.discoveredWorkerIds[wid] = true
		return true, { workerUid = uid, workerId = wid, rarityId = rid }
	end)
end)

ctx.registerAction("Worker.Equip", function(player: Player, payload: any)
	return ctx.data.mutate(player.UserId, function(draft)
		if not draft.growth.workersByUid[payload.workerUid] then return false, "BAD_REQUEST" end
		draft.growth.equippedBySlot[payload.slotId] = payload.workerUid
		return true, { slotId = payload.slotId }
	end)
end)

ctx.registerAction("Worker.Unequip", function(player: Player, payload: any)
	return ctx.data.mutate(player.UserId, function(draft)
		draft.growth.equippedBySlot[payload.slotId] = nil
		return true, { slotId = payload.slotId }
	end)
end)

ctx.registerAction("Worker.Upgrade", function(player: Player, payload: any)
	return ctx.data.mutate(player.UserId, function(draft)
		local w = draft.growth.workersByUid[payload.workerUid]
		if not w then return false, "BAD_REQUEST" end
		local paid, err = ctx.economy.spendMoney(draft, 300 * w.level, "standard")
		if not paid then return false, err end
		w.level += 1
		return true, { level = w.level }
	end)
end)

ctx.registerAction("Worker.Fuse", function(player: Player, payload: any)
	local uids = payload and payload.workerUids
	if typeof(uids) ~= "table" or #uids < 2 then return false, nil, "BAD_REQUEST" end
	local newUid = nextId("wf")
	return ctx.data.mutate(player.UserId, function(draft)
		for _, uid in ipairs(uids) do
			if not draft.growth.workersByUid[uid] then return false, "BAD_REQUEST" end
		end
		for _, uid in ipairs(uids) do
			draft.growth.workersByUid[uid] = nil
			for sid, eqUid in pairs(draft.growth.equippedBySlot) do
				if eqUid == uid then draft.growth.equippedBySlot[sid] = nil end
			end
		end
		draft.growth.workersByUid[newUid] = { workerId = "manager", rarityId = "legendary", level = 1 }
		draft.growth.discoveredWorkerIds["manager"] = true
		return true, { workerUid = newUid }
	end)
end)

ctx.registerAction("Raid.Inspect", function(player: Player, payload: any)
	local plotInfo = ctx.world.getPlotById(payload.plotId)
	if not plotInfo or plotInfo.ownerUserId == player.UserId then
		return false, nil, "FORBIDDEN"
	end
	local targets = if payload.kind == "recipe"
		then { { id = "custard", labelKey = "슈크림 붕어빵" } }
		else { { id = "flour", labelKey = "밀가루" }, { id = "custard", labelKey = "슈크림" } }
	return true, { targets = targets }, nil
end)

ctx.registerAction("Raid.Start", function(player: Player, payload: any)
	local plotInfo = ctx.world.getPlotById(payload.plotId)
	if not plotInfo or plotInfo.ownerUserId == player.UserId then
		return false, nil, "FORBIDDEN"
	end
	local raidId = nextId("raid")
	local finishAt = Workspace:GetServerTimeNow() + 4.0
	activeRaidsById[raidId] = {
		userId = player.UserId,
		plotId = payload.plotId,
		kind = payload.kind,
		targetId = payload.targetId,
		state = "started",
	}

	task.defer(function()
		ctx.push(player, "RaidProgress", {
			raidId = raidId,
			plotId = payload.plotId,
			kind = payload.kind,
			finishAt = finishAt,
			state = "started",
		})
		-- 피해자가 접속 중이면 RaidAlert 전송
		local victim = Players:GetPlayerByUserId(plotInfo.ownerUserId)
		if victim then
			ctx.push(victim, "RaidAlert", { raidId = raidId, plotId = payload.plotId, kind = payload.kind })
		end
	end)

	task.delay(4.0, function()
		local r = activeRaidsById[raidId]
		if not r or r.state ~= "started" then return end
		if r.kind == "material" then
			r.state = "pending"
			ctx.push(player, "RaidProgress", {
				raidId = raidId,
				plotId = r.plotId,
				kind = "material",
				finishAt = finishAt,
				state = "pending",
			})
			task.delay(1.0, function()
				r.state = "completed"
				ctx.data.mutate(player.UserId, function(draft)
					draft.inventory.materialsById[r.targetId] = (draft.inventory.materialsById[r.targetId] or 0) + 5
					return true
				end)
				ctx.push(player, "RaidProgress", {
					raidId = raidId,
					plotId = r.plotId,
					kind = "material",
					finishAt = finishAt,
					state = "completed",
					outcome = "succeeded",
					reward = { kind = "material", targetId = r.targetId, quantity = 5 },
				})
				pushSnapshot(player)
			end)
		else
			r.state = "completed"
			local expiresAt = os.time() + 180
			ctx.data.mutate(player.UserId, function(draft)
				draft.recipes.temporaryById[r.targetId] = { expiresAt = expiresAt }
				return true
			end)
			ctx.push(player, "RaidProgress", {
				raidId = raidId,
				plotId = r.plotId,
				kind = "recipe",
				finishAt = finishAt,
				state = "completed",
				outcome = "succeeded",
				reward = { kind = "recipe", targetId = r.targetId, quantity = 1, expiresAt = expiresAt },
			})
			pushSnapshot(player)
		end
	end)

	return true, { raidId = raidId, plotId = payload.plotId, kind = payload.kind, finishAt = finishAt }, nil
end)

ctx.registerAction("Raid.Cancel", function(player: Player, payload: any)
	local r = payload and activeRaidsById[payload.raidId]
	if not r or r.userId ~= player.UserId then return false, nil, "BAD_REQUEST" end
	if r.state ~= "started" then return false, nil, "CONFLICT" end
	r.state = "cancelled"
	ctx.push(player, "RaidProgress", {
		raidId = payload.raidId,
		plotId = r.plotId,
		kind = r.kind,
		finishAt = 0,
		state = "cancelled",
		reasonCode = "USER_CANCELLED",
	})
	return true, { cancelled = true }, nil
end)

ctx.registerAction("Raid.Upgrade", function(player: Player, payload: any)
	return ctx.data.mutate(player.UserId, function(draft)
		local paid, err = ctx.economy.spendMoney(draft, 600, "standard")
		if not paid then return false, err end
		draft.growth.raidUpgrades[payload.upgradeId] = (draft.growth.raidUpgrades[payload.upgradeId] or 0) + 1
		return true
	end)
end)

ctx.registerAction("Raid.Equip", function(player: Player, payload: any)
	return ctx.data.mutate(player.UserId, function(draft)
		draft.growth.raidEquippedBySlot[payload.slotId] = payload.itemId
		return true
	end)
end)

ctx.registerAction("Raid.ActivateSkill", function()
	return true, { activated = true }, nil
end)

ctx.registerAction("Quest.Claim", function(player: Player, payload: any)
	return ctx.data.mutate(player.UserId, function(draft)
		local q = draft.growth.questProgress[payload.questId]
		if not q or not q.completed or q.claimed then return false, "FORBIDDEN" end
		q.claimed = true
		draft.wallet.money += if payload.questId == "q_place_balloon" then 1500 else 1000
		return true
	end)
end)

ctx.registerAction("Ranking.Get", function(_player: Player, payload: any)
	local entries = {}
	for uid, prof in pairs(profiles) do
		local pObj = Players:GetPlayerByUserId(uid)
		table.insert(entries, {
			rank = 0,
			userId = uid,
			displayName = if pObj then pObj.DisplayName else "붕어빵장인(NPC)",
			value = prof.wallet.money or 0,
		})
	end
	table.sort(entries, function(a, b) return a.value > b.value end)
	for i, e in ipairs(entries) do e.rank = i end
	return true, { boardId = payload.boardId or "money", entries = entries }, nil
end)

ctx.registerAction("Commerce.GetCatalog", function()
	return true, {
		products = {
			{ id = "pass_2x_money", kind = "pass", labelKey = "수익 2배 패스 (테스트)", available = true },
			{ id = "dev_diamonds_100", kind = "developerProduct", labelKey = "다이아 100개 (테스트)", available = true },
		},
	}, nil
end)

-- 8. 풍선 설치 퀘스트 연동
ctx.subscribe("BalloonPlaced", function(data: any)
	ctx.data.mutate(data.userId, function(draft)
		if draft.growth.questProgress.q_place_balloon then
			draft.growth.questProgress.q_place_balloon.completed = true
		end
		return true
	end)
end)

-- 9. WorldService 시작
WorldService.start(ctx)

-- 10. Action 라우터 연결
local requestRemote = actionRemote :: RemoteEvent
requestRemote.OnServerEvent:Connect(function(player: Player, action: any, requestId: any, payload: any)
	if typeof(action) ~= "string" or typeof(requestId) ~= "string" then
		return
	end
	local cacheKey = tostring(player.UserId) .. ":" .. requestId
	if processedRequests[cacheKey] then
		ctx.push(player, "Result", processedRequests[cacheKey])
		return
	end

	local handler = actions[action]
	if not handler then
		ctx.push(player, "Result", { requestId = requestId, action = action, ok = false, errorCode = "BAD_REQUEST" })
		return
	end

	local ok, data, errCode = handler(player, payload or {}, requestId)
	local res = {
		requestId = requestId,
		action = action,
		ok = ok,
		data = if ok then data else nil,
		errorCode = if not ok then (errCode or "INTERNAL") else nil,
	}
	processedRequests[cacheKey] = res
	ctx.push(player, "Result", res)

	if ok and action ~= "State.Get" then
		pushSnapshot(player)
	end
end)

-- 11. 플레이어 입장/퇴장 및 옆 가게 NPC 시드
local neighborSeeded = false

local function onPlayerAdded(player: Player)
	profiles[player.UserId] = makeDefaultProfile(player.UserId, false)
	operationsByUser[player.UserId] = { status = "idle" }
	ctx.publish("ProfileReady", { eventId = nextId("ready"), userId = player.UserId })

	-- 첫 플레이어가 plot_1을 받은 직후 바로 옆 plot_2에 약탈 테스트용 NPC 가게 배치
	if not neighborSeeded then
		neighborSeeded = true
		task.delay(0.2, function()
			local npcId = 999002
			profiles[npcId] = makeDefaultProfile(npcId, true)
			ctx.publish("ProfileReady", { eventId = nextId("ready_npc"), userId = npcId })
		end)
	end
end

Players.PlayerAdded:Connect(onPlayerAdded)
for _, p in ipairs(Players:GetPlayers()) do
	onPlayerAdded(p)
end

Players.PlayerRemoving:Connect(function(player: Player)
	ctx.publish("ProfileClosing", { eventId = nextId("closing"), userId = player.UserId })
	profiles[player.UserId] = nil
	operationsByUser[player.UserId] = nil
end)

-- 12. 자동 생산·판매 및 SaleFx 루프 (풍선 효과 반영)
task.spawn(function()
	while true do
		task.wait(2.5)
		local nowUnix = os.time()
		local nowServer = Workspace:GetServerTimeNow()

		for _, player in ipairs(Players:GetPlayers()) do
			local prof = profiles[player.UserId]
			local plot = ctx.world.getPlotForUser(player.UserId)
			if not prof or not plot then
				continue
			end

			local selectedId = prof.recipes.selectedId
			local rec = if selectedId then RECIPES[selectedId] else nil
			local limits = ctx.economy.getLimits(prof)
			local changed = false

			-- 생산 판정
			if rec then
				local hasPerm = prof.recipes.permanentById[rec.id] ~= nil
				local tempInfo = prof.recipes.temporaryById[rec.id]
				local hasValidTemp = tempInfo ~= nil and (tempInfo.expiresAt or 0) > nowUnix

				if not hasPerm and not hasValidTemp then
					operationsByUser[player.UserId] = { status = "idle" }
				else
					local curStock = prof.inventory.stockByRecipeId[rec.id] or 0
					if curStock >= limits.stockPerRecipe then
						operationsByUser[player.UserId] = { status = "stockFull", activeRecipeId = rec.id }
					else
						local missingMat: string? = nil
						for matId, need in pairs(rec.ingredientsById) do
							if (prof.inventory.materialsById[matId] or 0) < need then
								missingMat = matId
								break
							end
						end
						if missingMat then
							operationsByUser[player.UserId] = {
								status = "materialsNeeded",
								activeRecipeId = rec.id,
								blockingMaterialId = missingMat,
							}
						else
							ctx.data.mutate(player.UserId, function(draft)
								for matId, need in pairs(rec.ingredientsById) do
									draft.inventory.materialsById[matId] -= need
								end
								draft.inventory.stockByRecipeId[rec.id] = (draft.inventory.stockByRecipeId[rec.id] or 0) + 2
								return true
							end)
							operationsByUser[player.UserId] = {
								status = "producing",
								activeRecipeId = rec.id,
								batchEndsAt = nowServer + 2.5,
							}
							changed = true
						end
					end
				end
			end

			-- 진열 재고 판매 판정 (재료 부족/만료여도 기존 재고는 계속 판매)
			local latest = profiles[player.UserId]
			local soldRecipeId: string? = nil
			local soldQty = 0
			for rid, qty in pairs(latest.inventory.stockByRecipeId) do
				if qty > 0 and RECIPES[rid] then
					soldRecipeId = rid
					soldQty = math.min(qty, math.random(1, 2))
					break
				end
			end

			if soldRecipeId and soldQty > 0 then
				local balloonEff = ctx.world.getBalloonEffects(latest)
				local recDef = RECIPES[soldRecipeId]
				local recLv = (latest.recipes.permanentById[soldRecipeId] and latest.recipes.permanentById[soldRecipeId].level) or 1
				local revenue = math.floor(recDef.sellPrice * (1 + (recLv - 1) * 0.25) * soldQty * balloonEff.saleMultiplier + 0.5)

				ctx.data.mutate(player.UserId, function(draft)
					draft.inventory.stockByRecipeId[soldRecipeId] -= soldQty
					draft.wallet.money += revenue
					draft.stats.totalSold = (draft.stats.totalSold or 0) + soldQty
					if draft.growth.questProgress.q_first_sale then
						draft.growth.questProgress.q_first_sale.completed = true
					end
					return true
				end)

				local tierId = CUSTOMER_TIERS[math.random(1, #CUSTOMER_TIERS)]
				ctx.broadcast("SaleFx", {
					saleId = nextId("sale"),
					plotId = plot.plotId,
					assignmentId = plot.assignmentId,
					customerTierId = tierId,
					quantity = soldQty,
				})
				changed = true
			end

			if changed or operationsByUser[player.UserId] then
				pushSnapshot(player)
			end
		end
	end
end)
