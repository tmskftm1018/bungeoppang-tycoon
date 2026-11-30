--!strict
-- src/client/WorldRenderer.luau
-- C 소유: PublicWorld(가게 8단계/풍선/스킨/알바생) 렌더링 + SaleFx NPC 연출 + 월드 상호작용 프롬프트

local Players = game:GetService("Players")
local RunService = game:GetService("RunService")
local TweenService = game:GetService("TweenService")
local Workspace = game:GetService("Workspace")
local Labels = require(script.Parent.UI.Labels)

local WorldRenderer = {}
WorldRenderer.__index = WorldRenderer

local MAX_CONCURRENT_SALE_NPCS = 16
local MAX_SALE_FX_DISTANCE = 112
local DETAIL_ENTER_RADIUS = 132
local DETAIL_EXIT_RADIUS = 158

local CUSTOMER_TIERS: { [string]: { label: string, color: Color3, particle: boolean } } = {
	normal = { label = "손님", color = Color3.fromRGB(220, 220, 220), particle = false },
	good = { label = "우수 손님", color = Color3.fromRGB(110, 175, 255), particle = true },
	vip = { label = "VIP 손님", color = Color3.fromRGB(255, 195, 65), particle = true },
	legendary = { label = "전설 손님", color = Color3.fromRGB(177, 103, 247), particle = true },
	hidden = { label = "히든 손님", color = Color3.fromRGB(235, 105, 255), particle = true },
}

local HOUSE_STAGE_SPECS = {
	[1] = { name = "노점", size = Vector3.new(10, 6, 8), color = Color3.fromRGB(205, 165, 120) },
	[2] = { name = "포장마차", size = Vector3.new(12, 7, 10), color = Color3.fromRGB(215, 130, 95) },
	[3] = { name = "붕어빵 전문점", size = Vector3.new(15, 9, 12), color = Color3.fromRGB(225, 195, 140) },
	[4] = { name = "대형 붕어빵 매장", size = Vector3.new(18, 11, 14), color = Color3.fromRGB(165, 195, 225) },
	[5] = { name = "복합 음식점", size = Vector3.new(20, 13, 16), color = Color3.fromRGB(235, 175, 195) },
	[6] = { name = "붕어빵 공장", size = Vector3.new(22, 16, 18), color = Color3.fromRGB(170, 150, 230) },
	[7] = { name = "프랜차이즈 본사", size = Vector3.new(24, 21, 20), color = Color3.fromRGB(120, 175, 215) },
	[8] = { name = "글로벌 기업", size = Vector3.new(26, 28, 22), color = Color3.fromRGB(245, 205, 95) },
}

local SHOP_SKIN_COLORS: { [string]: Color3 } = {
	shop_classic = Color3.fromRGB(195, 145, 95),
	shop_neon = Color3.fromRGB(85, 235, 255),
	shop_hanok = Color3.fromRGB(145, 85, 70),
	shop_skin_winter = Color3.fromRGB(170, 229, 250),
	vip_market = Color3.fromRGB(255, 198, 78),
	franchise_headquarters = Color3.fromRGB(48, 87, 142),
}

local BALLOON_COLORS: { [string]: Color3 } = {
	basic_bungeoppang = Color3.fromRGB(230, 165, 85),
	giant_bungeoppang = Color3.fromRGB(240, 135, 70),
	dancing_air_sign = Color3.fromRGB(255, 95, 130),
	golden_bungeoppang = Color3.fromRGB(255, 215, 65),
	rainbow_bungeoppang = Color3.fromRGB(170, 120, 255),
	balloon_skin_pastel = Color3.fromRGB(255, 195, 220),
	balloon_skin_gold_foil = Color3.fromRGB(255, 225, 105),
	balloon_skin_winter = Color3.fromRGB(174, 228, 255),
}

local RARITY_COLORS: { [string]: Color3 } = {
	common = Color3.fromRGB(200, 200, 200),
	uncommon = Color3.fromRGB(115, 220, 130),
	rare = Color3.fromRGB(95, 165, 255),
	epic = Color3.fromRGB(190, 105, 255),
	legendary = Color3.fromRGB(255, 195, 65),
	mythic = Color3.fromRGB(250, 100, 151),
	hidden = Color3.fromRGB(125, 255, 236),
}

local ROLE_COLORS: { [string]: Color3 } = {
	cook = Color3.fromRGB(245, 240, 224), seller = Color3.fromRGB(225, 112, 85),
	materials = Color3.fromRGB(107, 161, 95), guard = Color3.fromRGB(55, 79, 126),
	manager = Color3.fromRGB(138, 91, 172), business = Color3.fromRGB(73, 96, 120),
	collector = Color3.fromRGB(84, 165, 160),
}

function WorldRenderer.new(store: any, net: any)
	local self = setmetatable({}, WorldRenderer)
	self._store = store
	self._net = net
	self._visualFoldersByPlotId = {} :: { [string]: Folder }
	self._plotKeys = {} :: { [string]: string }
	self._plotsById = {} :: { [string]: Instance }
	self._animations = {} :: { { object: Model, baseCFrame: CFrame, mode: string } }
	self._activeSaleNpcs = 0
	self._seenSaleIds = {} :: { [string]: boolean }
	self._saleIds = {} :: {string}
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

	local lastAnimation, lastWorldRefresh = 0, 0
	self._renderConn = RunService.Heartbeat:Connect(function()
		local t = os.clock()
		if t - lastWorldRefresh >= 0.4 then
			lastWorldRefresh = t
			self:renderPublicWorld(self._store.publicWorld)
		end
		if t - lastAnimation < 0.05 then return end
		lastAnimation = t
		local camera = Workspace.CurrentCamera
		for i = #self._animations, 1, -1 do
			local item = self._animations[i]
			if not item.object.Parent then
				table.remove(self._animations, i)
			elseif camera and (camera.CFrame.Position - item.baseCFrame.Position).Magnitude > 115 then
				continue
			elseif item.mode == "dance" then
				local sway = math.sin(t * 5) * math.rad(14)
				local bob = math.abs(math.sin(t * 5)) * 0.6
				item.object:PivotTo(item.baseCFrame * CFrame.new(0, bob, 0) * CFrame.Angles(0, 0, sway))
			elseif item.mode == "work" then
				item.object:PivotTo(item.baseCFrame * CFrame.new(math.sin(t * 2) * 0.5, 0, 0) * CFrame.Angles(0, math.sin(t * 2) * 0.3, 0))
			else
				local bob = math.sin(t * 2.5) * 0.5
				item.object:PivotTo(item.baseCFrame * CFrame.new(0, bob, 0))
				if item.mode == "rainbow" then
					local body = item.object:FindFirstChild("FishBody")
					if body and body:IsA("BasePart") then
						body.Color = Color3.fromHSV((t * 0.16) % 1, 0.55, 1)
					end
				end
			end
		end
	end)
end

function WorldRenderer:_bindPlazaPrompts()
	local worldRoot = Workspace:FindFirstChild("TycoonWorld")
	if not worldRoot then
		return
	end

	local plaza = worldRoot:FindFirstChild("Plaza")
	if plaza then
		for _, kiosk in ipairs(plaza:GetChildren()) do
			local menuId = kiosk:GetAttribute("MenuId")
			local displayLabel = (kiosk:GetAttribute("DisplayLabel") :: string?) or (menuId :: string?)
			if typeof(menuId) == "string" and kiosk:IsA("BasePart") and not kiosk:FindFirstChild("TycoonPrompt") then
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
	bb.MaxDistance = 65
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

local function decorative(parent: Instance, name: string, size: Vector3, cf: CFrame, color: Color3, shape: Enum.PartType?): Part
	local part = Instance.new("Part")
	part.Name, part.Size, part.CFrame, part.Color = name, size, cf, color
	part.Material = Enum.Material.SmoothPlastic
	part.Shape = shape or Enum.PartType.Block
	part.Anchored, part.CanCollide, part.CanQuery, part.CanTouch = true, false, false, false
	part.Parent = parent
	return part
end

local function originFor(plot: Instance): CFrame?
	local base = if plot:IsA("Model") then plot.PrimaryPart or plot:FindFirstChild("PlotBase") else nil
	return if base and base:IsA("BasePart") then base.CFrame else nil
end

local function renderKey(summary): string
	if not summary then return "-" end
	local values = { summary.assignmentId, tostring(summary.houseLevel), summary.shopSkinId or "",
		summary.machineSkinId or "", tostring(summary.franchiseCount or 0), summary.title or "" }
	for _, item in ipairs(summary.balloons or {}) do table.insert(values, item.slotId .. item.balloonId .. (item.skinId or "")) end
	for _, item in ipairs(summary.workers or {}) do table.insert(values, item.slotId .. item.workerId .. item.rarityId .. (item.skinId or "")) end
	return table.concat(values, "|")
end

local function makeCharacter(parent: Instance, name: string, cf: CFrame, outfit: Color3, accent: Color3): (Model, Part)
	local character = Instance.new("Model")
	character.Name, character.WorldPivot = name, cf
	local root = decorative(character, "Apron", Vector3.new(1.7, 1.8, 0.9), cf * CFrame.new(0, 2, 0), outfit)
	decorative(character, "Head", Vector3.new(1.15, 1.15, 1.15), cf * CFrame.new(0, 3.42, 0), Color3.fromRGB(241, 188, 143), Enum.PartType.Ball)
	decorative(character, "Cap", Vector3.new(1.22, 0.35, 1.22), cf * CFrame.new(0, 4, 0), accent)
	for _, side in ipairs({ -1, 1 }) do
		decorative(character, "Sleeve", Vector3.new(0.48, 1.45, 0.65), cf * CFrame.new(side * 1.03, 2.15, 0), outfit)
		decorative(character, "Leg", Vector3.new(0.57, 1.25, 0.62), cf * CFrame.new(side * 0.45, 0.65, 0), Color3.fromRGB(54, 48, 46))
	end
	character.Parent = parent
	return character, root
end

local function renderShop(parent, origin: CFrame, stageIdx: number, summary, isOwner: boolean)
	local style = HOUSE_STAGE_SPECS[stageIdx]
	local size = style.size
	local accent = SHOP_SKIN_COLORS[summary.shopSkinId or ""] or style.color
	local brown = Color3.fromRGB(82, 48, 34)
	local cream = Color3.fromRGB(244, 219, 163)
	local lift = math.min(10, size.Y)
	local center = origin * CFrame.new(0, 0, 4)
	decorative(parent, "Mat", Vector3.new(size.X + 1, 0.2, size.Z + 2), center * CFrame.new(0, 0.6, 0), cream)
	decorative(parent, "Counter", Vector3.new(size.X - 1, 2.5, 1.65), center * CFrame.new(0, 1.75, -size.Z * 0.4), brown)
	decorative(parent, "CounterTop", Vector3.new(size.X, 0.27, 2.15), center * CFrame.new(0, 3.12, -size.Z * 0.4), cream)
	for _, x in ipairs({ -size.X / 2 + 0.5, size.X / 2 - 0.5 }) do
		decorative(parent, "Post", Vector3.new(0.45, lift, 0.45), center * CFrame.new(x, lift / 2, -size.Z / 2 + 0.5), brown)
	end
	local roof = decorative(parent, "Awning", Vector3.new(size.X + 2, 0.7, size.Z + 2), center * CFrame.new(0, lift + 0.25, 0), accent)
	if stageIdx <= 3 then
		for x = -1, 1 do
			decorative(parent, "AwningStripe", Vector3.new(size.X / 7, 0.12, size.Z + 2), roof.CFrame * CFrame.new(x * size.X / 3, 0.4, 0), cream)
		end
	else
		local upper = decorative(parent, "UpperStore", Vector3.new(size.X - 1, size.Y - lift + 0.7, size.Z - 1),
			center * CFrame.new(0, (size.Y + lift) / 2 + 0.7, 0), accent)
		for column = -1, 1 do
			decorative(parent, "Glass", Vector3.new(size.X / 5, math.min(upper.Size.Y * 0.65, 6), 0.15),
				upper.CFrame * CFrame.new(column * size.X / 3.5, 0, -upper.Size.Z / 2 - 0.1), Color3.fromRGB(111, 181, 201))
		end
	end
	local lines = 1 + math.floor((stageIdx - 1) / 2)
	local machineColor = if summary.machineSkinId == "machine_skin_winter" then Color3.fromRGB(170, 225, 255)
		elseif summary.machineSkinId == "machine_copper" then Color3.fromRGB(206, 125, 69) else Color3.fromRGB(65, 56, 49)
	for index = 1, lines do
		local pos = center * CFrame.new((index - (lines + 1) * 0.5) * 2.2, 3.45, -size.Z * 0.4)
		decorative(parent, "Iron_" .. index, Vector3.new(1.85, 0.4, 1.42), pos, machineColor)
		decorative(parent, "Bungeoppang_" .. index, Vector3.new(1.25, 0.18, 0.65), pos * CFrame.new(0, 0.28, 0), Color3.fromRGB(223, 148, 67), Enum.PartType.Ball)
	end
	local label = (if isOwner then "내 가게 · " else "") .. style.name
	if (summary.franchiseCount or 0) > 0 then label ..= string.format(" · %d개 지점", summary.franchiseCount) end
	if summary.title then label ..= " · " .. summary.title end
	makeBillboardLabel(roof, label, cream, 1.8)
end

local function renderBalloon(parent: Instance, b, baseCF: CFrame): Model
	local model = Instance.new("Model")
	model.Name, model.WorldPivot = "Balloon_" .. b.balloonId, baseCF
	local color = BALLOON_COLORS[b.skinId or b.balloonId] or BALLOON_COLORS[b.balloonId]
	local primary
	if b.balloonId == "dancing_air_sign" then
		primary = decorative(model, "Tube", Vector3.new(6.2, 1.7, 1.7), baseCF * CFrame.Angles(0, 0, math.pi / 2), color, Enum.PartType.Cylinder)
		for _, side in ipairs({ -1, 1 }) do
			decorative(model, "Arm", Vector3.new(2.7, 0.55, 0.55), baseCF * CFrame.new(side * 1.4, 1, 0) * CFrame.Angles(0, 0, side * 0.55), color, Enum.PartType.Cylinder)
		end
	else
		local scale = if b.balloonId == "giant_bungeoppang" then 1.45 else 1
		primary = decorative(model, "FishBody", Vector3.new(4, 2.55, 1.6) * scale, baseCF, color, Enum.PartType.Ball)
		for _, side in ipairs({ -1, 1 }) do
			decorative(model, "Tail", Vector3.new(2, 0.9, 1) * scale, baseCF * CFrame.new(-2.1 * scale, side * 0.48, 0)
				* CFrame.Angles(0, 0, side * -0.44), color, Enum.PartType.Ball)
		end
		decorative(model, "Eye", Vector3.new(0.26, 0.26, 0.16), baseCF * CFrame.new(1.15 * scale, 0.35, -0.72 * scale), Color3.fromRGB(66, 46, 29), Enum.PartType.Ball)
		decorative(model, "Tether", Vector3.new(0.06, 3.5, 0.06), baseCF * CFrame.new(0, -2.45, 0), Color3.fromRGB(230, 223, 192))
	end
	if b.balloonId == "golden_bungeoppang" or b.balloonId == "rainbow_bungeoppang" then
		primary.Material = Enum.Material.Neon
		local light = Instance.new("PointLight")
		light.Color, light.Range, light.Brightness = color, 10, 0.8
		light.Parent = primary
	end
	if b.balloonId == "rainbow_bungeoppang" and not b.skinId then
		for index = -2, 2 do
			decorative(model, "RainbowBand", Vector3.new(0.57, 2, 0.28), baseCF * CFrame.new(index * 0.51, 0, -0.69),
				Color3.fromHSV((index + 2) / 6, 0.7, 1), Enum.PartType.Ball)
		end
		local glints = Instance.new("ParticleEmitter")
		glints.Rate = 5
		glints.Speed = NumberRange.new(0.5, 1.8)
		glints.Lifetime = NumberRange.new(0.45, 0.85)
		glints.Color = ColorSequence.new(Color3.fromRGB(255, 152, 222), Color3.fromRGB(116, 225, 255))
		glints.Parent = primary
	end
	model.Parent = parent
	makeBillboardLabel(primary, Labels.name(b.balloonId), Color3.fromRGB(255, 240, 180), 2.2)
	return model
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

	local localPlayer = Players.LocalPlayer
	local localUserId = if localPlayer then localPlayer.UserId else -1
	local character = if localPlayer then localPlayer.Character else nil
	local rootPart = if character then character:FindFirstChild("HumanoidRootPart") else nil
	local position = if rootPart and rootPart:IsA("BasePart") then rootPart.Position else nil

	for plotId, model in pairs(self._plotsById) do
		if model.Parent ~= plotsFolder then
			local visuals = self._visualFoldersByPlotId[plotId]
			if visuals then visuals:Destroy() end
			self._visualFoldersByPlotId[plotId], self._plotKeys[plotId], self._plotsById[plotId] = nil, nil, nil
		end
	end
	for _, plotModel in ipairs(plotsFolder:GetChildren()) do
		local plotId = (plotModel:GetAttribute("PlotId") :: string?) or plotModel.Name
		self._plotsById[plotId] = plotModel
		local origin = originFor(plotModel)
		if not origin then continue end
		local summary = occupiedByPlotId[plotId]
		local distance = if position then (position - origin.Position).Magnitude else math.huge
		local detailRadius = if self._visualFoldersByPlotId[plotId] then DETAIL_EXIT_RADIUS else DETAIL_ENTER_RADIUS
		if distance > detailRadius then summary = nil end
		local key = renderKey(summary)
		if self._plotKeys[plotId] == key then continue end
		self._plotKeys[plotId] = key
		local oldVisuals = self._visualFoldersByPlotId[plotId]
		if oldVisuals then
			oldVisuals:Destroy()
			self._visualFoldersByPlotId[plotId] = nil
		end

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

		local stageIdx = math.clamp(summary.houseLevel or 1, 1, 8)
		local isOwner = (summary.ownerUserId == localUserId)
		renderShop(visualFolder, origin, stageIdx, summary, isOwner)

		local slotsFolder = plotModel:FindFirstChild("BalloonSlots")
		for _, b in ipairs(summary.balloons or {}) do
			local slotPart = if slotsFolder then slotsFolder:FindFirstChild(b.slotId) else nil
			if slotPart and slotPart:IsA("BasePart") then
				local baseCF = slotPart.CFrame * CFrame.new(0, 5.5, 0)
				local balloon = renderBalloon(visualFolder, b, baseCF)
				table.insert(self._animations, {
					object = balloon,
					baseCFrame = baseCF,
					mode = if b.balloonId == "dancing_air_sign" then "dance"
						elseif b.balloonId == "rainbow_bungeoppang" and not b.skinId then "rainbow" else "float",
				})
			end
		end

		for idx, w in ipairs(summary.workers or {}) do
			local role = w.workerId:match("^([^_]+)_") or ""
			local outfit = if w.skinId == "worker_skin_winter" then Color3.fromRGB(172, 216, 245)
				elseif w.skinId == "worker_apron" then Color3.fromRGB(228, 162, 87)
				else ROLE_COLORS[role] or Color3.fromRGB(154, 137, 121)
			local rarity = RARITY_COLORS[w.rarityId] or RARITY_COLORS.common
			local cf = origin * CFrame.new(-7.5 + ((idx - 1) % 4) * 4, 0.55, 1.5 + math.floor((idx - 1) / 4) * 4)
			local character, torso = makeCharacter(visualFolder, "Worker_" .. w.workerId, cf, outfit, rarity)
			makeBillboardLabel(torso, Labels.worker(w.workerId, w.rarityId), rarity, 2.5)
			if w.rarityId == "legendary" or w.rarityId == "mythic" or w.rarityId == "hidden" then
				local glow = Instance.new("Highlight")
				glow.FillTransparency, glow.OutlineTransparency, glow.OutlineColor = 0.9, 0.15, rarity
				glow.DepthMode, glow.Parent = Enum.HighlightDepthMode.Occluded, character
			end
			table.insert(self._animations, { object = character, baseCFrame = cf, mode = "work" })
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
	table.insert(self._saleIds, fx.saleId)
	if #self._saleIds > 256 then self._seenSaleIds[table.remove(self._saleIds, 1)] = nil end

	local activePlot = self._store:getPlotById(fx.plotId)
	if not activePlot or activePlot.assignmentId ~= fx.assignmentId then
		return
	end

	if self._activeSaleNpcs >= MAX_CONCURRENT_SALE_NPCS then
		return
	end

	local worldRoot = Workspace:FindFirstChild("TycoonWorld")
	local plotsFolder = if worldRoot then worldRoot:FindFirstChild("Plots") else nil
	local plotModel = self._plotsById[fx.plotId] or (if plotsFolder then plotsFolder:FindFirstChild(fx.plotId) else nil)
	local origin = if plotModel then originFor(plotModel) else nil
	if not origin then
		return
	end

	local localPlayer = Players.LocalPlayer
	local char = if localPlayer then localPlayer.Character else nil
	local hrp = if char then char:FindFirstChild("HumanoidRootPart") else nil
	if hrp and hrp:IsA("BasePart") then
		if (hrp.Position - origin.Position).Magnitude > MAX_SALE_FX_DISTANCE then
			return
		end
	end

	local tier = CUSTOMER_TIERS[fx.customerTierId] or CUSTOMER_TIERS.normal
	self._activeSaleNpcs += 1

	local from = origin * CFrame.new(math.random(-5, 5), 0.55, -18) * CFrame.Angles(0, math.pi, 0)
	local stage = HOUSE_STAGE_SPECS[math.clamp(activePlot.houseLevel or 1, 1, 8)]
	local target = origin * CFrame.new(0, 0.55, 2.6 - stage.size.Z * 0.4) * CFrame.Angles(0, math.pi, 0)
	local npc, torso = makeCharacter(Workspace, "SaleNpc_" .. tier.label, from, tier.color:Lerp(Color3.fromRGB(60, 58, 57), 0.34), tier.color)
	makeBillboardLabel(torso, string.format("%s · %d개", tier.label, fx.quantity or 1), tier.color, 2.5)

	local emitter
	if tier.particle then
		emitter = Instance.new("ParticleEmitter")
		emitter.Rate = 0
		emitter.Lifetime = NumberRange.new(0.4, 0.8)
		emitter.Speed = NumberRange.new(2, 5)
		emitter.SpreadAngle = Vector2.new(110, 110)
		emitter.LightEmission = 0.7
		emitter.Color = if fx.customerTierId == "hidden" then ColorSequence.new({
			ColorSequenceKeypoint.new(0, Color3.fromRGB(255, 126, 172)),
			ColorSequenceKeypoint.new(0.5, Color3.fromRGB(255, 231, 103)),
			ColorSequenceKeypoint.new(1, Color3.fromRGB(96, 231, 255)),
		}) elseif fx.customerTierId == "legendary" then ColorSequence.new(tier.color, Color3.fromRGB(255, 209, 95))
			else ColorSequence.new(tier.color)
		emitter.Parent = torso
		emitter:Emit(if fx.customerTierId == "good" then 5 else 14)
	end

	local pose = Instance.new("CFrameValue")
	pose.Value, pose.Parent = from, npc
	pose:GetPropertyChangedSignal("Value"):Connect(function()
		if npc.Parent then npc:PivotTo(pose.Value) end
	end)
	local tween = TweenService:Create(pose, TweenInfo.new(1.2, Enum.EasingStyle.Quad, Enum.EasingDirection.Out), { Value = target })
	tween.Completed:Once(function()
		if emitter and emitter.Parent then emitter:Emit(if fx.customerTierId == "hidden" then 25 else 10) end
		task.delay(0.85, function()
			if npc and npc.Parent then
				npc:Destroy()
			end
			self._activeSaleNpcs = math.max(0, self._activeSaleNpcs - 1)
		end)
	end)
	tween:Play()
end

return WorldRenderer
