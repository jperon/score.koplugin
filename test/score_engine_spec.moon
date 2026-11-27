-- Host-side tests of the engraving subprocess protocol, run with LuaJIT:
--   SCORETK_ENGRAVE_SERVE=/path/to/scoretk-engrave-serve \
--     timeout 60 prlimit --as=3000000000 luajit test/score_engine_spec.lua
-- A real KOReader BlitBuffer is not needed: any table with uint8_t `data`
-- and a byte `stride` has the shape used by Engine.page().

ffi = require "ffi"
C = ffi.C

KOROOT = os.getenv("KOROOT") or "/home/jacques/programmes/liseuse/koreader"
package.path = "#{KOROOT}/base/?.lua;./?.lua;" .. package.path

exe = os.getenv "SCORETK_ENGRAVE_SERVE"
error "SCORETK_ENGRAVE_SERVE must point to scoretk-engrave-serve" unless exe

Engine = require "score_engine"

version, err = Engine.version!
assert version, err
print "version: #{version}"

check_score = (path, width, height) ->
  pages, err = Engine.open path, width, height
  assert pages, "open #{path}: #{err}"
  assert pages > 0, "no page in #{path}"
  buffer = ffi.new "uint8_t[?]", width * height
  bb = data: buffer, stride: width
  ok, msg = Engine.page 0, bb, width, height
  assert ok, "page #{path}: #{msg}"
  dark = 0
  for i = 0, width * height - 1
    dark = dark + 1 if buffer[i] < 128
  assert dark > 0, "page 0 of #{path} has no black pixel"
  print "OK: #{path}: #{pages} pages, #{dark} dark pixels"
  buffer, bb

buffer, bb = check_score "samples/ode_to_joy.abc", 600, 800
check_score "samples/test_breaks_page.musicxml", 800, 1100

-- Padded stride: each row must land at its own offset, without padding bytes.
width, height = 600, 800
pages, err = Engine.open "samples/ode_to_joy.abc", width, height
assert pages, err
ok, msg = Engine.page 0, bb, width, height
assert ok, msg
stride = width + 16
padded = ffi.new "uint8_t[?]", stride * height
padded_bb = data: padded, stride: stride
ok, msg = Engine.page 0, padded_bb, width, height
assert ok, "padded page: #{msg}"
assert C.memcmp(buffer, padded, width) == 0, "padded row 0 differs"
print "OK: padded stride rendered row by row"

ok, msg = Engine.page 999, bb, width, height
assert ok == nil, "out-of-range page accepted"
assert(msg\match("out of range"), "unexpected error: #{msg}")
print "OK: out-of-range page rejected: #{msg}"

bad = "tmp/invalid-score.musicxml"
f = assert io.open(bad, "w")
f\write "this is not a score\n"
f\close!
pages, err = Engine.open bad, width, height
assert pages == nil, "invalid file opened unexpectedly"
assert err and #err > 0, "invalid file gave no error message"
print "OK: invalid file rejected: #{err}"
again, err = Engine.version!
assert again, "engine stopped answering after an error: #{err}"
print "OK: engine still answers after an error: #{again}"

-- Kill OUR OWN child from outside and check the error is clean and reaped.
child = Engine.pid!
assert child and child > 0, "no engine child to kill"
assert C.kill(child, 9) == 0, "cannot kill own engine child"
version, err = Engine.version!
assert version == nil, "engine answered after being killed"
print "OK: dead engine reported: #{err}"
assert Engine.pid! == nil, "dead engine still registered"
status = ffi.new "int[1]"
assert C.waitpid(child, status, C.WNOHANG) == -1, "engine child left as zombie"
print "OK: no zombie after external kill"

-- The next page request restarts the engine and reopens the same score once.
ok, msg = Engine.page 0, bb, width, height
assert ok, "page after kill: #{msg}"
dark = 0
for i = 0, width * height - 1
  dark = dark + 1 if buffer[i] < 128
assert dark > 0, "page after kill has no black pixel"
print "OK: dead engine reopened automatically on page request (#{dark} dark pixels)"

Engine.close!
pages, err = Engine.reopen "samples/ode_to_joy.abc", width, height
assert pages, "explicit reopen: #{err}"
ok, msg = Engine.page 0, bb, width, height
assert ok, "page after explicit reopen: #{msg}"
print "OK: explicit reopen restored page 0"

Engine.close!
assert Engine.pid! == nil, "engine still running after close"
print "OK: score_engine"
