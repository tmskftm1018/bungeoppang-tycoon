local Loader = require("../B/loader")

return function(worldLoader, game)
	local Layout, PlotManager = worldLoader.require("Layout"), worldLoader.require("PlotManager")
	local Audience = worldLoader.require("Audience")
	local Maintenance = Loader.new("src/server/Economy").require("Maintenance")
	local ClientStore = Loader.new("src/client", { game = game }).require("ClientStore")

	local plots = {}
	local districts = {}
	Layout.eachPlot(function(id, origin, _, district)
		table.insert(plots, origin)
		districts[district] = (districts[district] or 0) + 1
		assert(id == "plot_" .. #plots)
		assert(math.abs(origin.Position.X) + Layout.BASE_SIZE / 2 < 352)
		assert(math.abs(origin.Position.Z) + Layout.BASE_SIZE / 2 < 216)
		for index = 1, #plots - 1 do
			local offset = plots[index].Position - origin.Position
			assert(math.abs(offset.X) >= Layout.BASE_SIZE or math.abs(offset.Z) >= Layout.BASE_SIZE, "Plot footprint intersects")
		end
	end)
	assert(#plots == 50)
	for _, district in ipairs(Layout.districts) do assert(districts[district.id] == 10) end

	local manager, store = PlotManager.new({ headless = true }), ClientStore.new()
	assert(store:applyPublicWorld(manager:getPublicWorld()))
	for userId = 1, 50 do
		local info, changed = manager:assignPlot(userId, nil)
		assert(changed and info.plotId == "plot_" .. userId and info.center == plots[userId].Position)
		assert(store:applyWorldDelta(manager:getPublicDelta(info.plotId)))
	end
	assert(#store.publicWorld.plots == 50 and store.publicWorld.capacity == 50)
	assert(manager:assignPlot(51, nil) == nil)
	local departed = store:getPlotByOwner(17)
	assert(manager:releasePlot(17))
	local removed = manager:getPublicDelta(departed.plotId)
	assert(removed.plot == nil and store:applyWorldDelta(removed))
	local arrived = manager:assignPlot(51, nil)
	assert(arrived.plotId == departed.plotId and arrived.assignmentId ~= departed.assignmentId)
	local replacement = manager:getPublicDelta(arrived.plotId)
	assert(store:applyWorldDelta(replacement))
	assert(store:applyWorldDelta(removed) and store:getPlotByOwner(51).assignmentId == arrived.assignmentId)
	assert(not store:applyWorldDelta({ revision = replacement.revision + 2, plotId = "plot_1" }))
	local full = ClientStore.new()
	assert(full:applyPublicWorld(manager:getPublicWorld()) and #full.publicWorld.plots == 50)
	print("[PASS] 50 disjoint footprints, assignments, 51st admission, release, reassignment and delta recovery")

	local players, recipients = {}, 0
	for id, origin in ipairs(plots) do
		local root = { Position = origin.Position, IsA = function(_, class) return class == "BasePart" end }
		players[id] = { Character = { FindFirstChild = function(_, part) return if part == "HumanoidRootPart" then root else nil end } }
	end
	for _, origin in ipairs(plots) do
		Audience.nearby(players, origin.Position, Layout.FX_RADIUS, function() recipients += 1 end)
	end
	assert(recipients >= 50 and recipients < 750)
	print(string.format("[PASS] 50 spread-out sales delivered %d times instead of 2500", recipients))

	local scheduler = Maintenance.new(45, 36, 4)
	for id = 1, 50 do scheduler.add(id, id, 50, 0) end
	local started, inflight, complete = {}, {}, 0
	for tick = 0, 90 do
		local now = tick * 0.5
		for i = #inflight, 1, -1 do
			if inflight[i].finishAt <= now then
				scheduler.finish(inflight[i].entry, true, now)
				table.remove(inflight, i)
				complete += 1
			end
		end
		local entry = scheduler.take(now)
		if entry then
			assert(started[entry.key] == nil)
			started[entry.key] = now
			table.insert(inflight, { entry = entry, finishAt = now + 1.5 })
		end
		assert(#inflight <= 4)
	end
	assert(complete == 50 and started[50] >= 38)
	local overdue = {}
	for i = 1, 4 do
		overdue[i] = scheduler.take(200)
		assert(overdue[i])
	end
	assert(scheduler.take(200) == nil, "fifth storage request escaped the concurrency cap")
	for _, item in ipairs(overdue) do scheduler.finish(item, false, 200) end
	print("[PASS] 50 profile save phases and 4-operation concurrency limit")

	assert(store:applySnapshot({ revision = 1, catalog = { economy = { price = 20 }, world = { color = "teal" } } }))
	assert(store:applySnapshot({ revision = 2, catalogBaseRevision = 1, catalog = { economy = { price = 30 } } }))
	assert(store.snapshot.catalog.economy.price == 30 and store.snapshot.catalog.world.color == "teal")
	assert(not store:applySnapshot({ revision = 4, catalogBaseRevision = 3, catalog = {} }))
	assert(store:applySnapshot({ revision = 5, catalog = { economy = { price = 45 } } }))
	print("[PASS] snapshot catalog changes and full recovery")
end
