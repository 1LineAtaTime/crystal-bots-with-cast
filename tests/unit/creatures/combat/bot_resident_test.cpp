#include "creatures/players/bot/bot_residentcore.hpp"

#include <boost/ut.hpp>

#include <set>

using namespace boost::ut;

namespace {
	using namespace botresident;

	// A small floor drawn as text: '.' free, '#' wall, 'D' door, 'S' stairs, 'x' scripted, 'h' house, 'p' protection zone.
	struct Floor {
		std::vector<std::string> rows;

		TileFacts operator()(const Cell &c) const {
			if (c.z != 7 || c.y < 0 || c.y >= static_cast<int32_t>(rows.size()) || c.x < 0 || c.x >= static_cast<int32_t>(rows[static_cast<size_t>(c.y)].size())) {
				return {};
			}
			const char t = rows[static_cast<size_t>(c.y)][static_cast<size_t>(c.x)];
			return { .walkable = t != '#', .scripted = t == 'x', .door = t == 'D', .portal = t == 'S', .house = t == 'h', .protectionZone = t == 'p' };
		}
	};

	Spot street(int32_t x, int32_t y, int32_t radius = 0) {
		return { .area = "test", .pos = { x, y, 7 }, .radius = radius };
	}

	const auto nobodyThere = [](const Cell &) { return false; };
}

suite<"bot resident"> botResidentTest = [] {
	test("count per island follows the loaded bots") = [] {
		expect(eq(countPerIsland(500, 2), 10));
		expect(eq(countPerIsland(200, 2), 4));
		expect(eq(countPerIsland(100, 2), 2));
		expect(eq(countPerIsland(50, 2), 1));
		expect(eq(countPerIsland(5, 2), 1));
		expect(eq(countPerIsland(997, 2), 20));
		expect(eq(countPerIsland(20000, 100), 20));
		expect(eq(countPerIsland(0, 2), 0));
		expect(eq(countPerIsland(500, 0), 0));
		expect(eq(countPerIsland(500, -3), 0));
	};

	test("time of day keeps one and never adds any") = [] {
		expect(eq(activeTarget(10, false, 20), 10));
		expect(eq(activeTarget(10, true, 100), 10));
		expect(eq(activeTarget(10, true, 45), 5));
		expect(eq(activeTarget(10, true, 1), 1));
		expect(eq(activeTarget(10, true, 0), 1));
		expect(eq(activeTarget(10, true, 250), 10));
		expect(eq(activeTarget(0, true, 100), 0));
		expect(eq(activeTarget(0, false, 100), 0));
	};

	test("every rank has a level up to 8, one of them is the rare one") = [] {
		int32_t rare = 0;
		std::set<int32_t> levels;
		for (int32_t rank = 1; rank <= RANKS; ++rank) {
			const int32_t level = levelOfRank(rank);
			rare += level == 0;
			expect(level >= 0 && level <= 8);
			levels.insert(level);
		}
		expect(eq(rare, 1));
		expect(eq(levelOfRank(RARE_RANK), 0));
		expect(eq(levels.size(), size_t { 9 })) << "all of 1-8 appear";
		expect(eq(levelOfRank(0), 0));
		expect(eq(levelOfRank(RANKS + 1), 0));
		for (const Island island : ALL_ISLANDS) {
			expect(rareLevelMax(island) >= RARE_LEVEL_MIN);
			Island back {};
			expect(islandOfTown(islandTown(island), back) && back == island);
			expect(parseIsland(islandName(island), back) && back == island);
		}
		expect(eq(rareLevelMax(Island::Dawnport), 19)) << "20 leaves Dawnport";
		Island none {};
		expect(!islandOfTown(8, none));
	};

	test("walk rule refuses everything a step could trigger") = [] {
		const Floor floor { { "........", ".xDSh...", "........" } };
		const Surroundings around { .hostile = { { 7, 1, 7 } } };
		const Surroundings calm;
		expect(walkRule({ 0, 0, 7 }, calm, floor) == Refusal::None);
		expect(walkRule({ 1, 1, 7 }, calm, floor) == Refusal::Scripted);
		expect(walkRule({ 2, 1, 7 }, calm, floor) == Refusal::Door);
		expect(walkRule({ 3, 1, 7 }, calm, floor) == Refusal::Portal);
		expect(walkRule({ 4, 1, 7 }, calm, floor) == Refusal::House);
		expect(walkRule({ 9, 9, 7 }, calm, floor) == Refusal::NotWalkable);
		expect(walkRule({ 1, 0, 7 }, around, floor) == Refusal::NearHostile) << "six tiles";
		expect(walkRule({ 0, 0, 7 }, around, floor) == Refusal::None) << "seven tiles";
	};

	test("stand rule keeps doors, stairs, temples, counters and passages free") = [] {
		const Floor floor { {
			"###########",
			"#....#....#",
			"#....D....#",
			"#....#....#",
			"#.........#",
			"#....#....#",
			"#....#...S#",
			"###########",
		} };
		const Surroundings calm;
		expect(standRule({ 2, 2, 7 }, calm, floor) == Refusal::None);
		expect(standRule({ 4, 2, 7 }, calm, floor) == Refusal::NearDoor);
		expect(standRule({ 8, 5, 7 }, calm, floor) == Refusal::NearDoor) << "next to the stairs";
		expect(standRule({ 5, 4, 7 }, calm, floor) == Refusal::Passage) << "the gap in the wall";
		const Surroundings temple { .temples = { { 2, 2, 7 } } };
		expect(standRule({ 3, 3, 7 }, temple, floor) == Refusal::TempleTile);
		expect(walkRule({ 3, 3, 7 }, temple, floor) == Refusal::None) << "walking over it is fine";
		const Surroundings npc { .npcs = { { "seller", { 2, 2, 7 } } } };
		expect(standRule({ 2, 3, 7 }, npc, floor) == Refusal::CustomerTile);
		expect(standRule({ 2, 4, 7 }, npc, floor) == Refusal::None) << "two tiles away with nothing between";
	};

	test("the tile before a counter belongs to the customer") = [] {
		const Floor floor { { ".......", ".......", "..###..", ".......", "......." } };
		const std::vector<Npc> npcs { { "seller", { 3, 1, 7 } } };
		expect(isCustomerTile({ 3, 3, 7 }, npcs, floor));
		expect(!isCustomerTile({ 2, 3, 7 }, npcs, floor));
		expect(!isCustomerTile({ 3, 4, 7 }, npcs, floor));
	};

	test("a spot needs its NPC within talk range") = [] {
		const Floor floor { std::vector<std::string>(20, std::string(20, '.')) };
		Spot good { .area = "shop", .pos = { 5, 5, 7 }, .kind = SpotKind::Npc, .radius = 2, .npc = "norma" };
		Spot tooFar = good, missing = good;
		tooFar.pos = { 12, 5, 7 };
		missing.npc = "willie";
		CheckedSet set;
		set.build({ good, tooFar, missing }, { .npcs = { { "norma", { 5, 8, 7 } } } }, floor);
		expect(set.spots()[0].refusal == Refusal::None);
		expect(set.spots()[1].refusal == Refusal::NpcTooFar);
		expect(set.spots()[2].refusal == Refusal::NpcMissing);
		expect(eq(set.spots()[2].area, -1));
		for (const Cell &place : set.spots()[0].places) {
			expect(distance(place, { 5, 8, 7 }) <= TALK_DISTANCE) << "every place beside the spot is in talk range too";
			expect(distance(place, { 5, 8, 7 }) >= 2);
		}
	};

	test("areas end at doors, and a way never leaves its area") = [] {
		const Floor floor { {
			"#############",
			"#.....#.....#",
			"#.....#.....#",
			"#.....D.....#",
			"#.....#.....#",
			"#.....#.....#",
			"#############",
		} };
		CheckedSet set;
		set.build({ street(2, 2), street(3, 4), street(10, 2) }, {}, floor);
		expect(eq(set.areas(), 2));
		expect(eq(set.spots()[0].area, set.spots()[1].area));
		expect(neq(set.spots()[0].area, set.spots()[2].area));
		expect(eq(set.splits().size(), size_t { 1 })) << "one label in two parts is reported";
		expect(!set.contains({ 6, 3, 7 })) << "the door";
		expect(set.findPath({ 2, 2, 7 }, { 10, 2, 7 }, nobodyThere).empty());
		const auto way = set.findPath({ 2, 2, 7 }, { 3, 4, 7 }, nobodyThere);
		expect(!way.empty() && way.back() == Cell { 3, 4, 7 });
	};

	test("a way is made of single steps, goes around people and prefers straight steps") = [] {
		const Floor floor { std::vector<std::string>(9, std::string(9, '.')) };
		CheckedSet set;
		set.build({ street(4, 4) }, {}, floor);
		const auto check = [&](const std::vector<Cell> &way, Cell at, const Cell &goal) {
			for (const Cell &step : way) {
				expect(eq(distance(at, step), 1));
				expect(set.contains(step));
				at = step;
			}
			expect(at == goal);
		};
		const auto straight = set.findPath({ 1, 4, 7 }, { 7, 4, 7 }, nobodyThere);
		expect(eq(straight.size(), size_t { 6 }));
		check(straight, { 1, 4, 7 }, { 7, 4, 7 });
		const Cell person { 4, 4, 7 };
		const auto around = set.findPath({ 1, 4, 7 }, { 7, 4, 7 }, [&](const Cell &c) { return c == person; });
		check(around, { 1, 4, 7 }, { 7, 4, 7 });
		expect(std::ranges::find(around, person) == around.end());
		const auto corner = set.findPath({ 1, 1, 7 }, { 3, 3, 7 }, nobodyThere);
		expect(eq(corner.size(), size_t { 4 })) << "two diagonal steps would take longer";
		const auto nearest = set.findNearest({ 1, 1, 7 }, nobodyThere, [](const Cell &c) { return c.x >= 3; });
		expect(eq(nearest.size(), size_t { 2 }));
	};

	test("a player close to a spot is on that island") = [] {
		const Floor floor { std::vector<std::string>(5, std::string(60, '.')) };
		Spot second = street(50, 2);
		second.island = Island::Newhaven;
		CheckedSet set;
		set.build({ street(2, 2), second }, {}, floor);
		Island island {};
		expect(set.nearIsland({ 10, 2, 7 }, ROAM_RADIUS, island) && island == Island::Rookgaard);
		expect(set.nearIsland({ 40, 2, 7 }, ROAM_RADIUS, island) && island == Island::Newhaven);
		expect(!set.nearIsland({ 2, 90, 7 }, ROAM_RADIUS, island));
	};

	test("the islands without fights end before the mainland") = [] {
		for (const Cell &c : { Cell { 32097, 32219, 7 }, Cell { 32083, 32190, 10 }, Cell { 32063, 31894, 6 }, Cell { 32063, 31940, 7 }, Cell { 32555, 32499, 7 }, Cell { 32536, 32516, 8 } }) {
			expect(onStarterIsland(c)) << c.x << c.y;
		}
		// Thais, Carlin, Kazordoon, Ab'Dendriel, Vega, Senja, Isle of the Kings, Liberty Bay, Meriana
		for (const Cell &c : { Cell { 32369, 32241, 7 }, Cell { 32360, 31782, 7 }, Cell { 32649, 31925, 11 }, Cell { 32732, 31634, 7 }, Cell { 32027, 31692, 7 }, Cell { 32125, 31667, 7 }, Cell { 32190, 31957, 7 }, Cell { 32317, 32826, 7 }, Cell { 32346, 32625, 7 } }) {
			expect(!onStarterIsland(c)) << c.x << c.y;
		}
	};

	test("one resident per spot and per tile") = [] {
		SpotBook book;
		expect(book.take(1, 0, { 5, 5, 7 }));
		expect(!book.take(2, 0, { 6, 5, 7 })) << "the spot is taken";
		expect(!book.take(2, 1, { 5, 5, 7 })) << "the tile is taken";
		expect(book.take(2, 1, { 6, 5, 7 }));
		expect(book.take(1, 2, { 7, 5, 7 })) << "moving on frees the old one";
		expect(book.take(3, 0, { 5, 5, 7 }));
		expect(eq(book.spotOf(1), 2));
		book.release(1);
		expect(eq(book.spotOf(1), -1));
		expect(eq(book.size(), size_t { 2 }));
	};
};
