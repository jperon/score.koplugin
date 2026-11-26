--[[--
Renders a parsed ABC score to plain SVG strings.

Only a small set of SVG elements is emitted: <svg>, <rect>, <line>,
<ellipse>, <circle>, <path> and <g transform>.  No <text>, <use>, CSS
classes, filters or external resources are used, so the output works with
the nanosvg/lunasvg renderer used by KOReader's renderimage.lua.
]]

local Renderer = {}

-- Hard page bound: protects low-RAM devices from unbounded generation.
Renderer.MAX_PAGES = 50

local BLACK = "#000000"
local WHITE = "#ffffff"

local function f(v)
    return string.format("%.2f", v)
end

local function line(x1, y1, x2, y2, width)
    return string.format(
        '<line x1="%s" y1="%s" x2="%s" y2="%s" stroke="%s" stroke-width="%s" stroke-linecap="round"/>\n',
        f(x1), f(y1), f(x2), f(y2), BLACK, f(width or 1.2))
end

local function ledgers(step, cx, bottom_y, half_space, staff_top, staff_bottom)
    local out = {}
    local function add(s)
        local y = bottom_y - s * half_space
        out[#out + 1] = line(cx - 7, y, cx + 7, y, 1.4)
    end
    if step < 0 then
        local s = -2
        while s >= step do
            add(s)
            s = s - 2
        end
    elseif step > 8 then
        local s = 10
        while s <= step do
            add(s)
            s = s + 2
        end
    end
    return out
end

local function accidental_path(kind)
    if kind == "sharp" then
        return '<path d="M -3 -7 L -3 7 M 3 -7 L 3 7 M -6 -2 L 6 0 M -6 2 L 6 4" ' ..
            'fill="none" stroke="' .. BLACK .. '" stroke-width="1.2" stroke-linecap="round"/>'
    elseif kind == "flat" then
        return '<path d="M 0 8 L 0 -9 C 7 -5 7 2 0 5 L 0 8" ' ..
            'fill="none" stroke="' .. BLACK .. '" stroke-width="1.3" stroke-linecap="round"/>'
    elseif kind == "natural" then
        return '<path d="M -3 8 L -3 -8 M 3 8 L 3 -8 M -3 -2 L 3 2" ' ..
            'fill="none" stroke="' .. BLACK .. '" stroke-width="1.2" stroke-linecap="round"/>'
    end
    return ""
end

local function draw_note(note, cx, cy, half_space, flags)
    local out = {}
    local rx, ry = 4.6, 3.4
    local duration = note.duration or 0.25
    local whole = duration >= 0.999
    local hollow = duration >= 0.499

    if whole then
        out[#out + 1] = string.format(
            '<ellipse cx="%s" cy="%s" rx="5.2" ry="3.3" fill="%s" stroke="%s" stroke-width="1.5"/>\n',
            f(cx), f(cy), WHITE, BLACK)
    else
        out[#out + 1] = string.format(
            '<ellipse cx="%s" cy="%s" rx="%s" ry="%s" fill="%s" stroke="%s" stroke-width="%s"/>\n',
            f(cx), f(cy), f(rx), f(ry), hollow and WHITE or BLACK, BLACK, hollow and "1.5" or "1.0")
    end

    if not whole then
        local up = note.step < 4
        local stem_x = up and cx + rx - 0.4 or cx - rx + 0.4
        local stem_y1 = up and cy - 1 or cy + 1
        local stem_y2 = up and cy - 27 or cy + 27
        out[#out + 1] = line(stem_x, stem_y1, stem_x, stem_y2, 1.25)

        if duration < 0.249 then
            local flag_count = duration < 0.124 and 2 or 1
            for k = 1, flag_count do
                local base = stem_y2
                local dir = up and 1 or -1
                local y0 = base + dir * (k - 1) * 7
                local x0 = stem_x
                out[#out + 1] = string.format(
                    '<path d="M %s %s C %s %s %s %s %s %s" fill="none" stroke="%s" stroke-width="1.5" stroke-linecap="round"/>\n',
                    f(x0), f(y0),
                    f(x0 - dir * 9), f(y0 + dir * 3),
                    f(x0 - dir * 10), f(y0 + dir * 10),
                    f(x0 - dir * 2), f(y0 + dir * 15),
                    BLACK)
            end
        end
    end

    for d = 1, (note.dots or 0) do
        local dot_x = cx + rx + 5 * d
        local dot_y = cy - (math.floor(note.step) % 2 == 0 and half_space or 0)
        out[#out + 1] = string.format('<circle cx="%s" cy="%s" r="1.3" fill="%s"/>\n',
            f(dot_x), f(dot_y), BLACK)
    end

    if note.accidental then
        out[#out + 1] = string.format('<g transform="translate(%s,%s)">%s</g>\n',
            f(cx - 12), f(cy), accidental_path(note.accidental))
    end

    return out
end

local function draw_rest(note, cx, cy, half_space)
    local out = {}
    local duration = note.duration or 0.25
    if duration >= 0.999 then
        out[#out + 1] = string.format('<rect x="%s" y="%s" width="14" height="3" fill="%s"/>\n',
            f(cx - 7), f(cy + half_space), BLACK)
    elseif duration >= 0.499 then
        out[#out + 1] = string.format('<rect x="%s" y="%s" width="14" height="3" fill="%s"/>\n',
            f(cx - 7), f(cy - half_space - 3), BLACK)
    elseif duration >= 0.249 then
        out[#out + 1] = string.format(
            '<path d="M %s %s L %s %s L %s %s L %s %s" fill="none" stroke="%s" stroke-width="2.1" stroke-linecap="round" stroke-linejoin="round"/>\n',
            f(cx + 1), f(cy - 2 * half_space),
            f(cx - 3), f(cy - 1 * half_space),
            f(cx + 2), f(cy + 1 * half_space),
            f(cx - 3), f(cy + 2 * half_space),
            BLACK)
    else
        out[#out + 1] = line(cx - 3, cy - 2 * half_space, cx + 3, cy + 1 * half_space, 1.5)
        out[#out + 1] = string.format('<circle cx="%s" cy="%s" r="1.4" fill="%s"/>\n',
            f(cx - 5), f(cy - half_space), BLACK)
    end
    return out
end

local function clef(x, staff_top, staff_height)
    -- Stylised G clef, drawn as a path so no font/text is needed.
    local scale = staff_height * 1.55 / 78
    local path = '<path d="' ..
        'M 16 78 C 7 76 2 68 5 60 C 8 52 20 50 22 58 ' ..
        'C 24 66 15 72 10 66 C 5 60 8 46 15 38 ' ..
        'C 22 30 26 20 22 10 C 18 1 8 3 7 12 ' ..
        'C 6 24 19 36 21 50 C 23 61 18 69 12 73" ' ..
        'fill="none" stroke="' .. BLACK .. '" stroke-width="2.2" stroke-linecap="round"/>' ..
        '<path d="M 22 8 L 22 70" fill="none" stroke="' .. BLACK ..
        '" stroke-width="2.0" stroke-linecap="round"/>'
    return string.format('<g transform="translate(%s,%s) scale(%s)">%s</g>\n',
        f(x), f(staff_top - staff_height * 0.23), f(scale), path)
end

local function layout_systems(score, max_weight)
    local systems = {}
    local current = {}
    local weight = 0
    for _, measure in ipairs(score.measures) do
        local w = math.max(2, #measure.notes)
        if #current > 0 and weight + w > max_weight then
            systems[#systems + 1] = current
            current = {}
            weight = 0
        end
        current[#current + 1] = measure
        weight = weight + w
        if #current == 1 and w > max_weight then
            -- Keep an exceptionally dense measure on its own system.
            systems[#systems + 1] = current
            current = {}
            weight = 0
        end
    end
    if #current > 0 then
        systems[#systems + 1] = current
    end
    return systems
end

local function render_page(system_list, score, opts, page_number)
    local width = opts.width or 600
    local height = opts.height or 800
    local margin = opts.margin or 24
    local line_space = opts.line_space or 8
    local staff_height = line_space * 4
    local half_space = line_space / 2
    local clef_width = opts.clef_width or 42
    local staff_x1 = margin + clef_width
    local staff_x2 = width - margin
    local staff_width = staff_x2 - staff_x1
    local usable_height = height - 2 * margin
    local system_pitch = opts.system_pitch or 120
    local systems_per_page = opts.systems_per_page or math.max(1, math.floor(usable_height / system_pitch))
    local top_extra = (usable_height - systems_per_page * system_pitch) / 2
    local out = {}

    out[#out + 1] = string.format(
        '<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 %d %d">\n',
        width, height, width, height)
    out[#out + 1] = string.format('<rect x="0" y="0" width="%d" height="%d" fill="%s"/>\n',
        width, height, WHITE)

    for system_index, measures in ipairs(system_list) do
        local staff_top = margin + top_extra + (system_index - 1) * system_pitch
            + (system_pitch - staff_height) / 2
        local bottom_y = staff_top + staff_height

        -- Five staff lines.
        for l = 0, 4 do
            local y = staff_top + l * line_space
            out[#out + 1] = line(staff_x1, y, staff_x2, y, 1.4)
        end

        out[#out + 1] = clef(margin + 8, staff_top, staff_height)

        local measure_width = staff_width / #measures
        for m_index, measure in ipairs(measures) do
            local mx1 = staff_x1 + (m_index - 1) * measure_width
            local mx2 = mx1 + measure_width
            local notes = measure.notes
            local total = 0
            for _, note in ipairs(notes) do
                total = total + math.max(note.duration or 0, 0.001)
            end
            if total <= 0 then total = #notes end

            local pad = math.min(12, measure_width * 0.12)
            local inner = math.max(1, measure_width - 2 * pad)
            local cursor = 0
            for _, note in ipairs(notes) do
                local duration = math.max(note.duration or 0, 0.001)
                local frac = (cursor + duration / 2) / total
                local cx = mx1 + pad + frac * inner
                if note.rest then
                    for _, item in ipairs(draw_rest(note, cx, bottom_y - 2 * line_space, half_space)) do
                        out[#out + 1] = item
                    end
                else
                    local cy = bottom_y - note.step * half_space
                    for _, item in ipairs(ledgers(note.step, cx, bottom_y, half_space, staff_top, bottom_y)) do
                        out[#out + 1] = item
                    end
                    for _, item in ipairs(draw_note(note, cx, cy, half_space)) do
                        out[#out + 1] = item
                    end
                end
                cursor = cursor + duration
            end

            -- Barline at the end of each measure.
            if m_index == #measures then
                out[#out + 1] = line(mx2 - 4, staff_top, mx2 - 4, bottom_y, 1.2)
                out[#out + 1] = line(mx2, staff_top, mx2, bottom_y, 2.2)
            else
                out[#out + 1] = line(mx2, staff_top, mx2, bottom_y, 1.2)
            end
        end
    end

    out[#out + 1] = "</svg>\n"
    return table.concat(out)
end

local function systems_per_page(opts)
    local height = opts.height or 800
    local margin = opts.margin or 24
    local system_pitch = opts.system_pitch or 120
    return opts.systems_per_page
        or math.max(1, math.floor((height - 2 * margin) / system_pitch))
end

local function paginate(systems, per_page)
    local pages = {}
    local page = {}
    for _, system in ipairs(systems) do
        page[#page + 1] = system
        if #page == per_page then
            pages[#pages + 1] = page
            page = {}
        end
    end
    if #page > 0 then
        pages[#pages + 1] = page
    end
    return pages
end

--- Renders a parsed score to one or more SVG strings.
-- @tparam table score result of parser.parse()
-- @tparam[opt] table opts {width, height, margin, line_space, system_pitch, max_measure_weight}
-- @treturn table list of SVG strings (one per page); the table also carries
--   a `truncated_pages` field when the page bound was reached
function Renderer.render(score, opts)
    opts = opts or {}
    local result = {}
    if not score or not score.measures or #score.measures == 0 then
        result.truncated_pages = 0
        return result
    end
    local max_weight = opts.max_measure_weight or 16
    local systems = layout_systems(score, max_weight)
    local pages = paginate(systems, systems_per_page(opts))

    local truncated = 0
    for index, page_systems in ipairs(pages) do
        if index <= Renderer.MAX_PAGES then
            result[#result + 1] = render_page(page_systems, score, opts, index)
        else
            truncated = truncated + 1
        end
    end
    result.truncated_pages = truncated
    return result
end

--- Writes rendered pages to SVG files, one page at a time.
-- Each page is rendered, written and released before the next one is
-- generated, so the full set of SVGs is never kept in memory.
-- @tparam table score parsed score
-- @string dir destination directory
-- @string basename file base name
-- @tparam[opt] table opts renderer options; opts.before_write is called
--   before the first byte of every page is written
-- @treturn table|nil list of written paths, or nil and error message
function Renderer.write_files(score, dir, basename, opts)
    opts = opts or {}
    if not score or not score.measures or #score.measures == 0 then
        return nil, "Nothing to render"
    end
    local max_weight = opts.max_measure_weight or 16
    local systems = layout_systems(score, max_weight)
    local per_page = systems_per_page(opts)
    local paths = {}
    local page = {}
    local truncated = 0

    local function flush()
        if #page == 0 then return true end
        if #paths >= Renderer.MAX_PAGES then
            truncated = truncated + 1
            page = {}
            return true
        end
        if opts.before_write then
            opts.before_write()
        end
        local path = string.format("%s/%s_p%d.svg", dir, basename, #paths + 1)
        local file, err = io.open(path, "wb")
        if not file then
            return nil, "Cannot write SVG: " .. tostring(err)
        end
        file:write(render_page(page, score, opts, #paths + 1))
        file:close()
        paths[#paths + 1] = path
        page = {}
        return true
    end

    for _, system in ipairs(systems) do
        page[#page + 1] = system
        if #page == per_page then
            local ok, err = flush()
            if not ok then return nil, err end
        end
    end
    local ok, err = flush()
    if not ok then return nil, err end

    if #paths == 0 then
        return nil, "Nothing to render"
    end
    paths.truncated_pages = truncated
    return paths
end

return Renderer
