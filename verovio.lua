--[[--
Verovio engine bridge for the score plugin.

The plugin ships no compiled code: a Verovio command line binary is built
separately (see tools/README.md) and placed in `bin/` next to the plugin.
This module detects that binary and its resource directory, builds the
command line, runs it in a background process and collects the SVG pages it
writes.

Everything that touches the outside world (processes, files, time) goes
through an injectable `deps` table, so the whole module can be unit tested
without KOReader and without a Verovio binary.

The module has no KOReader dependency at load time: missing dependencies are
only required when a function that needs them is actually called.
]]

local Verovio = {}

-- Binary names looked up in `<plugin>/bin/`, in this order. `verovio-arm` is
-- the cross compiled Kobo build; `verovio` is the host build used for
-- development, so a developer can drop one in without touching the code.
Verovio.BINARY_NAMES = { "verovio-arm", "verovio" }

-- Optional fully static musl build (tools/build-verovio-nix.sh). Only tried
-- when the user explicitly prefers it: the default glibc build is smaller.
Verovio.STATIC_BINARY_NAME = "verovio-arm-static"

-- Candidate resource directories, relative to the plugin directory. The
-- full Verovio `data/` tree is ~12 MB; a trimmed copy (Bravura + Leipzig +
-- `text/` + `tuning-glyphnames.json`, ~6.5 MB) can be installed instead.
Verovio.RESOURCE_CANDIDATES = {
    "vendor/verovio/data",
    "verovio-data",
    "bin/verovio-data",
}

-- Input formats accepted from the user, indexed by file extension.
Verovio.FORMATS = {
    abc = "abc",
    xml = "musicxml",
    musicxml = "musicxml",
    mei = "mei",
}

-- Verovio page dimensions are expressed in its own units, where the SVG
-- size in pixels is `unit * scale / 100`. A scale of 70 gives a staff space
-- of roughly 5 px on a 600x800 screen, which stays legible on 16 greys.
Verovio.SCALE = 70

-- Page budget: beyond this, the extra SVG files are deleted and the reader
-- is told the score was truncated.
Verovio.MAX_PAGES = 50

-- Seconds before the Verovio process is killed. Generous: a Kobo Mini is
-- roughly two orders of magnitude slower than a development machine.
Verovio.DEFAULT_TIMEOUT = 60

-- Refuse absurd inputs before handing them to Verovio (low-RAM device).
Verovio.MAX_INPUT_SIZE = 8 * 1024 * 1024

local function exists_lfs(path)
    return require("libs/libkoreader-lfs").attributes(path, "mode") ~= nil
end

--- Returns the Verovio input format for a path, or nil.
-- @string path file name or full path
-- @treturn string|nil "abc", "musicxml" or "mei"
function Verovio.formatForPath(path)
    if type(path) ~= "string" then return nil end
    local ext = path:match("%.([%w]+)$")
    if not ext then return nil end
    return Verovio.FORMATS[ext:lower()]
end

--- PathChooser filter helper: true when the file name has a supported extension.
function Verovio.isSupportedPath(path)
    return Verovio.formatForPath(path) ~= nil
end

--- Looks for the Verovio binary inside `<plugin_dir>/bin/`.
-- The candidate order depends on the running architecture, so a development
-- machine can keep both builds around: the ARM one is only tried first on
-- an ARM device where it is the only one that can actually run.
-- @string plugin_dir plugin directory (`self.path` in the plugin)
-- @tparam[opt] function exists predicate, `lfs.attributes` based by default
-- @string[opt] arch `ffi.arch` of the running LuaJIT
-- @tparam[opt] function probe predicate telling whether a binary really runs
--   (used to reject a binary built for another architecture)
-- @bool[opt] prefer_static try `verovio-arm-static` first (default: false)
-- @treturn string|nil full path of the binary
function Verovio.findBinary(plugin_dir, exists, arch, probe, prefer_static)
    if not plugin_dir then return nil end
    exists = exists or exists_lfs
    for _, name in ipairs(Verovio.binaryCandidates(arch, prefer_static)) do
        local path = plugin_dir .. "/bin/" .. name
        if exists(path) and (probe == nil or probe(path)) then
            return path
        end
    end
    return nil
end

--- Binary names to try, in order, for a given architecture.
-- The static build is inserted first only on request, and only on ARM: it
-- is an ARM binary, so on a development machine the host build stays first.
-- @string[opt] arch `ffi.arch`
-- @bool[opt] prefer_static try the musl static build first
-- @treturn table list of file names (a fresh table, safe to mutate)
function Verovio.binaryCandidates(arch, prefer_static)
    local names
    if arch == nil or arch == "arm" then
        names = { "verovio-arm", "verovio" }
    else
        names = { "verovio", "verovio-arm" }
    end
    if prefer_static and (arch == nil or arch == "arm") then
        table.insert(names, 1, Verovio.STATIC_BINARY_NAME)
    end
    return names
end

--- Looks for the Verovio resource directory (`data/`) inside the plugin.
-- @string plugin_dir plugin directory
-- @tparam[opt] function exists predicate, `lfs.attributes` based by default
-- @treturn string|nil full path of the resource directory
function Verovio.findResources(plugin_dir, exists)
    if not plugin_dir then return nil end
    exists = exists or exists_lfs
    for _, name in ipairs(Verovio.RESOURCE_CANDIDATES) do
        local path = plugin_dir .. "/" .. name
        if exists(path) then return path end
    end
    return nil
end

--- Full setup: both a runnable binary and its resources are needed.
-- @bool[opt] prefer_static try `verovio-arm-static` first (default: false)
-- @treturn table|nil `{ binary = ..., resources = ... }`
function Verovio.setup(plugin_dir, exists, arch, probe, prefer_static)
    local binary = Verovio.findBinary(plugin_dir, exists, arch, probe, prefer_static)
    if not binary then return nil end
    local resources = Verovio.findResources(plugin_dir, exists)
    if not resources then return nil end
    return { binary = binary, resources = resources }
end

--- Converts a screen size in pixels to Verovio page units.
-- @int px
-- @treturn int units
function Verovio.pageUnits(px)
    return math.floor(px * 100 / Verovio.SCALE + 0.5)
end

--- Output base name handed to Verovio `-o`. It is always absolute, so the
-- SVG pages land in the plugin cache whatever the process working directory
-- happens to be.
-- @tparam table spec { dir, prefix } or an explicit `output_base`
-- @treturn string base path, without extension
function Verovio.outputBase(spec)
    if spec.output_base then return spec.output_base end
    return spec.dir .. "/" .. spec.prefix
end

--- Builds the Verovio argv list (no shell involved, no quoting needed).
-- @tparam table spec { binary, resources, input, format, width, height, ... }
-- @treturn table argv
function Verovio.buildArgv(spec)
    return {
        spec.binary,
        "-r", spec.resources,
        "-f", spec.format,
        "-t", "svg",
        "-a", -- every page, not only the first one
        "--page-width", tostring(Verovio.pageUnits(spec.width)),
        "--page-height", tostring(Verovio.pageUnits(spec.height)),
        "--scale", tostring(Verovio.SCALE),
        "--header", "none",
        "--footer", "none",
        "-o", Verovio.outputBase(spec),
        spec.input,
    }
end

--- Decodes a raw wait status as returned by `waitpid`.
-- @param status_str raw status as a string, as written by the child process
-- @treturn int|nil exit code (128 + signal number when the process was killed)
function Verovio.decodeExitStatus(status_str)
    local status = tonumber(status_str)
    if not status then return nil end
    local low = status % 256
    -- Bits 0-6 hold the signal number, bit 7 the core dump flag.
    local signal = low % 128
    if signal ~= 0 then return 128 + signal end
    return math.floor(status / 256) % 256
end

--- Keeps the SVG files produced for one rendering, in page order.
-- Verovio writes `base.svg` for a single page and `base_001.svg`,
-- `base_002.svg`, … when `-a` produced several pages.
-- @tparam table names directory listing
-- @string prefix output base name used for the run
-- @treturn table sorted file names
function Verovio.outputPaths(names, prefix)
    local found = {}
    if type(names) ~= "table" then return found end
    for _, name in ipairs(names) do
        if type(name) == "string" and name:sub(1, #prefix) == prefix then
            local rest = name:sub(#prefix + 1):gsub("%.svg$", "")
            if name:match("%.svg$") and (rest == "" or rest:match("^_%d+$")) then
                found[#found + 1] = name
            end
        end
    end
    table.sort(found)
    return found
end

--- Keeps the final page files already present for this source, so a new run
-- producing fewer pages does not leave unreachable pages behind.
-- @tparam table names directory listing
-- @string page_prefix prefix used for the final pages (`…_p`)
-- @treturn table sorted file names
function Verovio.pagePaths(names, page_prefix)
    local found = {}
    if type(names) ~= "table" then return found end
    for _, name in ipairs(names) do
        if type(name) == "string" and name:sub(1, #page_prefix) == page_prefix
            and name:sub(#page_prefix + 1):match("^%d+%.svg$") then
            found[#found + 1] = name
        end
    end
    table.sort(found)
    return found
end

local function resolve_deps(deps)
    deps = deps or {}
    local ffiUtil
    local function ffi_util()
        if not ffiUtil then ffiUtil = require("ffi/util") end
        return ffiUtil
    end
    if not deps.spawn then
        deps.spawn = function(func) return ffi_util().runInSubProcess(func, true) end
    end
    if not deps.execute then
        -- Same call as KOReader's own users of util.execute: the extra nil is
        -- the NULL terminator execl() expects.
        deps.execute = function(argv)
            return ffi_util().execute(unpack(argv, 1, #argv + 1))
        end
    end
    if not deps.writeToFD then
        deps.writeToFD = function(fd, data) ffi_util().writeToFD(fd, data, true) end
    end
    if not deps.readAll then
        deps.readAll = function(fd) return ffi_util().readAllFromFD(fd) end
    end
    if not deps.closeFD then
        -- KOReader exposes no bare close(): an empty write with close_fd does
        -- it. Used after a timeout, when reading the pipe could block forever
        -- on a descriptor inherited by a grandchild that outlived the kill.
        deps.closeFD = function(fd) ffi_util().writeToFD(fd, "", true) end
    end
    if not deps.isDone then
        deps.isDone = function(pid) return ffi_util().isSubProcessDone(pid) end
    end
    if not deps.terminate then
        deps.terminate = function(pid) ffi_util().terminateSubProcess(pid) end
    end
    if not deps.listdir then
        deps.listdir = function(dir)
            local lfs = require("libs/libkoreader-lfs")
            local names = {}
            local ok, iter, dir_obj = pcall(lfs.dir, dir)
            if not ok then return names end
            for name in iter, dir_obj do
                if name ~= "." and name ~= ".." then names[#names + 1] = name end
            end
            return names
        end
    end
    deps.remove = deps.remove or function(path) return os.remove(path) end
    deps.rename = deps.rename or function(from, to) return os.rename(from, to) end
    deps.now = deps.now or os.time
    if not deps.sleep then
        deps.sleep = function(seconds)
            -- Runs inside a coroutine: give the UI a chance to react and to
            -- repaint while Verovio works.
            local co = coroutine.running()
            require("ui/uimanager"):scheduleIn(seconds, function()
                if co then coroutine.resume(co) end
            end)
            coroutine.yield()
        end
    end
    return deps
end

--- Runs Verovio and collects the resulting SVG pages.
--
-- Returns `paths` on success, `nil, kind, detail` on failure where `kind` is
-- one of "spawn", "timeout", "exit", "rename" or "no_output", and `detail`
-- is the exit code for "exit"/"no_output".
--
-- @tparam table spec {
--   binary, resources, input, output_base, format, width, height,
--   dir, prefix (output base name), page_prefix (final `…_pN` base name),
--   timeout, before_write, deps }
-- @treturn table|nil list of page paths; the table carries
--   `truncated_pages` and `exit_code` fields
function Verovio.render(spec)
    local deps = resolve_deps(spec.deps)

    -- Drop the output of a previous run for the same source: the new run may
    -- produce fewer pages, and leftovers would be displayed as stale pages.
    local listing = deps.listdir(spec.dir)
    for _, name in ipairs(Verovio.outputPaths(listing, spec.prefix)) do
        deps.remove(spec.dir .. "/" .. name)
    end
    for _, name in ipairs(Verovio.pagePaths(listing, spec.page_prefix)) do
        deps.remove(spec.dir .. "/" .. name)
    end
    if spec.before_write then spec.before_write() end

    local argv = Verovio.buildArgv(spec)
    local pid, read_fd = deps.spawn(function(_, write_fd)
        -- The parent's runInSubProcess always exits with 0, so the real exit
        -- status of the child we fork here is sent back through the pipe.
        local status = deps.execute(argv)
        deps.writeToFD(write_fd, tostring(status))
    end)
    if not pid then
        return nil, "spawn"
    end

    local timeout = spec.timeout or Verovio.DEFAULT_TIMEOUT
    local started = deps.now()
    local timed_out = false
    local budget_exceeded = false
    local excess_seen = 0
    while not deps.isDone(pid) do
        -- Verovio's command line has no page count option: the only way to
        -- stop a 500-page score from filling the cache is to watch the files
        -- it writes. Do it on every poll, so the process is killed as soon
        -- as the 51st page appears instead of after the whole score.
        local produced_now = #Verovio.outputPaths(deps.listdir(spec.dir), spec.prefix)
        if produced_now > Verovio.MAX_PAGES then
            budget_exceeded = true
            excess_seen = produced_now - Verovio.MAX_PAGES
            deps.terminate(pid)
            local deadline = deps.now() + 5
            while not deps.isDone(pid) and deps.now() < deadline do
                deps.sleep(0.05)
            end
            break
        end
        if deps.now() - started > timeout then
            timed_out = true
            deps.terminate(pid)
            local deadline = deps.now() + 5
            while not deps.isDone(pid) and deps.now() < deadline do
                deps.sleep(0.05)
            end
            break
        end
        deps.sleep(0.1)
    end
    if timed_out then
        -- Drop the partial raw SVG pages: the run failed, they are temporary
        -- files and must not stay in the cache (a repeated timeout would
        -- otherwise fill the device).
        for _, name in ipairs(Verovio.outputPaths(deps.listdir(spec.dir), spec.prefix)) do
            deps.remove(spec.dir .. "/" .. name)
        end
        deps.closeFD(read_fd)
        return nil, "timeout"
    end
    local exit_code
    if budget_exceeded then
        -- The child was killed while writing: reading the pipe could block on
        -- a process that outlived the kill. The produced pages are still
        -- collected, the excess is dropped below.
        deps.closeFD(read_fd)
    else
        exit_code = Verovio.decodeExitStatus(deps.readAll(read_fd))
    end

    -- Verovio wrote `prefix.svg` or `prefix_NNN.svg`: rename them to the
    -- `page_prefix<N>.svg` scheme used by the Lua renderer, so the cache
    -- stays uniform and the page order is explicit.
    local produced = Verovio.outputPaths(deps.listdir(spec.dir), spec.prefix)
    local pages = {}
    local truncated = excess_seen
    for index, name in ipairs(produced) do
        if index > Verovio.MAX_PAGES then
            deps.remove(spec.dir .. "/" .. name)
        else
            local destination = string.format("%s/%s%d.svg", spec.dir, spec.page_prefix, index)
            local ok, err = deps.rename(spec.dir .. "/" .. name, destination)
            if not ok then
                return nil, "rename", err
            end
            pages[#pages + 1] = destination
        end
    end

    if #pages == 0 then
        if exit_code and exit_code ~= 0 then
            return nil, "exit", exit_code
        end
        return nil, "no_output", exit_code
    end

    if #produced > Verovio.MAX_PAGES then
        truncated = math.max(truncated, #produced - Verovio.MAX_PAGES)
    end
    pages.truncated_pages = truncated
    pages.exit_code = exit_code
    pages.page_budget_exceeded = budget_exceeded
    return pages
end

return Verovio
