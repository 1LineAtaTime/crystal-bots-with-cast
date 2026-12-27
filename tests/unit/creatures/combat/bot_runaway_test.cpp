#include "creatures/players/bot/bot_runawaycore.hpp"

#include <boost/ut.hpp>

using namespace boost::ut;

namespace {
	using namespace botrunaway;

	// A run whose target `id` has been out of reach since `since`.
	Run lost(uint32_t id, bool fleeing, int64_t since) {
		Run r;
		observe(r, id, 100, false, fleeing, since);
		return r;
	}

	// One tick every 100 ms up to and including `end`.
	void watch(Run &r, int64_t &now, int64_t end, bool canHit) {
		while (now < end) {
			now += 100;
			observe(r, r.target, r.hp, canHit, r.fleeing, now);
		}
	}

	// Steps after the target for `ms`, one tick every 100 ms; `hurtEvery` = ticks between two hits (0 = none).
	void follow(Run &r, int64_t &now, int64_t ms, int hurtEvery) {
		for (int64_t end = now + ms, tick = 1; now < end; ++tick) {
			now += 100;
			const bool hurt = hurtEvery > 0 && tick % hurtEvery == 0;
			observe(r, r.target, r.hp - (hurt ? 1 : 0), false, true, now);
			if (finishCheck(r, { .dist = 5 }) != Finish::Go) {
				return;
			}
			spendFinish(r, now);
		}
	}
}

suite<"bot runaway"> botRunawaySuite = [] {
	test("a running target is followed only while that is safe") = [] {
		const Run r = lost(1, true, 1000);
		expect(finishCheck(r, { .dist = 5 }) == Finish::Go);
		expect(finishCheck(r, { .threats = 1, .dist = 5 }) == Finish::Go);
		expect(finishCheck(r, { .threats = 2, .dist = 5 }) == Finish::Threats);
		expect(finishCheck(r, { .hpPct = 59, .dist = 5 }) == Finish::Health);
		expect(finishCheck(r, { .kiting = true, .dist = 5 }) == Finish::Kiting);
		expect(finishCheck(r, { .dist = 8 }) == Finish::Range);
		expect(finishCheck(r, { .dist = 5, .wpDist = 13 }) == Finish::Drift);
	};

	test("one that does not run, or can be hit, is not followed") = [] {
		expect(finishCheck(lost(1, false, 1000), { .dist = 5 }) == Finish::NotNeeded);
		Run r = lost(1, true, 1000);
		observe(r, 1, 100, true, true, 1100);
		expect(finishCheck(r, { .dist = 3 }) == Finish::NotNeeded);
	};

	test("following ends after 4 s without hurting it, 12 s in all") = [] {
		int64_t now = 1000;
		Run dry = lost(1, true, now);
		follow(dry, now, 60000, 0);
		expect(finishCheck(dry, { .dist = 5 }) == Finish::Spent);
		expect(dry.finishMs >= FINISH_DRY_MS && dry.finishMs < FINISH_DRY_MS + 200);

		now = 1000;
		Run wet = lost(1, true, now);
		follow(wet, now, 60000, 20);
		expect(finishCheck(wet, { .dist = 5 }) == Finish::Spent);
		expect(wet.finishMs >= FINISH_MAX_MS && wet.finishMs < FINISH_MAX_MS + 200);

		// Another target starts with a full budget.
		observe(wet, 2, 100, false, true, now);
		expect(finishCheck(wet, { .dist = 5 }) == Finish::Go);
	};

	test("the budget counts only the ticks spent on it") = [] {
		int64_t now = 1000;
		Run r = lost(1, true, now);
		follow(r, now, 2000, 0);
		watch(r, now, now + 30000, false); // blocked meanwhile
		expect(finishCheck(r, { .dist = 5 }) == Finish::Go);
		spendFinish(r, now);
		expect(r.finishMs > 1000 && r.finishMs <= 2000);
		endFinish(r);
		expect(finishCheck(r, { .dist = 5 }) == Finish::Spent) << "no way to it";
	};

	test("a target out of reach is changed after 1.5 s, and not again for 3 s") = [] {
		Run r = lost(1, false, 10000);
		expect(!switchDue(r, 11499));
		expect(switchDue(r, 11500));
		r.scannedMs = 11500;
		expect(!switchDue(r, 11799)) << "looks again after 300 ms";
		expect(switchDue(r, 11800));

		expect(!noteSwitch(r, 2, 11800));
		observe(r, 2, 100, false, false, 11800);
		expect(!switchDue(r, 14700));
		expect(switchDue(r, 14800));
		noteKill(r);
		observe(r, 3, 100, false, false, 12000);
		expect(switchDue(r, 13500)) << "a kill lifts the wait";
	};

	test("one that was hit, or stayed in reach for a second, is kept") = [] {
		int64_t now = 10000;
		Run hurt = lost(1, false, now);
		watch(hurt, now, 11300, false);
		observe(hurt, 1, 100, true, false, 11400);
		observe(hurt, 1, 60, false, false, 11500);
		expect(!switchDue(hurt, 12900));
		expect(switchDue(hurt, 13000));

		now = 10000;
		Run back = lost(1, false, now);
		watch(back, now, 11000, false);
		watch(back, now, 12100, true);
		observe(back, 1, 100, false, false, 12200);
		expect(!switchDue(back, 13600));
		expect(switchDue(back, 13700));
	};

	test("a glimpse of it does not start the wait over") = [] {
		int64_t now = 10000;
		Run r = lost(1, true, now);
		watch(r, now, 11300, false);
		observe(r, 1, 100, true, true, 11400);
		expect(!switchDue(r, 11600)) << "not while it can be hit";
		observe(r, 1, 100, false, true, 11600);
		expect(switchDue(r, 11600));
	};

	test("the one left behind is the last choice for 5 s") = [] {
		Run r = lost(1, true, 10000);
		expect(!noteSwitch(r, 2, 12000));
		expect(isDropped(r, 1, 16999) && !isDropped(r, 1, 17000) && !isDropped(r, 2, 12500));
		observe(r, 2, 100, false, false, 12100);
		expect(noteSwitch(r, 1, 15100)) << "straight back is counted";
	};

	test("a benched one comes back after 7 s") = [] {
		Run r;
		bench(r, 7, 1000);
		expect(isBenched(r, 7, 7999) && !isBenched(r, 7, 8000) && !isBenched(r, 8, 2000));
		bench(r, 8, 2000);
		bench(r, 9, 3000);
		expect(isBenched(r, 7, 3500) && isBenched(r, 8, 3500) && isBenched(r, 9, 3500)) << "several at once";
	};

	test("one picked again later starts from zero") = [] {
		Run r = lost(1, true, 1000);
		endFinish(r);
		observe(r, 1, 100, false, true, 5000);
		expect(!switchDue(r, 5100) && finishCheck(r, { .dist = 5 }) == Finish::Go);
	};

	test("a kite doubles the wait for damage, and for 5 s after it") = [] {
		Run r;
		expect(stuckLimit(r, 10000, false, 1000) == 10000);
		expect(stuckLimit(r, 10000, true, 2000) == 20000);
		expect(stuckLimit(r, 10000, false, 6900) == 20000);
		expect(stuckLimit(r, 10000, false, 7000) == 10000);
	};
};
