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

#include "server/network/protocol/protocollogin.hpp"

#include "config/configmanager.hpp"
#include "server/network/message/outputmessage.hpp"
#include "game/scheduling/dispatcher.hpp"
#include "account/account.hpp"
#include "io/iologindata.hpp"
#include "creatures/players/management/ban.hpp"
#include "game/game.hpp"
#include "creatures/players/player.hpp"
#include "creatures/players/bot/bot_engine.hpp"
#include "core.hpp"
#include "enums/account_errors.hpp"
#include "game/worlds/gameworlds.hpp"

void ProtocolLogin::disconnectClient(const std::string &message) const {
	const auto output = OutputMessagePool::getOutputMessage();

	output->addByte(0x0B);
	output->addString(message);
	send(output);

	disconnect();
}

namespace {
	// FORK(cast) #153: who a bot camera can watch. Every registered active bot, awake or
	// hibernated (`bot.active` is set at registerBot and cleared only by unregisterBot, so the
	// list does not flicker with hibernation; selecting a hibernated bot wakes it, see
	// ProtocolGame::botCameraLogin), plus human players broadcasting through OUR /cast, only
	// when allowPlayerCast is on (#163; off by default, humans then use upstream's livestream).
	std::vector<std::string> collectBotCameraCasters() {
		std::vector<std::string> casters;
		if (isBotEngineReady()) {
			for (auto &name : g_botEngine().getActiveBotNames()) {
				casters.push_back(name);
			}
		}
		if (g_configManager().getBoolean(ALLOW_PLAYER_CAST)) {
			for (const auto &[id, p] : g_game().getPlayers()) {
				if (p && !p->isBotPlayer() && p->isCastBroadcasting() && !p->isRemoved()) {
					casters.push_back(p->getName());
				}
			}
		}
		std::sort(casters.begin(), casters.end());
		// The residents of the starter islands come last: the list is cut at 255 names.
		if (isBotEngineReady()) {
			auto residents = g_botEngine().getResidentNames();
			std::sort(residents.begin(), residents.end());
			casters.insert(casters.end(), residents.begin(), residents.end());
		}
		return casters;
	}
}

void ProtocolLogin::sendViewerCharacterList(const std::string &accountDescriptor, const std::string &password, const std::string &motd, const std::vector<std::string> &names) const {
	// Upstream's livestream list format (getLivestreamCharacterList), which upstream keeps current
	// for the 15.x clients. The session key carries the password tail: for "@cast" it is the
	// cast-operator secret, for "@livestream" a livestream password.
	auto output = OutputMessagePool::getOutputMessage();
	output->addByte(0x14);
	output->addString(motd);

	output->addByte(0x28);
	output->addString(fmt::format("{}\n{}", accountDescriptor, password));

	// PORT(crystal): Crystal is multi-world; the casters live on THIS world, so the list carries
	// the current world (id, name, ip, port) the way Crystal's getCharacterList writes it.
	const auto &world = g_game().worlds().getCurrentWorld();
	output->addByte(0x64);
	output->addByte(0x01); // worlds
	output->addByte(world->id);
	output->addString(world->name);
	output->addString(world->ip);
	output->add<uint16_t>(world->port);
	output->addByte(0x00);

	// uint8 count: past 255 the list is truncated (direct name login still works).
	const auto count = static_cast<uint8_t>(std::min<size_t>(std::numeric_limits<uint8_t>::max(), names.size()));
	output->addByte(count);
	for (size_t index = 0; index < count; ++index) {
		output->addByte(world->id);
		output->addString(names[index]);
	}

	output->addByte(0x00);
	output->addByte(0x00);
	output->add<uint32_t>(0x00);

	send(output);
	disconnect();
}

void ProtocolLogin::getCharacterList(const std::string &accountDescriptor, const std::string &password) const {
	// FORK(cast) #153: "@cast" lists the bot camera's casters. PORT(crystal): Crystal has no
	// livestream list, so "@livestream" gets the same bot camera list.
	if (accountDescriptor == "@cast" || accountDescriptor == "@livestream") {
		const auto casters = collectBotCameraCasters();
		g_logger().info("[Cast] Character list: {} broadcasting players found", casters.size());
		sendViewerCharacterList("@cast", password, fmt::format("{}\nCast Viewer - Select a player to watch", g_game().getMotdNum()), casters);
		return;
	}

	Account account(accountDescriptor);
	account.setProtocolCompat(oldProtocol);

	if (oldProtocol && !g_configManager().getBoolean(OLD_PROTOCOL)) {
		disconnectClient(fmt::format("Only protocol version {}.{} is allowed.", CLIENT_VERSION_UPPER, CLIENT_VERSION_LOWER));
		return;
	} else if (!oldProtocol) {
		disconnectClient(fmt::format("Only protocol version {}.{} or outdated 11.00 is allowed.", CLIENT_VERSION_UPPER, CLIENT_VERSION_LOWER));
		return;
	}

	if (account.load() != enumToValue(AccountErrors_t::Ok) || !account.authenticate(password)) {
		std::ostringstream ss;
		ss << (oldProtocol ? "Username" : "Email") << " or password is not correct.";
		disconnectClient(ss.str());
		return;
	}

	auto output = OutputMessagePool::getOutputMessage();
	const std::string &motd = g_configManager().getString(SERVER_MOTD);
	if (!motd.empty()) {
		// Add MOTD
		output->addByte(0x14);

		std::ostringstream ss;
		ss << g_game().getMotdNum() << "\n"
		   << motd;
		output->addString(ss.str());
	}

	// Add session key
	output->addByte(0x28);
	output->addString(accountDescriptor + "\n" + password);

	// Add char list
	auto [players, result] = account.getAccountPlayers();
	if (result != enumToValue(AccountErrors_t::Ok)) {
		g_logger().warn("Account[{}] failed to load players!", account.getID());
	}

	output->addByte(0x64);

	const auto &worlds = g_game().worlds().getWorlds();
	output->addByte(worlds.size()); // number of worlds

	for (const auto &world : worlds) {
		output->addByte(world->id); // world id
		output->addString(world->name);
		output->addString(world->ip);
		output->add<uint16_t>(world->port);
		output->addByte(0); // preview state
	}

	uint8_t size = std::min<size_t>(std::numeric_limits<uint8_t>::max(), players.size());
	output->addByte(size);
	for (const auto &[name, characterInfo] : players) {
		output->addByte(characterInfo.worldId);
		output->addString(name);
	}

	// Get premium days, check is premium and get lastday
	if (g_configManager().getBoolean(FREE_PREMIUM)) {
		output->addByte(0);
		output->addByte(1);
		output->add<uint32_t>(0);
	} else {
		output->addByte(account.getPremiumRemainingDays());
		output->addByte(account.getPremiumLastDay() > getTimeNow());
		output->add<uint32_t>(account.getPremiumLastDay());
	}

	send(output);

	disconnect();
}

void ProtocolLogin::onRecvFirstMessage(NetworkMessage &msg) {
	if (g_game().getGameState() == GAME_STATE_SHUTDOWN) {
		disconnect();
		return;
	}

	msg.skipBytes(2); // client OS

	auto version = msg.get<uint16_t>();

	// Old protocol support
	oldProtocol = version == 1100;

	msg.skipBytes(17);
	/*
	 - Skipped bytes:
	 - 4 bytes: client version (971+)
	 - 12 bytes: dat, spr, pic signatures (4 bytes each)
	 - 1 byte: preview world(971+)
	 */

	if (!Protocol::RSA_decrypt(msg)) {
		g_logger().warn("[ProtocolLogin::onRecvFirstMessage] - RSA Decrypt Failed");
		disconnect();
		return;
	}

	std::array<uint32_t, 4> key = { msg.get<uint32_t>(), msg.get<uint32_t>(), msg.get<uint32_t>(), msg.get<uint32_t>() };
	enableXTEAEncryption();
	setXTEAKey(key.data());

	setChecksumMethod(CHECKSUM_METHOD_ADLER32);

	if (g_game().getGameState() == GAME_STATE_STARTUP) {
		disconnectClient("Gameworld is starting up. Please wait.");
		return;
	}

	if (g_game().getGameState() == GAME_STATE_MAINTAIN) {
		disconnectClient("Gameworld is under maintenance.\nPlease re-connect in a while.");
		return;
	}

	BanInfo banInfo;
	auto curConnection = getConnection();
	if (!curConnection) {
		return;
	}

	if (IOBan::isIpBanned(curConnection->getIP(), banInfo)) {
		if (banInfo.reason.empty()) {
			banInfo.reason = "(none)";
		}

		std::ostringstream ss;
		ss << "Your IP has been banned until " << formatDateShort(banInfo.expiresAt) << " by " << banInfo.bannedBy << ".\n\nReason specified:\n"
		   << banInfo.reason;
		disconnectClient(ss.str());
		return;
	}

	std::string accountDescriptor = msg.getString();
	g_logger().info("[ProtocolLogin] accountDescriptor='{}' len={}", accountDescriptor, accountDescriptor.length());

	// FORK(cast) #153: "@cast" (bot camera list) skips password validation.
	// PORT(crystal): no livestream in Crystal, "@livestream" lists the bot camera too.
	if (accountDescriptor == "@cast" || accountDescriptor == "@livestream") {
		std::string password = msg.getString(); // consume password field
		g_dispatcher().addEvent(
			[self = std::static_pointer_cast<ProtocolLogin>(shared_from_this()), accountDescriptor, password] {
				self->getCharacterList(accountDescriptor, password);
			},
			__FUNCTION__
		);
		return;
	}

	if (accountDescriptor.empty()) {
		std::ostringstream ss;
		ss << "Invalid " << (oldProtocol ? "username" : "email") << ".";
		disconnectClient(ss.str());
		return;
	}

	std::string password = msg.getString();
	if (password.empty()) {
		disconnectClient("Invalid password.");
		return;
	}

	g_dispatcher().addEvent(
		[self = std::static_pointer_cast<ProtocolLogin>(shared_from_this()), accountDescriptor, password] {
			self->getCharacterList(accountDescriptor, password);
		},
		__FUNCTION__
	);
}
