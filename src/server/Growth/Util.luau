local Util = {}

local MAX_ID_LENGTH = 64

function Util.isId(value): boolean
	return type(value) == "string" and #value > 0 and #value <= MAX_ID_LENGTH
end

function Util.count(map): number
	local n = 0
	for _ in map do
		n += 1
	end
	return n
end

function Util.sortedKeys(map): { string }
	local keys = {}
	for key in map do
		table.insert(keys, key)
	end
	table.sort(keys)
	return keys
end

function Util.clamp(x: number, lo: number, hi: number): number
	if x < lo then
		return lo
	elseif x > hi then
		return hi
	end
	return x
end

-- 저장을 건드리지 않는 growth 읽기 뷰 (기본값 보완, 원본 미변경)
function Util.growthView(profile)
	local g = (profile and profile.growth) or {}
	local cooldowns = g.raidCooldowns or {}
	return {
		securityLevel = g.securityLevel or 1,
		workersByUid = g.workersByUid or {},
		equippedBySlot = g.equippedBySlot or {},
		discoveredWorkerIds = g.discoveredWorkerIds or {},
		luckLevel = g.luckLevel or 0,
		raidUpgrades = g.raidUpgrades or {},
		raidEquippedBySlot = g.raidEquippedBySlot or {},
		questProgress = g.questProgress or {},
		raidMasteryById = g.raidMasteryById or {},
		raidMasteryUpgradeById = g.raidMasteryUpgradeById or {},
		extraWorkerSlots = g.extraWorkerSlots or 0,
		raidCooldowns = {
			attackUntil = cooldowns.attackUntil or 0,
			skillActiveUntil = cooldowns.skillActiveUntil or 0,
			skillReadyAt = cooldowns.skillReadyAt or 0,
		},
		pendingRaidTransfer = g.pendingRaidTransfer,
	}
end

-- mutate의 draft 안에서만 호출. B 소유 영역에 기본값을 채운다.
function Util.ensureGrowth(draft)
	draft.growth = draft.growth or {}
	local g = draft.growth
	g.securityLevel = g.securityLevel or 1
	g.workersByUid = g.workersByUid or {}
	g.equippedBySlot = g.equippedBySlot or {}
	g.discoveredWorkerIds = g.discoveredWorkerIds or {}
	g.luckLevel = g.luckLevel or 0
	g.raidUpgrades = g.raidUpgrades or {}
	g.raidEquippedBySlot = g.raidEquippedBySlot or {}
	g.questProgress = g.questProgress or {}
	g.raidMasteryById = g.raidMasteryById or {}
	g.raidMasteryUpgradeById = g.raidMasteryUpgradeById or {}
	g.extraWorkerSlots = g.extraWorkerSlots or 0
	g.raidCooldowns = g.raidCooldowns or {}
	local c = g.raidCooldowns
	c.attackUntil = c.attackUntil or 0
	c.skillActiveUntil = c.skillActiveUntil or 0
	c.skillReadyAt = c.skillReadyAt or 0
	return g
end

function Util.limits(G, profile)
	local limits = nil
	if G.ctx.economy and G.ctx.economy.getLimits then
		limits = G.ctx.economy.getLimits(profile)
	end
	limits = limits or {}
	return {
		materialPerId = limits.materialPerId or 0,
		stockPerRecipe = limits.stockPerRecipe or 0,
		workerSlotIds = limits.workerSlotIds or G.cfg.fallbackWorkerSlotIds,
		workerBagCapacity = limits.workerBagCapacity or G.cfg.fallbackBagCapacity,
		balloonSlotIds = limits.balloonSlotIds or {},
	}
end

function Util.isWorkerSlot(G, profile, slotId): boolean
	for _, id in Util.limits(G, profile).workerSlotIds do
		if id == slotId then
			return true
		end
	end
	return false
end

-- 돈은 A의 spendMoney를 사용. 다이아 차감 API는 공용 계약에 없어 spendDiamonds가 있으면 쓰고
-- 없으면 draft의 wallet.diamonds를 직접 차감한다(팀 합의 필요 항목).
function Util.spend(G, draft, currency: string, amount: number, purpose: string): (boolean, string?)
	if amount <= 0 then
		return true, nil
	end
	local economy = G.ctx.economy
	if currency == "money" then
		return economy.spendMoney(draft, amount, purpose)
	elseif currency == "diamonds" then
		if economy.spendDiamonds then
			return economy.spendDiamonds(draft, amount, purpose)
		end
		local wallet = draft.wallet
		if not wallet or (wallet.diamonds or 0) < amount then
			return false, "NOT_ENOUGH"
		end
		wallet.diamonds -= amount
		return true, nil
	end
	return false, "BAD_REQUEST"
end

-- 보상 지급. A가 grant API를 제공하면 우선 사용(팀 합의 필요 항목).
function Util.grant(G, draft, kind: string, amount: number, source: string): (boolean, string?)
	local economy = G.ctx.economy
	if kind == "money" then
		if economy.grantMoney then
			return economy.grantMoney(draft, amount, source)
		end
		draft.wallet = draft.wallet or {}
		draft.wallet.money = (draft.wallet.money or 0) + amount
		return true, nil
	elseif kind == "diamonds" then
		if economy.grantDiamonds then
			return economy.grantDiamonds(draft, amount, source)
		end
		draft.wallet = draft.wallet or {}
		draft.wallet.diamonds = (draft.wallet.diamonds or 0) + amount
		return true, nil
	elseif kind == "protectionTicket" then
		if economy.grantProtectionTickets then
			return economy.grantProtectionTickets(draft, amount, source)
		end
		draft.franchise = draft.franchise or {}
		draft.franchise.protectionTickets = (draft.franchise.protectionTickets or 0) + amount
		return true, nil
	elseif kind == "xp" and economy.grantExperience then
		return economy.grantExperience(draft, amount)
	end
	return false, "BAD_REQUEST"
end

-- earnedOnly 사용 가능 금액 추정(표시용). 실제 판정은 A의 spendMoney.
function Util.earnedMoney(profile): number
	local wallet = profile.wallet or {}
	local commerce = profile.commerce or {}
	return math.max(0, (wallet.money or 0) - (commerce.paidLinkedMoney or 0))
end

function Util.errorCode(result, fallback: string?): string
	if type(result) == "string" then
		return result
	end
	return fallback or "INTERNAL"
end

return Util
