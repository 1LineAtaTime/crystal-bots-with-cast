#pragma once

#include <memory>

class Creature;
class Player;
enum PvpMode_t : uint8_t;
enum ReturnValue : uint16_t;

// The journal lines that say what the Expert PvP rules did. They only report. Refusals and contacts come at
// most once per pair of players every 10 seconds.
//   [EXPERTPVP] refuse attacker= target= mode= secure= via= reason=
//   [EXPERTPVP] contact aggressor= other= kind= mode= secure=
//   [EXPERTPVP] situation a= b= cause= a_mode= b_mode=
namespace expertpvp {
	const char* modeName(PvpMode_t mode);

	// Logs a refused attack of a player on a player and returns `result`, so a check can be wrapped.
	ReturnValue noteRefusal(ReturnValue result, const std::shared_ptr<Creature> &attacker, const std::shared_ptr<Creature> &target, const char* via);
	// A player bot that did not attack: via=bot, with the bot's own reason.
	void noteBotRefusal(const std::shared_ptr<Player> &bot, const std::shared_ptr<Player> &target, const char* reason);
	// A tank (red fist, yellow hand, a tank wall) blocked a player: the contact that opens a PvP fight.
	void noteContact(const std::shared_ptr<Player> &aggressor, const std::shared_ptr<Player> &other, const char* kind);
	// A new PvP situation between two players.
	void noteSituation(const Player &a, const Player &b);

	// While one lives, a new situation is logged with this cause ("contact", "rune"); "attack" otherwise.
	class SituationCause {
	public:
		explicit SituationCause(const char* cause);
		~SituationCause();
		SituationCause(const SituationCause &) = delete;
		SituationCause &operator=(const SituationCause &) = delete;

	private:
		const char* previous;
	};
}
