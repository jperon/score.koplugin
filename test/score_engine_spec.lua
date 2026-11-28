local ffi = require("ffi")
local C = ffi.C
pcall(ffi.cdef, [[int setenv(const char *name, const char *value, int overwrite);
]])
local KOROOT = os.getenv("KOROOT") or "/home/jacques/programmes/liseuse/koreader"
package.path = (tostring(KOROOT) .. "/base/?.lua;./?.lua;") .. package.path
local exe = os.getenv("SCORETK_ENGRAVE_SERVE")
if not (exe) then
  error("SCORETK_ENGRAVE_SERVE must point to scoretk-engrave-serve")
end
os.execute("mkdir -p tmp")
local Engine = require("score_engine")
local version, err = Engine.version()
assert(version, err)
print("version: " .. tostring(version))
local check_score
check_score = function(path, width, height)
  local pages
  pages, err = Engine.open(path, width, height)
  assert(pages, "open " .. tostring(path) .. ": " .. tostring(err))
  assert(pages > 0, "no page in " .. tostring(path))
  local buffer = ffi.new("uint8_t[?]", width * height)
  local bb = {
    data = buffer,
    stride = width
  }
  local ok, msg = Engine.page(0, bb, width, height)
  assert(ok, "page " .. tostring(path) .. ": " .. tostring(msg))
  local dark = 0
  for i = 0, width * height - 1 do
    if buffer[i] < 128 then
      dark = dark + 1
    end
  end
  assert(dark > 0, "page 0 of " .. tostring(path) .. " has no black pixel")
  print("OK: " .. tostring(path) .. ": " .. tostring(pages) .. " pages, " .. tostring(dark) .. " dark pixels")
  return buffer, bb
end
local buffer, bb = check_score("samples/ode_to_joy.abc", 600, 800)
check_score("samples/test_breaks_page.musicxml", 800, 1100)
local width, height = 600, 800
local pages
pages, err = Engine.open("samples/ode_to_joy.abc", width, height)
assert(pages, err)
local ok, msg = Engine.page(0, bb, width, height)
assert(ok, msg)
local stride = width + 16
local padded = ffi.new("uint8_t[?]", stride * height)
local padded_bb = {
  data = padded,
  stride = stride
}
ok, msg = Engine.page(0, padded_bb, width, height)
assert(ok, "padded page: " .. tostring(msg))
assert(C.memcmp(buffer, padded, width) == 0, "padded row 0 differs")
print("OK: padded stride rendered row by row")
ok, msg = Engine.page(999, bb, width, height)
assert(ok == nil, "out-of-range page accepted")
assert(msg:match("out of range"), "unexpected error: " .. tostring(msg))
print("OK: out-of-range page rejected: " .. tostring(msg))
local bad = "tmp/invalid-score.musicxml"
local f = assert(io.open(bad, "w"))
f:write("this is not a score\n")
f:close()
pages, err = Engine.open(bad, width, height)
assert(pages == nil, "invalid file opened unexpectedly")
assert(err and #err > 0, "invalid file gave no error message")
print("OK: invalid file rejected: " .. tostring(err))
local again
again, err = Engine.version()
assert(again, "engine stopped answering after an error: " .. tostring(err))
print("OK: engine still answers after an error: " .. tostring(again))
Engine.set_sizes(9, 1)
pages, err = Engine.open("samples/ode_to_joy.abc", width, height)
assert(pages == nil, "out-of-range size opened unexpectedly")
assert(err and err:match("out of range"), "unexpected set error: " .. tostring(err))
print("OK: set error fails open: " .. tostring(err))
Engine.set_sizes(1, 1)
pages, err = Engine.open("samples/ode_to_joy.abc", width, height)
assert(pages, "open after a rejected set: " .. tostring(err))
print("OK: sizes reset after a rejected set")
local child = Engine.pid()
assert(child and child > 0, "no engine child to kill")
assert(C.kill(child, 9) == 0, "cannot kill own engine child")
version, err = Engine.version()
assert(version == nil, "engine answered after being killed")
print("OK: dead engine reported: " .. tostring(err))
assert(Engine.pid() == nil, "dead engine still registered")
local status = ffi.new("int[1]")
assert(C.waitpid(child, status, C.WNOHANG) == -1, "engine child left as zombie")
print("OK: no zombie after external kill")
ok, msg = Engine.page(0, bb, width, height)
assert(ok, "page after kill: " .. tostring(msg))
local dark = 0
for i = 0, width * height - 1 do
  if buffer[i] < 128 then
    dark = dark + 1
  end
end
assert(dark > 0, "page after kill has no black pixel")
print("OK: dead engine reopened automatically on page request (" .. tostring(dark) .. " dark pixels)")
Engine.close()
pages, err = Engine.reopen("samples/ode_to_joy.abc", width, height)
assert(pages, "explicit reopen: " .. tostring(err))
ok, msg = Engine.page(0, bb, width, height)
assert(ok, "page after explicit reopen: " .. tostring(msg))
print("OK: explicit reopen restored page 0")
local read_file
read_file = function(path)
  local handle = assert(io.open(path, "r"))
  local text = handle:read("*a")
  handle:close()
  return text
end
local clear_file
clear_file = function(path)
  local handle = assert(io.open(path, "w"))
  return handle:close()
end
local assert_sized_opens
assert_sized_opens = function(log, scale, text_scale)
  local lines = { }
  for line in log:gmatch("[^\n]+") do
    table.insert(lines, line)
  end
  local opens = 0
  for i, line in ipairs(lines) do
    local _continue_0 = false
    repeat
      if not (line:match("^open ")) then
        _continue_0 = true
        break
      end
      opens = opens + 1
      assert(i > 2, "open #" .. tostring(opens) .. " has no preceding set commands")
      local scale_line, text_line = lines[i - 2], lines[i - 1]
      local expected_scale = "set scale " .. tostring(string.format('%.2f', scale))
      local expected_text = "set text " .. tostring(string.format('%.2f', text_scale))
      assert(scale_line == expected_scale, "open #" .. tostring(opens) .. " preceded by '" .. tostring(scale_line) .. "', expected '" .. tostring(expected_scale) .. "'")
      assert(text_line == expected_text, "open #" .. tostring(opens) .. " preceded by '" .. tostring(text_line) .. "', expected '" .. tostring(expected_text) .. "'")
      _continue_0 = true
    until true
    if not _continue_0 then
      break
    end
  end
  return opens
end
local wrapper = "tmp/score-engine-log-wrapper.sh"
local log_path = "tmp/score-engine.log"
local handle = assert(io.open(wrapper, "w"))
handle:write([[#!/usr/bin/env bash
exec "$SCORETK_ENGRAVE_REAL" < <(tee -a "$SCORETK_ENGRAVE_LOG")
]])
handle:close()
os.execute("chmod +x " .. tostring(wrapper))
assert(0 == C.setenv("SCORETK_ENGRAVE_LOG", log_path, 1), "cannot set SCORETK_ENGRAVE_LOG")
assert(0 == C.setenv("SCORETK_ENGRAVE_REAL", exe, 1), "cannot set SCORETK_ENGRAVE_REAL")
assert(0 == C.setenv("SCORETK_ENGRAVE_SERVE", wrapper, 1), "cannot set SCORETK_ENGRAVE_SERVE")
Engine.close()
Engine.set_sizes(1.2, 0.8)
clear_file(log_path)
pages, err = Engine.open("samples/ode_to_joy.abc", width, height)
assert(pages, "sized open through logging wrapper: " .. tostring(err))
assert(assert_sized_opens(read_file(log_path), 1.2, 0.8) == 1, "expected one sized open")
print("OK: set scale/set text precede open")
child = Engine.pid()
assert(child and child > 0, "no wrapper child to kill")
assert(C.kill(child, 9) == 0, "cannot kill wrapper child")
clear_file(log_path)
ok, msg = Engine.page(0, bb, width, height)
assert(ok, "page after sized kill: " .. tostring(msg))
assert(assert_sized_opens(read_file(log_path), 1.2, 0.8) == 1, "expected one sized reopen")
print("OK: set scale/set text precede automatic reopen")
Engine.close()
assert(0 == C.setenv("SCORETK_ENGRAVE_SERVE", exe, 1), "cannot restore SCORETK_ENGRAVE_SERVE")
Engine.set_sizes(1, 1)
Engine.close()
assert(Engine.pid() == nil, "engine still running after close")
return print("OK: score_engine")
