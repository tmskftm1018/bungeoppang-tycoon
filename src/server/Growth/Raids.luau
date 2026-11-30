-- 레시피·재료 약탈, 보안, 약탈 장비/스킬
-- 진행 중 약탈은 세션 메모리. 재료 이체 대기(pending)는 공격자 프로필에 표식을 남겨 재접속 시 같은 transferId로 확인한다.
local Util = require(script.Parent.Util)
local RaidMath = require(script.Parent.RaidMath)
local Quests = require(script.Parent.Quests)

local Raids = {}

local KINDS = { recipe = true, material = true }
local FINISHED_KEEP_SECONDS = 120

function Raids.newState()
	return {
		byId = {}, -- raidId -> raid
		byAttacker = {}, -- userId -> raid | "reserving"
		byVictim = {}, -- userId -> raid | "reserving"
		victimState = {}, -- userId -> { defendUntil, hits = { unix } } (세션 메모리)
		recovering = {}, -- transferId -> true
	}
end

---------------------------------------------------------------------------
-- 내부 도우미
---------------------------------------------------------------------------

local function publicState(raid): string
	if raid.state == "resolving" then
		return "started"
	end
	return raid.state
end

local function pushProgress(G, raid, extra)
	local player = G.env.getPlayer(raid.attackerUserId)
	if player == nil then
		return
	end
	local data = {
		raidId = raid.raidId,
		plotId = raid.plotId,
		kind = raid.kind,
		finishAt = raid.finishAt,
		state = publicState(raid),
	}
	if extra then
		for key, value in extra do
			data[key] = value
		end
	end
	G.ctx.push(player, G.cfg.topics.raidProgress, data)
end

local function release(G, raid)
	local R = G.raids
	if R.byAttacker[raid.attackerUserId] == raid then
		R.byAttacker[raid.attackerUserId] = nil
	end
	if R.byVictim[raid.victimUserId] == raid then
		R.byVictim[raid.victimUserId] = nil
	end
	raid.finishedAt = G.env.serverNow()
end

local function cancelRaid(G, raid, reasonCode: string)
	raid.state = "cancelled"
	release(G, raid)
	pushProgress(G, raid, { reasonCode = reasonCode })
end

local function completeRaid(G, raid, outcome: string, extra)
	raid.state = "completed"
	release(G, raid)
	local data = { outcome = outcome }
	if extra then
		for key, value in extra do
			data[key] = value
		end
	end
	pushProgress(G, raid, data)
end

local function victimEntry(G, victimId: number)
	local entry = G.raids.victimState[victimId]
	if entry == nil then
		entry = { defendUntil = 0, hits = {} }
		G.raids.victimState[victimId] = entry
	end
	local now = G.env.unixNow()
	for i = #entry.hits, 1, -1 do
		if entry.hits[i] <= now - G.cfg.raid.victimHitWindow then
			table.remove(entry.hits, i)
		end
	end
	return entry
end

local function recordVictimHit(G, victimId: number)
	local entry = victimEntry(G, victimId)
	local now = G.env.unixNow()
	table.insert(entry.hits, now)
	entry.defendUntil = now + G.cfg.raid.victimCooldown
end

-- 진행 중 연속성 검사. 문제 있으면 reasonCode.
local function continuity(G, raid): string?
	local env = G.env
	local attacker = env.getPlayer(raid.attackerUserId)
	if attacker == nil then
		return "ATTACKER_LEFT"
	end
	if env.getPlayer(raid.victimUserId) == nil then
		return "VICTIM_LEFT"
	end
	local plot = G.ctx.world.getPlotById(raid.plotId)
	if plot == nil or plot.ownerUserId ~= raid.victimUserId or plot.assignmentId ~= raid.assignmentId then
		return "PLOT_REASSIGNED"
	end
	if not env.isAlive(attacker) then
		return "DIED"
	end
	local position = env.getPosition(attacker)
	local anchor = raid.kind == "recipe" and plot.recipeAnchor or plot.materialAnchor
	if position == nil or anchor == nil or env.distance(position, anchor) > G.cfg.raid.leashDistance then
		return "TOO_FAR"
	end
	return nil
end

-- 시작/조회 공통 검증: 배정·소유자·온라인·거리·보호
local function locate(G, player, plotId, kind)
	local ctx, env, cfg = G.ctx, G.env, G.cfg
	if not Util.isId(plotId) or not KINDS[kind] then
		return nil, "BAD_REQUEST", nil
	end
	local attackerId = player.UserId
	local attackerProfile = ctx.data.read(attackerId)
	if attackerProfile == nil then
		return nil, "NOT_READY", nil
	end
	local plot = ctx.world.getPlotById(plotId)
	if plot == nil or plot.ownerUserId == nil then
		return nil, "UNAVAILABLE", "PLOT_EMPTY"
	end
	local victimId = plot.ownerUserId
	if victimId == attackerId then
		return nil, "FORBIDDEN", "OWN_PLOT"
	end
	local victimPlayer = env.getPlayer(victimId)
	if victimPlayer == nil then
		return nil, "UNAVAILABLE", "OWNER_OFFLINE"
	end
	local victimProfile = ctx.data.read(victimId)
	if victimProfile == nil then
		return nil, "UNAVAILABLE", "OWNER_LOADING"
	end
	if not env.isAlive(player) then
		return nil, "FORBIDDEN", "DEAD"
	end
	local anchor = kind == "recipe" and plot.recipeAnchor or plot.materialAnchor
	local position = env.getPosition(player)
	if anchor == nil or position == nil or env.distance(position, anchor) > cfg.raid.maxStartDistance then
		return nil, "FORBIDDEN", "TOO_FAR"
	end
	local victimLevel = (victimProfile.progression and victimProfile.progression.level) or 1
	if victimLevel < cfg.raid.protectedBelowLevel then
		return nil, "FORBIDDEN", "PROTECTED"
	end
	return {
		attackerId = attackerId,
		attackerProfile = attackerProfile,
		victimId = victimId,
		victimPlayer = victimPlayer,
		victimProfile = victimProfile,
		plot = plot,
	}, nil, nil
end

local function stealableMaterial(G, victimProfile, materialId: string): (number, number)
	local def = G.ctx.economy.getMaterial(materialId)
	if def == nil then
		return 0, 0
	end
	local minRemaining = def.minRaidRemaining or 0
	local have = (victimProfile.inventory and victimProfile.inventory.materialsById and victimProfile.inventory.materialsById[materialId]) or 0
	return math.max(0, have - minRemaining), minRemaining
end

local function attackerSpace(G, attackerProfile, materialId: string): number
	local limit = Util.limits(G, attackerProfile).materialPerId
	local have = (attackerProfile.inventory and attackerProfile.inventory.materialsById and attackerProfile.inventory.materialsById[materialId]) or 0
	return math.max(0, limit - have)
end

local function ownsPermanent(profile, recipeId: string): boolean
	return profile.recipes ~= nil and profile.recipes.permanentById ~= nil and profile.recipes.permanentById[recipeId] ~= nil
end

---------------------------------------------------------------------------
-- Raid.Inspect {plotId, kind} → {targets = [{id, labelKey}]}
---------------------------------------------------------------------------
function Raids.inspect(G, player, payload)
	local info, err, reasonCode = locate(G, player, payload.plotId, payload.kind)
	if info == nil then
		return false, reasonCode and { reasonCode = reasonCode } or nil, err
	end
	local targets = {}
	if payload.kind == "recipe" then
		local permanent = (info.victimProfile.recipes and info.victimProfile.recipes.permanentById) or {}
		for _, recipeId in Util.sortedKeys(permanent) do
			local def = G.ctx.economy.getRecipe(recipeId)
			if def and not ownsPermanent(info.attackerProfile, recipeId) then
				table.insert(targets, { id = recipeId, labelKey = def.labelKey or ("recipe." .. recipeId) })
			end
		end
	else
		local materials = (info.victimProfile.inventory and info.victimProfile.inventory.materialsById) or {}
		for _, materialId in Util.sortedKeys(materials) do
			local def = G.ctx.economy.getMaterial(materialId)
			if def and stealableMaterial(G, info.victimProfile, materialId) > 0 then
				table.insert(targets, { id = materialId, labelKey = def.labelKey or ("material." .. materialId) })
			end
		end
	end
	return true, { targets = targets }, nil
end

---------------------------------------------------------------------------
-- Raid.Start {plotId, kind, targetId}
---------------------------------------------------------------------------
function Raids.start(G, player, payload)
	local ctx, env, cfg = G.ctx, G.env, G.cfg
	local R = G.raids
	if not Util.isId(payload.targetId) then
		return false, nil, "BAD_REQUEST"
	end
	local attackerId = player.UserId
	if R.byAttacker[attackerId] ~= nil then
		return false, { reasonCode = "ALREADY_RAIDING" }, "CONFLICT"
	end

	local info, err, reasonCode = locate(G, player, payload.plotId, payload.kind)
	if info == nil then
		return false, reasonCode and { reasonCode = reasonCode } or nil, err
	end
	local victimId = info.victimId
	if R.byVictim[victimId] ~= nil then
		return false, { reasonCode = "TARGET_BUSY" }, "CONFLICT"
	end

	local unixNow = env.unixNow()
	local attackerGrowth = Util.growthView(info.attackerProfile)
	if attackerGrowth.raidCooldowns.attackUntil > unixNow then
		return false, { reasonCode = "ATTACKER_COOLDOWN", retryAt = attackerGrowth.raidCooldowns.attackUntil }, "COOLDOWN"
	end
	local victim = victimEntry(G, victimId)
	if victim.defendUntil > unixNow then
		return false, { reasonCode = "VICTIM_COOLDOWN" }, "COOLDOWN"
	end
	if #victim.hits >= cfg.raid.victimHitCap then
		return false, { reasonCode = "VICTIM_HIT_CAP" }, "COOLDOWN"
	end

	local kind, targetId = payload.kind, payload.targetId
	local defense = RaidMath.defense(G, info.victimProfile)
	local reductions, totalReduction = {}, 0
	local quantity, minRemaining = 1, 0
	if kind == "recipe" then
		if ctx.economy.getRecipe(targetId) == nil or not ownsPermanent(info.victimProfile, targetId) then
			return false, { reasonCode = "TARGET_UNAVAILABLE" }, "UNAVAILABLE"
		end
		if ownsPermanent(info.attackerProfile, targetId) then
			return false, { reasonCode = "ALREADY_OWNED" }, "FORBIDDEN"
		end
	else
		local stealable
		stealable, minRemaining = stealableMaterial(G, info.victimProfile, targetId)
		if ctx.economy.getMaterial(targetId) == nil then
			return false, { reasonCode = "TARGET_UNAVAILABLE" }, "UNAVAILABLE"
		end
		if stealable <= 0 then
			return false, { reasonCode = "PROTECTED_STOCK" }, "NOT_ENOUGH"
		end
		local space = attackerSpace(G, info.attackerProfile, targetId)
		if space <= 0 then
			return false, nil, "NO_SPACE"
		end
		reductions = RaidMath.reductions(G, info.attackerProfile, targetId, unixNow)
		totalReduction = RaidMath.totalReduction(G, reductions)
		quantity = RaidMath.quantity(G, defense, stealable, space)
	end
	local duration = RaidMath.duration(G, kind, defense, totalReduction)
	local successChance = RaidMath.successChance(G, kind, defense)

	-- 예약 후 공격자 쿨타임을 저장(재시작 스팸 방지, 세션 간 유지)
	R.byAttacker[attackerId] = "reserving"
	R.byVictim[victimId] = "reserving"
	local ok, result = ctx.data.mutate(attackerId, function(draft)
		local growth = Util.ensureGrowth(draft)
		if growth.raidCooldowns.attackUntil > unixNow then
			return false, "COOLDOWN"
		end
		if growth.pendingRaidTransfer ~= nil then
			return false, "CONFLICT"
		end
		growth.raidCooldowns.attackUntil = unixNow + math.ceil(duration) + cfg.raid.attackerCooldown
		return true, nil
	end)
	if not ok then
		R.byAttacker[attackerId] = nil
		R.byVictim[victimId] = nil
		return false, nil, Util.errorCode(result)
	end

	local now = env.serverNow()
	local raid = {
		raidId = env.newId(),
		attackerUserId = attackerId,
		victimUserId = victimId,
		plotId = info.plot.plotId,
		assignmentId = info.plot.assignmentId,
		kind = kind,
		targetId = targetId,
		startedAt = now,
		finishAt = now + duration,
		duration = duration,
		successChance = successChance,
		quantity = quantity,
		minRemaining = minRemaining,
		reductions = reductions,
		totalReduction = totalReduction,
		state = "started",
	}
	R.byId[raid.raidId] = raid
	R.byAttacker[attackerId] = raid
	R.byVictim[victimId] = raid

	-- 보안 경보: 피해자에게만
	if env.random() < defense.alertChance then
		ctx.push(info.victimPlayer, cfg.topics.raidAlert, { raidId = raid.raidId, plotId = raid.plotId, kind = kind })
	end
	pushProgress(G, raid, nil)
	return true, { raidId = raid.raidId, plotId = raid.plotId, kind = kind, finishAt = raid.finishAt, state = "started" }, nil
end

---------------------------------------------------------------------------
-- Raid.Cancel {raidId}
---------------------------------------------------------------------------
function Raids.cancel(G, player, payload)
	if not Util.isId(payload.raidId) then
		return false, nil, "BAD_REQUEST"
	end
	local raid = G.raids.byId[payload.raidId]
	if raid == nil then
		return false, nil, "BAD_REQUEST"
	end
	if raid.attackerUserId ~= player.UserId then
		return false, nil, "FORBIDDEN"
	end
	if raid.state ~= "started" then
		return false, { state = publicState(raid) }, "CONFLICT"
	end
	cancelRaid(G, raid, "USER")
	return true, { raidId = raid.raidId, state = "cancelled" }, nil
end

---------------------------------------------------------------------------
-- 확정
---------------------------------------------------------------------------

local function publishSucceeded(G, userId: number, eventId: string, kind: string, targetId: string, quantity: number)
	G.ctx.publish("RaidSucceeded", {
		eventId = eventId,
		userId = userId,
		kind = kind,
		targetId = targetId,
		quantity = quantity,
	})
end

local function resolveRecipe(G, raid)
	local recipeId = raid.targetId
	local recipeCfg = G.cfg.raid.recipe
	local def = G.ctx.economy.getRecipe(recipeId)
	local seconds = (def and recipeCfg.temporarySecondsByTier[def.tierId]) or recipeCfg.temporarySecondsDefault
	local expiresAt = G.env.unixNow() + seconds
	local ok, result = G.ctx.data.mutate(raid.attackerUserId, function(draft)
		draft.recipes = draft.recipes or {}
		draft.recipes.permanentById = draft.recipes.permanentById or {}
		draft.recipes.temporaryById = draft.recipes.temporaryById or {}
		if draft.recipes.permanentById[recipeId] ~= nil then
			return true, { alreadyOwned = true }
		end
		local existing = draft.recipes.temporaryById[recipeId]
		local newExpiresAt = math.max(expiresAt, (existing and existing.expiresAt) or 0)
		draft.recipes.temporaryById[recipeId] = { expiresAt = newExpiresAt }
		return true, { expiresAt = newExpiresAt }
	end)
	if not ok then
		completeRaid(G, raid, "failed", { reasonCode = Util.errorCode(result) })
		return
	end
	if result.alreadyOwned then
		completeRaid(G, raid, "failed", { reasonCode = "ALREADY_OWNED" })
		return
	end
	recordVictimHit(G, raid.victimUserId)
	publishSucceeded(G, raid.attackerUserId, "raid:" .. raid.raidId, "recipe", recipeId, 1)
	completeRaid(G, raid, "succeeded", {
		reward = { kind = "recipe", targetId = recipeId, quantity = 1, expiresAt = result.expiresAt },
	})
end

-- 이체 결과 확정(진행 중 약탈 또는 재접속 복구 공용). raid는 nil일 수 있다.
local function finalizeTransfer(G, pending, state: string, result, raid)
	local attackerId = pending.toUserId
	if state == "applied" then
		local quantity = (type(result) == "table" and result.quantity) or pending.amount
		local cleared = G.ctx.data.mutate(attackerId, function(draft)
			local growth = Util.ensureGrowth(draft)
			local marker = growth.pendingRaidTransfer
			if marker == nil or marker.transferId ~= pending.transferId then
				return false, "DUPLICATE" -- 이미 확정됨
			end
			growth.pendingRaidTransfer = nil
			growth.raidMasteryById[pending.materialId] = (growth.raidMasteryById[pending.materialId] or 0) + 1
			return true, nil
		end)
		if cleared then
			recordVictimHit(G, pending.fromUserId)
			-- eventId = transferId: 혹시 다시 발행돼도 퀘스트는 한 번만 센다
			publishSucceeded(G, attackerId, pending.transferId, "material", pending.materialId, quantity)
		end
		if raid then
			completeRaid(G, raid, "succeeded", {
				reward = { kind = "material", targetId = pending.materialId, quantity = quantity },
			})
		end
	else -- rejected
		G.ctx.data.mutate(attackerId, function(draft)
			local growth = Util.ensureGrowth(draft)
			if growth.pendingRaidTransfer == nil or growth.pendingRaidTransfer.transferId ~= pending.transferId then
				return false, "DUPLICATE"
			end
			growth.pendingRaidTransfer = nil
			return true, nil
		end)
		if raid then
			completeRaid(G, raid, "failed", { reasonCode = Util.errorCode(result, "UNAVAILABLE") })
		end
	end
end

-- 같은 transferId로만 재시도. 반환: 확정되면 true
local function tryTransfer(G, pending, raid): boolean
	local cfg = G.cfg
	for attempt = 1, cfg.raid.pendingMaxInlineRetries do
		local callOk, state, result = pcall(
			G.ctx.data.transferMaterials,
			pending.transferId,
			pending.fromUserId,
			pending.toUserId,
			pending.materialId,
			pending.amount,
			pending.minRemaining
		)
		if callOk and (state == "applied" or state == "rejected") then
			finalizeTransfer(G, pending, state, result, raid)
			return true
		end
		if not callOk then
			G.env.warn("transferMaterials error", state)
		end
		if attempt < cfg.raid.pendingMaxInlineRetries then
			G.env.wait(cfg.raid.pendingRetrySeconds)
		end
	end
	return false
end

local function resolveMaterial(G, raid)
	local pending = {
		transferId = "raidxfer:" .. raid.raidId,
		raidId = raid.raidId,
		fromUserId = raid.victimUserId,
		toUserId = raid.attackerUserId,
		materialId = raid.targetId,
		amount = raid.quantity,
		minRemaining = raid.minRemaining,
	}
	-- 이체 전에 표식 저장: 서버 종료 후에도 재추첨·두 번째 이체 없이 같은 ID로 확인
	local ok, result = G.ctx.data.mutate(raid.attackerUserId, function(draft)
		local growth = Util.ensureGrowth(draft)
		if growth.pendingRaidTransfer ~= nil then
			return false, "CONFLICT"
		end
		growth.pendingRaidTransfer = table.clone(pending)
		return true, nil
	end)
	if not ok then
		completeRaid(G, raid, "failed", { reasonCode = Util.errorCode(result) })
		return
	end
	raid.pending = pending
	raid.state = "pending"
	pushProgress(G, raid, nil)
	raid.inFlight = true
	local done = tryTransfer(G, pending, raid)
	raid.inFlight = false
	if not done then
		raid.nextRetryAt = G.env.serverNow() + G.cfg.raid.pendingRetrySeconds
		pushProgress(G, raid, { reasonCode = "TRANSFER_PENDING" })
	end
end

function Raids.resolve(G, raid)
	local reason = continuity(G, raid)
	if reason then
		cancelRaid(G, raid, reason)
		return
	end
	local victimProfile = G.ctx.data.read(raid.victimUserId)
	if victimProfile == nil then
		cancelRaid(G, raid, "VICTIM_LEFT")
		return
	end
	if raid.kind == "recipe" and not ownsPermanent(victimProfile, raid.targetId) then
		completeRaid(G, raid, "failed", { reasonCode = "TARGET_GONE" })
		return
	end
	-- 성공 판정: 약탈 1건당 한 번만 추첨
	local succeeded = G.env.random() < raid.successChance
	if not succeeded then
		completeRaid(G, raid, "failed", { reasonCode = "ROLL_FAILED" })
		return
	end
	if raid.kind == "recipe" then
		resolveRecipe(G, raid)
	else
		resolveMaterial(G, raid)
	end
end

---------------------------------------------------------------------------
-- 주기 처리
---------------------------------------------------------------------------
function Raids.tick(G)
	local now = G.env.serverNow()
	for raidId, raid in G.raids.byId do
		if raid.state == "started" then
			local reason = continuity(G, raid)
			if reason then
				cancelRaid(G, raid, reason)
			elseif now >= raid.finishAt then
				raid.state = "resolving" -- 이후 취소 요청은 CONFLICT
				G.env.spawn(Raids.resolve, G, raid)
			end
		elseif raid.state == "pending" then
			if not raid.inFlight and now >= (raid.nextRetryAt or 0) then
				raid.inFlight = true
				G.env.spawn(function()
					local done = tryTransfer(G, raid.pending, raid)
					raid.inFlight = false
					if not done then
						raid.nextRetryAt = G.env.serverNow() + G.cfg.raid.pendingRetrySeconds
					end
				end)
			end
		elseif raid.finishedAt and now - raid.finishedAt > FINISHED_KEEP_SECONDS then
			G.raids.byId[raidId] = nil
		end
	end
end

-- 재접속 시: 남아 있는 이체 표식을 같은 transferId로 확인
function Raids.recover(G, userId: number)
	local profile = G.ctx.data.read(userId)
	local marker = profile and profile.growth and profile.growth.pendingRaidTransfer
	if marker == nil or G.raids.recovering[marker.transferId] then
		return
	end
	local active = G.raids.byId[marker.raidId]
	if active and active.state == "pending" then
		return -- 이 서버에서 진행 중인 약탈이 처리한다
	end
	G.raids.recovering[marker.transferId] = true
	G.env.spawn(function()
		local pending = table.clone(marker)
		while G.ctx.data.read(userId) ~= nil do
			if tryTransfer(G, pending, nil) then
				break
			end
			G.env.wait(G.cfg.raid.pendingRetrySeconds)
		end
		G.raids.recovering[marker.transferId] = nil
	end)
end

-- 퇴장 정리(동기): 공격자/피해자 쪽 진행 중 약탈 취소. 확정 절차(pending)는 유지.
function Raids.onProfileClosing(G, userId: number)
	for _, raid in G.raids.byId do
		if raid.state == "started" and (raid.attackerUserId == userId or raid.victimUserId == userId) then
			cancelRaid(G, raid, raid.attackerUserId == userId and "ATTACKER_LEFT" or "VICTIM_LEFT")
		end
	end
	G.raids.victimState[userId] = nil
end

---------------------------------------------------------------------------
-- 보안·약탈 강화·장착·스킬
---------------------------------------------------------------------------
function Raids.securityUpgrade(G, player, _payload)
	local cfg = G.cfg
	local ok, result = G.ctx.data.mutate(player.UserId, function(draft)
		local growth = Util.ensureGrowth(draft)
		local nextLevel = growth.securityLevel + 1
		local def = cfg.securityLevels[nextLevel]
		if def == nil then
			return false, "UNAVAILABLE"
		end
		local paid, err = Util.spend(G, draft, "money", def.price, "standard")
		if not paid then
			return false, err or "NOT_ENOUGH"
		end
		growth.securityLevel = nextLevel
		Quests.bump(G, draft, "upgraded", 1)
		return true, { newLevel = nextLevel, paidAmount = def.price }
	end)
	if not ok then
		return false, nil, Util.errorCode(result)
	end
	return true, result, nil
end

function Raids.upgradePrice(def, level: number): number
	return math.floor(def.priceBase * def.priceGrowth ^ level)
end

function Raids.upgradeMastery(G, player, payload)
	local materialId = payload.materialId
	if not G.ctx.economy.getMaterial(materialId) then return false, nil, "BAD_REQUEST" end
	local ok, result = G.ctx.data.mutate(player.UserId, function(draft)
		local growth = Util.ensureGrowth(draft)
		local level = growth.raidMasteryUpgradeById[materialId] or 0
		local unlocked = RaidMath.masteryLevel(G, growth.raidMasteryById[materialId] or 0)
		if level >= unlocked then return false, "LEVEL_REQUIRED" end
		local cost = G.cfg.mastery.upgradeBase * (level + 1)
		local paid, reason = Util.spend(G, draft, "money", cost, "standard")
		if not paid then return false, reason end
		growth.raidMasteryUpgradeById[materialId] = level + 1
		Quests.bump(G, draft, "upgraded", 1)
		return true, { materialId = materialId, level = level + 1, paidAmount = cost }
	end)
	if not ok then return false, nil, Util.errorCode(result) end
	return true, result
end

function Raids.raidUpgrade(G, player, payload)
	local def = Util.isId(payload.upgradeId) and G.cfg.raidUpgrades[payload.upgradeId] or nil
	if def == nil then
		return false, nil, "BAD_REQUEST"
	end
	local ok, result = G.ctx.data.mutate(player.UserId, function(draft)
		local growth = Util.ensureGrowth(draft)
		local level = growth.raidUpgrades[def.id] or 0
		if level >= def.maxLevel then
			return false, "UNAVAILABLE"
		end
		local price = Raids.upgradePrice(def, level)
		local paid, err = Util.spend(G, draft, "money", price, "standard")
		if not paid then
			return false, err or "NOT_ENOUGH"
		end
		growth.raidUpgrades[def.id] = level + 1
		Quests.bump(G, draft, "upgraded", 1)
		return true, { upgradeId = def.id, newLevel = level + 1, paidAmount = price }
	end)
	if not ok then
		return false, nil, Util.errorCode(result)
	end
	return true, result, nil
end

-- Raid.Equip {slotId, itemId}. itemId = Config.raidUnequipItemId("none")이면 해제.
function Raids.equip(G, player, payload)
	local slotId, itemId = payload.slotId, payload.itemId
	if type(slotId) ~= "string" or not G.cfg.raidSlots[slotId] or not Util.isId(itemId) then
		return false, nil, "BAD_REQUEST"
	end
	local def = nil
	if itemId ~= G.cfg.raidUnequipItemId then
		def = G.cfg.raidUpgrades[itemId]
		if def == nil or def.slot ~= slotId then
			return false, nil, "BAD_REQUEST"
		end
	end
	local ok, result = G.ctx.data.mutate(player.UserId, function(draft)
		local growth = Util.ensureGrowth(draft)
		if def and (growth.raidUpgrades[def.id] or 0) <= 0 then
			return false, "FORBIDDEN" -- 미보유
		end
		growth.raidEquippedBySlot[slotId] = def and def.id or nil
		return true, { slotId = slotId, itemId = itemId }
	end)
	if not ok then
		return false, nil, Util.errorCode(result)
	end
	return true, result, nil
end

-- Raid.ActivateSkill {} → {activeUntil, readyAt} (Unix 초, Snapshot.serverNow와 비교)
function Raids.activateSkill(G, player, _payload)
	local skill = G.cfg.skill
	local unixNow = G.env.unixNow()
	local ok, result = G.ctx.data.mutate(player.UserId, function(draft)
		local growth = Util.ensureGrowth(draft)
		if (growth.raidUpgrades.focus_collect or 0) <= 0 then
			return false, "FORBIDDEN" -- 돈으로 먼저 해금
		end
		local c = growth.raidCooldowns
		if c.skillReadyAt > unixNow then
			return false, "COOLDOWN"
		end
		c.skillActiveUntil = unixNow + skill.duration
		c.skillReadyAt = unixNow + skill.cooldown
		return true, { skillId = skill.id, activeUntil = c.skillActiveUntil, readyAt = c.skillReadyAt }
	end)
	if not ok then
		return false, nil, Util.errorCode(result)
	end
	return true, result, nil
end

return Raids
