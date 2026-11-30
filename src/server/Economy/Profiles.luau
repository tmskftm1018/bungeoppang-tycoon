local Profiles = {}

local LEASE_SECONDS = 180

function Profiles.new(profileModule, options)
	local loaded = {}
	local busyOffline = {}
	local service = {}
	local copy = profileModule.copy

	local function key(userId)
		return "u_" .. tostring(userId)
	end

	local function unlock(session)
		session.ioBusy = false
	end

	local function notify(userId)
		options.onChanged(userId)
	end

	local function canRead(session)
		return session and not session.closing and not session.lost and not session.pending
			and session.leaseUntil > options.now()
	end

	local function canWrite(session)
		return canRead(session) and not session.ioBusy
	end

	function service.load(userId)
		if loaded[userId] or busyOffline[userId] then
			return false, "CONFLICT"
		end
		busyOffline[userId] = true
		local token = options.guid()
		local reason = "UNAVAILABLE"
		local ok, saved = options.store.update(key(userId), function(raw)
			local now = options.now()
			if raw ~= nil and type(raw) ~= "table" then
				reason = "CONFLICT"
				return nil
			end
			local lock = raw and raw.session
			if lock and lock.token ~= token and lock.expiresAt > now then
				reason = "CONFLICT"
				return nil
			end
			local source = raw and (raw.data or (raw.schemaVersion and raw))
			if raw and not source then
				reason = "CONFLICT"
				return nil
			end
			local profile = profileModule.migrate(source, userId)
			if not profile then
				reason = "CONFLICT"
				return nil
			end
			return { data = profile, session = { token = token, expiresAt = now + LEASE_SECONDS } }
		end)
		busyOffline[userId] = nil
		if not ok or not saved or not saved.session or saved.session.token ~= token then
			return false, reason
		end
		loaded[userId] = {
			profile = saved.data, token = token, leaseUntil = saved.session.expiresAt,
			ioBusy = false, closing = false, lost = false,
		}
		return true
	end

	function service.read(userId)
		local session = loaded[userId]
		return if canRead(session) then copy(session.profile) else nil
	end

	function service.hasProductionSelection(userId)
		local session = loaded[userId]
		return canRead(session) and (session.profile.internal.batch ~= nil or session.profile.recipes.selectedId ~= nil)
	end

	function service.isReady(userId)
		return canRead(loaded[userId]) == true
	end

	function service.hasSession(userId)
		return loaded[userId] ~= nil
	end

	function service.mutate(userId, fn, quiet)
		local session = loaded[userId]
		if not canWrite(session) then
			return false, "NOT_READY"
		end
		local draft = copy(session.profile)
		local ok, result = profileModule.evaluate(draft, fn)
		if not ok then
			return false, result
		end
		session.profile = draft
		if not quiet then
			notify(userId)
		end
		return true, result
	end

	local function writeSession(userId, session, data, release)
		local writeId = options.guid()
		local ok, saved = options.store.update(key(userId), function(raw)
			local lock = raw and raw.session
			if release and raw and raw.lastWriteId == writeId then
				return raw
			end
			if not lock or lock.token ~= session.token then
				return nil
			end
			local now = options.now()
			return {
				data = data, session = if release then nil else { token = session.token, expiresAt = now + LEASE_SECONDS },
				lastWriteId = writeId,
			}
		end)
		if not ok then
			return false, "UNAVAILABLE"
		end
		if not saved or saved.lastWriteId ~= writeId then
			session.lost = true
			return false, "CONFLICT"
		end
		if not release then
			session.leaseUntil = saved.session.expiresAt
		end
		return true
	end

	local function resolvePending(userId, session)
		if not session.pending then
			return true
		end
		local draft = session.pending
		local ok, reason = writeSession(userId, session, draft, false)
		if ok then
			session.profile = draft
			session.pending = nil
			notify(userId)
		end
		return ok, reason
	end

	function service.save(userId, release)
		local session = loaded[userId]
		if not session then
			return false, "NOT_READY"
		end
		if session.ioBusy then
			return false, "NOT_READY"
		end
		if session.lost then
			if release then
				loaded[userId] = nil
			end
			return false, "CONFLICT"
		end
		session.ioBusy = true
		local ok, reason
		if session.pending and not release then
			ok, reason = resolvePending(userId, session)
		else
			ok, reason = writeSession(userId, session, session.pending or session.profile, release)
		end
		unlock(session)
		if release and (ok or session.lost) then
			loaded[userId] = nil
		end
		return ok, reason
	end

	function service.beginClose(userId)
		local session = loaded[userId]
		if session then
			session.closing = true
		end
	end

	-- The callback is pure, so a journal recovery can also edit an unlocked offline profile.
	function service.durable(userId, fn, allowOffline)
		local session = loaded[userId]
		if session then
			if not canWrite(session) then
				return false, "UNAVAILABLE"
			end
			local draft = copy(session.profile)
			local accepted, result = profileModule.evaluate(draft, fn)
			if not accepted then
				return false, result
			end
			session.ioBusy = true
			session.pending = draft
			local ok, reason = resolvePending(userId, session)
			unlock(session)
			return if ok then true else false, if ok then result else reason
		end
		if not allowOffline or busyOffline[userId] then
			return false, "UNAVAILABLE"
		end

		busyOffline[userId] = true
		local accepted, result = false, "UNAVAILABLE"
		local ok, saved = options.store.update(key(userId), function(raw)
			accepted, result = false, "UNAVAILABLE"
			if type(raw) ~= "table" or type(raw.data) ~= "table" then
				return nil
			end
			local lock = raw.session
			if lock and lock.expiresAt > options.now() then
				return nil
			end
			local draft = profileModule.migrate(raw.data, userId)
			if not draft then
				return nil
			end
			accepted, result = profileModule.evaluate(draft, fn)
			return if accepted then { data = draft } else nil
		end)
		busyOffline[userId] = nil
		if not ok then
			return false, "UNAVAILABLE"
		end
		return accepted and saved ~= nil, result
	end

	return service
end

return Profiles
