-- Unit tests for the Verovio bridge.
--
-- Self-contained like the other plugin tests: the module is loaded with
-- dofile(), and every side effect (process, files, time) goes through the
-- injectable `deps` table, so no Verovio binary and no KOReader are needed:
--
--     cd plugins/score.koplugin && busted test/

local this_file = debug.getinfo(1, "S").source:gsub("^@", "")
local test_dir = this_file:match("^(.*)/[^/]+$") or "."
local plugin_dir = test_dir .. "/.."

local Verovio = dofile(plugin_dir .. "/verovio.lua")

local function spec_with(overrides)
    local spec = {
        binary = "/plugin/bin/verovio-arm",
        resources = "/plugin/vendor/verovio/data",
        input = "/cache/score_abc_in.abc",
        dir = "/cache",
        prefix = "score_abc_raw",
        page_prefix = "score_abc_p",
        format = "abc",
        width = 600,
        height = 800,
        timeout = 5,
    }
    for key, value in pairs(overrides or {}) do spec[key] = value end
    return spec
end

-- Builds a fake dependency set. `opts.names` is the directory listing,
-- `opts.status` the raw wait status written by the child if the injected
-- `execute` is not used.
local function fake_deps(opts)
    opts = opts or {}
    local calls = {
        spawn = 0,
        sleep = 0,
        terminate = 0,
        removed = {},
        renamed = {},
        executed = nil,
        written = nil,
        child = {}, -- child-side operations, in the order they happened
    }
    local names = {}
    for index, name in ipairs(opts.names or {}) do names[index] = name end
    local clock = 0
    local deps = {
        spawn = function(func)
            calls.spawn = calls.spawn + 1
            if opts.spawn_fails then return nil end
            if func and not opts.skip_child then
                func(4242, 9)
            end
            return 4242, 9
        end,
        applyMemoryLimit = function(limit)
            calls.memory_limit = limit
            return opts.limit_fails ~= true
        end,
        chdir = function(path)
            calls.child[#calls.child + 1] = { op = "chdir", path = path }
            if opts.chdir_fails then return false, "no such directory" end
            return true
        end,
        currentdir = opts.currentdir,
        execute = function(argv)
            calls.executed = argv
            calls.child[#calls.child + 1] = { op = "execute", argv = argv }
            return tonumber(opts.status or "0")
        end,
        writeToFD = function(fd, data)
            calls.written = data
            calls.write_fd = fd
            calls.child[#calls.child + 1] = { op = "write", data = data }
        end,
        readAll = function(fd)
            calls.read_fd = fd
            calls.read_all = (calls.read_all or 0) + 1
            if calls.written then return calls.written end
            return opts.status or "0"
        end,
        closeFD = function(fd)
            calls.closed_fd = fd
            calls.closed = (calls.closed or 0) + 1
        end,
        isDone = function()
            if opts.is_done then return opts.is_done(calls) end
            if opts.never_done then return false end
            return true
        end,
        terminate = function()
            calls.terminate = calls.terminate + 1
        end,
        sleep = function()
            calls.sleep = calls.sleep + 1
        end,
        listdir = function()
            if opts.listdir_func then return opts.listdir_func(calls) end
            return names
        end,
        remove = function(path) calls.removed[#calls.removed + 1] = path end,
        rename = function(from, to)
            if opts.rename_fails then return nil, "boom" end
            calls.renamed[#calls.renamed + 1] = { from = from, to = to }
            return true
        end,
        now = function()
            clock = clock + (opts.clock_step or 0)
            return clock
        end,
    }
    return deps, calls
end

describe("Verovio input formats", function()
    it("maps supported extensions to a Verovio --from value", function()
        assert.are.equal("abc", Verovio.formatForPath("/books/duo.abc"))
        assert.are.equal("abc", Verovio.formatForPath("duo.ABC"))
        assert.are.equal("musicxml", Verovio.formatForPath("/books/duo.xml"))
        assert.are.equal("musicxml", Verovio.formatForPath("/books/duo.musicxml"))
        assert.are.equal("mei", Verovio.formatForPath("/books/duo.mei"))
        assert.are.equal("mei", Verovio.formatForPath("/books/duo.MEI"))
    end)

    it("rejects other extensions and non-strings", function()
        assert.is_nil(Verovio.formatForPath("/books/duo.txt"))
        assert.is_nil(Verovio.formatForPath("/books/duo.krn"))
        assert.is_nil(Verovio.formatForPath("/books/duo"))
        assert.is_nil(Verovio.formatForPath(nil))
        assert.is_false(Verovio.isSupportedPath("/books/duo.pdf"))
        assert.is_true(Verovio.isSupportedPath("/books/duo.xml"))
    end)
end)

describe("Verovio binary and resource detection", function()
    local function exists_in(files)
        return function(path)
            for _, file in ipairs(files) do
                if file == path then return true end
            end
            return false
        end
    end

    it("prefers the ARM build over the host build", function()
        local exists = exists_in{ "/p/bin/verovio-arm", "/p/bin/verovio" }
        assert.are.equal("/p/bin/verovio-arm", Verovio.findBinary("/p", exists, "arm"))
        assert.are.equal("/p/bin/verovio", Verovio.findBinary("/p", exists_in{ "/p/bin/verovio" }, "arm"))
        -- Everywhere else the host build is tried first, so a development
        -- machine can keep both binaries side by side.
        assert.are.equal("/p/bin/verovio", Verovio.findBinary("/p", exists, "x86"))
        assert.are.equal("/p/bin/verovio-arm", Verovio.findBinary("/p", exists_in{ "/p/bin/verovio-arm" }, "x86"))
    end)

    it("prefers the static musl build only when asked", function()
        local exists = exists_in{ "/p/bin/verovio-arm-static", "/p/bin/verovio-arm" }
        -- Default: the smaller glibc build, even when both are installed.
        assert.are.equal("/p/bin/verovio-arm", Verovio.findBinary("/p", exists, "arm"))
        assert.are.equal("/p/bin/verovio-arm-static",
            Verovio.findBinary("/p", exists, "arm", nil, true))
        -- No static build on disk: fall back to the glibc one.
        assert.are.equal("/p/bin/verovio-arm",
            Verovio.findBinary("/p", exists_in{ "/p/bin/verovio-arm" }, "arm", nil, true))
        -- The static variant is ARM only: never tried on another host.
        assert.are.equal("/p/bin/verovio",
            Verovio.findBinary("/p", exists_in{ "/p/bin/verovio", "/p/bin/verovio-arm-static" },
                "x86", nil, true))
    end)

    it("does not leak the static preference into the default order", function()
        assert.are.same({ "verovio-arm", "verovio" }, Verovio.binaryCandidates("arm"))
        assert.are.same({ "verovio-arm-static", "verovio-arm", "verovio" },
            Verovio.binaryCandidates("arm", true))
        assert.are.same({ "verovio", "verovio-arm" }, Verovio.binaryCandidates("x86", true))
        -- A returned table can be mutated without touching the module list.
        Verovio.binaryCandidates("arm", true)[1] = "corrupted"
        assert.are.same({ "verovio-arm", "verovio" }, Verovio.binaryCandidates("arm"))
    end)

    it("reports a missing binary", function()
        assert.is_nil(Verovio.findBinary("/p", exists_in{}))
        assert.is_nil(Verovio.findBinary(nil, exists_in{}))
    end)

    it("finds the resource directory in the documented places", function()
        assert.are.equal("/p/vendor/verovio/data",
            Verovio.findResources("/p", exists_in{ "/p/vendor/verovio/data" }))
        assert.are.equal("/p/verovio-data",
            Verovio.findResources("/p", exists_in{ "/p/verovio-data" }))
        assert.is_nil(Verovio.findResources("/p", exists_in{ "/p/data" }))
    end)

    it("requires both a binary and its resources", function()
        local complete = exists_in{ "/p/bin/verovio-arm", "/p/vendor/verovio/data" }
        local setup = Verovio.setup("/p", complete)
        assert.are.equal("/p/bin/verovio-arm", setup.binary)
        assert.are.equal("/p/vendor/verovio/data", setup.resources)
        -- No binary: nothing to run, even with resources installed.
        assert.is_nil(Verovio.setup("/p", exists_in{ "/p/vendor/verovio/data" }))
        -- Binary but no resources: Verovio cannot load its fonts.
        assert.is_nil(Verovio.setup("/p", exists_in{ "/p/bin/verovio-arm" }))
        assert.is_nil(Verovio.setup(nil, complete))
    end)
end)

describe("Verovio command line", function()
    it("passes the input format and the resource directory explicitly", function()
        local argv = Verovio.buildArgv(spec_with{ format = "musicxml" })
        local joined = table.concat(argv, " ")
        assert.are.equal("/plugin/bin/verovio-arm", argv[1])
        assert.is_truthy(joined:find("-r /plugin/vendor/verovio/data", 1, true))
        assert.is_truthy(joined:find("-f musicxml", 1, true))
        assert.is_truthy(joined:find("-t svg", 1, true))
        -- The child runs in the cache dir: a dotted cache path would make
        -- Verovio 6.4.1 truncate -o at the first dot, so -o stays relative.
        assert.is_truthy(joined:find("-o score_abc_raw", 1, true))
        assert.are.equal("/cache/score_abc_in.abc", argv[#argv])
    end)

    it("writes a bare output base, since the child chdirs into the cache dir", function()
        local spec = spec_with{}
        assert.are.equal("score_abc_raw", Verovio.outputBase(spec))
        assert.are.equal("/elsewhere/x", Verovio.outputBase(spec_with{ output_base = "/elsewhere/x" }))
    end)

    it("renders every page with a screen-sized page box", function()
        local argv = Verovio.buildArgv(spec_with{})
        local joined = table.concat(argv, " ")
        assert.is_truthy(joined:find(" -a ", 1, true))
        assert.are.equal(857, Verovio.pageUnits(600))
        assert.are.equal(1143, Verovio.pageUnits(800))
        assert.is_truthy(joined:find("--page-width 857", 1, true))
        assert.is_truthy(joined:find("--page-height 1143", 1, true))
        assert.is_truthy(joined:find("--scale 70", 1, true))
    end)

    it("keeps a hostile file name in a single argv element", function()
        -- Arguments are passed to execl(), never to a shell: a file whose
        -- name contains shell metacharacters stays one opaque argument.
        local hostile = "/cache/x; rm -rf ~.abc"
        local argv = Verovio.buildArgv(spec_with{ input = hostile })
        assert.are.equal(hostile, argv[#argv])
        assert.is_nil(argv[#argv + 1])
    end)

    it("decodes the raw wait status written by the child", function()
        assert.are.equal(0, Verovio.decodeExitStatus("0"))
        assert.are.equal(1, Verovio.decodeExitStatus("256"))
        assert.are.equal(7, Verovio.decodeExitStatus("1792"))
        assert.are.equal(137, Verovio.decodeExitStatus("9")) -- killed by SIGKILL
        assert.are.equal(139, Verovio.decodeExitStatus("139")) -- SIGSEGV, core dumped
        assert.are.equal(139, Verovio.decodeExitStatus("11")) -- SIGSEGV, no core
        assert.is_nil(Verovio.decodeExitStatus(""))
        assert.is_nil(Verovio.decodeExitStatus(nil))
    end)
end)

describe("Verovio layout options", function()
    local function optionValue(argv, option)
        for index, arg in ipairs(argv) do
            if arg == option then return argv[index + 1], index end
        end
    end

    it("adds all six layout options before -o, in LAYOUT_OPTIONS order", function()
        local layout = {
            spacing_staff = 20,
            spacing_system = 12,
            page_margin_top = 10,
            page_margin_bottom = 11,
            page_margin_left = 12,
            page_margin_right = 13,
        }
        assert.are.equal(6, #Verovio.LAYOUT_OPTIONS)
        local argv = Verovio.buildArgv(spec_with{ layout = layout })
        local output_index
        for index, arg in ipairs(argv) do
            if arg == "-o" then output_index = index break end
        end
        assert.is_number(output_index)
        local previous = 0
        for _, definition in ipairs(Verovio.LAYOUT_OPTIONS) do
            local value, index = optionValue(argv, definition.option)
            assert.are.equal(tostring(layout[definition.key]), value)
            assert.is_true(index > previous)
            assert.is_true(index + 1 < output_index)
            previous = index + 1
        end
    end)

    it("clamps and rounds layout values, and emits only the keys present", function()
        local argv = Verovio.buildArgv(spec_with{ layout = {
            spacing_staff = 100,
            spacing_system = -3,
            page_margin_top = 10.6,
            page_margin_bottom = "42",
            page_margin_left = 2.4,
            page_margin_right = 1.5,
        } })
        assert.are.equal("48", optionValue(argv, "--spacing-staff"))
        assert.are.equal("0", optionValue(argv, "--spacing-system"))
        assert.are.equal("11", optionValue(argv, "--page-margin-top"))
        assert.are.equal("42", optionValue(argv, "--page-margin-bottom"))
        assert.are.equal("2", optionValue(argv, "--page-margin-left"))
        assert.are.equal("2", optionValue(argv, "--page-margin-right"))

        local partial = Verovio.buildArgv(spec_with{ layout = { spacing_system = 7 } })
        assert.are.equal("7", optionValue(partial, "--spacing-system"))
        assert.is_nil(optionValue(partial, "--spacing-staff"))
        assert.is_nil(optionValue(partial, "--page-margin-top"))
    end)

    it("keeps the old argv when no layout is given", function()
        local expected = {
            "/plugin/bin/verovio-arm",
            "-r", "/plugin/vendor/verovio/data",
            "-f", "abc",
            "-t", "svg",
            "-a",
            "--page-width", "857",
            "--page-height", "1143",
            "--scale", "70",
            "--header", "none",
            "--footer", "none",
            "-o", "score_abc_raw",
            "/cache/score_abc_in.abc",
        }
        assert.are.same(expected, Verovio.buildArgv(spec_with{}))
    end)
end)

describe("Verovio child working directory", function()
    it("chdirs into a dotted cache dir before executing with a relative -o base", function()
        -- /mnt/onboard/.adds/koreader/score_cache: Verovio 6.4.1 truncates an
        -- absolute -o at the first dot and writes to /mnt/onboard/.svg.
        local dir = "/mnt/onboard/.adds/koreader/score_cache"
        local deps, calls = fake_deps{ names = { "score_abc_raw.svg" } }
        local spec = spec_with{ deps = deps, dir = dir }
        assert(Verovio.render(spec))
        local base_index
        for index, arg in ipairs(calls.executed) do
            if arg == "-o" then base_index = index break end
        end
        assert.is_number(base_index)
        assert.are.equal("score_abc_raw", calls.executed[base_index + 1])
        assert.are.equal("chdir", calls.child[1].op)
        assert.are.equal(dir, calls.child[1].path)
        assert.are.equal("execute", calls.child[2].op)
    end)

    it("makes relative binary, resources and input absolute in argv", function()
        local cwd = "/mnt/onboard/.adds/koreader"
        local deps, calls = fake_deps{
            names = { "score_abc_raw.svg" },
            currentdir = function() return cwd end,
        }
        local spec = spec_with{
            deps = deps,
            binary = "plugins/score.koplugin/bin/verovio-arm",
            resources = "plugins/score.koplugin/vendor/verovio/data",
            input = "score_cache/score_abc_in.abc",
            dir = cwd .. "/score_cache",
        }
        assert(Verovio.render(spec))
        assert.are.equal(cwd .. "/plugins/score.koplugin/bin/verovio-arm", calls.executed[1])
        assert.are.equal(cwd .. "/plugins/score.koplugin/vendor/verovio/data", calls.executed[3])
        assert.are.equal(cwd .. "/score_cache/score_abc_in.abc", calls.executed[#calls.executed])
        -- argv is a copy: the caller's spec keeps its relative paths.
        assert.are.equal("plugins/score.koplugin/bin/verovio-arm", spec.binary)
        assert.are.equal("score_cache/score_abc_in.abc", spec.input)
    end)

    it("reports a child that cannot chdir into the cache dir", function()
        local deps, calls = fake_deps{ names = {}, chdir_fails = true }
        local pages, kind = Verovio.render(spec_with{ deps = deps })
        assert.is_nil(pages)
        assert.are.equal("chdir", kind)
        assert.are.equal("-2", calls.written)
        assert.is_nil(calls.executed)
    end)

    it("refuses a prefix containing a dot or a slash before spawning", function()
        for _, prefix in ipairs({ "score.abc_raw", "sub/score_raw" }) do
            local deps, calls = fake_deps{ names = { "score_abc_raw.svg" } }
            local pages, kind = Verovio.render(spec_with{ deps = deps, prefix = prefix })
            assert.is_nil(pages)
            assert.are.equal("prefix", kind)
            assert.are.equal(0, calls.spawn)
            assert.are.equal(0, #calls.removed)
        end
    end)
end)

describe("Verovio output collection", function()
    it("matches only the pages of this run", function()
        local names = {
            "score_abc_raw.svg",
            "score_abc_raw_002.svg",
            "score_abc_raw_001.svg",
            "score_abc_raw_001.svg.tmp",
            "score_abc_raw_extra.svg",
            "score_abc_raw.txt",
            "score_other_raw_001.svg",
        }
        local found = Verovio.outputPaths(names, "score_abc_raw")
        assert.are.equal(3, #found)
        assert.are.equal("score_abc_raw.svg", found[1])
        assert.are.equal("score_abc_raw_001.svg", found[2])
        assert.are.equal("score_abc_raw_002.svg", found[3])
        assert.are.equal(0, #Verovio.outputPaths(nil, "score_abc_raw"))
    end)
end)

describe("Verovio rendering", function()
    it("recognises the final page files of an earlier run", function()
        local names = { "score_abc_p1.svg", "score_abc_p12.svg", "score_abc_p.svg", "score_abc_px1.svg" }
        local found = Verovio.pagePaths(names, "score_abc_p")
        assert.are.equal(2, #found)
        assert.are.equal("score_abc_p1.svg", found[1])
        assert.are.equal("score_abc_p12.svg", found[2])
        assert.are.equal(0, #Verovio.pagePaths(nil, "score_abc_p"))
    end)

    it("rewrites the pages of the same source and drops the extra ones", function()
        local deps, calls = fake_deps{
            names = { "score_abc_p1.svg", "score_abc_p2.svg", "score_abc_p3.svg", "score_abc_raw.svg" },
        }
        local pages = assert(Verovio.render(spec_with{ deps = deps }))
        assert.are.equal(1, #pages)
        -- The raw output of this run, then the 3 old page files.
        assert.are.equal(4, #calls.removed)
        assert.are.equal("/cache/score_abc_raw.svg", calls.removed[1])
        assert.are.equal("/cache/score_abc_p1.svg", calls.removed[2])
        assert.are.equal("/cache/score_abc_p3.svg", calls.removed[4])
    end)

    it("runs the binary and renames the pages it produced", function()
        local deps, calls = fake_deps{
            names = { "score_abc_raw.svg", "score_abc_raw_001.svg" },
        }
        local pages = assert(Verovio.render(spec_with{ deps = deps }))
        assert.are.equal(2, #pages)
        assert.are.equal("/cache/score_abc_p1.svg", pages[1])
        assert.are.equal("/cache/score_abc_p2.svg", pages[2])
        assert.are.equal(0, pages.truncated_pages)
        assert.are.equal(0, pages.exit_code)
        -- The real exit status travelled through the pipe.
        assert.are.equal("0", calls.written)
        assert.are.equal(9, calls.read_fd)
        assert.are.equal("-f", calls.executed[4])
        assert.are.equal("abc", calls.executed[5])
    end)

    it("handles a single page written as base.svg", function()
        local deps = fake_deps{ names = { "score_abc_raw.svg" } }
        local pages = assert(Verovio.render(spec_with{ deps = deps }))
        assert.are.equal(1, #pages)
        assert.are.equal("/cache/score_abc_p1.svg", pages[1])
    end)

    it("removes stale pages of an earlier run before rendering", function()
        local deps, calls = fake_deps{
            names = { "score_abc_raw_001.svg", "score_abc_raw_002.svg", "keep.svg" },
        }
        Verovio.render(spec_with{ deps = deps })
        assert.are.equal(2, #calls.removed)
        assert.are.equal("/cache/score_abc_raw_001.svg", calls.removed[1])
        assert.are.equal("/cache/score_abc_raw_002.svg", calls.removed[2])
    end)

    it("calls the cache pruning hook before starting the binary", function()
        local pruned = 0
        local deps = fake_deps{ names = { "score_abc_raw.svg" } }
        Verovio.render(spec_with{
            deps = deps,
            before_write = function() pruned = pruned + 1 end,
        })
        assert.are.equal(1, pruned)
    end)

    it("reports a non-zero exit code", function()
        local deps = fake_deps{ names = {}, status = "256" }
        local pages, kind, detail = Verovio.render(spec_with{ deps = deps })
        assert.is_nil(pages)
        assert.are.equal("exit", kind)
        assert.are.equal(1, detail)
    end)

    it("reports a run that produced nothing", function()
        local deps = fake_deps{ names = {} }
        local pages, kind, detail = Verovio.render(spec_with{ deps = deps })
        assert.is_nil(pages)
        assert.are.equal("no_output", kind)
        assert.are.equal(0, detail)
    end)

    it("kills the binary when it exceeds the timeout", function()
        local deps, calls = fake_deps{
            names = { "score_abc_raw.svg" },
            never_done = true,
            clock_step = 10,
        }
        local pages, kind = Verovio.render(spec_with{ deps = deps, timeout = 5 })
        assert.is_nil(pages)
        assert.are.equal("timeout", kind)
        assert.are.equal(1, calls.terminate)
        -- The pipe is closed without being read: a grandchild may still hold
        -- the write end, and reading would block.
        assert.are.equal(9, calls.closed_fd)
        assert.is_nil(calls.read_fd)
        -- The produced pages are ignored, the cache is left alone.
        assert.are.equal(0, #calls.renamed)
        -- The raw page written before the kill is removed as well, so a
        -- timed out run leaves no growing temporary file behind.
        assert.are.equal("/cache/score_abc_raw.svg", calls.removed[#calls.removed])
    end)

    it("reports a binary that cannot be started", function()
        local deps = fake_deps{ spawn_fails = true }
        local pages, kind = Verovio.render(spec_with{ deps = deps })
        assert.is_nil(pages)
        assert.are.equal("spawn", kind)
    end)

    it("reports a failed rename instead of a half renamed page set", function()
        local deps = fake_deps{ names = { "score_abc_raw.svg" }, rename_fails = true }
        local pages, kind = Verovio.render(spec_with{ deps = deps })
        assert.is_nil(pages)
        assert.are.equal("rename", kind)
    end)

    it("bounds the number of kept pages", function()
        local names = {}
        for index = 1, Verovio.MAX_PAGES + 3 do
            names[index] = string.format("score_abc_raw_%03d.svg", index)
        end
        local deps, calls = fake_deps{ names = names }
        local pages = assert(Verovio.render(spec_with{ deps = deps }))
        assert.are.equal(Verovio.MAX_PAGES, #pages)
        assert.are.equal(3, pages.truncated_pages)
        -- 53 stale pages cleaned before the run, then the 3 excess pages.
        assert.are.equal(56, #calls.removed)
        assert.are.equal(Verovio.MAX_PAGES, #calls.renamed)
    end)

    it("kills the binary as soon as the page budget is exceeded", function()
        local produced = {}
        for index = 1, Verovio.MAX_PAGES + 2 do
            produced[index] = string.format("score_abc_raw_%03d.svg", index)
        end
        local deps, calls = fake_deps{
            names = {},
            listdir_func = function(current)
                -- Nothing exists before the run; the pages appear once the
                -- binary has been started.
                if current.spawn > 0 then return produced end
                return {}
            end,
            is_done = function(current) return current.terminate > 0 end,
        }
        local pages = assert(Verovio.render(spec_with{ deps = deps }))
        assert.are.equal(Verovio.MAX_PAGES, #pages)
        assert.are.equal(2, pages.truncated_pages)
        assert.is_true(pages.page_budget_exceeded)
        assert.are.equal(1, calls.terminate)
        -- The pipe is closed without being read after the kill.
        assert.are.equal(9, calls.closed_fd)
        assert.is_nil(calls.read_fd)
        -- Only the two pages beyond the budget are removed.
        assert.are.equal(2, #calls.removed)
    end)
end)

describe("Verovio safety limits", function()
    it("accepts inputs up to the hard cap and refuses Minuit.xml", function()
        assert.is_true(Verovio.checkInputSize(0))
        assert.is_true(Verovio.checkInputSize(Verovio.MAX_INPUT_SIZE))
        local ok, kind, size = Verovio.checkInputSize(Verovio.MAX_INPUT_SIZE + 1)
        assert.is_nil(ok)
        assert.are.equal("too_large", kind)
        assert.are.equal(Verovio.MAX_INPUT_SIZE + 1, size)
        -- /tmp/Minuit.xml (MusicXML 4.0, 88 pages) is refused before launch.
        local minuit = 1711579
        assert.is_true(minuit > Verovio.MAX_INPUT_SIZE)
        assert.are.equal("too_large", select(2, Verovio.checkInputSize(minuit)))
        assert.are.equal("stat", select(2, Verovio.checkInputSize(nil)))
        -- The cap is well below 512 KB, as measured on the device's budget.
        assert.is_true(Verovio.MAX_INPUT_SIZE < 512 * 1024)
    end)

    it("requires free space in the cache and in /tmp", function()
        assert.is_true(Verovio.checkFreeSpace(Verovio.MIN_FREE_BYTES))
        assert.is_false(Verovio.checkFreeSpace(Verovio.MIN_FREE_BYTES - 1))
        -- Unknown free space (statvfs failed) must not block rendering.
        assert.is_true(Verovio.checkFreeSpace(nil))
    end)

    it("caps the address space of the child before exec", function()
        local deps, calls = fake_deps{ names = { "score_abc_raw.svg" } }
        assert(Verovio.render(spec_with{ deps = deps, memory_limit = 65536 }))
        assert.are.equal(65536, calls.memory_limit)
    end)

    it("refuses to run when the memory cap cannot be set", function()
        local deps, calls = fake_deps{
            names = { "score_abc_raw.svg" },
            limit_fails = true,
        }
        local pages, kind = Verovio.render(spec_with{ deps = deps })
        assert.is_nil(pages)
        assert.are.equal("limit", kind)
        -- The child wrote -1 and the pipe was closed.
        assert.are.equal("-1", calls.written)
        assert.are.equal(9, calls.read_fd)
    end)
end)

describe("Verovio render lock", function()
    local function lock_deps(opts)
        opts = opts or {}
        local files = {}
        for path, content in pairs(opts.files or {}) do files[path] = content end
        local calls = { removed = {} }
        return {
            readFile = function(path) return files[path] end,
            writeFile = function(path, data)
                if opts.write_fails then return nil, "disk full" end
                files[path] = data
                calls.written_path = path
                calls.written_data = data
                return true
            end,
            removeFile = function(path)
                calls.removed[#calls.removed + 1] = path
                files[path] = nil
                return true
            end,
            pidAlive = function(pid) return opts.alive == true and pid == 4242 end,
            now = 1000,
            pid = 4242,
            stale_seconds = 600,
        }, calls, files
    end

    it("takes the lock when none exists", function()
        local deps, calls = lock_deps{}
        local ok, path = Verovio.acquireLock("/cache", deps)
        assert.is_true(ok)
        assert.are.equal("/cache/render.lock", path)
        assert.are.equal("/cache/render.lock", calls.written_path)
        assert.are.equal("4242 1000\n", calls.written_data)
    end)

    it("refuses while a live render holds the lock", function()
        local deps = lock_deps{
            alive = true,
            files = { ["/cache/render.lock"] = "4242 999\n" },
        }
        local ok, kind, detail = Verovio.acquireLock("/cache", deps)
        assert.is_nil(ok)
        assert.are.equal("busy", kind)
        assert.are.equal(4242, detail.pid)
    end)

    it("replaces a lock whose PID is dead", function()
        local deps, _, files = lock_deps{
            alive = false,
            files = { ["/cache/render.lock"] = "999 999\n" },
        }
        local ok, path = Verovio.acquireLock("/cache", deps)
        assert.is_true(ok)
        assert.are.equal("4242 1000\n", files[path])
    end)

    it("replaces a lock older than the timeout", function()
        local deps = lock_deps{
            alive = true,
            files = { ["/cache/render.lock"] = "4242 100\n" },
        }
        local ok = Verovio.acquireLock("/cache", deps)
        assert.is_true(ok)
    end)

    it("releases only its own lock", function()
        local deps = lock_deps{ files = { ["/cache/render.lock"] = "4242 1000\n" } }
        assert.is_true(Verovio.releaseLock("/cache/render.lock", deps))
        local foreign = lock_deps{ files = { ["/cache/render.lock"] = "999 1000\n" } }
        assert.is_false(Verovio.releaseLock("/cache/render.lock", foreign))
        -- A missing lock is already released.
        assert.is_true(Verovio.releaseLock("/cache/render.lock", lock_deps{}))
    end)

    it("ignores a missing lock path instead of raising in io.open", function()
        -- A caller that failed to acquire the lock used to pass nil here,
        -- which made the default read_file crash on io.open(nil).
        local ok, released = pcall(Verovio.releaseLock, nil, { pid = 4242 })
        assert.is_true(ok)
        assert.is_false(released)
        ok, released = pcall(Verovio.releaseLock, 42, { pid = 4242 })
        assert.is_true(ok)
        assert.is_false(released)
    end)
end)

describe("Verovio default sleep", function()
    local saved_logger = package.loaded.logger
    local saved_uimanager = package.loaded["ui/uimanager"]
    local saved_infomessage = package.loaded["ui/widget/infomessage"]

    after_each(function()
        package.loaded.logger = saved_logger
        package.loaded["ui/uimanager"] = saved_uimanager
        package.loaded["ui/widget/infomessage"] = saved_infomessage
    end)

    it("reports an error raised after the render coroutine yields", function()
        local scheduled, logged, shown
        package.loaded.logger = { err = function(...) logged = { ... } end }
        package.loaded["ui/widget/infomessage"] = {
            new = function(_, args) return args end,
        }
        package.loaded["ui/uimanager"] = {
            scheduleIn = function(_, _, callback) scheduled = callback end,
            show = function(_, widget) shown = widget end,
        }

        local polls = 0
        local deps = fake_deps{ names = {} }
        deps.sleep = nil -- exercise the KOReader default, which yields
        deps.isDone = function()
            polls = polls + 1
            if polls > 1 then error("late render failure") end
            return false
        end

        local co = coroutine.create(function()
            Verovio.render(spec_with{ deps = deps })
        end)
        assert.is_true(select(1, coroutine.resume(co)))
        assert.is_function(scheduled)
        -- The UI callback resumes the coroutine, where render now fails.
        scheduled()

        assert.is_table(logged)
        assert.are.equal("Score:", logged[1])
        assert.is_truthy(tostring(logged[2]):find("late render failure", 1, true))
        assert.is_table(shown)
        -- Lua prefixes error() messages with their source location.
        assert.is_truthy(tostring(shown.text):find("Cannot render score:\n", 1, true))
        assert.is_truthy(tostring(shown.text):find("late render failure", 1, true))
    end)
end)

describe("Verovio cache reuse", function()
    it("serves complete pages without starting Verovio", function()
        local names = { "score_abc_p1.svg", "score_abc_p2.svg", "score_abc_ok" }
        local pages = Verovio.cacheHit(names, "score_abc_p", "score_abc_ok")
        assert.are.equal(2, #pages)
        assert.are.equal("score_abc_p1.svg", pages[1])
    end)

    it("ignores pages left by an incomplete run", function()
        -- No completion marker: a crash or a failed rename left these behind.
        assert.is_nil(Verovio.cacheHit({ "score_abc_p1.svg" }, "score_abc_p", "score_abc_ok"))
        -- Marker but no page: nothing to show.
        assert.is_nil(Verovio.cacheHit({ "score_abc_ok" }, "score_abc_p", "score_abc_ok"))
        assert.is_nil(Verovio.cacheHit(nil, "score_abc_p", "score_abc_ok"))
    end)
end)

describe("Verovio descriptor hygiene", function()
    it("never leaks the read end: either readAll or closeFD, never both", function()
        -- Success: readAllFromFD() closes the descriptor itself.
        local ok_deps, ok_calls = fake_deps{ names = { "score_abc_raw.svg" } }
        assert(Verovio.render(spec_with{ deps = ok_deps }))
        assert.are.equal(1, ok_calls.read_all)
        assert.is_nil(ok_calls.closed)
        -- Timeout: the pipe is closed explicitly, nothing is read.
        local to_deps, to_calls = fake_deps{ names = {}, never_done = true, clock_step = 10 }
        assert.is_nil(Verovio.render(spec_with{ deps = to_deps, timeout = 5 }))
        assert.are.equal(1, to_calls.closed)
        assert.is_nil(to_calls.read_all)
        -- Page budget: same, the child was killed while writing.
        local excess = {}
        for index = 1, Verovio.MAX_PAGES + 1 do
            excess[index] = string.format("score_abc_raw_%03d.svg", index)
        end
        local budget_deps, budget_calls = fake_deps{
            names = {},
            listdir_func = function() return excess end,
            is_done = function(current) return current.terminate > 0 end,
        }
        local budget_pages = assert(Verovio.render(spec_with{ deps = budget_deps, memory_limit = 65536 }))
        assert.are.equal(Verovio.MAX_PAGES, #budget_pages)
        assert.are.equal(1, budget_calls.closed)
        assert.is_nil(budget_calls.read_all)
        -- Spawn failure: no descriptor was ever created.
        local fail_deps, fail_calls = fake_deps{ spawn_fails = true }
        assert.is_nil(Verovio.render(spec_with{ deps = fail_deps }))
        assert.is_nil(fail_calls.closed)
        assert.is_nil(fail_calls.read_all)
    end)
end)
