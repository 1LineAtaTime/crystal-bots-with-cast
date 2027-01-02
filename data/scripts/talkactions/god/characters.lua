-- Fork only: GM commands for characters, in the game or in the server window.
--   /createchar <account name or e-mail>, <name>[, vocation][, level][, male|female][, town]
--   /renamechar <character>, <new name>
--
-- A new character is the one the website makes: no vocation, level 1, in the first town, and with its first items and
-- the outfit window at the first login. With a vocation it starts at level 8 in Thais. What follows the name may
-- come in any order.

local NAME_LENGTH = { min = 3, max = 29 }
local MAX_LEVEL = 10000
local START_TOWN = { none = 1, vocation = 8 }

-- Looktypes of the website's sample characters, by base vocation. Every woman starts as a citizen there.
local MALE_LOOKS = { [0] = 128, 130, 144, 129, 131, 1824 }
local FEMALE_LOOK = 136

local GENDERS = { female = 0, woman = 0, f = 0, male = 1, man = 1, m = 1 }
local SHORT_VOCATIONS = { ms = "master sorcerer", ed = "elder druid", rp = "royal paladin", ek = "elite knight", em = "exalted monk" }

local function reply(player, text, ...)
	player:sendTextMessage(MESSAGE_EVENT_ADVANCE, select("#", ...) > 0 and string.format(text, ...) or text)
	return true
end

-- All rows of a query as lists of texts.
local function rows(query, ...)
	local found = {}
	local result = db.storeQuery(query)
	if not result then
		return found
	end
	repeat
		local row = {}
		for _, column in ipairs({ ... }) do
			row[column] = Result.getString(result, column)
		end
		found[#found + 1] = row
	until not Result.next(result)
	Result.free(result)
	return found
end

local function split(param)
	local list = {}
	for part in (param .. ","):gmatch("([^,]*),") do
		list[#list + 1] = part:trim()
	end
	return list
end

-- The accounts of the bots: 65000 and the one of the residents.
local function isBotAccount(accountId)
	accountId = tonumber(accountId)
	return BOT_CONFIG ~= nil and accountId == BOT_CONFIG.BOT_ACCOUNT_ID or BotResidents ~= nil and accountId == BotResidents.account
end

-- nil when the name can be used, or why not. ownId: the character that is renamed, which may change its capitals.
local function nameProblem(name, ownId)
	if #name < NAME_LENGTH.min or #name > NAME_LENGTH.max then
		return string.format("A name has %d to %d letters.", NAME_LENGTH.min, NAME_LENGTH.max)
	end
	if not name:match("^%a[%a '%-]*%a$") or name:find("  ", 1, true) then
		return "A name has only the letters A-Z, with single spaces, ' or - between them."
	end
	-- MonsterType(name) writes an error to the log for every name that is no monster.
	if Game.getMonsterTypes()[name:lower()] then
		return string.format("%s is the name of a monster.", name)
	end
	if Npc(name) then
		return string.format("%s is the name of an NPC.", name)
	end
	local taken = rows("SELECT `id`, `name` FROM `players` WHERE `name` = " .. db.escapeString(name), "id", "name")[1]
	if taken and taken.id ~= ownId then
		return string.format("There is a character named %s already.", taken.name)
	end
	return nil
end

-- The account with that name, else the one with that e-mail address. nil and the reason if there is not exactly one.
local function findAccount(text)
	for _, column in ipairs({ "name", "email" }) do
		local found = rows(string.format("SELECT `id`, `name` FROM `accounts` WHERE `%s` = %s", column, db.escapeString(text)), "id", "name")
		if #found > 1 then
			return nil, string.format("%d accounts have the e-mail address %s. Use the account name.", #found, text)
		elseif found[1] then
			return found[1]
		end
	end
	return nil, string.format("There is no account with the name or e-mail address %s.", text)
end

local function findVocation(word)
	if word == "none" or word == "no vocation" or word == "rookie" then
		return Vocation(0)
	end
	word = SHORT_VOCATIONS[word] or word
	for id = 1, 20 do
		local vocation = Vocation(id)
		if vocation and vocation:getName():lower() == word then
			return vocation
		end
	end
	return nil
end

-- What follows the name, in any order. nil and the reason when a word is none of them, or there twice.
local function readOptions(words)
	local options = {}
	for _, word in ipairs(words) do
		if word ~= "" then
			local key, value
			local text = word:lower():gsub("^level%s+", ""):gsub("^lvl%s+", "")
			if text:match("^%d+$") then
				key, value = "level", tonumber(text)
				if value < 1 or value > MAX_LEVEL then
					return nil, string.format("The level is a number from 1 to %d.", MAX_LEVEL)
				end
			elseif GENDERS[text] then
				key, value = "sex", GENDERS[text]
			else
				key, value = "vocation", findVocation(text)
				if not value then
					key, value = "town", Town(word)
				end
			end
			if not value then
				return nil, string.format("%s is no vocation, level, gender or town.", word)
			elseif options[key] then
				return nil, string.format("Two values for the %s.", key == "sex" and "gender" or key)
			end
			options[key] = value
		end
	end
	return options
end

-- The values a character has after gaining its levels: the first eight are without a vocation, as in the game.
local function statsFor(vocation, level)
	local none = Vocation(0)
	local early, later = math.min(level, 8) - 1, math.max(level - 8, 0)
	return {
		health = 150 + early * none:getHealthGain() + later * vocation:getHealthGain(),
		mana = 55 + early * none:getManaGain() + later * vocation:getManaGain(),
		cap = 400 + (early * none:getCapacityGain() + later * vocation:getCapacityGain()) / 100,
		experience = Game.getExperienceForLevel(level),
	}
end

local createCharacter = TalkAction("/createchar")

function createCharacter.onSay(player, words, param)
	logCommand(player, words, param)

	local parts = split(param)
	local accountText, name = table.remove(parts, 1), table.remove(parts, 1)
	if accountText == "" or not name or name == "" then
		return reply(player, "Usage: /createchar <account name or e-mail>, <name>[, vocation][, level][, male|female][, town]")
	end
	local account, problem = findAccount(accountText)
	if not account then
		return reply(player, problem)
	end
	if isBotAccount(account.id) then
		return reply(player, "The account %s belongs to the bots.", account.name)
	end
	name = name:sub(1, 1):upper() .. name:sub(2)
	problem = nameProblem(name)
	if problem then
		return reply(player, problem)
	end
	local options
	options, problem = readOptions(parts)
	if not options then
		return reply(player, problem)
	end

	local vocation = options.vocation or Vocation(0)
	local hasVocation = vocation:getId() ~= 0
	local level = options.level or (hasVocation and 8 or 1)
	local sex = options.sex or 1
	local town = options.town or Town(hasVocation and START_TOWN.vocation or START_TOWN.none)
	if not town then
		return reply(player, "This map has no such town. Name one after the character.")
	end
	local stats = statsFor(vocation, level)
	local look = sex == 0 and FEMALE_LOOK or MALE_LOOKS[vocation:getBaseId()] or MALE_LOOKS[0]
	local worldColumn, worldValue = "", ""
	if BotWorldCol then
		worldColumn, worldValue = BotWorldCol(), BotWorldVal()
	end

	-- Position 0, 0, 0 is the temple of the town, lastlogin 0 the first login: first items and the outfit window.
	if not db.query(string.format(
		"INSERT INTO `players` (`name`, `group_id`, `account_id`, `level`, `vocation`, `health`, `healthmax`, `experience`, "
			.. "`lookbody`, `lookfeet`, `lookhead`, `looklegs`, `looktype`, `mana`, `manamax`, `soul`, `town_id`, `conditions`, `cap`, `sex`%s) "
			.. "VALUES (%s, 1, %s, %d, %d, %d, %d, %.0f, 113, 115, 95, 39, %d, %d, %d, 100, %d, '', %d, %d%s)",
		worldColumn, db.escapeString(name), account.id, level, vocation:getId(), stats.health, stats.health, stats.experience,
		look, stats.mana, stats.mana, town:getId(), stats.cap, sex, worldValue
	)) then
		return reply(player, "The database refused the character. The server log has the reason.")
	end
	return reply(player, "%s is on the account %s now: %s, level %d, %s, %s.", name, account.name,
		hasVocation and vocation:getName() or "no vocation", level, sex == 0 and "female" or "male", town:getName())
end

createCharacter:separator(" ")
createCharacter:setDescription("[Usage]: /createchar <account name or e-mail>, <name>[, vocation][, level][, male|female][, town]")
createCharacter:groupType("god")
createCharacter:register()

local renameCharacter = TalkAction("/renamechar")

function renameCharacter.onSay(player, words, param)
	logCommand(player, words, param)

	local parts = split(param)
	local oldName, newName = parts[1], parts[2]
	if oldName == "" or not newName or newName == "" or #parts > 2 then
		return reply(player, "Usage: /renamechar <character>, <new name>")
	end
	local character = rows("SELECT `id`, `name`, `account_id` FROM `players` WHERE `name` = " .. db.escapeString(oldName), "id", "name", "account_id")[1]
	if not character then
		return reply(player, "There is no character named %s.", oldName)
	end
	if isBotAccount(character.account_id) then
		return reply(player, "%s is a bot. Bots keep their names.", character.name)
	end
	newName = newName:sub(1, 1):upper() .. newName:sub(2)
	if newName == character.name then
		return reply(player, "%s has that name already.", newName)
	end
	local problem = nameProblem(newName, character.id)
	if problem then
		return reply(player, problem)
	end

	local target = Player(character.name)
	if target then
		-- Before the change: whoever renames themselves is logged out by it. This is what the Store does.
		reply(player, "%s is called %s now and was logged out.", character.name, newName)
		target:changeName(newName)
		return true
	end

	if not db.query(string.format("UPDATE `players` SET `name` = %s WHERE `id` = %s", db.escapeString(newName), character.id)) then
		return reply(player, "The database refused the name. The server log has the reason.")
	end
	local former = rows("SELECT `former_name` FROM `player_oldnames` WHERE `player_id` = " .. character.id .. " LIMIT 1", "former_name")[1]
	db.query(string.format("INSERT INTO `player_oldnames` (`player_id`, `former_name`, `name`, `old_name`, `date`) VALUES (%s, %s, %s, %s, %d)",
		character.id, db.escapeString(former and former.former_name or character.name), db.escapeString(newName), db.escapeString(character.name), os.time()))
	kv.scoped("player"):scoped(character.id):remove("namelock")
	return reply(player, "%s is called %s now.", character.name, newName)
end

renameCharacter:separator(" ")
renameCharacter:setDescription("[Usage]: /renamechar <character>, <new name>")
renameCharacter:groupType("god")
renameCharacter:register()
