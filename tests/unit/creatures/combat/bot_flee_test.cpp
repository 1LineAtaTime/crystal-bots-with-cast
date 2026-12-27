#include "creatures/players/bot/bot_fleecore.hpp"

#include <boost/ut.hpp>

using namespace boost::ut;

namespace {
	using namespace botflee;

	// Ticks every 500 ms until the flee ends or `until` is reached.
	End run(Watch &watch, int64_t &now, int64_t until, bool inView) {
		while (now < until) {
			now += 500;
			if (const auto end = watch.tick(now, inView); end != End::None) {
				return end;
			}
		}
		return End::None;
	}
}

suite<"bot flee"> botFleeSuite = [] {
	test("ends once the attacker is out of view for 20 s") = [] {
		Watch watch;
		int64_t now = 1000;
		expect(run(watch, now, 10000, true) == End::None);
		const int64_t lost = now + 500; // the first tick without them
		expect(run(watch, now, 1000000, false) == End::OutOfView);
		expect(now - lost == OUT_OF_VIEW_MS);
	};

	test("an attacker who comes back starts the 20 s again") = [] {
		Watch watch;
		int64_t now = 1000;
		expect(run(watch, now, now + 19000, false) == End::None);
		expect(run(watch, now, now + 500, true) == End::None);
		expect(run(watch, now, now + 19000, false) == End::None);
		expect(run(watch, now, now + 2000, false) == End::OutOfView);
	};

	test("never lasts longer than five minutes") = [] {
		Watch watch;
		int64_t now = 1000;
		const int64_t first = now + 500;
		expect(run(watch, now, 10000000, true) == End::HardCap);
		expect(now - first == HARD_CAP_MS);
	};

	test("a pause in the ticks starts a new flee") = [] {
		Watch watch;
		int64_t now = 1000;
		expect(run(watch, now, now + 15000, false) == End::None);
		now += NEW_FLEE_GAP_MS + 1000; // asleep, or another fight in between
		expect(watch.tick(now, false) == End::None);
		expect(watch.elapsed(now) == 0_ll);
	};

	test("waits after a walk without a path") = [] {
		Watch watch;
		int64_t now = 1000;
		expect(watch.tick(now, true) == End::None);
		expect(watch.mayWalk(now));
		watch.walkFailed(now);
		expect(!watch.mayWalk(now + WALK_RETRY_MS - 1));
		expect(watch.mayWalk(now + WALK_RETRY_MS));
	};
};
