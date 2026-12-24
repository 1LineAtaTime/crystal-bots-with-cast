-- Fork only: bot players at the Rathleton (Oramond) voting (data-global/lib/quests/oramond_voting.lua).
-- A playerbot's vote counts as a player's: it goes through OramondVoting.castVotes (Marvin's own path: the rank gate, the
-- voting rights spent, the votes-cast storage, the KV tally) and OramondVoting.promote (Marvin's promotion). Bots don't
-- do the Oramond tasks, so a bot is handed the rights it casts right before it casts them (as the event haul hands a
-- bot what hunts would drop). Nothing here is read by the voting files; the bots' own plan lives in its own KV scope.
--
-- Per 14-day period the bots together cast a random number of votes in botOramondVotesPerPeriodMin..Max, spread over
-- the period (a check every 10 min casts what the period's elapsed share asks for, at most MAX_PER_TICK). Each period
-- gets its own "mood": random weights for the options of each topic, so the bots' results differ from period to
-- period. A topic is picked by botOramondVoteTopicWeights among the topics the bot's rank allows; regular voters are
-- preferred (RETURN_PCT), so some bots climb the ranks over the periods as players do.
--
-- KV `oramond-voting-bots`/`plan` = { period, target, cast, mood = { topic = { option = weight } } }.
-- Journal: "[ORAMOND] bot votes added bot=... topic=... option=... n=... rank=... period=... cast=.../..." per vote.

BotOramond = BotOramond or {}

local TICK_MS = 10 * 60 * 1000
local MAX_PER_TICK = 40 -- own default: the most votes the bots cast in one check (a server start mid-period catches up slowly)
local RETURN_PCT = 60 -- own default: the chance that the next voter is a bot that voted before
local CHUNK_MIN, CHUNK_MAX = 3, 15 -- own default: votes one bot casts at one visit to Marvin

local function store()
	return kv.scoped("oramond-voting-bots")
end

local function enabled()
	return configKeys.BOT_ORAMOND_VOTING_ENABLE == nil or configManager.getBoolean(configKeys.BOT_ORAMOND_VOTING_ENABLE)
end

local function range()
	if not configKeys.BOT_ORAMOND_VOTES_PER_PERIOD_MIN then
		return 150, 450
	end
	local lo = math.max(0, configManager.getNumber(configKeys.BOT_ORAMOND_VOTES_PER_PERIOD_MIN))
	local hi = math.max(lo, configManager.getNumber(configKeys.BOT_ORAMOND_VOTES_PER_PERIOD_MAX))
	return lo, hi
end

-- "shortcut=40,dungeon=30,boss=20,raid=10" -> { shortcut = 40, ... }; a topic left out weighs 0
local function topicWeights()
	local text = configKeys.BOT_ORAMOND_VOTE_TOPIC_WEIGHTS and configManager.getString(configKeys.BOT_ORAMOND_VOTE_TOPIC_WEIGHTS) or ""
	local w, any = {}, false
	for name, n in text:gmatch("([%a_]+)%s*=%s*(%d+)") do
		if OramondVoting.topics[name:lower()] then
			w[name:lower()] = tonumber(n)
			any = true
		end
	end
	if not any then
		for _, topicId in ipairs(OramondVoting.topicOrder) do
			w[topicId] = 1
		end
	end
	return w
end

local function weighted(list, weightOf)
	local total = 0
	for _, x in ipairs(list) do
		total = total + math.max(0, weightOf(x))
	end
	if total <= 0 then
		return nil
	end
	local r = math.random() * total
	for _, x in ipairs(list) do
		r = r - math.max(0, weightOf(x))
		if r <= 0 and weightOf(x) > 0 then
			return x
		end
	end
	return list[#list]
end

local function newPlan(period)
	local lo, hi = range()
	local mood = {}
	for _, topicId in ipairs(OramondVoting.topicOrder) do
		mood[topicId] = {}
		for _, option in ipairs(OramondVoting.topics[topicId].options) do
			mood[topicId][option.id] = math.random(1, 10)
		end
	end
	local plan = { period = period, target = math.random(lo, hi), cast = 0, mood = mood }
	store():set("plan", plan)
	logger.info("[ORAMOND] bot plan period={} target={} (range {}..{})", period, plan.target, lo, hi)
	return plan
end

local function currentPlan()
	local period = OramondVoting.periodOf()
	local plan = store():get("plan")
	if type(plan) ~= "table" or plan.period ~= period or type(plan.mood) ~= "table" then
		plan = newPlan(period)
	end
	return plan
end

local function onlineBots()
	local returning, fresh = {}, {}
	for _, p in ipairs(Game.getPlayers()) do
		if p:isBotPlayer() then
			if OramondVoting.getVotesCast(p) > 0 then
				returning[#returning + 1] = p
			else
				fresh[#fresh + 1] = p
			end
		end
	end
	return returning, fresh
end

-- One bot's visit to Marvin: n rights handed, n votes cast on a topic its rank allows, the promotion. Votes cast or 0.
local function visit(bot, n, plan, weights)
	local topics = OramondVoting.availableTopics(bot)
	local topicId = weighted(topics, function(t)
		return weights[t] or 0
	end)
	if not topicId then
		return 0
	end
	local options = {}
	for _, option in ipairs(OramondVoting.topics[topicId].options) do
		options[#options + 1] = option.id
	end
	local optionId = weighted(options, function(o)
		return (plan.mood[topicId] or {})[o] or 1
	end)
	-- the rights a player earns with the Oramond tasks (bots don't do them)
	bot:setStorageValue(Storage.Quest.U10_50.OramondQuest.VotingPoints, OramondVoting.getVotingRights(bot) + n)
	if not OramondVoting.castVotes(bot, topicId, optionId, n) then
		bot:setStorageValue(Storage.Quest.U10_50.OramondQuest.VotingPoints, math.max(0, OramondVoting.getVotingRights(bot) - n))
		logger.info("[ORAMOND] bot vote refused bot={} topic={} option={} n={} rank={}", bot:getName(), topicId, optionId, n, OramondVoting.getRank(bot))
		return 0
	end
	local promoted = OramondVoting.promote(bot)
	plan.cast = plan.cast + n
	logger.info(
		"[ORAMOND] bot votes added bot={} topic={} option={} n={} rank={}{} period={} cast={}/{} tally={}",
		bot:getName(),
		topicId,
		optionId,
		n,
		OramondVoting.getRank(bot),
		promoted and (" promoted=" .. promoted.name) or "",
		plan.period,
		plan.cast,
		plan.target,
		OramondVoting.getVotes(topicId, optionId)
	)
	return n
end

--- Casts up to `want` bot votes now. Returns the votes cast.
function BotOramond.cast(want)
	local plan = currentPlan()
	local weights = topicWeights()
	local returning, fresh = onlineBots()
	if #returning + #fresh == 0 then
		return 0
	end
	local done, tries = 0, 0
	while done < want and tries < want * 3 + 10 do
		tries = tries + 1
		local pool = (#returning > 0 and (#fresh == 0 or math.random(100) <= RETURN_PCT)) and returning or fresh
		local bot = pool[math.random(#pool)]
		local n = math.min(want - done, math.random(CHUNK_MIN, CHUNK_MAX))
		local cast = visit(bot, n, plan, weights)
		if cast > 0 and pool == fresh then
			for i, p in ipairs(fresh) do
				if p == bot then
					table.remove(fresh, i)
					break
				end
			end
			returning[#returning + 1] = bot
		end
		done = done + cast
	end
	store():set("plan", plan)
	return done
end

--- The plan as a line (GM /oramond botstatus).
function BotOramond.status()
	local plan = currentPlan()
	local start = OramondVoting.nextCount() - OramondVoting.PERIOD_DAYS * 86400
	local frac = math.min(1, math.max(0, (os.time() - start) / (OramondVoting.PERIOD_DAYS * 86400)))
	local returning, fresh = onlineBots()
	return string.format("bots enabled=%s period=%d target=%d cast=%d due=%d elapsed=%.1f%% voters=%d other=%d", tostring(enabled()), plan.period, plan.target, plan.cast, math.floor(plan.target * frac), frac * 100, #returning, #fresh)
end

--- A new plan for the open period (GM /oramond botreset: a fresh target and mood, as a new period would bring).
function BotOramond.reset()
	return newPlan(OramondVoting.periodOf())
end

local tick = GlobalEvent("BotOramondVoting")
function tick.onThink(interval)
	if not enabled() or not OramondVoting then
		return true
	end
	local plan = currentPlan()
	local start = OramondVoting.nextCount() - OramondVoting.PERIOD_DAYS * 86400
	local frac = math.min(1, math.max(0, (os.time() - start) / (OramondVoting.PERIOD_DAYS * 86400)))
	local due = math.floor(plan.target * frac) - plan.cast
	if due > 0 then
		BotOramond.cast(math.min(due, MAX_PER_TICK))
	end
	return true
end
tick:interval(TICK_MS)
tick:register()
