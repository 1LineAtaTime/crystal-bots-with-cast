#pragma once

namespace botpvp {
	enum class Intent { Defence, Vigilante, Focus, Raid };
	enum class Action { Hold, Green, White, Yellow, Fist, Red };

	// Only intentional raids take the risk of offensive wall and body contact.
	// An ordinary PK order grants the fist permission to a single selected target.
	constexpr Action decide(Intent intent, bool friendly, bool whiteSkull, bool hitSelf,
	                       bool hitAlly, bool marked, bool blackSkull) {
		if (friendly) return Action::Hold;
		if (whiteSkull && hitSelf) return Action::Green;
		if (whiteSkull && hitAlly) return Action::White;
		if (intent == Intent::Defence) return Action::Hold;
		if (marked) return Action::Yellow;
		if (intent == Intent::Vigilante || blackSkull) return Action::Hold;
		return intent == Intent::Raid ? Action::Red : Action::Fist;
	}
}
