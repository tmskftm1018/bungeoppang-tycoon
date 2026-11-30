-- B 공개 서버 진입점: Service.register(ctx), Service.start(ctx)
local Config = require(script.Parent.Config)
local Env = require(script.Parent.Env)
local Quotes = require(script.Parent.Quotes)
local Policy = require(script.Parent.Policy)
local Effects = require(script.Parent.Effects)
local Workers = require(script.Parent.Workers)
local Raids = require(script.Parent.Raids)
local Luck = require(script.Parent.Luck)
local Quests = require(script.Parent.Quests)
local Catalog = require(script.Parent.Catalog)

local Service = {}

local overrideEnv = nil
local G = nil

-- 테스트 전용: Roblox 런타임 대체(시계, 난수, 플레이어 위치, 정책)
function Service._setEnvForTests(env)
	overrideEnv = env
end

function Service._state()
	return G
end

local function payloadTable(handler)
	return function(player, payload, requestId)
		if type(payload) ~= "table" then
			return false, nil, "BAD_REQUEST"
		end
		return handler(G, player, payload, requestId)
	end
end

function Service.register(ctx)
	G = {
		ctx = ctx,
		env = overrideEnv or Env,
		cfg = Config,
		quotes = Quotes.new(Config.quoteTtl, Config.quoteMaxPerUser),
		policy = {},
		raids = Raids.newState(),
	}

	ctx.growth = ctx.growth or {}
	ctx.growth.getWorkerScore = function(profile)
		return Workers.score(G, profile)
	end
	ctx.growth.awardWorker = function(draft, workerId, rarityId, workerUid)
		return Workers.award(G, draft, workerId, rarityId, workerUid)
	end
	ctx.growth.getEffects = function(profile, recipeIdOrNil)
		return Effects.get(G, profile, recipeIdOrNil)
	end
	ctx.growth.canUsePaidRandom = function(player)
		return Policy.ensure(G, player) == "allowed"
	end
	-- A의 퇴장 정리에서 동기 호출 가능(멱등). ProfileClosing 구독과 같은 처리.
	ctx.growth.isRaiding = function(userId)
		return G.raids.byAttacker[userId] ~= nil
	end
	ctx.growth.onProfileClosing = function(userId)
		Service._onClosing(userId)
	end

	ctx.registerCatalog("growth", function(profile)
		return Catalog.build(G, profile)
	end)

	local actions = {
		["Worker.Recruit"] = Workers.recruit,
		["Worker.Equip"] = Workers.equip,
		["Worker.Unequip"] = Workers.unequip,
		["Worker.Upgrade"] = Workers.upgrade,
		["Worker.UpgradeAbility"] = Workers.upgradeAbility,
		["Worker.BuySlot"] = Workers.buySlot,
		["Worker.Fuse"] = Workers.fuse,
		["Security.Upgrade"] = Raids.securityUpgrade,
		["Raid.Inspect"] = Raids.inspect,
		["Raid.Start"] = Raids.start,
		["Raid.Cancel"] = Raids.cancel,
		["Raid.Upgrade"] = Raids.raidUpgrade,
		["Raid.UpgradeMastery"] = Raids.upgradeMastery,
		["Raid.Equip"] = Raids.equip,
		["Raid.ActivateSkill"] = Raids.activateSkill,
		["Luck.Preview"] = Luck.preview,
		["Luck.Upgrade"] = Luck.upgrade,
		["Quest.Claim"] = Quests.claim,
	}
	for name, handler in actions do
		ctx.registerAction(name, payloadTable(handler))
	end
end

function Service._onClosing(userId: number)
	if G == nil then
		return
	end
	Raids.onProfileClosing(G, userId)
	Quotes.clear(G.quotes, userId)
	Policy.clear(G, userId)
end

function Service.start(ctx)
	ctx.subscribe("ProfileReady", function(data)
		local userId = data and data.userId
		if type(userId) ~= "number" then
			return
		end
		local player = G.env.getPlayer(userId)
		if player then
			G.env.spawn(function()
				Policy.fetch(G, player)
			end)
		end
		Raids.recover(G, userId)
		Quests.refreshUser(G, userId)
	end)
	ctx.subscribe("ProfileClosing", function(data)
		if data and type(data.userId) == "number" then
			Service._onClosing(data.userId)
		end
	end)
	for eventName in Config.questEventMetrics do
		ctx.subscribe(eventName, function(data)
			Quests.onEvent(G, eventName, data)
		end)
	end
	G.env.every(Config.raid.tickInterval, function()
		Raids.tick(G)
	end)
end

return Service
