-- Host-side tests of the engraving subprocess protocol, run with LuaJIT:
--   SCORETK_ENGRAVE_SERVE=/path/to/scoretk-engrave-serve \
--     timeout 60 prlimit --as=3000000000 luajit test/score_engine_spec.lua
-- A real KOReader BlitBuffer is not needed: Engine.page() falls back to a
-- plain table with uint8_t `data` and a byte `stride` when ffi/blitbuffer
-- cannot be loaded outside KOReader.

ffi = require "ffi"
C = ffi.C
pcall ffi.cdef, [[
int setenv(const char *name, const char *value, int overwrite);
]]

KOROOT = os.getenv("KOROOT") or "/home/jacques/programmes/liseuse/koreader"
package.path = "#{KOROOT}/base/?.lua;./?.lua;" .. package.path

exe = os.getenv "SCORETK_ENGRAVE_SERVE"
error "SCORETK_ENGRAVE_SERVE must point to scoretk-engrave-serve" unless exe

os.execute "mkdir -p tmp"

Engine = require "score_engine"

-- Platform choice: Android serves the line protocol through the FFI library,
-- every other platform (Kobo, host tests) keeps the execv path. The decision
-- comes from KOReader's Device:isAndroid(), injected here without starting a
-- child.
saved_device = package.loaded.device
package.loaded.device = { isAndroid: -> true }
assert Engine.is_android!, "fake Android device was not detected"
assert Engine.backend! == "ffi", "Android must select the FFI backend"
package.loaded.device = { isAndroid: -> false }
assert Engine.backend! == "exec", "Kobo must keep the exec backend"
package.loaded.device = saved_device
assert Engine.backend! == "exec", "host must keep the exec backend"

-- ABI mapping and absolute library path are pure helpers: no load, no fork.
assert Engine.abi_for_arch("arm64") == "arm64-v8a",
  "arm64 must map to arm64-v8a"
assert Engine.abi_for_arch("arm") == "armeabi-v7a",
  "arm must map to armeabi-v7a"
assert Engine.abi_for_arch("x64") == "x86_64",
  "x64 must map to x86_64"
lib64 = Engine.lib_path_for_arch "arm64"
assert lib64 and lib64\match("/lib/arm64%-v8a/libscoretk_ffi%.so$"),
  "wrong arm64 library path: #{tostring lib64}"
lib32 = Engine.lib_path_for_arch "arm"
assert lib32 and lib32\match("/lib/armeabi%-v7a/libscoretk_ffi%.so$"),
  "wrong arm library path: #{tostring lib32}"
lib_x64 = Engine.lib_path_for_arch "x64"
assert lib_x64 and lib_x64\match("/lib/x86_64/libscoretk_ffi%.so$"),
  "wrong x64 library path: #{tostring lib_x64}"
print "OK: Android selects FFI, Kobo selects exec; lib paths map arm64/arm to the two ABIs"

version, err = Engine.version!
assert version, err
print "version: #{version}"

free_page = (bb) ->
  bb\free! if bb and bb.free
  true

count_dark = (bb, width, height) ->
  data = bb.data
  dark = 0
  for row = 0, height - 1
    base = row * bb.stride
    for col = 0, width - 1
      dark += 1 if data[base + col] < 128
  dark

check_score = (path, width, height) ->
  pages, err = Engine.open path, width, height
  assert pages, "open #{path}: #{err}"
  assert pages > 0, "no page in #{path}"
  bb, page_h = Engine.page 0, width, height
  assert bb, "page #{path}: #{page_h}"
  assert page_h >= height,
    "page height #{page_h} is below screen height #{height}"
  dark = count_dark bb, width, page_h
  assert dark > 0, "page 0 of #{path} has no black pixel"
  print "OK: #{path}: #{pages} pages, #{page_h} px high, #{dark} dark pixels"
  bb, page_h

bb, page_h = check_score "samples/ode_to_joy.abc", 600, 800
free_page bb
bb, page_h = check_score "samples/test_breaks_page.musicxml", 800, 1100
free_page bb

width, height = 600, 800
pages, err = Engine.open "samples/ode_to_joy.abc", width, height
assert pages, err

-- `measures <n>` is new: accept both a current engine and an older one that
-- answers `err`, in which case the viewer falls back to page numbers.
first, last, total = Engine.measures 0
if first
  assert last and total, "incomplete measures reply"
  assert first >= 1 and last >= first and total >= last,
    "implausible measures #{first}, #{last}, #{total}"
  print "OK: measures 0 -> #{first} #{last} #{total}"
else
  assert type(last) == "string" and #last > 0, "no measures and no error"
  print "OK: measures unsupported by this engine (fallback): #{last}"

ok, msg = Engine.page 999, width, height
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

-- A rejected size reaches the caller as the engine's own error message.
Engine.set_sizes 9, 1
pages, err = Engine.open "samples/ode_to_joy.abc", width, height
assert pages == nil, "out-of-range size opened unexpectedly"
assert err and err\match("out of range"), "unexpected set error: #{err}"
print "OK: set error fails open: #{err}"
Engine.set_sizes 1, 1
pages, err = Engine.open "samples/ode_to_joy.abc", width, height
assert pages, "open after a rejected set: #{err}"
print "OK: sizes reset after a rejected set"

-- Highest values our settings can send: 400 % of the note setting is scaled
-- by BASE_NOTE_SCALE (0.7) to 2.8, and 300 % of the text setting to 3.0.
-- Both are accepted; one step beyond the engine ceiling is rejected.
Engine.set_sizes 2.8, 3
pages, err = Engine.open "samples/ode_to_joy.abc", width, height
assert pages, "upper size bounds rejected: #{err}"
print "OK: upper size bounds 2.8 / 3.0 accepted"
Engine.set_sizes 3.01, 1
pages, err = Engine.open "samples/ode_to_joy.abc", width, height
assert pages == nil, "scale above the engine ceiling accepted"
assert err and err\match("out of range"), "unexpected set error: #{err}"
print "OK: scale above the engine ceiling rejected: #{err}"
Engine.set_sizes 1, 1
pages, err = Engine.open "samples/ode_to_joy.abc", width, height
assert pages, "open after the bound checks: #{err}"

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
bb, page_h = Engine.page 0, width, height
assert bb, "page after kill: #{page_h}"
dark = count_dark bb, width, page_h
assert dark > 0, "page after kill has no black pixel"
print "OK: dead engine reopened automatically on page request (#{dark} dark pixels)"
free_page bb

Engine.close!
pages, err = Engine.reopen "samples/ode_to_joy.abc", width, height
assert pages, "explicit reopen: #{err}"
bb, page_h = Engine.page 0, width, height
assert bb, "page after explicit reopen: #{page_h}"
print "OK: explicit reopen restored page 0"
free_page bb

-- Part sizes are per part, like set scale: they reach the next open, and
-- `set_part_sizes {}` plus a reopen restores the default rendering exactly.
multipart = "test/two_voices.abc"
pages, err = Engine.open multipart, width, height
assert pages, "open #{multipart}: #{err}"
parts, err = Engine.parts!
assert parts, "parts: #{err}"
assert #parts >= 2, "expected at least two parts, got #{#parts}"
first = parts[1]
assert first and first.name and #first.name > 0, "first part has no name"
assert first.index == 0, "first part index #{first.index} ~= 0"
print "OK: parts lists #{#parts} named parts (first: #{first.name})"

Engine.set_part_sizes {}
bb, page_h = Engine.page 0, width, height
assert bb, "default page: #{page_h}"
base_dark = count_dark bb, width, page_h
base_page = ffi.string ffi.cast("const char *", bb.data), width * page_h
free_page bb

Engine.set_part_sizes { [0]: 50 }
pages, err = Engine.open multipart, width, height
assert pages, "open with a 50 % part: #{err}"
bb, page_h = Engine.page 0, width, height
assert bb, "part-sized page: #{page_h}"
part_dark = count_dark bb, width, page_h
assert part_dark ~= base_dark,
  "part at 50 % left the page unchanged (#{part_dark} dark pixels)"
print "OK: part at 50 % changed the page (#{base_dark} -> #{part_dark} dark pixels)"
free_page bb

Engine.set_part_sizes {}
pages, err = Engine.open multipart, width, height
assert pages, "reopen after clearing part sizes: #{err}"
bb, page_h = Engine.page 0, width, height
assert bb, "restored page: #{page_h}"
assert count_dark(bb, width, page_h) == base_dark,
  "clearing part sizes changed the dark pixel count"
restored_page = ffi.string ffi.cast("const char *", bb.data), width * page_h
assert restored_page == base_page, "clearing part sizes did not restore the exact page"
print "OK: set_part_sizes {} restored the default page"
free_page bb

-- Overlap repeats trailing systems of the previous page: a multi-page score
-- then needs strictly more pages, and going back to 0 restores the count.
sample = "samples/ode_to_joy.abc"
Engine.set_overlap 0
base_pages, err = Engine.open sample, width, height
assert base_pages, "open with overlap 0: #{err}"
assert base_pages > 1, "sample is not multi-page (#{base_pages} pages)"
Engine.set_overlap 1
more_pages, err = Engine.open sample, width, height
assert more_pages, "open with overlap 1: #{err}"
assert more_pages > base_pages,
  "overlap 1 did not add pages (#{base_pages} -> #{more_pages})"
Engine.set_overlap 0
again_pages, err = Engine.open sample, width, height
assert again_pages, "open back with overlap 0: #{err}"
assert again_pages == base_pages,
  "overlap 0 did not restore the page count (#{base_pages} -> #{again_pages})"
print "OK: overlap 1 added pages (#{base_pages} -> #{more_pages}), back to 0 gave #{again_pages}"

read_file = (path) ->
  handle = assert io.open path, "r"
  text = handle\read "*a"
  handle\close!
  text

clear_file = (path) ->
  handle = assert io.open path, "w"
  handle\close!

-- Every `open` must be immediately preceded by `set parts reset`, the part
-- overrides, then `set scale`, `set text`, `set overlap`, `set hide-empty`,
-- `set syllabic-beams` and `set transpose`.
assert_sized_opens = (log, scale, text_scale, part_lines, overlap) ->
  part_lines = part_lines or {}
  overlap = overlap or 0
  lines = {}
  for line in log\gmatch "[^\n]+"
    table.insert lines, line
  prefix = { "set parts reset" }
  for line in *part_lines
    table.insert prefix, line
  table.insert prefix, "set scale #{string.format '%.2f', scale}"
  table.insert prefix, "set text #{string.format '%.2f', text_scale}"
  table.insert prefix, "set overlap #{overlap}"
  table.insert prefix, "set hide-empty #{Engine.hide_empty! and 'on' or 'off'}"
  table.insert prefix, "set syllabic-beams #{Engine.syllabic_beams! and 'on' or 'off'}"
  table.insert prefix, "set transpose #{Engine.transpose!}"
  table.insert prefix, "set ly-score #{Engine.ly_score! and tostring(Engine.ly_score!) or 'auto'}"
  opens = 0
  for i, line in ipairs lines
    continue unless line\match "^open "
    opens += 1
    base = i - #prefix
    assert base >= 1, "open ##{opens} has no preceding set commands"
    for offset, want in ipairs prefix
      got = lines[base + offset - 1]
      assert got == want,
        "open ##{opens} preceded by '#{got}', expected '#{want}'"
  opens

-- Logging wrapper: checks the wire order around open, including the automatic
-- reopen after the engine dies. The real engine still renders the pages.
wrapper = "tmp/score-engine-log-wrapper.sh"
log_path = "tmp/score-engine.log"
handle = assert io.open wrapper, "w"
handle\write [[#!/usr/bin/env bash
exec "$SCORETK_ENGRAVE_REAL" < <(tee -a "$SCORETK_ENGRAVE_LOG")
]]
handle\close!
os.execute "chmod +x #{wrapper}"
assert 0 == C.setenv("SCORETK_ENGRAVE_LOG", log_path, 1), "cannot set SCORETK_ENGRAVE_LOG"
assert 0 == C.setenv("SCORETK_ENGRAVE_REAL", exe, 1), "cannot set SCORETK_ENGRAVE_REAL"
assert 0 == C.setenv("SCORETK_ENGRAVE_SERVE", wrapper, 1), "cannot set SCORETK_ENGRAVE_SERVE"

Engine.close!
Engine.set_sizes 1.2, 0.8
clear_file log_path
pages, err = Engine.open "samples/ode_to_joy.abc", width, height
assert pages, "sized open through logging wrapper: #{err}"
assert assert_sized_opens(read_file(log_path), 1.2, 0.8) == 1, "expected one sized open"
print "OK: set scale/set text precede open"

child = Engine.pid!
assert child and child > 0, "no wrapper child to kill"
assert C.kill(child, 9) == 0, "cannot kill wrapper child"
clear_file log_path
bb, page_h = Engine.page 0, width, height
assert bb, "page after sized kill: #{page_h}"
assert assert_sized_opens(read_file(log_path), 1.2, 0.8) == 1, "expected one sized reopen"
print "OK: set scale/set text precede automatic reopen"
free_page bb

Engine.close!
Engine.set_sizes 1.2, 0.8
Engine.set_part_sizes { [0]: 60, [1]: 200 }
clear_file log_path
pages, err = Engine.open "samples/ode_to_joy.abc", width, height
assert pages, "parts-sized open: #{err}"
assert assert_sized_opens(read_file(log_path), 1.2, 0.8,
  { "set part 0 60", "set part 1 200" }) == 1, "expected one parts-sized open"
print "OK: set parts reset then set part precede open"

-- syllabic-beams is a runtime setting like hide-empty: default on, sent on
-- every open, and replayed after a dead engine restarts.
assert Engine.syllabic_beams! == true, "syllabic-beams must default to on"
Engine.set_syllabic_beams false
assert Engine.syllabic_beams! == false, "set_syllabic_beams(false) did not stick"
Engine.set_syllabic_beams true
assert Engine.syllabic_beams! == true, "set_syllabic_beams(true) did not stick"
print "OK: syllabic-beams runtime setting"

-- transpose is bounded to -12..12 semitones and sent on every open too.
assert Engine.transpose! == 0, "transpose must default to 0"
Engine.set_transpose -2
assert Engine.transpose! == -2, "set_transpose(-2) did not stick"
Engine.set_transpose 99
assert Engine.transpose! == 12, "set_transpose must clamp to 12"
Engine.set_transpose -99
assert Engine.transpose! == -12, "set_transpose must clamp to -12"
Engine.set_transpose 0
print "OK: transpose runtime setting, clamped to -12..12"

Engine.close!
assert 0 == C.setenv("SCORETK_ENGRAVE_SERVE", exe, 1), "cannot restore SCORETK_ENGRAVE_SERVE"
Engine.set_sizes 1, 1
Engine.set_part_sizes {}

-- Fake engines for the two `page` reply formats: width 16, screen height 10.
-- They answer the whole protocol, so a short or extra read would desync the
-- next `version` reply and fail the assertions below.
fake_script = (path, reply, bytes, overlap_reply, measures_reply) ->
  overlap_reply = overlap_reply or "ok"
  measures_reply = measures_reply or "err unknown command"
  handle = assert io.open path, "w"
  handle\write [[#!/usr/bin/env bash
while IFS= read -r line; do
  case "$line" in
    version) echo "ok fake" ;;
    set*overlap*) printf '%s\n' 'OVERLAP_ANSWER' ;;
    measures*) printf '%s\n' 'MEASURES_ANSWER' ;;
    set*) echo ok ;;
    open*) echo "ok 1" ;;
    page*)
      printf 'REPLY\n'
      dd if=/dev/zero bs=BYTES count=1 2>/dev/null | tr '\000' '\377'
      ;;
    close|quit) exit 0 ;;
    *) echo "err unknown command" ;;
  esac
done
]]\gsub("REPLY", reply)\gsub("BYTES", tostring bytes)\gsub("OVERLAP_ANSWER", overlap_reply)\gsub("MEASURES_ANSWER", measures_reply)
  handle\close!
  os.execute "chmod +x #{path}"

old_script = "tmp/fake-engine-old.sh"
fake_script old_script, "ok 160", 160
assert 0 == C.setenv("SCORETK_ENGRAVE_SERVE", old_script, 1), "cannot use old fake engine"
Engine.close!
Engine.set_sizes 1, 1
pages, err = Engine.open "samples/ode_to_joy.abc", 16, 10
assert pages, "open with old-format engine: #{err}"
bb, page_h = Engine.page 0, 16, 10
assert bb, "old-format page: #{page_h}"
assert page_h == 10, "old-format page height #{page_h} ~= screen height 10"
again, err = Engine.version!
assert again == "fake", "old-format page left the stream desynced: #{again or err}"
print "OK: old 'ok <bytes>' page reply accepted (H = h)"
free_page bb

new_script = "tmp/fake-engine-new.sh"
fake_script new_script, "ok 320 20", 320
assert 0 == C.setenv("SCORETK_ENGRAVE_SERVE", new_script, 1), "cannot use new fake engine"
Engine.close!
Engine.set_sizes 1, 1
pages, err = Engine.open "samples/ode_to_joy.abc", 16, 10
assert pages, "open with new-format engine: #{err}"
bb, page_h = Engine.page 0, 16, 10
assert bb, "new-format page: #{page_h}"
assert page_h == 20, "new-format page height #{page_h} ~= 20"
assert page_h >= 10, "new-format page height #{page_h} is below screen height"
assert bb.stride == 16, "new-format page stride #{bb.stride} ~= width 16"
again, err = Engine.version!
assert again == "fake", "new-format page left the stream desynced: #{again or err}"
print "OK: new 'ok <bytes> <H>' page reply accepted (H = 20 >= h = 10)"
free_page bb

-- A binary predating `set overlap` answers `err`: log it but still open.
no_overlap_script = "tmp/fake-engine-no-overlap.sh"
fake_script no_overlap_script, "ok 160", 160, "err unknown command"
assert 0 == C.setenv("SCORETK_ENGRAVE_SERVE", no_overlap_script, 1),
  "cannot use engine without overlap"
Engine.close!
Engine.set_sizes 1, 1
Engine.set_overlap 2
pages, err = Engine.open "samples/ode_to_joy.abc", 16, 10
assert pages, "open despite unsupported overlap: #{err}"
bb, page_h = Engine.page 0, 16, 10
assert bb, "page with unsupported overlap: #{page_h}"
again, err = Engine.version!
assert again == "fake", "unsupported overlap left the stream desynced: #{again or err}"
print "OK: engine 'err' on set overlap did not block the open"
free_page bb
Engine.set_overlap 0
Engine.close!

-- A fake engine that speaks `measures`: the three ordinals must come back in
-- order and leave the stream in sync for the next request.
measures_script = "tmp/fake-engine-measures.sh"
fake_script measures_script, "ok 160", 160, "ok", "ok 12 20 64"
assert 0 == C.setenv("SCORETK_ENGRAVE_SERVE", measures_script, 1),
  "cannot use measures fake engine"
Engine.close!
Engine.set_sizes 1, 1
pages, err = Engine.open "samples/ode_to_joy.abc", 16, 10
assert pages, "open with measures fake engine: #{err}"
first, last, total = Engine.measures 0
assert first == 12 and last == 20 and total == 64,
  "measures parsed as #{tostring first}, #{tostring last}, #{tostring total}"
print "OK: measures reply parsed (12 20 64)"
again, err = Engine.version!
assert again == "fake", "measures left the stream desynced: #{again or err}"
Engine.close!

-- An old engine (no measures case in its script) answers `err`: that is a
-- clean nil, err and the stream stays usable.
assert 0 == C.setenv("SCORETK_ENGRAVE_SERVE", old_script, 1),
  "cannot use old fake engine without measures"
Engine.close!
Engine.set_sizes 1, 1
pages, err = Engine.open "samples/ode_to_joy.abc", 16, 10
assert pages, "open with engine without measures: #{err}"
first, fallback_err = Engine.measures 0
assert first == nil and type(fallback_err) == "string" and #fallback_err > 0,
  "unsupported measures did not report a clean fallback"
print "OK: engine 'err' on measures reported as fallback: #{fallback_err}"
again, err = Engine.version!
assert again == "fake", "measures err left the stream desynced: #{again or err}"
Engine.close!

-- Pure ratio → page helper, with simulated `measures` replies. The three
-- pages hold ordinals 1..4, 5..8 and 9..12 (total 12).
replies = {
  { 1, 4, 12 }
  { 5, 8, 12 }
  { 9, 12, 12 }
}
probes = {}
cached_fn = (n) ->
  probes[#probes + 1] = n
  unpack replies[n + 1]
page, exact = Engine.page_for_ratio 0, 3, cached_fn
assert exact and page == 0, "ratio 0 gave page #{page} (exact #{tostring exact})"
page, exact = Engine.page_for_ratio 0.5, 3, cached_fn
assert exact and page == 1, "ratio 0.5 gave page #{page} (exact #{tostring exact})"
page, exact = Engine.page_for_ratio 0.99, 3, cached_fn
assert exact and page == 2, "ratio 0.99 gave page #{page} (exact #{tostring exact})"
assert #probes <= 9, "binary search probed too many pages (#{#probes})"
print "OK: page_for_ratio mapped 0 / 0.5 / 0.99 to pages 0 / 1 / 2"

-- An old engine has no measures: fall back to ceil(ratio * pages) - 1.
no_measures = -> nil
page, exact = Engine.page_for_ratio 0.5, 4, no_measures
assert page == 1 and exact == false, "fallback gave #{page} (exact #{tostring exact})"
page, exact = Engine.page_for_ratio 1, 4, no_measures
assert page == 3, "ratio 1 fallback gave #{page}"
page, exact = Engine.page_for_ratio(-1, 4, no_measures)
assert page == 0, "ratio -1 fallback gave #{page}"
print "OK: page_for_ratio fell back to ceil(ratio * pages) - 1"

assert 0 == C.setenv("SCORETK_ENGRAVE_SERVE", exe, 1), "cannot restore SCORETK_ENGRAVE_SERVE"
assert Engine.pid! == nil, "engine still running after close"
print "OK: score_engine"
