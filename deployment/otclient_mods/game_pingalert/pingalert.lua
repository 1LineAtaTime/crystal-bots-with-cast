-- game_pingalert: alert when ping > config.thresholdHigh, re-arm when ping < config.thresholdLow.
-- Channels (each independently toggleable): sound, banner, taskbar flash, toast,
-- bring-to-front (only if unfocused), and a /lagmark chat marker.
--
-- Runtime config from the in-client terminal (Ctrl+T):
--   modules.game_pingalert.status()                  -- print current settings
--   modules.game_pingalert.set('sound', false)       -- disable a channel
--   modules.game_pingalert.set('thresholdHigh', 150) -- change a number
--   modules.game_pingalert.test()                    -- fire everything once

-- Edit these values for persistent (across-restart) defaults.
local config = {
    -- channel toggles
    sound        = false,
    banner       = false,
    flash        = false,
    toast        = false,
    bringToFront = false,
    chatMark     = true,

    -- thresholds & timing (all in ms)
    thresholdHigh = 150,
    thresholdLow  = 100,
    cooldownMs    = 5000,
    loginGraceMs  = 10000,
}

local BANNER_MS         = 2500
local BANNER_FLASHES    = 3
local FLASH_COUNT       = 6        -- taskbar blinks
local NPC_DIALOGUE_TTL  = 30000    -- ms since last NpcFrom message that we still count as "in dialogue"
local SOUND_PATHS = {              -- first one that exists wins
    '/game_pingalert/sounds/alert',
    '/game_bot/sounds/alarm',
    '/game_bot/sounds/Private_Message',
}

local armed = true
local lastFiredAt = 0
local loginAt = 0
local lastNpcMessageAt = -math.huge
local banner
local flashScript
local toastScript
local bringScript
local hideScript    -- hide.vbs wrapper that launches PowerShell invisibly

local function resolveScript(name)
    local ok, p = pcall(g_resources.getRealPath, '/game_pingalert/' .. name)
    if ok and p and p ~= '' then return p end
    return nil
end

local function pickSound()
    for _, s in ipairs(SOUND_PATHS) do
        if g_resources.fileExists(s .. '.ogg') then return s end
    end
    return nil
end

local function playSound()
    local s = pickSound()
    if s then g_sounds.play(s, 0, 1.0) end
end

local function destroyBanner()
    if banner and not banner:isDestroyed() then banner:destroy() end
    banner = nil
end

local function showBanner(ping)
    destroyBanner()
    banner = g_ui.createWidget('UIWidget', rootWidget)
    banner:setBackgroundColor('#cc0000dd')
    banner:setColor('#ffffff')
    banner:setTextAlign(AlignCenter)
    banner:setFont('verdana-11px-rounded')
    banner:setText(string.format('  LAG SPIKE — %d ms  ', ping))
    banner:setHeight(28)
    banner:addAnchor(AnchorTop, 'parent', AnchorTop)
    banner:addAnchor(AnchorLeft, 'parent', AnchorLeft)
    banner:addAnchor(AnchorRight, 'parent', AnchorRight)
    banner:setMarginTop(60)
    banner:raise()

    local remaining = BANNER_FLASHES * 2
    local function tick()
        if not banner or banner:isDestroyed() then return end
        banner:setVisible(not banner:isVisible())
        remaining = remaining - 1
        if remaining > 0 then scheduleEvent(tick, 150) end
    end
    scheduleEvent(tick, 150)
    scheduleEvent(destroyBanner, BANNER_MS)
end

local function spawnPS(scriptPath, args)
    if not scriptPath then return end
    if hideScript then
        -- Invisible launch: wscript (no console) -> hide.vbs -> PowerShell with SW_HIDE.
        local full = { hideScript, scriptPath }
        for _, a in ipairs(args or {}) do table.insert(full, a) end
        g_platform.spawnProcess('wscript.exe', full)
    else
        -- Fallback if hide.vbs is missing: direct PowerShell. Will briefly flash
        -- a console window because OTClient's spawnProcess uses SW_SHOWNORMAL.
        local full = { '-NoProfile', '-ExecutionPolicy', 'Bypass', '-WindowStyle', 'Hidden', '-File', scriptPath }
        for _, a in ipairs(args or {}) do table.insert(full, a) end
        g_platform.spawnProcess('powershell.exe', full)
    end
end

local function flashTaskbar()
    local pid = g_platform.getProcessId()
    spawnPS(flashScript, { '-TargetPid', tostring(pid), '-Count', tostring(FLASH_COUNT) })
end

local function showToast(ping)
    spawnPS(toastScript, {
        '-Title',   'OTClient — Lag Alert',
        '-Message', string.format('[%s] Ping: %d ms (threshold %d)', os.date('%H:%M:%S'), ping, config.thresholdHigh),
    })
end

local function bringToFront()
    local pid = g_platform.getProcessId()
    spawnPS(bringScript, { '-TargetPid', tostring(pid) })
end

local function npcDialogueActive()
    return (g_clock.millis() - lastNpcMessageAt) < NPC_DIALOGUE_TTL
end

-- Send "/lagmark" so it appears in chat as a visual bookmark.
-- Priority: Cast Chat tab (visible to cast viewers) -> NPCs tab (only during
-- active dialogue, local-only) -> g_game.talk Default Say (broadcasts to
-- nearby players).
local function chatMark()
    if not g_game.isOnline() then return end

    local cc = modules.game_console
    if cc and cc.getTab then
        local castTab = cc.getTab('Cast Chat')
        if castTab then
            cc.sendMessage('/lagmark', castTab)
            return
        end
        local npcTab = cc.getTab('NPCs')
        if npcTab and npcDialogueActive() then
            cc.sendMessage('/lagmark', npcTab)
            return
        end
    end

    -- Fallback: local Say (talkChannel with MessageMode.Say, channel 0).
    g_game.talk('/lagmark')
end

local function fireAlert(ping)
    if config.sound  then playSound() end
    if config.banner then showBanner(ping) end
    if config.flash  then flashTaskbar() end
    if config.toast  then showToast(ping) end
    if config.bringToFront and g_window and g_window.hasFocus and not g_window.hasFocus() then
        bringToFront()
    end
    if config.chatMark then chatMark() end
end

local function onPingBack(ping)
    local now = g_clock.millis()
    if not g_game.isOnline() then return end
    if (now - loginAt) < config.loginGraceMs then return end
    if armed and ping >= config.thresholdHigh and (now - lastFiredAt) >= config.cooldownMs then
        armed = false
        lastFiredAt = now
        fireAlert(ping)
    elseif not armed and ping <= config.thresholdLow then
        armed = true
    end
end

local function onGameStart()
    loginAt = g_clock.millis()
    armed = true
    lastFiredAt = 0
    lastNpcMessageAt = -math.huge
end

local function onTalk(name, level, mode, text, channelId, pos)
    if mode == MessageModes.NpcFrom then
        lastNpcMessageAt = g_clock.millis()
    end
end

-- ---------- Public (terminal-callable) ----------

-- modules.game_pingalert.test()        -> fires everything, ignores guards
-- modules.game_pingalert.test(75)      -> same, with a custom ping value
function test(ping)
    fireAlert(ping or (config.thresholdHigh + 25))
end

local function configKeysSorted()
    local keys = {}
    for k in pairs(config) do table.insert(keys, k) end
    table.sort(keys)
    return keys
end

-- modules.game_pingalert.status()
function status()
    print('[pingalert] current config:')
    for _, k in ipairs(configKeysSorted()) do
        print(string.format('  %-14s = %s', k, tostring(config[k])))
    end
    print(string.format('  (armed=%s, npcDialogueActive=%s)', tostring(armed), tostring(npcDialogueActive())))
end

-- modules.game_pingalert.set('sound', false)
-- modules.game_pingalert.set('thresholdHigh', 150)
function set(key, value)
    if config[key] == nil then
        print('[pingalert] unknown key: ' .. tostring(key))
        print('[pingalert] valid keys: ' .. table.concat(configKeysSorted(), ', '))
        return
    end
    local old = config[key]
    config[key] = value
    print(string.format('[pingalert] %s: %s -> %s', key, tostring(old), tostring(value)))
end

-- modules.game_pingalert.setAll{ sound = false, thresholdHigh = 100 }
function setAll(t)
    if type(t) ~= 'table' then
        print('[pingalert] setAll expects a table, e.g. setAll{sound=false}')
        return
    end
    for k, v in pairs(t) do set(k, v) end
end

-- ---------- Lifecycle ----------

function init()
    flashScript = resolveScript('flash.ps1')
    toastScript = resolveScript('toast.ps1')
    bringScript = resolveScript('bring_to_front.ps1')
    hideScript  = resolveScript('hide.vbs')
    connect(g_game, {
        onPingBack  = onPingBack,
        onGameStart = onGameStart,
        onTalk      = onTalk,
    })
    if g_game.isOnline() then loginAt = g_clock.millis() end
end

function terminate()
    disconnect(g_game, {
        onPingBack  = onPingBack,
        onGameStart = onGameStart,
        onTalk      = onTalk,
    })
    destroyBanner()
end
