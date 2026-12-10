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
local saved_device = package.loaded.device
package.loaded.device = {
  isAndroid = function()
    return true
  end
}
assert(Engine.is_android(), "fake Android device was not detected")
assert(Engine.backend() == "ffi", "Android must select the FFI backend")
package.loaded.device = {
  isAndroid = function()
    return false
  end
}
assert(Engine.backend() == "exec", "Kobo must keep the exec backend")
package.loaded.device = saved_device
assert(Engine.backend() == "exec", "host must keep the exec backend")
assert(Engine.abi_for_arch("arm64") == "arm64-v8a", "arm64 must map to arm64-v8a")
assert(Engine.abi_for_arch("arm") == "armeabi-v7a", "arm must map to armeabi-v7a")
assert(Engine.abi_for_arch("x64") == "x86_64", "x64 must map to x86_64")
local lib64 = Engine.lib_path_for_arch("arm64")
assert(lib64 and lib64:match("/lib/arm64%-v8a/libscoretk_ffi%.so$"), "wrong arm64 library path: " .. tostring(tostring(lib64)))
local lib32 = Engine.lib_path_for_arch("arm")
assert(lib32 and lib32:match("/lib/armeabi%-v7a/libscoretk_ffi%.so$"), "wrong arm library path: " .. tostring(tostring(lib32)))
local lib_x64 = Engine.lib_path_for_arch("x64")
assert(lib_x64 and lib_x64:match("/lib/x86_64/libscoretk_ffi%.so$"), "wrong x64 library path: " .. tostring(tostring(lib_x64)))
print("OK: Android selects FFI, Kobo selects exec; lib paths map arm64/arm to the two ABIs")
local version, err = Engine.version()
assert(version, err)
print("version: " .. tostring(version))
local free_page
free_page = function(bb)
  if bb and bb.free then
    bb:free()
  end
  return true
end
local count_dark
count_dark = function(bb, width, height)
  local data = bb.data
  local dark = 0
  for row = 0, height - 1 do
    local base = row * bb.stride
    for col = 0, width - 1 do
      if data[base + col] < 128 then
        dark = dark + 1
      end
    end
  end
  return dark
end
local check_score
check_score = function(path, width, height)
  local pages
  pages, err = Engine.open(path, width, height)
  assert(pages, "open " .. tostring(path) .. ": " .. tostring(err))
  assert(pages > 0, "no page in " .. tostring(path))
  local bb, page_h = Engine.page(0, width, height)
  assert(bb, "page " .. tostring(path) .. ": " .. tostring(page_h))
  assert(page_h >= height, "page height " .. tostring(page_h) .. " is below screen height " .. tostring(height))
  local dark = count_dark(bb, width, page_h)
  assert(dark > 0, "page 0 of " .. tostring(path) .. " has no black pixel")
  print("OK: " .. tostring(path) .. ": " .. tostring(pages) .. " pages, " .. tostring(page_h) .. " px high, " .. tostring(dark) .. " dark pixels")
  return bb, page_h
end
local bb, page_h = check_score("samples/ode_to_joy.abc", 600, 800)
free_page(bb)
bb, page_h = check_score("samples/test_breaks_page.musicxml", 800, 1100)
free_page(bb)
local width, height = 600, 800
local pages
pages, err = Engine.open("samples/ode_to_joy.abc", width, height)
assert(pages, err)
local first, last, total = Engine.measures(0)
if first then
  assert(last and total, "incomplete measures reply")
  assert(first >= 1 and last >= first and total >= last, "implausible measures " .. tostring(first) .. ", " .. tostring(last) .. ", " .. tostring(total))
  print("OK: measures 0 -> " .. tostring(first) .. " " .. tostring(last) .. " " .. tostring(total))
else
  assert(type(last) == "string" and #last > 0, "no measures and no error")
  print("OK: measures unsupported by this engine (fallback): " .. tostring(last))
end
local ok, msg = Engine.page(999, width, height)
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
Engine.set_sizes(2.8, 3)
pages, err = Engine.open("samples/ode_to_joy.abc", width, height)
assert(pages, "upper size bounds rejected: " .. tostring(err))
print("OK: upper size bounds 2.8 / 3.0 accepted")
Engine.set_sizes(3.01, 1)
pages, err = Engine.open("samples/ode_to_joy.abc", width, height)
assert(pages == nil, "scale above the engine ceiling accepted")
assert(err and err:match("out of range"), "unexpected set error: " .. tostring(err))
print("OK: scale above the engine ceiling rejected: " .. tostring(err))
Engine.set_sizes(1, 1)
pages, err = Engine.open("samples/ode_to_joy.abc", width, height)
assert(pages, "open after the bound checks: " .. tostring(err))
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
bb, page_h = Engine.page(0, width, height)
assert(bb, "page after kill: " .. tostring(page_h))
local dark = count_dark(bb, width, page_h)
assert(dark > 0, "page after kill has no black pixel")
print("OK: dead engine reopened automatically on page request (" .. tostring(dark) .. " dark pixels)")
free_page(bb)
Engine.close()
pages, err = Engine.reopen("samples/ode_to_joy.abc", width, height)
assert(pages, "explicit reopen: " .. tostring(err))
bb, page_h = Engine.page(0, width, height)
assert(bb, "page after explicit reopen: " .. tostring(page_h))
print("OK: explicit reopen restored page 0")
free_page(bb)
local multipart = "test/two_voices.abc"
pages, err = Engine.open(multipart, width, height)
assert(pages, "open " .. tostring(multipart) .. ": " .. tostring(err))
local parts
parts, err = Engine.parts()
assert(parts, "parts: " .. tostring(err))
assert(#parts >= 2, "expected at least two parts, got " .. tostring(#parts))
first = parts[1]
assert(first and first.name and #first.name > 0, "first part has no name")
assert(first.index == 0, "first part index " .. tostring(first.index) .. " ~= 0")
print("OK: parts lists " .. tostring(#parts) .. " named parts (first: " .. tostring(first.name) .. ")")
Engine.set_part_sizes({ })
bb, page_h = Engine.page(0, width, height)
assert(bb, "default page: " .. tostring(page_h))
local base_dark = count_dark(bb, width, page_h)
local base_page = ffi.string(ffi.cast("const char *", bb.data), width * page_h)
free_page(bb)
Engine.set_part_sizes({
  [0] = 50
})
pages, err = Engine.open(multipart, width, height)
assert(pages, "open with a 50 % part: " .. tostring(err))
bb, page_h = Engine.page(0, width, height)
assert(bb, "part-sized page: " .. tostring(page_h))
local part_dark = count_dark(bb, width, page_h)
assert(part_dark ~= base_dark, "part at 50 % left the page unchanged (" .. tostring(part_dark) .. " dark pixels)")
print("OK: part at 50 % changed the page (" .. tostring(base_dark) .. " -> " .. tostring(part_dark) .. " dark pixels)")
free_page(bb)
Engine.set_part_sizes({ })
pages, err = Engine.open(multipart, width, height)
assert(pages, "reopen after clearing part sizes: " .. tostring(err))
bb, page_h = Engine.page(0, width, height)
assert(bb, "restored page: " .. tostring(page_h))
assert(count_dark(bb, width, page_h) == base_dark, "clearing part sizes changed the dark pixel count")
local restored_page = ffi.string(ffi.cast("const char *", bb.data), width * page_h)
assert(restored_page == base_page, "clearing part sizes did not restore the exact page")
print("OK: set_part_sizes {} restored the default page")
free_page(bb)
local sample = "samples/ode_to_joy.abc"
Engine.set_overlap(0)
local base_pages
base_pages, err = Engine.open(sample, width, height)
assert(base_pages, "open with overlap 0: " .. tostring(err))
assert(base_pages > 1, "sample is not multi-page (" .. tostring(base_pages) .. " pages)")
Engine.set_overlap(1)
local more_pages
more_pages, err = Engine.open(sample, width, height)
assert(more_pages, "open with overlap 1: " .. tostring(err))
assert(more_pages > base_pages, "overlap 1 did not add pages (" .. tostring(base_pages) .. " -> " .. tostring(more_pages) .. ")")
Engine.set_overlap(0)
local again_pages
again_pages, err = Engine.open(sample, width, height)
assert(again_pages, "open back with overlap 0: " .. tostring(err))
assert(again_pages == base_pages, "overlap 0 did not restore the page count (" .. tostring(base_pages) .. " -> " .. tostring(again_pages) .. ")")
print("OK: overlap 1 added pages (" .. tostring(base_pages) .. " -> " .. tostring(more_pages) .. "), back to 0 gave " .. tostring(again_pages))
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
assert_sized_opens = function(log, scale, text_scale, part_lines, overlap)
  part_lines = part_lines or { }
  overlap = overlap or 0
  local lines = { }
  for line in log:gmatch("[^\n]+") do
    table.insert(lines, line)
  end
  local prefix = {
    "set parts reset"
  }
  for _index_0 = 1, #part_lines do
    local line = part_lines[_index_0]
    table.insert(prefix, line)
  end
  table.insert(prefix, "set scale " .. tostring(string.format('%.2f', scale)))
  table.insert(prefix, "set text " .. tostring(string.format('%.2f', text_scale)))
  table.insert(prefix, "set overlap " .. tostring(overlap))
  table.insert(prefix, "set hide-empty " .. tostring(Engine.hide_empty() and 'on' or 'off'))
  table.insert(prefix, "set syllabic-beams " .. tostring(Engine.syllabic_beams() and 'on' or 'off'))
  table.insert(prefix, "set transpose " .. tostring(Engine.transpose()))
  table.insert(prefix, "set ly-score " .. tostring(Engine.ly_score() and tostring(Engine.ly_score()) or 'auto'))
  local opens = 0
  for i, line in ipairs(lines) do
    local _continue_0 = false
    repeat
      if not (line:match("^open ")) then
        _continue_0 = true
        break
      end
      opens = opens + 1
      local base = i - #prefix
      assert(base >= 1, "open #" .. tostring(opens) .. " has no preceding set commands")
      for offset, want in ipairs(prefix) do
        local got = lines[base + offset - 1]
        assert(got == want, "open #" .. tostring(opens) .. " preceded by '" .. tostring(got) .. "', expected '" .. tostring(want) .. "'")
      end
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
bb, page_h = Engine.page(0, width, height)
assert(bb, "page after sized kill: " .. tostring(page_h))
assert(assert_sized_opens(read_file(log_path), 1.2, 0.8) == 1, "expected one sized reopen")
print("OK: set scale/set text precede automatic reopen")
free_page(bb)
Engine.close()
Engine.set_sizes(1.2, 0.8)
Engine.set_part_sizes({
  [0] = 60,
  [1] = 200
})
clear_file(log_path)
pages, err = Engine.open("samples/ode_to_joy.abc", width, height)
assert(pages, "parts-sized open: " .. tostring(err))
assert(assert_sized_opens(read_file(log_path), 1.2, 0.8, {
  "set part 0 60",
  "set part 1 200"
}) == 1, "expected one parts-sized open")
print("OK: set parts reset then set part precede open")
assert(Engine.syllabic_beams() == true, "syllabic-beams must default to on")
Engine.set_syllabic_beams(false)
assert(Engine.syllabic_beams() == false, "set_syllabic_beams(false) did not stick")
Engine.set_syllabic_beams(true)
assert(Engine.syllabic_beams() == true, "set_syllabic_beams(true) did not stick")
print("OK: syllabic-beams runtime setting")
assert(Engine.transpose() == 0, "transpose must default to 0")
Engine.set_transpose(-2)
assert(Engine.transpose() == -2, "set_transpose(-2) did not stick")
Engine.set_transpose(99)
assert(Engine.transpose() == 12, "set_transpose must clamp to 12")
Engine.set_transpose(-99)
assert(Engine.transpose() == -12, "set_transpose must clamp to -12")
Engine.set_transpose(0)
print("OK: transpose runtime setting, clamped to -12..12")
Engine.close()
assert(0 == C.setenv("SCORETK_ENGRAVE_SERVE", exe, 1), "cannot restore SCORETK_ENGRAVE_SERVE")
Engine.set_sizes(1, 1)
Engine.set_part_sizes({ })
local fake_script
fake_script = function(path, reply, bytes, overlap_reply, measures_reply)
  overlap_reply = overlap_reply or "ok"
  measures_reply = measures_reply or "err unknown command"
  handle = assert(io.open(path, "w"))
  handle:write(([[#!/usr/bin/env bash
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
]]):gsub("REPLY", reply):gsub("BYTES", tostring(bytes)):gsub("OVERLAP_ANSWER", overlap_reply):gsub("MEASURES_ANSWER", measures_reply))
  handle:close()
  return os.execute("chmod +x " .. tostring(path))
end
local old_script = "tmp/fake-engine-old.sh"
fake_script(old_script, "ok 160", 160)
assert(0 == C.setenv("SCORETK_ENGRAVE_SERVE", old_script, 1), "cannot use old fake engine")
Engine.close()
Engine.set_sizes(1, 1)
pages, err = Engine.open("samples/ode_to_joy.abc", 16, 10)
assert(pages, "open with old-format engine: " .. tostring(err))
bb, page_h = Engine.page(0, 16, 10)
assert(bb, "old-format page: " .. tostring(page_h))
assert(page_h == 10, "old-format page height " .. tostring(page_h) .. " ~= screen height 10")
again, err = Engine.version()
assert(again == "fake", "old-format page left the stream desynced: " .. tostring(again or err))
print("OK: old 'ok <bytes>' page reply accepted (H = h)")
free_page(bb)
local new_script = "tmp/fake-engine-new.sh"
fake_script(new_script, "ok 320 20", 320)
assert(0 == C.setenv("SCORETK_ENGRAVE_SERVE", new_script, 1), "cannot use new fake engine")
Engine.close()
Engine.set_sizes(1, 1)
pages, err = Engine.open("samples/ode_to_joy.abc", 16, 10)
assert(pages, "open with new-format engine: " .. tostring(err))
bb, page_h = Engine.page(0, 16, 10)
assert(bb, "new-format page: " .. tostring(page_h))
assert(page_h == 20, "new-format page height " .. tostring(page_h) .. " ~= 20")
assert(page_h >= 10, "new-format page height " .. tostring(page_h) .. " is below screen height")
assert(bb.stride == 16, "new-format page stride " .. tostring(bb.stride) .. " ~= width 16")
again, err = Engine.version()
assert(again == "fake", "new-format page left the stream desynced: " .. tostring(again or err))
print("OK: new 'ok <bytes> <H>' page reply accepted (H = 20 >= h = 10)")
free_page(bb)
local no_overlap_script = "tmp/fake-engine-no-overlap.sh"
fake_script(no_overlap_script, "ok 160", 160, "err unknown command")
assert(0 == C.setenv("SCORETK_ENGRAVE_SERVE", no_overlap_script, 1), "cannot use engine without overlap")
Engine.close()
Engine.set_sizes(1, 1)
Engine.set_overlap(2)
pages, err = Engine.open("samples/ode_to_joy.abc", 16, 10)
assert(pages, "open despite unsupported overlap: " .. tostring(err))
bb, page_h = Engine.page(0, 16, 10)
assert(bb, "page with unsupported overlap: " .. tostring(page_h))
again, err = Engine.version()
assert(again == "fake", "unsupported overlap left the stream desynced: " .. tostring(again or err))
print("OK: engine 'err' on set overlap did not block the open")
free_page(bb)
Engine.set_overlap(0)
Engine.close()
local measures_script = "tmp/fake-engine-measures.sh"
fake_script(measures_script, "ok 160", 160, "ok", "ok 12 20 64")
assert(0 == C.setenv("SCORETK_ENGRAVE_SERVE", measures_script, 1), "cannot use measures fake engine")
Engine.close()
Engine.set_sizes(1, 1)
pages, err = Engine.open("samples/ode_to_joy.abc", 16, 10)
assert(pages, "open with measures fake engine: " .. tostring(err))
first, last, total = Engine.measures(0)
assert(first == 12 and last == 20 and total == 64, "measures parsed as " .. tostring(tostring(first)) .. ", " .. tostring(tostring(last)) .. ", " .. tostring(tostring(total)))
print("OK: measures reply parsed (12 20 64)")
again, err = Engine.version()
assert(again == "fake", "measures left the stream desynced: " .. tostring(again or err))
Engine.close()
assert(0 == C.setenv("SCORETK_ENGRAVE_SERVE", old_script, 1), "cannot use old fake engine without measures")
Engine.close()
Engine.set_sizes(1, 1)
pages, err = Engine.open("samples/ode_to_joy.abc", 16, 10)
assert(pages, "open with engine without measures: " .. tostring(err))
local fallback_err
first, fallback_err = Engine.measures(0)
assert(first == nil and type(fallback_err) == "string" and #fallback_err > 0, "unsupported measures did not report a clean fallback")
print("OK: engine 'err' on measures reported as fallback: " .. tostring(fallback_err))
again, err = Engine.version()
assert(again == "fake", "measures err left the stream desynced: " .. tostring(again or err))
Engine.close()
local replies = {
  {
    1,
    4,
    12
  },
  {
    5,
    8,
    12
  },
  {
    9,
    12,
    12
  }
}
local probes = { }
local cached_fn
cached_fn = function(n)
  probes[#probes + 1] = n
  return unpack(replies[n + 1])
end
local page, exact = Engine.page_for_ratio(0, 3, cached_fn)
assert(exact and page == 0, "ratio 0 gave page " .. tostring(page) .. " (exact " .. tostring(tostring(exact)) .. ")")
page, exact = Engine.page_for_ratio(0.5, 3, cached_fn)
assert(exact and page == 1, "ratio 0.5 gave page " .. tostring(page) .. " (exact " .. tostring(tostring(exact)) .. ")")
page, exact = Engine.page_for_ratio(0.99, 3, cached_fn)
assert(exact and page == 2, "ratio 0.99 gave page " .. tostring(page) .. " (exact " .. tostring(tostring(exact)) .. ")")
assert(#probes <= 9, "binary search probed too many pages (" .. tostring(#probes) .. ")")
print("OK: page_for_ratio mapped 0 / 0.5 / 0.99 to pages 0 / 1 / 2")
local no_measures
no_measures = function()
  return nil
end
page, exact = Engine.page_for_ratio(0.5, 4, no_measures)
assert(page == 1 and exact == false, "fallback gave " .. tostring(page) .. " (exact " .. tostring(tostring(exact)) .. ")")
page, exact = Engine.page_for_ratio(1, 4, no_measures)
assert(page == 3, "ratio 1 fallback gave " .. tostring(page))
page, exact = Engine.page_for_ratio(-1, 4, no_measures)
assert(page == 0, "ratio -1 fallback gave " .. tostring(page))
print("OK: page_for_ratio fell back to ceil(ratio * pages) - 1")
assert(0 == C.setenv("SCORETK_ENGRAVE_SERVE", exe, 1), "cannot restore SCORETK_ENGRAVE_SERVE")
assert(Engine.pid() == nil, "engine still running after close")
return print("OK: score_engine")
