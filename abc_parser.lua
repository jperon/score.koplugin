--[[--
Minimal ABC notation parser.

Supported subset:
  headers X:, T:, M:, L:, K: (K: is mandatory, marks the end of headers)
  notes A-G / a-g, octave marks ' and ,
  accidentals ^ _ = (before a note), remembered until the next barline
  durations: /, //, /2, 2, 3, 3/2, dots
  rests z, x and whole-measure rests Z
  barlines |, ||, |], |:, :|
  tuplets are skipped as a group marker (their timing is not adjusted)
  broken rhythm > and < is applied to the two neighbouring notes

The parser has no KOReader dependency, so it can be tested outside the reader.
]]

local Parser = {}

Parser.MAX_FILE_SIZE = 512 * 1024 -- bytes
Parser.MAX_NOTES_PER_MEASURE = 64

local LETTER_DEGREE = {
    C = 0, D = 1, E = 2, F = 3, G = 4, A = 5, B = 6,
}
local E4_STEP = 4 * 7 + 2 -- diatonic index of E4, bottom line of a treble staff

-- Rejects NUL bytes and invalid UTF-8 sequences. ABC files are text;
-- anything else is reported instead of being silently mis-parsed.
local function is_valid_utf8(s)
    local i, len = 1, #s
    while i <= len do
        local c = s:byte(i)
        if c == 0 then return false end
        local extra
        if c < 0x80 then extra = 0
        elseif c >= 0xC2 and c <= 0xDF then extra = 1
        elseif c >= 0xE0 and c <= 0xEF then extra = 2
        elseif c >= 0xF0 and c <= 0xF4 then extra = 3
        else return false end
        i = i + 1
        for _ = 1, extra do
            local cc = s:byte(i)
            if not cc or cc < 0x80 or cc > 0xBF then return false end
            i = i + 1
        end
    end
    return true
end

local function trim(s)
    return (s:gsub("^%s+", ""):gsub("%s+$", ""))
end

local function parse_fraction(s)
    if not s then return nil end
    s = trim(s)
    local num, den = s:match("^(%d+)%s*/%s*(%d+)$")
    if num then
        num, den = tonumber(num), tonumber(den)
        if den == 0 then return nil end
        return num / den
    end
    local n = s:match("^(%d+)$")
    if n then return tonumber(n) end
    return nil
end

local function parse_meter(value)
    if not value then return 1 end
    local v = trim(value)
    if v == "C" or v == "C|" then return 1 end
    if v == "none" then return 1 end
    local frac = parse_fraction(v)
    if not frac or frac <= 0 then return nil end
    return frac
end

-- Reads an ABC duration modifier at `i` and returns a multiplier.
-- The multiplier is relative to the default note length (L:).
local function read_length(s, i)
    local num, den = 1, 1
    local has_digits, has_slash = false, false
    local digits = ""

    while true do
        local c = s:sub(i, i)
        if c:match("%d") then
            digits = digits .. c
            has_digits = true
            i = i + 1
        else
            break
        end
    end
    if has_digits then num = tonumber(digits) end

    local slashes = 0
    while s:sub(i, i) == "/" do
        slashes = slashes + 1
        has_slash = true
        i = i + 1
    end

    local after = ""
    while true do
        local c = s:sub(i, i)
        if c:match("%d") then
            after = after .. c
            i = i + 1
        else
            break
        end
    end

    if not has_digits and not has_slash then
        return 1, i
    end

    if has_slash then
        local d = tonumber(after)
        if d and d > 0 then
            den = (2 ^ (slashes - 1)) * d
        else
            den = 2 ^ slashes
        end
    elseif after ~= "" then
        -- A duration like "12" after a note is not valid ABC; keep the
        -- first number and ignore the remainder.
        i = i - #after
    end

    if den == 0 then den = 1 end
    return num / den, i
end

local function make_note(s, i, unit_length, next_multiplier)
    local letter = s:sub(i, i)
    i = i + 1
    local octave = letter:match("%u") and 4 or 5

    while true do
        local c = s:sub(i, i)
        if c == "'" then
            octave = octave + 1
            i = i + 1
        elseif c == "," then
            octave = octave - 1
            i = i + 1
        else
            break
        end
    end

    local multiplier, new_i = read_length(s, i)
    i = new_i
    local dots = 0
    while s:sub(i, i) == "." do
        dots = dots + 1
        i = i + 1
    end

    local duration = unit_length * multiplier * (2 - 1 / (2 ^ dots))
    duration = duration * next_multiplier

    local value = LETTER_DEGREE[letter:upper()]
    local note = {
        letter = letter,
        octave = octave,
        step = octave * 7 + value - E4_STEP,
        duration = duration,
        dots = dots,
        rest = false,
    }
    return note, i
end

local function make_rest(s, i, unit_length, meter_length, next_multiplier, whole_measure)
    local marker = s:sub(i, i)
    i = i + 1
    local multiplier = 1
    if not whole_measure then
        multiplier, i = read_length(s, i)
    end
    local dots = 0
    while s:sub(i, i) == "." do
        dots = dots + 1
        i = i + 1
    end
    local duration
    if whole_measure then
        duration = meter_length
    else
        duration = unit_length * multiplier * (2 - 1 / (2 ^ dots))
    end
    duration = duration * next_multiplier
    return {
        rest = true,
        marker = marker,
        duration = duration,
        dots = dots,
    }, i
end

--- Parses an ABC string.
-- @string text ABC content
-- @treturn table|nil score table, or nil followed by an error message
function Parser.parse(text)
    if type(text) ~= "string" then
        return nil, "Not an ABC text"
    end
    text = text:gsub("^\239\187\191", "")
    if not is_valid_utf8(text) then
        return nil, "Binary or non-UTF8 content"
    end
    text = text:gsub("\r\n", "\n"):gsub("\r", "\n")

    local headers = {}
    local body_lines = {}
    local in_body = false
    for line in (text .. "\n"):gmatch("(.-)\n") do
        if not in_body then
            local key, value = line:match("^%s*([A-Za-z]):%s*(.-)%s*$")
            if key then
                key = key:upper()
                headers[key] = value
                if key == "K" then
                    in_body = true
                end
            end
        else
            if not line:match("^%s*%%") and not line:match("^%s*[wW]:") then
                body_lines[#body_lines + 1] = line
            end
        end
    end

    if not headers.K or trim(headers.K) == "" then
        return nil, "Missing K: header"
    end

    local meter_length = parse_meter(headers.M)
    if not meter_length then
        return nil, "Invalid M: meter"
    end

    local unit_length = parse_fraction(headers.L)
    if not unit_length or unit_length <= 0 then
        -- ABC default: 1/16 for meters shorter than 3/4, else 1/8.
        unit_length = meter_length < 0.75 and 1 / 16 or 1 / 8
    end

    local body = table.concat(body_lines, "\n")
    local measures = {}
    local current = {}
    local pending_accidental = nil
    local next_multiplier = 1
    local last_note = nil
    local accidentals = {}
    local truncated_notes = 0

    local function close_measure()
        if #current > 0 then
            measures[#measures + 1] = { notes = current }
            current = {}
        end
        -- ABC accidentals last until the end of the measure.
        accidentals = {}
    end

    local function add_note(note)
        if #current < Parser.MAX_NOTES_PER_MEASURE then
            current[#current + 1] = note
        else
            truncated_notes = truncated_notes + 1
        end
        last_note = note
    end

    local i = 1
    local len = #body
    while i <= len do
        local c = body:sub(i, i)
        if c:match("%s") or c == "\\" then
            i = i + 1
        elseif c == "%" then
            local nl = body:find("\n", i, true)
            i = nl and nl + 1 or len + 1
        elseif c == "|" then
            i = i + 1
            -- Consume the rest of a barline token (||, |], |:, ::) but stop
            -- at '[': an inline field such as |[K:G] must not be swallowed.
            while i <= len do
                local nc = body:sub(i, i)
                if nc == "|" or nc == "]" or nc == ":" then
                    i = i + 1
                else
                    break
                end
            end
            close_measure()
            last_note = nil
        elseif c == ":" and body:sub(i + 1, i + 1) == "|" then
            i = i + 2
            close_measure()
            last_note = nil
        elseif c == "[" then
            local close = body:find("]", i, true)
            if not close then
                return nil, "Unclosed [ in body"
            end
            local inline = body:sub(i + 1, close - 1)
            local key, value = inline:match("^%s*([A-Za-z]):%s*(.-)%s*$")
            if key then
                key = key:upper()
                headers[key] = value
                if key == "L" then
                    local new_unit = parse_fraction(value)
                    if new_unit and new_unit > 0 then unit_length = new_unit end
                elseif key == "M" then
                    local new_meter = parse_meter(value)
                    if new_meter then meter_length = new_meter end
                end
            else
                return nil, "Chords are not supported"
            end
            i = close + 1
        elseif c == '"' then
            local close = body:find('"', i + 1, true)
            i = close and close + 1 or len + 1
        elseif c == "!" or c == "+" then
            local close = body:find(c, i + 1, true)
            i = close and close + 1 or len + 1
        elseif c == "{" then
            local close = body:find("}", i + 1, true)
            i = close and close + 1 or len + 1
        elseif c == "(" then
            -- Tuplet marker: ignore marker, keep the notes themselves.
            i = i + 1
            while i <= len and body:sub(i, i):match("[%d:]") do
                i = i + 1
            end
        elseif c == ")" or c == "-" then
            i = i + 1
        elseif c == "^" or c == "_" or c == "=" then
            local marker = c
            i = i + 1
            while body:sub(i, i) == marker do
                i = i + 1
            end
            if marker == "^" then
                pending_accidental = "sharp"
            elseif marker == "_" then
                pending_accidental = "flat"
            else
                pending_accidental = "natural"
            end
        elseif c:match("[A-Ga-g]") then
            local note
            note, i = make_note(body, i, unit_length, next_multiplier)
            local key = note.letter:upper() .. ":" .. note.octave
            if pending_accidental then
                accidentals[key] = pending_accidental
            end
            note.accidental = accidentals[key]
            pending_accidental = nil
            next_multiplier = 1
            add_note(note)
        elseif c == "z" or c == "x" or c == "Z" then
            local rest
            rest, i = make_rest(body, i, unit_length, meter_length, next_multiplier, c == "Z")
            pending_accidental = nil
            next_multiplier = 1
            add_note(rest)
        elseif c == ">" or c == "<" then
            local marker = c
            local count = 0
            while body:sub(i, i) == marker do
                count = count + 1
                i = i + 1
            end
            if last_note and not last_note.rest then
                -- Simple broken-rhythm support: one > makes the previous
                -- note dotted and the next one short. Repeated markers are
                -- approximated by the same ratio.
                if marker == ">" then
                    last_note.duration = last_note.duration * (1 + 1 / (2 ^ count))
                    next_multiplier = 1 / (2 ^ count)
                else
                    last_note.duration = last_note.duration / (1 + 1 / (2 ^ count))
                    next_multiplier = 1 + 1 / (2 ^ count)
                end
            end
        else
            -- Unknown/unhandled character: be tolerant, as ABC files often
            -- contain decorations this proof of concept does not draw.
            i = i + 1
        end
    end

    close_measure()

    if #measures == 0 then
        return nil, "No notes found after K:"
    end

    local note_count = 0
    for _, measure in ipairs(measures) do
        note_count = note_count + #measure.notes
    end

    return {
        headers = headers,
        title = headers.T or "",
        key = headers.K,
        meter = headers.M,
        meter_length = meter_length,
        unit_length = unit_length,
        measures = measures,
        note_count = note_count,
        truncated_notes = truncated_notes,
    }
end

--- Reads and parses an ABC file.
-- @string path file path
-- @treturn table|nil score table, or nil followed by an error message
function Parser.parse_file(path)
    local file, err = io.open(path, "rb")
    if not file then
        return nil, "Cannot open file: " .. tostring(err)
    end
    local size = file:seek("end")
    file:seek("set", 0)
    if size and size > Parser.MAX_FILE_SIZE then
        file:close()
        return nil, string.format("File too large (max %d KB)", math.floor(Parser.MAX_FILE_SIZE / 1024))
    end
    local text = file:read("*a")
    file:close()
    if not text then
        return nil, "Cannot read file"
    end
    return Parser.parse(text)
end

return Parser
