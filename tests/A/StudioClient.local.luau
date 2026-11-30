local Players = game:GetService("Players")
local ReplicatedStorage = game:GetService("ReplicatedStorage")
local HttpService = game:GetService("HttpService")
local player = Players.LocalPlayer
local remotes = ReplicatedStorage:WaitForChild("TycoonRemotes")
local action = remotes:WaitForChild("Action")
local update = remotes:WaitForChild("Update")
local contract = require(ReplicatedStorage:WaitForChild("TycoonShared"):WaitForChild("Contract"))

local screen = Instance.new("ScreenGui")
screen.Name = "A_DevelopmentHud"
screen.ResetOnSpawn = false
screen.Parent = player:WaitForChild("PlayerGui")

local panel = Instance.new("Frame")
panel.Position = UDim2.fromOffset(16, 18)
panel.Size = UDim2.fromOffset(344, 280)
panel.BackgroundColor3 = Color3.fromRGB(37, 34, 30)
panel.Parent = screen
local radius = Instance.new("UICorner")
radius.CornerRadius = UDim.new(0, 10)
radius.Parent = panel

local function label(y, height, size, initial, color)
	local item = Instance.new("TextLabel")
	item.BackgroundTransparency = 1
	item.Position = UDim2.fromOffset(16, y)
	item.Size = UDim2.new(1, -32, 0, height)
	item.Font = Enum.Font.GothamMedium
	item.TextXAlignment = Enum.TextXAlignment.Left
	item.TextSize = size
	item.TextColor3 = color
	item.Text = initial
	item.Parent = panel
	return item
end

local warm = Color3.fromRGB(251, 238, 218)
label(12, 30, 21, "붕어빵 타이쿤  /  A 개발용", warm)
local money = label(50, 29, 22, "데이터 불러오는 중", Color3.fromRGB(255, 203, 100))
local quantities = label(84, 24, 15, "", warm)
local production = label(112, 24, 15, "", warm)
local status = label(236, 28, 14, "", warm)
local revision, gotState = -1, false
local firstSale, loggedBuy = true, false

local function request(name, payload)
	action:FireServer(name, HttpService:GenerateGUID(false), payload)
end

local function button(x, y, width, caption, name, payload)
	local item = Instance.new("TextButton")
	item.Position = UDim2.fromOffset(x, y)
	item.Size = UDim2.fromOffset(width, 36)
	item.BackgroundColor3 = Color3.fromRGB(210, 151, 66)
	item.TextColor3 = Color3.fromRGB(30, 23, 16)
	item.Font = Enum.Font.GothamBold
	item.TextSize = 14
	item.Text = caption
	item.Parent = panel
	local corner = Instance.new("UICorner")
	corner.CornerRadius = UDim.new(0, 6)
	corner.Parent = item
	item.Activated:Connect(function()
		request(name, payload)
	end)
end

button(16, 150, 148, "밀가루 4개 구매", "Shop.BuyMaterial", { materialId = "flour", quantity = 4 })
button(180, 150, 148, "팥 4개 구매", "Shop.BuyMaterial", { materialId = "red_bean_paste", quantity = 4 })
button(16, 193, 148, "팥 레시피 강화", "Recipe.Upgrade", { recipeId = "red_bean" })
button(180, 193, 148, "가게 확장", "House.Upgrade", {})

local labels = { idle = "대기", producing = "생산 중", materialsNeeded = "재료 부족", stockFull = "진열대 가득 참" }
update.OnClientEvent:Connect(function(topic, data)
	if topic == "Snapshot" and data.contractVersion == contract.contractVersion and data.revision > revision then
		revision = data.revision
		if not gotState then
			gotState = true
			print("[TycoonStudioSmoke] SNAPSHOT v" .. data.contractVersion)
		end
		local state = data.self
		local materials = state.inventory.materialsById
		money.Text = string.format("보유 %d원  ·  가게 %d단계", state.wallet.money, state.progression.houseLevel)
		quantities.Text = string.format("밀가루 %d  ·  팥 %d  ·  진열 %d", materials.flour or 0, materials.red_bean_paste or 0,
			state.inventory.stockByRecipeId.red_bean or 0)
		production.Text = "자동 장사  ·  " .. (labels[state.operations.status] or state.operations.status)
	elseif topic == "SaleFx" then
		status.Text = string.format("손님이 붕어빵 %d개 구매", data.quantity)
		if firstSale then
			firstSale = false
			print("[TycoonStudioSmoke] SALE " .. data.customerTierId .. " x" .. data.quantity)
		end
	elseif topic == "Result" and data.action ~= "State.Get" then
		status.Text = if data.ok then "요청 완료" else ("요청 결과  ·  " .. data.errorCode)
		if data.ok and data.action == "Shop.BuyMaterial" and not loggedBuy then
			loggedBuy = true
			print("[TycoonStudioSmoke] PURCHASE " .. data.data.materialId .. " x" .. data.data.quantity)
		end
	end
end)

for _ = 1, 6 do
	if gotState then
		break
	end
	request("State.Get", { contractVersion = contract.contractVersion })
	task.wait(1)
end
