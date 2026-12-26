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

#include "server/server_console.hpp"

#include "config/configmanager.hpp"
#include "creatures/players/player.hpp"
#include "enums/account_group_type.hpp"
#include "enums/account_type.hpp"
#include "game/game.hpp"
#include "game/scheduling/dispatcher.hpp"
#include "lib/di/container.hpp"
#include "lib/logging/bot_log.hpp"
#include "lib/logging/console_terminal.hpp"
#include "lua/creature/talkaction.hpp"
#include "utils/tools.hpp"

#include <spdlog/spdlog.h>

#include <charconv>
#include <deque>

#ifndef _WIN32
	#include <poll.h>
	#include <unistd.h>
#endif

namespace {
	constexpr uint32_t DRAIN_INTERVAL_MS = 200;
	constexpr size_t MAX_LINE_LENGTH = 1024;
	constexpr size_t MAX_WAITING_LINES = 1000;

	// Answers printed so far: tells whether a command said anything. Dispatcher thread only.
	uint64_t s_printed = 0;

	// What the reader thread shares with the server. The thread blocks on the terminal and cannot be stopped,
	// so it outlives the server's objects while the process exits: it may only touch this, which is never freed.
	struct Input {
		std::mutex mutex;
		std::deque<std::string> lines;
		std::atomic<bool> reading { false };

		void push(std::string line) {
			std::scoped_lock lock(mutex);
			if (lines.size() < MAX_WAITING_LINES) {
				lines.emplace_back(std::move(line));
			}
		}
	};

	Input &input() {
		static auto* shared = new Input();
		return *shared;
	}

	// Cuts what was read into lines.
	class LineBuffer {
	public:
		explicit LineBuffer(Input &target) :
			m_target(target) { }

		void add(std::string_view text) {
			for (const char c : text) {
				if (c == '\n' || c == '\r') {
					flush();
				} else if (m_line.size() < MAX_LINE_LENGTH) {
					m_line.push_back(c);
				}
			}
		}

		void flush() {
			if (!m_line.empty()) {
				m_target.push(std::move(m_line));
				m_line = {};
			}
		}

	private:
		Input &m_target;
		std::string m_line;
	};

#ifdef _WIN32
	bool isTerminal() {
		DWORD mode = 0;
		return GetConsoleMode(GetStdHandle(STD_INPUT_HANDLE), &mode) != 0;
	}

	// Ends on the end of the input or any error. The server itself never depends on it.
	void readInput(Input &target) {
		const HANDLE handle = GetStdHandle(STD_INPUT_HANDLE);
		LineBuffer buffer(target);
		if (isTerminal()) {
			std::array<wchar_t, 512> wide {};
			std::array<char, 2048> narrow {};
			DWORD count = 0;
			while (ReadConsoleW(handle, wide.data(), static_cast<DWORD>(wide.size()), &count, nullptr)) {
				if (count == 0) {
					break; // Ctrl+C: the server is shutting down
				}
				// Names and texts are Windows-1252 in the server, as the client sends them.
				const int size = WideCharToMultiByte(1252, 0, wide.data(), static_cast<int>(count), narrow.data(), static_cast<int>(narrow.size()), nullptr, nullptr);
				buffer.add({ narrow.data(), static_cast<size_t>(std::max(size, 0)) });
			}
		} else {
			std::array<char, 1024> bytes {};
			DWORD count = 0;
			while (ReadFile(handle, bytes.data(), static_cast<DWORD>(bytes.size()), &count, nullptr) && count > 0) {
				buffer.add({ bytes.data(), count });
			}
		}
		buffer.flush();
	}
#else
	bool isTerminal() {
		return isatty(STDIN_FILENO) != 0;
	}

	// Ends on the end of the input or any error. The server itself never depends on it.
	void readInput(Input &target) {
		const bool terminal = isTerminal();
		LineBuffer buffer(target);
		std::array<char, 1024> bytes {};
		while (true) {
			// Started with "&": reading would stop the whole server until it is back in the foreground.
			if (terminal && tcgetpgrp(STDIN_FILENO) != getpgrp()) {
				std::this_thread::sleep_for(std::chrono::milliseconds(500));
				continue;
			}
			pollfd waiting { STDIN_FILENO, POLLIN, 0 };
			const int ready = poll(&waiting, 1, 500);
			if (ready == 0 || (ready < 0 && errno == EINTR)) {
				continue;
			}
			if (ready < 0) {
				break;
			}
			const ssize_t count = read(STDIN_FILENO, bytes.data(), bytes.size());
			if (count < 0 && errno == EINTR) {
				continue;
			}
			if (count <= 0) {
				break;
			}
			buffer.add({ bytes.data(), static_cast<size_t>(count) });
		}
		buffer.flush();
	}
#endif

	std::string firstWord(const std::string &line) {
		return line.substr(0, line.find_first_of(" \t"));
	}

	std::shared_ptr<TalkAction> findTalkAction(const std::string &word) {
		for (const auto &[words, talkAction] : g_talkActions().getTalkActionsMap()) {
			for (auto candidate : explodeString(words, ",")) {
				trimString(candidate);
				if (candidate == word) {
					return talkAction;
				}
			}
		}
		return nullptr;
	}

	// The admin the commands see: a real Player with every right, in no world, on no account.
	std::shared_ptr<Player> makeAdmin() {
		const auto admin = std::make_shared<Player>(nullptr);
		admin->setName("Console");
		admin->setGroup(g_game().groups.getGroup(GROUP_TYPE_GOD));
		admin->setAccount(0);
		admin->getAccount()->setAccountType(ACCOUNT_TYPE_GOD);
		admin->setRemoved(); // nothing can teleport or place it
		admin->setServerConsole();
		return admin;
	}
}

ServerConsole &ServerConsole::getInstance() {
	return inject<ServerConsole>();
}

bool ServerConsole::isReading() {
	return input().reading.load();
}

void ServerConsole::print(const std::string &text) {
	++s_printed;
	static spdlog::logger* logger = LogWithSpdLog::makeUnfilteredLogger(LogWithSpdLog::CONSOLE_LOGGER);
	std::istringstream lines(text);
	std::string line;
	while (std::getline(lines, line)) {
		if (!line.empty() && line.back() == '\r') {
			line.pop_back();
		}
		if (logger) {
			logger->info("[Console] {}", line);
		} else {
			g_logger().info("[Console] {}", line);
		}
	}
}

void ServerConsole::start() {
	const auto mode = asLowerCaseString(g_configManager().getString(CONSOLE_COMMANDS));
	if (mode != "on" && mode != "off" && mode != "auto") {
		g_logger().warn("[Console] consoleCommands = \"{}\" is unknown (use auto, on or off), using auto", mode);
	}
	if (mode == "off" || (mode != "on" && !isTerminal()) || input().reading.exchange(true)) {
		return;
	}

	if (auto &terminal = ConsoleTerminal::getInstance(); terminal.open()) {
		terminal.readCommands([&target = input()](const std::u32string &text) {
			// Names and texts are Latin-1 in the server, as the client sends them.
			std::string line;
			for (const char32_t c : text) {
				line += c < 0x100 ? static_cast<char>(c) : '?';
			}
			target.push(std::move(line));
		});
	} else {
		std::thread([&target = input()] {
			readInput(target);
			target.reading.store(false);
		}).detach();
	}

	g_dispatcher().cycleEvent(
		DRAIN_INTERVAL_MS, [this] {
			std::deque<std::string> lines;
			{
				std::scoped_lock lock(input().mutex);
				lines.swap(input().lines);
			}
			for (const auto &line : lines) {
				execute(line);
			}
		},
		"ServerConsole::drain"
	);
	print("Commands can be typed here. \"help\" lists them.");
}

void ServerConsole::execute(const std::string &text) {
	std::string line = text;
	trimString(line);
	if (line.empty()) {
		return;
	}

	print("> " + line);
	const auto word = asLowerCaseString(firstWord(line));
	auto args = explodeString(line, " ");
	std::erase_if(args, [](const std::string &arg) { return arg.empty(); });
	args.erase(args.begin());

	if (word == "help" || word == "?") {
		help(args.empty() ? "" : args.front());
	} else if (word == "online") {
		online();
	} else if (word == "shutdown") {
		shutdown(args);
	} else if (word == "log") {
		log(args);
	} else {
		runTalkAction(line);
	}
}

bool ServerConsole::Command::works(const std::string &param) const {
	const auto count = [](const std::string &text) {
		return text.find_first_not_of(" ,") == std::string::npos ? 0 : static_cast<int>(std::ranges::count(text, ',')) + 1;
	};

	if (byFirstArgument.empty()) {
		return minArguments != NEVER && count(param) >= minArguments;
	}

	const auto lowered = asLowerCaseString(param);
	const auto firstEnd = std::min(lowered.find_first_of(" ,"), lowered.size());
	const auto restStart = std::min(lowered.find_first_not_of(" ,", firstEnd), lowered.size());
	const auto secondEnd = std::min(lowered.find_first_of(" ,", restStart), lowered.size());
	const auto first = lowered.substr(0, firstEnd);
	auto it = byFirstArgument.find(first + " " + lowered.substr(restStart, secondEnd - restStart));
	if (it == byFirstArgument.end()) {
		it = byFirstArgument.find(first);
	}
	if (it == byFirstArgument.end()) {
		it = byFirstArgument.find("*");
	}
	if (it == byFirstArgument.end()) {
		return true;
	}
	return it->second != NEVER && 1 + count(lowered.substr(restStart)) >= it->second;
}

void ServerConsole::setCommands(Commands &&commands) {
	m_commands = std::move(commands);
}

void ServerConsole::runTalkAction(const std::string &line) {
	// "save", "Save" and "/save" are the same.
	const auto typed = asLowerCaseString(firstWord(line));
	std::string prefix;
	auto talkAction = findTalkAction(typed);
	for (const std::string candidate : { "/", "!" }) {
		if (!talkAction) {
			talkAction = findTalkAction(candidate + typed);
			prefix = talkAction ? candidate : "";
		}
	}
	if (!talkAction) {
		print(fmt::format("There is no command \"{}\". \"help\" lists them.", typed));
		return;
	}

	const auto word = prefix + typed;
	const auto it = m_commands.find(word);
	if (it == m_commands.end()) {
		print(fmt::format("{} is not in data/scripts/lib/console_commands.lua yet, so it only works in the game.", word));
		return;
	}
	auto param = line.substr(typed.size());
	trimString(param);
	if (!it->second.works(param)) {
		print(fmt::format("{} needs a character in the game.", param.empty() ? word : word + " " + param));
		return;
	}

	const auto channel = static_cast<uint16_t>(std::max(talkAction->getChannel(), 0));
	const auto printedBefore = s_printed;
	const auto result = g_talkActions().checkPlayerCanSayTalkAction(makeAdmin(), TALKTYPE_SAY, word + line.substr(typed.size()), channel);
	if (s_printed == printedBefore) {
		print(result == TALKACTION_BREAK ? "Done." : fmt::format("{} gave no answer. Check what you typed, and the log for errors.", word));
	}
}

void ServerConsole::help(const std::string &word) const {
	if (!word.empty()) {
		for (const std::string prefix : { "", "/", "!" }) {
			if (const auto talkAction = findTalkAction(prefix + word)) {
				const auto it = m_commands.find(prefix + word);
				const auto &description = talkAction->getDescription();
				print(fmt::format("{}{}{}", prefix + word, description.empty() ? "" : ": " + description, it == m_commands.end() || it->second.minArguments == Command::NEVER ? " (needs a character in the game)" : ""));
				return;
			}
		}
		print(fmt::format("There is no command \"{}\".", word));
		return;
	}

	std::vector<std::string> words;
	for (const auto &[command, rule] : m_commands) {
		if (rule.minArguments != Command::NEVER && findTalkAction(command)) {
			words.emplace_back(command);
		}
	}
	std::ranges::sort(words);
	print("help [command], online, shutdown [minutes|cancel], log bots [trace|debug|info|warning|error|off]");
	print("GM commands, with or without the slash:");
	std::string row;
	for (const auto &command : words) {
		if (row.size() + command.size() > 100) {
			print(row);
			row.clear();
		}
		row += (row.empty() ? "  " : " ") + command;
	}
	print(row);
	print("The others need a character in the game.");
}

void ServerConsole::online() const {
	std::vector<std::string> names;
	size_t bots = 0;
	for (const auto &[id, player] : g_game().getPlayers()) {
		if (player->isBotPlayer()) {
			++bots;
		} else {
			names.emplace_back(fmt::format("{} (level {})", player->getName(), player->getLevel()));
		}
	}
	std::ranges::sort(names);
	print(fmt::format("{} player{} in the game{}{}. Bots awake: {}.", names.size(), names.size() == 1 ? "" : "s", names.empty() ? "" : ": ", fmt::join(names, ", "), bots));
}

void ServerConsole::log(const std::vector<std::string> &args) const {
	if (args.empty() || asLowerCaseString(args.front()) != "bots") {
		print("log bots [trace|debug|info|warning|error|off]");
		return;
	}
	if (args.size() > 1 && !botlog::setLevel(args[1])) {
		print(fmt::format("\"{}\" is not a level: trace, debug, info, warning, error, off.", args[1]));
		return;
	}
	print(fmt::format("Bot messages: {}{}", botlog::getLevel(), args.size() > 1 ? " until the next restart or /reload config (playerbotsLogLevel)" : ""));
}

void ServerConsole::shutdown(const std::vector<std::string> &args) {
	const auto argument = args.empty() ? std::string("0") : asLowerCaseString(args.front());
	const bool planned = m_shutdownEvent != 0;
	if (argument == "cancel") {
		if (planned) {
			g_dispatcher().stopEvent(m_shutdownEvent);
			m_shutdownEvent = 0;
			g_game().broadcastMessage("The server shutdown was cancelled.", MESSAGE_GAME_HIGHLIGHT);
		}
		print(planned ? "Shutdown cancelled." : "No shutdown is planned.");
		return;
	}

	uint32_t minutes = 0;
	const auto [end, error] = std::from_chars(argument.data(), argument.data() + argument.size(), minutes);
	if (error != std::errc() || end != argument.data() + argument.size() || minutes > 24 * 60) {
		print("shutdown [minutes|cancel], at most 1440 minutes");
		return;
	}
	if (planned) {
		g_dispatcher().stopEvent(m_shutdownEvent);
		m_shutdownEvent = 0;
	}
	print(minutes == 0 ? "Saving and shutting down." : fmt::format("Shutdown in {} minute{}. \"shutdown cancel\" stops it.", minutes, minutes == 1 ? "" : "s"));
	shutdownStep(minutes);
}

void ServerConsole::shutdownStep(uint32_t minutesLeft) {
	m_shutdownEvent = 0;
	if (minutesLeft == 0) {
		g_game().setGameState(GAME_STATE_SHUTDOWN);
		return;
	}

	// Tell the players at the start, then at 60, 30, 15, 10, 5, 3, 2 and 1 minutes.
	static constexpr std::array<uint32_t, 9> MARKS { 60, 30, 15, 10, 5, 3, 2, 1, 0 };
	g_game().broadcastMessage(fmt::format("The server shuts down in {} minute{}. Please log out in a safe place.", minutesLeft, minutesLeft == 1 ? "" : "s"), MESSAGE_GAME_HIGHLIGHT);
	const auto next = *std::ranges::find_if(MARKS, [minutesLeft](uint32_t mark) { return mark < minutesLeft; });
	m_shutdownEvent = g_dispatcher().scheduleEvent((minutesLeft - next) * 60 * 1000, [this, next] { shutdownStep(next); }, "ServerConsole::shutdownStep");
}
