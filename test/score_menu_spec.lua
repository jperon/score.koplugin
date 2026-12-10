-- Focused host-side checks of the harmonised menu and of `hide-empty`.
--   timeout 30 luajit test/score_menu_spec.lua
--
-- No KOReader is started: the frontend widgets are tiny stubs, the settings
-- live in a fake G_reader_settings, and the protocol child is a shell script
-- that logs every command instead of engraving.
local ffi = require("ffi")
ffi.cdef([[int setenv(const char *, const char *, int);]])

local KOROOT = os.getenv("KOROOT") or "/home/jacques/programmes/liseuse/koreader"
local real_engine = os.getenv("SCORETK_ENGRAVE_SERVE")
package.path = KOROOT .. "/base/?.lua;./?.lua;" .. package.path

local events, last_spin, last_touch = {}, nil, nil
local screen = {
    DEVICE_ROTATED_UPRIGHT = 0, DEVICE_ROTATED_CLOCKWISE = 1,
    DEVICE_ROTATED_UPSIDE_DOWN = 2, DEVICE_ROTATED_COUNTER_CLOCKWISE = 3,
    getRotationMode = function() return 0 end,
    setRotationMode = function() end,
    getWidth = function() return 600 end,
    getHeight = function() return 800 end,
    getSize = function() return { w = 600, h = 800 } end,
    scaleBySize = function(x) return x end,
}
local function mod(name, value) package.loaded[name] = value end
mod("device", {
    screen = screen,
    isAndroid = function() return false end,
    hasKeys = function() return false end,
    isTouchDevice = function() return true end,
    hasKaleidoWfm = function() return false end,
})
mod("datastorage", { getDataDir = function() return "/tmp" end })
mod("document/documentregistry", {
    addAuxProvider = function() end,
    getProviders = function() end,
    setProvider = function() end,
})
mod("ui/event", {
    new = function(_, name, ...)
        return { name = name, args = { ... } }
    end,
})
mod("ui/widget/infomessage", { new = function() return {} end })
mod("ui/widget/pathchooser", { new = function() return {} end })
mod("readhistory", { addItem = function() end, hist = {} })
mod("ui/uimanager", {
    broadcastEvent = function(_, event) events[#events + 1] = event end,
    show = function() end,
    setDirty = function() end,
})
mod("ui/widget/container/widgetcontainer", {
    extend = function(_, t) return t end,
})
mod("util", {
    getFileNameSuffix = function(path) return path:match("[^.]+$") or "" end,
})
mod("gettext", function(text) return text end)
mod("ui/widget/menu", { new = function() return {} end })
mod("ui/widget/spinwidget", {
    new = function(_, opts) last_spin = opts; return opts end,
})
mod("ffi/blitbuffer", {
    COLOR_WHITE = 1, COLOR_BLACK = 0, COLOR_DARK_GRAY = 2, TYPE_BB8 = 8,
    new = function(width, height)
        return {
            data = ffi.new("uint8_t[?]", width * height),
            stride = width, w = width, h = height,
            free = function() end,
        }
    end,
})
mod("ui/widget/container/centercontainer", { new = function(_, opts) return opts or {} end })
mod("ui/font", { getFace = function() return { size = 12 } end })
mod("ui/geometry", { new = function(_, opts) return opts or {} end })
mod("ui/gesturerange", { new = function(_, opts) return opts or {} end })
mod("ui/widget/container/inputcontainer", { extend = function(_, t) return t end })
mod("ui/rendertext", {
    sizeUtf8Text = function() return { x = 20 } end,
    renderUtf8Text = function() end,
})
mod("ui/widget/touchmenu", {
    new = function(_, opts) last_touch = opts; return { last_index = 1 } end,
})

local saved = {}
G_reader_settings = {
    readSetting = function(_, key, default)
        local value = saved[key]
        if value == nil then return default end
        return value
    end,
    saveSetting = function(_, key, value) saved[key] = value end,
    delSetting = function(_, key) saved[key] = nil end,
    flush = function() end,
}

-- Distinctive values: the viewer must follow these, not a fixed pixel strip.
local menu_zones = {
    DTAP_ZONE_MENU = { x = 0, y = 0, w = 1, h = 0.12 },
    DTAP_ZONE_MENU_EXT = { x = 0.25, y = 0, w = 0.5, h = 0.25 },
}
G_defaults = {
    readSetting = function(_, key) return menu_zones[key] end,
}

local Score = require("score_main")
local Settings = require("score_settings")
local Viewer = require("score_viewer")
local Engine = require("score_engine")

-- No private settings button survives: every setting is a menu entry now.
assert(Viewer.get_settings_icon == nil and Viewer.in_icon_zone == nil,
    "the settings icon helpers are still on the viewer")
assert(Viewer.show_size_dialog == nil,
    "the private settings dialog is still on the viewer")
assert(Viewer.onScoreMenu ~= nil and Viewer.menu_gesture ~= nil,
    "the menu is not reachable by key and by gesture")

local function collect(items, texts)
    for _, item in ipairs(items) do
        texts[item.text_func and item.text_func() or item.text] = item
        if item.sub_item_table then collect(item.sub_item_table, texts) end
    end
    return texts
end

local wanted = {
    "Open a score file…", "Score settings", "Note size…", "Text size…",
    "Reset sizes", "Overlapping systems…", "Hide empty staves",
    "Ligatures syllabiques", "Transposition : 0 demi-tons",
    "Show position bar", "Part sizes…", "Rotate 90°", "About / version",
}
local root = {}
Score:addToMainMenu(root)
local plugin_items = collect(root.score_viewer.sub_item_table, {})
for _, text in ipairs(wanted) do
    assert(plugin_items[text], "missing plugin menu entry: " .. text)
end
assert(plugin_items["Hide empty staves"].checked_func,
    "hide empty staves is not a checkbox")
assert(plugin_items["Ligatures syllabiques"].checked_func,
    "syllabic beams is not a checkbox")
assert(plugin_items["Transposition : 0 demi-tons"].text_func,
    "transposition has no dynamic label")
assert(plugin_items["Transposition : 0 demi-tons"].enabled_func() == false,
    "transposition must be disabled without an open score")
assert(plugin_items["Show position bar"].checked_func,
    "show position bar is not a checkbox")
assert(plugin_items["Part sizes…"].select_enabled_func,
    "part sizes must be disabled without an open score")
print("OK: plugin main menu exposes all score settings")

-- The viewer's Score tab carries the same items, plus the score-only ones.
local viewer = setmetatable({
    last_top_tab = 1,
    w = 600,
    h = 800,
    path = "samples/test.abc",
    parts = { { index = 0, name = "Voice" } },
}, { __index = Viewer })
Score:register_viewer(viewer)
viewer:show_top_menu()
local tab_items = collect(last_touch.tab_item_table[1], {})
for _, text in ipairs(wanted) do
    if text ~= "Open a score file…" and text ~= "Score settings"
        and text ~= "About / version" then
        assert(tab_items[text], "missing viewer menu entry: " .. text)
    end
end
viewer.menu_zones = viewer:read_menu_zones()
assert(viewer.menu_zones[1] == menu_zones.DTAP_ZONE_MENU
    and viewer.menu_zones[2] == menu_zones.DTAP_ZONE_MENU_EXT,
    "the viewer did not read DTAP_ZONE_MENU from G_defaults")

-- Gesture routing with the standard zones: the central extension reaches
-- y=200 here, well below any fixed pixel strip, while page turns and the
-- position bar keep their own areas.
local opened, turned, navigated, scrolled = 0, nil, nil, nil
function viewer:show_top_menu() opened = opened + 1; return true end
function viewer:turn(delta) turned = delta; return true end
function viewer:go_to_ratio(ratio) navigated = ratio; return true end
function viewer:scroll_by(delta) scrolled = delta; return true end
function viewer:scroll_step() return 100 end
function viewer:in_footer_zone(_, py) return py >= 760 end
function viewer:bar_dimen() return { x = 200, y = 790, w = 360, h = 3 } end
viewer.footer_visible = true

viewer:onTap(nil, { pos = { x = 300, y = 180 } })
assert(opened == 1, "tap in DTAP_ZONE_MENU_EXT must open the menu")
viewer:onTap(nil, { pos = { x = 30, y = 120 } })
assert(opened == 1 and turned == -1,
    "tap outside the menu zones must still turn the page back")
viewer:onTap(nil, { pos = { x = 500, y = 300 } })
assert(turned == 1, "tap on the right must still turn the page forward")
viewer:onTap(nil, { pos = { x = 300, y = 790 } })
assert(navigated ~= nil and turned == 1,
    "a tap on the position bar must navigate, not open the menu")
viewer:onSwipe(nil, { direction = "south", start_pos = { x = 300, y = 180 } })
assert(opened == 2, "swipe down inside the menu zones must open the menu")
viewer:onSwipe(nil, { direction = "south", start_pos = { x = 30, y = 300 } })
assert(scrolled == -100 and opened == 2,
    "swipe down outside the menu zones must still scroll the page")
print("OK: Score tab entries and KOReader menu zones (tap/swipe) preserve paging and the bar")

-- Menu actions persist and tell an open viewer whether to re-engrave.
local function last_event()
    local event = events[#events]
    assert(event and event.name == "ScoreSettingsChanged",
        "no ScoreSettingsChanged event")
    return event.args[1]
end
local transpose_item = plugin_items["Transposition : 0 demi-tons"]
assert(Settings.get_hide_empty() == false, "hide-empty must default to off")
plugin_items["Hide empty staves"].callback()
assert(Settings.get_hide_empty() == true, "menu did not save hide-empty")
assert(last_event() == "layout", "hide-empty change must re-engrave")
plugin_items["Hide empty staves"].callback()
assert(Settings.get_hide_empty() == false, "menu did not clear hide-empty")
assert(Settings.get_syllabic_beams() == true, "syllabic-beams must default to on")
plugin_items["Ligatures syllabiques"].callback()
assert(Settings.get_syllabic_beams() == false, "menu did not save syllabic-beams")
assert(last_event() == "layout", "syllabic-beams change must re-engrave")
plugin_items["Ligatures syllabiques"].callback()
assert(Settings.get_syllabic_beams() == true, "menu did not restore syllabic-beams")
transpose_item.callback()
assert(last_spin.title_text == "Transposition", "wrong spin widget for transposition")
assert(last_spin.value_min == -12 and last_spin.value_max == 12,
    "transposition spin is not bounded to -12..12")
last_spin.callback({ value = -2 })
assert(Settings.get_transpose("samples/test.abc") == -2,
    "menu did not save the transposition for this score")
assert(last_event() == "layout", "transposition change must re-engrave")
assert(transpose_item.text_func() == "Transposition : -2 demi-tons",
    "the menu label does not show the current transposition")
Settings.save_transpose("samples/test.abc", 1)
assert(transpose_item.text_func() == "Transposition : +1 demi-ton",
    "a single semitone must be singular and signed")
last_spin.callback({ value = 0 })
assert(Settings.get_transpose("samples/test.abc") == 0,
    "menu did not restore the transposition")
plugin_items["Show position bar"].callback()
assert(Settings.get_footer_visible() == false, "menu did not hide the footer")
assert(last_event() == "visual", "footer change should only repaint")
plugin_items["Show position bar"].callback()
assert(Settings.get_footer_visible() == true, "menu did not restore the footer")

plugin_items["Note size…"].callback()
assert(last_spin.title_text == "Note size", "wrong spin widget for notes")
last_spin.callback({ value = 130 })
assert(Settings.get_note() == 130, "note size not saved by the menu")
assert(last_event() == "layout", "note size change must re-engrave")
plugin_items["Overlapping systems…"].callback()
last_spin.callback({ value = 2 })
assert(Settings.get_overlap() == 2, "overlap not saved by the menu")
Settings.reset_sizes()
Settings.save_overlap(0)
print("OK: menu checkboxes and SpinWidgets persist and notify the viewer")

-- Protocol replay: `set hide-empty` precedes every open, including the one
-- triggered when a dead engine is restarted. No real engraving is needed.
os.execute("mkdir -p tmp")
local fake = "tmp/score-menu-fake-engine.sh"
local log = "tmp/score-menu-engine.log"
local handle = assert(io.open(fake, "w"))
handle:write([==[#!/usr/bin/env bash
while IFS= read -r line; do
  printf '%s\n' "$line" >> "$SCORETK_ENGRAVE_LOG"
  case "$line" in
    version) echo "ok fake" ;;
    set\ hide-empty*) if [[ -n "${HIDE_EMPTY_ERR:-}" ]]; then echo "err unknown command"; else echo ok; fi ;;
    set\ syllabic-beams*) if [[ -n "${SYLLABIC_BEAMS_ERR:-}" ]]; then echo "err unknown command"; else echo ok; fi ;;
    set\ transpose*) if [[ -n "${TRANSPOSE_ERR:-}" ]]; then echo "err unknown command"; else echo ok; fi ;;
    set*) echo ok ;;
    open*) echo "ok 1" ;;
    page*)
      printf 'ok 160\n'
      dd if=/dev/zero bs=160 count=1 2>/dev/null | tr '\000' '\377'
      ;;
    close|quit) exit 0 ;;
    *) echo "err unknown command" ;;
  esac
done
]==])
handle:close()
os.execute("chmod +x " .. fake)
ffi.C.setenv("SCORETK_ENGRAVE_LOG", log, 1)
ffi.C.setenv("HIDE_EMPTY_ERR", "", 1)
ffi.C.setenv("SCORETK_ENGRAVE_SERVE", fake, 1)

local function reset_log()
    local f = assert(io.open(log, "w")); f:close()
end
local function read_log()
    local f = assert(io.open(log, "r"))
    local text = f:read("*a")
    f:close()
    return text
end
local function opens_with_setting(text, key, value)
    local lines, opens = {}, 0
    for line in text:gmatch("[^\n]+") do lines[#lines + 1] = line end
    for i, line in ipairs(lines) do
        if line:match("^open ") then
            opens = opens + 1
            local found = false
            for j = i - 1, math.max(1, i - 6), -1 do
                if lines[j] == "set " .. key .. " " .. value then
                    found = true
                    break
                end
            end
            assert(found,
                ("open %d not preceded by 'set %s %s'"):format(opens, key, value))
        end
    end
    return opens
end

Engine.close()
Engine.set_sizes(1, 1)
Engine.set_hide_empty(true)
Engine.set_syllabic_beams(false)
Engine.set_transpose(-2)
reset_log()
local pages = Engine.open("samples/ode_to_joy.abc", 16, 10)
assert(pages == 1, "fake open failed: " .. tostring(pages))
local child = Engine.pid()
assert(child and child > 0, "no fake engine child")
assert(ffi.C.kill(child, 9) == 0, "cannot kill our fake engine child")
local bb = Engine.page(0, 16, 10)
assert(bb, "page after restart failed")
local text = read_log()
local opens = opens_with_setting(text, "hide-empty", "on")
assert(opens == 2, ("expected the initial open and the reopen, got %d"):format(opens))
opens = opens_with_setting(text, "syllabic-beams", "off")
assert(opens == 2, ("expected syllabic-beams off on open and reopen, got %d"):format(opens))
opens = opens_with_setting(text, "transpose", "-2")
assert(opens == 2, ("expected transpose -2 on open and reopen, got %d"):format(opens))
print("OK: set hide-empty/syllabic-beams/transpose precede open and the automatic reopen")

Engine.set_hide_empty(false)
Engine.set_syllabic_beams(true)
Engine.set_transpose(0)
reset_log()
pages = Engine.open("samples/ode_to_joy.abc", 16, 10)
assert(pages == 1, "open after turning options off failed")
text = read_log()
assert(opens_with_setting(text, "hide-empty", "off") == 1,
    "set hide-empty off was not sent before open")
assert(opens_with_setting(text, "syllabic-beams", "on") == 1,
    "set syllabic-beams on was not sent before open")
assert(opens_with_setting(text, "transpose", "0") == 1,
    "set transpose 0 was not sent before open")
print("OK: hide-empty/syllabic-beams/transpose values are sent before open")

-- An engine predating the commands answers err: it must not block the open.
ffi.C.setenv("HIDE_EMPTY_ERR", "1", 1)
ffi.C.setenv("SYLLABIC_BEAMS_ERR", "1", 1)
ffi.C.setenv("TRANSPOSE_ERR", "1", 1)
Engine.close()
Engine.set_hide_empty(true)
Engine.set_syllabic_beams(false)
Engine.set_transpose(3)
pages = Engine.open("samples/ode_to_joy.abc", 16, 10)
assert(pages == 1, "unsupported hide-empty/syllabic-beams/transpose blocked the open")
Engine.close()
Engine.set_hide_empty(false)
Engine.set_syllabic_beams(true)
Engine.set_transpose(0)
ffi.C.setenv("HIDE_EMPTY_ERR", "", 1)
ffi.C.setenv("SYLLABIC_BEAMS_ERR", "", 1)
ffi.C.setenv("TRANSPOSE_ERR", "", 1)
ffi.C.setenv("SCORETK_ENGRAVE_SERVE", real_engine or "", 1)
print("OK: engine 'err' on set hide-empty/syllabic-beams/transpose is ignored")
print("OK: score_menu")
