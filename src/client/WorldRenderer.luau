--!strict
-- src/client/WorldRenderer.luau
-- C 소유: PublicWorld(가게 8단계/풍선/스킨/알바생) 렌더링 + SaleFx NPC 연출 + 월드 상호작용 프롬프트

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")

local WorldRenderer = {}
WorldRenderer.__index = WorldRenderer

local MAX_CONCURRENT_SALE_NPCS = 16
local MAX_SALE_FX_DISTANCE = 150

local CUSTOMER_TIERS: { [string]: { label: string, color: Color3, particle: boolean } } = {
	normal = { label = "손님", color = Color3.fromRGB(220, 220, 220), particle = false },
	good = { label = "우수 손님", color = Color3.fromRGB(115, 220, 140), particle = false },
	vip = { label = "VIP 손님", color = Color3.fromRGB(110, 175, 255), particle = true },
	legendary = { label = "전설 손님", color = Color3.fromRGB(255, 195, 65), particle = true },
	hidden = { label = "히든 손님", color = Color3.fromRGB(235, 105, 255), particle = true },
}

local HOUSE_STAGE_SPECS = {
	[1] = { name = "노점", size = Vector3.new(10, 6, 8), color = Color3.fromRGB(205, 165, 120) },
	[2] = { name = "포장마차", size = Vector3.new(12, 7, 10), color = Color3.fromRGB(215, 130, 95) },
	[3] = { name = "동네 가게", size = Vector3.new(15, 9, 12), color = Color3.fromRGB(225, 195, 140) },
	[4] = { name = "번화가 매장", size = Vector3.new(18, 11, 14), color = Color3.fromRGB(165, 195, 225) },
	[5] = { name = "대형 베이커리", size = Vector3.new(20, 13, 16), color = Color3.fromRGB(235, 175, 195) },
	[6] = { name = "플래그십", size = Vector3.new(22, 16, 18), color = Color3.fromRGB(170, 150, 230) },
	[7] = { name = "본사 빌딩", size = Vector3.new(24, 21, 20), color = Color3.fromRGB(120, 175, 215) },
	[8] = { name = "글로벌 기업", size = Vector3.new(26, 28, 22), color = Color3.fromRGB(245, 205, 95) },
}

local SHOP_SKIN_COLORS: { [string]: Color3 } = {
	shop_classic = Color3.fromRGB(195, 145, 95),
	shop_neon = Color3.fromRGB(85, 235, 255),
	shop_hanok = Color3.fromRGB(145, 85, 70),
}

local BALLOON_COLORS: { [string]: Color3 } = {
	basic_bungeoppang = Color3.fromRGB(230, 165, 85),
	giant_bungeoppang = Color3.fromRGB(240, 135, 70),
	dancing_air_sign = Color3.fromRGB(255, 95, 130),
	golden_bungeoppang = Color3.fromRGB(255, 215, 65),
	rainbow_bungeoppang = Color3.fromRGB(170, 120, 255),
	balloon_skin_pastel = Color3.fromRGB(255, 195, 220),
	balloon_skin_gold_foil = Color3.fromRGB(255, 225, 105),
}

local RARITY_COLORS: { [string]: Color3 } = {
	common = Color3.fromRGB(200, 200, 200),
	uncommon = Color3.fromRGB(115, 220, 130),
	rare = Color3.fromRGB(95, 165, 255),
	epic = Color3.fromRGB(190, 105, 255),
	legendary = Color3.fromRGB(255, 195, 65),
}

function WorldRenderer.new(store: any, net: any)
	local self = setmetatable({}, WorldRenderer)
	self._store = store
	self._net = net
	self._visualFoldersByPlotId = {} :: { [string]: Folder }
	self._animatedParts = {} :: { { part: BasePart, baseCFrame: CFrame, mode: string } }
	self._activeSaleNpcs = 0
	self._seenSaleIds = {} :: { [string]: boolean }
	self._promptsBound = false
	self._renderConn = nil :: RBXScriptConnection?
	return self
end

function WorldRenderer:start()
	self._store:subscribe("publicWorld", function(publicWorld: any)
		self:renderPublicWorld(publicWorld)
	end)

	self._net:onSaleFx(function(fx: any)
		self:playSaleFx(fx)
	end)

	task.spawn(function()
		Workspace:WaitForChild("TycoonWorld", 15)
		self:_bindPlazaPrompts()
		if self._store.publicWorld and self._store.publicWorld.revision >= 0 then
			self:renderPublicWorld(self._store.publicWorld)
		end
	end)

	self._renderConn = RunService.Heartbeat:Connect(function()
		local t = os.clock()
		for i = #self._animatedParts, 1, -1 do
			local item = self._animatedParts[i]
			if not item.part or not item.part.Parent then
				table.remove(self._animatedParts, i)
			elseif item.mode == "dance" then
				local sway = math.sin(t * 5) * math.rad(14)
				local bob = math.abs(math.sin(t * 5)) * 0.6
				item.part.CFrame = item.baseCFrame * CFrame.new(0, bob, 0) * CFrame.Angles(0, 0, sway)
			else
				local bob = math.sin(t * 2.5) * 0.5
				item.part.CFrame = item.baseCFrame * CFrame.new(0, bob, 0)
			end
		end
	end)
end

function WorldRenderer:_bindPlazaPrompts()
	if self._promptsBound then
		return
	end
	local worldRoot = Workspace:FindFirstChild("TycoonWorld")
	if not worldRoot then
		return
	end
	self._promptsBound = true

	local plaza = worldRoot:FindFirstChild("Plaza")
	if plaza then
		for _, kiosk in ipairs(plaza:GetChildren()) do
			local menuId = kiosk:GetAttribute("MenuId")
			local displayLabel = (kiosk:GetAttribute("DisplayLabel") :: string?) or (menuId :: string?)
			if typeof(menuId) == "string" and kiosk:IsA("BasePart") then
				self:_ensurePrompt(kiosk, "열기", displayLabel or menuId, function()
					self._store:setActiveMenu(menuId)
				end)
			end
		end
	end
end

function WorldRenderer:_ensurePrompt(parent: Instance, actionText: string, objectText: string, onTriggered: () -> ())
	local existing = parent:FindFirstChild("TycoonPrompt")
	if existing and existing:IsA("ProximityPrompt") then
		existing:Destroy()
	end
	local prompt = Instance.new("ProximityPrompt")
	prompt.Name = "TycoonPrompt"
	prompt.ActionText = actionText
	prompt.ObjectText = objectText
	prompt.HoldDuration = 0
	prompt.MaxActivationDistance = 14
	prompt.RequiresLineOfSight = false
	prompt.Parent = parent
	prompt.Triggered:Connect(onTriggered)
end

local function makeBillboardLabel(parent: Instance, text: string, color: Color3, offsetY: number?)
	local bb = Instance.new("BillboardGui")
	bb.Size = UDim2.fromOffset(150, 32)
	bb.StudsOffset = Vector3.new(0, offsetY or 3, 0)
	bb.AlwaysOnTop = false
	bb.MaxDistance = 95
	bb.Parent = parent

	local lbl = Instance.new("TextLabel")
	lbl.Size = UDim2.fromScale(1, 1)
	lbl.BackgroundColor3 = Color3.fromRGB(25, 25, 30)
	lbl.BackgroundTransparency = 0.25
	lbl.TextColor3 = color
	lbl.TextScaled = true
	lbl.Font = Enum.Font.GothamBold
	lbl.Text = text
	lbl.Parent = bb

	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = lbl
end

function WorldRenderer:renderPublicWorld(publicWorld: any)
	self:_bindPlazaPrompts()
	local worldRoot = Workspace:FindFirstChild("TycoonWorld")
	local plotsFolder = if worldRoot then worldRoot:FindFirstChild("Plots") else nil
	if not plotsFolder then
		return
	end

	local occupiedByPlotId: { [string]: any } = {}
	for _, plotSummary in ipairs(publicWorld.plots or {}) do
		occupiedByPlotId[plotSummary.plotId] = plotSummary
	end

	local localUserId = if Players.LocalPlayer then Players.LocalPlayer.UserId else -1

	for _, plotModel in ipairs(plotsFolder:GetChildren()) do
		local plotId = (plotModel:GetAttribute("PlotId") :: string?) or plotModel.Name
		local oldVisuals = self._visualFoldersByPlotId[plotId]
		if oldVisuals then
			oldVisuals:Destroy()
			self._visualFoldersByPlotId[plotId] = nil
		end

		local summary = occupiedByPlotId[plotId]
		local recipeAnchor = plotModel:FindFirstChild("RecipeAnchor")
		local materialAnchor = plotModel:FindFirstChild("MaterialAnchor")

		if not summary then
			local rp = if recipeAnchor then recipeAnchor:FindFirstChild("TycoonPrompt") else nil
			if rp then rp:Destroy() end
			local mp = if materialAnchor then materialAnchor:FindFirstChild("TycoonPrompt") else nil
			if mp then mp:Destroy() end
			continue
		end

		local visualFolder = Instance.new("Folder")
		visualFolder.Name = "ClientVisuals"
		visualFolder.Parent = plotModel
		self._visualFoldersByPlotId[plotId] = visualFolder

		local basePart = if plotModel:IsA("Model") then plotModel.PrimaryPart else nil
		local origin = if basePart and basePart:IsA("BasePart") then basePart.CFrame else CFrame.new()

		local stageIdx = math.clamp(summary.houseLevel or 1, 1, 8)
		local stage = HOUSE_STAGE_SPECS[stageIdx]
		local isOwner = (summary.ownerUserId == localUserId)
		local ownerTag = if isOwner then "[내 가게] " else "[옆 가게] "

		local building = Instance.new("Part")
		building.Name = "HouseStage_" .. tostring(stageIdx)
		building.Anchored = true
		building.CanCollide = true
		building.Size = stage.size
		building.CFrame = origin * CFrame.new(0, stage.size.Y * 0.5 + 0.5, 4)
		building.Color = if summary.shopSkinId and SHOP_SKIN_COLORS[summary.shopSkinId]
			then SHOP_SKIN_COLORS[summary.shopSkinId]
			else stage.color
		building.Material = Enum.Material.SmoothPlastic
		building.Parent = visualFolder
		makeBillboardLabel(building, string.format("%sLv.%d %s", ownerTag, stageIdx, stage.name), if isOwner then Color3.fromRGB(255, 230, 120) else Color3.new(1, 1, 1), stage.size.Y * 0.5 + 2.5)

		local slotsFolder = plotModel:FindFirstChild("BalloonSlots")
		for _, b in ipairs(summary.balloons or {}) do
			local slotPart = if slotsFolder then slotsFolder:FindFirstChild(b.slotId) else nil
			if slotPart and slotPart:IsA("BasePart") then
				local balloonPart = Instance.new("Part")
				balloonPart.Name = "Balloon_" .. b.balloonId
				balloonPart.Anchored = true
				balloonPart.CanCollide = false
				balloonPart.Shape = if b.balloonId == "dancing_air_sign" then Enum.PartType.Cylinder else Enum.PartType.Ball
				balloonPart.Size = if b.balloonId == "giant_bungeoppang" then Vector3.new(4.5, 4.5, 4.5) else Vector3.new(3, 3, 3)
				local baseCF = slotPart.CFrame * CFrame.new(0, 5.5, 0)
				balloonPart.CFrame = baseCF
				balloonPart.Color = (b.skinId and BALLOON_COLORS[b.skinId]) or BALLOON_COLORS[b.balloonId] or Color3.fromRGB(255, 200, 120)
				balloonPart.Material = Enum.Material.Neon
				balloonPart.Parent = visualFolder
				makeBillboardLabel(balloonPart, b.balloonId, Color3.fromRGB(255, 240, 180), 3)

				table.insert(self._animatedParts, {
					part = balloonPart,
					baseCFrame = baseCF,
					mode = if b.balloonId == "dancing_air_sign" then "dance" else "float",
				})
			end
		end

		for idx, w in ipairs(summary.workers or {}) do
			local workerPart = Instance.new("Part")
			workerPart.Name = "Worker_" .. w.workerId
			workerPart.Anchored = true
			workerPart.CanCollide = false
			workerPart.Size = Vector3.new(2, 4.5, 2)
			workerPart.CFrame = origin * CFrame.new(-7 + (idx - 1) * 3.5, 2.75, -9)
			workerPart.Color = RARITY_COLORS[w.rarityId] or Color3.fromRGB(200, 200, 200)
			workerPart.Parent = visualFolder
			makeBillboardLabel(workerPart, string.format("[%s] %s", w.rarityId, w.workerId), workerPart.Color, 3.2)
		end

		if recipeAnchor and recipeAnchor:IsA("BasePart") then
			if isOwner then
				self:_ensurePrompt(recipeAnchor, "레시피 관리", "내 레시피 보관함", function()
					self._store:setActiveMenu("Recipes")
				end)
			else
				self:_ensurePrompt(recipeAnchor, "레시피 조사", "옆 가게 보관함 (약탈)", function()
					self:_openRaidInspect(plotId, "recipe")
				end)
			end
		end

		if materialAnchor and materialAnchor:IsA("BasePart") then
			if isOwner then
				self:_ensurePrompt(materialAnchor, "재료 구매", "내 재료 창고", function()
					self._store:setActiveMenu("Materials")
				end)
			else
				self:_ensurePrompt(materialAnchor, "재료 조사", "옆 가게 창고 (약탈)", function()
					self:_openRaidInspect(plotId, "material")
				end)
			end
		end
	end
end

function WorldRenderer:_openRaidInspect(plotId: string, kind: "recipe" | "material")
	self._net:request("Raid.Inspect", { plotId = plotId, kind = kind }, function(result: any)
		if result.ok and typeof(result.data) == "table" then
			self._store.raidInspectState = {
				plotId = plotId,
				kind = kind,
				targets = result.data.targets or {},
			}
			self._store:setActiveMenu("RaidInspect")
		end
	end, "Raid.Inspect:" .. plotId .. ":" .. kind)
end

function WorldRenderer:playSaleFx(fx: any)
	if typeof(fx) ~= "table" or typeof(fx.saleId) ~= "string" then
		return
	end
	if self._seenSaleIds[fx.saleId] then
		return
	end
	self._seenSaleIds[fx.saleId] = true

	local activePlot = self._store:getPlotById(fx.plotId)
	if not activePlot or activePlot.assignmentId ~= fx.assignmentId then
		return
	end

	if self._activeSaleNpcs >= MAX_CONCURRENT_SALE_NPCS then
		return
	end

	local worldRoot = Workspace:FindFirstChild("TycoonWorld")
	local plotsFolder = if worldRoot then worldRoot:FindFirstChild("Plots") else nil
	local plotModel = if plotsFolder then plotsFolder:FindFirstChild(fx.plotId) else nil
	local basePart = if plotModel and plotModel:IsA("Model") then plotModel.PrimaryPart else nil
	if not basePart or not basePart:IsA("BasePart") then
		return
	end

	local localPlayer = Players.LocalPlayer
	local char = if localPlayer then localPlayer.Character else nil
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
	if hrp and hrp:IsA("BasePart") then
		if (hrp.Position - basePart.Position).Magnitude > MAX_SALE_FX_DISTANCE then
			return
		end
	end

	local tier = CUSTOMER_TIERS[fx.customerTierId] or CUSTOMER_TIERS.normal
	self._activeSaleNpcs += 1

	local npc = Instance.new("Part")
	npc.Name = "SaleNpc_" .. fx.customerTierId
	npc.Anchored = true
	npc.CanCollide = false
	npc.Size = Vector3.new(2, 4.5, 2)
	npc.Color = tier.color
	npc.Material = Enum.Material.SmoothPlastic
	npc.CFrame = basePart.CFrame * CFrame.new(math.random(-6, 6), 2.75, -18)
	npc.Parent = Workspace

	makeBillboardLabel(npc, string.format("%s x%d", tier.label, fx.quantity or 1), tier.color, 3.2)

	if tier.particle then
		local emitter = Instance.new("ParticleEmitter")
		emitter.Rate = 18
		emitter.Lifetime = NumberRange.new(0.4, 0.8)
		emitter.Speed = NumberRange.new(2, 5)
		emitter.Color = ColorSequence.new(tier.color)
		emitter.Parent = npc
	end

	local targetCF = basePart.CFrame * CFrame.new(0, 2.75, -10.5)
	local tween = TweenService:Create(npc, TweenInfo.new(1.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), {
		CFrame = targetCF,
	})
	tween:Play()
	tween.Completed:Connect(function()
		task.delay(0.8, function()
			if npc and npc.Parent then
				npc:Destroy()
			end
			self._activeSaleNpcs = math.max(0, self._activeSaleNpcs - 1)
		end)
	end)
end

return WorldRenderer
