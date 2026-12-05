-- Preload pure-Lua parser (slow.lua) as moonscript.parse.native to avoid C dependency.
-- Mirrors spec/use_slow_parser.moon from upstream leafo/moonscript@26d68f2.
local script_path = debug.getinfo(1, "S").source:match("@(.*/)") or "./"
local slow = dofile(script_path .. "moonscript/parse/slow.lua")
package.loaded["moonscript.parse.native"] = slow
package.preload["moonscript.parse.native"] = function() return slow end

return require "moonscript.init"