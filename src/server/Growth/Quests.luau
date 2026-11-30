-- 일일/성장 퀘스트. 진행은 growth.questProgress에 저장한다.
-- questProgress = { periodKey, dailyMetrics, totalMetrics, claimedDaily, claimedGrowth, seenEventIds, seenOrder }
local Util = require(script.Parent.Util)

local Quests = {}

function Quests.periodKey(G, unixNow: number): number
	return math.floor((unixNow - G.cfg.questResetUtcHour * 3600) / 86400)
end

function Quests.nextResetAt(G, unixNow: number): number
	return (Quests.periodKey(G, unixNow) + 1) * 86400 + G.cfg.questResetUtcHour * 3600
end

local function ensureProgress(G, draft)
	local growth = Util.ensureGrowth(draft)
	local qp = growth.questProgress
	qp.periodKey = qp.periodKey or 0
	qp.dailyMetrics = qp.dailyMetrics or {}
	qp.totalMetrics = qp.totalMetrics or {}
	qp.claimedDaily = qp.claimedDaily or {}
	qp.claimedGrowth = qp.claimedGrowth or {}
	qp.seenEventIds = qp.seenEventIds or {}
	qp.seenOrder = qp.seenOrder or {}
	local key = Quests.periodKey(G, G.env.unixNow())
	if qp.periodKey ~= key then
		qp.periodKey = key
		qp.dailyMetrics = {}
		qp.claimedDaily = {}
	end
	return qp
end

local function addMetric(qp, metric: string, amount: number)
	qp.dailyMetrics[metric] = (qp.dailyMetrics[metric] or 0) + amount
	qp.totalMetrics[metric] = (qp.totalMetrics[metric] or 0) + amount
end

-- B 자신의 변경(보안/알바/약탈 강화 등) 안에서 직접 진행을 올린다(이벤트 없이 같은 커밋).
function Quests.bump(G, draft, metric: string, amount: number)
	addMetric(ensureProgress(G, draft), metric, amount)
end

-- 공용 이벤트 1건 적용. 이미 처리한 eventId면 (false, "DUPLICATE").
function Quests.applyEvent(G, draft, eventId: string, metric: string, amount: number): (boolean, string?)
	local qp = ensureProgress(G, draft)
	if qp.seenEventIds[eventId] then
		return false, "DUPLICATE"
	end
	qp.seenEventIds[eventId] = true
	table.insert(qp.seenOrder, eventId)
	while #qp.seenOrder > G.cfg.questSeenEventCap do
		local old = table.remove(qp.seenOrder, 1)
		qp.seenEventIds[old] = nil
	end
	addMetric(qp, metric, amount)
	return true, nil
end

function Quests.onEvent(G, eventName: string, data)
	local mapping = G.cfg.questEventMetrics[eventName]
	if mapping == nil or type(data) ~= "table" then
		return
	end
	local userId = data.userId
	local eventId = data.eventId
	if type(userId) ~= "number" or type(eventId) ~= "string" then
		return
	end
	local amount = 1
	if mapping.field then
		amount = tonumber(data[mapping.field]) or 0
	end
	if amount <= 0 then
		return
	end
	if G.ctx.data.read(userId) == nil then
		return -- 오프라인/언로드: 진행 없음
	end
	G.ctx.data.mutate(userId, function(draft)
		return Quests.applyEvent(G, draft, eventName .. ":" .. eventId, mapping.metric, amount)
	end)
end

local function progressOf(qp, quest)
	local metrics = quest.kind == "daily" and qp.dailyMetrics or qp.totalMetrics
	local claimed = quest.kind == "daily" and qp.claimedDaily or qp.claimedGrowth
	return math.min((metrics and metrics[quest.metric]) or 0, quest.target), (claimed and claimed[quest.id]) == true
end

-- 화면용 목록(읽기 전용; 기간이 바뀌었으면 일일 진행을 0으로 보여준다)
function Quests.view(G, profile)
	local qp = Util.growthView(profile).questProgress
	local key = Quests.periodKey(G, G.env.unixNow())
	local view = qp
	if qp.periodKey ~= key then
		view = { dailyMetrics = {}, claimedDaily = {}, totalMetrics = qp.totalMetrics, claimedGrowth = qp.claimedGrowth }
	end
	local list = {}
	for _, quest in G.cfg.quests do
		local progress, claimed = progressOf(view, quest)
		table.insert(list, {
			id = quest.id,
			labelKey = quest.labelKey,
			available = not claimed,
			kind = quest.kind,
			metric = quest.metric,
			target = quest.target,
			progress = progress,
			claimed = claimed,
			reward = table.clone(quest.reward),
		})
	end
	return list
end

function Quests.claim(G, player, payload)
	local quest = Util.isId(payload.questId) and G.cfg.questsById[payload.questId] or nil
	if quest == nil then
		return false, nil, "BAD_REQUEST"
	end
	local userId = player.UserId
	local reward = quest.reward
	local workerUid = nil
	if reward.kind == "worker" then
		workerUid = G.env.newId() -- mutate 밖에서 준비
	end
	local ok, result = G.ctx.data.mutate(userId, function(draft)
		local qp = ensureProgress(G, draft)
		local progress, claimed = progressOf(qp, quest)
		if claimed then
			return false, "CONFLICT"
		end
		if progress < quest.target then
			return false, "NOT_ENOUGH"
		end
		if quest.kind == "daily" then
			qp.claimedDaily[quest.id] = true
		else
			qp.claimedGrowth[quest.id] = true
		end
		local granted = { kind = reward.kind }
		if reward.kind == "worker" then
			local def = G.cfg.workers[reward.workerId]
			local okAward, err = G.ctx.growth.awardWorker(draft, reward.workerId, def and def.rarityId, workerUid)
			if not okAward then
				return false, err
			end
			granted.workerId = reward.workerId
			granted.workerUid = workerUid
		else
			local okGrant, err = Util.grant(G, draft, reward.kind, reward.amount, "quest:" .. quest.id)
			if not okGrant then
				return false, err
			end
			granted.amount = reward.amount
		end
		return true, { questId = quest.id, reward = granted }
	end)
	if not ok then
		return false, nil, Util.errorCode(result)
	end
	return true, result, nil
end

return Quests
