#include "creatures/combat/expert_pvp_log.hpp"

#include "creatures/creature.hpp"
#include "creatures/players/player.hpp"
#include "creatures/players/bot/bot_engine.hpp"
#include "game/game.hpp"
#include "lib/logging/bot_log.hpp"
#include "utils/tools.hpp"

#include <unordered_map>

namespace {
	constexpr int64_t PAIR_LOG_INTERVAL_MS = 10000;

	thread_local const char* expertPvpCause = nullptr;

	// (kind, attacker guid, target guid) -> when that line may come again
	std::unordered_map<uint64_t, int64_t> expertPvpNextLine;

	bool expertPvpPairDue(char kind, uint32_t first, uint32_t second) {
		const int64_t now = OTSYS_TIME();
		if (expertPvpNextLine.size() > 8192) { // forget pairs that are quiet anyway
			std::erase_if(expertPvpNextLine, [now](const auto &entry) { return entry.second <= now; });
		}
		// the guids are 31-bit player ids: the kind goes in the top bits
		const uint64_t key = (static_cast<uint64_t>(static_cast<uint8_t>(kind)) << 56) ^ (static_cast<uint64_t>(first) << 28) ^ second;
		auto &next = expertPvpNextLine[key];
		if (next > now) {
			return false;
		}
		next = now + PAIR_LOG_INTERVAL_MS;
		return true;
	}
}

namespace expertpvp {
	const char* modeName(PvpMode_t mode) {
		switch (mode) {
			case PVP_MODE_DOVE:
				return "dove";
			case PVP_MODE_WHITE_HAND:
				return "white_hand";
			case PVP_MODE_YELLOW_HAND:
				return "yellow_hand";
			case PVP_MODE_RED_FIST:
				return "red_fist";
			default:
				return "?";
		}
	}

	ReturnValue noteRefusal(ReturnValue result, const std::shared_ptr<Creature> &attacker, const std::shared_ptr<Creature> &target, const char* via) {
		if (result == RETURNVALUE_NOERROR || !attacker || !target || !g_game().isExpertPvp()) {
			return result;
		}
		const auto attackerPlayer = attacker->getPlayer();
		const auto targetPlayer = target->getPlayer();
		if (!attackerPlayer || !targetPlayer || attackerPlayer == targetPlayer || attackerPlayer->isPartner(targetPlayer) // party area spells spare each other all the time
		    || (isBotEngineReady() && g_botEngine().areBossRaidMates(attackerPlayer->getGUID(), targetPlayer->getGUID())) // and so does a boss raid
		    || !expertPvpPairDue('r', attackerPlayer->getGUID(), targetPlayer->getGUID())) {
			return result;
		}
		botlog::debug("[EXPERTPVP] refuse attacker={} target={} mode={} secure={} via={} reason=\"{}\"", attackerPlayer->getName(),
		                targetPlayer->getName(), modeName(attackerPlayer->getEffectivePvpMode()), attackerPlayer->hasSecureMode() ? 1 : 0, via,
		                getReturnMessage(result));
		return result;
	}

	void noteBotRefusal(const std::shared_ptr<Player> &bot, const std::shared_ptr<Player> &target, const char* reason) {
		if (!bot || !target || !g_game().isExpertPvp() || !expertPvpPairDue('b', bot->getGUID(), target->getGUID())) {
			return;
		}
		botlog::debug("[EXPERTPVP] refuse attacker={} target={} mode={} secure={} via=bot reason=\"{}\"", bot->getName(), target->getName(),
		                modeName(bot->getEffectivePvpMode()), bot->hasSecureMode() ? 1 : 0, reason);
	}

	void noteContact(const std::shared_ptr<Player> &aggressor, const std::shared_ptr<Player> &other, const char* kind) {
		if (!aggressor || !other || !expertPvpPairDue('c', aggressor->getGUID(), other->getGUID())) {
			return;
		}
		botlog::debug("[EXPERTPVP] contact aggressor={} other={} kind={} mode={} secure={}", aggressor->getName(), other->getName(), kind,
		                modeName(aggressor->getEffectivePvpMode()), aggressor->hasSecureMode() ? 1 : 0);
	}

	void noteSituation(const Player &a, const Player &b) {
		botlog::debug("[EXPERTPVP] situation a={} b={} cause={} a_mode={} b_mode={}", a.getName(), b.getName(),
		                expertPvpCause ? expertPvpCause : "attack", modeName(a.getEffectivePvpMode()), modeName(b.getEffectivePvpMode()));
	}

	SituationCause::SituationCause(const char* cause) :
		previous(expertPvpCause) {
		expertPvpCause = cause;
	}

	SituationCause::~SituationCause() {
		expertPvpCause = previous;
	}
}
