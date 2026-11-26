--[[--
ABC score viewer plugin.

Reads a small subset of ABC notation, turns it into plain SVG pages and
displays them with the standard KOReader image stack.

Everything lives in this plugin directory; remove the directory to restore
the original KOReader state. The only files written outside the source
directory are SVG pages and a small settings file inside
`<data dir>/score_cache/`.
]]

local DataStorage = require("datastorage")
local ImageViewer = require("ui/widget/imageviewer")
local InfoMessage = require("ui/widget/infomessage")
local LuaSettings = require("luasettings")
local PathChooser = require("ui/widget/pathchooser")
local RenderImage = require("ui/renderimage")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local WidgetContainer = require("ui/widget/container/widgetcontainer")
local ffiUtil = require("ffi/util")
local lfs = require("libs/libkoreader-lfs")
local md5 = require("ffi/sha2").md5
local _ = require("gettext")
local T = ffiUtil.template

local AbcParser = require("abc_parser")
local SvgRenderer = require("svg_renderer")

local MAX_CACHE_FILES = 64
local SETTINGS_FILE = "settings.lua"

local Score = WidgetContainer:extend{
    name = "score",
    is_doc_only = false,
}

function Score:init()
    self.ui.menu:registerToMainMenu(self)
end

function Score:addToMainMenu(menu_items)
    menu_items.score_viewer = {
        text = _("ABC score viewer"),
        sorting_hint = "more_tools",
        sub_item_table = {
            {
                text = _("Open an ABC file…"),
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
        },
    }
end

function Score:showError(message)
    UIManager:show(InfoMessage:new{
        text = message,
        show_icon = true,
        timeout = 10,
    })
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
        self:showError(T(_("Cannot create score cache:\n%1"), tostring(cache_err)))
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
            return filename:lower():match("%.abc$") ~= nil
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

function Score:openScore(file_path)
    local ok, score, parse_err = pcall(AbcParser.parse_file, file_path)
    if not ok then
        self:showError(T(_("Cannot parse ABC file:\n%1"), tostring(score)))
        return
    end
    if not score then
        self:showError(T(_("Cannot read ABC file:\n%1"), tostring(parse_err)))
        return
    end

    local cache_dir, cache_err = self:getCacheDir()
    if not cache_dir then
        self:showError(T(_("Cannot create score cache:\n%1"), tostring(cache_err)))
        return
    end

    local width = Screen:getWidth()
    local height = Screen:getHeight()
    local mtime = lfs.attributes(file_path, "modification") or 0
    local basename = "score_" .. md5(string.format("%s:%s:%dx%d", file_path, tostring(mtime), width, height))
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
        self:showError(T(_("Cannot render score:\n%1"), tostring(svg_paths)))
        return
    end
    if not svg_paths or #svg_paths == 0 then
        self:showError(T(_("Cannot render score:\n%1"), tostring(write_err)))
        return
    end

    -- The list-level flag is what ImageViewer honours to free each
    -- BlitBuffer once it is no longer displayed.
    local images = { image_disposable = true }
    for index, svg_path in ipairs(svg_paths) do
        images[index] = function()
            return RenderImage:renderImageFile(svg_path, false, width, height)
        end
    end

    local title = score.title
    if not title or title == "" then
        title = _("ABC score")
    end
    local viewer = ImageViewer:new{
        image = images,
        images_list_nb = #svg_paths,
        fullscreen = true,
        with_title_bar = true,
        title_text = title,
    }
    UIManager:show(viewer)

    local truncated_pages = svg_paths.truncated_pages or 0
    local truncated_notes = score.truncated_notes or 0
    if truncated_pages > 0 or truncated_notes > 0 then
        self:showError(T(_("Score truncated: %1 page(s) and %2 note(s) omitted."),
            tostring(truncated_pages), tostring(truncated_notes)))
    end
end

return Score
