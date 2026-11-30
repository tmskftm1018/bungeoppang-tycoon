-- 일일/성장 퀘스트. growth.questProgress에 저장한다.
-- 공개 항목(A의 Snapshot이 그대로 노출, C의 UI가 읽음):
--   questProgress[questId] = { progress, target, completed, claimed, cycleId, resetAt?, lastClaimAt? }
-- 내부 항목("_" 접두사, A의 Snapshot 필터가 제외):
--   _period, _daily{metric→n}, _total{metric→n}, _seen{eventKey→true}, _seenOrder{eventKey}
local Util = require(script.Parent.Util)

local Quests = {}

function Quests.periodKey(G, unixNow: number): number
	return math.floor((unixNow - G.cfg.questResetUtcHour * 3600) / 86400)
end

function Quests.nextResetAt(G, unixNow: number): number
	return (Quests.periodKey(G, unixNow) + 1) * 86400 + G.cfg.questResetUtcHour * 3600
end

local function cycleFor(G, kind: string, unixNow: number): (number, number?)
	if kind == "daily" then
		return Quests.periodKey(G, unixNow), Quests.nextResetAt(G, unixNow)
	elseif kind == "event" then
		-- Unix epoch is Thursday. Shift the recurring market event to Monday UTC.
		local week = math.floor((unixNow + 3 * 86400) / 604800)
		return week, (week + 1) * 604800 - 3 * 86400
	end
	return 0, nil
end

local function progressFor(G, qp, quest, profile, unixNow: number)
	local cycle, resetAt = cycleFor(G, quest.kind, unixNow)
	if quest.kind == "milestone" then
		local value = if quest.metric == "playerLevel" then (profile.progression or {}).level else (profile.franchise or {}).openedCount
		return value or 0, cycle, resetAt
	end
	local metrics = qp._total
	if quest.kind == "daily" then
		metrics = if qp._period == cycle then qp._daily else nil
	elseif quest.kind == "event" then
		metrics = if qp._eventPeriod == cycle then qp._event else nil
	end
	return (if type(metrics) == "table" then metrics[quest.metric] or 0 else 0), cycle, resetAt
end

local function refresh(G, qp, profile, unixNow: number)
	for _, quest in G.cfg.quests do
		local value, cycle, resetAt = progressFor(G, qp, quest, profile, unixNow)
		local entry = qp[quest.id]
		if type(entry) ~= "table" then
			entry = {}
			qp[quest.id] = entry
		end
		if entry.cycleId ~= cycle then
			entry.cycleId = cycle
			entry.claimed = false
		end
		entry.claimed = entry.claimed == true
		entry.target = quest.target
		entry.progress = math.min(value, quest.target)
		entry.completed = value >= quest.target
		entry.resetAt = resetAt
	end
end

local function ensureProgress(G, draft)
	local growth = Util.ensureGrowth(draft)
	local qp = growth.questProgress
	if type(qp._daily) ~= "table" then
		qp._daily = {}
	end
	if type(qp._total) ~= "table" then
		qp._total = {}
	end
	if type(qp._seen) ~= "table" then
		qp._seen = {}
	end
	if type(qp._seenOrder) ~= "table" then
		qp._seenOrder = {}
	end
	local unixNow = G.env.unixNow()
	local key = Quests.periodKey(G, unixNow)
	if qp._period ~= key then
		qp._period = key
		qp._daily = {}
	end
	local eventKey = cycleFor(G, "event", unixNow)
	if qp._eventPeriod ~= eventKey or type(qp._event) ~= "table" then
		qp._eventPeriod = eventKey
		qp._event = {}
	end
	refresh(G, qp, draft, unixNow)
	return qp
end

local function addMetric(G, qp, draft, metric: string, amount: number)
	qp._daily[metric] = (qp._daily[metric] or 0) + amount
	qp._total[metric] = (qp._total[metric] or 0) + amount
	qp._event[metric] = (qp._event[metric] or 0) + amount
	local unixNow = G.env.unixNow()
	refresh(G, qp, draft, unixNow)
end

-- B 자신의 변경(보안/알바/약탈 강화 등) 안에서 직접 진행을 올린다(같은 커밋).
function Quests.bump(G, draft, metric: string, amount: number)
	addMetric(G, ensureProgress(G, draft), draft, metric, amount)
end

-- 공용 이벤트 1건 적용. 이미 처리한 이벤트면 (false, "DUPLICATE").
function Quests.applyEvent(G, draft, eventKey: string, metric: string, amount: number): (boolean, string?)
	local qp = ensureProgress(G, draft)
	if qp._seen[eventKey] then
		return false, "DUPLICATE"
	end
	qp._seen[eventKey] = true
	table.insert(qp._seenOrder, eventKey)
	while #qp._seenOrder > G.cfg.questSeenEventCap do
		local old = table.remove(qp._seenOrder, 1)
		qp._seen[old] = nil
	end
	addMetric(G, qp, draft, metric, amount)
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

-- 접속 시 일일 초기화를 공개 항목에 반영
function Quests.refreshUser(G, userId: number)
	if G.ctx.data.read(userId) == nil then
		return
	end
	G.ctx.data.mutate(userId, function(draft)
		ensureProgress(G, draft)
		return true, nil
	end)
end

-- 카탈로그용 목록(읽기 전용; 기간이 바뀌었으면 일일 진행 0)
function Quests.view(G, profile)
	local qp = Util.growthView(profile).questProgress
	local unixNow = G.env.unixNow()
	local list = {}
	for _, quest in G.cfg.quests do
		local value, cycle, resetAt = progressFor(G, qp, quest, profile, unixNow)
		local entry = qp[quest.id]
		local claimed = type(entry) == "table" and entry.claimed == true and entry.cycleId == cycle
		table.insert(list, {
			id = quest.id,
			labelKey = quest.labelKey,
			available = not claimed,
			kind = quest.kind,
			metric = quest.metric,
			target = quest.target,
			progress = math.min(value, quest.target),
			completed = value >= quest.target,
			claimed = claimed,
			resetAt = resetAt,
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
	local unixNow = G.env.unixNow()
	local ok, result = G.ctx.data.mutate(userId, function(draft)
		local qp = ensureProgress(G, draft)
		local entry = qp[quest.id]
		if entry.claimed then
			return false, "CONFLICT"
		end
		if not entry.completed then
			return false, "NOT_ENOUGH"
		end
		entry.claimed = true
		entry.lastClaimAt = unixNow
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
