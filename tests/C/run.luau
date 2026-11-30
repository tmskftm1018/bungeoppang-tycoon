local fs = require("@lune/fs")
local luau = require("@lune/luau")
local roblox = require("@lune/roblox")
local Loader = require("../B/loader")

local sequence = 0
local services = {
	HttpService = {
		GenerateGUID = function()
			sequence += 1
			return string.format("%08d", sequence)
		end,
	},
	Players = {},
	PhysicsService = {},
	Workspace = {},
}
local fakeGame = {
	GetService = function(_, name) return assert(services[name]) end,
	ServerScriptService = { TycoonServer = { World = { Service = "Service" } } },
}
local loader = Loader.new("src/server/World", {
	game = fakeGame, Vector3 = roblox.Vector3, CFrame = roblox.CFrame, Color3 = roblox.Color3,
})
local path = "tests/C/WorldServiceSpec.luau"
local spec = luau.load(fs.readFile(path), {
	debugName = path,
	environment = { game = fakeGame, require = loader.require },
})
spec()()
require("./ServerCapacitySpec")(loader, fakeGame)
