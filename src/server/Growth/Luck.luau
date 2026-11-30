-- 운 강화: 플레이로 번 돈(earnedOnly)으로 확률 시도. 실패 시 비용만 소모, 레벨 유지.
local Util = require(script.Parent.Util)
local Quotes = require(script.Parent.Quotes)
local Effects = require(script.Parent.Effects)
local Quests = require(script.Parent.Quests)

local Luck = {}

-- Preview와 Upgrade가 공유하는 단일 규칙
function Luck.terms(G, profile)
	local cfg = G.cfg.luck
	local level = Util.growthView(profile).luckLevel
	if level >= cfg.maxLevel then
		return {
			level = level,
			nextLevel = level,
			cost = 0,
			chance = 0,
			canAttempt = false,
			reasonCode = "MAX_LEVEL",
			fingerprint = table.concat({ G.cfg.version, "luck", tostring(level), "max" }, "|"),
		}
	end
	local cost = math.floor(cfg.costBase * cfg.costGrowth ^ level)
	local chance = math.max(cfg.chanceMin, cfg.chanceStart - cfg.chanceStep * level)
	local canAttempt, reasonCode = true, nil
	if Util.earnedMoney(profile) < cost then
		canAttempt, reasonCode = false, "NOT_ENOUGH_EARNED"
	end
	return {
		level = level,
		nextLevel = level + 1,
		cost = cost,
		chance = chance,
		canAttempt = canAttempt,
		reasonCode = reasonCode,
		-- 잔액은 지문에서 제외: 표시 이후 돈이 바뀌어도 가격·확률이 같으면 같은 견적
		fingerprint = table.concat({ G.cfg.version, "luck", tostring(level), tostring(cost), tostring(chance) }, "|"),
	}
end

function Luck.preview(G, player, _payload)
	local userId = player.UserId
	local profile = G.ctx.data.read(userId)
	if profile == nil then
		return false, nil, "NOT_READY"
	end
	local terms = Luck.terms(G, profile)
	local quoteId = Quotes.issue(G.quotes, userId, "luck", terms.fingerprint, G.env.serverNow(), G.env.newId)
	local data = {
		quoteId = quoteId,
		nextLevel = terms.nextLevel,
		cost = terms.cost,
		chance = terms.chance,
		canAttempt = terms.canAttempt,
		reasonCode = terms.reasonCode,
	}
	if terms.reasonCode ~= "MAX_LEVEL" then
		local after = Effects.luckOnly(G, terms.nextLevel)
		data.effectsAfter = {
			customerTierWeights = after.customerTierWeights,
			saleBonusChance = after.saleBonusChance,
			rareMaterialChance = after.rareMaterialChance,
		}
	end
	return true, data, nil
end

function Luck.upgrade(G, player, payload)
	if type(payload.quoteId) ~= "string" then
		return false, nil, "BAD_REQUEST"
	end
	local userId = player.UserId
	local profile = G.ctx.data.read(userId)
	if profile == nil then
		return false, nil, "NOT_READY"
	end
	local terms = Luck.terms(G, profile)
	if not Quotes.check(G.quotes, userId, "luck", payload.quoteId, terms.fingerprint, G.env.serverNow()) then
		return false, { reasonCode = "QUOTE_CHANGED" }, "CONFLICT"
	end
	if terms.reasonCode == "MAX_LEVEL" then
		return false, { reasonCode = "MAX_LEVEL" }, "UNAVAILABLE"
	end

	-- 추첨은 변경 함수 밖에서 한 번. 같은 requestId 재시도는 A 라우터가 기존 결과를 돌려준다.
	local succeeded = G.env.random() < terms.chance

	local ok, result = G.ctx.data.mutate(userId, function(draft)
		local growth = Util.ensureGrowth(draft)
		if growth.luckLevel ~= terms.level then
			return false, "CONFLICT"
		end
		local paid, err = G.ctx.economy.spendMoney(draft, terms.cost, "earnedOnly")
		if not paid then
			return false, err or "NOT_ENOUGH"
		end
		if succeeded then
			growth.luckLevel = terms.level + 1
			Quests.bump(G, draft, "upgraded", 1)
		end
		return true, {
			outcome = succeeded and "succeeded" or "failed",
			newLevel = growth.luckLevel,
			paidAmount = terms.cost,
		}
	end)
	if not ok then
		return false, nil, Util.errorCode(result)
	end
	return true, result, nil
end

return Luck
