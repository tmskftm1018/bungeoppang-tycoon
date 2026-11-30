-- 알바생 모집·배치·육성·합성·도감
local Util = require(script.Parent.Util)
local Effects = require(script.Parent.Effects)
local Quotes = require(script.Parent.Quotes)
local Policy = require(script.Parent.Policy)
local Quests = require(script.Parent.Quests)

local Workers = {}

---------------------------------------------------------------------------
-- 공용 제공 함수
---------------------------------------------------------------------------

-- ctx.growth.awardWorker(draft, workerId, rarityId, workerUid)
-- draft에 획득과 도감만 적용한다. 같은 uid가 같은 내용으로 이미 있으면 멱등 성공.
function Workers.award(G, draft, workerId, rarityId, workerUid): (boolean, string?)
	local cfg = G.cfg
	if not Util.isId(workerUid) then
		return false, "BAD_REQUEST"
	end
	local def = cfg.workers[workerId]
	if def == nil or def.rarityId ~= rarityId then
		return false, "BAD_REQUEST"
	end
	local growth = Util.ensureGrowth(draft)
	local existing = growth.workersByUid[workerUid]
	if existing then
		if existing.workerId == workerId and existing.rarityId == rarityId then
			return true, nil
		end
		return false, "CONFLICT"
	end
	if Util.count(growth.workersByUid) >= Util.limits(G, draft).workerBagCapacity then
		return false, "NO_SPACE"
	end
	growth.workersByUid[workerUid] = { workerId = workerId, rarityId = rarityId, level = 1 }
	growth.discoveredWorkerIds[workerId] = true
	return true, nil
end

-- ctx.growth.getWorkerScore(profile): 보유 알바생 전체(등급 점수 × 레벨)
function Workers.score(G, profile): number
	local total = 0
	for _, record in Util.growthView(profile).workersByUid do
		local rarity = G.cfg.raritiesById[record.rarityId]
		if rarity then
			total += rarity.score * ((record.level or 1) + 2 * (record.abilityLevel or 0))
		end
	end
	return total
end

---------------------------------------------------------------------------
-- 모집 풀 표시/견적
---------------------------------------------------------------------------

function Workers.poolOutcomes(G, pool)
	local outcomes = {}
	for _, rarity in G.cfg.rarities do
		local chance = pool.rarityChances[rarity.id]
		if chance and chance > 0 then
			local per = chance / #G.cfg.roles
			for _, roleId in G.cfg.roles do
				table.insert(outcomes, { workerId = roleId .. "_" .. rarity.id, rarityId = rarity.id, chance = per })
			end
		end
	end
	return outcomes
end

-- 현재 조건(가용 여부, 가격, 정책 상태)을 계산한다. 견적 지문도 여기서 만든다.
function Workers.poolTerms(G, userId: number, profile, pool)
	local available, reasonCode, errorCode = true, nil, nil
	local level = (profile.progression and profile.progression.level) or 1
	local policyState = "n/a"
	if level < pool.minLevel then
		available, reasonCode, errorCode = false, "LEVEL_REQUIRED", "FORBIDDEN"
	elseif pool.paidRandom then
		policyState = Policy.state(G, userId)
		if policyState == "restricted" then
			available, reasonCode, errorCode = false, "PAID_RANDOM_RESTRICTED", "RESTRICTED"
		elseif policyState == "unknown" then
			available, reasonCode, errorCode = false, "POLICY_PENDING", "UNAVAILABLE"
		end
	end
	local fingerprint = table.concat({
		G.cfg.version,
		pool.id,
		pool.price.currency,
		tostring(pool.price.amount),
		tostring(available),
		policyState,
	}, "|")
	return {
		available = available,
		reasonCode = reasonCode,
		errorCode = errorCode,
		fingerprint = fingerprint,
	}
end

function Workers.issuePoolQuote(G, userId: number, poolId: string, fingerprint: string): string
	return Quotes.issue(G.quotes, userId, "recruit:" .. poolId, fingerprint, G.env.serverNow(), G.env.newId)
end

-- 서버 추첨(변경 함수 밖에서 1회)
function Workers.roll(G, pool)
	local outcomes = Workers.poolOutcomes(G, pool)
	local r = G.env.random()
	local acc = 0
	for _, outcome in outcomes do
		acc += outcome.chance
		if r < acc then
			return outcome.workerId, outcome.rarityId
		end
	end
	local last = outcomes[#outcomes]
	return last.workerId, last.rarityId
end

---------------------------------------------------------------------------
-- 액션 핸들러
---------------------------------------------------------------------------

function Workers.recruit(G, player, payload)
	local cfg, ctx = G.cfg, G.ctx
	local pool = Util.isId(payload.poolId) and cfg.recruitPools[payload.poolId] or nil
	if pool == nil or type(payload.quoteId) ~= "string" then
		return false, nil, "BAD_REQUEST"
	end
	local userId = player.UserId
	local profile = ctx.data.read(userId)
	if profile == nil then
		return false, nil, "NOT_READY"
	end

	-- 유료 확률형: 서버에서 정책을 먼저 확인(조회 실패 시 성공 처리하지 않음)
	if pool.paidRandom and Policy.state(G, userId) == "unknown" then
		Policy.fetch(G, player)
	end

	local terms = Workers.poolTerms(G, userId, profile, pool)
	if not Quotes.check(G.quotes, userId, "recruit:" .. pool.id, payload.quoteId, terms.fingerprint, G.env.serverNow()) then
		return false, { reasonCode = "QUOTE_CHANGED" }, "CONFLICT"
	end
	if not terms.available then
		return false, { reasonCode = terms.reasonCode }, terms.errorCode
	end

	local workerId, rarityId = Workers.roll(G, pool)
	local workerUid = G.env.newId()

	local ok, result = ctx.data.mutate(userId, function(draft)
		local paid, err = Util.spend(G, draft, pool.price.currency, pool.price.amount, pool.spendPurpose)
		if not paid then
			return false, err or "NOT_ENOUGH"
		end
		local awarded, awardErr = Workers.award(G, draft, workerId, rarityId, workerUid)
		if not awarded then
			return false, awardErr
		end
		return true, { workerUid = workerUid, workerId = workerId, rarityId = rarityId }
	end)
	if not ok then
		return false, nil, Util.errorCode(result)
	end

	ctx.publish("WorkerRecruited", {
		eventId = "recruit:" .. workerUid,
		userId = userId,
		workerUid = workerUid,
		workerId = workerId,
		rarityId = rarityId,
	})
	return true, result, nil
end

function Workers.equip(G, player, payload)
	local ctx = G.ctx
	if not Util.isId(payload.workerUid) or not Util.isId(payload.slotId) then
		return false, nil, "BAD_REQUEST"
	end
	local userId = player.UserId
	local ok, result = ctx.data.mutate(userId, function(draft)
		local growth = Util.ensureGrowth(draft)
		if not Util.isWorkerSlot(G, draft, payload.slotId) then
			return false, "FORBIDDEN"
		end
		if growth.workersByUid[payload.workerUid] == nil then
			return false, "FORBIDDEN"
		end
		for slotId, uid in growth.equippedBySlot do
			if uid == payload.workerUid then
				growth.equippedBySlot[slotId] = nil
			end
		end
		growth.equippedBySlot[payload.slotId] = payload.workerUid
		return true, { slotId = payload.slotId, workerUid = payload.workerUid }
	end)
	if not ok then
		return false, nil, Util.errorCode(result)
	end
	return true, result, nil
end

function Workers.unequip(G, player, payload)
	if not Util.isId(payload.slotId) then
		return false, nil, "BAD_REQUEST"
	end
	local ok, result = G.ctx.data.mutate(player.UserId, function(draft)
		local growth = Util.ensureGrowth(draft)
		if growth.equippedBySlot[payload.slotId] == nil then
			return false, "BAD_REQUEST"
		end
		growth.equippedBySlot[payload.slotId] = nil
		return true, { slotId = payload.slotId }
	end)
	if not ok then
		return false, nil, Util.errorCode(result)
	end
	return true, result, nil
end

function Workers.upgradeCost(G, record): number
	local rarity = G.cfg.raritiesById[record.rarityId]
	return rarity.upgradeBase * (record.level or 1)
end

function Workers.abilityPrice(G, record): number
	return G.cfg.raritiesById[record.rarityId].upgradeBase * 3 * (1 + (record.abilityLevel or 0))
end

function Workers.upgradeAbility(G, player, payload)
	local ok, result = G.ctx.data.mutate(player.UserId, function(draft)
		local worker = Util.ensureGrowth(draft).workersByUid[payload.workerUid]
		if not worker or not G.cfg.raritiesById[worker.rarityId] then
			return false, "FORBIDDEN"
		end
		local rules = G.cfg.ability
		local level = worker.abilityLevel or 0
		if worker.level < rules.minimumWorkerLevel then return false, "LEVEL_REQUIRED" end
		if level >= rules.maxLevel then return false, "MAX_LEVEL" end
		local price = Workers.abilityPrice(G, worker)
		local paid, reason = Util.spend(G, draft, "money", price, "standard")
		if not paid then return false, reason end
		worker.abilityLevel = level + 1
		Quests.bump(G, draft, "upgraded", 1)
		return true, { workerUid = payload.workerUid, abilityLevel = worker.abilityLevel, paidAmount = price }
	end)
	if not ok then return false, nil, Util.errorCode(result) end
	return true, result
end

function Workers.buySlot(G, player)
	local priceFor = G.ctx.economy.getWorkerSlotPrice
	if not priceFor then return false, nil, "UNAVAILABLE" end
	local ok, result = G.ctx.data.mutate(player.UserId, function(draft)
		local price = priceFor(draft)
		if not price then return false, "MAX_LEVEL" end
		local paid, reason = Util.spend(G, draft, "money", price, "standard")
		if not paid then return false, reason end
		local growth = Util.ensureGrowth(draft)
		growth.extraWorkerSlots += 1
		Quests.bump(G, draft, "upgraded", 1)
		return true, { extraWorkerSlots = growth.extraWorkerSlots, paidAmount = price }
	end)
	if not ok then return false, nil, Util.errorCode(result) end
	return true, result
end

function Workers.upgrade(G, player, payload)
	if not Util.isId(payload.workerUid) then
		return false, nil, "BAD_REQUEST"
	end
	local cfg = G.cfg
	local ok, result = G.ctx.data.mutate(player.UserId, function(draft)
		local growth = Util.ensureGrowth(draft)
		local record = growth.workersByUid[payload.workerUid]
		if record == nil then
			return false, "FORBIDDEN"
		end
		local rarity = cfg.raritiesById[record.rarityId]
		if rarity == nil then
			return false, "INTERNAL"
		end
		if record.level >= rarity.maxLevel then
			return false, "UNAVAILABLE"
		end
		local cost = Workers.upgradeCost(G, record)
		local paid, err = Util.spend(G, draft, "money", cost, "standard")
		if not paid then
			return false, err or "NOT_ENOUGH"
		end
		record.level += 1
		Quests.bump(G, draft, "upgraded", 1)
		return true, { workerUid = payload.workerUid, level = record.level, paidAmount = cost }
	end)
	if not ok then
		return false, nil, Util.errorCode(result)
	end
	return true, result, nil
end

-- 합성 입력 검증(읽기 프로필과 draft 양쪽에서 같은 규칙)
local function checkFuseInputs(G, growth, uids)
	local cfg = G.cfg
	local equipped = {}
	for _, uid in growth.equippedBySlot do
		equipped[uid] = true
	end
	local rarityId, roleId = nil, nil
	for _, uid in uids do
		local record = growth.workersByUid[uid]
		if record == nil then
			return nil, "FORBIDDEN"
		end
		if equipped[uid] then
			return nil, "FORBIDDEN"
		end
		local def = cfg.workers[record.workerId]
		if def == nil then
			return nil, "INTERNAL"
		end
		if rarityId == nil then
			rarityId, roleId = record.rarityId, def.roleId
		elseif record.rarityId ~= rarityId then
			return nil, "BAD_REQUEST"
		end
	end
	local nextRarity = cfg.fuse.nextRarity[rarityId]
	if nextRarity == nil then
		return nil, "UNAVAILABLE"
	end
	return { rarityId = rarityId, nextRarity = nextRarity, roleId = roleId }, nil
end

function Workers.fuse(G, player, payload)
	local cfg = G.cfg
	local uids = payload.workerUids
	if type(uids) ~= "table" or #uids ~= cfg.fuse.count then
		return false, nil, "BAD_REQUEST"
	end
	local seen = {}
	local n = 0
	for key, uid in uids do
		n += 1
		if type(key) ~= "number" or not Util.isId(uid) or seen[uid] then
			return false, nil, "BAD_REQUEST" -- 같은 UID 중복 입력 거절
		end
		seen[uid] = true
	end
	if n ~= cfg.fuse.count then
		return false, nil, "BAD_REQUEST"
	end

	local userId = player.UserId
	local profile = G.ctx.data.read(userId)
	if profile == nil then
		return false, nil, "NOT_READY"
	end
	local plan, err = checkFuseInputs(G, Util.growthView(profile), uids)
	if plan == nil then
		return false, nil, err
	end
	-- 합성 결과는 입력 목록 첫 알바생의 역할과 다음 등급으로 확정된다.
	local workerId = plan.roleId .. "_" .. plan.nextRarity
	local workerUid = G.env.newId()

	local ok, result = G.ctx.data.mutate(userId, function(draft)
		local growth = Util.ensureGrowth(draft)
		local again, againErr = checkFuseInputs(G, growth, uids)
		if again == nil then
			return false, againErr
		end
		if again.rarityId ~= plan.rarityId or again.roleId ~= plan.roleId then
			return false, "CONFLICT"
		end
		local cost = cfg.fuse.costByRarity[plan.rarityId]
		local paid, reason = Util.spend(G, draft, "money", cost, "standard")
		if not paid then return false, reason end
		for _, uid in uids do
			growth.workersByUid[uid] = nil
			local cosmetics = draft.world and draft.world.cosmetics
			if cosmetics and cosmetics.appliedByTargetId then
				cosmetics.appliedByTargetId["worker:" .. uid] = nil
			end
		end
		local awarded, awardErr = Workers.award(G, draft, workerId, plan.nextRarity, workerUid)
		if not awarded then
			return false, awardErr
		end
		return true, { workerUid = workerUid, workerId = workerId, rarityId = plan.nextRarity, consumed = uids, paidAmount = cost }
	end)
	if not ok then
		return false, nil, Util.errorCode(result)
	end
	return true, result, nil
end

return Workers
