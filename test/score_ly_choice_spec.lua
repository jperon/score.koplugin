-- Focused host-side checks of the LilyPond score choice: candidates from the
-- line protocol, the radio-button dialog, per-file memory and replay of
-- `set ly-score` before every open, including after the engine dies.
--   timeout 30 luajit test/score_ly_choice_spec.lua
--
-- No KOReader is started: the frontend widgets are tiny stubs and the protocol
-- child is a shell script that logs every command instead of engraving.
local ffi = require("ffi")
ffi.cdef([[int setenv(const char *, const char *, int);]])

local KOROOT = os.getenv("KOROOT") or "/home/jacques/programmes/liseuse/koreader"
local real_engine = os.getenv("SCORETK_ENGRAVE_SERVE")
package.path = KOROOT .. "/base/?.lua;./?.lua;" .. package.path

local shown, show_order, last_radio, last_touch = {}, {}, nil, nil
local screen = {
    DEVICE_ROTATED_UPRIGHT = 0, DEVICE_ROTATED_CLOCKWISE = 1,
    DEVICE_ROTATED_UPSIDE_DOWN = 2, DEVICE_ROTATED_COUNTER_CLOCKWISE = 3,
    getRotationMode = function() return 0 end,
    setRotationMode = function() end,
    getWidth = function() return 16 end,
    getHeight = function() return 10 end,
    getSize = function() return { w = 16, h = 10 } end,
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
mod("ui/event", { new = function(_, name, ...) return { name = name, args = { ... } } end })
mod("ui/widget/infomessage", { new = function() return {} end })
mod("ui/widget/pathchooser", { new = function() return {} end })
mod("readhistory", { addItem = function() end, hist = {} })
mod("ui/uimanager", {
    broadcastEvent = function() end,
    -- Mimic UIManager:show: the widget goes on the window stack first, then
    -- receives its Show event. The viewer uses that event to present a pending
    -- score choice, so the dialog must land *after* it in `show_order`.
    show = function(_, widget)
        shown[#shown + 1] = widget
        show_order[#show_order + 1] = widget.title_text or widget.name or "widget"
        if widget.onShow then widget:onShow() end
    end,
    close = function() end,
    setDirty = function() end,
})
mod("ui/widget/container/widgetcontainer", { extend = function(_, t) return t end })
mod("util", { getFileNameSuffix = function(p) return p:match("[^.]+$") or "" end })
mod("gettext", function(text) return text end)
mod("ui/widget/menu", { new = function() return {} end })
mod("ui/widget/spinwidget", { new = function(_, opts) return opts end })
mod("ui/widget/radiobuttonwidget", {
    new = function(_, opts)
        -- RadioButtonWidget marks default_provider with a star; our labels
        -- already carry it, so only checked/provider matter here.
        last_radio = opts
        return opts
    end,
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

local Settings = require("score_settings")
local Viewer = require("score_viewer")
local Score = require("score_main")
local Engine = require("score_engine")
local UIManager = require("ui/uimanager")

local function show_widget(widget) UIManager.show(nil, widget) end
local function dialogs_shown()
    local count = 0
    for _, widget in ipairs(shown) do
        if widget.title_text == "Choose score" then count = count + 1 end
    end
    return count
end

-- Per-file memory is independent and `nil` clears an entry (engine `auto`).
assert(Settings.is_lily_path("a.ly") and Settings.is_lily_path("a.ILY"),
    "LilyPond extensions were not recognised")
assert(not Settings.is_lily_path("a.mscz") and not Settings.is_lily_path("a.ly.txt"),
    "non-LilyPond file was treated as LilyPond")
assert(Settings.get_ly_score("a.ly") == nil, "unset score choice is not auto")
Settings.save_ly_score("a.ly", 2)
Settings.save_ly_score("b.ly", 0)
assert(Settings.get_ly_score("a.ly") == 2 and Settings.get_ly_score("b.ly") == 0,
    "score choices are not stored per file")
Settings.save_ly_score("a.ly", nil)
assert(Settings.get_ly_score("a.ly") == nil and Settings.get_ly_score("b.ly") == 0,
    "clearing one file changed another")
print("OK: score choice is remembered per file and cleared back to auto")

local function candidate(index, recommended, midi_only, title)
    return { index = index, recommended = recommended, midi_only = midi_only,
        label = ("%d. %s%s"):format(index + 1, title,
            recommended and " ★ recommended" or "") }
end
local choices = {
    candidate(0, true, false, "Piece A"),
    candidate(1, false, true, "MIDI only"),
    candidate(2, false, false, "Piece B"),
}
local engravable = Settings.engravable_candidates(choices)
assert(#engravable == 2 and engravable[1].index == 0 and engravable[2].index == 2,
    "midi-only candidate was not filtered out")
assert(Settings.has_score_choice(choices) and not Settings.has_score_choice({ choices[1] }),
    "choice visibility is wrong for one versus several candidates")
print("OK: only engravable candidates count towards a choice")

-- Fake engine: logs every command, offers 3 candidates (2 engravable) except
-- for one.ly (one candidate) and none.ly (an engine without `scores`).
os.execute("mkdir -p tmp")
local fake = "tmp/score-ly-choice-fake-engine.sh"
local log = "tmp/score-ly-choice-engine.log"
local handle = assert(io.open(fake, "w"))
handle:write([==[#!/usr/bin/env bash
while IFS= read -r line; do
  printf '%s\n' "$line" >> "$SCORETK_ENGRAVE_LOG"
  case "$line" in
    version) echo "ok fake" ;;
    scores*)
      case "$line" in
        *none.ly) echo "err unknown command" ;;
        *one.ly)
          echo "ok 1"
          echo ' 0 * book=0 staves=2 elements=8 groups=Staff flags=layout title="Only"'
          ;;
        *)
          echo "ok 3"
          echo ' 0 * book=0 staves=2 elements=8 groups=Staff flags=layout title="Piece A"'
          echo ' 1   book=0 staves=1 elements=8 groups=Staff flags=midi-only,transpose title="MIDI"'
          echo ' 2   book=1 staves=3 elements=8 groups=ChoirStaff flags=layout title="Piece B"'
          ;;
      esac
      ;;
    set*) echo ok ;;
    parts) echo "ok 0" ;;
    open*) echo "ok 1" ;;
    page*) printf 'ok 160\n'; dd if=/dev/zero bs=160 count=1 2>/dev/null | tr '\000' '\377' ;;
    close|quit) exit 0 ;;
    *) echo "err unknown command" ;;
  esac
done
]==])
handle:close()
os.execute("chmod +x " .. fake)
ffi.C.setenv("SCORETK_ENGRAVE_LOG", log, 1)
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
local function lines_of(text)
    local lines = {}
    for line in text:gmatch("[^\n]+") do lines[#lines + 1] = line end
    return lines
end
local function opens_preceded_by(text, setting)
    local lines, opens = lines_of(text), 0
    for i, line in ipairs(lines) do
        if line:match("^open ") then
            opens = opens + 1
            assert(lines[i - 1] == setting,
                ("open %d preceded by '%s', expected '%s'"):format(
                    opens, tostring(lines[i - 1]), setting))
        end
    end
    return opens
end

Engine.close()
reset_log()
local candidates, err = Engine.scores("samples/choice.ly")
assert(candidates, "scores failed: " .. tostring(err))
assert(#candidates == 3, "expected 3 candidates, got " .. #candidates)
assert(candidates[1].index == 0 and candidates[1].recommended,
    "recommendation was not parsed")
assert(candidates[2].midi_only and not candidates[3].midi_only,
    "midi-only flag was not parsed")
assert(candidates[1].label:find("Piece A", 1, true)
    and candidates[1].label:find("★", 1, true)
    and candidates[3].label:find("3 staves", 1, true),
    "labels are not readable: " .. candidates[1].label .. " / " .. candidates[3].label)
-- Books are numbered from 1 like the candidates; the engine index stays 0-based.
assert(candidates[1].label:find("book 1", 1, true)
    and candidates[3].label:find("book 2", 1, true)
    and candidates[1].book == "0" and candidates[3].book == "1",
    "book labels are not 1-based: " .. candidates[1].label .. " / " .. candidates[3].label)
print("OK: scores parsed index, recommendation, midi-only flag and readable label")

local missing = Engine.scores("samples/one.ly")
assert(missing and #missing == 1, "one candidate was not returned")
local unsupported, unsupported_err = Engine.scores("samples/none.ly")
assert(unsupported == nil and type(unsupported_err) == "string" and #unsupported_err > 0,
    "an old engine's err was not reported")
print("OK: one candidate and an engine without scores are reported cleanly")

-- The candidate index reaches the engine before every open, including the
-- automatic reopen when the child is killed.
Engine.set_sizes(1, 1)
Engine.set_ly_score(2)
reset_log()
local pages = Engine.open("samples/choice.ly", 16, 10)
assert(pages == 1, "fake open failed")
local child = Engine.pid()
assert(child and child > 0, "no fake engine child")
assert(ffi.C.kill(child, 9) == 0, "cannot kill our fake engine child")
local bb = Engine.page(0, 16, 10)
assert(bb, "page after restart failed")
assert(opens_preceded_by(read_log(), "set ly-score 2") == 2,
    "set ly-score 2 was not replayed before both opens")
Engine.set_ly_score(nil)
Engine.close()
reset_log()
pages = Engine.open("samples/choice.ly", 16, 10)
assert(pages == 1, "open after clearing score failed")
assert(opens_preceded_by(read_log(), "set ly-score auto") == 1,
    "set ly-score auto was not sent")
Engine.close()
print("OK: set ly-score precedes open and the automatic reopen; auto clears it")

-- Viewer: the dialog is offered only for several engravable candidates, its
-- recommendation is checked and marked, and Apply stores the chosen index.
local function make_viewer(path)
    return setmetatable({
        path = path, w = 16, h = 10, open_w = 16, open_h = 10,
        last_top_tab = 1, page = 0, parts = {},
        note_scale = 100, text_scale = 100, part_sizes = {},
        overlap = 0, hide_empty = false,
        on_opened = function() end,
    }, { __index = Viewer })
end

local viewer = make_viewer("samples/choice.ly")
local found = viewer:probe_score_choice()
assert(found == 2 and viewer:has_score_choice() and viewer.ly_score == 0,
    "recommended candidate was not preselected")
local before = dialogs_shown()
assert(viewer:show_score_dialog() and dialogs_shown() == before + 1, "no choice dialog was shown")
local radio = last_radio
assert(#radio.radio_buttons == 2 and radio.title_text == "Choose score",
    "dialog does not list the two engravable candidates")
assert(radio.radio_buttons[1][1].checked == true
    and radio.radio_buttons[2][1].checked == false,
    "recommendation was not checked")
assert(radio.radio_buttons[1][1].text:find("★", 1, true),
    "recommendation was not marked")
radio.callback({ provider = 2 })
radio.close_callback() -- Apply closes the widget; the choice must be applied once
assert(Settings.get_ly_score(viewer.path) == 2 and Engine.ly_score() == 2,
    "the chosen candidate was not saved and sent to the engine")
reset_log()
viewer:show_score_dialog()
radio = last_radio
radio.cancel_callback()
assert(Settings.get_ly_score(viewer.path) == 2, "Cancel changed the saved choice")
print("OK: dialog lists the candidates, marks the recommendation and stores Apply only")

-- One candidate, an old engine and a non-LilyPond file: no dialog at all.
for _, path in ipairs({ "samples/one.ly", "samples/none.ly", "samples/score.abc" }) do
    local v = make_viewer(path)
    reset_log()
    local count = v:probe_score_choice()
    local dialogs = dialogs_shown()
    assert(v:show_score_dialog() == false and dialogs_shown() == dialogs,
        "a dialog was offered for " .. path)
    assert(count <= 1 and not v:has_score_choice(),
        "choice was reported for " .. path)
    if path:match("%.abc$") then
        assert(not read_log():find("scores ", 1, true),
            "a non-LilyPond file was probed with scores")
    end
end
print("OK: no dialog for one candidate, an old engine or a non-LilyPond file")

-- First open: a remembered candidate goes straight to engraving; only a
-- missing or stale one asks. Cancel engraves the recommendation without
-- saving it, so the question comes back next time the file is opened.
Settings.save_ly_score("samples/choice.ly", 2)
local remembered = make_viewer("samples/choice.ly")
local dialogs = dialogs_shown()
reset_log()
remembered:init()
show_widget(remembered) -- UIManager:show fires the Show event
assert(dialogs_shown() == dialogs, "a remembered score still opened the dialog")
assert(not remembered.ly_choice_pending and remembered.ly_score == 2,
    "the remembered score was not used for the first open")
assert(opens_preceded_by(read_log(), "set ly-score 2") == 1,
    "first open did not engrave the remembered score")
assert(remembered.pages == 1 and remembered.buffer ~= nil,
    "the remembered score was not rendered")
print("OK: a remembered score opens without a dialog")

-- A stale index (not among the engravable candidates) asks again, with the
-- recommendation preselected. Cancel opens it without memorising anything.
Settings.save_ly_score("samples/choice.ly", 7)
local stale = make_viewer("samples/choice.ly")
dialogs = dialogs_shown()
show_order = {}
reset_log()
stale:init()
assert(dialogs_shown() == dialogs and stale.ly_choice_pending,
    "a stale score choice opened the dialog before the viewer was shown")
assert(not read_log():find("open ", 1, true), "first open was not deferred")
show_widget(stale)
assert(show_order[1] == "score_viewer" and show_order[2] == "Choose score",
    "dialog was not stacked above the viewer: " .. table.concat(show_order, ", "))
assert(dialogs_shown() == dialogs + 1, "a stale score choice did not open the dialog")
radio = last_radio
assert(radio.radio_buttons[1][1].checked == true
    and radio.radio_buttons[2][1].checked == false,
    "the recommendation was not preselected after a stale choice")
radio.cancel_callback()
assert(not stale.ly_choice_pending and stale.ly_score == 0,
    "Cancel did not open the recommendation")
assert(opens_preceded_by(read_log(), "set ly-score 0") == 1,
    "Cancel did not engrave the recommendation exactly once")
assert(Settings.get_ly_score(stale.path) == 7,
    "Cancel rewrote the stale score choice")
print("OK: a stale choice asks again; Cancel engraves the recommendation without saving")

-- Nothing saved yet: the dialog waits for Show, so it is the last widget on
-- the stack and receives taps and Back before the full-screen viewer.
Settings.save_ly_score("samples/choice.ly", nil)
local fresh = make_viewer("samples/choice.ly")
dialogs = dialogs_shown()
show_order = {}
reset_log()
fresh:init()
assert(dialogs_shown() == dialogs and fresh.ly_choice_pending and fresh.awaiting_choice,
    "no remembered score opened the dialog before the viewer was shown")
assert(not read_log():find("open ", 1, true), "the score was engraved before the choice")
show_widget(fresh)
assert(show_order[1] == "score_viewer" and show_order[2] == "Choose score",
    "dialog was not shown after the viewer: " .. table.concat(show_order, ", "))
assert(dialogs_shown() == dialogs + 1, "no remembered score did not open the dialog")
assert(fresh.pages == 0 and fresh.buffer == nil, "the viewer engraved before the answer")
radio = last_radio
assert(radio.radio_buttons[1][1].checked == true,
    "the recommendation was not preselected")
radio.cancel_callback()
assert(Settings.get_ly_score(fresh.path) == nil,
    "Cancel memorised the recommendation")
assert(opens_preceded_by(read_log(), "set ly-score 0") == 1,
    "Cancel did not engrave the recommendation")
local again = make_viewer("samples/choice.ly")
dialogs = dialogs_shown()
again:init()
show_widget(again)
assert(dialogs_shown() == dialogs + 1, "the dialog did not come back after Cancel")
last_radio.cancel_callback()
print("OK: the dialog is shown after the viewer; Cancel engraves without saving and asks again")

-- Apply on the first open still stores the choice and opens only once.
local applied = make_viewer("samples/choice.ly")
dialogs = dialogs_shown()
reset_log()
applied:init()
show_widget(applied)
radio = last_radio
radio.callback({ provider = 2 })
assert(opens_preceded_by(read_log(), "set ly-score 2") == 1,
    "Apply did not engrave the chosen score exactly once")
assert(Settings.get_ly_score(applied.path) == 2,
    "Apply did not save the chosen score")
print("OK: Apply on the first open saves the choice and engraves it once")

-- The menu remains the way to rechoose, and its Cancel leaves the engraving
-- and the remembered choice alone.
local rechoose = make_viewer("samples/choice.ly")
dialogs = dialogs_shown()
reset_log()
rechoose:init()
show_widget(rechoose)
assert(dialogs_shown() == dialogs, "the menu viewer reopened the first-open dialog")
show_order = {}
rechoose:show_score_dialog()
assert(dialogs_shown() == dialogs + 1 and show_order[1] == "Choose score",
    "the menu no longer offers Choose score… on top of the viewer")
radio = last_radio
assert(radio.radio_buttons[2][1].checked == true,
    "the remembered choice was not checked in the menu dialog")
radio.cancel_callback()
assert(Settings.get_ly_score(rechoose.path) == 2 and Engine.ly_score() == 2,
    "Cancel in the menu changed the remembered choice")
print("OK: the menu rechooses a remembered score and Cancel keeps it")

-- The Score tab and the plugin menu expose the entry only with a choice.
local with_choice = make_viewer("samples/choice.ly")
with_choice:probe_score_choice()
with_choice:show_top_menu()
local tab_texts = {}
for _, item in ipairs(last_touch.tab_item_table[1]) do tab_texts[item.text] = item end
assert(tab_texts["Choose score…"], "missing Choose score entry in the Score tab")
show_order = {}
dialogs = dialogs_shown()
tab_texts["Choose score…"].callback()
assert(dialogs_shown() == dialogs + 1 and show_order[1] == "Choose score",
    "the Score tab entry did not show a dialog above the viewer")
last_radio.cancel_callback()
local without_choice = make_viewer("samples/one.ly")
without_choice:probe_score_choice()
assert(not without_choice:has_score_choice(), "one candidate still offers a choice")
Score.get_active_viewer = function() return with_choice end
local root = {}
Score:addToMainMenu(root)
local plugin_texts = {}
local function collect(items)
    for _, item in ipairs(items) do
        plugin_texts[item.text] = item
        if item.sub_item_table then collect(item.sub_item_table) end
    end
end
collect(root.score_viewer.sub_item_table)
assert(plugin_texts["Choose score…"] and plugin_texts["Choose score…"].select_enabled_func(),
    "plugin menu entry is disabled while a choice exists")
show_order = {}
dialogs = dialogs_shown()
plugin_texts["Choose score…"].callback()
assert(dialogs_shown() == dialogs + 1 and show_order[1] == "Choose score",
    "the plugin menu entry did not show a dialog above the viewer")
last_radio.cancel_callback()
Score.get_active_viewer = function() return without_choice end
assert(not plugin_texts["Choose score…"].select_enabled_func(),
    "plugin menu entry stays enabled without a choice")
print("OK: Choose score… is visible only for a multi-candidate LilyPond file")

-- Optional real-protocol check with the x86_64 server built by
-- tools/build-scoretk.sh linux-x86_64.
local real_file = os.getenv("SCORETK_LY_CHOICE_FILE")
if real_file then
    Engine.close()
    ffi.C.setenv("SCORETK_ENGRAVE_SERVE", real_engine, 1)
    local real, real_err = Engine.scores(real_file)
    assert(real, "real scores failed: " .. tostring(real_err))
    local real_choices = Settings.engravable_candidates(real)
    assert(#real_choices == 2,
        "expected two engravable candidates in " .. real_file .. ", got " .. #real_choices)
    assert(real_choices[1].recommended and not real_choices[2].recommended,
        "real recommendation is missing")
    Engine.set_ly_score(real_choices[2].index)
    pages, real_err = Engine.open(real_file, 120, 160)
    assert(pages and pages > 0, "real engraving failed: " .. tostring(real_err))
    Engine.close()
    print(("OK: real protocol: %d candidates, %d engravable, engraved candidate %d (%d pages)")
        :format(#real, #real_choices, real_choices[2].index, pages))
end

ffi.C.setenv("SCORETK_ENGRAVE_SERVE", real_engine or "", 1)
Engine.set_ly_score(nil)
Engine.close()
print("OK: score_ly_choice")
