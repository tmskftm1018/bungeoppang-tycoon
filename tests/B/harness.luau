local Loader = require("./loader")
local Fakes = require("./fakes")

local H = {}

H.ROOT = "src/server/Growth"

function H.setup()
	local loader = Loader.new(H.ROOT)
	local Service = loader.require("Service")
	local env = Fakes.newEnv()
	local ctx = Fakes.newCtx(env)
	Service._setEnvForTests(env)
	Service.register(ctx)
	Service.start(ctx)
	return {
		Service = Service,
		G = Service._state(),
		env = env,
		ctx = ctx,
		require = loader.require,
	}
end

local function fmt(v)
	if type(v) == "table" then
		local parts = {}
		for k, x in v do
			table.insert(parts, tostring(k) .. "=" .. fmt(x))
		end
		table.sort(parts)
		return "{" .. table.concat(parts, ",") .. "}"
	end
	return tostring(v)
end
H.fmt = fmt

function H.eq(actual, expected, msg)
	if actual ~= expected then
		error(string.format("%s: expected %s, got %s", msg or "eq", fmt(expected), fmt(actual)), 2)
	end
end

function H.near(actual, expected, msg)
	if type(actual) ~= "number" or math.abs(actual - expected) > 1e-6 then
		error(string.format("%s: expected ~%s, got %s", msg or "near", tostring(expected), fmt(actual)), 2)
	end
end

function H.truthy(v, msg)
	if not v then
		error((msg or "expected truthy") .. ", got " .. fmt(v), 2)
	end
end

function H.falsy(v, msg)
	if v then
		error((msg or "expected falsy") .. ", got " .. fmt(v), 2)
	end
end

-- 핸들러 결과 확인 도우미
function H.ok(result, msg)
	if result[1] ~= true then
		error(string.format("%s: expected ok, got errorCode=%s data=%s", msg or "ok", tostring(result[3]), fmt(result[2])), 2)
	end
	return result[2]
end

function H.err(result, code, msg)
	if result[1] ~= false or result[3] ~= code then
		error(string.format("%s: expected error %s, got ok=%s errorCode=%s", msg or "err", code, tostring(result[1]), tostring(result[3])), 2)
	end
	return result[2]
end

function H.call(t, player, action, payload)
	return table.pack(t.ctx.call(player, action, payload))
end

function H.profile(t, userId)
	return t.ctx._profiles[userId]
end

function H.countKeys(map)
	local n = 0
	for _ in map or {} do
		n += 1
	end
	return n
end

return H
