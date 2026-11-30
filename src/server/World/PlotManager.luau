--!strict
-- src/server/World/PlotManager.luau
-- C 소유: 월드 플롯 탐색/임시 생성, 개인 가게 배정·해제·재배정 및 PublicWorld 구성

local HttpService = game:GetService("HttpService")
local Players = game:GetService("Players")
local Workspace = game:GetService("Workspace")

local Catalog = require(script.Parent.Catalog)

export type PlotInfo = {
	plotId: string,
	ownerUserId: number,
	assignmentId: string,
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
	plots: { PublicPlot },
}

type InternalPlot = {
	plotId: string,
	root: Instance?,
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

local DEFAULT_PLOT_COUNT = 6

local function createWorldLabel(parent: Instance, text: string, color: Color3, offsetY: number)
	local bb = Instance.new("BillboardGui")
	bb.Size = UDim2.fromOffset(150, 34)
	bb.StudsOffset = Vector3.new(0, offsetY, 0)
	bb.AlwaysOnTop = false
	bb.MaxDistance = 110
	bb.Parent = parent

	local lbl = Instance.new("TextLabel")
	lbl.Size = UDim2.fromScale(1, 1)
	lbl.BackgroundColor3 = Color3.fromRGB(24, 26, 34)
	lbl.BackgroundTransparency = 0.2
	lbl.TextColor3 = color
	lbl.TextScaled = true
	lbl.Font = Enum.Font.GothamBold
	lbl.Text = text
	lbl.Parent = bb

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = lbl
end

local function createDefaultAnchorPart(parent: Instance, name: string, position: Vector3, size: Vector3, color: Color3): Part
	local part = Instance.new("Part")
	part.Name = name
	part.Anchored = true
	part.CanCollide = false
	part.Size = size
	part.Position = position
	part.Color = color
	part.Material = Enum.Material.SmoothPlastic
	part.Parent = parent
	return part
end

-- Studio 공용 place에 아직 맵이 배치되지 않은 경우 임시 도형 월드 자동 생성
local function ensureFallbackWorld(): Folder
	local existing = Workspace:FindFirstChild("TycoonWorld")
	if existing and existing:IsA("Folder") then
		return existing
	end

	local root = Instance.new("Folder")
	root.Name = "TycoonWorld"
	root.Parent = Workspace

	-- 중앙 광장 및 기능 상점 표지 (모바일·동선 검증용)
	local plazaFolder = Instance.new("Folder")
	plazaFolder.Name = "Plaza"
	plazaFolder.Parent = root

	local plazaFloor = createDefaultAnchorPart(plazaFolder, "CentralPlaza", Vector3.new(0, 0.25, 0), Vector3.new(64, 0.5, 64), Color3.fromRGB(224, 218, 204))
	plazaFloor.CanCollide = true

	local plazaPoints = {
		{ name = "Shop_Materials", label = "재료 상점", pos = Vector3.new(-20, 3, -20), color = Color3.fromRGB(85, 170, 127), action = "Materials" },
		{ name = "Shop_Workers", label = "알바 모집소", pos = Vector3.new(0, 3, -24), color = Color3.fromRGB(85, 130, 210), action = "Workers" },
		{ name = "Shop_Upgrades", label = "강화 상점", pos = Vector3.new(20, 3, -20), color = Color3.fromRGB(215, 145, 70), action = "Upgrades" },
		{ name = "Shop_Franchise", label = "프랜차이즈/방어권", pos = Vector3.new(-24, 3, 0), color = Color3.fromRGB(160, 95, 215), action = "Franchise" },
		{ name = "Shop_Balloons", label = "풍선·스킨 상점", pos = Vector3.new(24, 3, 0), color = Color3.fromRGB(235, 105, 140), action = "Balloons" },
		{ name = "Board_Ranking", label = "랭킹 보드", pos = Vector3.new(0, 4, 24), color = Color3.fromRGB(240, 195, 65), action = "Ranking" },
	}
	for _, info in ipairs(plazaPoints) do
		local kiosk = createDefaultAnchorPart(plazaFolder, info.name, info.pos, Vector3.new(8, 6, 6), info.color)
		kiosk.CanCollide = true
		kiosk:SetAttribute("MenuId", info.action)
		kiosk:SetAttribute("DisplayLabel", info.label)
		createWorldLabel(kiosk, info.label, Color3.new(1, 1, 1), 4.5)
	end

	-- 개인 가게 플롯 (원형 배치로 중앙 광장에서 모든 가게 시야 확보)
	local plotsFolder = Instance.new("Folder")
	plotsFolder.Name = "Plots"
	plotsFolder.Parent = root

	local radius = 66
	for i = 1, DEFAULT_PLOT_COUNT do
		local angle = ((i - 1) / DEFAULT_PLOT_COUNT) * math.pi * 2
		local cx = math.cos(angle) * radius
		local cz = math.sin(angle) * radius
		local center = Vector3.new(cx, 0, cz)
		local lookAtPlaza = CFrame.lookAt(center + Vector3.new(0, 0.5, 0), Vector3.new(0, 0.5, 0))

		local plotModel = Instance.new("Model")
		plotModel.Name = string.format("plot_%d", i)
		plotModel:SetAttribute("PlotId", plotModel.Name)
		plotModel.Parent = plotsFolder

		local base = Instance.new("Part")
		base.Name = "PlotBase"
		base.Anchored = true
		base.Size = Vector3.new(36, 1, 36)
		base.CFrame = lookAtPlaza
		base.Color = Color3.fromRGB(185, 195, 180)
		base.Material = Enum.Material.SmoothPlastic
		base.Parent = plotModel
		plotModel.PrimaryPart = base

		local spawnPart = Instance.new("Part")
		spawnPart.Name = "SpawnPoint"
		spawnPart.Anchored = true
		spawnPart.CanCollide = false
		spawnPart.Transparency = 1
		spawnPart.Size = Vector3.new(4, 1, 4)
		spawnPart.CFrame = lookAtPlaza * CFrame.new(0, 3, -12)
		spawnPart.Parent = plotModel

		-- 8단계 대형 건물과 겹치지 않는 전면 좌/우 고정 앵커
		local recipePart = Instance.new("Part")
		recipePart.Name = "RecipeAnchor"
		recipePart.Anchored = true
		recipePart.CanCollide = true
		recipePart.Size = Vector3.new(3, 4, 3)
		recipePart.CFrame = lookAtPlaza * CFrame.new(-14.5, 2.5, -8)
		recipePart.Color = Color3.fromRGB(240, 175, 80)
		recipePart.Parent = plotModel
		createWorldLabel(recipePart, "레시피 보관함", Color3.fromRGB(255, 225, 150), 3.2)

		local materialPart = Instance.new("Part")
		materialPart.Name = "MaterialAnchor"
		materialPart.Anchored = true
		materialPart.CanCollide = true
		materialPart.Size = Vector3.new(3, 4, 3)
		materialPart.CFrame = lookAtPlaza * CFrame.new(14.5, 2.5, -8)
		materialPart.Color = Color3.fromRGB(120, 185, 115)
		materialPart.Parent = plotModel
		createWorldLabel(materialPart, "재료 창고", Color3.fromRGB(180, 255, 180), 3.2)

		local slotsFolder = Instance.new("Folder")
		slotsFolder.Name = "BalloonSlots"
		slotsFolder.Parent = plotModel

		for idx, slotDef in ipairs(Catalog.BALLOON_SLOTS) do
			local offsetX = (idx - 2.5) * 6.5
			local slotPart = Instance.new("Part")
			slotPart.Name = slotDef.id
			slotPart.Anchored = true
			slotPart.CanCollide = false
			slotPart.Size = Vector3.new(3, 0.5, 3)
			slotPart.CFrame = lookAtPlaza * CFrame.new(offsetX, 0.75, -15)
			slotPart.Color = Color3.fromRGB(235, 220, 150)
			slotPart.Parent = slotsFolder
		end
	end

	return root
end

local function completePlaza(root: Folder)
	local plaza = root:FindFirstChild("Plaza")
	if not plaza then return end
	local sites = {
		{ id = "Shop_Franchise", label = "가맹점 센터", menu = "Franchise", position = Vector3.new(-28, 2.5, 14), color = Color3.fromRGB(131, 94, 181) },
		{ id = "Shop_Commerce", label = "프리미엄 상점", menu = "Commerce", position = Vector3.new(28, 2.5, 14), color = Color3.fromRGB(190, 112, 67) },
		{ id = "WeeklyMarket", label = "주간 이벤트", menu = "Quests", position = Vector3.new(0, 2.5, 31), color = Color3.fromRGB(77, 142, 131) },
	}
	local existing = {}
	for _, child in ipairs(plaza:GetChildren()) do
		local menu = child:GetAttribute("MenuId")
		if typeof(menu) == "string" then existing[menu] = true end
	end
	for _, site in ipairs(sites) do
		if not existing[site.menu] then
			local kiosk = createDefaultAnchorPart(plaza, site.id, site.position, Vector3.new(6, 5, 4), site.color)
			kiosk:SetAttribute("MenuId", site.menu)
			kiosk:SetAttribute("DisplayLabel", site.label)
			createWorldLabel(kiosk, site.label, Color3.fromRGB(255, 236, 194), 3.5)
		end
	end
end

function PlotManager.new(options: { headless: boolean?, plotCount: number? }?)
	local self = setmetatable({}, PlotManager)
	self._plotsById = {} :: { [string]: InternalPlot }
	self._plotOrder = {} :: { string }
	self._plotIdByUserId = {} :: { [number]: string }
	self._revision = 0
	self._assignmentSeq = 0
	self._headless = if options and options.headless then true else false

	if self._headless then
		local count = (options and options.plotCount) or DEFAULT_PLOT_COUNT
		for i = 1, count do
			local plotId = string.format("plot_%d", i)
			local slotIds = {}
			for _, slotDef in ipairs(Catalog.BALLOON_SLOTS) do
				table.insert(slotIds, slotDef.id)
			end
			self._plotsById[plotId] = {
				plotId = plotId,
				root = nil,
				spawnCFrame = CFrame.new(i * 40, 3, 0),
				recipeAnchor = Vector3.new(i * 40 - 14.5, 2.5, -8),
				materialAnchor = Vector3.new(i * 40 + 14.5, 2.5, -8),
				balloonSlotIds = slotIds,
				ownerUserId = nil,
				assignmentId = nil,
				publicSummary = nil,
			}
			table.insert(self._plotOrder, plotId)
		end
	else
		self:_discoverWorkspacePlots()
	end

	return self
end

function PlotManager:_discoverWorkspacePlots()
	local worldRoot = ensureFallbackWorld()
	completePlaza(worldRoot)
	local plotsFolder = worldRoot:FindFirstChild("Plots")
	if not plotsFolder then
		return
	end

	local children = plotsFolder:GetChildren()
	table.sort(children, function(a, b)
		return a.Name < b.Name
	end)

	for _, child in ipairs(children) do
		local plotIdAttr = child:GetAttribute("PlotId")
		local plotId = if typeof(plotIdAttr) == "string" and plotIdAttr ~= "" then plotIdAttr else child.Name

		local spawnInst = child:FindFirstChild("SpawnPoint")
		local recipeInst = child:FindFirstChild("RecipeAnchor")
		local materialInst = child:FindFirstChild("MaterialAnchor")
		local baseInst = if child:IsA("Model") then child.PrimaryPart else nil

		local fallbackOrigin = if baseInst and baseInst:IsA("BasePart") then baseInst.CFrame else CFrame.new()
		local spawnCFrame = if spawnInst and spawnInst:IsA("BasePart") then spawnInst.CFrame else fallbackOrigin * CFrame.new(0, 3, -12)
		local recipeAnchor = if recipeInst and recipeInst:IsA("BasePart") then recipeInst.Position else (fallbackOrigin * CFrame.new(-14.5, 2.5, -8)).Position
		local materialAnchor = if materialInst and materialInst:IsA("BasePart") then materialInst.Position else (fallbackOrigin * CFrame.new(14.5, 2.5, -8)).Position

		local slotIds: { string } = {}
		local slotsFolder = child:FindFirstChild("BalloonSlots")
		if slotsFolder then
			local slotChildren = slotsFolder:GetChildren()
			table.sort(slotChildren, function(a, b)
				return a.Name < b.Name
			end)
			for _, slotInst in ipairs(slotChildren) do
				table.insert(slotIds, slotInst.Name)
			end
		else
			for _, slotDef in ipairs(Catalog.BALLOON_SLOTS) do
				table.insert(slotIds, slotDef.id)
			end
		end

		self._plotsById[plotId] = {
			plotId = plotId,
			root = child,
			spawnCFrame = spawnCFrame,
			recipeAnchor = recipeAnchor,
			materialAnchor = materialAnchor,
			balloonSlotIds = slotIds,
			ownerUserId = nil,
			assignmentId = nil,
			publicSummary = nil,
		}
		table.insert(self._plotOrder, plotId)
	end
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

			self:_movePlayerToSpawn(userId, plot.spawnCFrame)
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

function PlotManager:getPublicWorld(): PublicWorld
	local plots: { PublicPlot } = {}
	for _, plotId in ipairs(self._plotOrder) do
		local plot = self._plotsById[plotId]
		if plot and plot.ownerUserId ~= nil and plot.publicSummary ~= nil then
			local src = plot.publicSummary
			local balloonsCopy = {}
			for _, b in ipairs(src.balloons) do
				table.insert(balloonsCopy, table.clone(b))
			end
			local workersCopy = {}
			for _, w in ipairs(src.workers) do
				table.insert(workersCopy, table.clone(w))
			end
			local item: PublicPlot = {
				plotId = src.plotId,
				ownerUserId = src.ownerUserId,
				assignmentId = src.assignmentId,
				houseLevel = src.houseLevel,
				balloons = balloonsCopy,
				workers = workersCopy,
				shopSkinId = src.shopSkinId,
				machineSkinId = src.machineSkinId,
				franchiseCount = src.franchiseCount,
				title = src.title,
			}
			table.insert(plots, item)
		end
	end
	return {
		revision = self._revision,
		plots = plots,
	}
end

function PlotManager:_movePlayerToSpawn(userId: number, spawnCFrame: CFrame)
	if self._headless then
		return
	end
	local player = Players:GetPlayerByUserId(userId)
	if not player then
		return
	end
	local function placeCharacter(character: Model)
		task.defer(function()
			local hrp = character:WaitForChild("HumanoidRootPart", 5)
			if hrp and hrp:IsA("BasePart") and self._plotIdByUserId[userId] ~= nil then
				character:PivotTo(spawnCFrame)
			end
		end)
	end
	if player.Character then
		placeCharacter(player.Character)
	else
		player.CharacterAdded:Once(placeCharacter)
	end
end

return PlotManager
