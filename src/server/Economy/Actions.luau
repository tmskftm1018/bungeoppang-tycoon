local Actions = {}

local function wrap(ok, value)
	if ok then
		return true, value
	end
	return false, nil, value
end

function Actions.register(ctx, options)
	local catalog, profiles, operations = options.catalog, options.profiles, options.operations
	local quotes = {}
	local register = ctx.registerAction

	local function upgrade(userId, upgradeId, fn)
		local ok, outcome = profiles.mutate(userId, fn)
		if ok then
			ctx.publish("UpgradeCommitted", {
				eventId = options.guid(), userId = userId, upgradeId = upgradeId, newLevel = outcome.newLevel,
			})
		end
		return wrap(ok, outcome)
	end

	register("State.Get", function(player)
		options.sendSnapshot(player, true)
		ctx.world.sendPublicWorld(player)
		return true
	end)

	register("Shop.BuyMaterial", function(player, payload)
		local id, amount = payload.materialId, payload.quantity
		local material = catalog.materials[id]
		if not material then
			return false, nil, "BAD_REQUEST"
		end
		return wrap(profiles.mutate(player.UserId, function(draft)
			if operations.materialSpace(catalog, draft, id) < amount then
				return false, "NO_SPACE"
			end
			local paid, reason = operations.spendMoney(draft, material.price * amount, "standard")
			if not paid then
				return false, reason
			end
			local materials = draft.inventory.materialsById
			materials[id] = (materials[id] or 0) + amount
			return true, { materialId = id, quantity = amount }
		end))
	end)

	register("Recipe.Select", function(player, payload)
		local id, now = payload.recipeId, options.now()
		if not catalog.recipes[id] then
			return false, nil, "BAD_REQUEST"
		end
		return wrap(profiles.mutate(player.UserId, function(draft)
			if not operations.recipeAccess(draft, id, now) then
				return false, if draft.recipes.temporaryById[id] then "EXPIRED" else "FORBIDDEN"
			end
			draft.recipes.selectedId = id
			return true
		end))
	end)

	register("Recipe.Unlock", function(player, payload)
		local id = payload.recipeId
		local recipe = catalog.recipes[id]
		if not recipe then
			return false, nil, "BAD_REQUEST"
		end
		return upgrade(player.UserId, "recipe_unlock:" .. id, function(draft)
			if draft.recipes.permanentById[id] then
				return false, "CONFLICT"
			end
			if draft.progression.houseLevel < recipe.house then
				return false, "FORBIDDEN"
			end
			local paid, reason = operations.spendMoney(draft, recipe.unlockCost, "standard")
			if not paid then
				return false, reason
			end
			draft.recipes.permanentById[id] = { level = 1 }
			return true, { newLevel = 1 }
		end)
	end)

	register("Recipe.Upgrade", function(player, payload)
		local id = payload.recipeId
		local recipe = catalog.recipes[id]
		if not recipe then
			return false, nil, "BAD_REQUEST"
		end
		return upgrade(player.UserId, "recipe:" .. id, function(draft)
			local check = draft.recipes.permanentById[id]
			if not check or check.level >= 10 then
				return false, "FORBIDDEN"
			end
			local paid, reason = operations.spendMoney(draft, catalog.recipeUpgradePrice(recipe, check.level), "standard")
			if not paid then
				return false, reason
			end
			check.level += 1
			return true, { newLevel = check.level }
		end)
	end)

	register("House.Upgrade", function(player)
		return upgrade(player.UserId, "house", function(draft)
			local level = draft.progression.houseLevel + 1
			local cost = catalog.houseCosts[level]
			if not cost then
				return false, "FORBIDDEN"
			end
			local paid, reason = operations.spendMoney(draft, cost, "standard")
			if not paid then
				return false, reason
			end
			draft.progression.houseLevel = level
			return true, { newLevel = level }
		end)
	end)

	local function canUsePaidProtection(player)
		return options.canUsePaidProtection ~= nil and options.canUsePaidProtection(player)
	end

	local function franchiseOffer(profile, allowPaid)
		local level = profile.franchise.openedCount + 1
		local row = catalog.franchises[level]
		local earnedTickets = profile.franchise.protectionTickets - (profile.franchise.paidProtectionTickets or 0)
		local result = {
			nextLevel = level, cost = 0, chance = 0, protectionAvailable = earnedTickets > 0
				or (allowPaid and profile.franchise.protectionTickets > 0),
			usesPaidProtection = earnedTickets == 0 and allowPaid and profile.franchise.protectionTickets > 0,
			canAttempt = false, reasonCode = "FORBIDDEN",
		}
		if not row then
			return result
		end
		local slots, workerLevels = 0, 0
		for _, slotId in ipairs(catalog.limits(profile).workerSlotIds) do
			local workerUid = profile.growth.equippedBySlot[slotId]
			if workerUid and profile.growth.workersByUid[workerUid] then
				slots += 1
				workerLevels += math.max(0, (profile.growth.workersByUid[workerUid].level or 1) - 1)
			end
		end
		local progress = profile.progression
		local owned = profile.recipes.permanentById[row.recipeId]
		local effects = ctx.growth.getEffects(profile, row.recipeId)
		local chance = row.chance + (progress.houseLevel - row.house) * 0.01 + math.max(0, progress.level - row.level) * 0.002
		chance += if owned then (owned.level - 1) * 0.005 else 0
		chance += math.clamp(effects.franchiseChanceBonus or 0, 0, 0.15)
		chance += math.min(0.04, workerLevels * 0.001)
		result.cost = row.cost
		result.chance = math.clamp(chance, 0.05, 0.97)
		result.incomePercent = level * 12
		result.requirements = { houseLevel = row.house, level = row.level, recipeId = row.recipeId, workers = row.workers }
		if progress.houseLevel >= row.house and progress.level >= row.level and owned and slots >= row.workers then
			if profile.wallet.money - profile.commerce.paidLinkedMoney >= row.cost then
				result.canAttempt = true
				result.reasonCode = nil
			else
				result.reasonCode = "NOT_ENOUGH"
			end
		end
		return result
	end

	register("Franchise.Preview", function(player)
		local userId = player.UserId
		local profile = profiles.read(userId)
		if not profile then
			return false, nil, "NOT_READY"
		end
		local offer = franchiseOffer(profile, canUsePaidProtection(player))
		local quoteId = options.guid()
		offer.quoteId = quoteId
		quotes[userId] = { id = quoteId, offer = offer, expiresAt = options.now() + 60 }
		return true, offer
	end)

	local function franchiseResult(player, requestId, entry)
		local answer = entry.result
		if answer.outcome == "succeeded" then
			ctx.publish("FranchiseOpened", {
				eventId = "franchise:" .. tostring(player.UserId) .. ":" .. requestId,
				userId = player.UserId, newLevel = answer.newLevel,
			})
		end
		return true, answer
	end

	register("Franchise.Attempt", function(player, payload, requestId)
		local userId = player.UserId
		local profile = profiles.read(userId)
		if not profile then
			return false, nil, "NOT_READY"
		end
		local existing = profile.internal.franchiseAttempts[requestId]
		if existing then
			if existing.quoteId ~= payload.quoteId or existing.useProtection ~= payload.useProtection then
				return false, nil, "CONFLICT"
			end
			return franchiseResult(player, requestId, existing)
		end
		local quote = quotes[userId]
		local now = options.now()
		if not quote or quote.id ~= payload.quoteId or quote.expiresAt <= now then
			return false, nil, "CONFLICT"
		end
		local roll = options.random()
		local allowPaid = canUsePaidProtection(player)
		local ok, entry = profiles.durable(userId, function(draft)
			local current = franchiseOffer(draft, allowPaid)
			local old = quote.offer
			if current.nextLevel ~= old.nextLevel or current.cost ~= old.cost or current.chance ~= old.chance
				or current.protectionAvailable ~= old.protectionAvailable or current.canAttempt ~= old.canAttempt
				or current.usesPaidProtection ~= old.usesPaidProtection
				or current.reasonCode ~= old.reasonCode
			then
				return false, "CONFLICT"
			end
			if not current.canAttempt or (payload.useProtection and not current.protectionAvailable) then
				return false, current.reasonCode or "FORBIDDEN"
			end
			local paid, reason = operations.spendMoney(draft, current.cost, "earnedOnly")
			if not paid then
				return false, reason
			end
			local success = roll < current.chance
			local consumesTicket = not success and payload.useProtection
			local refund = 0
			if success then
				draft.franchise.openedCount = current.nextLevel
				local title = catalog.franchiseTitles[current.nextLevel]
				if title then
					draft.franchise.title = title
				end
				if current.nextLevel == 4 then
					draft.world.cosmetics.ownedById.franchise_headquarters = true
				end
			elseif consumesTicket then
				draft.franchise.protectionTickets -= 1
				if current.usesPaidProtection then draft.franchise.paidProtectionTickets -= 1 end
				refund = current.cost
				draft.wallet.money += refund
			end
			local record = {
				quoteId = quote.id,
				useProtection = payload.useProtection,
				result = {
					outcome = if success then "succeeded" else "failed",
					newLevel = draft.franchise.openedCount,
					paidAmount = current.cost,
					refundedAmount = refund,
					protectionUsed = consumesTicket,
				},
			}
			draft.internal.franchiseAttempts[requestId] = record
			return true, record
		end)
		if not ok then
			return wrap(false, entry)
		end
		quotes[userId] = nil
		return franchiseResult(player, requestId, entry)
	end)

	register("Franchise.BuyProtection", function(player, payload)
		return wrap(profiles.mutate(player.UserId, function(draft)
			local spend = if payload.currency == "diamonds" then operations.spendDiamonds else operations.spendMoney
			local price = if payload.currency == "diamonds" then catalog.protectionDiamondPrice else catalog.protectionMoneyPrice
			local paid, reason = spend(draft, price * payload.quantity, "earnedOnly")
			if not paid then
				return false, reason
			end
			draft.franchise.protectionTickets += payload.quantity
			return true, { quantity = payload.quantity }
		end))
	end)

	register("Ranking.Get", function(_, payload)
		return wrap(options.rankings.get(payload.boardId))
	end)

	register("Commerce.GetCatalog", function(player)
		return true, options.commerce.catalog(canUsePaidProtection(player))
	end)

	return {
		remove = function(userId)
			quotes[userId] = nil
		end,
	}
end

return Actions
