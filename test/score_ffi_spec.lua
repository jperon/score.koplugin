local ffi = require("ffi")
package.path = "./?.lua;" .. package.path
local lib_path = os.getenv("SCORETK_ENGRAVE_LIB")
if not (lib_path) then
  error("SCORETK_ENGRAVE_LIB must point to libscoretk_engrave_ffi.so")
end
local Score_ffi = require("score_ffi")
local version = Score_ffi.version()
if not (version and #version > 0) then
  error("empty version string")
end
print("version: " .. tostring(version))
local check_score
check_score = function(path, width, height)
  local doc, err = Score_ffi.open(path, width, height)
  assert(doc ~= nil, "cannot open " .. tostring(path) .. ": " .. tostring(err))
  local pages = Score_ffi.page_count(doc)
  assert(pages and pages > 0, "no page in " .. tostring(path))
  local buffer = ffi.new("uint8_t[?]", width * height)
  local ok, msg = Score_ffi.render(doc, 0, buffer, width, height, width)
  assert(ok, "render " .. tostring(path) .. ": " .. tostring(msg))
  local dark = 0
  for i = 0, width * height - 1 do
    if buffer[i] < 128 then
      dark = dark + 1
    end
  end
  assert(dark > 0, "page 0 of " .. tostring(path) .. " has no black pixel")
  Score_ffi.close(doc)
  return print("OK: " .. tostring(path) .. ": " .. tostring(pages) .. " pages, " .. tostring(dark) .. " dark pixels")
end
check_score("samples/ode_to_joy.abc", 600, 800)
check_score("samples/test_breaks_page.musicxml", 800, 1100)
local bad_path = "tmp/invalid-score.musicxml"
local f = assert(io.open(bad_path, "w"))
f:write("this is not a score\n")
f:close()
local doc, err = Score_ffi.open(bad_path, 600, 800)
assert(doc == nil, "invalid file opened unexpectedly")
assert(err and #err > 0, "invalid file gave no error message")
print("OK: invalid file rejected: " .. tostring(err))
local other_bad = "tmp/invalid-score.bin"
f = assert(io.open(other_bad, "w"))
f:write("this is not a score\n")
f:close()
doc, err = Score_ffi.open(other_bad, 600, 800)
assert(doc == nil, "unsupported format opened unexpectedly")
print("OK: unsupported format rejected: " .. tostring(err))
return print("OK: score_ffi")
