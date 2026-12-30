/**
 * Canary - A free and open-source MMORPG server emulator
 * Copyright (C) 2019-present OpenTibiaBR <opentibiabr@outlook.com>
 * License: https://github.com/opentibiabr/canary/blob/main/LICENSE
 */

// How sharp the bots of an event or a boss raid are. At 100 they use every turn. At 80 they let one turn in five
// pass, as a player does who is a little slow. A turn is an attack spell, a rune or a support spell. No game headers:
// no game headers needed.

#pragma once

#include <algorithm>
#include <cctype>
#include <cstdint>
#include <cstdlib>
#include <map>
#include <string>
#include <vector>

namespace botefficiency {
	inline constexpr int32_t FULL = 100;
	inline constexpr int32_t LEAST = 10; // below that nothing would ever get done
	inline constexpr int32_t SKIPS_MAX = 20;

	inline constexpr int32_t clamp(int64_t pct) {
		return static_cast<int32_t>(std::clamp<int64_t>(pct, LEAST, FULL));
	}

	/** How many turns in a row pass unused before the next one. `roll` gives 1..100 and is not asked at 100 %. */
	template <class Roll>
	int32_t skipped(int32_t pct, Roll &&roll) {
		int32_t n = 0;
		while (pct < FULL && n < SKIPS_MAX && roll() > pct) {
			++n;
		}
		return n;
	}

	/** "cake=80, halloween=100" -> { cake: 80, halloween: 100 }. What cannot be read goes to `bad`. */
	inline std::map<std::string, int32_t> parse(const std::string &text, std::vector<std::string> &bad) {
		std::map<std::string, int32_t> out;
		size_t at = 0;
		while (at <= text.size()) {
			const size_t end = std::min(text.find(',', at), text.size());
			std::string entry;
			for (const char c : text.substr(at, end - at)) {
				if (!std::isspace(static_cast<unsigned char>(c))) {
					entry += static_cast<char>(std::tolower(static_cast<unsigned char>(c)));
				}
			}
			at = end + 1;
			if (entry.empty()) {
				continue;
			}
			const size_t eq = entry.find('=');
			const std::string number = eq == std::string::npos ? "" : entry.substr(eq + 1);
			if (eq == 0 || number.empty() || number.size() > 6 || number.find_first_not_of("0123456789") != std::string::npos) {
				bad.push_back(entry);
				continue;
			}
			out[entry.substr(0, eq)] = clamp(std::strtol(number.c_str(), nullptr, 10));
		}
		return out;
	}
}
