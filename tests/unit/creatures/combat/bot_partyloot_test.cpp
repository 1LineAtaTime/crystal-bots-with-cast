#include "creatures/players/bot/bot_partylootcore.hpp"

#include <boost/ut.hpp>

using namespace boost::ut;

namespace {
	using namespace botpartyloot;

	constexpr uint32_t EK = 1, ED = 2, MS = 3, RP = 4;

	Member leader(int32_t x, int32_t y, int32_t goal = -1) {
		return { EK, x, y, true, goal };
	}
	Member support(uint32_t guid, int32_t x, int32_t y, int32_t goal = -1) {
		return { guid, x, y, false, goal };
	}
	bool anyone(size_t, size_t) {
		return true;
	}

	// Which body (index) the member with this guid got, or -1.
	int32_t bodyOf(const std::vector<Member> &members, const std::vector<Task> &tasks, uint32_t guid) {
		int32_t body = -1;
		for (const auto &t : tasks) {
			if (members[t.member].guid == guid) {
				expect(body == -1_i) << "one body each";
				body = static_cast<int32_t>(t.body);
			}
		}
		return body;
	}
}

suite<"bot party loot"> botPartyLootSuite = [] {
	test("the closest bot takes the body") = [] {
		// The sorcerer is 2 tiles from it, the knight 6.
		const std::vector<Member> team { leader(0, 0), support(MS, 8, 0) };
		const auto tasks = share(team, { { 6, 0 } }, anyone);
		expect(tasks.size() == 1_ul);
		expect(bodyOf(team, tasks, MS) == 0_i);
	};

	test("the leader goes only when it is clearly closer") = [] {
		const std::vector<Member> even { leader(0, 0), support(ED, 6, 0) };
		expect(bodyOf(even, share(even, { { 3, 0 } }, anyone), ED) == 0_i);
		const std::vector<Member> oneCloser { leader(0, 0), support(ED, 7, 0) };
		expect(bodyOf(oneCloser, share(oneCloser, { { 3, 0 } }, anyone), ED) == 0_i);
		const std::vector<Member> twoCloser { leader(0, 0), support(ED, 8, 0) };
		expect(bodyOf(twoCloser, share(twoCloser, { { 3, 0 } }, anyone), EK) == 0_i);
	};

	test("equal supports: always the same one, whatever the order") = [] {
		const std::vector<Member> a { support(MS, 0, 0), support(ED, 6, 0) };
		const std::vector<Member> b { support(ED, 6, 0), support(MS, 0, 0) };
		expect(bodyOf(a, share(a, { { 3, 0 } }, anyone), ED) == 0_i);
		expect(bodyOf(b, share(b, { { 3, 0 } }, anyone), ED) == 0_i);
	};

	test("four bots and four bodies: everybody gets another one") = [] {
		const std::vector<Member> team { leader(0, 0), support(ED, 10, 0), support(MS, 0, 10), support(RP, 10, 10) };
		const std::vector<Body> bodies { { 7, 7 }, { 3, 0 }, { 10, 3 }, { 0, 7 } };
		const auto tasks = share(team, bodies, anyone);
		expect(tasks.size() == 4_ul);
		expect(bodyOf(team, tasks, EK) == 1_i);
		expect(bodyOf(team, tasks, ED) == 2_i);
		expect(bodyOf(team, tasks, MS) == 3_i);
		expect(bodyOf(team, tasks, RP) == 0_i);
	};

	test("one body, four bots: one goes") = [] {
		const std::vector<Member> team { leader(0, 0), support(ED, 2, 2), support(MS, 3, 1), support(RP, 1, 3) };
		expect(share(team, { { 5, 5 } }, anyone).size() == 1_ul);
	};

	test("a body somebody walks to is not taken over") = [] {
		const std::vector<Member> team { leader(0, 0), support(MS, 9, 0, 0), support(ED, 5, 0) };
		expect(share(team, { { 4, 0 } }, anyone).empty());
	};

	test("a body beside a taken one waits, and is free after that walk") = [] {
		const std::vector<Body> bodies { { 5, 0 }, { 6, 1 } };
		const std::vector<Member> busy { support(MS, 2, 0, 0), support(ED, 9, 1) };
		expect(share(busy, bodies, anyone).empty());
		const std::vector<Member> done { support(MS, 4, 0), support(ED, 9, 1) };
		expect(share(done, { bodies[1] }, anyone).size() == 1_ul);
	};

	test("a busy bot that gets there sooner keeps the next body") = [] {
		// MS walks 1 tile to the first body, then 3 to the second; ED would need 7.
		const std::vector<Body> bodies { { 1, 0 }, { 4, 0 } };
		const std::vector<Member> team { support(MS, 0, 0, 0), support(ED, 11, 0) };
		expect(share(team, bodies, anyone).empty());
		// It may not take the second one: ED goes.
		const auto tasks = share(team, bodies, [](size_t m, size_t b) { return m != 0 || b != 1; });
		expect(bodyOf(team, tasks, ED) == 1_i);
		// ED is as close: it goes.
		const std::vector<Member> close { support(MS, 0, 0, 0), support(ED, 8, 0) };
		expect(bodyOf(close, share(close, bodies, anyone), ED) == 1_i);
	};

	test("who could not reach a body leaves it to the next one") = [] {
		const std::vector<Member> team { leader(0, 0), support(MS, 7, 0), support(ED, 9, 0) };
		const auto tasks = share(team, { { 5, 0 } }, [](size_t m, size_t) { return m != 1; });
		expect(bodyOf(team, tasks, ED) == 0_i);
	};

	test("nobody may, nobody goes") = [] {
		const std::vector<Member> team { leader(0, 0), support(MS, 7, 0) };
		expect(share(team, { { 5, 0 } }, [](size_t, size_t) { return false; }).empty());
		expect(share(team, {}, anyone).empty());
		expect(share({}, { { 5, 0 } }, anyone).empty());
	};

	test("the leader waits for the others, but not for ever") = [] {
		Hold h;
		int64_t now = 100000;
		int64_t waited = 0;
		for (; h.update(false, false, true, now); now += 100) {
			waited += 100;
		}
		expect(waited == HOLD_MAX_MS) << waited;
		// Not again at once ...
		expect(!h.update(false, false, true, now + 1000));
		expect(!h.update(false, false, true, now + HOLD_REST_MS - 200));
		// ... but after a rest,
		expect(h.update(false, false, true, now + HOLD_REST_MS));
	};

	test("a fight gives the leader its waiting time back and ends the wait") = [] {
		Hold h;
		int64_t now = 100000;
		for (; h.update(false, false, true, now); now += 100) { }
		expect(!h.update(true, true, true, now + 100));
		expect(h.update(false, false, true, now + 200));
	};

	test("the leader's own walk always counts and costs nothing") = [] {
		Hold h;
		int64_t now = 100000;
		for (int i = 0; i < 100; ++i, now += 100) {
			expect(h.update(false, true, true, now));
		}
		expect(h.usedMs == 0_ll);
		expect(h.update(false, false, true, now));
		expect(!h.update(false, false, false, now + 100));
	};

	test("a pause between two looks does not use up the waiting time") = [] {
		Hold h;
		expect(h.update(false, false, true, 100000));
		expect(h.update(false, false, true, 108000));
		expect(h.usedMs == HOLD_STEP_MS);
	};

	test("who may walk between two fights") = [] {
		const Situation quiet;
		expect(hinder({ .leader = true }, quiet) == End::Count);
		expect(hinder({ .toLeader = LEASH }, quiet) == End::Count);
		expect(hinder({ .toLeader = LEASH + 1 }, quiet) == End::Far);
		expect(hinder({ .separated = true }, quiet) == End::Far);
		expect(hinder({ .hit = true }, quiet) == End::Hit);
		expect(hinder({ .unsettled = true }, quiet) == End::Floor);
		expect(hinder({ .able = false }, quiet) == End::Unable);
		expect(hinder({ .leader = true }, { .retreat = true }) == End::Retreat);
	};

	test("who may walk in a fight: only the ones that keep their distance") = [] {
		const Situation fight { .combat = true };
		expect(hinder({ .leader = true }, fight) == End::Fight);
		expect(hinder({}, fight) == End::Fight);
		expect(hinder({ .caster = true }, fight) == End::Count);
		expect(hinder({ .caster = true, .hit = true }, fight) == End::Hit);
	};

	test("the healer stays where it can heal the leader") = [] {
		const Walker druid { .caster = true, .healer = true };
		expect(hinder(druid, {}) == End::Count);
		expect(hinder(druid, { .hurt = true }) == End::Heal);
		expect(hinder({ .healer = true, .toLeader = HEAL_REACH + 1 }, {}) == End::Heal);
		expect(hinder({ .healer = true, .seesLeader = false }, {}) == End::Heal);
		expect(!inReach(druid, {}, 3, HEAL_REACH + 1, 7));
		expect(inReach({ .caster = true }, {}, 3, HEAL_REACH + 1, 7));
	};

	test("how far a bot goes for a body") = [] {
		const Situation fight { .combat = true };
		expect(inReach({}, {}, 7, LEASH, 7));
		expect(!inReach({}, {}, 8, LEASH, 7));
		expect(!inReach({}, {}, 5, LEASH + 1, 7));
		expect(inReach({ .leader = true }, {}, 7, 20, 7));
		// In a fight: beside a body it opens it in passing, further than a few steps it stays.
		expect(!inReach({ .caster = true }, fight, 1, 3, 7));
		expect(inReach({ .caster = true }, fight, FIGHT_REACH, 3, 7));
		expect(!inReach({ .caster = true }, fight, FIGHT_REACH + 1, 3, 7));
	};
};
