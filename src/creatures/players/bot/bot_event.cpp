/**
 * Bot players - seasonal event strategies (engine side).
 */

// ============================================================================
// bot_event.cpp -- playerbots take part in the core's seasonal events.
//
// The decision kernel is bot_eventcore.hpp (pure, unit-tested). This TU is the engine half:
//  - the WORLD ADAPTER reads each event's own state from the core (A Piece of Cake: the
//    `a_piece_of_cake` KV scope, the player bite storages, live Cake Golems near the raid spots;
//    Halloween: The Mutated Pumpkin creature west of Darashia). Nothing here runs or edits an
//    event: the Lua scripts own it, bots only act inside it like players;
//  - the JOIN BIN, called from doActivityReroll (live and virtual): an active event is one
//    option of the next-task roll (botEventJoinChancePct, per-event cap);
//  - the RUN: TRAVEL (startTravel, boats/carpets) -> APPROACH (authored leg with the NPC ride,
//    then a planner walk) -> PERFORM (the stage's strategy) -> LEAVE (the way back) -> reroll;
//  - the VIRTUAL TWIN: a hibernated bot travels with the virtual travel sim, then arrives on a
//    timer and stands at the site, so a player who walks up finds the crowd (proximity wake);
//  - telemetry `[EVENT]` and `/cavebot event ...`.
// ============================================================================

#include "creatures/players/bot/bot_engine_impl.hpp"
#include "creatures/monsters/monster.hpp"
#include "lua/creature/actions.hpp"

#include <sstream>

using botevent::Act;
using botevent::EventId;
using botevent::Leg;
using botevent::Phase;

namespace {

	// ---------------------------------------------------------------------------------------
	// Strategy table: locations and ids, copied from the core's own event config
	// (data-global/scripts/lib/a_piece_of_cake_config.lua, globalevents/others/halloween.lua,
	// startup/tables/tile.lua for the extraction spots) and the authored legs 2156/2157.
	// ---------------------------------------------------------------------------------------
	constexpr uint32_t TOWN_CARLIN = 6, TOWN_THAIS = 8, TOWN_EDRON = 11, TOWN_DARASHIA = 13, TOWN_LIBERTY = 14;

	// Cake Keep Isle: served from Edron. Region = Cormaya + the isle (past Captain Seahorse's boat).
	// Leg 2156: Edron -> Captain Seahorse 'cormaya' -> Cormaya south road. Leg 2157 the way back
	// (Pemaret 'edron'). Stand: the tower edge past the bridge (33301-33305, 32052-32059), so the crowd
	// does not block the bridge exit (scale run: a stand at the bridge end made walks detour into a hole).
	const botevent::Site kCakeIsle { "Cake Keep Isle", TOWN_EDRON, { 33255, 31940, 33400, 32110, 5, 8 }, 2156,
		                             { 33305, 32066, 7 }, 6, 2157, { 33202, 31807, 7 } };
	constexpr botevent::Pt kCakeBackLegStart { 33305, 32066, 7 }; // first row of leg 2157, the tower edge
	const botevent::Box kCakeTower { 33287, 32065, 33330, 32103, 7, 7 }; // CakeQuest.Config.TowerBoundingBox, EatingFloorZ
	constexpr uint16_t kCakeEdible[2] = { 12085, 12086 }; // CakeQuest.Items.CakeEdibleIds
	constexpr uint16_t kSubstance = 12143; // CakeQuest.Items.SweetAndSugarySubstance
	constexpr uint32_t ST_BITES = 43231, ST_LASTBITE = 43232, ST_WINSTART = 43233; // CakeQuest.PlayerStorage
	constexpr int32_t BITE_COOLDOWN_S = 90; // CakeQuest.Config.BITE_COOLDOWN_SECONDS
	constexpr int32_t MAX_BITES = 12; // CakeQuest.Config.MAX_BITES_PER_PLAYER_PER_WINDOW

	// Stage 1 raid cities (CakeQuest.Positions.Cities / BakersNPCs). The whole city is the region.
	struct RaidCity {
		botevent::Site site;
		Position spots[2];
		Position baker;
	};
	const RaidCity kRaid[5] = {
		{ { "Carlin raid", TOWN_CARLIN, { 32280, 31750, 32420, 31850, 7, 7 }, 0, { 32345, 31800, 7 }, 6, 0, {} },
		  { Position(32381, 31785, 7), Position(32310, 31789, 7) }, Position(32345, 31819, 7) },
		{ { "Thais raid", TOWN_THAIS, { 32290, 32190, 32420, 32290, 7, 7 }, 0, { 32356, 32230, 7 }, 6, 0, {} },
		  { Position(32324, 32216, 7), Position(32390, 32214, 7) }, Position(32348, 32272, 7) },
		{ { "Edron raid", TOWN_EDRON, { 33140, 31780, 33270, 31900, 7, 7 }, 0, { 33200, 31840, 7 }, 6, 0, {} },
		  { Position(33160, 31824, 7), Position(33222, 31880, 7) }, Position(33248, 31799, 7) },
		{ { "Darashia raid", TOWN_DARASHIA, { 33175, 32380, 33285, 32480, 7, 7 }, 0, { 33215, 32440, 7 }, 6, 0, {} },
		  { Position(33264, 32446, 7), Position(33195, 32463, 7) }, Position(33192, 32401, 7) },
		{ { "Liberty Bay raid", TOWN_LIBERTY, { 32270, 32780, 32395, 32890, 7, 7 }, 0, { 32320, 32830, 7 }, 6, 0, {} },
		  { Position(32317, 32835, 7), Position(32288, 32871, 7) }, Position(32375, 32798, 7) },
	};

	// Halloween: The Mutated Pumpkin spawns at one of three tiles west of Darashia (halloween.lua).
	// Darashia's surface is inside the region, so a bot in Darashia simply walks out. home = the
	// Darashia west exit (city_routes 'west.exit'): a bot that leaves (low health, time up) walks off
	// the fight before its next task instead of rerolling inside the pumpkin's area (debug arm 1).
	const botevent::Site kPumpkinSite { "Darashia west", TOWN_DARASHIA, { 33040, 32340, 33300, 32520, 7, 7 }, 0,
		                                { 33102, 32399, 7 }, 8, 0, { 33194, 32431, 7 } };
	const Position kPumpkinSpawns[3] = { Position(33115, 32397, 7), Position(33095, 32382, 7), Position(33091, 32417, 7) };
	constexpr const char* kPumpkinName = "the mutated pumpkin";
	constexpr const char* kGolemName = "cake golem";

	// ---------------------------------------------------------------------------------------
	// World adapter cache + runtime switches + telemetry. Engine-lifetime (fresh on reload).
	// ---------------------------------------------------------------------------------------
	struct EventWorld {
		int64_t nextRefreshMs = 0, nextKvMs = 0, nextPumpkinScanMs = 0, nextCakeScanMs = 0, nextSummaryMs = 0;
		bool cakeKvPresent = false;
		int32_t cakeStage = 0, cakeLayer = 0, cakeProgress = 0, golemsLured = 0, substances = 0;
		bool cakeWindow = false;
		int64_t cakeWindowStart = 0;
		std::array<int32_t, 5> golems {};
		std::vector<Position> cakeEdible;
		uint32_t pumpkinId = 0;
		Position pumpkinPos {};
		int32_t pumpkinHpPct = 0;
		int8_t enabledOverride = -1; // -1 = config, 0 off, 1 on
		std::array<int64_t, 3> forcedUntil {};
		// telemetry, totals since load
		std::array<uint64_t, 3> joins {}, arrives {}, leaves {}, aborts {};
		std::array<std::array<uint64_t, 8>, 3> verdicts {};
		uint64_t bites = 0, biteMiss = 0, kills = 0, looted = 0, delivered = 0, pumpkinKills = 0;
		std::map<std::string, uint64_t> endReasons;
		// Stage-2 cake tiles a bot could not reach (one shared scan feeds every bot, so a tile
		// walled in from this side would be picked again and again). Per run, cleared at its end.
		std::unordered_map<uint32_t, std::pair<Position, int64_t>> cakeChase; // guid -> tile, since
		std::unordered_map<uint32_t, std::vector<Position>> cakeSkip;
		uint64_t cakeUnreach = 0;
	};
	EventWorld s_ev;
	constexpr int64_t CAKE_REACH_MS = 45000; // the stand is <= 10 tiles from every edible tile
	constexpr int32_t DISPLACED_MARGIN = 20; // tiles outside the site region before a run is given up

	inline int32_t evCheb(const Position &a, const Position &b) {
		return std::max(std::abs(static_cast<int32_t>(a.x) - static_cast<int32_t>(b.x)), std::abs(static_cast<int32_t>(a.y) - static_cast<int32_t>(b.y)));
	}
	inline botevent::Pt toPt(const Position &p) {
		return { p.x, p.y, p.z };
	}
	inline Position toPos(const botevent::Pt &p) {
		return Position(static_cast<uint16_t>(p.x), static_cast<uint16_t>(p.y), static_cast<uint8_t>(p.z));
	}
	inline std::string lower(std::string s) {
		std::transform(s.begin(), s.end(), s.begin(), [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
		return s;
	}
	inline size_t evIdx(EventId e) {
		return static_cast<size_t>(e) < 3 ? static_cast<size_t>(e) : 0;
	}
	inline bool isEdibleId(uint16_t id) {
		return id == kCakeEdible[0] || id == kCakeEdible[1];
	}
	bool tileHasEdible(const std::shared_ptr<Tile> &tile) {
		if (!tile) {
			return false;
		}
		if (const auto g = tile->getGround(); g && isEdibleId(g->getID())) {
			return true;
		}
		if (const auto* items = tile->getItemList()) {
			for (const auto &it : *items) {
				if (it && isEdibleId(it->getID())) {
					return true;
				}
			}
		}
		return false;
	}
	std::shared_ptr<Item> edibleItemAt(const Position &pos) {
		const auto tile = g_game().map.getTile(pos);
		if (!tile) {
			return nullptr;
		}
		if (const auto* items = tile->getItemList()) {
			for (const auto &it : *items) {
				if (it && isEdibleId(it->getID())) {
					return it;
				}
			}
		}
		if (const auto g = tile->getGround(); g && isEdibleId(g->getID())) {
			return g;
		}
		return nullptr;
	}
	bool standable(const Position &pos, uint32_t selfId) {
		const auto tile = g_game().map.getTile(pos);
		if (!tile || !tile->getGround() || tile->hasFlag(TILESTATE_BLOCKSOLID) || tile->hasFlag(TILESTATE_FLOORCHANGE)) {
			return false;
		}
		const auto c = tile->getTopCreature();
		return !c || c->getID() == selfId;
	}
	std::shared_ptr<Container> substanceCorpse(const Position &pos, std::shared_ptr<Item>* outItem) {
		const auto tile = g_game().map.getTile(pos);
		if (!tile) {
			return nullptr;
		}
		const auto* items = tile->getItemList();
		if (!items) {
			return nullptr;
		}
		for (const auto &it : *items) {
			const auto c = it ? it->getContainer() : nullptr;
			if (!c) {
				continue;
			}
			for (const auto &inner : c->getItemList()) {
				if (inner && inner->getID() == kSubstance) {
					if (outItem) {
						*outItem = inner;
					}
					return c;
				}
			}
		}
		return nullptr;
	}
	std::shared_ptr<Creature> nearestMonsterNamed(const Position &at, const char* name, int32_t radius) {
		std::shared_ptr<Creature> best;
		int32_t bestD = INT32_MAX;
		for (const auto &spec : Spectators().find<Monster>(at, false, radius, radius, radius, radius)) {
			if (!spec || spec->isRemoved() || spec->getHealth() <= 0 || spec->getPosition().z != at.z) {
				continue;
			}
			if (lower(spec->getName()) != name) {
				continue;
			}
			const int32_t d = evCheb(spec->getPosition(), at);
			if (d < bestD) {
				bestD = d;
				best = spec;
			}
		}
		return best;
	}
	void noteEnd(const char* reason) {
		s_ev.endReasons[reason]++;
	}

} // namespace

// =============================================================================================
// World adapter
// =============================================================================================

void BotEngine::eventTick(int64_t nowMs) {
	if (nowMs >= s_ev.nextRefreshMs) {
		s_ev.nextRefreshMs = nowMs + 3000;
		// --- A Piece of Cake: the KV scope the Lua quest writes (CakeQuest.KV) ---
		if (nowMs >= s_ev.nextKvMs) {
			bool found = false;
			s_ev.cakeStage = static_cast<int32_t>(botcompat::kvNumber("a_piece_of_cake", "stage", 0, &found));
			s_ev.cakeKvPresent = found;
			if (found && s_ev.cakeStage > 0) {
				s_ev.cakeLayer = static_cast<int32_t>(botcompat::kvNumber("a_piece_of_cake", "currentLayer", 0));
				s_ev.cakeProgress = static_cast<int32_t>(botcompat::kvNumber("a_piece_of_cake", "layerProgress", 0));
				s_ev.cakeWindow = botcompat::kvBool("a_piece_of_cake", "eatingWindowActive", false);
				s_ev.cakeWindowStart = static_cast<int64_t>(botcompat::kvNumber("a_piece_of_cake", "eatingWindowStartedAt", 0));
				s_ev.golemsLured = static_cast<int32_t>(botcompat::kvNumber("a_piece_of_cake", "golemsLured", 0));
				s_ev.substances = static_cast<int32_t>(botcompat::kvNumber("a_piece_of_cake", "substancesDelivered", 0));
			}
			// A key that does not exist costs KVStore a DB read per get: poll it every 10 s until
			// the quest has written it once (from then on it lives in the KV cache). 10 s: one cheap query, and
			// a stage set by `/cakequest` is seen quickly (60 s made the client check race it).
			s_ev.nextKvMs = nowMs + (found ? 3000 : 10000);
		}
		// Live raid golems per city, only while stage 1 runs (or the event is forced).
		const bool cakeForced = s_ev.forcedUntil[evIdx(EventId::CAKE)] > nowMs;
		for (size_t i = 0; i < 5; ++i) {
			s_ev.golems[i] = 0;
			if (s_ev.cakeStage != 1 && !cakeForced) {
				continue;
			}
			const auto &rc = kRaid[i];
			const Position c((rc.spots[0].x + rc.spots[1].x) / 2, (rc.spots[0].y + rc.spots[1].y) / 2, 7);
			for (const auto &spec : Spectators().find<Monster>(c, false, 45, 45, 35, 35)) {
				if (spec && !spec->isRemoved() && spec->getHealth() > 0 && spec->getPosition().z == 7 && lower(spec->getName()) == kGolemName) {
					s_ev.golems[i]++;
				}
			}
		}
		// The edible ground floor of the cake tower (stage 2): one shared scan for every bot.
		if ((s_ev.cakeStage == 2 || cakeForced) && nowMs >= s_ev.nextCakeScanMs) {
			s_ev.nextCakeScanMs = nowMs + 5000;
			s_ev.cakeEdible.clear();
			for (int32_t x = kCakeTower.x0; x <= kCakeTower.x1; ++x) {
				for (int32_t y = kCakeTower.y0; y <= kCakeTower.y1; ++y) {
					const Position p(static_cast<uint16_t>(x), static_cast<uint16_t>(y), 7);
					if (tileHasEdible(g_game().map.getTile(p))) {
						s_ev.cakeEdible.push_back(p);
					}
				}
			}
		} else if (s_ev.cakeStage != 2 && !cakeForced) {
			s_ev.cakeEdible.clear();
		}
		// --- Halloween: The Mutated Pumpkin, a creature the Lua globalevent spawns ---
		if (s_ev.pumpkinId != 0) {
			const auto c = g_game().getCreatureByID(s_ev.pumpkinId);
			if (!c || c->isRemoved() || c->getHealth() <= 0) {
				g_logger().info("[EVENT] pumpkin gone id={} lastPos=({},{},{}) engaged={}", s_ev.pumpkinId, s_ev.pumpkinPos.x,
				                s_ev.pumpkinPos.y, s_ev.pumpkinPos.z, [this] {
									uint32_t n = 0;
									for (const auto &[g, r] : eventRuns_) {
										n += (r.ev == EventId::HALLOWEEN && r.engaged) ? 1 : 0;
									}
									return n;
								}());
				s_ev.pumpkinKills++;
				s_ev.pumpkinId = 0;
			} else {
				s_ev.pumpkinPos = c->getPosition();
				s_ev.pumpkinHpPct = c->getMaxHealth() > 0 ? static_cast<int32_t>(static_cast<int64_t>(c->getHealth()) * 100 / c->getMaxHealth()) : 0;
			}
		}
		if (s_ev.pumpkinId == 0 && nowMs >= s_ev.nextPumpkinScanMs) {
			s_ev.nextPumpkinScanMs = nowMs + 10000;
			if (const auto p = nearestMonsterNamed(toPos(kPumpkinSite.stand), kPumpkinName, 45)) {
				s_ev.pumpkinId = p->getID();
				s_ev.pumpkinPos = p->getPosition();
				g_logger().info("[EVENT] pumpkin seen id={} pos=({},{},{})", s_ev.pumpkinId, s_ev.pumpkinPos.x, s_ev.pumpkinPos.y, s_ev.pumpkinPos.z);
			}
		}
	}

	// --- 60 s summary while anything is going on ---
	if (nowMs >= s_ev.nextSummaryMs) {
		s_ev.nextSummaryMs = nowMs + 60000;
		for (const auto &spec : botevent::eventTable()) {
			int32_t stage = 0;
			const bool active = eventActive(spec.id, &stage);
			std::array<uint32_t, 4> ph {};
			uint32_t virt = 0, total = 0;
			for (const auto &[g, r] : eventRuns_) {
				if (r.ev != spec.id) {
					continue;
				}
				total++;
				ph[static_cast<size_t>(r.phase)]++;
				virt += r.virt ? 1 : 0;
			}
			if (!active && total == 0) {
				continue;
			}
			const size_t i = evIdx(spec.id);
			const auto &v = s_ev.verdicts[i];
			std::string world;
			if (spec.id == EventId::CAKE) {
				world = fmt::format("stage={} layer={} progress={} window={} golemsLured={} substances={} golemsLive={},{},{},{},{} edible={}",
				                    s_ev.cakeStage, s_ev.cakeLayer, s_ev.cakeProgress, s_ev.cakeWindow ? 1 : 0, s_ev.golemsLured, s_ev.substances,
				                    s_ev.golems[0], s_ev.golems[1], s_ev.golems[2], s_ev.golems[3], s_ev.golems[4], s_ev.cakeEdible.size());
			} else {
				world = fmt::format("pumpkin={} hp={}% pos=({},{},{}) pumpkinKills={}", s_ev.pumpkinId, s_ev.pumpkinHpPct, s_ev.pumpkinPos.x,
				                    s_ev.pumpkinPos.y, s_ev.pumpkinPos.z, s_ev.pumpkinKills);
			}
			g_logger().info("[EVENT] 60s ev={} active={} stage={} forced={} runs={} (travel={} approach={} perform={} leave={} virt={}) "
			                "totals join={} arrive={} leave={} abort={} bites={} biteMiss={} kills={} looted={} delivered={} "
			                "verdicts yes={} level={} premium={} voc={} cap={} roll={} | {}",
			                botevent::eventName(spec.id), active ? 1 : 0, stage, s_ev.forcedUntil[i] > nowMs ? 1 : 0, total, ph[0], ph[1], ph[2], ph[3],
			                virt, s_ev.joins[i], s_ev.arrives[i], s_ev.leaves[i], s_ev.aborts[i], s_ev.bites, s_ev.biteMiss, s_ev.kills, s_ev.looted,
			                s_ev.delivered, v[0], v[3], v[4], v[5], v[6], v[7], world);
		}
	}
}

// Is this event (stage) running in the world? Read from the adapter cache, never from a date.
bool BotEngine::eventActive(EventId ev, int32_t* stage) const {
	const int64_t now = OTSYS_TIME();
	const bool forced = s_ev.forcedUntil[evIdx(ev)] > now;
	if (ev == EventId::CAKE) {
		int32_t st = s_ev.cakeStage;
		bool golems = false;
		for (const int32_t g : s_ev.golems) {
			golems = golems || g > 0;
		}
		bool on = st == 2 || (st == 1 && golems);
		if (forced && !on) {
			st = st == 1 ? 1 : 2; // a forced test with no quest running goes to the isle
			on = true;
		}
		if (stage) {
			*stage = st;
		}
		return on;
	}
	if (ev == EventId::HALLOWEEN) {
		if (stage) {
			*stage = 1;
		}
		return s_ev.pumpkinId != 0 || forced;
	}
	return false;
}

const botevent::Site* BotEngine::eventSite(const EventRun &run) const {
	if (run.ev == EventId::HALLOWEEN) {
		return &kPumpkinSite;
	}
	if (run.ev == EventId::CAKE) {
		return run.stage == 1 ? &kRaid[std::min<uint8_t>(run.site, 4)].site : &kCakeIsle;
	}
	return nullptr;
}

bool BotEngine::isEventPerforming(uint32_t guid) const {
	const auto it = eventRuns_.find(guid);
	return it != eventRuns_.end() && it->second.phase == Phase::PERFORM && !it->second.virt;
}

// =============================================================================================
// Join
// =============================================================================================

bool BotEngine::tryJoinEvent(BotState &bot) {
	const bool enabled = s_ev.enabledOverride >= 0 ? s_ev.enabledOverride == 1 : g_configManager().getBoolean(BOT_EVENT_ENABLE);
	if (!enabled || isEventRunning(bot.guid) || bot.isQuestBot) {
		return false;
	}
	// Active events, weighted by their table weight.
	std::vector<const botevent::EventSpec*> act;
	std::vector<int32_t> w;
	for (const auto &spec : botevent::eventTable()) {
		if (eventActive(spec.id)) {
			act.push_back(&spec);
			w.push_back(std::max(1, spec.weight));
		}
	}
	if (act.empty()) {
		return false;
	}
	const auto* spec = act[act.size() == 1 ? 0 : weightedPick(w)];
	const auto player = bot.getPlayer();
	int32_t running = 0;
	for (const auto &[g, r] : eventRuns_) {
		running += r.ev == spec->id ? 1 : 0;
	}
	botevent::JoinIn in;
	in.enabled = true;
	in.active = true;
	in.level = player ? static_cast<int32_t>(player->getLevel()) : static_cast<int32_t>(bot.cachedLevel);
	in.premium = player ? player->isPremium() : true; // the bot account is premium; a hibernated bot has no Player to ask
	in.vocBit = static_cast<uint8_t>(huntVocBit(getBaseVocation(bot.vocationId)));
	in.maxHp = player ? static_cast<int32_t>(player->getMaxHealth()) : botevent::estimatedMaxHp(in.vocBit, in.level);
	in.running = running;
	in.cap = std::max(0, std::min(spec->cap, static_cast<int32_t>(g_configManager().getNumber(BOT_EVENT_MAX_BOTS))));
	in.chancePct = static_cast<int32_t>(g_configManager().getNumber(BOT_EVENT_JOIN_CHANCE_PCT));
	in.roll = uniform_random(1, 100);
	const auto verdict = botevent::decideJoin(spec->elig, in);
	s_ev.verdicts[evIdx(spec->id)][static_cast<size_t>(verdict)]++;
	if (verdict != botevent::Join::YES) {
		return false;
	}
	return startEventRun(bot, spec->id, "roll", false);
}

bool BotEngine::startEventRun(BotState &bot, EventId ev, const char* why, bool force) {
	if (isEventRunning(bot.guid)) {
		return false;
	}
	int32_t stage = 0;
	if (!eventActive(ev, &stage) && !force) {
		return false;
	}
	if (stage == 0) {
		stage = ev == EventId::CAKE ? 2 : 1;
	}
	const int64_t now = OTSYS_TIME();
	EventRun run;
	run.ev = ev;
	run.stage = stage;
	run.joinedMs = now;
	if (ev == EventId::CAKE && stage == 1) {
		// The bot's own city when golems raid it, else the city with the most golems left.
		int32_t best = -1;
		for (size_t i = 0; i < 5; ++i) {
			if (kRaid[i].site.townId == bot.townId && (s_ev.golems[i] > 0 || force)) {
				best = static_cast<int32_t>(i);
				break;
			}
		}
		if (best < 0) {
			int32_t most = 0;
			for (size_t i = 0; i < 5; ++i) {
				if (s_ev.golems[i] > most) {
					most = s_ev.golems[i];
					best = static_cast<int32_t>(i);
				}
			}
		}
		run.site = static_cast<uint8_t>(best < 0 ? 1 : best); // forced with no raid: Thais
	}
	auto &r = eventRuns_[bot.guid] = run;
	const auto* site = eventSite(r);
	s_ev.joins[evIdx(ev)]++;
	int32_t running = 0;
	for (const auto &[g, x] : eventRuns_) {
		running += x.ev == ev ? 1 : 0;
	}
	// The bot leaves whatever idle state it had; the run drives it from the next tick on.
	bot.dwellUntil = 0;
	bot.currentPOI = nullptr;
	bot.nextRerollTime = now + 3600000;
	r.virt = bot.hibernated;
	if (bot.state == BotAIState::DWELLING) {
		bot.state = BotAIState::IDLE;
	}
	g_logger().info("[EVENT] join bot='{}' guid={} ev={} stage={} site='{}' from=({},{},{}) town={} lvl={} hib={} why={} running={}",
	                bot.name, bot.guid, botevent::eventName(ev), stage, site ? site->name : "?", bot.currentPos.x, bot.currentPos.y,
	                bot.currentPos.z, bot.townId, bot.cachedLevel, bot.hibernated ? 1 : 0, why, running);
	castLog(bot, fmt::format("EVENT: joining {} (stage {}) at {}", botevent::eventName(ev), stage, site ? site->name : "?"));
	return true;
}

// =============================================================================================
// Legs
// =============================================================================================

void BotEngine::eventWalkTo(BotState &bot, EventRun &run, const Position &goal) {
	bot.walkTarget = goal;
	bot.hasWalkTarget = true;
	bot.currentPOI = nullptr;
	bot.pendingNavDest.clear();
	bot.followingCityRoute = false;
	bot.pathFailCount = 0;
	bot.state = BotAIState::IDLE;
	s_plannerWalk[bot.guid] = goal;
	s_walkTargetTimer.erase(bot.guid);
	run.walkGoal = goal;
	run.leg = Leg::WALK;
	run.legStartMs = OTSYS_TIME();
}

bool BotEngine::eventStartLeg(BotState &bot, EventRun &run, Leg leg, const botevent::Site &site, bool leaving) {
	auto &tries = leaving ? run.leaveTries : run.tries;
	const int64_t now = OTSYS_TIME();
	if (leg == Leg::TOWN) {
		tries.town++;
		startTravel(bot, site.townId);
		const bool ok = bot.travelDestTownId == site.townId || bot.state == BotAIState::TRAVELING;
		g_logger().info("[EVENT] leg bot='{}' guid={} ev={} leg=town to={} ok={} try={} hib={}", bot.name, bot.guid,
		                botevent::eventName(run.ev), site.townId, ok ? 1 : 0, tries.town, bot.hibernated ? 1 : 0);
		if (ok) {
			run.leg = Leg::TOWN;
			run.legStartMs = now;
			run.phase = leaving ? Phase::LEAVE : Phase::TRAVEL;
		}
		return ok;
	}
	if (leg == Leg::SCRIPT) {
		const uint32_t id = leaving ? site.backScriptId : site.legScriptId;
		const HuntScript* script = nullptr;
		for (const auto &s : huntScripts_) {
			if (s.id == id) {
				script = &s;
				break;
			}
		}
		if (!script || script->travelToWaypoints.empty()) {
			tries.script++;
			g_logger().warn("[EVENT] leg bot='{}' guid={} ev={} leg=script id={} -> missing", bot.name, bot.guid, botevent::eventName(run.ev), id);
			return false;
		}
		// Walk in first when no row of the leg is near: a bot landing by boat at the Edron harbour
		// (33255,31840) is in "another component" for the route oracle, which skipped every row up to
		// the NPC ride and fell back to boarding it with a teleport (runs 4 and 6). A city walk to the
		// first row is an ordinary planner walk.
		if (!leaving && tries.walk < 2) { // leaves the final walk to the stand at least 2 of its 4 tries
			int32_t nearD = INT32_MAX;
			for (const auto &w : script->travelToWaypoints) {
				if (w.pos.z == bot.currentPos.z && w.type != WaypointType::NPC_INTERACT) {
					nearD = std::min(nearD, evCheb(w.pos, bot.currentPos));
				}
			}
			if (nearD > 8) {
				tries.walk++;
				const Position first = script->travelToWaypoints.front().pos;
				eventWalkTo(bot, run, first);
				run.phase = Phase::APPROACH;
				g_logger().info("[EVENT] leg bot='{}' guid={} ev={} leg=walk-in to=({},{},{}) script={} near={} try={}", bot.name, bot.guid,
				                botevent::eventName(run.ev), first.x, first.y, first.z, id, nearD == INT32_MAX ? -1 : nearD, tries.walk);
				return true;
			}
		}
		tries.script++;
		// tryStartCityWalk's set-up, without the 1-bot-per-route reservation: a crowd shares the leg.
		bot.huntScriptId = script->id;
		bot.huntTownId = site.townId;
		bot.huntStartTime = now;
		bot.huntEndTime = now + 30 * 60 * 1000LL;
		bot.huntKillCount = 0;
		bot.huntWaypointIdx = 0;
		bot.huntPatrolCycles = 0;
		bot.huntTargetId = 0;
		bot.huntChaseFailCount = 0;
		bot.huntIgnoredMonsters.clear();
		bot.huntWaypointSkipCount = 0;
		beginHuntPhase(bot, HuntPhase::TRAVEL_TO);
		// A bot that just landed by boat at the leg's dock starts at the dock row, not back in town.
		const auto &wps = script->travelToWaypoints;
		size_t bestIdx = bot.huntWaypointIdx;
		int32_t bestD = 5;
		for (size_t i = 0; i < wps.size(); ++i) {
			if (wps[i].pos.z != bot.currentPos.z || wps[i].type == WaypointType::NPC_INTERACT) {
				continue;
			}
			const int32_t d = evCheb(wps[i].pos, bot.currentPos);
			if (d < bestD) {
				bestD = d;
				bestIdx = i;
			}
		}
		bot.huntWaypointIdx = bestIdx;
		run.leg = Leg::SCRIPT;
		run.legScript = script->id;
		run.legStartMs = now;
		if (!leaving) {
			run.phase = Phase::APPROACH;
		}
		g_logger().info("[EVENT] leg bot='{}' guid={} ev={} leg=script id={} '{}' startWp={}/{} try={}", bot.name, bot.guid,
		                botevent::eventName(run.ev), script->id, script->name, bestIdx + 1, wps.size(), tries.script);
		return true;
	}
	if (leg == Leg::WALK) {
		tries.walk++;
		const Position goal = toPos(site.stand);
		eventWalkTo(bot, run, goal);
		if (!leaving) {
			run.phase = Phase::APPROACH;
		}
		g_logger().info("[EVENT] leg bot='{}' guid={} ev={} leg=walk to=({},{},{}) dist={} try={}", bot.name, bot.guid,
		                botevent::eventName(run.ev), goal.x, goal.y, goal.z, evCheb(goal, bot.currentPos), tries.walk);
		return true;
	}
	return false;
}

// True while a leg is still running under its own subsystem (travel / hunt leg / walk).
bool BotEngine::eventLegInFlight(BotState &bot, EventRun &run) {
	const int64_t now = OTSYS_TIME();
	switch (run.leg) {
		case Leg::TOWN:
			if (bot.travelDestTownId != 0 || bot.state == BotAIState::TRAVELING) {
				return true;
			}
			break;
		case Leg::SCRIPT:
			if (bot.huntScriptId == run.legScript && bot.state == BotAIState::HUNTING) {
				return true;
			}
			if (bot.huntScriptId == run.legScript) {
				// The leg ended in another state (a fight interrupted it and it resumed elsewhere):
				// hand the hunt fields back; the run re-plans from where the bot stands.
				bot.huntScriptId = 0;
				s_huntTravelStart.erase(bot.guid);
			}
			break;
		case Leg::WALK:
			if (bot.hasWalkTarget && bot.walkTarget == run.walkGoal) {
				if (now - run.legStartMs < 6 * 60 * 1000) {
					return true;
				}
				bot.hasWalkTarget = false;
				clearPlannerWalk(bot.guid);
			}
			break;
		default:
			return false;
	}
	run.leg = Leg::STUCK; // none in flight
	run.legScript = 0;
	return false;
}

void BotEngine::eventArrive(BotState &bot, EventRun &run) {
	const int64_t now = OTSYS_TIME();
	run.phase = Phase::PERFORM;
	run.arrivedMs = now;
	const int32_t lo = std::max(30, static_cast<int32_t>(g_configManager().getNumber(BOT_EVENT_PERFORM_MIN_SEC)));
	const int32_t hi = std::max(lo, static_cast<int32_t>(g_configManager().getNumber(BOT_EVENT_PERFORM_MAX_SEC)));
	run.performUntilMs = now + uniform_random(lo, hi) * 1000LL;
	run.searchUntilMs = now + 240000;
	run.virtArriveMs = 0;
	run.leg = Leg::STUCK;
	s_ev.arrives[evIdx(run.ev)]++;
	const auto* site = eventSite(run);
	g_logger().info("[EVENT] arrive bot='{}' guid={} ev={} stage={} site='{}' at=({},{},{}) tripSec={} tries=town:{},script:{},walk:{} stay={}s virtual={}",
	                bot.name, bot.guid, botevent::eventName(run.ev), run.stage, site ? site->name : "?", bot.currentPos.x, bot.currentPos.y,
	                bot.currentPos.z, (now - run.joinedMs) / 1000, run.tries.town, run.tries.script, run.tries.walk,
	                (run.performUntilMs - now) / 1000, run.virt ? 1 : 0);
	castLog(bot, fmt::format("EVENT: arrived at {}", site ? site->name : "?"));
}

// =============================================================================================
// Perform: build the strategy context from the core's state, decide, act
// =============================================================================================

void BotEngine::eventStopAttack(BotState &bot, const std::shared_ptr<Player> &player) {
	if (player) {
		player->setAttackedCreature(nullptr);
		player->setFollowCreature(nullptr);
	}
	bot.huntTargetId = 0;
}

bool BotEngine::eventAttack(BotState &bot, EventRun &run, const std::shared_ptr<Player> &player, const std::shared_ptr<Creature> &target) {
	if (!player || !target) {
		return false;
	}
	if (run.targetId != target->getID()) {
		run.targetId = target->getID();
		run.engaged = true;
		g_logger().info("[EVENT] attack bot='{}' guid={} ev={} target='{}' id={} dist={} targetHp={}%", bot.name, bot.guid,
		                botevent::eventName(run.ev), target->getName(), run.targetId, evCheb(target->getPosition(), bot.currentPos),
		                target->getMaxHealth() > 0 ? static_cast<int64_t>(target->getHealth()) * 100 / target->getMaxHealth() : 0);
	}
	run.corpsePos = target->getPosition();
	bot.huntTargetId = run.targetId; // the "busy with a monster" contract every busy-gate reads
	if (player->getAttackedCreature() != target) {
		player->setAttackedCreature(target);
	}
	castSpell(bot, target);
	chaseTarget(bot, target);
	return true;
}

bool BotEngine::eventPerform(BotState &bot, EventRun &run, const std::shared_ptr<Player> &player) {
	if (!player) {
		return false;
	}
	const int64_t now = OTSYS_TIME();
	const auto* site = eventSite(run);
	// Moved off the site by something else (a recovery teleport, a death elsewhere, a GM): the
	// strategy's walk goals are a continent away now. Scale run 1: two bots teleported to their
	// temples kept walking to a cake tile 1000 tiles off for 14 minutes (top BOTCOST, "poi").
	if (site) {
		const auto &r = site->region;
		const Position &p = bot.currentPos;
		const bool nearSite = p.x + DISPLACED_MARGIN >= r.x0 && p.x <= r.x1 + DISPLACED_MARGIN && p.y + DISPLACED_MARGIN >= r.y0
			&& p.y <= r.y1 + DISPLACED_MARGIN && p.z >= r.z0 && p.z <= r.z1;
		if (!nearSite) {
			endEventRun(bot, "displaced", true);
			return false;
		}
	}

	// Attack upkeep every tick (castSpell / chaseTarget keep their own cadence).
	std::shared_ptr<Creature> target = run.targetId ? g_game().getCreatureByID(run.targetId) : nullptr;
	const bool targetAlive = target && !target->isRemoved() && target->getHealth() > 0;
	if (run.targetId != 0 && !targetAlive) {
		if (run.ev == EventId::CAKE) {
			run.kills++;
			s_ev.kills++;
			run.corpseUntilMs = now + 10000;
			g_logger().info("[EVENT] kill bot='{}' guid={} ev=cake target=golem kills={} at=({},{},{})", bot.name, bot.guid, run.kills,
			                run.corpsePos.x, run.corpsePos.y, run.corpsePos.z);
		} else if (run.targetId == s_ev.pumpkinId) {
			// The pumpkin died under this bot's attack: say so now (the world scan notices 0-3 s later,
			// and in between the strategy would read "not found" instead of "killed").
			run.kills++;
			g_logger().info("[EVENT] kill bot='{}' guid={} ev=halloween target=pumpkin id={} at=({},{},{})", bot.name, bot.guid, run.targetId,
			                s_ev.pumpkinPos.x, s_ev.pumpkinPos.y, s_ev.pumpkinPos.z);
			s_ev.pumpkinKills++;
			s_ev.pumpkinId = 0;
		}
		eventStopAttack(bot, player);
		run.targetId = 0;
		target = nullptr;
	}
	// Low health is checked every tick, not on the 500 ms decision cadence: one area hit plus the
	// global healer can cross the retreat line and back inside a single decision gap (debug arm 1).
	const int64_t maxHpNow = player->getMaxHealth();
	const bool lowNow = maxHpNow > 0
		&& static_cast<int64_t>(player->getHealth()) * 100 < maxHpNow * g_configManager().getNumber(BOT_EVENT_RETREAT_HP_PCT);
	if (now < run.nextActMs && !lowNow) {
		if (targetAlive && run.targetId != 0) {
			eventAttack(bot, run, player, target);
		}
		return true;
	}
	run.nextActMs = now + 500;

	// --- context ---
	botevent::Ctx c;
	int32_t stageNow = 0;
	c.active = eventActive(run.ev, &stageNow) && (run.ev != EventId::CAKE || stageNow == run.stage);
	c.stage = run.stage;
	c.hpPct = player->getMaxHealth() > 0 ? static_cast<int32_t>(static_cast<int64_t>(player->getHealth()) * 100 / player->getMaxHealth()) : 100;
	c.retreatHpPct = static_cast<int32_t>(g_configManager().getNumber(BOT_EVENT_RETREAT_HP_PCT));
	c.performLeftMs = run.performUntilMs - now;
	c.engaged = run.engaged;
	std::shared_ptr<Creature> golem;
	if (run.ev == EventId::CAKE && run.stage == 2) {
		// The core's own per-player bite bookkeeping (actions_cake_bite.lua): count this window, cooldown.
		const int32_t winStart = player->getStorageValue(ST_WINSTART);
		const int32_t bites = player->getStorageValue(ST_BITES);
		c.bitesThisWindow = (winStart == static_cast<int32_t>(s_ev.cakeWindowStart) && bites > 0) ? bites : 0;
		c.maxBites = MAX_BITES;
		const int32_t last = player->getStorageValue(ST_LASTBITE);
		const int64_t since = static_cast<int64_t>(std::time(nullptr)) - last;
		c.biteCooldownLeftSec = (last > 0 && since < BITE_COOLDOWN_S) ? static_cast<int32_t>(BITE_COOLDOWN_S - since) : 0;
		// Nearest edible tile, spread out: skip tiles another eater has picked.
		// A tile chased for CAKE_REACH_MS without getting next to it is skipped for the rest of the run.
		if (run.cakePos.x != 0) {
			auto &ch = s_ev.cakeChase[bot.guid];
			// Only time spent walking counts: a bot waiting out the 90 s bite cooldown holds its tile
			// (scale run 2: 349 false "unreachable" verdicts two tiles from the cake).
			if (ch.first != run.cakePos || c.biteCooldownLeftSec > 0 || c.bitesThisWindow >= c.maxBites) {
				ch = { run.cakePos, now };
			} else if (now - ch.second > CAKE_REACH_MS && !(run.cakePos.z == bot.currentPos.z && evCheb(run.cakePos, bot.currentPos) <= 1)) {
				s_ev.cakeSkip[bot.guid].push_back(run.cakePos);
				s_ev.cakeUnreach++;
				g_logger().info("[EVENT] unreachable bot='{}' guid={} ev=cake tile=({},{},{}) at=({},{},{}) skipped={}", bot.name, bot.guid,
				                run.cakePos.x, run.cakePos.y, run.cakePos.z, bot.currentPos.x, bot.currentPos.y, bot.currentPos.z,
				                s_ev.cakeSkip[bot.guid].size());
				s_ev.cakeChase.erase(bot.guid);
				run.cakePos = {};
				if (bot.hasWalkTarget && run.leg == Leg::WALK && bot.walkTarget == run.walkGoal) {
					bot.hasWalkTarget = false;
					clearPlannerWalk(bot.guid);
				}
			}
		}
		if (run.cakePos.x == 0 || !edibleItemAt(run.cakePos)) {
			run.cakePos = {};
			int32_t bestD = INT32_MAX;
			const auto skipIt = s_ev.cakeSkip.find(bot.guid);
			for (const auto &p : s_ev.cakeEdible) {
				const int32_t d = evCheb(p, bot.currentPos);
				if (d >= bestD) {
					continue;
				}
				if (skipIt != s_ev.cakeSkip.end() && std::find(skipIt->second.begin(), skipIt->second.end(), p) != skipIt->second.end()) {
					continue;
				}
				bool taken = false;
				for (const auto &[g, r] : eventRuns_) {
					if (g != bot.guid && r.cakePos == p) {
						taken = true;
						break;
					}
				}
				if (!taken) {
					bestD = d;
					run.cakePos = p;
				}
			}
		}
		c.edibleKnown = run.cakePos.x != 0;
		c.edibleInReach = c.edibleKnown && run.cakePos.z == bot.currentPos.z && evCheb(run.cakePos, bot.currentPos) <= 1;
	} else if (run.ev == EventId::CAKE) {
		c.substancesHeld = static_cast<int32_t>(player->getItemTypeCount(kSubstance));
		if (run.biteTries >= 3) {
			c.substancesHeld = 0; // the baker did not take them twice: stop trying (logged)
		}
		golem = nearestMonsterNamed(bot.currentPos, kGolemName, 7);
		c.golemInView = golem != nullptr;
		c.lootableCorpse = run.corpseUntilMs > now && substanceCorpse(run.corpsePos, nullptr) != nullptr;
	} else {
		std::shared_ptr<Creature> pk = s_ev.pumpkinId ? g_game().getCreatureByID(s_ev.pumpkinId) : nullptr;
		c.targetInView = pk && !pk->isRemoved() && pk->getHealth() > 0 && pk->getPosition().z == bot.currentPos.z && evCheb(pk->getPosition(), bot.currentPos) <= 7;
		c.targetGone = s_ev.pumpkinId == 0;
		c.searchLeftMs = run.searchUntilMs - now;
		if (c.targetInView) {
			target = pk;
		}
	}

	const auto d = botevent::decide(botevent::strategyFor(run.ev, run.stage), c);
	if (run.lastAct != botevent::actName(d.act)) {
		run.lastAct = botevent::actName(d.act);
		castLog(bot, fmt::format("EVENT: {} ({})", run.lastAct, d.why));
		if (d.act != Act::WAIT) {
			g_logger().info("[EVENT] act bot='{}' guid={} ev={} act={} why={} hp={}% bites={}/{} cd={}s held={} at=({},{},{})", bot.name, bot.guid,
			                botevent::eventName(run.ev), run.lastAct, d.why, c.hpPct, c.bitesThisWindow, c.maxBites, c.biteCooldownLeftSec,
			                c.substancesHeld, bot.currentPos.x, bot.currentPos.y, bot.currentPos.z);
		}
	}

	auto approach = [&](const Position &goal, int32_t dist) {
		if (goal.z == bot.currentPos.z && evCheb(goal, bot.currentPos) <= 10) {
			if (player->listWalkDir.empty()) {
				goTo(bot, goal, dist);
			}
		} else {
			eventWalkTo(bot, run, goal);
		}
	};

	// Close a baker dialog: count what the baker took. Also run when the decision moves on mid-dialog
	// (the baker took everything at "substance", so held hit 0 and the strategy went back to patrol):
	// a dialog left at step 2 was "finished" later, far from the baker, as a refusal (debug run 4).
	auto finishDeliver = [&]() {
		const int32_t held = static_cast<int32_t>(player->getItemTypeCount(kSubstance));
		const int32_t gave = std::max(0, run.heldBeforeTalk - held);
		run.delivered += gave;
		s_ev.delivered += static_cast<uint64_t>(gave);
		run.biteTries = gave > 0 ? 0 : run.biteTries + 1; // stage 1 reuses the counter for refused deliveries
		g_logger().info("[EVENT] deliver bot='{}' guid={} gave={} held={} worldSubstances={} refused={}", bot.name, bot.guid, gave, held,
		                s_ev.substances, run.biteTries);
		run.talkStep = 0;
	};
	if (run.talkStep != 0 && d.act != Act::DELIVER) {
		finishDeliver();
	}

	switch (d.act) {
		case Act::WAIT:
			return true;
		case Act::LEAVE:
		case Act::RETREAT: {
			eventStopAttack(bot, player);
			run.phase = Phase::LEAVE;
			run.lastAct = d.why;
			run.leaveTries = {};
			run.virtArriveMs = 0;
			g_logger().info("[EVENT] leave bot='{}' guid={} ev={} reason={} stayed={}s bites={} kills={} looted={} delivered={} hp={}%", bot.name,
			                bot.guid, botevent::eventName(run.ev), d.why, (now - run.arrivedMs) / 1000, run.bites, run.kills, run.looted,
			                run.delivered, c.hpPct);
			return true;
		}
		case Act::EAT: {
			const auto item = edibleItemAt(run.cakePos);
			if (!item) {
				run.cakePos = {};
				return true;
			}
			const int32_t before = std::max(0, player->getStorageValue(ST_BITES));
			const int32_t winBefore = player->getStorageValue(ST_WINSTART);
			g_actions().useItem(player, run.cakePos, 0, item, false);
			const int32_t after = std::max(0, player->getStorageValue(ST_BITES));
			const bool bit = after > before || player->getStorageValue(ST_WINSTART) != winBefore;
			if (bit) {
				run.bites++;
				s_ev.bites++;
				run.cakePos = {};
				g_logger().info("[EVENT] bite bot='{}' guid={} n={} window={}/{} layer={} progress={}", bot.name, bot.guid, run.bites, after,
				                MAX_BITES, s_ev.cakeLayer, s_ev.cakeProgress + 1);
			} else {
				s_ev.biteMiss++;
				if (++run.biteTries >= 3) {
					run.cakePos = {};
					run.biteTries = 0;
				}
			}
			run.nextActMs = now + uniform_random(800, 1600);
			return true;
		}
		case Act::WALK_TO_CAKE:
			approach(run.cakePos, 1);
			return true;
		case Act::ATTACK: {
			const auto t = run.ev == EventId::CAKE ? golem : target;
			if (t) {
				eventAttack(bot, run, player, t);
			}
			return true;
		}
		case Act::SEARCH: {
			Position goal = s_ev.pumpkinId ? s_ev.pumpkinPos : kPumpkinSpawns[run.patrolIdx % 3];
			if (!s_ev.pumpkinId && evCheb(goal, bot.currentPos) <= 3) {
				run.patrolIdx++;
				goal = kPumpkinSpawns[run.patrolIdx % 3];
			}
			if (now >= run.nextWalkMs || evCheb(goal, run.walkGoal) > 4) {
				run.nextWalkMs = now + 8000;
				run.walkGoal = goal;
				approach(goal, 3);
			}
			return true;
		}
		case Act::LOOT: {
			if (evCheb(run.corpsePos, bot.currentPos) > 1 || run.corpsePos.z != bot.currentPos.z) {
				approach(run.corpsePos, 1);
				return true;
			}
			std::shared_ptr<Item> sub;
			if (const auto corpse = substanceCorpse(run.corpsePos, &sub); corpse && sub) {
				const uint32_t n = sub->getItemCount();
				const auto rv = g_game().internalMoveItem(corpse, player, INDEX_WHEREEVER, sub, n, nullptr, 0, player);
				if (rv == RETURNVALUE_NOERROR) {
					run.looted += static_cast<int32_t>(n);
					s_ev.looted += n;
					g_logger().info("[EVENT] loot bot='{}' guid={} substance={} held={}", bot.name, bot.guid, n,
					                player->getItemTypeCount(kSubstance));
				} else {
					run.corpseUntilMs = 0;
				}
			}
			return true;
		}
		case Act::DELIVER: {
			if (run.stage != 1 || !site) {
				return true;
			}
			const Position baker = kRaid[std::min<uint8_t>(run.site, 4)].baker;
			if (run.talkStep == 0 && (evCheb(baker, bot.currentPos) > 2 || baker.z != bot.currentPos.z)) {
				approach(baker, 1);
				return true;
			}
			// The baker's own dialog (npc/*_the_baker.lua): "hi", then "substance" hands them all over.
			if (run.talkStep == 0) {
				run.heldBeforeTalk = static_cast<int32_t>(player->getItemTypeCount(kSubstance));
				botSayLocal(player, "hi");
				run.talkStep = 1;
				run.nextActMs = now + 2000;
			} else if (run.talkStep == 1) {
				botSayToNpc(player, "substance");
				run.talkStep = 2;
				run.nextActMs = now + 2500;
			} else {
				finishDeliver();
				botSayToNpc(player, "bye");
				run.nextActMs = now + 3000;
			}
			return true;
		}
		case Act::PATROL: {
			const auto &rc = kRaid[std::min<uint8_t>(run.site, 4)];
			Position goal = rc.spots[run.patrolIdx % 2];
			if (evCheb(goal, bot.currentPos) <= 3) {
				run.patrolIdx++;
				goal = rc.spots[run.patrolIdx % 2];
			}
			if (now >= run.nextWalkMs) {
				run.nextWalkMs = now + 10000;
				approach(goal, 2);
			}
			return true;
		}
	}
	return true;
}

// =============================================================================================
// Leave: the way back, then the normal next-task roll
// =============================================================================================

bool BotEngine::eventLeaveStep(BotState &bot, EventRun &run) {
	const auto* site = eventSite(run);
	if (!site) {
		endEventRun(bot, "left", false);
		return false;
	}
	const auto bp = toPt(bot.currentPos);
	auto &t = run.leaveTries;
	if (site->backScriptId != 0 && site->region.contains(bp) && t.script < botevent::MAX_SCRIPT_TRIES) {
		const Position legStart = toPos(kCakeBackLegStart);
		if ((bot.currentPos.z != legStart.z || evCheb(bot.currentPos, legStart) > 6) && t.walk < botevent::MAX_WALK_TRIES) {
			t.walk++;
			eventWalkTo(bot, run, legStart);
			g_logger().info("[EVENT] leg bot='{}' guid={} ev={} leg=walk-out to=({},{},{}) try={}", bot.name, bot.guid,
			                botevent::eventName(run.ev), legStart.x, legStart.y, legStart.z, t.walk);
			return true;
		}
		if (eventStartLeg(bot, run, Leg::SCRIPT, *site, true)) {
			return true;
		}
	}
	if (site->home.x != 0 && (bot.currentPos.z != site->home.z || evCheb(bot.currentPos, toPos(site->home)) > 10)
	    && evCheb(bot.currentPos, toPos(site->home)) < 200 && t.walk < botevent::MAX_WALK_TRIES) {
		t.walk++;
		eventWalkTo(bot, run, toPos(site->home));
		return true;
	}
	endEventRun(bot, run.lastAct.empty() ? "left" : run.lastAct.c_str(), false);
	return false;
}

void BotEngine::endEventRun(BotState &bot, const char* reason, bool abort) {
	auto it = eventRuns_.find(bot.guid);
	if (it == eventRuns_.end()) {
		return;
	}
	auto &run = it->second;
	const std::string why = reason ? reason : "?"; // reason may point into the run
	const auto player = bot.getPlayer();
	if (run.targetId != 0) {
		eventStopAttack(bot, player);
	}
	if (run.leg == Leg::SCRIPT && bot.huntScriptId == run.legScript && run.legScript != 0) {
		bot.huntScriptId = 0;
		s_huntTravelStart.erase(bot.guid);
		bot.state = BotAIState::IDLE;
	}
	if (run.leg == Leg::WALK && bot.hasWalkTarget && bot.walkTarget == run.walkGoal) {
		bot.hasWalkTarget = false;
		clearPlannerWalk(bot.guid);
	}
	const int64_t now = OTSYS_TIME();
	const size_t i = evIdx(run.ev);
	(abort ? s_ev.aborts : s_ev.leaves)[i]++;
	noteEnd(why.c_str());
	g_logger().info("[EVENT] {} bot='{}' guid={} ev={} reason={} phase={} sec={} bites={} kills={} looted={} delivered={} virt={} at=({},{},{}) -> reroll",
	                abort ? "abort" : "end", bot.name, bot.guid, botevent::eventName(run.ev), why, botevent::phaseName(run.phase),
	                (now - run.joinedMs) / 1000, run.bites, run.kills, run.looted, run.delivered, run.virt ? 1 : 0, bot.currentPos.x,
	                bot.currentPos.y, bot.currentPos.z);
	castLog(bot, fmt::format("EVENT: {} {} ({})", abort ? "gave up on" : "done with", botevent::eventName(run.ev), why));
	eventRuns_.erase(it);
	s_ev.cakeChase.erase(bot.guid);
	s_ev.cakeSkip.erase(bot.guid);
	bot.consecutivePOIFails = 0; // the run's walk give-ups do not count against the next POI pick
	if (bot.state == BotAIState::IDLE || bot.state == BotAIState::DWELLING) {
		bot.state = BotAIState::IDLE;
		bot.dwellUntil = 0;
		bot.nextRerollTime = now + uniform_random(3, 10) * 1000LL;
	}
}

void BotEngine::dropEventRun(uint32_t guid, const char* reason) {
	const auto it = guidToIndex_.find(guid);
	if (it != guidToIndex_.end()) {
		endEventRun(bots_[it->second], reason, true);
	} else {
		eventRuns_.erase(guid);
	}
}

// =============================================================================================
// Live tick (processBot, before the state switch)
// =============================================================================================

bool BotEngine::tickEventRun(BotState &bot, const std::shared_ptr<Player> &player) {
	auto it = eventRuns_.find(bot.guid);
	if (it == eventRuns_.end()) {
		return false;
	}
	auto &run = it->second;
	if (run.virt) {
		run.virt = false;
		// A trip the virtual sim was carrying goes on awake (the wake keeps TRAVELING / the leg's
		// HUNTING state): keep the leg so it is not started a second time. Debug run 4: a bot woken
		// mid-boat-trip re-issued startTravel, which refused, and the run aborted as stuck.
		if (bot.state == BotAIState::TRAVELING || bot.travelDestTownId != 0) {
			run.leg = Leg::TOWN;
		} else if (run.legScript != 0 && bot.huntScriptId == run.legScript) {
			run.leg = Leg::SCRIPT;
		} else {
			run.leg = Leg::STUCK;
		}
		run.virtArriveMs = 0;
		g_logger().info("[EVENT] wake bot='{}' guid={} ev={} phase={} at=({},{},{})", bot.name, bot.guid, botevent::eventName(run.ev),
		                botevent::phaseName(run.phase), bot.currentPos.x, bot.currentPos.y, bot.currentPos.z);
	}
	// A fight (doSelfDefense / idle defense) owns the bot until it is over; the run resumes after,
	// from wherever the bot stands (COMBAT exits to IDLE and the roll is held by isEventRunning).
	if (bot.state == BotAIState::COMBAT || bot.state == BotAIState::FLEEING || bot.state == BotAIState::PK_ATTACK) {
		return false;
	}
	const auto* site = eventSite(run);
	if (!site) {
		endEventRun(bot, "no_site", true);
		return false;
	}
	if ((run.phase == Phase::TRAVEL || run.phase == Phase::APPROACH) && !eventActive(run.ev)) {
		endEventRun(bot, "event_over", true);
		return false;
	}
	if (eventLegInFlight(bot, run)) {
		return false; // travel / the authored leg / the walk drive the bot this tick
	}
	switch (run.phase) {
		case Phase::TRAVEL:
		case Phase::APPROACH: {
			const Leg leg = botevent::nextLeg(*site, bot.townId, toPt(bot.currentPos), run.tries);
			if (leg == Leg::ARRIVED) {
				eventArrive(bot, run);
				return true;
			}
			if (leg == Leg::STUCK) {
				endEventRun(bot, "stuck", true);
				return false;
			}
			eventStartLeg(bot, run, leg, *site, false);
			return true;
		}
		case Phase::PERFORM:
			return eventPerform(bot, run, player);
		case Phase::LEAVE:
			return eventLeaveStep(bot, run);
	}
	return false;
}

// =============================================================================================
// Hibernated twin
// =============================================================================================

void BotEngine::hibernateEventRun(BotState &bot) {
	auto it = eventRuns_.find(bot.guid);
	if (it == eventRuns_.end()) {
		return;
	}
	auto &run = it->second;
	if (run.leg == Leg::SCRIPT && bot.huntScriptId == run.legScript && run.legScript != 0) {
		// The authored leg is a live walk; the twin covers the rest of the trip on a timer.
		bot.huntScriptId = 0;
		s_huntTravelStart.erase(bot.guid);
		bot.state = BotAIState::DWELLING;
	}
	if (run.targetId != 0) {
		eventStopAttack(bot, bot.getPlayer());
		run.targetId = 0;
	}
	if (bot.state != BotAIState::TRAVELING) {
		bot.state = BotAIState::DWELLING;
		bot.dwellUntil = OTSYS_TIME() + 3600000;
	}
	run.leg = bot.state == BotAIState::TRAVELING ? Leg::TOWN : Leg::STUCK;
	run.virt = true;
	run.virtArriveMs = 0;
	g_logger().info("[EVENT] hibernate bot='{}' guid={} ev={} phase={} at=({},{},{})", bot.name, bot.guid, botevent::eventName(run.ev),
	                botevent::phaseName(run.phase), bot.currentPos.x, bot.currentPos.y, bot.currentPos.z);
}

bool BotEngine::virtualTickEventRun(BotState &bot) {
	auto it = eventRuns_.find(bot.guid);
	if (it == eventRuns_.end()) {
		return false;
	}
	auto &run = it->second;
	run.virt = true;
	if (run.leg == Leg::TOWN && (bot.travelDestTownId != 0 || bot.state == BotAIState::TRAVELING)) {
		return false; // the virtual travel sim carries the boat/carpet trip
	}
	if (run.leg == Leg::TOWN) {
		run.leg = Leg::STUCK;
	}
	const auto* site = eventSite(run);
	if (!site) {
		endEventRun(bot, "no_site", true);
		return false;
	}
	const int64_t now = OTSYS_TIME();
	switch (run.phase) {
		case Phase::TRAVEL:
		case Phase::APPROACH: {
			if (!eventActive(run.ev)) {
				endEventRun(bot, "event_over", true);
				return false;
			}
			if (run.virtArriveMs == 0) {
				const Leg leg = botevent::nextLeg(*site, bot.townId, toPt(bot.currentPos), run.tries);
				if (leg == Leg::TOWN) {
					if (!eventStartLeg(bot, run, Leg::TOWN, *site, false) && run.tries.town >= botevent::MAX_TOWN_TRIES) {
						endEventRun(bot, "stuck", true);
						return false;
					}
					return bot.state != BotAIState::TRAVELING;
				}
				if (leg == Leg::STUCK) {
					endEventRun(bot, "stuck", true);
					return false;
				}
				const int32_t tiles = evCheb(bot.currentPos, toPos(site->stand));
				run.virtArriveMs = now + botevent::virtualEtaMs(tiles, leg == Leg::SCRIPT ? 1 : 0);
				run.phase = Phase::APPROACH;
				bot.state = BotAIState::DWELLING;
				bot.dwellUntil = run.virtArriveMs + 3600000;
			} else if (now >= run.virtArriveMs) {
				bot.currentPos = toPos(site->stand);
				bot.lastPos = bot.currentPos;
				eventArrive(bot, run);
				bot.state = BotAIState::DWELLING;
				bot.dwellUntil = run.performUntilMs + 3600000;
			}
			return true;
		}
		case Phase::PERFORM: {
			int32_t stageNow = 0;
			const bool active = eventActive(run.ev, &stageNow) && (run.ev != EventId::CAKE || stageNow == run.stage);
			if (now >= run.performUntilMs || !active) {
				const char* why = active ? "perform_time" : "event_over";
				run.phase = Phase::LEAVE;
				run.lastAct = why;
				run.virtArriveMs = 0;
				g_logger().info("[EVENT] leave bot='{}' guid={} ev={} reason={} stayed={}s virtual=1", bot.name, bot.guid, botevent::eventName(run.ev),
				                why, (now - run.arrivedMs) / 1000);
			}
			return true;
		}
		case Phase::LEAVE: {
			if (run.virtArriveMs == 0) {
				const int32_t tiles = site->home.x != 0 ? evCheb(bot.currentPos, toPos(site->home)) : 0;
				run.virtArriveMs = now + (site->home.x != 0 ? botevent::virtualEtaMs(tiles, site->backScriptId ? 1 : 0) : 0);
			} else if (now >= run.virtArriveMs) {
				if (site->home.x != 0) {
					bot.currentPos = toPos(site->home);
					bot.lastPos = bot.currentPos;
				}
				bot.state = BotAIState::IDLE;
				endEventRun(bot, run.lastAct.empty() ? "left" : run.lastAct.c_str(), false);
				return false;
			}
			return true;
		}
	}
	return false;
}

// =============================================================================================
// Admin surface
// =============================================================================================

std::string BotEngine::eventCommand(const std::string &argIn) {
	const std::string arg = lower(argIn);
	const int64_t now = OTSYS_TIME();
	std::istringstream ss(arg);
	std::string sub, a1, a2;
	ss >> sub >> a1 >> a2;
	if (sub.empty() || sub == "status") {
		const bool enabled = s_ev.enabledOverride >= 0 ? s_ev.enabledOverride == 1 : g_configManager().getBoolean(BOT_EVENT_ENABLE);
		std::string out = fmt::format("[EVENT] enabled={} (override={}) joinChance={}% maxBots={} perform={}-{}s retreatHp={}%\n", enabled ? 1 : 0,
		                              s_ev.enabledOverride, g_configManager().getNumber(BOT_EVENT_JOIN_CHANCE_PCT),
		                              g_configManager().getNumber(BOT_EVENT_MAX_BOTS), g_configManager().getNumber(BOT_EVENT_PERFORM_MIN_SEC),
		                              g_configManager().getNumber(BOT_EVENT_PERFORM_MAX_SEC), g_configManager().getNumber(BOT_EVENT_RETREAT_HP_PCT));
		for (const auto &spec : botevent::eventTable()) {
			int32_t stage = 0;
			const bool active = eventActive(spec.id, &stage);
			const size_t i = evIdx(spec.id);
			std::array<uint32_t, 4> ph {};
			uint32_t virt = 0, total = 0;
			for (const auto &[g, r] : eventRuns_) {
				if (r.ev == spec.id) {
					total++;
					ph[static_cast<size_t>(r.phase)]++;
					virt += r.virt ? 1 : 0;
				}
			}
			out += fmt::format("  {} ({}): active={} stage={} forced={}s runs={} travel={} approach={} perform={} leave={} virt={} join={} arrive={} end={} abort={}\n",
			                   botevent::eventName(spec.id), spec.title, active ? 1 : 0, stage,
			                   s_ev.forcedUntil[i] > now ? (s_ev.forcedUntil[i] - now) / 1000 : 0, total, ph[0], ph[1], ph[2], ph[3], virt,
			                   s_ev.joins[i], s_ev.arrives[i], s_ev.leaves[i], s_ev.aborts[i]);
		}
		out += fmt::format("  cake world: kv={} stage={} layer={} progress={} window={} golemsLured={} substances={} golemsLive={},{},{},{},{} edible={}\n",
		                   s_ev.cakeKvPresent ? 1 : 0, s_ev.cakeStage, s_ev.cakeLayer, s_ev.cakeProgress, s_ev.cakeWindow ? 1 : 0, s_ev.golemsLured,
		                   s_ev.substances, s_ev.golems[0], s_ev.golems[1], s_ev.golems[2], s_ev.golems[3], s_ev.golems[4], s_ev.cakeEdible.size());
		out += fmt::format("  halloween world: pumpkin={} hp={}% pos=({},{},{}) kills={}\n", s_ev.pumpkinId, s_ev.pumpkinHpPct, s_ev.pumpkinPos.x,
		                   s_ev.pumpkinPos.y, s_ev.pumpkinPos.z, s_ev.pumpkinKills);
		out += fmt::format("  totals: bites={} biteMiss={} golemKills={} looted={} delivered={} cakeUnreachable={}\n  end reasons:", s_ev.bites, s_ev.biteMiss,
		                   s_ev.kills, s_ev.looted, s_ev.delivered, s_ev.cakeUnreach);
		for (const auto &[k, v] : s_ev.endReasons) {
			out += fmt::format(" {}={}", k, v);
		}
		return out;
	}
	if (sub == "on" || sub == "off") {
		s_ev.enabledOverride = sub == "on" ? 1 : 0;
		uint32_t ended = 0;
		if (sub == "off") {
			std::vector<uint32_t> guids;
			for (const auto &[g, r] : eventRuns_) {
				guids.push_back(g);
			}
			for (const uint32_t g : guids) {
				dropEventRun(g, "off");
				ended++;
			}
		}
		g_logger().info("[EVENT] switch {} ended={}", sub, ended);
		return fmt::format("Event strategies {} (runtime, resets on engine load). Runs ended: {}.", sub, ended);
	}
	if (sub == "force") {
		const auto ev = botevent::eventFromName(a1);
		if (ev == EventId::NONE) {
			return "Usage: event force cake|halloween [minutes]";
		}
		const int32_t mins = a2.empty() ? 60 : std::clamp(std::atoi(a2.c_str()), 1, 600);
		s_ev.forcedUntil[evIdx(ev)] = now + mins * 60000LL;
		s_ev.nextRefreshMs = 0;
		g_logger().info("[EVENT] force ev={} minutes={}", botevent::eventName(ev), mins);
		return fmt::format("Bots treat '{}' as active for {} min (the event itself is not started: use the core's own trigger).",
		                   botevent::eventName(ev), mins);
	}
	if (sub == "unforce") {
		s_ev.forcedUntil = {};
		return "Forced events cleared.";
	}
	if (sub == "spawn" && a1 == "pumpkin") {
		// TEST HOOK: the same call halloween.lua's globalevent makes (Game.createMonster(name, pos, false,
		// true)), so the pumpkin can be tested outside Oct 31 - Nov 3 without touching the date logic.
		const auto m = Monster::createMonster("The Mutated Pumpkin");
		if (!m) {
			return "Monster type 'The Mutated Pumpkin' not loaded.";
		}
		const Position pos = kPumpkinSpawns[uniform_random(0, 2)];
		if (!g_game().placeCreature(m, pos, false, true)) {
			return "Could not place the pumpkin.";
		}
		m->onSpawn(pos);
		s_ev.nextRefreshMs = 0;
		s_ev.nextPumpkinScanMs = 0;
		g_logger().info("[EVENT] test-spawn pumpkin id={} pos=({},{},{})", m->getID(), pos.x, pos.y, pos.z);
		return fmt::format("The Mutated Pumpkin spawned at ({},{},{}) id={}.", pos.x, pos.y, pos.z, m->getID());
	}
	if (sub == "sites") {
		std::string out = "[EVENT] sites\n";
		auto line = [&](const botevent::Site &s) {
			out += fmt::format("  {} town={} stand=({},{},{}) r={} region=({},{})-({},{}) z{}-{} leg={} back={}\n", s.name, s.townId, s.stand.x, s.stand.y,
			                   s.stand.z, s.arriveRadius, s.region.x0, s.region.y0, s.region.x1, s.region.y1, s.region.z0, s.region.z1, s.legScriptId,
			                   s.backScriptId);
		};
		line(kCakeIsle);
		for (const auto &rc : kRaid) {
			line(rc.site);
		}
		line(kPumpkinSite);
		return out;
	}
	return "Usage: /cavebot event status|on|off|force <cake|halloween> [min]|unforce|spawn pumpkin|sites";
}

std::string BotEngine::eventBotCommand(BotState &bot, const std::string &argIn) {
	const std::string arg = lower(argIn);
	std::istringstream ss(arg);
	std::string sub, a1;
	ss >> sub >> a1;
	if (sub == "join") {
		const auto ev = botevent::eventFromName(a1);
		if (ev == EventId::NONE) {
			return "Usage: event join cake|halloween";
		}
		if (isEventRunning(bot.guid)) {
			return fmt::format("Bot '{}' is already on an event.", bot.name);
		}
		// Take the bot over first, as `goto` does: a hunt ends in place, the walk and route are dropped.
		if (const auto player = bot.getPlayer()) {
			commandResetWalk(bot, player, /*dropCombat=*/true);
		}
		commandEndHuntInPlace(bot, "event");
		bot.state = BotAIState::IDLE;
		if (!startEventRun(bot, ev, "command", true)) {
			return fmt::format("Bot '{}' could not join '{}'.", bot.name, botevent::eventName(ev));
		}
		const auto &r = eventRuns_[bot.guid];
		const auto* site = eventSite(r);
		return fmt::format("Bot '{}' joins '{}' (stage {}) -> {}.", bot.name, botevent::eventName(ev), r.stage, site ? site->name : "?");
	}
	if (sub == "leave") {
		if (!isEventRunning(bot.guid)) {
			return fmt::format("Bot '{}' is not on an event.", bot.name);
		}
		// `leave` walks the way back (the LEAVE phase, as perform_time would); `leave now` drops the run in place.
		auto &r = eventRuns_[bot.guid];
		if (a1 == "now" || r.phase == Phase::LEAVE) {
			endEventRun(bot, "command", true);
			return fmt::format("Bot '{}' left its event (in place).", bot.name);
		}
		eventStopAttack(bot, bot.getPlayer());
		r.phase = Phase::LEAVE;
		r.lastAct = "command";
		r.leaveTries = {};
		r.virtArriveMs = 0;
		g_logger().info("[EVENT] leave bot='{}' guid={} ev={} reason=command bites={} kills={} looted={} delivered={}", bot.name, bot.guid,
		                botevent::eventName(r.ev), r.bites, r.kills, r.looted, r.delivered);
		return fmt::format("Bot '{}' leaves its event (walks the way back).", bot.name);
	}
	const auto it = eventRuns_.find(bot.guid);
	if (it == eventRuns_.end()) {
		return fmt::format("Bot '{}': no event run.", bot.name);
	}
	const auto &r = it->second;
	const int64_t now = OTSYS_TIME();
	return fmt::format("Bot '{}': ev={} stage={} phase={} leg={} virt={} joined={}s ago tries town:{} script:{} walk:{} stayLeft={}s act={} bites={} kills={} looted={} delivered={} target={} cake=({},{},{})",
	                   bot.name, botevent::eventName(r.ev), r.stage, botevent::phaseName(r.phase), r.phase == Phase::PERFORM ? "-" : botevent::legName(r.leg), r.virt ? 1 : 0,
	                   (now - r.joinedMs) / 1000, r.tries.town, r.tries.script, r.tries.walk,
	                   r.phase == Phase::PERFORM ? (r.performUntilMs - now) / 1000 : 0, r.lastAct, r.bites, r.kills, r.looted, r.delivered, r.targetId,
	                   r.cakePos.x, r.cakePos.y, r.cakePos.z);
}
