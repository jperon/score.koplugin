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

-- Layout options exposed to the user, in the order they are appended to the
-- command line. Bounds and defaults come from Verovio 6.4.1 (`options.cpp`);
-- all values are expressed in MEI units, not pixels. Keeping one definition
-- table makes the argv deterministic and lets the menu and the cache hash use
-- exactly the same keys, defaults and bounds.
Verovio.LAYOUT_OPTIONS = {
    { key = "spacing_staff", option = "--spacing-staff", default = 12, min = 0, max = 48 },
    { key = "spacing_system", option = "--spacing-system", default = 4, min = 0, max = 48 },
    { key = "page_margin_top", option = "--page-margin-top", default = 50, min = 0, max = 500 },
    { key = "page_margin_bottom", option = "--page-margin-bottom", default = 50, min = 0, max = 500 },
    { key = "page_margin_left", option = "--page-margin-left", default = 50, min = 0, max = 500 },
    { key = "page_margin_right", option = "--page-margin-right", default = 50, min = 0, max = 500 },
}

-- Returns the integer CLI value for one layout key, or nil when the setting
-- is missing or unusable (in which case Verovio's own default applies).
local function layoutArgValue(definition, value)
    local number = tonumber(value)
    if not number or number ~= number then return nil end
    number = math.max(definition.min, math.min(definition.max, number))
    return tostring(math.floor(number + 0.5))
end

-- Page budget: beyond this, the extra SVG files are deleted and the reader
-- is told the score was truncated.
Verovio.MAX_PAGES = 50

-- Seconds before the Verovio process is killed. Generous: a Kobo Mini is
-- roughly two orders of magnitude slower than a development machine.
Verovio.DEFAULT_TIMEOUT = 60

-- Hard input cap, in bytes. Measured on the development machine: peak RSS
-- grows by roughly 0.1 MB per input KB (40 KB MusicXML -> 17 MB, 400 KB ->
-- 54 MB, 1.7 MB -> 190 MB). 256 KB keeps the worst case near 40 MB RSS, at
-- one third of the memory cap below. Minuit.xml (1.7 MB, 88 pages) is far
-- above it and is refused before Verovio is started.
Verovio.MAX_INPUT_SIZE = 256 * 1024

-- Address-space cap, in kilobytes, applied to the child process with
-- setrlimit(RLIMIT_AS) *before* exec: Verovio can then only die on itself
-- (ENOMEM/SIGSEGV), never through an OOM-kill that would also take KOReader
-- down. A Kobo Mini has 249 MB without swap. Measured worst case for an
-- input at MAX_INPUT_SIZE is ~40 MB RSS (57 MB address space for a 400 KB
-- file), so 96 MB leaves a wide margin for the ARM build while reserving
-- ~150 MB for KOReader and the rest of the system.
Verovio.MEMORY_LIMIT_KB = 96 * 1024

-- A lock older than this, or whose PID is dead, is considered stale and is
-- replaced. Longer than any legitimate render (MAX_PAGES at DEFAULT_TIMEOUT).
Verovio.LOCK_STALE_SECONDS = 600
Verovio.LOCK_FILE = "render.lock"

-- Free space required in the cache directory and in /tmp before starting.
-- 50 pages of about 65 KB plus the input copy stay well below this.
Verovio.MIN_FREE_BYTES = 4 * 1024 * 1024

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

--- Refuses an input the plugin cannot hold in memory.
-- @int size input size in bytes
-- @treturn boolean|nil true when accepted, nil on refusal
-- @treturn string|nil error kind ("stat" or "too_large")
-- @treturn int|nil offending size
function Verovio.checkInputSize(size)
    if type(size) ~= "number" then return nil, "stat" end
    if size > Verovio.MAX_INPUT_SIZE then return nil, "too_large", size end
    return true
end

--- Whether `free_bytes` is enough to start a render.
-- @int|nil free_bytes free space in bytes (nil: cannot know, accept)
-- @treturn boolean
function Verovio.checkFreeSpace(free_bytes)
    if type(free_bytes) ~= "number" then return true end
    return free_bytes >= Verovio.MIN_FREE_BYTES
end

--- Caps the address space of the current process with setrlimit(RLIMIT_AS).
-- Called in the child, before exec, so a runaway Verovio is killed by the
-- kernel on its own memory allocation instead of triggering the OOM killer.
-- @int[opt] limit_kb address-space cap, default MEMORY_LIMIT_KB
-- @treturn boolean true on success
-- @treturn string|nil error kind ("ffi", "setrlimit")
function Verovio.applyMemoryLimit(limit_kb)
    local ok, ffi = pcall(require, "ffi")
    if not ok then return false, "ffi" end
    pcall(ffi.cdef, [[
        struct rlimit { unsigned long rlim_cur; unsigned long rlim_max; };
        int setrlimit(int resource, const struct rlimit *rlim);
    ]])
    local limit = (limit_kb or Verovio.MEMORY_LIMIT_KB) * 1024
    local rlim = ffi.new("struct rlimit")
    rlim.rlim_cur = limit
    rlim.rlim_max = limit
    -- RLIMIT_AS is 9 on Linux, including 32-bit ARM.
    if ffi.C.setrlimit(9, rlim) ~= 0 then return false, "setrlimit" end
    return true
end

--- Changes the working directory of the current process. Called in the child,
-- before exec, so a bare `-o` base lands in the cache even when the cache
-- path contains a dot (Verovio 6.4.1 truncates `-o` at the first dot).
-- @string path directory to enter
-- @treturn boolean true on success
function Verovio.chdir(path)
    local ok, ffi = pcall(require, "ffi")
    if not ok then return false end
    pcall(ffi.cdef, "int chdir(const char *path);")
    return ffi.C.chdir(path) == 0
end

local function read_file(path)
    local file = io.open(path, "r")
    if not file then return nil end
    local data = file:read("*a")
    file:close()
    return data
end

local function write_file(path, data)
    local file, err = io.open(path, "w")
    if not file then return nil, err end
    file:write(data)
    file:close()
    return true
end

local function remove_file(path)
    return os.remove(path) and true or false
end

--- Whether a process with this PID is still alive (signal 0 probe).
function Verovio.pidAlive(pid)
    if type(pid) ~= "number" or pid <= 0 then return false end
    local ok, ffi = pcall(require, "ffi")
    if ok then
        pcall(ffi.cdef, "int kill(int pid, int sig);")
        return ffi.C.kill(pid, 0) == 0
    end
    local has_lfs, lfs = pcall(require, "libs/libkoreader-lfs")
    return has_lfs and lfs.attributes("/proc/" .. pid) ~= nil
end

--- Takes the single-render lock inside the cache directory.
-- The file holds `<pid> <timestamp>`. An existing lock is honoured only when
-- its PID is alive and it is younger than `stale_seconds`; otherwise it is
-- considered left over by a crash and replaced.
-- @string dir cache directory
-- @tparam[opt] table opts { now, pid, stale_seconds, readFile, writeFile,
--   removeFile, pidAlive }
-- @treturn boolean|nil true when acquired
-- @treturn string|nil "busy" or "write"
-- @treturn table|string|nil lock details (busy) or the error (write)
function Verovio.acquireLock(dir, opts)
    opts = opts or {}
    local now = opts.now or os.time()
    local pid = opts.pid or 0
    local stale = opts.stale_seconds or Verovio.LOCK_STALE_SECONDS
    local read_fn = opts.readFile or read_file
    local write_fn = opts.writeFile or write_file
    local remove_fn = opts.removeFile or remove_file
    local alive_fn = opts.pidAlive or Verovio.pidAlive
    local path = dir .. "/" .. Verovio.LOCK_FILE

    local content = read_fn(path)
    if content then
        local old_pid, old_ts = content:match("^%s*(%d+)%s+(%d+)")
        old_pid = tonumber(old_pid)
        old_ts = tonumber(old_ts)
        local age = old_ts and (now - old_ts) or math.huge
        local alive = old_pid ~= nil and alive_fn(old_pid)
        if old_ts and age <= stale and alive then
            return nil, "busy", { pid = old_pid, since = old_ts }
        end
        remove_fn(path)
    end

    local ok, err = write_fn(path, string.format("%d %d\n", pid, now))
    if not ok then return nil, "write", err end
    return true, path
end

--- Releases a lock, but only when it is still owned by `opts.pid`.
-- @string path lock file path; a non-string path (e.g. a failed acquire) is a
-- no-op returning false, so a caller cannot crash in io.open here
-- @tparam[opt] table opts { pid, readFile, removeFile }
-- @treturn boolean
function Verovio.releaseLock(path, opts)
    if type(path) ~= "string" then return false end
    opts = opts or {}
    local read_fn = opts.readFile or read_file
    local remove_fn = opts.removeFile or remove_file
    local content = read_fn(path)
    if not content then return true end
    local owner = tonumber(content:match("^%s*(%d+)"))
    if owner and opts.pid and owner ~= opts.pid then return false end
    return remove_fn(path)
end

--- Pages of an earlier successful run, when its completion marker is present.
-- @tparam table names cache directory listing
-- @string page_prefix prefix of the final pages
-- @string marker_name marker written after a complete render
-- @treturn table|nil sorted page paths, or nil when the cache is incomplete
function Verovio.cacheHit(names, page_prefix, marker_name)
    if type(names) ~= "table" then return nil end
    local marked = false
    for _, name in ipairs(names) do
        if name == marker_name then marked = true break end
    end
    if not marked then return nil end
    local pages = Verovio.pagePaths(names, page_prefix)
    if #pages == 0 then return nil end
    return pages
end

--- Converts a screen size in pixels to Verovio page units.
-- @int px
-- @treturn int units
function Verovio.pageUnits(px)
    return math.floor(px * 100 / Verovio.SCALE + 0.5)
end

--- Output base name handed to Verovio `-o`. The child runs in `spec.dir`, so
-- this is the bare prefix: an absolute path containing a dot (the Kobo cache
-- lives under `/mnt/onboard/.adds/`) would be truncated by Verovio 6.4.1.
-- @tparam table spec { dir, prefix } or an explicit `output_base`
-- @treturn string base name, without extension
function Verovio.outputBase(spec)
    if spec.output_base then return spec.output_base end
    return spec.prefix
end

--- Builds the Verovio argv list (no shell involved, no quoting needed).
-- @tparam table spec { binary, resources, input, format, width, height, layout, ... }
-- @treturn table argv
function Verovio.buildArgv(spec)
    local argv = {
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
    }
    if type(spec.layout) == "table" then
        for _, definition in ipairs(Verovio.LAYOUT_OPTIONS) do
            local value = layoutArgValue(definition, spec.layout[definition.key])
            if value then
                argv[#argv + 1] = definition.option
                argv[#argv + 1] = value
            end
        end
    end
    argv[#argv + 1] = "-o"
    argv[#argv + 1] = Verovio.outputBase(spec)
    argv[#argv + 1] = spec.input
    return argv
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
    deps.applyMemoryLimit = deps.applyMemoryLimit or Verovio.applyMemoryLimit
    deps.chdir = deps.chdir or Verovio.chdir
    deps.currentdir = deps.currentdir or function()
        return require("libs/libkoreader-lfs").currentdir()
    end
    if not deps.sleep then
        deps.sleep = function(seconds)
            -- Runs inside a coroutine: give the UI a chance to react and to
            -- repaint while Verovio works.
            local co = coroutine.running()
            require("ui/uimanager"):scheduleIn(seconds, function()
                if co then
                    local ok, err = coroutine.resume(co)
                    if not ok then
                        require("logger").err("Score:", err)
                        local InfoMessage = require("ui/widget/infomessage")
                        require("ui/uimanager"):show(InfoMessage:new{
                            text = "Cannot render score:\n" .. tostring(err),
                        })
                    end
                end
            end)
            coroutine.yield()
        end
    end
    return deps
end

--- Runs Verovio and collects the resulting SVG pages.
--
-- Returns `paths` on success, `nil, kind, detail` on failure where `kind` is
-- one of "prefix", "spawn", "timeout", "exit", "rename", "limit", "chdir" or
-- "no_output", and `detail` is the exit code for "exit"/"no_output".
--
-- @tparam table spec {
--   binary, resources, input, output_base, format, width, height,
--   dir, prefix (output base name), page_prefix (final `…_pN` base name),
--   timeout, before_write, deps }
-- @treturn table|nil list of page paths; the table carries
--   `truncated_pages` and `exit_code` fields
function Verovio.render(spec)
    -- The child runs in `spec.dir` and `-o` is a bare file name: a prefix
    -- containing a dot or a separator would not designate one page base.
    if type(spec.prefix) ~= "string" or spec.prefix == ""
        or spec.prefix:find("[./]") then
        return nil, "prefix"
    end
    local deps = resolve_deps(spec.deps)

    -- The child changes directory before exec: paths that stay relative in
    -- argv would be resolved against the cache rather than the parent's cwd
    -- (on the Kobo `setup.binary` is `plugins/score.koplugin/bin/verovio-arm`).
    local function absolute_in_parent(path)
        if type(path) ~= "string" or path:sub(1, 1) == "/" then return path end
        return deps.currentdir() .. "/" .. path
    end
    local child_spec = {}
    for key, value in pairs(spec) do child_spec[key] = value end
    child_spec.binary = absolute_in_parent(spec.binary)
    child_spec.resources = absolute_in_parent(spec.resources)
    child_spec.input = absolute_in_parent(spec.input)

    -- Drop the output of a previous run for the same source: the new run may
    -- produce fewer pages, and leftovers would be displayed as stale pages.
    local listing = deps.listdir(spec.dir)
    for _, name in ipairs(Verovio.outputPaths(listing, spec.prefix)) do
        deps.remove(spec.dir .. "/" .. name)
    end
    for _, name in ipairs(Verovio.pagePaths(listing, spec.page_prefix)) do
        deps.remove(spec.dir .. "/" .. name)
    end
    if spec.marker then deps.remove(spec.dir .. "/" .. spec.marker) end
    if spec.before_write then spec.before_write() end

    local argv = Verovio.buildArgv(child_spec)
    local pid, read_fd = deps.spawn(function(_, write_fd)
        -- The parent's runInSubProcess always exits with 0, so the real exit
        -- status of the child we fork here is sent back through the pipe.
        -- The address-space cap is set here, in the child, before exec: a
        -- Verovio that tries to grow past it dies on its own allocation
        -- instead of taking KOReader down with an OOM-kill.
        local limited = deps.applyMemoryLimit(spec.memory_limit or Verovio.MEMORY_LIMIT_KB)
        if not limited then
            deps.writeToFD(write_fd, "-1")
            return
        end
        if not deps.chdir(spec.dir) then
            deps.writeToFD(write_fd, "-2")
            return
        end
        local status = deps.execute(argv)
        deps.writeToFD(write_fd, tostring(status))
    end)
    if not pid then
        return nil, "spawn"
    end

    -- The read end must be closed and the child reaped on every path. A leaked
    -- read_fd is what kept KOReader polling a pipe whose writer was gone and
    -- printed thousands of "Broken pipe" errors.
    local function close_pipe()
        if read_fd then
            deps.closeFD(read_fd)
            read_fd = nil
        end
    end
    local function reap()
        local deadline = deps.now() + 5
        while not deps.isDone(pid) and deps.now() < deadline do
            deps.sleep(0.05)
        end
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
            reap()
            break
        end
        if deps.now() - started > timeout then
            timed_out = true
            deps.terminate(pid)
            reap()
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
        close_pipe()
        reap()
        return nil, "timeout"
    end
    local exit_code
    local raw_status
    if budget_exceeded then
        -- The child was killed while writing: reading the pipe could block on
        -- a process that outlived the kill. The produced pages are still
        -- collected, the excess is dropped below.
        close_pipe()
        reap()
    else
        -- readAllFromFD() closes the descriptor itself.
        raw_status = deps.readAll(read_fd)
        read_fd = nil
        exit_code = Verovio.decodeExitStatus(raw_status)
        if raw_status and raw_status:match("^%s*%-1%s*$") then
            return nil, "limit"
        end
        if raw_status and raw_status:match("^%s*%-2%s*$") then
            return nil, "chdir"
        end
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
