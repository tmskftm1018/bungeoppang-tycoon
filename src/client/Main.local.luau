--!strict
-- src/client/Main.local.luau
-- C 클라이언트 진입점: Update 선구독 → State.Get {contractVersion=2} → 월드/UI 부팅

local Players = game:GetService("Players")

local ClientStore = require(script.Parent.ClientStore)
local NetClient = require(script.Parent.NetClient)
local WorldRenderer = require(script.Parent.WorldRenderer)
local HUD = require(script.Parent.UI.HUD)
local Panels = require(script.Parent.UI.Panels)

local localPlayer = Players.LocalPlayer
local playerGui = localPlayer:WaitForChild("PlayerGui")

local rootGui = Instance.new("ScreenGui")
rootGui.Name = "BungeoppangTycoonUI"
rootGui.ResetOnSpawn = false
rootGui.IgnoreGuiInset = false
rootGui.ZIndexBehavior = Enum.ZIndexBehavior.Sibling
rootGui.Parent = playerGui

local store = ClientStore.new()
local net = NetClient.new(store)
local renderer = WorldRenderer.new(store, net)
local _hud = HUD.new(rootGui, store, net)
local _panels = Panels.new(rootGui, store, net)

renderer:start()
net:start()
