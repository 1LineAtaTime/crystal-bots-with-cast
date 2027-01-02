/**
 * Canary - A free and open-source MMORPG server emulator
 * Copyright (C) 2019-present OpenTibiaBR <opentibiabr@outlook.com>
 * License: https://github.com/opentibiabr/canary/blob/main/LICENSE
 */

// ============================================================================
// bot_spawnorder.cpp -- A player's summoned team hunts the spawn the player stands in.
//
//   spawn auto [n] | spawn <part of a hunt's name> [n] | spawn stop | spawn      (bot_verb.cpp, /party spawn)
//
// The team stays what it was: a party led by the player, every bot in state PARTY, no party hunt id. The order only names a
// tank (knight, else monk, else paladin) that walks the round of the hunt and gathers n monsters before the team fights,
// with the code of a normal hunt (tickLure, scanAndAttackMonster, followWaypoints); patrolsNow()/huntsNow() let that code
// run for a bot in state PARTY. The others play their team roles around the tank (doPartyFollow, branch A2).
// Differences to a hunt of bots only:
//   - the tank waits for the player (playerBehind), not the other way round, and never ends because the player is away;
//   - no bot opens a body (lootGatePasses: a real player is in the party);
//   - no clock, no supplies, no way there or back; the tank does not hold the hunt in activeHunts_, the PLAYER claims it.
// Rules without game headers: bot_spawnordercore.hpp.
//
// Journal: [SPAWN_ORDER] start|tank|wait|lap|end ...    `/cavebot spawnorders` lists the running ones.
// ============================================================================

#include "creatures/players/bot/bot_engine_impl.hpp"

namespace {
	constexpr int64_t TICK_MS = 500;
	constexpr int64_t CLAIM_EVERY_MS = 2000;
	constexpr int64_t CLAIM_TTL_MS = 60000;
	constexpr int64_t PAUSE_MS = 3000;       // the tank did something else this long (an order): find the route again
	constexpr int64_t TELL_BEHIND_MS = 30000; // the player is told once per wait
	constexpr int64_t NO_CLOCK_MS = 365LL * 24 * 3600 * 1000;
	constexpr uint32_t ROUTE_FAILS_MAX = 3;  // in a row without a kill between them

	std::string lowered(std::string s) {
		std::ranges::transform(s, s.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
		return s;
	}

	int32_t tiles(const Position &a, const Position &b) {
		return std::max(std::abs(static_cast<int32_t>(a.x) - static_cast<int32_t>(b.x)), std::abs(static_cast<int32_t>(a.y) - static_cast<int32_t>(b.y)));
	}

	// Tiles to the nearest point of the hunt's round on this floor; INT32_MAX = the round has none here.
	int32_t routeDist(const HuntScript &s, const Position &pos) {
		int32_t best = INT32_MAX;
		for (const auto &wp : s.patrolWaypoints) {
			if (wp.pos.z == pos.z) {
				best = std::min(best, tiles(wp.pos, pos));
			}
		}
		return best;
	}

	bool isHuntable(const HuntScript &s) {
		return s.enabled && !s.isQuest && s.scriptCategory == "hunt" && !s.patrolWaypoints.empty();
	}
} // namespace

const HuntScript* BotEngine::spawnOrderScript(uint32_t scriptId) const {
	for (const auto &s : huntScripts_) {
		if (s.id == scriptId) {
			return &s;
		}
	}
	return nullptr;
}

// Team mates hold fire until the tank is at its monster. A paladin tank shoots, and a monster that came for the tank is held
// wherever it stands.
bool BotEngine::orderTankHolds(const BotState &tank, const std::shared_ptr<Player> &tankPlayer, const std::shared_ptr<Creature> &target) const {
	return isSpawnOrderTank(tank.guid) && (getBaseVocation(tank.vocationId) == 3 || target->getAttackedCreature().get() == tankPlayer.get());
}

// While the tank gathers, the others hold fire: also when it hits a monster that is on one of us (pulling it off).
bool BotEngine::orderTankGathers(const BotState &tank) const {
	if (!isSpawnOrderTank(tank.guid)) {
		return false;
	}
	const auto run = s_lure.find(tank.guid);
	return run != s_lure.end() && run->second.phase == LurePhase::Luring;
}

// The bots that follow this player, awake and alive.
std::vector<BotState*> BotEngine::spawnOrderTeam(const std::shared_ptr<Player> &player) {
	std::vector<BotState*> team;
	const auto party = player ? player->getParty() : nullptr;
	if (!party) {
		return team;
	}
	const int64_t now = OTSYS_TIME();
	const auto add = [&](const std::shared_ptr<Player> &m) {
		if (!m || !m->isBotPlayer() || m->isRemoved() || m->getHealth() <= 0) {
			return;
		}
		BotState* b = getBotState(m->getGUID());
		if (!b || !b->active || b->hibernated || b->state != BotAIState::PARTY || b->deathPauseUntil > now || b->getPlayer() != m) {
			return;
		}
		const auto l = s_partyLeaderId.find(b->guid);
		if (l != s_partyLeaderId.end() && l->second == player->getID()) {
			team.push_back(b);
		}
	};
	add(party->getLeader());
	for (const auto &m : party->getMembers()) {
		add(m);
	}
	return team;
}

// The nearest point of the round the bot can WALK to, never a portal. Stairs of the round only when nothing else is in reach
// (the player stands at the entrance: followWaypoints takes them). -1 = none near enough.
int32_t BotEngine::spawnOrderEntry(const BotState &bot, const HuntScript &script) {
	const auto field = zWalkStepsFrom(bot.currentPos);
	int32_t best = -1;
	int32_t bestSteps = botspawn::ENTRY_MAX_STEPS + 1;
	int32_t stairs = -1;
	int32_t stairsSteps = botspawn::ENTRY_MAX_STEPS + 1;
	for (size_t i = 0; i < script.patrolWaypoints.size(); i++) {
		const auto &wp = script.patrolWaypoints[i];
		if ((wp.type != WaypointType::NODE && wp.type != WaypointType::STAND) || wp.pos.z != bot.currentPos.z
		    || tiles(wp.pos, bot.currentPos) > botspawn::ENTRY_MAX_STEPS) {
			continue;
		}
		if (!isWalkOnFcTile(wp.pos)) {
			const int32_t steps = field ? field->stepsTo(wp.pos) : tiles(wp.pos, bot.currentPos);
			if (steps >= 0 && steps < bestSteps) {
				bestSteps = steps;
				best = static_cast<int32_t>(i);
			}
			continue;
		}
		// The step field ends in front of stairs.
		for (int dx = -1; dx <= 1; dx++) {
			for (int dy = -1; dy <= 1; dy++) {
				const Position p(wp.pos.x + dx, wp.pos.y + dy, wp.pos.z);
				const int32_t steps = field ? field->stepsTo(p) : tiles(p, bot.currentPos);
				if (steps >= 0 && steps < stairsSteps) {
					stairsSteps = steps;
					stairs = static_cast<int32_t>(i);
				}
			}
		}
	}
	return best >= 0 ? best : stairs;
}

void BotEngine::dropSpawnOrderTank(BotState &bot) {
	const auto it = s_spawnOrderTank.find(bot.guid);
	if (it == s_spawnOrderTank.end()) {
		return;
	}
	if (const auto o = s_spawnOrder.find(it->second); o != s_spawnOrder.end() && o->second.tankGuid == bot.guid) {
		o->second.kills += bot.huntKillCount;
		o->second.tankGuid = 0;
	}
	s_spawnOrderTank.erase(it);
	clearLureKiteState(bot.guid);
	if (bot.state != BotAIState::PARTY) {
		return; // somebody gave it another task: that one owns the hunt fields now
	}
	bot.huntScriptId = 0;
	bot.huntTargetId = 0;
	bot.huntKillCount = 0;
	bot.huntEndTime = 0;
	bot.huntPhase = HuntPhase::PREPARING;
	bot.huntWaypointIdx = 0;
	bot.huntWaypointSkipCount = 0;
	bot.huntPatrolCycles = 0;
	bot.huntIgnoredMonsters.clear();
	if (const auto p = bot.getPlayer()) {
		p->setAttackedCreature(nullptr);
		if (!p->listWalkDir.empty()) {
			p->listWalkDir.clear();
			p->stopEventWalk();
		}
	}
}

// Chooses the tank and puts it on the round. Empty = done, else why not (for the player).
std::string BotEngine::appointSpawnOrderTank(SpawnOrder &o, const std::shared_ptr<Player> &player, const HuntScript &script) {
	const auto team = spawnOrderTeam(player);
	std::vector<botspawn::TankCand> cands;
	for (const auto* b : team) {
		const auto p = b->getPlayer();
		cands.push_back({ b->guid, getBaseVocation(b->vocationId), p ? p->getLevel() : 0 });
	}
	const int32_t pick = botspawn::chooseTank(cands);
	if (pick < 0) {
		return "Nobody here can block: the team needs a knight, a monk or a paladin.";
	}
	BotState &tank = *team[pick];
	const int32_t entry = spawnOrderEntry(tank, script);
	if (entry < 0) {
		return fmt::format("I can't walk to the round of '{}' from here. Bring us closer to where the monsters are.", script.name);
	}
	const int64_t now = OTSYS_TIME();
	clearLureKiteState(tank.guid);
	tank.huntScriptId = script.id;
	tank.huntPhase = HuntPhase::PATROLLING;
	tank.huntWaypointIdx = static_cast<size_t>(entry);
	tank.huntWaypointSkipCount = 0;
	tank.huntPatrolCycles = 0;
	tank.huntKillCount = 0;
	tank.huntTargetId = 0;
	tank.huntIgnoredMonsters.clear();
	tank.huntStartTime = now;
	tank.huntEndTime = now + NO_CLOCK_MS;
	tank.lastKillTime = 0;
	o.tankGuid = tank.guid;
	o.lapKills = 0;
	o.emptyLaps = 0;
	o.lastTankMs = now;
	o.hold = {};
	s_spawnOrderTank[tank.guid] = o.playerGuid;
	if (trailCfg_.enable) { // its way is recorded from here on: the others walk after it over the first stairs too
		for (const auto* b : team) {
			if (b->guid != tank.guid) {
				auto &want = s_trailWanted[tank.guid];
				want.botGuid = b->guid;
				want.creatureId = tank.getPlayer()->getID();
				want.expiresMs = now + TRAIL_WANT_TTL_MS;
			}
		}
	}
	botlog::debug("[SPAWN_ORDER] tank player='{}' bot='{}' voc={} lvl={} script={} entry={}/{} at=({},{},{}) team={}", player->getName(), tank.name,
		vocShortName(getBaseVocation(tank.vocationId)), cands[pick].level, script.id, entry + 1, script.patrolWaypoints.size(), tank.currentPos.x,
		tank.currentPos.y, tank.currentPos.z, team.size());
	return {};
}

void BotEngine::endSpawnOrder(uint32_t playerGuid, const char* why, const std::string &tell) {
	const auto it = s_spawnOrder.find(playerGuid);
	if (it == s_spawnOrder.end()) {
		return;
	}
	BotState* voice = it->second.tankGuid ? getBotState(it->second.tankGuid) : nullptr;
	if (voice) {
		dropSpawnOrderTank(*voice);
	}
	const SpawnOrder o = it->second;
	s_spawnOrder.erase(it);
	std::erase_if(playerClaims_, [&](const auto &kv) { return kv.second.spawnOrder && kv.second.guid == playerGuid; });
	botlog::debug("[SPAWN_ORDER] end player={} script={} '{}' why={} kills={} pulls={} min={}", playerGuid, o.scriptId, o.hunt, why, o.kills, o.pulls,
		(OTSYS_TIME() - o.startedMs) / 60000);
	const auto player = g_game().getPlayerByGUID(playerGuid);
	if (!player || tell.empty()) {
		return;
	}
	if (!voice || !voice->getPlayer() || voice->getPlayer()->isRemoved()) {
		const auto team = spawnOrderTeam(player);
		voice = team.empty() ? nullptr : team.front();
	}
	if (voice) {
		player->sendPrivateMessage(voice->getPlayer(), TALKTYPE_PRIVATE_FROM, tell);
	} else {
		player->sendTextMessage(MESSAGE_STATUS, tell);
	}
}

// The player holds the spawn while the order runs: no bot picks it, and a team of bots that hunts there walks home.
void BotEngine::keepSpawnOrderClaim(const SpawnOrder &o, const HuntScript &script, const std::string &playerName) {
	const int64_t now = OTSYS_TIME();
	bool have = false;
	for (auto &[sid, c] : playerClaims_) {
		if (now >= c.expiresAt || (sid != script.id && (script.spawnGroup.empty() || c.spawnGroup != script.spawnGroup))) {
			continue;
		}
		have = true;
		if (c.spawnOrder && c.guid == o.playerGuid) {
			c.expiresAt = now + CLAIM_TTL_MS;
		}
	}
	if (!have) {
		PlayerSpawnClaim c;
		c.guid = o.playerGuid;
		c.ownerName = playerName;
		c.scriptId = script.id;
		c.spawnGroup = script.spawnGroup;
		c.expiresAt = now + CLAIM_TTL_MS;
		c.spawnOrder = true;
		playerClaims_[script.id] = c;
	}
	if (!script.spawnGroup.empty()) {
		autoClaimEvictGroup(script.spawnGroup, playerName);
	}
}

// ---------------------------------------------------------------------------
// The order as the player gives it. `voice` = guid of the bot that answers (0 = none).
// ---------------------------------------------------------------------------
std::string BotEngine::spawnOrderCommand(const std::shared_ptr<Player> &player, const std::string &text, bool &ok, uint32_t &voice) {
	ok = false;
	voice = 0;
	if (!g_configManager().getBoolean(BOT_SPAWN_ORDER_ENABLE)) {
		return "This order is switched off on this server.";
	}
	const uint32_t guid = player->getGUID();
	const auto args = botspawn::parseArgs(text);
	const auto running = s_spawnOrder.find(guid);
	const auto team = spawnOrderTeam(player);
	if (!team.empty()) {
		voice = team.front()->guid;
	}
	if (running != s_spawnOrder.end() && running->second.tankGuid) {
		voice = running->second.tankGuid;
	}

	if (args.cmd == botspawn::Cmd::STATUS) {
		ok = true;
		if (running == s_spawnOrder.end()) {
			return "We follow you. 'spawn auto' = we hunt the spawn you are in, 'spawn auto 4' = gather 4 monsters at a time, 'spawn stop' = back to you.";
		}
		const SpawnOrder &o = running->second;
		const auto* script = spawnOrderScript(o.scriptId);
		const auto* tank = o.tankGuid ? getBotState(o.tankGuid) : nullptr;
		if (!script || !tank) {
			return fmt::format("Hunting '{}'.", o.hunt);
		}
		const uint8_t pack = effectiveMinMonsters(*tank, script);
		return fmt::format("Hunting '{}': {} leads, {}, {} kills in {} min.{}", o.hunt, tank->name,
			pack > 1 ? fmt::format("gathering {} monsters at a time", pack) : std::string("attacking what we meet"), o.kills + tank->huntKillCount,
			(OTSYS_TIME() - o.startedMs) / 60000, o.hold.playerSinceMs ? " Waiting for you." : "");
	}
	if (args.cmd == botspawn::Cmd::STOP) {
		if (running == s_spawnOrder.end()) {
			return "We are not hunting a spawn.";
		}
		endSpawnOrder(guid, "stop", "");
		ok = true;
		return "Okay, back to following you.";
	}

	if (team.empty()) {
		return "You have no bots in your party. Summon some first, for example: /party ek,ed,ms";
	}
	if (args.pack > lureCfg_.maxPack) {
		return fmt::format("{} are too many at once, {} at most.", args.pack, lureCfg_.maxPack);
	}

	// Which hunt.
	std::vector<botspawn::TankCand> tanks;
	for (const auto* b : team) {
		tanks.push_back({ b->guid, getBaseVocation(b->vocationId), b->getPlayer()->getLevel() });
	}
	const int32_t tankIdx = botspawn::chooseTank(tanks);
	if (tankIdx < 0) {
		return "Nobody here can block: the team needs a knight, a monk or a paladin.";
	}
	const Position pos = player->getPosition();
	const HuntScript* script = nullptr;
	if (args.cmd == botspawn::Cmd::NAME) {
		int32_t best = INT32_MAX;
		std::vector<const HuntScript*> hits;
		for (const auto &s : huntScripts_) {
			if (!isHuntable(s)) {
				continue;
			}
			const std::string n = lowered(s.name);
			if (n == args.name) {
				script = &s;
				break;
			}
			if (n.find(args.name) != std::string::npos) {
				hits.push_back(&s);
			}
		}
		if (!script) {
			if (hits.empty()) {
				return fmt::format("I know no hunt called '{}'. 'spawn auto' takes the one you are in.", args.name);
			}
			for (const auto* s : hits) {
				if (const int32_t d = routeDist(*s, pos); d < best) {
					best = d;
					script = s;
				}
			}
			if (!script) {
				return fmt::format("'{}' is not on this floor. Bring us there first.", hits.front()->name);
			}
		}
	} else {
		std::vector<botspawn::SpawnCand> cands;
		for (const auto &s : huntScripts_) {
			if (!isHuntable(s)) {
				continue;
			}
			const int32_t d = routeDist(s, pos);
			if (d > botspawn::NEAR_TILES) {
				continue;
			}
			botspawn::SpawnCand c { s.id, d, true, huntVocMaskAllows(s.vocationMask, tanks[tankIdx].baseVoc), s.levelMin };
			for (const auto &t : tanks) {
				c.fitsTeam = c.fitsTeam && huntVocMaskAllows(s.vocationMask, t.baseVoc);
			}
			cands.push_back(c);
		}
		const int32_t i = botspawn::chooseSpawn(cands, tanks[tankIdx].level);
		if (i < 0) {
			return "I know no hunt here. Lead us to where the monsters are and say it again, or name it: spawn <name>.";
		}
		script = spawnOrderScript(cands[i].scriptId);
	}

	const int64_t now = OTSYS_TIME();
	for (const auto &[sid, c] : playerClaims_) {
		if (now < c.expiresAt && c.guid != guid && (sid == script->id || (!script->spawnGroup.empty() && c.spawnGroup == script->spawnGroup))) {
			return fmt::format("{} hunts here already.", c.ownerName);
		}
	}

	// Earlier orders (stay, attack ...) end here: this one is for the whole team.
	for (const auto* b : team) {
		s_partyOrder.erase(b->guid);
	}
	const std::string packText = [&] {
		const uint8_t pack = botspawn::packWanted(args.pack, script->minMonsters, lureCfg_.defaultMin, lureCfg_.maxPack);
		return pack > 1 && lureCfg_.enable ? fmt::format("I gather {} monsters at a time", pack) : std::string("I attack what we meet");
	}();
	if (running != s_spawnOrder.end() && running->second.scriptId == script->id && running->second.tankGuid) {
		running->second.asked = args.pack;
		if (running->second.tankGuid) {
			clearLureRun(running->second.tankGuid);
		}
		ok = true;
		return fmt::format("Going on with '{}': {}.", script->name, packText);
	}

	endSpawnOrder(guid, "new_order", "");
	SpawnOrder o;
	o.playerGuid = guid;
	o.playerCid = player->getID();
	o.scriptId = script->id;
	o.hunt = script->name;
	o.asked = args.pack;
	o.startedMs = now;
	auto &slot = s_spawnOrder[guid] = o;
	if (const std::string why = appointSpawnOrderTank(slot, player, *script); !why.empty()) {
		s_spawnOrder.erase(guid);
		return why;
	}
	voice = slot.tankGuid;
	keepSpawnOrderClaim(slot, *script, player->getName());
	slot.lastClaimMs = now;
	botlog::debug("[SPAWN_ORDER] start player='{}' script={} '{}' asked={} at=({},{},{}) dist={}", player->getName(), script->id, script->name,
		args.pack, pos.x, pos.y, pos.z, routeDist(*script, pos));
	ok = true;
	const std::string warn = script->levelMin > tanks[tankIdx].level ? fmt::format(" Careful: this hunt is for level {} and up.", script->levelMin) : "";
	return fmt::format("Hunting '{}'. {}, the loot is yours.{}", script->name, packText, warn);
}

void BotEngine::tickSpawnOrders(int64_t now) {
	if (s_spawnOrder.empty() || now - s_spawnOrderTickMs < TICK_MS) {
		return;
	}
	s_spawnOrderTickMs = now;
	std::vector<uint32_t> guids;
	for (const auto &[guid, o] : s_spawnOrder) {
		guids.push_back(guid);
	}
	for (const uint32_t guid : guids) {
		const auto it = s_spawnOrder.find(guid);
		if (it == s_spawnOrder.end()) {
			continue;
		}
		SpawnOrder &o = it->second;
		const auto player = g_game().getPlayerByGUID(guid);
		if (!player || player->isRemoved() || player->getID() != o.playerCid || player->getHealth() <= 0) {
			endSpawnOrder(guid, "player_gone", "");
			continue;
		}
		const auto* script = spawnOrderScript(o.scriptId);
		if (!script) {
			endSpawnOrder(guid, "no_script", "");
			continue;
		}
		const auto team = spawnOrderTeam(player);
		if (std::ranges::none_of(team, [&](const BotState* b) { return b->guid == o.tankGuid; })) {
			if (BotState* old = o.tankGuid ? getBotState(o.tankGuid) : nullptr) {
				dropSpawnOrderTank(*old);
			}
			o.tankGuid = 0;
			if (const std::string why = appointSpawnOrderTank(o, player, *script); !why.empty()) {
				endSpawnOrder(guid, "no_tank", "We lost our tank, so we follow you again. Say 'spawn auto' when we can go on.");
				continue;
			}
		}
		if (now - o.lastClaimMs >= CLAIM_EVERY_MS) {
			o.lastClaimMs = now;
			keepSpawnOrderClaim(o, *script, player->getName());
		}
		if (o.hold.playerSinceMs == 0) {
			o.toldBehind = false;
		} else if (!o.toldBehind && now - o.hold.playerSinceMs > TELL_BEHIND_MS) {
			o.toldBehind = true;
			const auto* tank = getBotState(o.tankGuid);
			if (const auto tp = tank ? tank->getPlayer() : nullptr) {
				player->sendPrivateMessage(tp, TALKTYPE_PRIVATE_FROM, "We wait for you in the spawn. Say 'spawn stop' if we should come to you instead.");
			}
			botlog::debug("[SPAWN_ORDER] wait player='{}' script={} at=({},{},{})", player->getName(), o.scriptId, player->getPosition().x,
				player->getPosition().y, player->getPosition().z);
		}
	}
}

// ---------------------------------------------------------------------------
// One tick of the tank. Healing and the player's other orders ran before (doPartyFollow).
// endSpawnOrder may run inside the hunt code (abortHunt): `o` is not touched after a call that can do that.
// ---------------------------------------------------------------------------
void BotEngine::doSpawnOrderTank(BotState &bot, const std::shared_ptr<Player> &player, const std::shared_ptr<Player> &leader, SpawnOrder &o,
	const std::function<void(const std::shared_ptr<Creature> &)> &syncSecure) {
	const int64_t now = OTSYS_TIME();
	const uint32_t owner = o.playerGuid;
	const auto* script = spawnOrderScript(o.scriptId);
	if (!script) {
		return; // tickSpawnOrders ends it
	}
	// Back from "come", "stay" or an attack order: the round goes on at its nearest point.
	if (now - o.lastTankMs > PAUSE_MS) {
		const int32_t entry = spawnOrderEntry(bot, *script);
		if (entry < 0) {
			endSpawnOrder(owner, "off_route", "We are too far from the spawn now, so I follow you. Say 'spawn auto' when we are back.");
			return;
		}
		bot.huntWaypointIdx = static_cast<size_t>(entry);
		bot.huntWaypointSkipCount = 0;
		clearLureRun(bot.guid);
	}
	o.lastTankMs = now;

	const auto stand = [&] {
		if (!player->listWalkDir.empty()) {
			player->listWalkDir.clear();
			player->stopEventWalk();
		}
	};

	// Somebody attacks us: the same answer as in a team that follows.
	if (const auto foe = pickEkTankTarget(player, leader); foe && foe->getPlayer() && !humanPartyPvpBlocked(bot, foe, "spawn_order")) {
		clearLureRun(bot.guid);
		bot.huntTargetId = 0;
		syncSecure(foe);
		if (player->getAttackedCreature() != foe) {
			player->setAttackedCreature(foe);
		}
		castSpell(bot, foe);
		chaseTarget(bot, foe);
		return;
	}
	syncSecure(nullptr);

	// Who is behind?
	const Position lp = leader->getPosition();
	const auto latch = s_zChangeLatch.find(bot.guid);
	const int32_t sinceLanding = latch != s_zChangeLatch.end() && latch->second.to.z == bot.currentPos.z ? tiles(latch->second.to, bot.currentPos) : 99;
	const bool behind = botspawn::playerBehind(tiles(lp, bot.currentPos), static_cast<int32_t>(lp.z) - static_cast<int32_t>(bot.currentPos.z), sinceLanding);
	int32_t farthest = 0;
	for (const auto* b : spawnOrderTeam(leader)) {
		if (b->guid != bot.guid && !s_partyOrder.count(b->guid)) { // one that stays somewhere on your order is not waited for
			farthest = std::max(farthest, tiles(b->currentPos, bot.currentPos));
		}
	}
	const bool hold = botspawn::holdForTeam(o.hold, behind, farthest, trailCfg_.waitDist, trailCfg_.waitMaxMs, now);

	// Standing still because somebody is behind is not being stuck: it must not start a fight with half a group.
	if (const auto run = s_lure.find(bot.guid); hold && run != s_lure.end()) {
		run->second.lastMoveMs = now;
	}
	const LureVerdict verdict = tickLure(bot, script);
	bool luring = verdict == LureVerdict::Luring || verdict == LureVerdict::Pace;

	const auto reachable = [&](const Position &p) {
		FindPathParams fpp;
		fpp.fullPathSearch = true;
		fpp.clearSight = true;
		fpp.allowDiagonal = true;
		fpp.keepDistance = false;
		fpp.maxSearchDist = MONSTER_SCAN_RADIUS;
		fpp.minTargetDist = 0;
		fpp.maxTargetDist = getAttackRange(getBaseVocation(bot.vocationId));
		std::vector<Direction> dirs;
		return g_game().map.getPathMatching(player, p, dirs, FrozenPathingConditionCall(p), fpp);
	};
	const auto fightable = [&](const std::shared_ptr<Creature> &c) {
		if (!c || !c->getMonster() || c->isRemoved() || c->getHealth() <= 0 || c->getPosition().z != bot.currentPos.z
		    || tiles(c->getPosition(), bot.currentPos) > MONSTER_SCAN_RADIUS || bot.huntIgnoredMonsters.count(c->getID())) {
			return false;
		}
		if (const auto master = c->getMaster(); master && master->getPlayer()) {
			return false;
		}
		const auto run = s_runaway.find(bot.guid);
		return (run == s_runaway.end() || !botrunaway::isBenched(run->second, c->getID(), now)) && botCanHurt(bot, player, c, "spawn_order");
	};
	const auto take = [&](const std::shared_ptr<Creature> &c) {
		bot.huntTargetId = c->getID();
		bot.huntChaseFailCount = 0;
		player->setAttackedCreature(c);
	};

	// Too far ahead (a chase): back to the player, with whatever follows. A monster in reach is fought where it stands.
	if (const int32_t away = tiles(lp, bot.currentPos); botspawn::comeBack(away, static_cast<int32_t>(lp.z) - static_cast<int32_t>(bot.currentPos.z))) {
		const auto t = bot.huntTargetId ? g_game().getCreatureByID(bot.huntTargetId) : nullptr;
		if (!t || t->isRemoved() || tiles(t->getPosition(), bot.currentPos) > 1) {
			bot.huntTargetId = 0;
			if (player->getAttackedCreature()) {
				player->setAttackedCreature(nullptr);
			}
			if (now - o.lastBackMs >= 1000) { // a new path once a second, the way in between is walked
				o.lastBackMs = now;
				FindPathParams fpp;
				fpp.fullPathSearch = true;
				fpp.clearSight = false;
				fpp.allowDiagonal = true;
				fpp.maxSearchDist = botspawn::COME_BACK_MAX + 10;
				fpp.minTargetDist = 0;
				fpp.maxTargetDist = botspawn::PLAYER_WAIT_TILES - 2;
				std::vector<Direction> dirs;
				if (g_game().map.getPathMatching(player, lp, dirs, FrozenPathingConditionCall(lp), fpp) && !dirs.empty()) {
					stand();
					player->startAutoWalk(dirs);
					botlog::debug("[SPAWN_ORDER] back bot='{}' away={} steps={}", bot.name, away, dirs.size());
				}
			}
			return;
		}
	}

	// What the player attacks comes first, also while the tank gathers.
	if (const auto ht = leader->getAttackedCreature(); ht && ht->getID() != bot.huntTargetId && fightable(ht) && reachable(ht->getPosition())) {
		if (luring) {
			forceLureEngage(bot, 10, "player_attacks");
			luring = false;
		}
		take(ht);
	}
	// Still gathering and a monster is on the player or on a team mate: the tank takes it over, nobody else fires. A knight
	// walks up to it and taunts; a monk or a paladin has no taunt and hits it alone. tickLure starts the fight when the group is
	// complete, when somebody's health gets low, or when it takes too long.
	if (luring) {
		refreshSpectatorCacheIfStale(bot);
		std::shared_ptr<Creature> loose;
		int32_t looseKey = INT32_MAX;
		for (const uint32_t id : bot.cachedMonsterIds) {
			const auto c = g_game().getCreatureByID(id);
			const auto at = c ? c->getAttackedCreature() : nullptr;
			const auto victim = at ? at->getPlayer() : nullptr;
			if (!victim || victim == player || victim->getParty() != player->getParty() || !fightable(c)) {
				continue;
			}
			const int32_t key = (victim == leader ? 0 : 100) + tiles(c->getPosition(), bot.currentPos);
			if (key < looseKey && reachable(c->getPosition())) {
				looseKey = key;
				loose = c;
			}
		}
		if (loose) {
			const bool knight = getBaseVocation(bot.vocationId) == 4;
			if (player->getAttackedCreature() != (knight ? nullptr : loose)) {
				player->setAttackedCreature(knight ? nullptr : loose);
			}
			if (o.pullId != loose->getID()) {
				o.pullId = loose->getID();
				o.pulls++;
				botlog::debug("[SPAWN_ORDER] pull bot='{}' monster='{}' off='{}' dist={}", bot.name, loose->getName(), loose->getAttackedCreature()->getName(),
					tiles(loose->getPosition(), bot.currentPos));
			}
			if (tiles(loose->getPosition(), bot.currentPos) > 1) {
				chaseTarget(bot, loose);
			} else {
				stand();
			}
			if (knight) {
				tryCastChallenge(bot, "SPAWN_ORDER");
			} else {
				castSpell(bot, loose);
			}
			return;
		}
		o.pullId = 0;
		if (const auto at = player->getAttackedCreature(); at && at->getMonster()) {
			player->setAttackedCreature(nullptr);
		}
	}
	// Then whatever is on the player, on a team mate, on the tank itself: also a monster that is not on the hunt's list.
	if (!luring && bot.huntTargetId == 0) {
		refreshSpectatorCacheIfStale(bot);
		std::shared_ptr<Creature> best;
		int32_t bestKey = INT32_MAX;
		for (const uint32_t id : bot.cachedMonsterIds) {
			const auto c = g_game().getCreatureByID(id);
			const auto at = c ? c->getAttackedCreature() : nullptr;
			const auto victim = at ? at->getPlayer() : nullptr;
			if (!victim || victim->getParty() != player->getParty() || !fightable(c)) {
				continue;
			}
			const int32_t key = (victim == leader ? 0 : (victim == player ? 200 : 100)) + tiles(c->getPosition(), bot.currentPos);
			if (key < bestKey && reachable(c->getPosition())) {
				bestKey = key;
				best = c;
			}
		}
		if (best) {
			take(best);
		} else if (const auto run = s_lure.find(bot.guid); run != s_lure.end() && run->second.phase == LurePhase::Engaging && now - o.lastGatherMs > 1000) {
			// Nothing left on the team: on to the next group at once, not only when the whole screen is empty.
			o.lastGatherMs = now;
			clearLureRun(bot.guid);
			botlog::debug("[SPAWN_ORDER] gather bot='{}' want={} kills={}", bot.name, effectiveMinMonsters(bot, script), bot.huntKillCount);
		}
	}

	// While it waits for somebody the tank looks for no new fight: each one would lead it farther away.
	if (!luring && (bot.huntTargetId > 0 || !hold)) {
		const uint32_t before = bot.huntKillCount;
		scanAndAttackMonster(bot);
		if (!isSpawnOrderTank(bot.guid)) {
			return;
		}
		if (bot.huntKillCount != before) {
			o.routeFails = 0;
		}
	}
	if (verdict == LureVerdict::Pace && luring) {
		stand();
		return;
	}
	if (bot.huntTargetId > 0) {
		return;
	}
	if (hold) {
		stand();
		return;
	}
	if (!luring && bot.lastKillTime > 0 && now - bot.lastKillTime < 2000 && hasNearbyReachableTargets(bot)) {
		return;
	}

	if (bot.huntWaypointIdx >= script->patrolWaypoints.size()) {
		bot.huntWaypointIdx = 0;
		bot.huntPatrolCycles++;
		bot.huntIgnoredMonsters.clear();
		o.emptyLaps = bot.huntKillCount == o.lapKills ? o.emptyLaps + 1 : 0;
		o.lapKills = bot.huntKillCount;
		botlog::debug("[SPAWN_ORDER] lap player='{}' bot='{}' script={} laps={} kills={} empty={}", leader->getName(), bot.name, script->id,
			bot.huntPatrolCycles, bot.huntKillCount, o.emptyLaps);
		if (o.emptyLaps >= botspawn::EMPTY_LAPS_MAX) {
			endSpawnOrder(owner, "no_monsters", "There is nothing left to kill here, so I follow you again.");
			return;
		}
	}

	WaypointFollowConfig config;
	config.logPrefix = "PATROL";
	config.globalTimeoutMs = 0;
	config.perWpStuckMs = 30000;
	config.zChangeGraceMs = 500;
	config.enableLookaheadSkip = true;
	config.enableTeleportStand = true;
	config.cyclicRoute = true;
	const auto result = followWaypoints(bot, script->patrolWaypoints, bot.huntWaypointIdx, bot.huntWaypointSkipCount, config);
	if (!isSpawnOrderTank(bot.guid)) {
		return;
	}
	if (result.aborted) {
		const int32_t entry = ++o.routeFails > ROUTE_FAILS_MAX ? -1 : spawnOrderEntry(bot, *script);
		if (entry < 0) {
			endSpawnOrder(owner, "stuck", "I can't get any farther on this round, so I follow you again.");
			return;
		}
		bot.huntWaypointIdx = static_cast<size_t>(entry);
		bot.huntWaypointSkipCount = 0;
		return;
	}
	immuneBoxExit(bot);
}

// `/cavebot spawnorders`
std::string BotEngine::spawnOrdersText() {
	if (s_spawnOrder.empty()) {
		return "No summoned team hunts a spawn at the moment.";
	}
	std::string out = fmt::format("{} team(s) hunt a spawn for a player:\n", s_spawnOrder.size());
	for (const auto &[guid, o] : s_spawnOrder) {
		const auto player = g_game().getPlayerByGUID(guid);
		const auto* tank = o.tankGuid ? getBotState(o.tankGuid) : nullptr;
		const auto* script = spawnOrderScript(o.scriptId);
		out += fmt::format("  {}: '{}' (script {}), tank {} at ({},{},{}) wp {}/{}, pack {}, {} kills, {} min{}\n", player ? player->getName() : std::to_string(guid),
			o.hunt, o.scriptId, tank ? tank->name : "-", tank ? tank->currentPos.x : 0, tank ? tank->currentPos.y : 0, tank ? tank->currentPos.z : 0,
			tank ? tank->huntWaypointIdx + 1 : 0, script ? script->patrolWaypoints.size() : 0, tank ? effectiveMinMonsters(*tank, script) : 0,
			o.kills + (tank ? tank->huntKillCount : 0), (OTSYS_TIME() - o.startedMs) / 60000, o.hold.playerSinceMs ? ", waiting for the player" : "");
	}
	return out;
}
