--!strict
local Layout = require(script.Parent.Layout)
local Catalog = require(script.Parent.Catalog)

local Map = {}

local function label(parent: BasePart, text: string, offset: number)
	local board = Instance.new("BillboardGui")
	board.Name = "WorldLabel"
	board.Size = UDim2.fromOffset(158, 34)
	board.StudsOffsetWorldSpace = Vector3.new(0, offset, 0)
	board.MaxDistance = 85
	local title = Instance.new("TextLabel")
	title.Size = UDim2.fromScale(1, 1)
	title.BackgroundColor3 = Color3.fromRGB(36, 30, 27)
	title.BackgroundTransparency = 0.2
	title.TextColor3 = Color3.fromRGB(255, 245, 222)
	title.TextScaled = true
	title.Font = Enum.Font.GothamBold
	title.Text = text
	title.Parent = board
	local rounded = Instance.new("UICorner")
	rounded.CornerRadius = UDim.new(0, 8)
	rounded.Parent = title
	board.Parent = parent
end

local function folder(parent: Instance, name: string): Folder
	local result = Instance.new("Folder")
	result.Name, result.Parent = name, parent
	return result
end

local function part(parent: Instance, name: string, cf: CFrame, size: Vector3, color: Color3, collidable: boolean, hidden: boolean?): Part
	local result = Instance.new("Part")
	result.Name, result.CFrame, result.Size, result.Color = name, cf, size, color
	result.Anchored, result.CanCollide, result.CanTouch = true, collidable, false
	result.CastShadow = false
	result.Material = Enum.Material.SmoothPlastic
	result.TopSurface, result.BottomSurface = Enum.SurfaceType.Smooth, Enum.SurfaceType.Smooth
	if hidden then
		result.Transparency, result.CanQuery = 1, false
	end
	result.Parent = parent
	return result
end

local function create()
	local root = Instance.new("Folder")
	root.Name = "TycoonWorld"
	local plaza = folder(root, "Plaza")
	local streets = folder(root, "Streets")
	local plots = folder(root, "Plots")
	folder(root, "Layout50")

	for _, floor in ipairs(Layout.floors) do
		local isGround = floor.id == "Ground"
		local y = if isGround then -0.6 elseif floor.id == "CentralPlaza" then 0.28 else 0.14
		part(streets, floor.id, CFrame.new(floor.x, y, floor.z), Vector3.new(floor.sx, if isGround then 1 else 0.24, floor.sz), floor.color, true)
	end
	for _, district in ipairs(Layout.districts) do
		local x, z = district.x, district.z
		part(streets, district.id .. "_Lane", CFrame.new(x, 0.14, z), Vector3.new(218, 0.24, 30), district.color:Lerp(Color3.new(1, 1, 1), 0.53), true)
		part(streets, district.id .. "_Walk", CFrame.new(x + 110, 0.14, (z + math.sign(z) * 75) / 2), Vector3.new(12, 0.24, 95), Color3.fromRGB(182, 170, 149), true)
		part(streets, district.id .. "_Sign", CFrame.new(x + 104, 2.5, z - 9), Vector3.new(3, 5, 2), district.color, true)
		part(streets, district.id .. "_Portal", CFrame.new(x + 96, 1.5, z + 8), Vector3.new(4, 3, 4), district.color, false)
	end
	part(plaza, "HomePortal", CFrame.new(0, 1.5, 38), Vector3.new(5, 3, 5), Color3.fromRGB(80, 148, 152), false)
	for _, kiosk in ipairs(Layout.kiosks) do
		part(plaza, kiosk.id, CFrame.new(kiosk.x, 2.9, kiosk.z), Vector3.new(12, 5, 9), kiosk.color, true)
	end
	local spawn = Instance.new("SpawnLocation")
	spawn.Name = "PlazaSpawn"
	spawn.Anchored, spawn.Transparency, spawn.CanCollide, spawn.Duration = true, 1, false, 0
	spawn.Size, spawn.CFrame = Vector3.new(12, 1, 12), CFrame.new(0, 0.5, 0)
	spawn.Parent = root

	Layout.eachPlot(function(id, origin, tint, district)
		local model = Instance.new("Model")
		model.Name = id
		local base = part(model, "PlotBase", origin, Vector3.new(Layout.BASE_SIZE, 1, Layout.BASE_SIZE), Color3.fromRGB(225, 218, 192):Lerp(tint, 0.18), true)
		part(model, "FrontTrim", origin * CFrame.new(0, 0.52, -18.25), Vector3.new(38, 0.12, 1.25), tint, false)
		part(model, "SpawnPoint", origin * CFrame.new(0, 3, -12) * CFrame.Angles(0, math.pi, 0), Vector3.new(4, 1, 4), tint, false, true)
		part(model, "RecipeAnchor", origin * CFrame.new(-14.5, 2.5, -8), Vector3.new(3, 4, 3), Color3.fromRGB(240, 175, 80), true)
		part(model, "MaterialAnchor", origin * CFrame.new(14.5, 2.5, -8), Vector3.new(3, 4, 3), Color3.fromRGB(120, 185, 115), true)
		local slots = folder(model, "BalloonSlots")
		for index, slot in ipairs(Catalog.BALLOON_SLOTS) do
			part(slots, slot.id, origin * CFrame.new((index - 2.5) * 6.5, 0.75, -15), Vector3.new(3, 0.5, 3), Color3.fromRGB(235, 220, 150), false)
		end
		model.PrimaryPart = base
		model.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
		model.Parent = plots
	end)
	return root
end

function Map.ensure(world: Workspace): Folder
	local root = world:FindFirstChild("TycoonWorld")
	if not root or not root:IsA("Folder") or not root:FindFirstChild("Layout50") then
		-- Use a generated map in Studio installs that still have the six-stall prototype.
		if root then root:Destroy() end
		local oldSpawn = world:FindFirstChild("PlazaSpawn")
		if oldSpawn then oldSpawn:Destroy() end
		root = create()
		root.Parent = world
	end
	local plaza = assert(root:FindFirstChild("Plaza"))
	local streets = assert(root:FindFirstChild("Streets"))
	local plots = assert(root:FindFirstChild("Plots"))
	for _, kiosk in ipairs(Layout.kiosks) do
		local stand = assert(plaza:FindFirstChild(kiosk.id)) :: BasePart
		stand:SetAttribute("MenuId", kiosk.id)
		stand:SetAttribute("DisplayLabel", kiosk.label)
		label(stand, kiosk.label, 3.6)
	end
	for _, district in ipairs(Layout.districts) do
		label(assert(streets:FindFirstChild(district.id .. "_Sign")) :: BasePart, district.id .. "상권", 3.5)
	end

	Layout.eachPlot(function(id, _, _, district)
		local plot = assert(plots:FindFirstChild(id)) :: Model
		plot:SetAttribute("PlotId", id)
		plot:SetAttribute("District", district)
		plot.PrimaryPart = assert(plot:FindFirstChild("PlotBase")) :: BasePart
		plot.ModelStreamingMode = Enum.ModelStreamingMode.Atomic
	end)
	return root
end

return Map
