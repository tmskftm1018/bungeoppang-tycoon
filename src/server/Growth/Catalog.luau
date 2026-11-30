-- Snapshot.catalog.growth 제공자: 해당 플레이어에게 보여줄 항목만.
local Util = require(script.Parent.Util)
local Effects = require(script.Parent.Effects)
local Workers = require(script.Parent.Workers)
local RaidMath = require(script.Parent.RaidMath)
local Raids = require(script.Parent.Raids)
local Quests = require(script.Parent.Quests)

local Catalog = {}

function Catalog.build(G, profile)
	local cfg = G.cfg
	local userId = profile.userId
	local growth = Util.growthView(profile)

	local workers = {}
	for _, workerId in cfg.workerOrder do
		local def = cfg.workers[workerId]
		local rarity = cfg.raritiesById[def.rarityId]
		table.insert(workers, {
			id = workerId,
			labelKey = def.labelKey,
			available = true,
			roleId = def.roleId,
			rarityId = def.rarityId,
			maxLevel = rarity.maxLevel,
			discovered = growth.discoveredWorkerIds[workerId] == true,
		})
	end

	local recruitPools = {}
	for _, poolId in cfg.recruitPoolOrder do
		local pool = cfg.recruitPools[poolId]
		local terms = Workers.poolTerms(G, userId, profile, pool)
		table.insert(recruitPools, {
			id = pool.id,
			labelKey = pool.labelKey,
			available = terms.available,
			price = { currency = pool.price.currency, amount = pool.price.amount },
			reasonCode = terms.reasonCode,
			quoteId = Workers.issuePoolQuote(G, userId, pool.id, terms.fingerprint),
			outcomes = Workers.poolOutcomes(G, pool),
		})
	end

	local workerSlots = {}
	for _, slotId in Util.limits(G, profile).workerSlotIds do
		table.insert(workerSlots, {
			id = slotId,
			labelKey = "workerSlot." .. slotId,
			available = true,
			workerUid = growth.equippedBySlot[slotId],
		})
	end

	-- 자기 가게의 방어 수치만(타인에겐 공개하지 않음)
	local securityLevels = {}
	for level, def in cfg.securityLevels do
		local entry = {
			id = def.id,
			labelKey = "security." .. def.id,
			available = level == growth.securityLevel + 1,
			level = level,
			current = level == growth.securityLevel,
			owned = level <= growth.securityLevel,
			addSeconds = def.addSeconds,
			successPenalty = def.successPenalty,
			quantityReduction = def.quantityReduction,
			alertChance = def.alertChance,
		}
		if level > growth.securityLevel then
			entry.price = { currency = "money", amount = def.price }
		end
		table.insert(securityLevels, entry)
	end

	local raidUpgrades = {}
	for _, upgradeId in cfg.raidUpgradeOrder do
		local def = cfg.raidUpgrades[upgradeId]
		local level = growth.raidUpgrades[upgradeId] or 0
		local entry = {
			id = def.id,
			labelKey = def.labelKey,
			available = level < def.maxLevel,
			kind = def.kind,
			slot = def.slot,
			slotId = def.slot,
			level = level,
			maxLevel = def.maxLevel,
			reduction = RaidMath.upgradeValue(def, level),
			equipped = def.slot ~= nil and growth.raidEquippedBySlot[def.slot] == def.id,
		}
		if level < def.maxLevel then
			entry.price = { currency = "money", amount = Raids.upgradePrice(def, level) }
		else
			entry.reasonCode = "MAX_LEVEL"
		end
		if def.kind == "skill" then
			entry.duration = cfg.skill.duration
			entry.cooldown = cfg.skill.cooldown
			entry.activeUntil = growth.raidCooldowns.skillActiveUntil
			entry.readyAt = growth.raidCooldowns.skillReadyAt
		end
		table.insert(raidUpgrades, entry)
	end
	local unixNow = G.env.unixNow()
	local masteryById = {}
	for materialId, successes in growth.raidMasteryById do
		local unlocked = RaidMath.masteryLevel(G, successes)
		local paidLevel = growth.raidMasteryUpgradeById[materialId] or 0
		masteryById[materialId] = {
			successes = successes, level = unlocked, paidLevel = paidLevel,
			price = if paidLevel < unlocked then cfg.mastery.upgradeBase * (paidLevel + 1) else nil,
			reduction = unlocked * cfg.mastery.perLevel + paidLevel * cfg.mastery.upgradePerLevel,
		}
	end

	local effects = Effects.get(G, profile, nil)

	return {
		workers = workers,
		recruitPools = recruitPools,
		workerSlots = workerSlots,
		securityLevels = securityLevels,
		raidUpgrades = raidUpgrades,
		quests = Quests.view(G, profile),
		workerTraining = {
			minimumLevel = cfg.ability.minimumWorkerLevel, maximumAbilityLevel = cfg.ability.maxLevel,
			slotPrice = G.ctx.economy.getWorkerSlotPrice and G.ctx.economy.getWorkerSlotPrice(profile),
			fuseCosts = cfg.fuse.costByRarity, bagCapacity = Util.limits(G, profile).workerBagCapacity,
		},
		-- 보조 표시값(B 정의, PR 노트 참조)
		raidStatus = {
			attackReadyAt = growth.raidCooldowns.attackUntil,
			masteryById = masteryById,
			transferPending = growth.pendingRaidTransfer ~= nil,
			maxTimeReduction = cfg.raid.maxTimeReduction,
			minSeconds = cfg.raid.minSeconds,
		},
		effects = effects,
		questResetAt = Quests.nextResetAt(G, unixNow),
	}
end

return Catalog
