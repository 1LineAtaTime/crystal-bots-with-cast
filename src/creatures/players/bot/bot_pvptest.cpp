// ============================================================================
// bot_pvptest.cpp — test drivers for the Expert PvP rules, on pinned bots only.
//
//   /cavebot pvpmatrix <A>;<T>;<L>     every hand x secure x target case, against the manual
//   /cavebot "<bot>" pvphand <dove|white|yellow|red> [secure|open]
//   /cavebot "<bot>" pvpskull <none|white|red|black>
//   /cavebot "<bot>" pvpstep <n|e|s|w> one step through Game::internalMoveCreature (contact rules)
//   /cavebot "<bot>" pvpvigilante <player>    engage a skulled player as the 5% vigilante roll would
//   /cavebot "<bot>" pvpstate          hand, secure, skull, pz lock, target
//
// `pvphand` holds only while the bot's AI is paused (`aipause on`): a running bot picks its own hand.
// The matrix sets marks and skulls directly and restores them; no damage is done. The expected answers
// come from the manual (3.5.2, 3.5.3) and the official data, not from the code under test.
// Journal: [PVPMATRIX] fail ... per wrong case, one [PVPMATRIX] done line.
// ============================================================================

#include "bot_engine_impl.hpp"

#include "creatures/players/grouping/party.hpp"

namespace {
	struct PvpTestCase {
		const char* name;
		Skulls_t skull; // the target's skull
		bool hitMe; // the target attacked the attacker
		bool hitAlly; // the target attacked the attacker's party member
		bool allyHitBack; // ... who then hit back
		bool allyStarted; // the ally attacked the target first
		bool party; // the target is the party member itself
	};

	constexpr PvpTestCase PVP_TEST_CASES[] = {
		{ "neutral", SKULL_NONE, false, false, false, false, false },
		{ "white", SKULL_WHITE, false, false, false, false, false },
		{ "red", SKULL_RED, false, false, false, false, false },
		{ "black", SKULL_BLACK, false, false, false, false, false },
		{ "aggressor", SKULL_NONE, true, false, false, false, false },
		{ "aggressor_white", SKULL_WHITE, true, false, false, false, false },
		{ "aggressor_red", SKULL_RED, true, false, false, false, false },
		{ "aggressor_black", SKULL_BLACK, true, false, false, false, false },
		{ "ally_aggressor", SKULL_NONE, false, true, false, false, false },
		{ "ally_aggressor_white", SKULL_WHITE, false, true, false, false, false },
		{ "ally_aggressor_red", SKULL_RED, false, true, false, false, false },
		{ "ally_hit_back", SKULL_WHITE, false, true, true, false, false },
		{ "ally_started", SKULL_NONE, false, true, false, true, false },
		{ "party_member", SKULL_NONE, false, false, false, false, true },
		{ "party_member_white", SKULL_WHITE, false, false, false, false, true },
	};

	constexpr std::pair<const char*, PvpMode_t> PVP_TEST_HANDS[] = {
		{ "dove", PVP_MODE_DOVE }, { "white", PVP_MODE_WHITE_HAND }, { "yellow", PVP_MODE_YELLOW_HAND }, { "red", PVP_MODE_RED_FIST }
	};
}

std::string BotEngine::pvpMatrixCommand(const std::string& args) {
	std::vector<std::shared_ptr<Player>> cast;
	for (const auto& name : explodeString(args, ";")) {
		const auto player = g_game().getPlayerByName(name);
		if (!player || !player->isBotPlayer() || !s_debugPinned.count(player->getGUID())) {
			return fmt::format("pvpmatrix: '{}' is not an awake, pinned bot", name);
		}
		cast.push_back(player);
	}
	if (cast.size() != 3) return "usage: pvpmatrix <attacker>;<target>;<ally> (three pinned bots, outside a protection zone)";
	if (!botcompat::expertPvpOn() || g_game().worlds().getCurrentWorld()->type != WORLDTYPE_OPEN) return "pvpmatrix: needs Expert PvP on an open PvP world";
	const auto &me = cast[0], &target = cast[1], &ally = cast[2];
	for (const auto& p : cast) {
		if (p->getParty()) return fmt::format("pvpmatrix: '{}' is in a party", p->getName());
		if (p->getZoneType() != ZONE_NORMAL) return fmt::format("pvpmatrix: '{}' stands in a special zone", p->getName());
		if (p->isPzLocked()) return fmt::format("pvpmatrix: '{}' is still in a fight", p->getName());
	}
	if (Combat::isProtected(me, target) || me->isGuildMate(target) || ally->isGuildMate(target)) {
		return "pvpmatrix: protected level or same guild, pick other bots";
	}

	const auto clear = [&] {
		for (const auto& p : cast) {
			p->setAttackedCreature(nullptr);
			p->clearAttacked();
			p->pvpSituations.clear();
			p->clearExpertPvpAggressors();
			p->pzLocked = false;
			p->removeCondition(CONDITION_INFIGHT);
			p->setSkull(SKULL_NONE);
		}
	};

	uint32_t run = 0, failed = 0;
	const auto check = [&](const std::string& what, bool ok) {
		run++;
		if (!ok) {
			failed++;
			g_logger().warn("[PVPMATRIX] fail {}", what);
		}
	};

	for (const auto& c : PVP_TEST_CASES) {
		clear();
		const auto party = Party::create(me);
		if (!party || !party->joinParty(c.party ? target : ally)) {
			clear();
			return "pvpmatrix: could not form the test party";
		}
		for (const auto& [handName, hand] : PVP_TEST_HANDS) {
			for (const bool secure : { true, false }) {
				for (const bool aimed : { true, false }) { // the chosen target, or someone an area spell reaches
					clear();
					if (c.allyStarted) ally->addAttacked(target);
					if (c.hitAlly) target->addAttacked(ally);
					if (c.allyHitBack) ally->addAttacked(target);
					if (c.hitMe) target->addAttacked(me);
					target->setSkull(c.skull);
					me->setPvpMode(hand);
					me->setSecureMode(secure);

					const bool allyHelp = c.hitAlly && !c.allyStarted;
					const bool skulled = c.skull != SKULL_NONE;
					const bool marked = skulled || c.hitMe; // marked as this player sees him
					bool expected = false;
					if (!c.party) {
						const bool byHand = hand == PVP_MODE_RED_FIST || c.hitMe
							|| (hand >= PVP_MODE_WHITE_HAND && allyHelp)
							|| (hand == PVP_MODE_YELLOW_HAND && marked);
						const bool secureStops = secure && !marked && hand != PVP_MODE_RED_FIST;
						const bool closedFist = !secure && aimed;
						expected = (byHand && !secureStops) || closedFist;
					}
					const bool got = aimed ? Combat::canTargetCreature(me, target) == RETURNVALUE_NOERROR
						: Combat::checkExpertPvpMode(me, target) == RETURNVALUE_NOERROR;
					const auto label = fmt::format("case={} hand={} secure={} aimed={}", c.name, handName, secure ? 1 : 0, aimed ? 1 : 0);
					check(fmt::format("{} allowed={} expected={}", label, got ? 1 : 0, expected ? 1 : 0), got == expected);
					if (!aimed || !expected || !got) continue;

					// What the attack costs: a white skull and a protection-zone lock, or not.
					me->onAttackedCreature(target);
					const bool defensiveHand = hand == PVP_MODE_DOVE || hand == PVP_MODE_WHITE_HAND;
					const bool helpHand = hand == PVP_MODE_WHITE_HAND || hand == PVP_MODE_YELLOW_HAND;
					const bool justified = marked || (helpHand && allyHelp);
					const bool gotSkull = me->getSkull() == SKULL_WHITE;
					check(fmt::format("{} skull={} expected={}", label, gotSkull ? 1 : 0, justified ? 0 : 1), gotSkull != justified);
					const bool expectLock = !(c.hitMe && (defensiveHand || !skulled));
					check(fmt::format("{} pzlock={} expected={}", label, me->isPzLocked() ? 1 : 0, expectLock ? 1 : 0), me->isPzLocked() == expectLock);
					if (c.hitMe && defensiveHand) {
						// hitting back leaves no mark, so killing the defender stays unjustified
						check(fmt::format("{} defender_marked={}", label, me->hasAttacked(target) ? 1 : 0), !me->hasAttacked(target));
					}
				}
			}
		}
		clear();
		if (const auto formed = me->getParty()) formed->disband();
	}

	// A black skull may not choose red fist.
	me->setSkull(SKULL_BLACK);
	check("black_skull may choose red fist", me->getAllowedPvpMode(PVP_MODE_RED_FIST) != PVP_MODE_RED_FIST);
	clear();
	for (const auto& p : cast) {
		p->clearAttacked();
		botcompat::resetHand(p);
	}
	g_logger().info("[PVPMATRIX] done checks={} failed={} attacker='{}' target='{}' ally='{}'", run, failed, me->getName(), target->getName(), ally->getName());
	return fmt::format("pvpmatrix {}: {} checks, {} failed", failed ? "FAIL" : "PASS", run, failed);
}

std::string BotEngine::pvpTestCommand(BotState& bot, const std::shared_ptr<Player>& player, const std::string& command) {
	if (!player || player->isRemoved()) return fmt::format("Bot '{}' is not awake.", bot.name);
	const auto args = explodeString(command, " ");
	const auto state = [&] {
		const auto target = player->getAttackedCreature();
		return fmt::format("pvpstate bot='{}' hand={} secure={} skull={} pzlock={} hp={}/{} target='{}' pos=({},{},{})", bot.name,
			expertpvp::modeName(player->getEffectivePvpMode()), player->hasSecureMode() ? 1 : 0, static_cast<int>(player->getSkull()),
			player->isPzLocked() ? 1 : 0, player->getHealth(), player->getMaxHealth(), target ? target->getName() : "",
			player->getPosition().x, player->getPosition().y, player->getPosition().z);
	};
	if (args[0] == "pvpstate") return state();
	if (args.size() < 2) return fmt::format("usage: {} <value>", args[0]);
	if (!s_debugPinned.count(bot.guid)) return fmt::format("Bot '{}' is not pinned (test drivers act on pinned bots only).", bot.name);
	if (args[0] == "pvpvigilante") {
		const auto target = g_game().getPlayerByName(command.substr(args[0].size() + 1));
		if (!target) return "pvpvigilante: target not online";
		return fmt::format("pvpvigilante {} {}", startVigilante(bot, player, target) ? "engaged" : "refused", state());
	}
	if (args[0] == "pvphand") {
		for (const auto& [name, mode] : PVP_TEST_HANDS) {
			if (args[1] == name) {
				botcompat::applyHand(player, mode, args.size() < 3 || args[2] != "open");
				return state();
			}
		}
	} else if (args[0] == "pvpskull") {
		constexpr std::pair<const char*, Skulls_t> skulls[] = { { "none", SKULL_NONE }, { "white", SKULL_WHITE }, { "red", SKULL_RED }, { "black", SKULL_BLACK } };
		for (const auto& [name, skull] : skulls) {
			if (args[1] == name) {
				player->setSkull(skull);
				return state();
			}
		}
	} else if (args[0] == "pvpstep") {
		constexpr std::pair<const char*, Direction> steps[] = { { "n", DIRECTION_NORTH }, { "e", DIRECTION_EAST }, { "s", DIRECTION_SOUTH }, { "w", DIRECTION_WEST } };
		for (const auto& [name, direction] : steps) {
			if (args[1] == name) {
				const auto result = g_game().internalMoveCreature(player, direction);
				bot.currentPos = player->getPosition();
				return fmt::format("pvpstep {} result=\"{}\" {}", name, result == RETURNVALUE_NOERROR ? "moved" : getReturnMessage(result), state());
			}
		}
	}
	return "usage: pvphand dove|white|yellow|red [secure|open] | pvpskull none|white|red|black | pvpstep n|e|s|w | pvpvigilante <player> | pvpstate";
}
