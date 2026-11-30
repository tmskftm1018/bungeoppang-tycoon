-- Dev place only. The source paths owned by B and C are supplied by their teams.
local Players = game:GetService("Players")

local Harness = { Growth = {}, World = {} }
local plotsById, plotsByUser = {}, {}
local revision = 0

function Harness.Growth.register(ctx)
	ctx.growth.getEffects = function()
		return {
			productionMultiplier = 1, saleMultiplier = 1, materialCostMultiplier = 1,
			customerTierWeights = {}, saleBonusChance = 0, rareMaterialChance = 0, franchiseChanceBonus = 0,
		}
	end
	ctx.growth.getWorkerScore = function() return 0 end
	ctx.growth.awardWorker = function() return false, "UNAVAILABLE" end
	ctx.registerCatalog("growth", function()
		return { workers = {}, recruitPools = {}, workerSlots = {}, securityLevels = {}, raidUpgrades = {}, quests = {} }
	end)
end

function Harness.Growth.start() end

local function createPart(parent, name, size, position, color)
	local part = Instance.new("Part")
	part.Name = name
	part.Size = size
	part.Position = position
	part.Color = color
	part.Anchored = true
	part.Parent = parent
	return part
end

local function buildStalls()
	local map = Instance.new("Folder")
	map.Name = "A_TemporaryTestStalls"
	map.Parent = workspace
	for index = 1, 4 do
		local x = if index % 2 == 1 then -17 else 17
		local z = if index <= 2 then -10 else -39
		local p = Vector3.new(x, 0, z)
		local model = Instance.new("Model")
		model.Name = "TestStall_" .. index
		model.Parent = map
		createPart(model, "Deck", Vector3.new(19, 0.4, 17), p + Vector3.new(0, 0.2, 0), Color3.fromRGB(128, 95, 68))
		createPart(model, "Counter", Vector3.new(10, 2.8, 1.5), p + Vector3.new(0, 1.8, 3), Color3.fromRGB(86, 56, 43))
		createPart(model, "Roof", Vector3.new(13, 0.8, 10), p + Vector3.new(0, 6.7, -1), Color3.fromRGB(232, 165, 75))
		for _, offset in ipairs({ -5, 5 }) do
			createPart(model, "Post", Vector3.new(0.4, 6.3, 0.4), p + Vector3.new(offset, 3.2, -4), Color3.fromRGB(85, 67, 57))
		end
		local modelLabel = Instance.new("BillboardGui")
		modelLabel.Size = UDim2.fromOffset(150, 24)
		modelLabel.StudsOffset = Vector3.new(0, 2.5, 0)
		modelLabel.MaxDistance = 80
		modelLabel.Parent = model.Counter
		local label = Instance.new("TextLabel")
		label.BackgroundTransparency = 1
		label.Text = "테스트 가게 " .. index
		label.TextColor3 = Color3.fromRGB(255, 244, 226)
		label.Font = Enum.Font.GothamBold
		label.TextSize = 15
		label.Size = UDim2.fromScale(1, 1)
		label.Parent = modelLabel
		plotsById["test_" .. index] = {
			plotId = "test_" .. index, recipeAnchor = p + Vector3.new(-3, 2, 4),
			materialAnchor = p + Vector3.new(3, 2, 4), balloonSlotIds = { "balloon_1" }, label = label,
		}
	end
end

function Harness.World.register(ctx)
	local function publicWorld()
		local public = {}
		for _, plot in pairs(plotsByUser) do
			table.insert(public, {
				plotId = plot.plotId, ownerUserId = plot.ownerUserId, assignmentId = plot.assignmentId,
				houseLevel = plot.houseLevel, balloons = {}, workers = {},
			})
		end
		table.sort(public, function(a, b) return a.plotId < b.plotId end)
		return { revision = revision, plots = public }
	end

	ctx.world.getPlotById = function(id)
		local plot = plotsById[id]
		return if plot and plot.ownerUserId then plot else nil
	end
	ctx.world.getPlotForUser = function(id) return plotsByUser[id] end
	ctx.world.getBalloonEffects = function() return { arrivalMultiplier = 1, saleMultiplier = 1 } end
	ctx.world.sendPublicWorld = function(player) ctx.push(player, "PublicWorld", publicWorld()) end
	ctx.registerCatalog("world", function() return { balloons = {}, balloonSlots = {}, cosmetics = {} } end)

	local function update()
		revision += 1
		ctx.broadcast("PublicWorld", publicWorld())
	end

	ctx.subscribe("ProfileReady", function(event)
		for index = 1, 4 do
			local plot = plotsById["test_" .. index]
			if not plot.ownerUserId then
				local profile = ctx.data.read(event.userId)
				plot.ownerUserId = event.userId
				plot.assignmentId = event.eventId
				plot.houseLevel = profile.progression.houseLevel
				plotsByUser[event.userId] = plot
				local player = Players:GetPlayerByUserId(event.userId)
				plot.label.Text = if player then player.Name .. "의 테스트 가게" else "테스트 가게"
				update()
				return
			end
		end
	end)

	ctx.subscribe("ProfileCommitted", function(event)
		local plot = plotsByUser[event.userId]
		local profile = ctx.data.read(event.userId)
		if plot and profile and plot.houseLevel ~= profile.progression.houseLevel then
			plot.houseLevel = profile.progression.houseLevel
			update()
		end
	end)

	ctx.subscribe("ProfileClosing", function(event)
		local plot = plotsByUser[event.userId]
		if plot then
			plot.ownerUserId, plot.assignmentId = nil, nil
			plot.label.Text = "빈 테스트 가게"
			plotsByUser[event.userId] = nil
			update()
		end
	end)
end

function Harness.World.start()
	buildStalls()
end

return Harness
