--!strict
-- src/server/World/PlotManager.luau
-- C 소유: 월드 플롯 탐색/임시 생성, 개인 가게 배정·해제·재배정 및 PublicWorld 구성

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local PhysicsService = game:GetService("PhysicsService")
local Workspace = game:GetService("Workspace")

local Catalog = require(script.Parent.Catalog)
local Layout = require(script.Parent.Layout)
local Map = require(script.Parent.Map)

export type PlotInfo = {
	plotId: string,
	ownerUserId: number,
	assignmentId: string,
	district: string,
	center: Vector3,
	recipeAnchor: Vector3,
	materialAnchor: Vector3,
	balloonSlotIds: { string },
}

export type PublicBalloon = {
	slotId: string,
	balloonId: string,
	skinId: string?,
}

export type PublicWorker = {
	slotId: string,
	workerId: string,
	rarityId: string,
	skinId: string?,
}

export type PublicPlot = {
	plotId: string,
	ownerUserId: number,
	assignmentId: string,
	district: string,
	houseLevel: number,
	balloons: { PublicBalloon },
	workers: { PublicWorker },
	shopSkinId: string?,
	machineSkinId: string?,
	franchiseCount: number?,
	title: string?,
}

export type PublicWorld = {
	revision: number,
	capacity: number,
	plots: { PublicPlot },
}

type InternalPlot = {
	plotId: string,
	root: Instance?,
	district: string,
	center: Vector3,
	spawnCFrame: CFrame,
	recipeAnchor: Vector3,
	materialAnchor: Vector3,
	balloonSlotIds: { string },
	ownerUserId: number?,
	assignmentId: string?,
	publicSummary: PublicPlot?,
}

local PlotManager = {}
PlotManager.__index = PlotManager

local PLAYER_GROUP = "TycoonCharacters"

function PlotManager.new(options: { headless: boolean?, plotCount: number? }?)
	local self = setmetatable({}, PlotManager)
	self._plotsById = {} :: { [string]: InternalPlot }
	self._plotOrder = {} :: { string }
	self._plotIdByUserId = {} :: { [number]: string }
	self._respawnConnections = {} :: { [number]: RBXScriptConnection }
	self._travelAt = {} :: { [number]: number }
	self._travelBusy = {} :: { [number]: boolean }
	self._revision = 0
	self._assignmentSeq = 0
	self._headless = options ~= nil and options.headless == true
	self._world = if self._headless then nil else Map.ensure(Workspace)
	if not self._headless then
		if not PhysicsService:IsCollisionGroupRegistered(PLAYER_GROUP) then
			PhysicsService:RegisterCollisionGroup(PLAYER_GROUP)
		end
		PhysicsService:CollisionGroupSetCollidable(PLAYER_GROUP, PLAYER_GROUP, false)
	end
	local plots = if self._world then self._world:FindFirstChild("Plots") else nil
	local capacity = if self._headless and options and options.plotCount then options.plotCount else Layout.CAPACITY

	Layout.eachPlot(function(plotId, authoredOrigin, _, district)
		if #self._plotOrder >= capacity then return end
		local root = if plots then assert(plots:FindFirstChild(plotId)) else nil
		local origin = if root and root:IsA("Model") and root.PrimaryPart then root.PrimaryPart.CFrame else authoredOrigin
		local spawn = if root then root:FindFirstChild("SpawnPoint") else nil
		local recipe = if root then root:FindFirstChild("RecipeAnchor") else nil
		local material = if root then root:FindFirstChild("MaterialAnchor") else nil
		local slotIds = {}
		for _, slot in ipairs(Catalog.BALLOON_SLOTS) do
			table.insert(slotIds, slot.id)
		end
		self._plotsById[plotId] = {
			plotId = plotId,
			root = root,
			district = district,
			center = origin.Position,
			spawnCFrame = if spawn and spawn:IsA("BasePart") then spawn.CFrame else origin * CFrame.new(0, 3, -12) * CFrame.Angles(0, math.pi, 0),
			recipeAnchor = if recipe and recipe:IsA("BasePart") then recipe.Position else (origin * CFrame.new(-14.5, 2.5, -8)).Position,
			materialAnchor = if material and material:IsA("BasePart") then material.Position else (origin * CFrame.new(14.5, 2.5, -8)).Position,
			balloonSlotIds = slotIds,
			ownerUserId = nil,
			assignmentId = nil,
			publicSummary = nil,
		}
		table.insert(self._plotOrder, plotId)
	end)
	return self
end

function PlotManager:_nextAssignmentId(plotId: string): string
	self._assignmentSeq += 1
	local ok, guid = pcall(function()
		return HttpService:GenerateGUID(false)
	end)
	local suffix = if ok and typeof(guid) == "string" then string.sub(guid, 1, 8) else tostring(self._assignmentSeq)
	return string.format("asgn_%s_%d_%s", plotId, self._assignmentSeq, suffix)
end

local function buildPublicSummary(plot: InternalPlot, profile: any): PublicPlot
	local houseLevel = 1
	if profile and profile.progression and typeof(profile.progression.houseLevel) == "number" then
		houseLevel = profile.progression.houseLevel
	end

	local balloons: { PublicBalloon } = {}
	local worldData = if profile then profile.world else nil
	local skinTargets = if worldData and worldData.cosmetics then worldData.cosmetics.appliedByTargetId or {} else {}
	local perks = if profile and profile.commerce then profile.commerce.entitlements or {} else {}
	local franchise = if profile and profile.franchise then profile.franchise else {}
	local balloonOwned = if worldData and worldData.balloonOwnedById then worldData.balloonOwnedById else {}
	local balloonEquipped = if worldData and worldData.balloonEquippedBySlot then worldData.balloonEquippedBySlot else {}
	local validSlotSet: { [string]: boolean } = {}
	for _, sid in ipairs(plot.balloonSlotIds) do
		validSlotSet[sid] = true
	end

	for slotId, balloonId in pairs(balloonEquipped) do
		if validSlotSet[slotId] and typeof(balloonId) == "string" and balloonOwned[balloonId] ~= nil then
			local ownedEntry = balloonOwned[balloonId]
			local entry: PublicBalloon = {
				slotId = slotId,
				balloonId = balloonId,
			}
			if typeof(ownedEntry) == "table" and typeof(ownedEntry.skinId) == "string" then
				entry.skinId = ownedEntry.skinId
			end
			table.insert(balloons, entry)
		end
	end
	table.sort(balloons, function(a, b)
		return a.slotId < b.slotId
	end)

	local workers: { PublicWorker } = {}
	local growthData = if profile then profile.growth else nil
	local workersByUid = if growthData and growthData.workersByUid then growthData.workersByUid else {}
	local equippedWorkers = if growthData and growthData.equippedBySlot then growthData.equippedBySlot else {}
	for slotId, workerUid in pairs(equippedWorkers) do
		local w = if typeof(workerUid) == "string" then workersByUid[workerUid] else nil
		if typeof(w) == "table" and typeof(w.workerId) == "string" and typeof(w.rarityId) == "string" then
			table.insert(workers, {
				slotId = slotId,
				workerId = w.workerId,
				rarityId = w.rarityId,
				skinId = skinTargets["worker:" .. workerUid],
			})
		end
	end
	table.sort(workers, function(a, b)
		return a.slotId < b.slotId
	end)

	local shopSkinId = skinTargets.shop or (if perks.vip then "vip_market" else nil)

	local summary: PublicPlot = {
		plotId = plot.plotId,
		ownerUserId = plot.ownerUserId :: number,
		assignmentId = plot.assignmentId :: string,
		houseLevel = houseLevel,
		district = plot.district,
		balloons = balloons,
		workers = workers,
		machineSkinId = skinTargets.machine,
		franchiseCount = franchise.openedCount or 0,
		title = franchise.title or (if perks.vip then "VIP" else nil),
	}
	if shopSkinId ~= nil then
		summary.shopSkinId = shopSkinId
	end
	return summary
end

local function summaryEquals(a: PublicPlot?, b: PublicPlot?): boolean
	if a == nil or b == nil then
		return a == b
	end
	if a.plotId ~= b.plotId
		or a.ownerUserId ~= b.ownerUserId
		or a.assignmentId ~= b.assignmentId
		or a.houseLevel ~= b.houseLevel
		or a.shopSkinId ~= b.shopSkinId
		or a.machineSkinId ~= b.machineSkinId
		or a.franchiseCount ~= b.franchiseCount
		or a.title ~= b.title
		or #a.balloons ~= #b.balloons
		or #a.workers ~= #b.workers
	then
		return false
	end
	for i = 1, #a.balloons do
		local ba, bb = a.balloons[i], b.balloons[i]
		if ba.slotId ~= bb.slotId or ba.balloonId ~= bb.balloonId or ba.skinId ~= bb.skinId then
			return false
		end
	end
	for i = 1, #a.workers do
		local wa, wb = a.workers[i], b.workers[i]
		if wa.slotId ~= wb.slotId or wa.workerId ~= wb.workerId or wa.rarityId ~= wb.rarityId or wa.skinId ~= wb.skinId then
			return false
		end
	end
	return true
end

function PlotManager:_toPlotInfo(plot: InternalPlot): PlotInfo?
	if plot.ownerUserId == nil or plot.assignmentId == nil then
		return nil
	end
	return {
		plotId = plot.plotId,
		ownerUserId = plot.ownerUserId,
		assignmentId = plot.assignmentId,
		district = plot.district,
		center = plot.center,
		recipeAnchor = plot.recipeAnchor,
		materialAnchor = plot.materialAnchor,
		balloonSlotIds = table.clone(plot.balloonSlotIds),
	}
end

function PlotManager:assignPlot(userId: number, profile: any): (PlotInfo?, boolean)
	local existingId = self._plotIdByUserId[userId]
	if existingId then
		local existingPlot = self._plotsById[existingId]
		if existingPlot then
			local changed = self:refreshUserSummary(userId, profile)
			return self:_toPlotInfo(existingPlot), changed
		end
	end

	for _, plotId in ipairs(self._plotOrder) do
		local plot = self._plotsById[plotId]
		if plot and plot.ownerUserId == nil then
			plot.ownerUserId = userId
			plot.assignmentId = self:_nextAssignmentId(plotId)
			plot.publicSummary = buildPublicSummary(plot, profile)
			self._plotIdByUserId[userId] = plotId
			self._revision += 1

			if plot.root then
				plot.root:SetAttribute("OwnerUserId", userId)
				plot.root:SetAttribute("AssignmentId", plot.assignmentId)
			end

			self:_bindRespawn(userId, plot)
			return self:_toPlotInfo(plot), true
		end
	end

	return nil, false
end

function PlotManager:releasePlot(userId: number): boolean
	local plotId = self._plotIdByUserId[userId]
	if not plotId then
		return false
	end

	local plot = self._plotsById[plotId]
	self._plotIdByUserId[userId] = nil
	local connection = self._respawnConnections[userId]
	if connection then connection:Disconnect() end
	self._respawnConnections[userId] = nil
	self._travelAt[userId] = nil

	if plot then
		plot.ownerUserId = nil
		plot.assignmentId = nil
		plot.publicSummary = nil
		if plot.root then
			plot.root:SetAttribute("OwnerUserId", nil)
			plot.root:SetAttribute("AssignmentId", nil)
		end
		self._revision += 1
		return true
	end
	return false
end

function PlotManager:refreshUserSummary(userId: number, profile: any): boolean
	local plotId = self._plotIdByUserId[userId]
	if not plotId then
		return false
	end
	local plot = self._plotsById[plotId]
	if not plot or plot.ownerUserId ~= userId then
		return false
	end

	local nextSummary = buildPublicSummary(plot, profile)
	if not summaryEquals(plot.publicSummary, nextSummary) then
		plot.publicSummary = nextSummary
		self._revision += 1
		return true
	end
	return false
end

function PlotManager:getPlotById(plotId: string): PlotInfo?
	local plot = self._plotsById[plotId]
	if not plot then
		return nil
	end
	return self:_toPlotInfo(plot)
end

function PlotManager:getPlotForUser(userId: number): PlotInfo?
	local plotId = self._plotIdByUserId[userId]
	if not plotId then
		return nil
	end
	return self:getPlotById(plotId)
end

local function copySummary(source: PublicPlot): PublicPlot
	local summary = table.clone(source)
	summary.balloons = {}
	summary.workers = {}
	for index, balloon in ipairs(source.balloons) do summary.balloons[index] = table.clone(balloon) end
	for index, worker in ipairs(source.workers) do summary.workers[index] = table.clone(worker) end
	return summary
end

function PlotManager:getPublicWorld(): PublicWorld
	local plots: { PublicPlot } = {}
	for _, plotId in ipairs(self._plotOrder) do
		local summary = self._plotsById[plotId].publicSummary
		if summary then table.insert(plots, copySummary(summary)) end
	end
	return {
		revision = self._revision,
		capacity = #self._plotOrder,
		plots = plots,
	}
end

function PlotManager:getPublicDelta(plotId: string)
	local summary = self._plotsById[plotId].publicSummary
	return {
		revision = self._revision,
		plotId = plotId,
		plot = if summary then copySummary(summary) else nil,
	}
end

function PlotManager:_bindRespawn(userId: number, plot: InternalPlot)
	if self._headless then return end
	local player = Players:GetPlayerByUserId(userId)
	if not player then return end
	local assignmentId = plot.assignmentId
	local function placeCharacter(character: Model)
		local function setCollisionGroup(instance: Instance)
			if instance:IsA("BasePart") then instance.CollisionGroup = PLAYER_GROUP end
		end
		character.DescendantAdded:Connect(setCollisionGroup)
		for _, instance in ipairs(character:GetDescendants()) do setCollisionGroup(instance) end

		task.defer(function()
			local hrp = character:WaitForChild("HumanoidRootPart", 5)
			if hrp and hrp:IsA("BasePart") and player.Character == character and plot.assignmentId == assignmentId then
				character:PivotTo(plot.spawnCFrame)
			end
		end)
	end
	self._respawnConnections[userId] = player.CharacterAdded:Connect(placeCharacter)
	if player.Character then placeCharacter(player.Character) end
end

local function characterNear(player: Player, portal: BasePart): Model?
	local character = player.Character
	if not character then return nil end
	local root = character:FindFirstChild("HumanoidRootPart")
	local humanoid = character:FindFirstChildOfClass("Humanoid")
	if root and root:IsA("BasePart") and humanoid and humanoid.Health > 0 and (root.Position - portal.Position).Magnitude <= 14 then
		return character
	end
	return nil
end

function PlotManager:bindTravel(isRaiding: ((number) -> boolean)?)
	local world = self._world
	if not world then return end
	local plaza, streets = assert(world:FindFirstChild("Plaza")), assert(world:FindFirstChild("Streets"))

	local function connect(portal: BasePart, home: boolean, district: string?)
		local prompt = Instance.new("ProximityPrompt")
		prompt.Name = "TravelPrompt"
		prompt.ActionText = if home then "내 가게로" else "중앙 광장으로"
		prompt.ObjectText = if home then "귀환 안내소" else (district or "") .. "상권 이동 안내소"
		prompt.MaxActivationDistance = 11
		prompt.RequiresLineOfSight = false
		prompt.HoldDuration = 0.25
		prompt.Parent = portal
		prompt.Triggered:Connect(function(player)
			local id = player.UserId
			local plotId = self._plotIdByUserId[id]
			if not plotId or self._travelBusy[id] or os.clock() < (self._travelAt[id] or 0) then return end
			if isRaiding and isRaiding(id) then return end
			local character = characterNear(player, portal)
			if not character then return end
			local plot = self._plotsById[plotId]
			local assignmentId = plot.assignmentId
			local destination = if home then plot.spawnCFrame else CFrame.new(0, 3.8, 15)
			self._travelBusy[id] = true
			if Workspace.StreamingEnabled then
				pcall(function() player:RequestStreamAroundAsync(destination.Position, 2) end)
			end
			self._travelBusy[id] = nil
			if plot.assignmentId ~= assignmentId or characterNear(player, portal) ~= character or (isRaiding and isRaiding(id)) then return end
			self._travelAt[id] = os.clock() + 2
			character:PivotTo(destination)
		end)
	end
	connect(assert(plaza:FindFirstChild("HomePortal")) :: BasePart, true)
	for _, district in ipairs(Layout.districts) do
		connect(assert(streets:FindFirstChild(district.id .. "_Portal")) :: BasePart, false, district.id)
	end
end

return PlotManager
