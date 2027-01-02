// ============================================================================
// bot_spawnordercore.hpp -- rules of the "spawn" order, free of game headers so that
// they can be checked without a server.
// Used by bot_spawnorder.cpp only.
// ============================================================================
#pragma once

#include <algorithm>
#include <cctype>
#include <cstdint>
#include <cstdlib>
#include <string>
#include <vector>

namespace botspawn {

	// A route point this close (same floor) means "the player is in this spawn".
	inline constexpr int32_t NEAR_TILES = 8;
	// Hunts whose nearest point is at most this much farther than the best one share the place.
	inline constexpr int32_t SAME_PLACE_SLACK = 4;
	// The tank walks at most this many steps to its first route point.
	inline constexpr int32_t ENTRY_MAX_STEPS = 30;
	// Rounds of the route without a kill before the order ends.
	inline constexpr uint32_t EMPTY_LAPS_MAX = 3;

	// base vocation: 1 sorcerer, 2 druid, 3 paladin, 4 knight, 9 monk. Lower = better tank, 0 = never.
	inline constexpr int32_t tankRank(uint8_t baseVoc) {
		switch (baseVoc) {
			case 4: return 1;
			case 9: return 2;
			case 3: return 3;
			default: return 0;
		}
	}

	struct TankCand {
		uint32_t guid = 0;
		uint8_t baseVoc = 0;
		uint32_t level = 0;
	};
	// Knight, else monk, else paladin; the highest level, then the lowest guid. -1 = nobody can.
	inline int32_t chooseTank(const std::vector<TankCand> &c) {
		int32_t best = -1;
		for (size_t i = 0; i < c.size(); i++) {
			const int32_t r = tankRank(c[i].baseVoc);
			if (r == 0) {
				continue;
			}
			if (best < 0) {
				best = static_cast<int32_t>(i);
				continue;
			}
			const auto &b = c[best];
			const int32_t br = tankRank(b.baseVoc);
			if (r != br ? r < br : (c[i].level != b.level ? c[i].level > b.level : c[i].guid < b.guid)) {
				best = static_cast<int32_t>(i);
			}
		}
		return best;
	}

	struct SpawnCand {
		uint32_t scriptId = 0;
		int32_t dist = 0; // tiles from the player to its nearest route point
		bool fitsTeam = false; // the hunt is made for every vocation in the team
		bool fitsTank = false;
		uint32_t levelMin = 0;
	};
	// Where several hunts share a place: made for the whole team, then for the tank, then the hardest one the
	// tank has the level for, then the nearest. Nothing here refuses: the player chose the place.
	// -1 = no hunt within NEAR_TILES.
	inline int32_t chooseSpawn(const std::vector<SpawnCand> &c, uint32_t tankLevel) {
		int32_t nearest = INT32_MAX;
		for (const auto &s : c) {
			nearest = std::min(nearest, s.dist);
		}
		if (nearest > NEAR_TILES) {
			return -1;
		}
		const auto better = [&](const SpawnCand &a, const SpawnCand &b) {
			if (a.fitsTeam != b.fitsTeam) {
				return a.fitsTeam;
			}
			if (a.fitsTank != b.fitsTank) {
				return a.fitsTank;
			}
			const bool la = a.levelMin <= tankLevel;
			const bool lb = b.levelMin <= tankLevel;
			if (la != lb) {
				return la;
			}
			if (a.levelMin != b.levelMin) {
				return la ? a.levelMin > b.levelMin : a.levelMin < b.levelMin;
			}
			return a.dist != b.dist ? a.dist < b.dist : a.scriptId < b.scriptId;
		};
		int32_t best = -1;
		for (size_t i = 0; i < c.size(); i++) {
			if (c[i].dist > NEAR_TILES || c[i].dist > nearest + SAME_PLACE_SLACK) {
				continue;
			}
			if (best < 0 || better(c[i], c[best])) {
				best = static_cast<int32_t>(i);
			}
		}
		return best;
	}

	// How many monsters the tank gathers before the team fights: the player's number, else the hunt's own, else the
	// server's default. 0 = no gathering, attack at once (a 1 means that too).
	inline uint8_t packWanted(int32_t asked, int32_t authored, int32_t fallback, int32_t cap) {
		const int32_t n = asked > 0 ? asked : (authored > 0 ? authored : fallback);
		return n <= 1 ? 0 : static_cast<uint8_t>(std::min(n, std::max(1, cap)));
	}

	enum class Cmd : uint8_t { STATUS, STOP, AUTO, NAME };
	struct Args {
		Cmd cmd = Cmd::STATUS;
		std::string name; // lower case
		int32_t pack = 0; // 0 = not given
	};
	// "" | "stop" | "auto [n]" | "<part of a hunt's name> [n]"
	inline Args parseArgs(std::string s) {
		std::transform(s.begin(), s.end(), s.begin(), [](unsigned char ch) { return static_cast<char>(std::tolower(ch)); });
		const auto trim = [](std::string &t) {
			while (!t.empty() && t.back() == ' ') {
				t.pop_back();
			}
			t.erase(0, std::min(t.find_first_not_of(' '), t.size()));
		};
		trim(s);
		Args a;
		if (s.empty() || s == "status") {
			return a;
		}
		if (s == "stop" || s == "off" || s == "end") {
			a.cmd = Cmd::STOP;
			return a;
		}
		const size_t sp = s.find_last_of(' ');
		const std::string last = sp == std::string::npos ? std::string() : s.substr(sp + 1);
		// Two digits at most: a hunt may have a longer number in its name.
		if (!last.empty() && last.size() <= 2 && std::all_of(last.begin(), last.end(), [](unsigned char ch) { return std::isdigit(ch) != 0; })) {
			a.pack = std::atoi(last.c_str());
			s.erase(sp);
			trim(s);
		}
		if (s == "auto" || s == "start" || s == "here") {
			a.cmd = Cmd::AUTO;
			return a;
		}
		a.cmd = Cmd::NAME;
		a.name = s;
		return a;
	}

	// The tank goes on by itself, the player catches up: it waits only when the player is more than this far away.
	inline constexpr int32_t PLAYER_WAIT_TILES = 9;
	// On another floor the tank first makes room at the stairs, then stays near them.
	inline constexpr int32_t STAIRS_WAIT_TILES = 4;
	inline constexpr int32_t STAIRS_ROOM_TILES = 2;
	// xy = tiles to the player, dz = floors to the player, sinceLanding = tiles from where the tank came onto this floor.
	inline constexpr bool playerBehind(int32_t xy, int32_t dz, int32_t sinceLanding) {
		if (xy > PLAYER_WAIT_TILES) {
			return true;
		}
		return dz != 0 && sinceLanding >= STAIRS_ROOM_TILES && (xy > STAIRS_WAIT_TILES || dz > 1 || dz < -1);
	}

	// A fight can carry the tank past the limit. Within a few tiles it waits there, farther it comes back until the player is
	// near enough again (two limits, so it does not walk to and fro).
	inline constexpr int32_t COME_BACK_TILES = 12;
	inline constexpr int32_t COME_BACK_MAX = 40; // the player went somewhere else: wait in the spawn
	inline constexpr bool comeBack(int32_t xy, int32_t dz) {
		return dz == 0 && xy > COME_BACK_TILES && xy <= COME_BACK_MAX;
	}

	// The tank stands still while the player is behind (no time limit), or a team mate is (limited: a bot that is stuck must
	// not stop the hunt).
	struct Hold {
		int64_t mateSinceMs = 0; // 0 = nobody behind
		int64_t playerSinceMs = 0;
		bool mateGivenUp = false;
	};
	inline bool holdForTeam(Hold &h, bool playerIsBehind, int32_t farthestMate, int32_t waitDist, int64_t mateMaxMs, int64_t now) {
		if (!playerIsBehind) {
			h.playerSinceMs = 0;
		} else if (h.playerSinceMs == 0) {
			h.playerSinceMs = now;
		}
		if (farthestMate > waitDist) {
			if (h.mateSinceMs == 0) {
				h.mateSinceMs = now;
			}
			if (now - h.mateSinceMs > mateMaxMs) {
				h.mateGivenUp = true;
			}
		} else {
			h.mateSinceMs = 0;
			h.mateGivenUp = false;
		}
		return h.playerSinceMs != 0 || (h.mateSinceMs != 0 && !h.mateGivenUp);
	}
} // namespace botspawn
