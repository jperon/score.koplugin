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

local Parser = dofile(plugin_dir .. "/parser.lua")
local Renderer = dofile(plugin_dir .. "/renderer.lua")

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
        assert.are.equal(0, #Renderer.render({ measures = {} }, {}))
        assert.are.equal(0, #Renderer.render(nil, {}))
    end)
end)
