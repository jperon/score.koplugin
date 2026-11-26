-- Unit tests for the ABC score parser and SVG renderer.
--
-- The tests are self-contained: every path is resolved relative to this
-- file, so they can be run from the plugin directory without any KOReader
-- checkout or root-level `package.path` tweak:
--
--     cd plugins/score.koplugin && busted test/

local this_file = debug.getinfo(1, "S").source:gsub("^@", "")
local test_dir = this_file:match("^(.*)/[^/]+$") or "."
local plugin_dir = test_dir .. "/.."

local Parser = dofile(plugin_dir .. "/abc_parser.lua")
local Renderer = dofile(plugin_dir .. "/svg_renderer.lua")

local SAMPLE = plugin_dir .. "/samples/ode_to_joy.abc"

describe("ABC score parser", function()
    it("parses the bundled Ode to Joy sample", function()
        local score, err = Parser.parse_file(SAMPLE)
        assert.is_nil(err)
        assert.is_not_nil(score)
        assert.are.equal("C", score.key)
        assert.are.equal("4/4", score.meter)
        assert.are.equal(0.25, score.unit_length)
        assert.are.equal(16, #score.measures)
        assert.is_true(score.note_count > 50)
        assert.are.equal("Ode to Joy", score.title)
    end)

    it("applies accidentals, octaves and rests", function()
        local score, err = Parser.parse([[
X:1
T:Test
M:4/4
L:1/8
K:D
^C, _D =E c' b, | z2 (3CDE |]
]])
        assert.is_nil(err)
        assert.is_not_nil(score)
        assert.are.equal(2, #score.measures)

        local notes = score.measures[1].notes
        assert.are.equal(5, #notes)
        assert.are.equal("sharp", notes[1].accidental)
        assert.are.equal(3, notes[1].octave)
        assert.are.equal("flat", notes[2].accidental)
        assert.are.equal("natural", notes[3].accidental)
        assert.are.equal(6, notes[4].octave)
        assert.are.equal(4, notes[5].octave)

        local second = score.measures[2].notes
        assert.is_true(second[1].rest)
        assert.are.equal(0.25, second[1].duration)
        assert.are.equal(4, #second) -- rest + the three notes of the ignored tuplet marker
    end)

    it("parses durations, dots and broken rhythm", function()
        local score, err = Parser.parse([[
X:1
M:4/4
L:1/8
K:C
C2 D. E/2 F// G3/2 A>B |]
]])
        assert.is_nil(err)
        local notes = score.measures[1].notes
        assert.are.equal(0.25, notes[1].duration)  -- C2
        assert.are.equal(0.1875, notes[2].duration) -- D. dotted eighth
        assert.are.equal(0.0625, notes[3].duration) -- E/2
        assert.are.equal(0.03125, notes[4].duration) -- F//
        assert.are.equal(0.1875, notes[5].duration) -- G3/2
        assert.is_true(notes[6].duration > notes[7].duration) -- A>B
    end)

    it("rejects a missing K header", function()
        local score, err = Parser.parse("X:1\nT:No key\nM:4/4\nL:1/4\nC D E\n")
        assert.is_nil(score)
        assert.is_truthy(err:match("K"))
    end)

    it("rejects a score without notes", function()
        local score, err = Parser.parse("X:1\nM:4/4\nL:1/4\nK:C\n| |\n")
        assert.is_nil(score)
        assert.is_truthy(err:match("No notes"))
    end)

    it("reports unsupported chords", function()
        local score, err = Parser.parse("X:1\nM:4/4\nL:1/4\nK:C\n[CEG] |\n")
        assert.is_nil(score)
        assert.is_truthy(err:match("Chords"))
    end)

    it("rejects an empty file cleanly", function()
        local score, err = Parser.parse("")
        assert.is_nil(score)
        assert.is_truthy(err:match("K"))
    end)

    it("rejects binary or non-UTF8 content cleanly", function()
        local score, err = Parser.parse("X:1\nK:C\nC D\0E\n")
        assert.is_nil(score)
        assert.is_truthy(err:match("UTF8"))

        score, err = Parser.parse("X:1\nK:C\nC D\255 E\n")
        assert.is_nil(score)
        assert.is_truthy(err:match("UTF8"))
    end)

    it("tolerates whole-measure rests and broken rhythm", function()
        local score, err = Parser.parse("X:1\nM:4/4\nL:1/4\nK:C\nZ | C>D E<F |]\n")
        assert.is_nil(err)
        assert.is_not_nil(score)
        assert.are.equal(2, #score.measures)
        assert.is_true(score.measures[1].notes[1].rest)
        assert.are.equal(4, #score.measures[2].notes)
    end)

    it("does not swallow an inline field after a barline", function()
        local score, err = Parser.parse("X:1\nM:4/4\nL:1/4\nK:G\nG A B c |[K:G] d e f g |]\n")
        assert.is_nil(err)
        assert.is_not_nil(score)
        assert.are.equal(2, #score.measures)
        assert.are.equal(4, #score.measures[1].notes)
        assert.are.equal(4, #score.measures[2].notes)
        assert.is_nil(score.measures[2].notes[1].accidental)
    end)

    it("keeps accidentals until the next barline", function()
        local score, err = Parser.parse("X:1\nM:4/4\nL:1/4\nK:C\n^C C D C | C |]\n")
        assert.is_nil(err)
        assert.is_not_nil(score)
        local first = score.measures[1].notes
        assert.are.equal("sharp", first[1].accidental)
        assert.are.equal("sharp", first[2].accidental)
        assert.is_nil(first[3].accidental)
        assert.are.equal("sharp", first[4].accidental)
        assert.is_nil(score.measures[2].notes[1].accidental)
    end)

    it("truncates a measure with too many notes", function()
        local body = string.rep("C", Parser.MAX_NOTES_PER_MEASURE + 6)
        local score, err = Parser.parse("X:1\nM:4/4\nL:1/4\nK:C\n" .. body .. " |]\n")
        assert.is_nil(err)
        assert.are.equal(Parser.MAX_NOTES_PER_MEASURE, #score.measures[1].notes)
        assert.are.equal(6, score.truncated_notes)
    end)

    it("rejects an oversized ABC file without parsing it", function()
        local path = os.tmpname()
        local file = assert(io.open(path, "wb"))
        file:write("X:1\nK:C\n", string.rep("C", Parser.MAX_FILE_SIZE))
        file:close()
        local score, err = Parser.parse_file(path)
        os.remove(path)
        assert.is_nil(score)
        assert.is_truthy(err:match("too large"))
    end)
end)

describe("ABC score SVG renderer", function()
    local score = assert(Parser.parse_file(SAMPLE))

    it("renders one SVG page for the sample at 600x800", function()
        local pages = Renderer.render(score, { width = 600, height = 800, margin = 24 })
        assert.are.equal(1, #pages)
        local svg = pages[1]
        assert.is_truthy(svg:match("^<svg"))
        assert.is_truthy(svg:match('width="600"'))
        assert.is_truthy(svg:match('height="800"'))
        assert.is_truthy(svg:find("</svg>", 1, true))
        assert.is_truthy(svg:find("<path", 1, true))
        assert.is_truthy(svg:find("<ellipse", 1, true))
        assert.is_truthy(svg:find("<line", 1, true))
        assert.is_nil(svg:find("<text", 1, true))
        assert.is_nil(svg:find("<use", 1, true))
        assert.is_nil(svg:find("<image", 1, true))
    end)

    it("paginates when the screen is too short", function()
        local pages = Renderer.render(score, {
            width = 600,
            height = 300,
            margin = 24,
            system_pitch = 120,
        })
        assert.is_true(#pages > 1)
        for _, svg in ipairs(pages) do
            assert.is_truthy(svg:match("^<svg"))
            assert.is_truthy(svg:find("</svg>", 1, true))
        end
    end)

    it("returns no page for an empty score", function()
        local empty = Renderer.render({ measures = {} }, {})
        assert.are.equal(0, #empty)
        assert.are.equal(0, empty.truncated_pages)
        assert.are.equal(0, #Renderer.render(nil, {}))
    end)

    it("bounds the number of generated pages", function()
        local parts = { "X:1\nM:4/4\nL:1/4\nK:C\n" }
        for _ = 1, 100 do
            parts[#parts + 1] = "C D E F |"
        end
        local dense = assert(Parser.parse(table.concat(parts)))
        local pages = Renderer.render(dense, {
            width = 600,
            height = 200,
            margin = 24,
            system_pitch = 120,
            max_measure_weight = 2,
        })
        assert.are.equal(Renderer.MAX_PAGES, #pages)
        assert.is_true(pages.truncated_pages > 0)
    end)
end)
