/**
 * Bot players - seasonal event strategies, decision kernel.
 *
 * Dependency-free (stdlib only): shared by the engine (bot_event.cpp) and the offline unit test
 * (development repository). It holds plain data and pure functions only, so every
 * decision a bot makes during an event can be checked without a server.
 */
#pragma once

// ============================================================================
// bot_eventcore.hpp -- seasonal event strategies.
//
// SHAPE (borrowed from AzerothCore mod-playerbots raid strategies, no code taken):
//  - one Strategy per event *stage* ("cake:golems", "cake:eat", "halloween:pumpkin"), the way
//    a raid registers one strategy per boss;
//  - each Strategy is a list of TriggerNodes {name, predicate over a Ctx snapshot, Action,
//    priority}; decide() returns the action of the highest-priority trigger that fires (the
//    raid's TriggerNode -> NextAction(ACTION_RAID + n));
//  - Multipliers say which GENERIC behaviours are switched off while the strategy runs (the
//    raid multipliers that zero out generic actions during a mechanic).
//
// The engine side builds a Ctx from the core's own event state (KV keys, player storages,
// spawned creatures) through an adapter, asks decide(), and executes the Action. Nothing in
// here re-implements an event: it only decides what a player would do next.
//
// RUN PHASES: TRAVEL (boat/carpet to the site's town) -> APPROACH (authored leg with an NPC
// ride, then a planner walk) -> PERFORM (strategy) -> LEAVE (walk/ride back, then the normal
// next-task roll). nextLeg() is stateless: it re-derives the next leg from where the bot stands,
// so a woken, displaced or half-travelled bot always continues correctly.
// ============================================================================

#include <algorithm>
#include <array>
#include <cstdint>
#include <cstdlib>
#include <string>
#include <vector>

namespace botevent {

	struct Pt {
		int32_t x = 0, y = 0, z = 0;
	};
	inline int32_t cheb(Pt a, Pt b) {
		return std::max(std::abs(a.x - b.x), std::abs(a.y - b.y));
	}

	struct Box {
		int32_t x0 = 0, y0 = 0, x1 = 0, y1 = 0, z0 = 0, z1 = 15;
		bool contains(Pt p) const {
			return p.x >= x0 && p.x <= x1 && p.y >= y0 && p.y <= y1 && p.z >= z0 && p.z <= z1;
		}
	};

	// ---- events ----------------------------------------------------------------------------
	enum class EventId : uint8_t { NONE = 0,
		                           CAKE = 1,
		                           HALLOWEEN = 2,
		                           COUNT = 3 };
	inline const char* eventName(EventId e) {
		switch (e) {
			case EventId::CAKE:
				return "cake";
			case EventId::HALLOWEEN:
				return "halloween";
			default:
				return "none";
		}
	}
	inline EventId eventFromName(const std::string &s) {
		if (s == "cake" || s == "piece_of_cake" || s == "apieceofcake") {
			return EventId::CAKE;
		}
		if (s == "halloween" || s == "pumpkin") {
			return EventId::HALLOWEEN;
		}
		return EventId::NONE;
	}

	enum class Phase : uint8_t { TRAVEL,
		                         APPROACH,
		                         PERFORM,
		                         LEAVE };
	inline const char* phaseName(Phase p) {
		switch (p) {
			case Phase::TRAVEL:
				return "TRAVEL";
			case Phase::APPROACH:
				return "APPROACH";
			case Phase::PERFORM:
				return "PERFORM";
			default:
				return "LEAVE";
		}
	}

	// ---- sites and legs ----------------------------------------------------------------------
	// A site is served from one town. `region` is the area from which the rest is a plain walk
	// (for Cake Keep Isle: Cormaya + the isle, i.e. past the boat). `legScriptId` is an authored
	// one-shot leg (hunt_scripts.csv, category traveling, town 0) from the town into the region,
	// carrying the NPC ride; 0 = the town itself is inside the region (walk).
	struct Site {
		const char* name = "";
		uint32_t townId = 0;
		Box region;
		uint32_t legScriptId = 0;
		Pt stand;
		int32_t arriveRadius = 3;
		// Way back (LEAVE): authored leg out of the region (0 = just walk to `home`).
		uint32_t backScriptId = 0;
		Pt home;
	};

	enum class Leg : uint8_t { ARRIVED,
		                       WALK,
		                       SCRIPT,
		                       TOWN,
		                       STUCK };
	inline const char* legName(Leg l) {
		switch (l) {
			case Leg::ARRIVED:
				return "arrived";
			case Leg::WALK:
				return "walk";
			case Leg::SCRIPT:
				return "script";
			case Leg::TOWN:
				return "town";
			default:
				return "stuck";
		}
	}

	inline constexpr uint8_t MAX_TOWN_TRIES = 2;
	inline constexpr uint8_t MAX_SCRIPT_TRIES = 2;
	inline constexpr uint8_t MAX_WALK_TRIES = 4;

	struct LegTries {
		uint8_t town = 0, script = 0, walk = 0;
	};

	// Stateless: what to do next from here. ARRIVED once the bot stands within arriveRadius of the
	// stand on its floor. Inside the region the rest is a planner walk. Outside it: first get to the
	// site's town (boat/carpet travel), then take the authored leg into the region, else walk.
	inline Leg nextLeg(const Site &s, uint32_t botTown, Pt bot, const LegTries &t) {
		if (bot.z == s.stand.z && cheb(bot, s.stand) <= s.arriveRadius) {
			return Leg::ARRIVED;
		}
		if (s.region.contains(bot)) {
			return t.walk < MAX_WALK_TRIES ? Leg::WALK : Leg::STUCK;
		}
		if (botTown != s.townId) {
			return t.town < MAX_TOWN_TRIES ? Leg::TOWN : Leg::STUCK;
		}
		if (s.legScriptId != 0) {
			return t.script < MAX_SCRIPT_TRIES ? Leg::SCRIPT : Leg::STUCK;
		}
		return t.walk < MAX_WALK_TRIES ? Leg::WALK : Leg::STUCK;
	}

	// Virtual (hibernated) approach: nobody watches, so the trip is a timer. Same order of
	// magnitude as an awake trip: ~0.4 s per tile walked plus ~45 s per boat ride, 20 s floor,
	// 20 min ceiling.
	inline int64_t virtualEtaMs(int32_t tiles, uint8_t rides) {
		const int64_t ms = static_cast<int64_t>(std::max(0, tiles)) * 400 + static_cast<int64_t>(rides) * 45000;
		return std::clamp<int64_t>(ms, 20000, 20 * 60 * 1000);
	}

	// ---- join roll ---------------------------------------------------------------------------
	struct Eligibility {
		int32_t minLevel = 0;
		int32_t maxLevel = 0; // 0 = no cap
		bool premium = false;
		uint8_t vocMask = 0; // bits 1 MS, 2 ED, 4 RP, 8 EK, 16 MK; 0 = every vocation
		int32_t minMaxHp = 0; // the bot's max health must reach this (a boss whose area hits outdo a level floor)
	};
	struct JoinIn {
		bool enabled = true;
		bool active = false;
		int32_t level = 0;
		int32_t maxHp = 0;
		bool premium = true;
		uint8_t vocBit = 0;
		int32_t running = 0;
		int32_t cap = 0;
		int32_t chancePct = 0;
		int32_t roll = 100; // 1..100
	};
	enum class Join : uint8_t { YES,
		                        OFF,
		                        INACTIVE,
		                        LEVEL,
		                        PREMIUM,
		                        VOCATION,
		                        CAP,
		                        ROLL };
	inline const char* joinName(Join j) {
		static const char* n[] = { "yes", "off", "inactive", "level", "premium", "vocation", "cap", "roll" };
		return n[static_cast<uint8_t>(j)];
	}
	// Max health of a level-L character by vocation bit (the vocations.xml gains: 185 hp at level 8,
	// then +5 MS/ED, +10 RP/MK, +15 EK per level). For a hibernated bot, which has no Player to ask;
	// gear (+hp items) is ignored, so the estimate errs low, i.e. on the side of not joining.
	inline int32_t estimatedMaxHp(uint8_t vocBit, int32_t level) {
		const int32_t gain = (vocBit & 8) ? 15 : (vocBit & (4 | 16)) ? 10 : 5;
		return 185 + std::max(0, level - 8) * gain;
	}
	// Order matters only for telemetry: the cheapest world-wide reasons first.
	inline Join decideJoin(const Eligibility &e, const JoinIn &in) {
		if (!in.enabled) {
			return Join::OFF;
		}
		if (!in.active) {
			return Join::INACTIVE;
		}
		// LEVEL also covers the max-health floor (the "strong enough" verdict; telemetry keeps 8 slots).
		if (in.level < e.minLevel || (e.maxLevel > 0 && in.level > e.maxLevel) || in.maxHp < e.minMaxHp) {
			return Join::LEVEL;
		}
		if (e.premium && !in.premium) {
			return Join::PREMIUM;
		}
		if (e.vocMask != 0 && (e.vocMask & in.vocBit) == 0) {
			return Join::VOCATION;
		}
		if (in.cap > 0 && in.running >= in.cap) {
			return Join::CAP;
		}
		if (in.chancePct <= 0 || in.roll > in.chancePct) {
			return Join::ROLL;
		}
		return Join::YES;
	}

	// ---- strategy brain ----------------------------------------------------------------------
	// Snapshot the engine fills before each decision. Fields not used by a strategy stay default.
	struct Ctx {
		bool active = false; // the event (this stage) is running in the world, or forced
		int32_t stage = 0;
		int32_t hpPct = 100;
		int32_t retreatHpPct = 35;
		int64_t performLeftMs = 0;
		// cake stage 1
		int32_t substancesHeld = 0;
		bool golemInView = false;
		bool lootableCorpse = false;
		// cake stage 2
		int32_t bitesThisWindow = 0;
		int32_t maxBites = 12;
		int32_t biteCooldownLeftSec = 0;
		bool edibleInReach = false;
		bool edibleKnown = false;
		// halloween
		bool targetInView = false;
		bool engaged = false;
		bool targetGone = false;
		int64_t searchLeftMs = 0;
	};

	enum class Act : uint8_t { WAIT,
		                       LEAVE,
		                       RETREAT,
		                       EAT,
		                       WALK_TO_CAKE,
		                       ATTACK,
		                       SEARCH,
		                       LOOT,
		                       DELIVER,
		                       PATROL };
	inline const char* actName(Act a) {
		static const char* n[] = { "wait", "leave", "retreat", "eat", "walk_to_cake", "attack", "search", "loot", "deliver", "patrol" };
		return n[static_cast<uint8_t>(a)];
	}

	using Pred = bool (*)(const Ctx &);
	struct TriggerNode {
		const char* name;
		Pred when;
		Act act;
		uint16_t prio;
	};

	// Generic behaviours a strategy switches off while it runs.
	struct Multipliers {
		bool noIdleDefend = false; // the strategy fights on its own terms
		bool noCorpseLoot = false; // the cosmetic corpse-open of the generic loot pass
		bool noReroll = true; // the next-task roll waits for LEAVE
	};

	struct Strategy {
		const char* name;
		std::vector<TriggerNode> nodes;
		Multipliers mult;
	};

	struct Decision {
		Act act = Act::WAIT;
		const char* why = "default";
	};

	inline Decision decide(const Strategy &s, const Ctx &c) {
		const TriggerNode* best = nullptr;
		for (const auto &n : s.nodes) {
			if ((best == nullptr || n.prio > best->prio) && n.when(c)) {
				best = &n;
			}
		}
		return best ? Decision { best->act, best->name } : Decision {};
	}

	// ---- the strategies ------------------------------------------------------------------------
	namespace pred {
		inline bool over(const Ctx &c) {
			return !c.active && !c.engaged;
		}
		inline bool lowHp(const Ctx &c) {
			return c.hpPct < c.retreatHpPct;
		}
		inline bool timeUp(const Ctx &c) {
			return c.performLeftMs <= 0;
		}
		// cake stage 1
		inline bool deliverReady(const Ctx &c) {
			return c.substancesHeld > 0 && (!c.golemInView || c.substancesHeld >= 5);
		}
		inline bool golem(const Ctx &c) {
			return c.golemInView;
		}
		inline bool corpse(const Ctx &c) {
			return c.lootableCorpse;
		}
		inline bool always(const Ctx &) {
			return true;
		}
		// cake stage 2
		inline bool biteCap(const Ctx &c) {
			return c.bitesThisWindow >= c.maxBites;
		}
		inline bool cooldown(const Ctx &c) {
			return c.biteCooldownLeftSec > 0;
		}
		inline bool edibleReach(const Ctx &c) {
			return c.edibleInReach;
		}
		inline bool edibleKnown(const Ctx &c) {
			return c.edibleKnown;
		}
		// halloween
		inline bool killed(const Ctx &c) {
			return c.engaged && c.targetGone;
		}
		inline bool target(const Ctx &c) {
			return c.targetInView;
		}
		inline bool searching(const Ctx &c) {
			return c.searchLeftMs > 0;
		}
	} // namespace pred

	// A Piece of Cake, stage 1: kill the raiding Cake Golems, pick up the Sweet and Sugary
	// Substances they drop and hand them to the city's baker ("substance"). Luring golems onto the
	// extraction machine is left out.
	inline const Strategy &cakeGolems() {
		static const Strategy s { "cake:golems",
			                      {
									  { "event_over", pred::over, Act::LEAVE, 99 },
									  { "low_hp", pred::lowHp, Act::RETREAT, 100 },
									  { "perform_time", pred::timeUp, Act::LEAVE, 90 },
									  { "deliver_ready", pred::deliverReady, Act::DELIVER, 80 },
									  { "golem_in_view", pred::golem, Act::ATTACK, 70 },
									  { "corpse_with_substance", pred::corpse, Act::LOOT, 85 }, // before the next golem: the corpse is lootable for ~10 s
									  { "patrol", pred::always, Act::PATROL, 10 },
								  },
			                      { true, true, true } };
		return s;
	}

	// A Piece of Cake, stage 2: eat the ground floor of the cake tower on Cake Keep Isle, one bite
	// per cooldown, never past the per-window cap the core enforces (read from the player's own
	// storages, so the bot and the server agree).
	inline const Strategy &cakeEat() {
		static const Strategy s { "cake:eat",
			                      {
									  { "event_over", pred::over, Act::LEAVE, 99 },
									  { "low_hp", pred::lowHp, Act::RETREAT, 100 },
									  { "bite_cap", pred::biteCap, Act::LEAVE, 95 },
									  { "perform_time", pred::timeUp, Act::LEAVE, 90 },
									  { "bite_cooldown", pred::cooldown, Act::WAIT, 70 },
									  { "edible_in_reach", pred::edibleReach, Act::EAT, 60 },
									  { "edible_known", pred::edibleKnown, Act::WALK_TO_CAKE, 50 },
									  { "no_cake_left", pred::always, Act::LEAVE, 10 },
								  },
			                      { true, true, true } };
		return s;
	}

	// Halloween: find The Mutated Pumpkin west of Darashia and hit it with everyone else until it
	// dies. Crystal's pumpkin is NOT harmless (85 melee, area hits to 300-400, heals), hence the
	// level floor in the event table and the low_hp retreat.
	inline const Strategy &halloweenPumpkin() {
		static const Strategy s { "halloween:pumpkin",
			                      {
									  { "event_over", pred::over, Act::LEAVE, 99 },
									  { "low_hp", pred::lowHp, Act::RETREAT, 100 },
									  { "pumpkin_killed", pred::killed, Act::LEAVE, 95 },
									  { "perform_time", pred::timeUp, Act::LEAVE, 90 },
									  { "pumpkin_in_view", pred::target, Act::ATTACK, 70 },
									  { "search", pred::searching, Act::SEARCH, 20 },
									  { "not_found", pred::always, Act::LEAVE, 10 },
								  },
			                      { true, true, true } };
		return s;
	}

	inline const Strategy &strategyFor(EventId e, int32_t stage) {
		if (e == EventId::HALLOWEEN) {
			return halloweenPumpkin();
		}
		return stage == 1 ? cakeGolems() : cakeEat();
	}

	// ---- event table -------------------------------------------------------------------------
	struct EventSpec {
		EventId id;
		const char* title;
		Eligibility elig;
		int32_t cap; // most bots on this event at once (min'd with botEventMaxBots)
		int32_t weight; // share of the join chance when several events run at once
	};
	inline const std::array<EventSpec, 2> &eventTable() {
		static const std::array<EventSpec, 2> t { {
			// Premium, no level limit (officially: recommended 8). Bots below 8 still join stage 2.
			{ EventId::CAKE, "A Piece of Cake", { 8, 0, true, 0 }, 120, 100 },
			// Crystal's pumpkin hits hard (area -300..-400, melee 85, r7-8): level 80 AND 1000 max health,
			// so two area hits in a row never kill a bot (measured: a level 95 mage, 655 hp, fell to 19 hp).
			{ EventId::HALLOWEEN, "Halloween (The Mutated Pumpkin)", { 80, 0, false, 0, 1000 }, 40, 100 },
		} };
		return t;
	}
	inline const EventSpec* eventSpec(EventId e) {
		for (const auto &s : eventTable()) {
			if (s.id == e) {
				return &s;
			}
		}
		return nullptr;
	}

} // namespace botevent
