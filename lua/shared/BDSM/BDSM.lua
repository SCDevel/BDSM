-- The API for mods. Everything is explained in docs/api.
--
--     local BDSM = require("BDSM")
--     local options = BDSM.options("my-mod")
--
-- Only what is listed here is for mods. The other files can change in any version. BDSM's
-- menu and the mods that come with BDSM use the same functions.

local assets = require("BDSM.assets")
local calls = require("BDSM.calls")
local channel = require("BDSM.channel")
local commands = require("BDSM.commands")
local custom = require("BDSM.custom")
local game = require("BDSM.game")
local game_assets = require("BDSM.game_assets")
local installed = require("BDSM.installed")
local matching = require("BDSM.matching")
local menu_page = require("BDSM.menu_page")
local options = require("BDSM.options")
local players = require("BDSM.players")

return {
    -- docs/api/start.md
    start = require("BDSM.starting").start,
    -- docs/api/options.md
    options = options.options,
    host_options = options.host_options,
    set_option = options.set_option,
    -- docs/api/settings-page.md
    settings_page = require("BDSM.settings_page").settings_page,
    -- docs/api/menu-page.md
    menu_page = menu_page.menu_page,
    open_menu = menu_page.open_menu,
    -- docs/api/assets.md
    asset = assets.asset,
    file = assets.file,
    -- docs/api/game-assets.md
    game_asset = game_assets.game_asset,
    place_asset = game_assets.place_asset,
    -- docs/api/models.md
    model = require("BDSM.models").model,
    -- docs/api/sounds.md
    sound = require("BDSM.sounds").sound,
    -- docs/api/keys.md
    on_key = require("BDSM.keys").on_key,
    -- docs/api/commands.md
    command = commands.command,
    reply = commands.reply,
    -- docs/api/messages.md
    message = require("BDSM.messages").message,
    -- docs/api/notices.md
    notice = require("BDSM.notices").notice,
    -- docs/api/game.md
    game = game.now,
    on_arrive = game.on_arrive,
    -- docs/api/players.md
    players = players.players,
    on_players = players.on_players,
    -- docs/api/maps-and-modes.md
    add_map = custom.add_map,
    add_mode = custom.add_mode,
    -- docs/api/player-messages.md
    send = channel.send,
    on_receive = channel.on_receive,
    -- docs/api/calls.md
    offer = calls.offer,
    ask = calls.ask,
    -- docs/api/prompts.md
    prompt = require("BDSM.prompts").prompt,
    -- docs/api/mods.md
    mods = installed.list,
    mod = installed.mod,
    mods_text = matching.mods_text,
    compare_mods = matching.compare_mods,
}
