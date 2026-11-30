-- Lune에서 Roblox식 require(script.Parent.X)를 흉내 내는 테스트 전용 로더.
local fs = require("@lune/fs")
local luau = require("@lune/luau")

local Loader = {}

local sourceCache = {}

function Loader.new(rootDir: string, globals: {[string]: any}?)
	local cache = {}
	local refs = {}
	local folder

	local function ref(name)
		local r = refs[name]
		if r == nil then
			r = { __path = rootDir .. "/" .. name .. ".luau", Name = name }
			refs[name] = r
		end
		return r
	end

	folder = setmetatable({}, {
		__index = function(_, name)
			return ref(name)
		end,
	})

	local function req(target)
		if type(target) == "table" and target.__path then
			local path = target.__path
			if cache[path] == nil then
				local source = sourceCache[path]
				if source == nil then
					source = fs.readFile(path)
					sourceCache[path] = source
				end
				local environment = table.clone(globals or {})
				environment.script = { Name = target.Name, Parent = folder }
				environment.require = req
				local chunk = luau.load(source, {
					debugName = path,
					environment = environment,
				})
				cache[path] = chunk()
			end
			return cache[path]
		end
		error("unsupported require target in test loader: " .. tostring(target))
	end

	return {
		require = function(name: string)
			return req(ref(name))
		end,
	}
end

return Loader
