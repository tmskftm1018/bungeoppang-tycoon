--!strict
-- src/server/World/Service.luau
-- C 공개 서버 진입점: register(ctx), start(ctx)
-- 담당: ctx.world.*, world 카탈로그, Balloon.*/Cosmetic.* 액션, 가게 생명주기

local HttpService = game:GetService("HttpService")

local Catalog = require(script.Parent.Catalog)
local PlotManager = require(script.Parent.PlotManager)
local Layout = require(script.Parent.Layout)
local Audience = require(script.Parent.Audience)

local Service = {}

local plotManager: any = nil
local eventSeq = 0

local function nextEventId(prefix: string): string
	eventSeq += 1
	local ok, guid = pcall(function()
		return HttpService:GenerateGUID(false)
	end)
	local suffix = if ok and typeof(guid) == "string" then string.sub(guid, 1, 8) else tostring(eventSeq)
	return string.format("%s_%d_%s", prefix, eventSeq, suffix)
end

local function ensureWorldDraft(draft: any)
	if typeof(draft.world) ~= "table" then
		draft.world = {}
	end
	if typeof(draft.world.balloonOwnedById) ~= "table" then
		draft.world.balloonOwnedById = {}
	end
	if typeof(draft.world.balloonEquippedBySlot) ~= "table" then
		draft.world.balloonEquippedBySlot = {}
	end
	if typeof(draft.world.cosmetics) ~= "table" then
		draft.world.cosmetics = {}
	end
	if typeof(draft.world.cosmetics.ownedById) ~= "table" then
		draft.world.cosmetics.ownedById = {}
	end
	if typeof(draft.world.cosmetics.appliedByTargetId) ~= "table" then
		draft.world.cosmetics.appliedByTargetId = {}
	end
	return draft.world
end

local function arrayToSet(list: { string }?): { [string]: boolean }
	local set: { [string]: boolean } = {}
	if typeof(list) == "table" then
		for _, v in ipairs(list) do
			if typeof(v) == "string" then
				set[v] = true
			end
		end
	end
	return set
end

local function getHouseLevel(profile: any): number
	if profile and profile.progression and typeof(profile.progression.houseLevel) == "number" then
		return profile.progression.houseLevel
	end
	return 1
end

local function spendCurrency(ctx: any, draft: any, price: Catalog.Price): (boolean, string?)
	if price.currency == "money" then
		return ctx.economy.spendMoney(draft, price.amount, "standard")
	elseif price.currency == "diamonds" then
		if ctx.economy.spendDiamonds then
			return ctx.economy.spendDiamonds(draft, price.amount, "standard")
		end
		if typeof(draft.wallet) ~= "table" or typeof(draft.wallet.diamonds) ~= "number" then
			return false, "INTERNAL"
		end
		if draft.wallet.diamonds < price.amount then
			return false, "NOT_ENOUGH"
		end
		draft.wallet.diamonds -= price.amount
		return true, nil
	end
	return false, "BAD_REQUEST"
end

local function hasCosmetic(profile: any, owned: any, def: Catalog.CosmeticDef): boolean
	local perks = profile.commerce and profile.commerce.entitlements
	return owned[def.id] == true or (def.entitlement ~= nil and perks ~= nil and perks[def.entitlement] == true)
		or (def.franchiseCount ~= nil and (profile.franchise and profile.franchise.openedCount or 0) >= def.franchiseCount)
end

-- 순수 함수: 유효하게 배치된 풍선 광고 효과만 합산하고 상한 적용
local function computeBalloonEffects(ctx: any, profile: any): { arrivalMultiplier: number, saleMultiplier: number }
	if typeof(profile) ~= "table" or typeof(profile.world) ~= "table" then
		return { arrivalMultiplier = 1, saleMultiplier = 1 }
	end

	local world = profile.world
	local owned = world.balloonOwnedById
	local equipped = world.balloonEquippedBySlot
	if typeof(owned) ~= "table" or typeof(equipped) ~= "table" then
		return { arrivalMultiplier = 1, saleMultiplier = 1 }
	end

	local limits = if ctx and ctx.economy and ctx.economy.getLimits then ctx.economy.getLimits(profile) else nil
	local allowedSlotSet = arrayToSet(if limits then limits.balloonSlotIds else nil)
	local plotInfo = if plotManager and typeof(profile.userId) == "number" then plotManager:getPlotForUser(profile.userId) else nil
	local plotSlotSet = if plotInfo then arrayToSet(plotInfo.balloonSlotIds) else nil

	local arrivalBonus = 0
	local saleBonus = 0
	local seenBalloon: { [string]: boolean } = {}

	for slotId, balloonId in pairs(equipped) do
		if typeof(slotId) == "string" and typeof(balloonId) == "string" then
			local slotAllowedByLimit = (limits == nil) or allowedSlotSet[slotId] == true
			local slotExistsOnPlot = (plotSlotSet == nil) or plotSlotSet[slotId] == true
			local ownedEntry = owned[balloonId]
			local def = Catalog.getBalloon(balloonId)

			if slotAllowedByLimit and slotExistsOnPlot and ownedEntry ~= nil and def ~= nil and not seenBalloon[balloonId] then
				seenBalloon[balloonId] = true
				local level = if typeof(ownedEntry) == "table" and typeof(ownedEntry.level) == "number" then ownedEntry.level else 1
				local arr, sale = Catalog.getBalloonBonusAtLevel(def, level)
				arrivalBonus += arr
				saleBonus += sale
			end
		end
	end

	return {
		arrivalMultiplier = math.min(Catalog.MAX_ARRIVAL_MULTIPLIER, 1 + arrivalBonus),
		saleMultiplier = math.min(Catalog.MAX_SALE_MULTIPLIER, 1 + saleBonus),
	}
end

local function buildWorldCatalog(ctx: any, profile: any)
	local houseLevel = getHouseLevel(profile)
	local world = if profile and typeof(profile.world) == "table" then profile.world else {}
	local ownedBalloons = if typeof(world.balloonOwnedById) == "table" then world.balloonOwnedById else {}
	local ownedCosmetics = if typeof(world.cosmetics) == "table" and typeof(world.cosmetics.ownedById) == "table"
		then world.cosmetics.ownedById
		else {}

	local limits = if ctx.economy and ctx.economy.getLimits then ctx.economy.getLimits(profile) else nil
	local unlockedSlots = arrayToSet(if limits then limits.balloonSlotIds else nil)

	local balloons = {}
	for _, def in ipairs(Catalog.BALLOONS) do
		local owned = ownedBalloons[def.id]
		local currentLevel = if typeof(owned) == "table" and typeof(owned.level) == "number" then owned.level else 0
		local available = houseLevel >= def.minHouseLevel
		local reasonCode = if not available then "FORBIDDEN" else nil
		local upgradePrice = if owned ~= nil and currentLevel < def.maxLevel
			then { currency = "money", amount = Catalog.getUpgradeCost(def, currentLevel) }
			else nil

		local arrivalBonus, saleBonus = Catalog.getBalloonBonusAtLevel(def, math.max(1, currentLevel))
		local entry: { [string]: any } = {
			id = def.id,
			labelKey = def.labelKey,
			available = available,
			price = { currency = def.price.currency, amount = def.price.amount },
			minHouseLevel = def.minHouseLevel,
			maxLevel = def.maxLevel,
			arrivalBonus = arrivalBonus,
			saleBonus = saleBonus,
			assetKey = def.assetKey,
		}
		if reasonCode ~= nil then
			entry.reasonCode = reasonCode
		end
		if upgradePrice ~= nil then
			entry.upgradePrice = upgradePrice
		end
		table.insert(balloons, entry)
	end

	local balloonSlots = {}
	for _, slotDef in ipairs(Catalog.BALLOON_SLOTS) do
		local isUnlocked = unlockedSlots[slotDef.id] == true
		local slotEntry: { [string]: any } = {
			id = slotDef.id,
			labelKey = slotDef.labelKey,
			available = isUnlocked,
			minHouseLevel = slotDef.minHouseLevel,
		}
		if not isUnlocked then
			slotEntry.reasonCode = "FORBIDDEN"
		end
		table.insert(balloonSlots, slotEntry)
	end

	local cosmetics = {}
	for _, cosDef in ipairs(Catalog.COSMETICS) do
		local earned = hasCosmetic(profile, ownedCosmetics, cosDef)
		local available = houseLevel >= cosDef.minHouseLevel and not cosDef.entitlement and not cosDef.franchiseCount and not cosDef.premium
		local entry: { [string]: any } = {
			id = cosDef.id,
			labelKey = cosDef.labelKey,
			available = available,
			price = { currency = cosDef.price.currency, amount = cosDef.price.amount },
			targetType = cosDef.targetType,
			owned = earned,
			assetKey = cosDef.assetKey,
		}
		if not available then
			entry.reasonCode = "FORBIDDEN"
			entry.reasonText = if cosDef.entitlement then "VIP 소유 시 사용 가능"
				elseif cosDef.franchiseCount then tostring(cosDef.franchiseCount) .. "호점 달성 보상"
				elseif cosDef.premium then "프리미엄 상점에서 판매"
				else "가게 " .. tostring(cosDef.minHouseLevel) .. "단계에서 해금"
		end
		table.insert(cosmetics, entry)
	end

	return {
		balloons = balloons,
		balloonSlots = balloonSlots,
		cosmetics = cosmetics,
		effects = computeBalloonEffects(ctx, profile),
	}
end

local function broadcastPlot(ctx: any, plotId: string)
	if ctx.broadcast then
		ctx.broadcast("WorldDelta", plotManager:getPublicDelta(plotId))
	end
end

local function refreshPlot(ctx: any, userId: number, profile: any)
	if profile and plotManager:refreshUserSummary(userId, profile) then
		local plot = plotManager:getPlotForUser(userId)
		if plot then broadcastPlot(ctx, plot.plotId) end
	end
end

function Service._configureForTest(options: { headless: boolean?, plotCount: number? }?)
	plotManager = PlotManager.new(options)
end

function Service.register(ctx: any)
	if not plotManager then
		plotManager = PlotManager.new({ headless = false })
	end

	ctx.world.capacity = Layout.CAPACITY
	ctx.world.sendSaleFx = function(players, plot, data)
		Audience.nearby(players, plot.center, Layout.FX_RADIUS, function(player)
			ctx.push(player, "SaleFx", data)
		end)
	end
	ctx.world.getPlotById = function(plotId: string)
		if typeof(plotId) ~= "string" then
			return nil
		end
		return plotManager:getPlotById(plotId)
	end

	ctx.world.getPlotForUser = function(userId: number)
		if typeof(userId) ~= "number" then
			return nil
		end
		return plotManager:getPlotForUser(userId)
	end

	ctx.world.sendPublicWorld = function(player: Player)
		ctx.push(player, "PublicWorld", plotManager:getPublicWorld())
	end

	ctx.world.getBalloonEffects = function(profile: any)
		return computeBalloonEffects(ctx, profile)
	end

	ctx.registerCatalog("world", function(profile: any)
		return buildWorldCatalog(ctx, profile)
	end)

	ctx.registerAction("Balloon.Buy", function(player: Player, payload: any, _requestId: string)
		if typeof(payload) ~= "table" or typeof(payload.balloonId) ~= "string" then
			return false, nil, "BAD_REQUEST"
		end
		local def = Catalog.getBalloon(payload.balloonId)
		if not def then
			return false, nil, "BAD_REQUEST"
		end

		local ok, resOrErr = ctx.data.mutate(player.UserId, function(draft: any)
			local world = ensureWorldDraft(draft)
			if world.balloonOwnedById[def.id] ~= nil then
				return false, "CONFLICT"
			end
			if getHouseLevel(draft) < def.minHouseLevel then
				return false, "FORBIDDEN"
			end
			local paid, payErr = spendCurrency(ctx, draft, def.price)
			if not paid then
				return false, payErr or "NOT_ENOUGH"
			end
			world.balloonOwnedById[def.id] = { level = 1 }
			return true, { balloonId = def.id, level = 1 }
		end)

		if not ok then
			return false, nil, resOrErr
		end
		return true, resOrErr, nil
	end)

	ctx.registerAction("Balloon.Equip", function(player: Player, payload: any, _requestId: string)
		if typeof(payload) ~= "table"
			or typeof(payload.balloonId) ~= "string"
			or typeof(payload.slotId) ~= "string"
		then
			return false, nil, "BAD_REQUEST"
		end

		if payload.plotId ~= nil then
			local ownPlot = plotManager:getPlotForUser(player.UserId)
			if not ownPlot or payload.plotId ~= ownPlot.plotId then
				return false, nil, "FORBIDDEN"
			end
		end

		local def = Catalog.getBalloon(payload.balloonId)
		local slotDef = Catalog.getBalloonSlot(payload.slotId)
		if not def or not slotDef then
			return false, nil, "BAD_REQUEST"
		end

		local plotInfo = plotManager:getPlotForUser(player.UserId)
		if not plotInfo then
			return false, nil, "UNAVAILABLE"
		end
		local plotSlotSet = arrayToSet(plotInfo.balloonSlotIds)
		if not plotSlotSet[slotDef.id] then
			return false, nil, "FORBIDDEN"
		end

		local eventId = nextEventId("balloon_placed")
		local ok, resOrErr = ctx.data.mutate(player.UserId, function(draft: any)
			local world = ensureWorldDraft(draft)
			if world.balloonOwnedById[def.id] == nil then
				return false, "FORBIDDEN"
			end

			local limits = ctx.economy.getLimits(draft)
			local limitSlotSet = arrayToSet(limits and limits.balloonSlotIds)
			if not limitSlotSet[slotDef.id] then
				return false, "FORBIDDEN"
			end

			if world.balloonEquippedBySlot[slotDef.id] == def.id then
				return false, "CONFLICT"
			end

			for existingSlot, equippedBalloonId in pairs(world.balloonEquippedBySlot) do
				if equippedBalloonId == def.id then
					world.balloonEquippedBySlot[existingSlot] = nil
				end
			end

			world.balloonEquippedBySlot[slotDef.id] = def.id
			return true, { balloonId = def.id, slotId = slotDef.id }
		end)

		if not ok then
			return false, nil, resOrErr
		end

		ctx.publish("BalloonPlaced", {
			eventId = eventId,
			userId = player.UserId,
			balloonId = def.id,
			slotId = slotDef.id,
		})

		refreshPlot(ctx, player.UserId, ctx.data.read(player.UserId))

		return true, resOrErr, nil
	end)

	ctx.registerAction("Balloon.Unequip", function(player: Player, payload: any, _requestId: string)
		if typeof(payload) ~= "table" or typeof(payload.slotId) ~= "string" then
			return false, nil, "BAD_REQUEST"
		end
		if not Catalog.getBalloonSlot(payload.slotId) then
			return false, nil, "BAD_REQUEST"
		end

		local ok, resOrErr = ctx.data.mutate(player.UserId, function(draft: any)
			local world = ensureWorldDraft(draft)
			if world.balloonEquippedBySlot[payload.slotId] == nil then
				return false, "CONFLICT"
			end
			world.balloonEquippedBySlot[payload.slotId] = nil
			return true, { slotId = payload.slotId }
		end)

		if not ok then
			return false, nil, resOrErr
		end

		refreshPlot(ctx, player.UserId, ctx.data.read(player.UserId))
		return true, resOrErr, nil
	end)

	ctx.registerAction("Balloon.Upgrade", function(player: Player, payload: any, _requestId: string)
		if typeof(payload) ~= "table" or typeof(payload.balloonId) ~= "string" then
			return false, nil, "BAD_REQUEST"
		end
		local def = Catalog.getBalloon(payload.balloonId)
		if not def then
			return false, nil, "BAD_REQUEST"
		end

		local ok, resOrErr = ctx.data.mutate(player.UserId, function(draft: any)
			local world = ensureWorldDraft(draft)
			local owned = world.balloonOwnedById[def.id]
			if typeof(owned) ~= "table" then
				return false, "FORBIDDEN"
			end
			local currentLevel = if typeof(owned.level) == "number" then owned.level else 1
			if currentLevel >= def.maxLevel then
				return false, "CONFLICT"
			end
			local cost = Catalog.getUpgradeCost(def, currentLevel)
			local paid, payErr = ctx.economy.spendMoney(draft, cost, "standard")
			if not paid then
				return false, payErr or "NOT_ENOUGH"
			end
			owned.level = currentLevel + 1
			return true, { balloonId = def.id, newLevel = owned.level, paidAmount = cost }
		end)

		if not ok then
			return false, nil, resOrErr
		end
		return true, resOrErr, nil
	end)

	ctx.registerAction("Cosmetic.Buy", function(player: Player, payload: any, _requestId: string)
		if typeof(payload) ~= "table" or typeof(payload.cosmeticId) ~= "string" then
			return false, nil, "BAD_REQUEST"
		end
		local def = Catalog.getCosmetic(payload.cosmeticId)
		if not def then
			return false, nil, "BAD_REQUEST"
		end

		local ok, resOrErr = ctx.data.mutate(player.UserId, function(draft: any)
			local world = ensureWorldDraft(draft)
			if hasCosmetic(draft, world.cosmetics.ownedById, def) then
				return false, "CONFLICT"
			end
			if getHouseLevel(draft) < def.minHouseLevel or def.premium or def.entitlement or def.franchiseCount then
				return false, "FORBIDDEN"
			end
			local paid, payErr = spendCurrency(ctx, draft, def.price)
			if not paid then
				return false, payErr or "NOT_ENOUGH"
			end
			world.cosmetics.ownedById[def.id] = true
			return true, { cosmeticId = def.id }
		end)

		if not ok then
			return false, nil, resOrErr
		end
		return true, resOrErr, nil
	end)

	ctx.registerAction("Cosmetic.Apply", function(player: Player, payload: any, _requestId: string)
		if typeof(payload) ~= "table"
			or typeof(payload.cosmeticId) ~= "string"
			or typeof(payload.targetId) ~= "string"
		then
			return false, nil, "BAD_REQUEST"
		end
		local def = Catalog.getCosmetic(payload.cosmeticId)
		if not def then
			return false, nil, "BAD_REQUEST"
		end

		local targetId = payload.targetId
		local ok, resOrErr = ctx.data.mutate(player.UserId, function(draft: any)
			local world = ensureWorldDraft(draft)
			if not hasCosmetic(draft, world.cosmetics.ownedById, def) then
				return false, "FORBIDDEN"
			end

			if def.targetType == "shop" or def.targetType == "machine" then
				if targetId ~= def.targetType then
					return false, "BAD_REQUEST"
				end
				world.cosmetics.appliedByTargetId[targetId] = def.id
				return true, { cosmeticId = def.id, targetId = targetId }
			elseif def.targetType == "worker" then
				if not (draft.growth and draft.growth.workersByUid and draft.growth.workersByUid[targetId]) then
					return false, "FORBIDDEN"
				end
				world.cosmetics.appliedByTargetId["worker:" .. targetId] = def.id
				return true, { cosmeticId = def.id, targetId = targetId }
			elseif def.targetType == "balloon" then
				local ownedBalloon = world.balloonOwnedById[targetId]
				if typeof(ownedBalloon) ~= "table" then
					return false, "FORBIDDEN"
				end
				ownedBalloon.skinId = def.id
				world.cosmetics.appliedByTargetId["balloon:" .. targetId] = def.id
				return true, { cosmeticId = def.id, targetId = targetId }
			end

			return false, "BAD_REQUEST"
		end)

		if not ok then
			return false, nil, resOrErr
		end

		refreshPlot(ctx, player.UserId, ctx.data.read(player.UserId))
		return true, resOrErr, nil
	end)
end

function Service.start(ctx: any)
	plotManager:bindTravel(if ctx.growth then ctx.growth.isRaiding else nil)
	ctx.subscribe("ProfileReady", function(data: any)
		if typeof(data) ~= "table" or typeof(data.userId) ~= "number" then
			return
		end
		local profile = ctx.data.read(data.userId)
		if not profile then
			return
		end
		local plotInfo, changed = plotManager:assignPlot(data.userId, profile)
		if plotInfo and changed then
			broadcastPlot(ctx, plotInfo.plotId)
		end
	end)

	ctx.subscribe("ProfileCommitted", function(data: any)
		if typeof(data) ~= "table" or typeof(data.userId) ~= "number" then
			return
		end
		local profile = ctx.data.read(data.userId)
		if not profile then
			return
		end
		refreshPlot(ctx, data.userId, profile)
	end)

	ctx.subscribe("ProfileClosing", function(data: any)
		if typeof(data) ~= "table" or typeof(data.userId) ~= "number" then
			return
		end
		local plot = plotManager:getPlotForUser(data.userId)
		if plot and plotManager:releasePlot(data.userId) then
			broadcastPlot(ctx, plot.plotId)
		end
	end)
end

return Service
