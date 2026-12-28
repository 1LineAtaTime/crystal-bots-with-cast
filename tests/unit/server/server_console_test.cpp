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

#include "server/server_console.hpp"

using namespace boost::ut;

suite<"server_console"> serverConsoleTest = [] {
	using Command = ServerConsole::Command;

	test("a number counts the arguments") = [] {
		expect(Command { 0, {} }.works(""));
		expect(not Command { Command::NEVER, {} }.works("Someone"));

		const Command named { 1, {} };
		expect(not named.works(""));
		expect(not named.works(" , "));
		expect(named.works("Someone"));

		const Command third { 3, {} };
		expect(not third.works("99999,1"));
		expect(third.works("99999, 1, Someone"));
	};

	test("a table goes by the first word") = [] {
		const Command command { 0, { { "goto", Command::NEVER }, { "points", 2 } } };
		expect(not command.works("goto,somewhere"));
		expect(not command.works("GOTO somewhere"));
		expect(not command.works("points"));
		expect(command.works("points,Someone"));
		expect(command.works("list"));
		expect(command.works(""));
	};

	test("a star is every other word") = [] {
		const Command command { 0, { { "list", 0 }, { "*", Command::NEVER } } };
		expect(command.works("list darashia"));
		expect(not command.works("17"));
		expect(not command.works(""));
	};

	test("two words win over one") = [] {
		const Command command { 0, { { "reset", 0 }, { "reset bewitched", Command::NEVER } } };
		expect(not command.works("reset bewitched"));
		expect(command.works("reset undead_jester"));
	};

	test("arguments in brackets can be left out") = [] {
		const auto needed = [](const std::string &arguments) {
			return ServerConsole::HelpEntry { "/word", arguments, "" }.neededArguments();
		};
		expect(needed("") == 0_i);
		expect(needed("[minutes]") == 0_i);
		expect(needed("<player>") == 1_i);
		expect(needed("<player>, <amount>, [reason]") == 2_i);
		expect(needed("list|points[,player]|shop,<player>") == 1_i);
		expect(needed("<hour>[:minute]") == 1_i);
	};

	test("similar words") = [] {
		const std::vector<std::string> words { "/botspawn", "/botvotes", "/cavebot", "/kick", "help" };
		using Words = std::vector<std::string>;
		expect(ServerConsole::similarWords("/botsvotes", words) == Words { "/botvotes" });
		expect(ServerConsole::similarWords("bot", words) == Words { "/botspawn", "/botvotes", "/cavebot" });
		expect(ServerConsole::similarWords("kcik", words) == Words { "/kick" });
		expect(ServerConsole::similarWords("/x", words).empty());
		expect(ServerConsole::similarWords("something", words).empty());
	};
};
