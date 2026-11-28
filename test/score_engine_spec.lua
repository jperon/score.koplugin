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
local first = parts[1]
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
assert_sized_opens = function(log, scale, text_scale, part_lines)
  part_lines = part_lines or { }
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
Engine.close()
assert(0 == C.setenv("SCORETK_ENGRAVE_SERVE", exe, 1), "cannot restore SCORETK_ENGRAVE_SERVE")
Engine.set_sizes(1, 1)
Engine.set_part_sizes({ })
local fake_script
fake_script = function(path, reply, bytes)
  handle = assert(io.open(path, "w"))
  handle:write(([[#!/usr/bin/env bash
while IFS= read -r line; do
  case "$line" in
    version) echo "ok fake" ;;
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
]]):gsub("REPLY", reply):gsub("BYTES", tostring(bytes)))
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
Engine.close()
assert(0 == C.setenv("SCORETK_ENGRAVE_SERVE", exe, 1), "cannot restore SCORETK_ENGRAVE_SERVE")
assert(Engine.pid() == nil, "engine still running after close")
return print("OK: score_engine")
