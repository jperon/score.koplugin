local ffi = require("ffi")
local C = ffi.C
local KOROOT = os.getenv("KOROOT") or "/home/jacques/programmes/liseuse/koreader"
package.path = (tostring(KOROOT) .. "/base/?.lua;./?.lua;") .. package.path
local exe = os.getenv("SCORETK_ENGRAVE_SERVE")
if not (exe) then
  error("SCORETK_ENGRAVE_SERVE must point to scoretk-engrave-serve")
end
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
Engine.close()
assert(Engine.pid() == nil, "engine still running after close")
return print("OK: score_engine")
