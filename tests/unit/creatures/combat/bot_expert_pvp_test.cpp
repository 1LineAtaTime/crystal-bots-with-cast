#include "creatures/players/bot/bot_expert_pvp.hpp"

namespace {
	using botpvp::Action;
	using botpvp::Intent;
	using botpvp::decide;
	static_assert(decide(Intent::Defence, false, false, false, false, false, false) == Action::Hold);
	static_assert(decide(Intent::Defence, false, true, true, true, true, false) == Action::Green);
	static_assert(decide(Intent::Defence, false, true, false, true, true, false) == Action::White);
	static_assert(decide(Intent::Defence, false, true, false, false, true, false) == Action::Hold);
	static_assert(decide(Intent::Vigilante, false, true, false, false, true, false) == Action::Yellow);
	static_assert(decide(Intent::Vigilante, false, false, false, false, false, false) == Action::Hold);
	static_assert(decide(Intent::Focus, false, false, false, false, false, false) == Action::Fist);
	static_assert(decide(Intent::Raid, false, false, false, false, false, false) == Action::Red);
	static_assert(decide(Intent::Raid, false, false, false, false, false, true) == Action::Hold);
	static_assert(decide(Intent::Raid, true, true, true, true, true, false) == Action::Hold);
}
