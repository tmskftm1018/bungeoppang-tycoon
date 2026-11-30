local H = require("./harness")
local Fakes = require("./fakes")

local tests = {}
local function test(name, fn)
	table.insert(tests, { name = "raids: " .. name, fn = fn })
end

-- 공격자 1, 피해자 2(plot_2), 공격자 자기 가게 plot_1. 피해자는 custard 영구 보유.
local function arena()
	local t = H.setup()
	local a = t.ctx.addPlayer(1)
	local v = t.ctx.addPlayer(2)
	t.ctx.addPlot("plot_1", 1)
	t.ctx.addPlot("plot_2", 2)
	H.profile(t, 2).recipes.permanentById.custard = { level = 1 }
	return t, a, v
end

local function lastPush(t, userId, topic)
	local list = t.ctx.pushesFor(userId, topic)
	return list[#list], list
end

test("recipe raid: started → completed succeeded, temporary recipe, victim keeps original", function()
	local t, a = arena()
	t.env.randoms = { 0.9, 0.5 } -- 경보 없음, 성공
	local data = H.ok(H.call(t, a, "Raid.Start", { plotId = "plot_2", kind = "recipe", targetId = "custard" }))
	H.eq(data.state, "started")
	H.eq(data.finishAt, 1010, "base 10s, security lv1 adds 0")
	H.truthy(type(data.raidId) == "string", "raidId")
	local started = lastPush(t, 1, "RaidProgress")
	H.eq(started.state, "started")
	H.eq(started.raidId, data.raidId)
	H.eq(started.plotId, "plot_2")
	H.eq(started.kind, "recipe")
	H.eq(started.finishAt, 1010)

	t.env.advance(9.9)
	t.env.tick()
	H.eq(lastPush(t, 1, "RaidProgress").state, "started", "progress bar not done yet")
	t.env.advance(0.1)
	t.env.tick()
	local done = lastPush(t, 1, "RaidProgress")
	H.eq(done.state, "completed")
	H.eq(done.outcome, "succeeded")
	H.eq(done.reward.kind, "recipe")
	H.eq(done.reward.targetId, "custard")
	H.eq(done.reward.quantity, 1)
	H.eq(done.reward.expiresAt, t.env.unix + 1800)
	H.eq(H.profile(t, 1).recipes.temporaryById.custard.expiresAt, t.env.unix + 1800)
	H.truthy(H.profile(t, 2).recipes.permanentById.custard, "victim keeps permanent recipe")
	local events = t.ctx.publishedNamed("RaidSucceeded")
	H.eq(#events, 1)
	H.eq(events[1].kind, "recipe")
	H.eq(events[1].quantity, 1)
	H.eq(#t.ctx.pushesFor(2, "RaidProgress"), 0, "victim never sees RaidProgress")
end)

test("recipe raid again refreshes expiry; permanent owner → ALREADY_OWNED", function()
	local t, a = arena()
	H.ok(H.call(t, a, "Raid.Start", { plotId = "plot_2", kind = "recipe", targetId = "custard" }))
	t.env.advance(10)
	t.env.tick()
	local first = H.profile(t, 1).recipes.temporaryById.custard.expiresAt
	t.env.advance(100)
	H.ok(H.call(t, a, "Raid.Start", { plotId = "plot_2", kind = "recipe", targetId = "custard" }))
	t.env.advance(10)
	t.env.tick()
	local second = H.profile(t, 1).recipes.temporaryById.custard.expiresAt
	H.eq(second, first + 110, "expiry refreshed")
	-- 영구 보유 레시피는 Inspect에서 빠지고 Start는 거절
	local inspect = H.ok(H.call(t, a, "Raid.Inspect", { plotId = "plot_2", kind = "recipe" }))
	H.eq(#inspect.targets, 1, "custard only (red_bean owned by attacker)")
	H.eq(inspect.targets[1].id, "custard")
	t.env.advance(100)
	local d = H.err(H.call(t, a, "Raid.Start", { plotId = "plot_2", kind = "recipe", targetId = "red_bean" }), "FORBIDDEN")
	H.eq(d.reasonCode, "ALREADY_OWNED")
end)

test("recipe steal duration follows the V4 tier table", function()
	local t, a = arena()
	H.profile(t, 2).recipes.permanentById.golden = { level = 1 }
	H.ok(H.call(t, a, "Raid.Start", { plotId = "plot_2", kind = "recipe", targetId = "golden" }))
	t.env.advance(10)
	t.env.tick()
	H.eq(lastPush(t, 1, "RaidProgress").reward.expiresAt, t.env.unix + 300, "mythic = 5 min")
end)

test("start validation: own plot, empty plot, offline, loading, distance, protection", function()
	local t, a = arena()
	local function reason(payload, code)
		return H.err(H.call(t, a, "Raid.Start", payload), code).reasonCode
	end
	H.eq(reason({ plotId = "plot_1", kind = "recipe", targetId = "custard" }, "FORBIDDEN"), "OWN_PLOT")
	t.ctx.addPlot("plot_3", nil)
	H.eq(reason({ plotId = "plot_3", kind = "recipe", targetId = "custard" }, "UNAVAILABLE"), "PLOT_EMPTY")
	H.err(H.call(t, a, "Raid.Start", { plotId = "plot_x", kind = "recipe", targetId = "custard" }), "UNAVAILABLE")
	H.err(H.call(t, a, "Raid.Start", { plotId = "plot_2", kind = "weird", targetId = "custard" }), "BAD_REQUEST")
	t.env.positions[1] = Fakes.vec(15, 0, 0)
	H.eq(reason({ plotId = "plot_2", kind = "recipe", targetId = "custard" }, "FORBIDDEN"), "TOO_FAR")
	t.env.positions[1] = Fakes.vec(0, 0, 0)
	t.G.cfg.raid.protectedBelowLevel = 3
	H.profile(t, 2).progression.level = 2
	H.eq(reason({ plotId = "plot_2", kind = "recipe", targetId = "custard" }, "FORBIDDEN"), "PROTECTED")
	H.profile(t, 2).progression.level = 5
	local saved = t.ctx._profiles[2]
	t.ctx._profiles[2] = nil
	H.eq(reason({ plotId = "plot_2", kind = "recipe", targetId = "custard" }, "UNAVAILABLE"), "OWNER_LOADING")
	t.ctx._profiles[2] = saved
	t.env.players[2] = nil
	H.eq(reason({ plotId = "plot_2", kind = "recipe", targetId = "custard" }, "UNAVAILABLE"), "OWNER_OFFLINE")
	H.eq(H.countKeys(H.profile(t, 1).growth and H.profile(t, 1).growth.raidCooldowns), 0, "no cooldown written on rejects")
end)

test("cancel: no reward; cancel after confirm → CONFLICT; other user → FORBIDDEN", function()
	local t, a = arena()
	local p3 = t.ctx.addPlayer(3)
	local data = H.ok(H.call(t, a, "Raid.Start", { plotId = "plot_2", kind = "recipe", targetId = "custard" }))
	H.err(H.call(t, p3, "Raid.Cancel", { raidId = data.raidId }), "FORBIDDEN")
	H.ok(H.call(t, a, "Raid.Cancel", { raidId = data.raidId }))
	H.eq(lastPush(t, 1, "RaidProgress").state, "cancelled")
	t.env.advance(20)
	t.env.tick()
	H.eq(H.profile(t, 1).recipes.temporaryById.custard, nil, "no reward after cancel")
	H.err(H.call(t, a, "Raid.Cancel", { raidId = data.raidId }), "CONFLICT", "already terminal")
	H.err(H.call(t, a, "Raid.Cancel", { raidId = "unknown" }), "BAD_REQUEST")
end)

test("failed roll → ok outcome failed, nothing granted", function()
	local t, a = arena()
	t.env.randoms = { 0.9, 0.99 }
	H.ok(H.call(t, a, "Raid.Start", { plotId = "plot_2", kind = "recipe", targetId = "custard" }))
	t.env.advance(10)
	t.env.tick()
	local done = lastPush(t, 1, "RaidProgress")
	H.eq(done.state, "completed")
	H.eq(done.outcome, "failed")
	H.eq(done.reasonCode, "ROLL_FAILED")
	H.eq(done.reward, nil)
	H.eq(H.profile(t, 1).recipes.temporaryById.custard, nil)
	H.eq(#t.ctx.publishedNamed("RaidSucceeded"), 0)
end)

test("plot reassigned / victim leaves / attacker dies / walks away → cancelled, no reward", function()
	local cases = {
		{
			reason = "PLOT_REASSIGNED",
			act = function(t)
				t.ctx.plots.plot_2.assignmentId = "assign-new"
			end,
		},
		{
			reason = "VICTIM_LEFT",
			act = function(t)
				t.ctx.removePlayer(2)
			end,
		},
		{
			reason = "DIED",
			act = function(t)
				t.env.alive[1] = false
			end,
		},
		{
			reason = "TOO_FAR",
			act = function(t)
				t.env.positions[1] = Fakes.vec(25, 0, 0)
			end,
		},
	}
	for _, case in cases do
		local t, a = arena()
		H.ok(H.call(t, a, "Raid.Start", { plotId = "plot_2", kind = "recipe", targetId = "custard" }))
		t.env.advance(5)
		case.act(t)
		t.env.tick()
		local last = lastPush(t, 1, "RaidProgress")
		H.eq(last.state, "cancelled", case.reason)
		H.eq(last.reasonCode, case.reason)
		t.env.advance(10)
		t.env.tick()
		H.eq(lastPush(t, 1, "RaidProgress").state, "cancelled", "stays cancelled " .. case.reason)
		H.eq(H.profile(t, 1).recipes.temporaryById.custard, nil, "no reward " .. case.reason)
	end
end)

test("reassignment exactly at completion is rechecked before reward", function()
	local t, a = arena()
	H.ok(H.call(t, a, "Raid.Start", { plotId = "plot_2", kind = "recipe", targetId = "custard" }))
	t.env.advance(10)
	-- tick 중 continuity 통과 직후를 흉내: resolve 직전에 재배정
	local G = t.G
	local raid
	for _, r in G.raids.byId do
		raid = r
	end
	raid.state = "resolving"
	t.ctx.plots.plot_2.assignmentId = "assign-new"
	t.require("Raids").resolve(G, raid)
	H.eq(lastPush(t, 1, "RaidProgress").reasonCode, "PLOT_REASSIGNED")
	H.eq(H.profile(t, 1).recipes.temporaryById.custard, nil)
end)

test("one raid per attacker and per victim; attacker cooldown; victim hit cap", function()
	local t, a = arena()
	local p3 = t.ctx.addPlayer(3)
	H.ok(H.call(t, a, "Raid.Start", { plotId = "plot_2", kind = "recipe", targetId = "custard" }))
	H.eq(H.err(H.call(t, a, "Raid.Start", { plotId = "plot_2", kind = "material", targetId = "flour" }), "CONFLICT").reasonCode, "ALREADY_RAIDING")
	H.eq(H.err(H.call(t, p3, "Raid.Start", { plotId = "plot_2", kind = "recipe", targetId = "custard" }), "CONFLICT").reasonCode, "TARGET_BUSY")
	t.env.advance(10)
	t.env.tick()
	H.eq(H.err(H.call(t, a, "Raid.Start", { plotId = "plot_2", kind = "material", targetId = "flour" }), "COOLDOWN").reasonCode, "ATTACKER_COOLDOWN")
	H.eq(H.err(H.call(t, p3, "Raid.Start", { plotId = "plot_2", kind = "material", targetId = "flour" }), "COOLDOWN").reasonCode, "VICTIM_COOLDOWN")
	t.G.cfg.raid.victimHitCap = 1
	t.env.advance(100)
	H.eq(H.err(H.call(t, p3, "Raid.Start", { plotId = "plot_2", kind = "material", targetId = "flour" }), "COOLDOWN").reasonCode, "VICTIM_HIT_CAP")
	t.env.advance(600)
	H.ok(H.call(t, p3, "Raid.Start", { plotId = "plot_2", kind = "material", targetId = "flour" }), "window expired")
end)

test("material raid: applied via transferMaterials, protected stock, mastery, events", function()
	local t, a = arena()
	local inspect = H.ok(H.call(t, a, "Raid.Inspect", { plotId = "plot_2", kind = "material" }))
	H.eq(#inspect.targets, 2)
	H.profile(t, 2).inventory.materialsById.red_bean_paste = 5 -- 보호량과 같음 → 대상 아님
	inspect = H.ok(H.call(t, a, "Raid.Inspect", { plotId = "plot_2", kind = "material" }))
	H.eq(#inspect.targets, 1)
	H.eq(inspect.targets[1].id, "flour")
	H.eq(inspect.targets[1].quantity, nil, "no stock amounts exposed")
	H.err(H.call(t, a, "Raid.Start", { plotId = "plot_2", kind = "material", targetId = "red_bean_paste" }), "NOT_ENOUGH")

	t.env.randoms = { 0.9, 0.5 }
	local data = H.ok(H.call(t, a, "Raid.Start", { plotId = "plot_2", kind = "material", targetId = "flour" }))
	H.eq(data.finishAt, 1008)
	t.env.advance(8)
	t.env.tick()
	local _, list = lastPush(t, 1, "RaidProgress")
	H.eq(list[#list - 1].state, "pending")
	local done = list[#list]
	H.eq(done.state, "completed")
	H.eq(done.outcome, "succeeded")
	H.eq(done.reward.kind, "material")
	H.eq(done.reward.quantity, 10)
	H.eq(done.reward.expiresAt, nil, "expiresAt only for recipes")
	H.eq(H.profile(t, 2).inventory.materialsById.flour, 40)
	H.eq(H.profile(t, 1).inventory.materialsById.flour, 60)
	H.eq(#t.ctx.transferCalls, 1)
	H.eq(t.ctx.transferCalls[1].minRemaining, 5)
	H.eq(H.profile(t, 1).growth.pendingRaidTransfer, nil, "marker cleared")
	H.eq(H.profile(t, 1).growth.raidMasteryById.flour, 1)
	local events = t.ctx.publishedNamed("RaidSucceeded")
	H.eq(#events, 1)
	H.eq(events[1].quantity, 10)
	H.eq(events[1].targetId, "flour")
end)

test("material raid: victim spends stock concurrently → A clips amount / rejects", function()
	local t, a = arena()
	H.ok(H.call(t, a, "Raid.Start", { plotId = "plot_2", kind = "material", targetId = "flour" }))
	H.profile(t, 2).inventory.materialsById.flour = 8 -- 생산으로 소모
	t.env.advance(8)
	t.env.tick()
	H.eq(lastPush(t, 1, "RaidProgress").reward.quantity, 3)
	H.eq(H.profile(t, 2).inventory.materialsById.flour, 5, "protected stock intact")

	local t2, a2 = arena()
	H.ok(H.call(t2, a2, "Raid.Start", { plotId = "plot_2", kind = "material", targetId = "flour" }))
	H.profile(t2, 2).inventory.materialsById.flour = 5
	t2.env.advance(8)
	t2.env.tick()
	local last = lastPush(t2, 1, "RaidProgress")
	H.eq(last.outcome, "failed")
	H.eq(last.reasonCode, "NOT_ENOUGH")
	H.eq(H.profile(t2, 1).growth.pendingRaidTransfer, nil)
	H.eq(#t2.ctx.publishedNamed("RaidSucceeded"), 0)
end)

test("material raid: pending → applied with the same transferId, single application, cancel blocked", function()
	local t, a = arena()
	t.ctx.transferScript = function(_tid)
		if #t.ctx.transferCalls <= 3 then
			return "pending"
		end
		return nil
	end
	local data = H.ok(H.call(t, a, "Raid.Start", { plotId = "plot_2", kind = "material", targetId = "flour" }))
	t.env.advance(8)
	t.env.tick()
	local last = lastPush(t, 1, "RaidProgress")
	H.eq(last.state, "pending")
	H.eq(last.reasonCode, "TRANSFER_PENDING")
	H.truthy(H.profile(t, 1).growth.pendingRaidTransfer, "marker persisted")
	H.err(H.call(t, a, "Raid.Cancel", { raidId = data.raidId }), "CONFLICT")
	t.env.advance(2)
	t.env.tick()
	last = lastPush(t, 1, "RaidProgress")
	H.eq(last.state, "completed")
	H.eq(last.outcome, "succeeded")
	H.eq(#t.ctx.transferCalls, 4)
	for _, call in t.ctx.transferCalls do
		H.eq(call.transferId, t.ctx.transferCalls[1].transferId, "same transferId on every retry")
		H.eq(call.amount, 10, "same amount (no re-roll)")
	end
	H.eq(H.profile(t, 2).inventory.materialsById.flour, 40, "applied once")
	H.eq(#t.ctx.publishedNamed("RaidSucceeded"), 1)
	t.env.advance(5)
	t.env.tick()
	H.eq(#t.ctx.transferCalls, 4, "no further transfer calls")
end)

test("recovery after restart: marker resolved with same transferId, event once", function()
	local t = arena()
	local g = { pendingRaidTransfer = {
		transferId = "raidxfer:old",
		raidId = "old",
		fromUserId = 2,
		toUserId = 1,
		materialId = "flour",
		amount = 7,
		minRemaining = 5,
	} }
	H.profile(t, 1).growth = g
	-- A가 종료 전 이미 적용해 둔 상태
	t.ctx.transfers["raidxfer:old"] = { state = "applied", result = { materialId = "flour", quantity = 7 } }
	t.ctx.publish("ProfileReady", { eventId = "ready-1", userId = 1 })
	t.ctx.flush()
	H.eq(#t.ctx.transferCalls, 1)
	H.eq(t.ctx.transferCalls[1].transferId, "raidxfer:old")
	H.eq(H.profile(t, 1).growth.pendingRaidTransfer, nil)
	H.eq(H.profile(t, 1).growth.raidMasteryById.flour, 1)
	H.eq(H.profile(t, 2).inventory.materialsById.flour, 50, "no second debit")
	t.ctx.publish("ProfileReady", { eventId = "ready-2", userId = 1 })
	t.ctx.flush()
	H.eq(#t.ctx.transferCalls, 1, "nothing left to recover")
	H.eq(#t.ctx.publishedNamed("RaidSucceeded"), 1)
	-- 진행 중 표식이 있으면 새 약탈 시작 불가
	H.profile(t, 1).growth.pendingRaidTransfer = { transferId = "x", raidId = "x", fromUserId = 2, toUserId = 1, materialId = "flour", amount = 1, minRemaining = 5 }
	t.ctx.transferScript = function()
		return "pending"
	end
	t.env.advance(1000)
	H.err(H.call(t, t.env.players[1], "Raid.Start", { plotId = "plot_2", kind = "material", targetId = "flour" }), "CONFLICT")
end)

test("security + guard defense: time, success, quantity; alert only to victim", function()
	local t, a = arena()
	local vg = H.profile(t, 2)
	vg.growth = {
		securityLevel = 6,
		workersByUid = { g1 = { workerId = "guard_legendary", rarityId = "legendary", level = 1 } },
		equippedBySlot = { worker_1 = "g1" },
	}
	H.profile(t, 2).inventory.materialsById.flour = 100
	t.env.randoms = { 0.5 }
	local data = H.ok(H.call(t, a, "Raid.Start", { plotId = "plot_2", kind = "material", targetId = "flour" }))
	H.near(data.finishAt, 1000 + 8 + 10 + 6, "base + advanced security + legendary guard")
	local raid = t.G.raids.byId[data.raidId]
	H.near(raid.successChance, 0.85 - 0.20 - 0.08)
	H.eq(raid.quantity, 5, "10 * (1 - 0.42)")
	local alerts = t.ctx.pushesFor(2, "RaidAlert")
	H.eq(#alerts, 1)
	H.eq(alerts[1].raidId, data.raidId)
	H.eq(alerts[1].plotId, "plot_2")
	H.eq(alerts[1].kind, "material")
	H.eq(#t.ctx.pushesFor(1, "RaidAlert"), 0)
	H.eq(#t.ctx.pushesFor(3, "RaidAlert"), 0)
end)

test("six time reductions individually, combined, capped, frozen at start, recipe unaffected", function()
	local t, a = arena()
	local RaidMath = t.require("RaidMath")
	local G = t.G
	local now = t.env.unix
	local function attackerWith(growth)
		local p = Fakes.profile(1)
		p.growth = growth
		return p
	end
	local function only(growth, key, expected)
		local r = RaidMath.reductions(G, attackerWith(growth), "flour", now)
		for k, v in r do
			if k == key then
				H.near(v, expected, key)
			else
				H.near(v, 0, key .. " isolates " .. k)
			end
		end
	end
	only({ raidUpgrades = { dexterity = 5 } }, "dexterity", 0.10)
	only({ raidUpgrades = { tool_basic = 1 }, raidEquippedBySlot = { tool = "tool_basic" } }, "tool", 0.06)
	only({ raidUpgrades = { tool_basic = 1 } }, "dexterity", 0) -- 보유만, 미장착 → 0
	only({ workersByUid = { c = { workerId = "collector_common", rarityId = "common", level = 1 } }, equippedBySlot = { worker_1 = "c" } }, "collector", 0.03)
	only({ raidMasteryById = { flour = 3 } }, "mastery", 0.03)
	only({ raidMasteryById = { custard = 50 } }, "mastery", 0) -- 다른 재료 숙련은 무관
	only({ raidUpgrades = { focus_collect = 1 }, raidCooldowns = { skillActiveUntil = now + 10 } }, "skill", 0.12)
	only({ raidUpgrades = { focus_collect = 1 }, raidCooldowns = { skillActiveUntil = now } }, "skill", 0) -- 만료
	only({ raidCooldowns = { skillActiveUntil = now + 10 } }, "skill", 0) -- 미해금
	only({ raidUpgrades = { gloves_basic = 1 }, raidEquippedBySlot = { gloves = "gloves_basic" } }, "gloves", 0.05)

	local all = {
		raidUpgrades = { dexterity = 5, tool_basic = 1, gloves_basic = 1, focus_collect = 1 },
		raidEquippedBySlot = { tool = "tool_basic", gloves = "gloves_basic" },
		workersByUid = { c = { workerId = "collector_common", rarityId = "common", level = 1 } },
		equippedBySlot = { worker_1 = "c" },
		raidMasteryById = { flour = 3 },
	}
	H.profile(t, 1).growth = Fakes.deepCopy(all)
	H.ok(H.call(t, a, "Raid.ActivateSkill", {}))
	H.err(H.call(t, a, "Raid.ActivateSkill", {}), "COOLDOWN")
	local data = H.ok(H.call(t, a, "Raid.Start", { plotId = "plot_2", kind = "material", targetId = "flour" }))
	H.near(data.finishAt, 1000 + 8 * (1 - 0.39), "all six combined")
	-- 진행 중 장비 해제해도 판정 고정
	H.ok(H.call(t, a, "Raid.Equip", { slotId = "gloves", itemId = "none" }))
	H.near(t.G.raids.byId[data.raidId].finishAt, 1000 + 8 * 0.61, "frozen")
	H.near(t.G.raids.byId[data.raidId].successChance, 0.85, "reduction never touches success")
	H.eq(t.G.raids.byId[data.raidId].quantity, 10, "reduction never touches quantity")

	local maxed = attackerWith({
		raidUpgrades = { dexterity = 10, tool_pro = 5, gloves_pro = 5, focus_collect = 5 },
		raidEquippedBySlot = { tool = "tool_pro", gloves = "gloves_pro" },
		workersByUid = { c = { workerId = "collector_legendary", rarityId = "legendary", level = 1 } },
		equippedBySlot = { worker_1 = "c" },
		raidMasteryById = { flour = 100 },
		raidCooldowns = { skillActiveUntil = now + 10 },
	})
	local total = RaidMath.totalReduction(G, RaidMath.reductions(G, maxed, "flour", now))
	H.near(total, 0.6, "cap")
	local defense = RaidMath.defense(G, H.profile(t, 2))
	H.near(RaidMath.duration(G, "material", defense, total), 3.2)
	G.cfg.raid.material.baseSeconds = 5
	H.near(RaidMath.duration(G, "material", defense, total), 3, "min seconds")
	H.near(RaidMath.duration(G, "recipe", defense, total), 10, "recipe raid ignores reductions")
end)

test("security / raid upgrades / equip handlers", function()
	local t, a = arena()
	H.profile(t, 1).wallet.money = 1000000
	local s = H.ok(H.call(t, a, "Security.Upgrade", {}))
	H.eq(s.newLevel, 2)
	H.eq(H.profile(t, 1).wallet.money, 1000000 - 2000)
	for _ = 3, 6 do
		H.ok(H.call(t, a, "Security.Upgrade", {}))
	end
	H.err(H.call(t, a, "Security.Upgrade", {}), "UNAVAILABLE", "max 6")

	local u = H.ok(H.call(t, a, "Raid.Upgrade", { upgradeId = "dexterity" }))
	H.eq(u.newLevel, 1)
	H.eq(u.paidAmount, 800)
	H.err(H.call(t, a, "Raid.Upgrade", { upgradeId = "nope" }), "BAD_REQUEST")
	H.err(H.call(t, a, "Raid.Equip", { slotId = "tool", itemId = "tool_basic" }), "FORBIDDEN", "not owned")
	H.err(H.call(t, a, "Raid.Equip", { slotId = "gloves", itemId = "tool_basic" }), "BAD_REQUEST", "wrong slot")
	H.err(H.call(t, a, "Raid.Equip", { slotId = "hat", itemId = "none" }), "BAD_REQUEST", "unknown slot")
	H.err(H.call(t, a, "Raid.Equip", { slotId = "tool", itemId = "" }), "BAD_REQUEST", "empty id rejected like the router")
	H.ok(H.call(t, a, "Raid.Upgrade", { upgradeId = "tool_basic" }))
	H.ok(H.call(t, a, "Raid.Equip", { slotId = "tool", itemId = "tool_basic" }))
	H.eq(H.profile(t, 1).growth.raidEquippedBySlot.tool, "tool_basic")
	H.ok(H.call(t, a, "Raid.Equip", { slotId = "tool", itemId = "none" }))
	H.eq(H.profile(t, 1).growth.raidEquippedBySlot.tool, nil)
	-- 집중 수집 스킬: 돈으로 해금해야 발동
	H.err(H.call(t, a, "Raid.ActivateSkill", {}), "FORBIDDEN", "skill locked")
	H.ok(H.call(t, a, "Raid.Upgrade", { upgradeId = "focus_collect" }))
	local skill = H.ok(H.call(t, a, "Raid.ActivateSkill", {}))
	H.eq(skill.activeUntil, t.env.unix + 60)
	local catalog = t.ctx.catalog(1)
	local tool
	for _, up in catalog.raidUpgrades do
		if up.id == "tool_basic" then
			tool = up
		end
	end
	H.eq(tool.slotId, "tool", "C UI reads slotId")
	H.profile(t, 1).wallet.money = 0
	H.err(H.call(t, a, "Raid.Upgrade", { upgradeId = "dexterity" }), "NOT_ENOUGH")
	H.eq(H.profile(t, 1).growth.raidUpgrades.dexterity, 1, "unchanged on failure")
end)

test("ProfileClosing of attacker cancels raid; catalog never leaks victim data", function()
	local t, a = arena()
	H.ok(H.call(t, a, "Raid.Start", { plotId = "plot_2", kind = "recipe", targetId = "custard" }))
	local raid
	for _, r in t.G.raids.byId do
		raid = r
	end
	t.ctx.growth.onProfileClosing(1)
	H.eq(raid.state, "cancelled")
	t.ctx.growth.onProfileClosing(1) -- 멱등
	H.eq(t.G.raids.byAttacker[1], nil)
	H.eq(t.G.raids.byVictim[2], nil)
end)

test("paid material mastery requires material-specific progress", function()
	local t = H.setup()
	local p = t.ctx.addPlayer(1)
	H.err(H.call(t, p, "Raid.UpgradeMastery", { materialId = "flour" }), "LEVEL_REQUIRED")
	H.profile(t, 1).growth = { raidMasteryById = { flour = 3 } }
	local out = H.ok(H.call(t, p, "Raid.UpgradeMastery", { materialId = "flour" }))
	H.eq(out.level, 1)
	H.eq(H.profile(t, 1).wallet.money, 99550)
	H.eq(H.profile(t, 1).growth.raidMasteryUpgradeById.flour, 1)
	H.err(H.call(t, p, "Raid.UpgradeMastery", { materialId = "flour" }), "LEVEL_REQUIRED")
end)

return tests
