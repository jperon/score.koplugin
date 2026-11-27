-- Host-side smoke test of the FFI binding, run directly with LuaJIT:
--   nix-shell -p luajit --run "SCORETK_ENGRAVE_LIB=… luajit test/score_ffi_spec.lua"
-- A real KOReader blitbuffer is not needed: a uint8_t array has the same
-- layout as a BB8 row (0 = black, 255 = white).

ffi = require "ffi"

package.path = "./?.lua;" .. package.path

lib_path = os.getenv "SCORETK_ENGRAVE_LIB"
error "SCORETK_ENGRAVE_LIB must point to libscoretk_engrave_ffi.so" unless lib_path

Score_ffi = require "score_ffi"

version = Score_ffi.version!
error "empty version string" unless version and #version > 0
print "version: #{version}"

check_score = (path, width, height) ->
  doc, err = Score_ffi.open path, width, height
  assert(doc ~= nil, "cannot open #{path}: #{err}")
  pages = Score_ffi.page_count doc
  assert(pages and pages > 0, "no page in #{path}")
  buffer = ffi.new "uint8_t[?]", width * height
  ok, msg = Score_ffi.render doc, 0, buffer, width, height, width
  assert(ok, "render #{path}: #{msg}")
  dark = 0
  for i = 0, width * height - 1
    dark = dark + 1 if buffer[i] < 128
  assert(dark > 0, "page 0 of #{path} has no black pixel")
  Score_ffi.close doc
  print "OK: #{path}: #{pages} pages, #{dark} dark pixels"

check_score "samples/ode_to_joy.abc", 600, 800
check_score "samples/test_breaks_page.musicxml", 800, 1100

-- ABC is deliberately tolerant of prose; a broken MusicXML is not.
bad_path = "tmp/invalid-score.musicxml"
f = assert io.open(bad_path, "w")
f\write "this is not a score\n"
f\close!
doc, err = Score_ffi.open bad_path, 600, 800
assert(doc == nil, "invalid file opened unexpectedly")
assert(err and #err > 0, "invalid file gave no error message")
print "OK: invalid file rejected: #{err}"

other_bad = "tmp/invalid-score.bin"
f = assert io.open(other_bad, "w")
f\write "this is not a score\n"
f\close!
doc, err = Score_ffi.open other_bad, 600, 800
assert(doc == nil, "unsupported format opened unexpectedly")
print "OK: unsupported format rejected: #{err}"

print "OK: score_ffi"
