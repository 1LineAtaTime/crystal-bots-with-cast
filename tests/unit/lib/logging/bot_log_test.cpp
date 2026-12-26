////////////////////////////////////////////////////////////////////////
// Crystal Server - an opensource roleplaying game
////////////////////////////////////////////////////////////////////////
// This program is free software: you can redistribute it and/or modify
// it under the terms of the GNU General Public License as published by
// the Free Software Foundation, either version 3 of the License, or
// (at your option) any later version.
//
// This program is distributed in the hope that it will be useful,
// but WITHOUT ANY WARRANTY; without even the implied warranty of
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
////////////////////////////////////////////////////////////////////////

#include <boost/ut.hpp>

#include "lib/logging/bot_log.hpp"
#include "utils/tools.hpp"
#include "injection_fixture.hpp"

using namespace boost::ut;

suite<"bot_log"> botLogTest = [] {
	InjectionFixture injectionFixture {};

	const auto start = [&injectionFixture](const std::string &level) -> InMemoryLogger & {
		botlog::setLevel(level);
		botlog::setBotsLoaded(false);
		return injectionFixture.logger();
	};

	test("info hides what one bot does") = [&start] {
		auto &logger = start("info");
		botlog::debug("bot {} walks", 1);
		botlog::info("{} bots loaded", 500);
		botlog::warn("file {} is missing", "x");

		expect(eq(logger.logCount(), size_t { 2 }));
		expect(logger.hasLogEntry("info", "500 bots loaded"));
		expect(logger.hasLogEntry("warning", "file x is missing"));
	};

	test("debug shows it in every build") = [&start] {
		auto &logger = start("debug");
		botlog::debug("bot {} walks", 1);

		expect(eq(botlog::getLevel(), std::string("debug")));
		expect(eq(logger.logCount(), size_t { 1 }));
	};

	test("off hides errors too") = [&start] {
		auto &logger = start("off");
		botlog::error("broken");

		expect(eq(logger.logCount(), size_t { 0 }));
	};

	test("an unknown name keeps the level") = [&start] {
		start("Debug");
		expect(not botlog::setLevel("chatty"));
		expect(not botlog::setLevel(""));
		expect(eq(botlog::getLevel(), std::string("debug")));

		expect(botlog::setLevel("warn"));
		expect(eq(botlog::getLevel(), std::string("warning")));
	};

	test("slow warns only when noticeable, and not while the bots load") = [&start] {
		auto &logger = start("info");
		botlog::slow(900, "during the start");
		expect(eq(logger.logCount(), size_t { 0 }));

		botlog::setBotsLoaded(true);
		botlog::slow(botlog::kSlowWarnMs - 1, "short");
		expect(eq(logger.logCount(), size_t { 0 }));

		botlog::slow(botlog::kSlowWarnMs, "long");
		expect(logger.hasLogEntry("warning", "long"));
		start("info");
	};
};
