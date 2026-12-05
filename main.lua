-- Generic fingerprint-based module loader. For a required name `a.b`, prefer
-- the committed precompiled `a/b.lua` when its `a/b.lua.sha256` sidecar still
-- matches the current `a/b.moon`; otherwise compile from the .moon with the
-- embedded MoonScript and best-effort refresh both committed files. A stale or
-- missing .lua never makes startup fail. Modules without a .moon are left to
-- the following searchers.
local script_path = debug.getinfo(1, "S").source:match("@(.*/)") or "./"

-- Both the plugin modules and the embedded compiler must be reachable without
-- relying on a system-wide MoonScript install. lpeg comes from KOReader.
package.path = script_path .. "?.lua;" .. script_path .. "?/init.lua;" .. package.path

local sha256 = require("ffi/sha2").sha256

local function readFile(path)
    local f = io.open(path, "rb")
    if not f then return nil end
    local content = f:read("*a")
    f:close()
    return content
end

local function writeFile(path, content)
    local f = io.open(path, "wb")
    if not f then return false end
    f:write(content)
    f:close()
    return true
end

local function loadModule(name, moon_path, lua_path, hash_path)
    local moon_src = assert(readFile(moon_path), "missing source: " .. moon_path)
    local expected_hash = sha256(moon_src)

    local recorded_hash = readFile(hash_path)
    if recorded_hash and recorded_hash:match("^%x+") == expected_hash then
        local chunk = loadfile(lua_path)
        if chunk then return chunk end
        -- committed .lua exists but failed to load (corrupt?): fall through
        -- and recompile from source below.
    end

    -- Lazy: the compiler is only needed when the cache cannot be trusted, so
    -- a normal startup pays no MoonScript parsing cost.
    local ok_moonscript, moonscript = pcall(require, "moonscript")
    if not ok_moonscript then
        -- Even with a broken compiler, a committed .lua is better than no
        -- module at all: startup must not fail over a stale/missing cache.
        local chunk = loadfile(lua_path)
        if chunk then return chunk end
        error(("%s: no valid precompiled %s, and MoonScript is not available "
            .. "to compile %s: %s"):format(name, lua_path, moon_path,
            tostring(moonscript)))
    end
    -- require("moonscript") installs its own .moon searcher at position 2;
    -- drop it so this fingerprint searcher keeps handling plugin modules.
    if moonscript.remove_loader then moonscript.remove_loader() end
    local chunk = assert(moonscript.loadfile(moon_path))

    -- Best-effort refresh of the committed pair, never fatal if it can't be
    -- written (e.g. a read-only checkout). moonc -p adds the trailing newline
    -- that moonscript.to_lua omits; keep the .lua byte-identical to moonc.
    local ok_lua, lua_src = pcall(moonscript.to_lua, moon_src)
    if ok_lua and lua_src then
        writeFile(lua_path, lua_src .. "\n")
        writeFile(hash_path, expected_hash)
    end

    return chunk
end

local function searcher(name)
    -- The embedded compiler ships .lua files only; never try to treat it as
    -- a plugin module. The ordinary path searcher will find it.
    if name == "moonscript" or name:match("^moonscript%.") then return nil end

    local rel = name:gsub("%.", "/")
    local moon_path = script_path .. rel .. ".moon"
    if not readFile(moon_path) then
        moon_path = script_path .. rel .. "/init.moon"
        if not readFile(moon_path) then return nil end
    end
    local lua_path = moon_path:gsub("%.moon$", ".lua")
    local hash_path = lua_path .. ".sha256"

    return function(...)
        local chunk = loadModule(name, moon_path, lua_path, hash_path)
        return chunk(...)
    end
end

table.insert(package.loaders, 2, searcher)

return require("score_main")
