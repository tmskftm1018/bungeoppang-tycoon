-- 약탈 수치 계산(순수). 시작 시 한 번 계산해 약탈 기록에 고정한다.
local Util = require(script.Parent.Util)
local Effects = require(script.Parent.Effects)

local RaidMath = {}

function RaidMath.defense(G, victimProfile)
	local cfg = G.cfg
	local growth = Util.growthView(victimProfile)
	local level = Util.clamp(growth.securityLevel, 1, #cfg.securityLevels)
	local security = cfg.securityLevels[level]
	local guard = Effects.guardDefense(G, victimProfile)
	return {
		securityLevel = level,
		addSeconds = security.addSeconds + guard.addSeconds,
		successPenalty = security.successPenalty + guard.successPenalty,
		quantityReduction = math.min(cfg.raid.maxQuantityReduction, security.quantityReduction + guard.quantityReduction),
		alertChance = security.alertChance,
	}
end

function RaidMath.upgradeValue(def, level: number): number
	if level <= 0 then
		return 0
	end
	return def.base + def.perLevel * level
end

function RaidMath.masteryLevel(G, successes: number): number
	local level = 0
	for _, threshold in G.cfg.mastery.thresholds do
		if successes >= threshold then
			level += 1
		end
	end
	return level
end

-- 재료 약탈 시간 단축 6종(각각 0~1 비율)
function RaidMath.reductions(G, attackerProfile, materialId: string, unixNow: number)
	local cfg = G.cfg
	local growth = Util.growthView(attackerProfile)
	local function equippedItem(slot)
		local itemId = growth.raidEquippedBySlot[slot]
		local def = itemId and cfg.raidUpgrades[itemId]
		if def == nil or def.slot ~= slot then
			return 0
		end
		return RaidMath.upgradeValue(def, growth.raidUpgrades[itemId] or 0)
	end
	local skillActive = growth.raidCooldowns.skillActiveUntil > unixNow
	return {
		dexterity = RaidMath.upgradeValue(cfg.raidUpgrades.dexterity, growth.raidUpgrades.dexterity or 0),
		tool = equippedItem("tool"),
		collector = Effects.collectorReduction(G, attackerProfile),
		mastery = RaidMath.masteryLevel(G, growth.raidMasteryById[materialId] or 0) * cfg.mastery.perLevel
			+ (growth.raidMasteryUpgradeById[materialId] or 0) * cfg.mastery.upgradePerLevel,
		skill = skillActive and RaidMath.upgradeValue(cfg.raidUpgrades.focus_collect, growth.raidUpgrades.focus_collect or 0) or 0,
		gloves = equippedItem("gloves"),
	}
end

function RaidMath.totalReduction(G, parts): number
	local sum = 0
	for _, value in parts do
		sum += value
	end
	return math.min(G.cfg.raid.maxTimeReduction, sum)
end

-- 방어 시간(기본+보안+경비)에 공격자 단축 적용. 레시피 약탈엔 단축 미적용.
function RaidMath.duration(G, kind: string, defense, reduction: number): number
	local raidCfg = G.cfg.raid
	local base = raidCfg[kind].baseSeconds + defense.addSeconds
	if kind == "material" then
		base *= (1 - reduction)
	end
	return math.max(raidCfg.minSeconds, base)
end

function RaidMath.successChance(G, kind: string, defense): number
	local raidCfg = G.cfg.raid
	return Util.clamp(raidCfg[kind].baseSuccess - defense.successPenalty, raidCfg.minSuccess, raidCfg.maxSuccess)
end

-- 계획 수량. A가 적용 직전 실제 재고·보관량으로 다시 확인한다.
function RaidMath.quantity(G, defense, stealable: number, space: number): number
	local planned = math.max(1, math.floor(G.cfg.raid.material.baseQuantity * (1 - defense.quantityReduction)))
	return math.max(0, math.min(planned, stealable, space))
end

return RaidMath
