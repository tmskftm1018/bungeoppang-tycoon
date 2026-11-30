--!strict
-- src/client/ClientStore.luau
-- C 소유: 리비전 기반 클라이언트 상태 저장소 (가격/확률 중복 정의 없음)

local Workspace = game:GetService("Workspace")

export type Toast = {
	id: number,
	kind: "info" | "success" | "warning" | "error",
	message: string,
	expiresAt: number,
}

export type RaidProgress = {
	raidId: string,
	plotId: string,
	kind: "recipe" | "material",
	finishAt: number,
	startedAt: number?,
	state: "started" | "cancelled" | "pending" | "completed",
	outcome: ("succeeded" | "failed")?,
	reward: { kind: string, targetId: string, quantity: number, expiresAt: number? }?,
	reasonCode: string?,
}

export type RaidAlert = {
	raidId: string,
	plotId: string,
	kind: "recipe" | "material",
	receivedAt: number,
}

local TERMINAL_RAID_STATES = {
	completed = true,
	cancelled = true,
}

local ClientStore = {}
ClientStore.__index = ClientStore

function ClientStore.new()
	local self = setmetatable({}, ClientStore)
	self.connectionStatus = "connecting" :: "connecting" | "ready" | "protocol_mismatch" | "error"
	self.snapshot = nil :: any
	self.snapshotRevision = -1
	self.serverUnixOffset = 0

	self.publicWorld = { revision = -1, plots = {} } :: any
	self.publicWorldRevision = -1

	self.raidsById = {} :: { [string]: RaidProgress }
	self.activeRaidId = nil :: string?
	self.raidAlerts = {} :: { RaidAlert }

	self.pendingKeys = {} :: { [string]: boolean }
	self.toasts = {} :: { Toast }
	self._toastSeq = 0

	self.franchisePreview = nil :: any
	self.luckPreview = nil :: any
	self.rankingByBoard = {} :: { [string]: any }
	self.commerceCatalog = nil :: any
	self.raidInspectState = nil :: { plotId: string, kind: "recipe" | "material", targets: { { id: string, labelKey: string } } }?

	self.activeMenu = nil :: string?
	self.onboardingStep = 1

	self._listeners = {} :: { [string]: { (...any) -> () } }
	return self
end

function ClientStore:subscribe(eventName: string, fn: (...any) -> ()): () -> ()
	local list = self._listeners[eventName]
	if not list then
		list = {}
		self._listeners[eventName] = list
	end
	table.insert(list, fn)
	return function()
		local idx = table.find(list, fn)
		if idx then
			table.remove(list, idx)
		end
	end
end

function ClientStore:_emit(eventName: string, ...: any)
	local list = self._listeners[eventName]
	if not list then
		return
	end
	for _, fn in ipairs(table.clone(list)) do
		fn(...)
	end
end

function ClientStore:setConnectionStatus(status: "connecting" | "ready" | "protocol_mismatch" | "error")
	if self.connectionStatus ~= status then
		self.connectionStatus = status
		self:_emit("connection", status)
	end
end

function ClientStore:getServerUnixNow(): number
	return os.time() + self.serverUnixOffset
end

function ClientStore:getServerTimeNow(): number
	return Workspace:GetServerTimeNow()
end

function ClientStore:applySnapshot(snapshot: any): boolean
	if typeof(snapshot) ~= "table" or typeof(snapshot.revision) ~= "number" then
		return false
	end
	if snapshot.revision <= self.snapshotRevision then
		return false
	end
	if snapshot.catalogBaseRevision ~= nil then
		if not self.snapshot or snapshot.catalogBaseRevision ~= self.snapshotRevision then return false end
		local merged = table.clone(self.snapshot.catalog)
		for section, value in pairs(snapshot.catalog or {}) do merged[section] = value end
		snapshot.catalog = merged
	end
	self.snapshot = snapshot
	self.snapshotRevision = snapshot.revision
	if typeof(snapshot.serverNow) == "number" then
		self.serverUnixOffset = snapshot.serverNow - os.time()
	end
	self:setConnectionStatus("ready")
	self:_updateOnboardingProgress()
	self:_emit("snapshot", snapshot)
	return true
end

function ClientStore:applyPublicWorld(publicWorld: any): boolean
	if typeof(publicWorld) ~= "table" or typeof(publicWorld.revision) ~= "number" then
		return false
	end
	if publicWorld.revision <= self.publicWorldRevision then
		return false
	end
	self.publicWorld = publicWorld
	self.publicWorldRevision = publicWorld.revision
	self:_emit("publicWorld", publicWorld)
	return true
end

function ClientStore:applyWorldDelta(delta: any): boolean
	if typeof(delta) ~= "table" or typeof(delta.revision) ~= "number" or typeof(delta.plotId) ~= "string" then return false end
	if delta.revision <= self.publicWorldRevision then return true end
	if self.publicWorldRevision < 0 or delta.revision ~= self.publicWorldRevision + 1 then return false end

	local plots = table.clone(self.publicWorld.plots)
	for index, plot in ipairs(plots) do
		if plot.plotId == delta.plotId then
			table.remove(plots, index)
			break
		end
	end
	if delta.plot then table.insert(plots, delta.plot) end
	return self:applyPublicWorld({ revision = delta.revision, capacity = self.publicWorld.capacity, plots = plots })
end

function ClientStore:applyRaidProgress(data: RaidProgress): boolean
	if typeof(data) ~= "table" or typeof(data.raidId) ~= "string" then
		return false
	end
	local existing = self.raidsById[data.raidId]
	if existing and TERMINAL_RAID_STATES[existing.state] then
		return false
	end

	local merged: RaidProgress = {
		raidId = data.raidId,
		plotId = data.plotId or (existing and existing.plotId) or "",
		kind = data.kind or (existing and existing.kind) or "recipe",
		finishAt = data.finishAt or (existing and existing.finishAt) or 0,
		startedAt = (existing and existing.startedAt) or self:getServerTimeNow(),
		state = data.state,
		outcome = data.outcome,
		reward = data.reward,
		reasonCode = data.reasonCode,
	}
	self.raidsById[data.raidId] = merged
	self.activeRaidId = data.raidId
	self:_emit("raidProgress", merged)
	return true
end

function ClientStore:pushRaidAlert(alert: { raidId: string, plotId: string, kind: "recipe" | "material" })
	local item: RaidAlert = {
		raidId = alert.raidId,
		plotId = alert.plotId,
		kind = alert.kind,
		receivedAt = os.clock(),
	}
	table.insert(self.raidAlerts, 1, item)
	if #self.raidAlerts > 5 then
		table.remove(self.raidAlerts)
	end
	self:_emit("raidAlert", item)
end

function ClientStore:setPending(key: string, isPending: boolean)
	if isPending then
		self.pendingKeys[key] = true
	else
		self.pendingKeys[key] = nil
	end
	self:_emit("pending", key, isPending)
end

function ClientStore:isPending(key: string): boolean
	return self.pendingKeys[key] == true
end

function ClientStore:pushToast(kind: "info" | "success" | "warning" | "error", message: string, duration: number?)
	self._toastSeq += 1
	local toast: Toast = {
		id = self._toastSeq,
		kind = kind,
		message = message,
		expiresAt = os.clock() + (duration or 3.5),
	}
	table.insert(self.toasts, 1, toast)
	if #self.toasts > 4 then
		table.remove(self.toasts)
	end
	self:_emit("toast", toast)
end

function ClientStore:setActiveMenu(menuId: string?)
	self.activeMenu = menuId
	self:_emit("menu", menuId)
end

function ClientStore:_updateOnboardingProgress()
	local s = self.snapshot and self.snapshot.self
	if not s then
		return
	end
	local step = self.onboardingStep
	if step == 1 and s.recipes and s.recipes.selectedId ~= nil then
		step = 2
	end
	if step <= 2 and s.inventory and s.inventory.materialsById then
		for _, qty in pairs(s.inventory.materialsById) do
			if qty > 0 then
				step = 3
				break
			end
		end
	end
	if step <= 3 and s.stats and ((s.stats.totalSold or 0) > 0 or (s.stats.totalSales or 0) > 0) then
		step = 4
	end
	if step <= 4 and s.progression and (s.progression.houseLevel or 1) > 1 then
		step = 5
	end
	if step == 5 and s.stats and (s.stats.raids or 0) > 0 then
		step = 6
	end
	if step ~= self.onboardingStep then
		self.onboardingStep = step
		self:_emit("onboarding", step)
	end
end

function ClientStore:getPlotByOwner(userId: number): any?
	for _, plot in ipairs(self.publicWorld.plots or {}) do
		if plot.ownerUserId == userId then
			return plot
		end
	end
	return nil
end

function ClientStore:getPlotById(plotId: string): any?
	for _, plot in ipairs(self.publicWorld.plots or {}) do
		if plot.plotId == plotId then
			return plot
		end
	end
	return nil
end

return ClientStore
