/**
 * Bot players - core compatibility layer (Crystal Server side).
 *
 * The bot engine TUs are shared with the Canary tree and must stay byte-close to it. Every API
 * that differs between the two cores ("drift", PLAYERBOTS_TWO_CORE_PORT.md section 1.1) is reached
 * through THIS header only, so the engine TUs carry no #ifdef. The Canary tree ships the same
 * header with Canary's one-line implementations; this copy maps each name onto Crystal.
 *
 * Rules:
 *  - behaviour parity: each helper reproduces what the Canary call does, never a degraded subset;
 *  - no state here: plain inline forwarding functions and type aliases;
 *  - included once, from bot_engine_impl.hpp, after the core headers.
 *
 * Every engine call site that was rewritten goes through botcompat.
 */
#pragma once

#include "creatures/combat/combat.hpp"
#include "creatures/combat/expert_pvp_log.hpp"
#include "bot_expert_pvp.hpp"
#include <algorithm>
#include <cstdint>
#include <memory>
#include <string>
#include <vector>

#include "creatures/creature.hpp"
#include "creatures/creatures_definitions.hpp"
#include "creatures/players/player.hpp"
#include "creatures/players/wheel/player_wheel.hpp"
#include "creatures/combat/spells.hpp"
#include "creatures/npcs/npc.hpp"
#include "game/game.hpp"
#include "game/scheduling/events_scheduler.hpp"
#include "creatures/players/bot/bot_host.hpp"
#include "game/worlds/gameworlds.hpp"
#include "items/item.hpp"
#include "kv/kv.hpp"
#include "map/utils/mapsector.hpp"
#include "map/mapcache.hpp"
#include "utils/tools.hpp"
#include "utils/utils_definitions.hpp"

class Guild;

// ---- 1. Monk virtue -------------------------------------------------------------------------------
// Canary: `enum class Virtue_t : uint8_t { None, Harmony, Justice, Sustain }` + Player::getVirtue().
// Crystal: unscoped `VirtueMonk_t { VIRTUE_NONE .. VIRTUE_SUSTAIN }` with the same numeric values.
enum class Virtue_t : uint8_t {
	None = VIRTUE_NONE,
	Harmony = VIRTUE_HARMONY,
	Justice = VIRTUE_JUSTICE,
	Sustain = VIRTUE_SUSTAIN,
};

// ITEM_BACKPACK (2854) is a Canary ItemsId_t enumerator; Crystal only has ITEM_BAG (2853). Same
// item id, used as an item type id.
inline constexpr uint16_t ITEM_BACKPACK = 2854;

// #24: Crystal (upstream #915) starts the decay of every IMMOVABLE map item when its tile loads;
// Canary disables decay on map-loaded items. So on Crystal a map-placed floor-change item with a
// duration is gone minutes after its tile loads (607/615 -> stone pile 606, 868 -> stone pile 867). The
// portal graph classifies such items as what they settle into. (Ice hole 610 decayed into ice 6683 in
// 10 s until #57 made it permanent again; it is a plain HOLE portal, #60.)
// A Canary-side compat header sets this false.
inline constexpr bool BOT_MAP_ITEMS_DECAY_ON_LOAD = true;

namespace botcompat {

	inline Virtue_t getVirtue(const std::shared_ptr<Player> &player) {
		return player ? static_cast<Virtue_t>(player->getVirtue()) : Virtue_t::None;
	}

	// ---- 2. Monk serenity: Canary is CONDITION_SERENE, Crystal a player flag ---------------------
	inline bool isSerene(const std::shared_ptr<Player> &player) {
		return player && player->isSerene();
	}

	// ---- 3. World type: Canary WORLD_TYPE_NO_PVP == Crystal WORLDTYPE_OPTIONAL -------------------
	// (Crystal's combat code treats WORLDTYPE_OPTIONAL as the no-PvP world: combat.cpp canDoCombat.)
	inline bool worldIsNoPvp() {
		const auto &world = g_game().worlds().getCurrentWorld();
		return world && world->type == WORLDTYPE_OPTIONAL;
	}

	// ---- 4. World id: Crystal is multi-world; world-scoped tables carry `world_id` ---------------
	// Canary has no such column (its header returns 0 and an empty filter).
	inline uint8_t worldId() {
		const auto &world = g_game().worlds().getCurrentWorld();
		return world ? world->id : 1;
	}

	// " AND <col> = <id>" for a WHERE clause on a world-scoped table; col may be qualified ("`p`.`world_id`").
	inline std::string worldFilter(const char* col = "`world_id`") {
		return std::string(" AND ") + col + " = " + std::to_string(worldId());
	}

	// " AND <guidCol> IN (players of this world)" for guid-keyed bot tables (bot_state_persistence):
	// the guid already names one world, but a whole-table DELETE must not wipe another world's rows.
	inline std::string worldGuidFilter(const char* guidCol = "`guid`") {
		return std::string(" AND ") + guidCol + " IN (SELECT `id` FROM `players` WHERE `world_id` = " + std::to_string(worldId()) + ")";
	}

	// INSERT fragments for the world-scoped bot tables (bot_hunt_danger, bot_hunt_script_stats):
	// ", `world_id`" and ", <id>". Canary: both empty.
	inline std::string worldInsertCol() {
		return ", `world_id`";
	}
	inline std::string worldInsertVal() {
		return ", " + std::to_string(worldId());
	}

	// ---- 5. Crystal Expert PvP. Use the same hand and field refresh as client mode changes.
	inline bool expertPvpOn() {
		return g_game().isExpertPvp();
	}

	inline bool expertPvpBlocksArea(const std::shared_ptr<Player> &self, const std::shared_ptr<Player> &target) {
		return g_game().isExpertPvp() && !Combat::mayHitPlayerInArea(self, target);
	}

	inline void applyHand(const std::shared_ptr<Player> &self, PvpMode_t requested, bool secure) {
		const auto mode = self->getAllowedPvpMode(requested);
		if (self->getPvpMode() == mode && self->hasSecureMode() == secure) return;
		self->setPvpMode(mode);
		self->setSecureMode(secure);
		Combat::refreshDynamicFields(self);
	}

	inline void resetHand(const std::shared_ptr<Player> &self) {
		if (self && g_game().isExpertPvp()) applyHand(self, PVP_MODE_DOVE, true);
	}

	inline bool preparePvp(const std::shared_ptr<Player> &self, const std::shared_ptr<Creature> &target,
	                       botpvp::Intent intent) {
		if (!g_game().isExpertPvp()) return true;
		const auto other = target ? target->getPlayer() : nullptr;
		if (!other) {
			resetHand(self);
			return true;
		}
		const auto refuse = [&](const char* reason) {
			expertpvp::noteBotRefusal(self, other, reason);
			resetHand(self);
			if (const auto current = self->getAttackedCreature(); current && current->getPlayer())
				self->setAttackedCreature(nullptr);
			return false;
		};
		if (other == self || other->isRemoved() || other->getHealth() <= 0 || !other->getTile()
		    || !self->getTile()
		    || other->isInGhostMode() || other->isAccessPlayer() || Combat::isProtected(self, other)
		    || other->hasFlag(PlayerFlags_t::CannotBeAttacked) || self->hasFlag(PlayerFlags_t::CannotAttackPlayer)
		    || other->getZoneType() == ZONE_NOPVP || self->getZoneType() == ZONE_NOPVP) return refuse("unattackable");

		const auto skull = other->getSkull();
		const bool white = skull == SKULL_WHITE;
		const bool unrestricted = Combat::isInPvpZone(self, other)
		    || g_game().worlds().getCurrentWorld()->type == WORLDTYPE_HARDCORE;
		const bool friendly = self->isPartner(other) || self->isGuildMate(other);
		if (unrestricted && friendly) return refuse("friendly");
		const auto action = unrestricted ? botpvp::Action::Green : botpvp::decide(
		    intent, friendly, white, other->hasAttacked(self), other->hasAttackedAllyOf(self),
		    white || skull == SKULL_RED || skull == SKULL_BLACK, self->getSkull() == SKULL_BLACK, self->isInWar(other));
		switch (action) {
			case botpvp::Action::Green: applyHand(self, PVP_MODE_DOVE, true); break;
			case botpvp::Action::White: applyHand(self, PVP_MODE_WHITE_HAND, true); break;
			case botpvp::Action::Yellow: applyHand(self, PVP_MODE_YELLOW_HAND, true); break;
			case botpvp::Action::Red: applyHand(self, PVP_MODE_RED_FIST, true); break;
			case botpvp::Action::Fist: applyHand(self, PVP_MODE_DOVE, false); break;
			default: return refuse(friendly ? "friendly" : "hold");
		}
		// During pursuit the existing AI waits at a protection zone boundary.
		// The actual selection and each attack still pass through the server.
		if (action != botpvp::Action::Fist && Combat::checkExpertPvpMode(self, other) != RETURNVALUE_NOERROR)
			return refuse("mode");
		return true;
	}

	// ---- 6. Wheel of Destiny: Canary `PlayerWheel &wheel()`, Crystal `unique_ptr<PlayerWheel> &` -
	inline PlayerWheel &wheel(const std::shared_ptr<Player> &player) {
		return *player->wheel();
	}

	// ---- 7. Weapon proficiency attack-range bonus -----------------------------------------------
	// Canary: player->weaponProficiency().getStat(WeaponProficiencyBonus_t::ATTACK_RANGE).
	// Crystal: the equipped bonus block, the same value Weapon::playerWeaponCheck adds to the range.
	inline int32_t weaponProficiencyAttackRange(const std::shared_ptr<Player> &player) {
		return player ? static_cast<int32_t>(player->getEquippedWeaponProficiency().attackRange) : 0;
	}

	// ---- 8. Live NPC list: Canary returns a container of shared_ptr<Npc>, Crystal a map by id ----
	inline std::vector<std::shared_ptr<Npc>> npcList() {
		std::vector<std::shared_ptr<Npc>> out;
		const auto &npcs = g_game().getNpcs();
		out.reserve(npcs.size());
		for (const auto &[id, npc] : npcs) {
			out.push_back(npc);
		}
		return out;
	}

	// ---- 9. Floor tile + basic-tile cache (Canary upstream #4023 `Floor::getTileAndCache`) --------
	// The cached BasicTile is owned by the map cache (static tile cache + the floor's shared_ptr),
	// so the raw pointer stays valid for the dispatcher task that reads it, as on Canary.
	struct TileAndCache {
		std::shared_ptr<Tile> tile;
		const BasicTile* cachedTile = nullptr;
	};

	inline TileAndCache getTileAndCache(const std::shared_ptr<Floor> &floor, uint16_t x, uint16_t y) {
		TileAndCache tc;
		if (!floor) {
			return tc;
		}
		tc.tile = floor->getTile(x, y);
		tc.cachedTile = floor->getTileCache(x, y).get();
		return tc;
	}

	// ---- 10. First free imbuement slot (Canary Item::getFreeImbuementSlot, same loop) ------------
	inline int8_t freeImbuementSlot(const std::shared_ptr<Item> &item) {
		if (!item || item->getImbuementSlot() == 0) {
			return -1;
		}
		for (uint8_t slotId = 0; slotId < item->getImbuementSlot(); slotId++) {
			ImbuementInfo imbuementInfo;
			if (!item->getImbuementInfo(slotId, &imbuementInfo)) {
				return static_cast<int8_t>(slotId);
			}
		}
		return -1;
	}

	// ---- 11. Spell cast through the spell registry ------------------------------------------------
	// Canary: Spells::playerSaySpell(player, words). Crystal also takes the lower-cased words, which
	// Game::playerSaySpell computes with asLowerCaseString before the call; do the same here.
	inline TalkActionResult_t saySpell(const std::shared_ptr<Player> &player, std::string &words) {
		const std::string lowerWords = asLowerCaseString(words);
		return g_spells().playerSaySpell(player, words, lowerWords);
	}

	// ---- 12. Guild MOTD -------------------------------------------------------------------------
	// Canary caches the motd on the Guild object (Guild::setMotd). Crystal keeps no in-memory motd:
	// the guild channel reads `guilds.motd` from the DB on join (Chat, IOGuild::getMotd). The engine
	// takes the value FROM that column (BotGuildStore snapshot), so the visible motd is identical and
	// there is nothing to cache. Writing it back here would be a synchronous DB write on the
	// dispatcher for a value the DB already holds.
	inline void setGuildMotd(const std::shared_ptr<Guild> & /*guild*/, const std::string & /*motd*/) { }

	// ---- 13. Auto-walk with the first step taken as soon as the walk delay allows ----------------
	// Canary: startAutoWalk(dirs, false, Creature::WalkStartPolicy::ImmediateWhenReady), where the
	// first event fires after getWalkDelay() (or at once when it is <= 0) instead of a full step.
	// Crystal's startAutoWalk does that only for a 1-step list (addEventWalk(firstStep = size == 1)),
	// so for a longer list re-arm the walk event with firstStep = true: getEventStepTicks(true) is
	// exactly "walk delay, or 1 ms when ready".
	inline void startAutoWalkImmediate(const std::shared_ptr<Creature> &creature, const std::vector<Direction> &dirs) {
		if (!creature) {
			return;
		}
		// startAutoWalk's own precondition (it clears the list and returns when rooted/feared).
		if (dirs.empty() || creature->hasCondition(CONDITION_ROOTED) || creature->hasCondition(CONDITION_FEARED)) {
			creature->startAutoWalk(dirs, false);
			return;
		}
		creature->startAutoWalk(dirs, false);
		if (dirs.size() > 1) {
			// Note: Canary keeps an already-pending walk event; re-arming it here schedules the same
			// moment (getWalkDelay() is the time left until the next step is allowed).

			creature->stopEventWalk();
			creature->addEventWalk(true);
		}
	}

	// ---- 14. Random owned mount ------------------------------------------------------------------
	// Canary: player->getRandomMountId() returns 0 when the player owns no mount (uint8_t ids).
	// Crystal: uint16_t ids (up to ~2000) and playerMounts.at(0) on an EMPTY list throws
	// std::out_of_range -- on the dispatcher thread, where BS::thread_pool swallows it and the
	// dispatcher loop is gone (server alive, nothing ticks). Return 0 for "no mount" as Canary does.
	inline uint16_t randomMountId(const std::shared_ptr<Player> &player) {
		if (!player || !player->hasAnyMount()) {
			return 0;
		}
		return player->getRandomMountId();
	}

	// ---- seasonal events: read the core's own event state ---------------------------------------
	// Lua quest scripts keep world-quest state in KV (`kv:scoped("a_piece_of_cake"):set(...)`). The
	// engine reads it, never writes it. A missing key costs KVStore a DB load on every get, so the
	// caller rate-limits reads of keys that may not exist yet (bot_event.cpp). `found` tells a
	// missing key from a stored 0/false.
	inline double kvNumber(const std::string &scope, const std::string &key, double def, bool* found = nullptr) {
		const auto v = g_kv().scoped(scope)->get(key);
		if (found) {
			*found = v.has_value();
		}
		return v ? v->getNumber() : def;
	}
	inline bool kvBool(const std::string &scope, const std::string &key, bool def) {
		const auto v = g_kv().scoped(scope)->get(key);
		if (!v) {
			return def;
		}
		if (std::holds_alternative<BooleanType>(v->getVariant())) {
			return v->get<BooleanType>();
		}
		return v->getNumber() != 0.0;
	}
	// One field of a KV value stored as a Lua table (a map), e.g. an event's world record
	// `kv.scoped("lightbearer"):set("world", { occ = ..., result = ... })`. `found` tells
	// a present key from a missing one (the field itself may still be absent: then `def`).
	inline std::shared_ptr<ValueWrapper> kvMapField(const std::string &scope, const std::string &key, const std::string &field, bool* found = nullptr) {
		const auto v = g_kv().scoped(scope)->get(key);
		if (found) {
			*found = v.has_value();
		}
		if (!v || !std::holds_alternative<MapType>(v->getVariant())) {
			return nullptr;
		}
		const auto &m = std::get<MapType>(v->getVariant());
		const auto it = m.find(field);
		return it != m.end() ? it->second : nullptr;
	}
	inline double kvMapNumber(const std::string &scope, const std::string &key, const std::string &field, double def, bool* found = nullptr) {
		const auto f = kvMapField(scope, key, field, found);
		return f ? f->getNumber() : def;
	}
	inline bool kvMapBool(const std::string &scope, const std::string &key, const std::string &field, bool def, bool* found = nullptr) {
		const auto f = kvMapField(scope, key, field, found);
		if (!f) {
			return def;
		}
		if (std::holds_alternative<BooleanType>(f->getVariant())) {
			return f->get<BooleanType>();
		}
		return f->getNumber() != 0.0;
	}

	// An event as the core's scheduler resolves it now (data/XML/events.xml plus GM overrides).
	// `found` = the schedule has the id; start/end/rewardUntil = its current window, else the last
	// one while its reward days run, else the next one. `active` = in a window now (or forced by a GM);
	// the event's world content (NPCs, maps) is set up at boot and stays until the next restart.
	struct EventView {
		bool found = false;
		bool active = false;
		int64_t start = 0;
		int64_t end = 0;
		int64_t rewardUntil = 0;
	};
	inline EventView eventView(const std::string &id) {
		EventView v;
		// through the executable: see botHostEventsScheduler (bot_host.hpp)
		if (const auto st = botHostEventsScheduler().getEvent(id)) {
			v.found = true;
			v.active = st->active;
			v.start = static_cast<int64_t>(st->window.start);
			v.end = static_cast<int64_t>(st->window.end);
			v.rewardUntil = static_cast<int64_t>(st->window.rewardUntil);
		}
		return v;
	}

} // namespace botcompat
