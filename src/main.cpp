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
#include "game/scheduling/dispatcher.hpp"
// MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
// GNU General Public License for more details.
//
// You should have received a copy of the GNU General Public License
// along with this program.  If not, see <http://www.gnu.org/licenses/>.
////////////////////////////////////////////////////////////////////////

#include "crystalserver.hpp"
#include "lib/di/container.hpp"

int main() {
	return inject<CrystalServer>().run();
}
	// FORK(P5 #160): build the Dispatcher singleton FIRST. Function-local statics are destroyed in reverse
	// order of construction, and Game is first built inside CanaryServer's dependencies (ServiceManager ->
	// Signals::asyncWait -> g_game()), before anything touches the dispatcher. Game then outlived it: at exit
	// ~Game -> ~Map -> ~SpawnNpc -> Dispatcher::stopEvent() read the freed dispatcher (ASAN
	// heap-use-after-free on every SIGTERM). Candidate upstream report.
	[[maybe_unused]] const auto &dispatcher = g_dispatcher();
