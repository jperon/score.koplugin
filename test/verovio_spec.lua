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
        execute = function(argv)
            calls.executed = argv
            return tonumber(opts.status or "0")
        end,
        writeToFD = function(fd, data)
            calls.written = data
            calls.write_fd = fd
        end,
        readAll = function(fd)
            calls.read_fd = fd
            if calls.written then return calls.written end
            return opts.status or "0"
        end,
        closeFD = function(fd) calls.closed_fd = fd end,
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
        assert.is_truthy(joined:find("-o /cache/score_abc_raw", 1, true))
        assert.are.equal("/cache/score_abc_in.abc", argv[#argv])
    end)

    it("writes to an absolute output path derived from the cache dir", function()
        local spec = spec_with{}
        assert.are.equal("/cache/score_abc_raw", Verovio.outputBase(spec))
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
