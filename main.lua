--[[--
Score viewer plugin.

Two rendering engines, in this order:

  * Verovio (native binary): reads ABC, MusicXML and MEI files, and is used
    whenever `bin/verovio-arm` (or `bin/verovio`) and its resource directory
    are present. This is the only engine able to open MusicXML or MEI.
  * Lua (built-in): reads the small ABC subset handled by `abc_parser.lua`
    and draws SVG pages with `svg_renderer.lua`. Always available, used as a
    fallback whenever Verovio is missing, fails or times out.

Both engines write their SVG pages into `<data dir>/score_cache/` and display
them with the standard KOReader image stack.

Everything lives in this plugin directory; remove the directory to restore
the original KOReader state. The only files written outside the source
directory are SVG pages, temporary input copies and a small settings file
inside `<data dir>/score_cache/`.
]]

local DataStorage = require("datastorage")
local ImageViewer = require("ui/widget/imageviewer")
local InfoMessage = require("ui/widget/infomessage")
local LuaSettings = require("luasettings")
local PathChooser = require("ui/widget/pathchooser")
local RenderImage = require("ui/renderimage")
local SpinWidget = require("ui/widget/spinwidget")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local ffi = require("ffi")
local ffiUtil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local md5 = require("ffi/sha2").md5
local _ = require("gettext")
local T = ffiUtil.template

local AbcParser = require("abc_parser")
local SvgRenderer = require("svg_renderer")
local Verovio = require("verovio")

local MAX_CACHE_FILES = 64
local SETTINGS_FILE = "settings.lua"
-- The rendering notice is only shown when rendering takes a while: on small
-- scores the whole thing is over before the info message could even appear.
local RENDER_NOTICE_DELAY = 1

-- Menu labels for the Verovio layout keys, in LAYOUT_OPTIONS order.
local LAYOUT_TITLES = {
    spacing_staff = _("Staff spacing"),
    spacing_system = _("System spacing"),
    page_margin_top = _("Page margin: top"),
    page_margin_bottom = _("Page margin: bottom"),
    page_margin_left = _("Page margin: left"),
    page_margin_right = _("Page margin: right"),
}

local Score = WidgetContainer:extend{
    name = "score",
    is_doc_only = false,
}

function Score:init()
    self.ui.menu:registerToMainMenu(self)
end

--- Existence predicate handed to the Verovio helpers: the resource directory
-- and the executable are both accepted, and the executable must be runnable.
local function entryExists(path)
    local mode = lfs.attributes(path, "mode")
    if mode == "directory" then return true end
    if not mode then return false end
    return ffiUtil.isExecutable(path) == true
end

--- Last check before trusting a Verovio binary: run it. A binary built for
-- another architecture (the ARM build on a development machine, or the
-- reverse) fails here immediately, and so does a missing shared library.
-- Blocking, but only once per session and it takes milliseconds.
local function binaryRuns(path)
    return ffiUtil.execute(path, "-v") == 0
end

--- Menu entries for the six Verovio layout settings. Each spin widget edits
-- one key of the `layout` table in the settings file; the menu row shows the
-- current value, so the effect of a change is visible without opening it.
function Score:layoutMenuItems()
    local items = {}
    for _, definition in ipairs(Verovio.LAYOUT_OPTIONS) do
        local title = LAYOUT_TITLES[definition.key]
        items[#items + 1] = {
            text_func = function()
                return T(_("%1: %2"), title, tostring(self:getLayout()[definition.key]))
            end,
            keep_menu_open = true,
            callback = function()
                UIManager:show(SpinWidget:new{
                    value = self:getLayout()[definition.key],
                    value_min = definition.min,
                    value_max = definition.max,
                    default_value = definition.default,
                    title_text = title,
                    callback = function(spin)
                        self:setLayoutValue(definition.key, spin.value)
                    end,
                })
            end,
        }
    end
    items[#items + 1] = {
        text = _("Reset layout to defaults"),
        keep_menu_open = true,
        callback = function()
            self:resetLayout()
        end,
    }
    return items
end

function Score:addToMainMenu(menu_items)
    menu_items.score_viewer = {
        text = _("Score viewer"),
        sorting_hint = "more_tools",
        sub_item_table = {
            {
                text = _("Open a score file…"),
                callback = function()
                    self:chooseFile()
                end,
            },
            {
                text = _("Show bundled example (Ode to Joy)"),
                callback = function()
                    self:openScore(ffiUtil.joinPath(self.path, "samples/ode_to_joy.abc"))
                end,
            },
            {
                text = _("Render engine: Verovio / Lua"),
                sub_item_table = {
                    {
                        text = _("Verovio (native binary)"),
                        checked_func = function()
                            return self:preferredEngine() == "verovio"
                        end,
                        enabled_func = function()
                            return self:verovioSetup() ~= nil
                        end,
                        callback = function()
                            self:setEngine("verovio")
                        end,
                    },
                    {
                        text = _("Lua (built-in, ABC only)"),
                        checked_func = function()
                            return self:preferredEngine() == "lua"
                        end,
                        callback = function()
                            self:setEngine("lua")
                        end,
                    },
                },
            },
            {
                text = _("Layout (Verovio)"),
                sub_item_table = self:layoutMenuItems(),
            },
        },
    }
end

function Score:showMessage(message)
    UIManager:show(InfoMessage:new{
        text = message,
        show_icon = true,
        timeout = 10,
    })
end

-- Shows an info message only if the action is still running after `delay`
-- seconds. Returns a handle for hideDelayedInfo().
local function showDelayedInfo(text, delay)
    local notice = {}
    notice.action = function()
        notice.widget = InfoMessage:new{
            text = text,
            show_icon = false,
            timeout = 0,
        }
        UIManager:show(notice.widget)
    end
    UIManager:scheduleIn(delay, notice.action)
    return notice
end

local function hideDelayedInfo(notice)
    if not notice then return end
    UIManager:unschedule(notice.action)
    if notice.widget then
        UIManager:close(notice.widget)
        notice.widget = nil
    end
end

function Score:getCacheDir()
    local cache_dir = DataStorage:getDataDir() .. "/score_cache"
    if lfs.attributes(cache_dir, "mode") ~= "directory" then
        local made, mkdir_err = lfs.mkdir(cache_dir)
        if not made and lfs.attributes(cache_dir, "mode") ~= "directory" then
            return nil, mkdir_err
        end
    end
    return cache_dir
end

local function currentPid()
    pcall(ffi.cdef, "int getpid(void);")
    local ok, pid = pcall(function() return ffi.C.getpid() end)
    return ok and tonumber(pid) or nil
end

--- Free bytes on the filesystem holding `path`, or nil when unknown.
local function freeBytes(path)
    local ok, _, free = pcall(ffiUtil.df, path)
    if not ok then return nil end
    return free
end

local function listCacheFiles(cache_dir)
    local entries = {}
    local ok, iter, dir_obj = pcall(lfs.dir, cache_dir)
    if not ok then
        return entries
    end
    for name in iter, dir_obj do
        if name ~= "." and name ~= ".." then
            local path = cache_dir .. "/" .. name
            local attr = lfs.attributes(path)
            if attr and attr.mode == "file" then
                entries[#entries + 1] = {
                    path = path,
                    mtime = attr.modification or 0,
                }
            end
        end
    end
    return entries
end

local function listCacheNames(cache_dir)
    local names = {}
    for _, entry in ipairs(listCacheFiles(cache_dir)) do
        names[#names + 1] = entry.path:match("[^/]+$")
    end
    return names
end

--- Keeps score_cache bounded: before a new page is written, the oldest
-- files are removed until one slot is free. Only regular files inside
-- score_cache are considered, and the settings file is never removed.
local function pruneCache(cache_dir)
    local entries = listCacheFiles(cache_dir)
    if #entries < MAX_CACHE_FILES then
        return
    end
    table.sort(entries, function(a, b) return a.mtime < b.mtime end)

    local settings_path = cache_dir .. "/" .. SETTINGS_FILE
    local index = 1
    while #entries >= MAX_CACHE_FILES and index <= #entries do
        local entry = entries[index]
        if entry.path ~= settings_path then
            pcall(os.remove, entry.path)
            table.remove(entries, index)
        else
            index = index + 1
        end
    end
end

function Score:chooseFile()
    local cache_dir, cache_err = self:getCacheDir()
    if not cache_dir then
        self:showMessage(T(_("Cannot create score cache:\n%1"), tostring(cache_err)))
        return
    end

    local settings = LuaSettings:open(cache_dir .. "/" .. SETTINGS_FILE)
    local last_dir = settings:readSetting("score_last_dir")
    local path = last_dir or DataStorage:getDataDir()
    UIManager:show(PathChooser:new{
        select_directory = false,
        select_file = true,
        path = path,
        file_filter = function(filename)
            return Verovio.isSupportedPath(filename)
        end,
        onConfirm = function(file_path)
            local dir = file_path:match("^(.*)/")
            if dir and dir ~= "" then
                settings:saveSetting("score_last_dir", dir)
                pcall(settings.flush, settings)
            end
            self:openScore(file_path)
        end,
    })
end

--- Whether the optional static musl ARM build should be preferred.
-- Stored in `<cache>/settings.lua` as `use_static_verovio` (default: false,
-- i.e. the smaller glibc `bin/verovio-arm` is used). Read once per session
-- with the rest of `verovioSetup`, so a change needs a restart.
-- @treturn boolean
function Score:preferStaticBinary()
    local cache_dir = self:getCacheDir()
    if not cache_dir then return false end
    local settings = LuaSettings:open(cache_dir .. "/" .. SETTINGS_FILE)
    return settings:readSetting("use_static_verovio") == true
end

--- Verovio binary and resources, detected (and probed) once per session.
-- @treturn table|nil `{ binary = ..., resources = ... }`
function Score:verovioSetup()
    if self._verovio_setup == nil then
        self._verovio_setup = Verovio.setup(self.path, entryExists, ffi.arch, binaryRuns,
            self:preferStaticBinary()) or false
    end
    return self._verovio_setup or nil
end

--- Engine preference stored in `<cache>/settings.lua`.
-- When the setting is absent, Verovio is preferred as soon as it is installed.
-- @treturn string "verovio" or "lua"
function Score:preferredEngine()
    local cache_dir = self:getCacheDir()
    local use_verovio
    if cache_dir then
        local settings = LuaSettings:open(cache_dir .. "/" .. SETTINGS_FILE)
        use_verovio = settings:readSetting("use_verovio")
    end
    if use_verovio == nil then
        return self:verovioSetup() and "verovio" or "lua"
    end
    return use_verovio and "verovio" or "lua"
end

function Score:setEngine(engine)
    local cache_dir, cache_err = self:getCacheDir()
    if not cache_dir then
        self:showMessage(T(_("Cannot create score cache:\n%1"), tostring(cache_err)))
        return
    end
    local settings = LuaSettings:open(cache_dir .. "/" .. SETTINGS_FILE)
    settings:saveSetting("use_verovio", engine == "verovio")
    pcall(settings.flush, settings)
    self:showMessage(engine == "verovio"
        and _("Render engine: Verovio (native binary)")
        or _("Render engine: Lua (built-in, ABC only)"))
end

--- Verovio layout settings, stored alongside `use_verovio` in
--- `<cache>/settings.lua` under `layout`. A missing key (or a missing table)
--- keeps Verovio's own default. Saved values are clamped and rounded just
--- like the values handed to the command line.
-- @tparam string|nil cache_dir optional already-open cache directory
-- @treturn table layout keyed by LAYOUT_OPTIONS keys
function Score:getLayout(cache_dir)
    local layout = {}
    for _, definition in ipairs(Verovio.LAYOUT_OPTIONS) do
        layout[definition.key] = definition.default
    end
    cache_dir = cache_dir or self:getCacheDir()
    if not cache_dir then return layout end
    local settings = LuaSettings:open(cache_dir .. "/" .. SETTINGS_FILE)
    local saved = settings:readSetting("layout")
    if type(saved) == "table" then
        for _, definition in ipairs(Verovio.LAYOUT_OPTIONS) do
            local value = tonumber(saved[definition.key])
            if value and value == value then
                local bounded = math.max(definition.min, math.min(definition.max, value))
                layout[definition.key] = math.floor(bounded + 0.5)
            end
        end
    end
    return layout
end

--- Saves one layout key and flushes the settings file.
function Score:setLayoutValue(key, value)
    local cache_dir, cache_err = self:getCacheDir()
    if not cache_dir then
        self:showMessage(T(_("Cannot create score cache:\n%1"), tostring(cache_err)))
        return
    end
    local settings = LuaSettings:open(cache_dir .. "/" .. SETTINGS_FILE)
    local saved = settings:readSetting("layout")
    if type(saved) ~= "table" then saved = {} end
    saved[key] = value
    settings:saveSetting("layout", saved)
    pcall(settings.flush, settings)
end

--- Forgets every layout override: absent settings mean Verovio defaults.
function Score:resetLayout()
    local cache_dir, cache_err = self:getCacheDir()
    if not cache_dir then
        self:showMessage(T(_("Cannot create score cache:\n%1"), tostring(cache_err)))
        return
    end
    local settings = LuaSettings:open(cache_dir .. "/" .. SETTINGS_FILE)
    settings:delSetting("layout")
    pcall(settings.flush, settings)
    self:showMessage(_("Layout reset to Verovio defaults."))
end

local function scoreTitle(file_path)
    local name = file_path:match("([^/]+)$") or file_path
    return (name:gsub("%.[%w]+$", ""))
end

--- Pages are displayed with the usual image stack; `notices` are shown on
-- top of the viewer when not empty.
function Score:showPages(page_paths, title, notices)
    local width = Screen:getWidth()
    local height = Screen:getHeight()
    -- The list-level flag is what ImageViewer honours to free each
    -- BlitBuffer once it is no longer displayed.
    local images = { image_disposable = true }
    for index, svg_path in ipairs(page_paths) do
        images[index] = function()
            return RenderImage:renderImageFile(svg_path, false, width, height)
        end
    end

    local viewer = ImageViewer:new{
        image = images,
        images_list_nb = #page_paths,
        fullscreen = true,
        with_title_bar = true,
        title_text = (title ~= "" and title) or _("Score"),
    }
    UIManager:show(viewer)

    if notices and #notices > 0 then
        self:showMessage(table.concat(notices, "\n\n"))
    end
end

--- Message explaining why the Verovio engine could not be used.
function Score:verovioFailureMessage(kind, detail)
    if kind == "timeout" then
        return T(_("Verovio did not finish within %1 s and was stopped."),
            tostring(Verovio.DEFAULT_TIMEOUT))
    elseif kind == "exit" then
        return T(_("Verovio failed (exit code %1)."), tostring(detail))
    elseif kind == "no_output" then
        return _("Verovio produced no page (the file may be invalid or unsupported).")
    elseif kind == "too_large" then
        return T(_("Score refused: file too large for this device (%1 KB, limit %2 KB)."),
            tostring(math.floor((tonumber(detail) or 0) / 1024)),
            tostring(math.floor(Verovio.MAX_INPUT_SIZE / 1024)))
    elseif kind == "no_space" then
        return T(_("Not enough free space to render this score: need at least %1 MB in the cache and in /tmp."),
            tostring(math.floor(Verovio.MIN_FREE_BYTES / (1024 * 1024))))
    elseif kind == "busy" then
        return _("A score is already being rendered. Wait for it to finish.")
    elseif kind == "limit" then
        return T(_("Verovio could not be started under its %1 MB memory cap; rendering cancelled."),
            tostring(math.floor(Verovio.MEMORY_LIMIT_KB / 1024)))
    elseif kind == "chdir" then
        return _("Cannot enter the score cache directory; rendering cancelled.")
    elseif kind == "copy" then
        return T(_("Cannot copy the score into the cache:\n%1"), tostring(detail))
    elseif kind == "spawn" then
        return _("Cannot start the Verovio process.")
    else
        return T(_("Verovio rendering failed (%1)."), tostring(kind or "internal"))
    end
end

function Score:missingVerovioMessage()
    return _("The Verovio engine is not installed.\nExpected bin/verovio-arm (or bin/verovio) and the vendor/verovio/data resource directory inside the plugin.")
end

--- Renders `file_path` with Verovio.
-- @treturn table|nil page paths, or nil, kind, detail
function Score:renderWithVerovio(file_path, format, cache_dir, setup)
    local width = Screen:getWidth()
    local height = Screen:getHeight()
    local stat = lfs.attributes(file_path)
    if not stat then
        return nil, "copy", "cannot stat " .. file_path
    end
    local size_ok, size_kind, size_value = Verovio.checkInputSize(stat.size)
    if not size_ok then
        return nil, size_kind, size_value
    end

    -- One cache name per (file, mtime, size, screen, layout): changing the
    -- source, the screen size or a layout setting invalidates the pages; the
    -- engine tag keeps Verovio and Lua pages from ever sharing a name.
    local layout = self:getLayout(cache_dir)
    local layout_signature = {}
    for _, definition in ipairs(Verovio.LAYOUT_OPTIONS) do
        layout_signature[#layout_signature + 1] =
            definition.key .. "=" .. tostring(layout[definition.key])
    end
    local hash = md5(string.format("verovio:%s:%s:%s:%dx%d:%s",
        file_path, tostring(stat.modification or 0), tostring(stat.size or 0), width, height,
        table.concat(layout_signature, ",")))
    local base = "score_" .. hash
    local ext = (file_path:match("%.([%w]+)$") or format):lower()
    local input_copy = string.format("%s/%s_in.%s", cache_dir, base, ext)
    local page_prefix = base .. "_p"
    local marker = base .. "_ok"

    -- Reuse the pages of an earlier complete run: opening the same file twice
    -- must not start Verovio again.
    local cached = Verovio.cacheHit(listCacheNames(cache_dir), page_prefix, marker)
    if cached then
        local paths = {}
        for index, name in ipairs(cached) do paths[index] = cache_dir .. "/" .. name end
        paths.truncated_pages = 0
        paths.exit_code = 0
        paths.cached = true
        return paths
    end

    -- Fail before the device does: an almost full cache or /tmp would abort
    -- the render halfway through and leave partial pages behind.
    if not Verovio.checkFreeSpace(freeBytes(cache_dir))
        or not Verovio.checkFreeSpace(freeBytes("/tmp")) then
        return nil, "no_space"
    end

    local copy_err = ffiUtil.copyFile(file_path, input_copy)
    if copy_err then
        return nil, "copy", copy_err
    end

    local notice = showDelayedInfo(_("Rendering score with Verovio…"), RENDER_NOTICE_DELAY)
    local pages, kind, detail = Verovio.render{
        binary = setup.binary,
        resources = setup.resources,
        input = input_copy,
        dir = cache_dir,
        -- Verovio writes <prefix>.svg or <prefix>_001.svg in `dir`, renamed
        -- afterwards to <page_prefix><n>.svg so both engines share the same
        -- page naming.
        prefix = base .. "_raw",
        page_prefix = page_prefix,
        marker = marker,
        format = format,
        width = width,
        height = height,
        layout = layout,
        deps = {
            listdir = function(dir) return listCacheNames(dir) end,
        },
        before_write = function()
            pruneCache(cache_dir)
        end,
    }
    hideDelayedInfo(notice)
    os.remove(input_copy)

    if pages then
        -- Completion marker: a half-written page set is never served as a
        -- cache hit after a crash or a failed rename.
        local file = io.open(cache_dir .. "/" .. marker, "w")
        if file then
            file:write(tostring(#pages) .. "\n")
            file:close()
        end
        pruneCache(cache_dir)
    end
    return pages, kind, detail
end

--- Built-in Lua engine: ABC only.
function Score:renderWithLua(file_path, cache_dir, notices)
    notices = notices or {}

    -- Every error is reported together with the notices already collected,
    -- so a Verovio failure is never silently replaced by a Lua error.
    local function report(message)
        notices[#notices + 1] = message
        self:showMessage(table.concat(notices, "\n\n"))
    end

    local ok, score, parse_err = pcall(AbcParser.parse_file, file_path)
    if not ok then
        report(T(_("Cannot parse ABC file:\n%1"), tostring(score)))
        return
    end
    if not score then
        report(T(_("Cannot read ABC file:\n%1"), tostring(parse_err)))
        return
    end

    local width = Screen:getWidth()
    local height = Screen:getHeight()
    local mtime = lfs.attributes(file_path, "modification") or 0
    local basename = "score_" .. md5(string.format("lua:%s:%s:%dx%d", file_path, tostring(mtime), width, height))
    local opts = {
        width = width,
        height = height,
        margin = 24,
        line_space = math.max(6, math.floor(width / 75)),
        system_pitch = math.max(100, math.floor(height / 7)),
        before_write = function()
            pruneCache(cache_dir)
        end,
    }

    local wrote_ok, svg_paths, write_err = pcall(SvgRenderer.write_files, score, cache_dir, basename, opts)
    if not wrote_ok then
        report(T(_("Cannot render score:\n%1"), tostring(svg_paths)))
        return
    end
    if not svg_paths or #svg_paths == 0 then
        report(T(_("Cannot render score:\n%1"), tostring(write_err)))
        return
    end

    local truncated_pages = svg_paths.truncated_pages or 0
    local truncated_notes = score.truncated_notes or 0
    if truncated_pages > 0 or truncated_notes > 0 then
        notices[#notices + 1] = T(_("Score truncated: %1 page(s) and %2 note(s) omitted."),
            tostring(truncated_pages), tostring(truncated_notes))
    end

    local title = score.title
    if not title or title == "" then
        title = scoreTitle(file_path)
    end
    self:showPages(svg_paths, title, notices)
end

--- Renders a score file with the best available engine.
-- Runs in its own coroutine so the Verovio wait loop can yield to the UI.
function Score:openScoreTask(file_path)
    local cache_dir, cache_err = self:getCacheDir()
    if not cache_dir then
        self:showMessage(T(_("Cannot create score cache:\n%1"), tostring(cache_err)))
        return
    end

    local format = Verovio.formatForPath(file_path)
    if not format then
        self:showMessage(_("Unsupported score file. Supported formats: .abc, .xml, .musicxml, .mei."))
        return
    end

    local engine = self:preferredEngine()
    local setup = self:verovioSetup()

    if engine == "verovio" and setup then
        -- One render at a time: two concurrent Verovio processes would each
        -- take their share of a 249 MB device. The lock is released on every
        -- path, including errors and a crash of the child (then it is stale).
        local lock_path
        local locked, lock_kind, lock_detail = Verovio.acquireLock(cache_dir, {
            pid = currentPid(),
        })
        if not locked then
            if lock_kind == "busy" then
                self:showMessage(self:verovioFailureMessage("busy", lock_detail))
            else
                self:showMessage(T(_("Cannot create the render lock:\n%1"), tostring(lock_detail)))
            end
            return
        end
        lock_path = lock_kind -- success returns (true, path), not (true, nil, path)
        local ok, pages, kind, detail = pcall(function()
            return self:renderWithVerovio(file_path, format, cache_dir, setup)
        end)
        Verovio.releaseLock(lock_path, { pid = currentPid() })
        if not ok then
            self:showMessage(T(_("Cannot render score:\n%1"), tostring(pages)))
            return
        end
        if pages then
            local notices = {}
            local truncated = pages.truncated_pages or 0
            if truncated > 0 then
                notices[#notices + 1] = T(_("Score truncated: %1 page(s) omitted."), tostring(truncated))
            end
            if pages.exit_code and pages.exit_code ~= 0 then
                notices[#notices + 1] = T(_("Verovio reported exit code %1; the score may be incomplete."),
                    tostring(pages.exit_code))
            end
            self:showPages(pages, scoreTitle(file_path), notices)
            return
        end
        -- Verovio failed: report it, then use the Lua engine when possible.
        local message = self:verovioFailureMessage(kind, detail)
        if format == "abc" then
            self:renderWithLua(file_path, cache_dir, { message .. "\n" .. _("Falling back to the built-in Lua engine.") })
        else
            self:showMessage(message)
        end
        return
    end

    if engine == "verovio" then
        -- Verovio is preferred but cannot run (no binary, no resources, or an
        -- unsupported extension): fall back to Lua when the file is an ABC.
        local message = self:missingVerovioMessage()
        if format == "abc" then
            self:renderWithLua(file_path, cache_dir, { message .. "\n" .. _("Falling back to the built-in Lua engine.") })
        else
            self:showMessage(message)
        end
        return
    end

    if format ~= "abc" then
        self:showMessage(_("The built-in Lua engine only reads ABC files.\nInstall the Verovio binary to open MusicXML or MEI files, or pick the Verovio engine in the menu."))
        return
    end
    self:renderWithLua(file_path, cache_dir)
end

--- Entry point: starts openScoreTask() in a coroutine so the process wait
-- loop can yield and keep the UI responsive.
function Score:openScore(file_path)
    local co = coroutine.create(function()
        self:openScoreTask(file_path)
    end)
    UIManager:scheduleIn(0.1, function()
        local ok, err = coroutine.resume(co)
        if not ok then
            self:showMessage(T(_("Cannot render score:\n%1"), tostring(err)))
        end
    end)
end

return Score
