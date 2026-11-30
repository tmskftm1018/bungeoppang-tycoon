-- 순수 계산: 저장을 변경하지 않는다.
local Util = require(script.Parent.Util)

local Effects = {}

function Effects.workerPower(cfg, rarityId: string, level: number): number
	local rarity = cfg.raritiesById[rarityId]
	if rarity == nil then
		return 0
	end
	return rarity.power * (1 + cfg.levelBonusPerLevel * (math.max(level or 1, 1) - 1))
end

-- 현재 Limits 슬롯에 실제 배치된 알바생만 반환한다.
function Effects.equippedWorkers(G, profile)
	local cfg = G.cfg
	local growth = Util.growthView(profile)
	local result = {}
	for _, slotId in Util.limits(G, profile).workerSlotIds do
		local uid = growth.equippedBySlot[slotId]
		local record = uid and growth.workersByUid[uid]
		local def = record and cfg.workers[record.workerId]
		if def then
			table.insert(result, {
				slotId = slotId,
				workerUid = uid,
				def = def,
				record = record,
				power = Effects.workerPower(cfg, record.rarityId, record.level)
					* (1 + (record.abilityLevel or 0) * cfg.ability.bonusPerLevel),
			})
		end
	end
	return result
end

local function luckValues(cfg, level: number)
	local per = cfg.luck.perLevel
	local weights = {}
	if level > 0 then
		for tierId, step in per.customerTierWeights do
			weights[tierId] = 1 + step * level
		end
	end
	return {
		customerTierWeights = weights,
		saleBonusChance = math.min(cfg.luck.maxSaleBonusChance, per.saleBonusChance * level),
		rareMaterialChance = math.min(cfg.luck.maxRareMaterialChance, per.rareMaterialChance * level),
	}
end

function Effects.luckOnly(G, level: number)
	return luckValues(G.cfg, level)
end

-- ctx.growth.getEffects(profile, recipeIdOrNil)
-- recipeIdOrNil은 레시피 전용 효과를 위한 자리이며 현재 테스트 밸런스엔 레시피별 효과가 없다.
function Effects.get(G, profile, _recipeId)
	local out = {
		productionMultiplier = 1,
		saleMultiplier = 1,
		materialCostMultiplier = 1,
		customerTierWeights = {},
		saleBonusChance = 0,
		rareMaterialChance = 0,
		franchiseChanceBonus = 0,
	}
	if profile == nil then
		return out
	end
	local cfg = G.cfg
	for _, entry in Effects.equippedWorkers(G, profile) do
		local effect = cfg.roleEffects[entry.def.roleId]
		local p = entry.power
		if effect.production then
			out.productionMultiplier += effect.production * p
		end
		if effect.sale then
			out.saleMultiplier += effect.sale * p
		end
		if effect.materialCost then
			out.materialCostMultiplier -= effect.materialCost * p
		end
		if effect.franchise then
			-- 프랜차이즈 확률엔 사업가 알바만 반영, 운은 반영하지 않는다.
			out.franchiseChanceBonus += effect.franchise * p
		end
	end
	out.materialCostMultiplier = math.max(cfg.minMaterialCostMultiplier, out.materialCostMultiplier)

	local luck = luckValues(cfg, Util.growthView(profile).luckLevel)
	out.customerTierWeights = luck.customerTierWeights
	out.saleBonusChance = luck.saleBonusChance
	out.rareMaterialChance = luck.rareMaterialChance
	return out
end

-- 방어자: 배치된 경비 알바 효과
function Effects.guardDefense(G, profile)
	local cfg = G.cfg
	local effect = cfg.roleEffects.guard
	local addSeconds, successPenalty, quantityReduction = 0, 0, 0
	for _, entry in Effects.equippedWorkers(G, profile) do
		if entry.def.roleId == "guard" then
			addSeconds += effect.raidAddSeconds * entry.power
			successPenalty += effect.raidSuccessPenalty * entry.power
			quantityReduction += effect.raidQuantityReduction * entry.power
		end
	end
	return {
		addSeconds = addSeconds,
		successPenalty = math.min(cfg.maxGuardSuccessPenalty, successPenalty),
		quantityReduction = quantityReduction,
	}
end

-- 공격자: 배치된 수집 전문가 효과
function Effects.collectorReduction(G, profile): number
	local cfg = G.cfg
	local total = 0
	for _, entry in Effects.equippedWorkers(G, profile) do
		if entry.def.roleId == "collector" then
			total += cfg.roleEffects.collector.raidTimeReduction * entry.power
		end
	end
	return math.min(cfg.maxCollectorReduction, total)
end

return Effects
