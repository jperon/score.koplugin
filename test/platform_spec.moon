-- Focused, host-only checks for backend selection, ABI mapping and the private
-- library copy. No engraving child is started: ~milliseconds, no KOReader.
--
--   timeout 30 luajit test/platform_spec.lua

ffi = require "ffi"
KOROOT = os.getenv("KOROOT") or "/home/jacques/programmes/liseuse/koreader"
package.path = "#{KOROOT}/base/?.lua;./?.lua;" .. package.path

Engine = require "score_engine"

-- Platform: only Android uses the FFI child; Kobo/host keep fork/exec.
saved_device = package.loaded.device
package.loaded.device = { isAndroid: -> true }
assert Engine.is_android!, "fake Android device was not detected"
assert Engine.backend! == "ffi", "Android must select the FFI backend"
package.loaded.device = { isAndroid: -> false }
assert Engine.backend! == "exec", "Kobo must keep the exec backend"
package.loaded.device = saved_device

-- Android ABI from LuaJIT arch and from `uname -m`.
for arch, want in pairs {
  arm64: "arm64-v8a"
  arm: "armeabi-v7a"
  x64: "x86_64"
  x86: "x86"
}
  got = Engine.abi_for_arch arch
  assert got == want, "arch #{arch} gave #{tostring got}, expected #{want}"

for machine, want in pairs {
  aarch64: "arm64-v8a"
  armv7l: "armeabi-v7a"
  x86_64: "x86_64"
  i686: "x86"
}
  got = Engine.abi_for_machine machine
  assert got == want, "machine #{machine} gave #{tostring got}, expected #{want}"

-- Linux static executable layout, selected by `uname -m`.
for machine, want in pairs {
  armv7l: "armv7"
  aarch64: "aarch64"
  x86_64: "x86_64"
  i686: "i686"
}
  got = Engine.linux_arch_for_machine machine
  assert got == want, "machine #{machine} gave #{tostring got}, expected #{want}"

for abi in *{ "arm64-v8a", "armeabi-v7a", "x86", "x86_64" }
  path = Engine.lib_path_for_arch abi
  assert path and path\find("/lib/#{abi}/libscoretk_ffi.so", 1, true),
    "wrong library path for #{abi}: #{tostring path}"
assert Engine.lib_path_for_arch("sparc") == nil, "unknown ABI accepted"

-- The parent copies the .so into the app's private dir and refreshes it when
-- the source size changes. A fake `android` module stands in for KOReader.
dir = "tmp/kop-ffi-private-test"
os.execute "mkdir -p #{dir}"
source = "#{dir}/source.bin"
dest = "#{dir}/libscoretk_ffi.so"
saved_android = package.loaded.android
package.loaded.android = { :dir }

write_file = (path, bytes) ->
  f = assert io.open(path, "wb")
  f\write bytes
  f\close!

write_file source, string.rep("a", 100)
copied = Engine.private_library source
assert copied == dest, "unexpected private path: #{tostring copied}"
read_file = (path) ->
  f = assert io.open(path, "rb")
  text = f\read "*a"
  f\close!
  text
assert #(read_file dest) == 100, "first copy has the wrong size"
assert #(read_file dest) == #(read_file source), "first copy differs"

write_file source, string.rep("b", 137)
copied = Engine.private_library source
assert copied == dest, "refresh returned a different path: #{tostring copied}"
assert read_file(dest) == read_file(source), "changed source was not recopied"

-- Same size, newer source: mtime must trigger a refresh too. The copy is
-- written to a temporary sibling and renamed, so no .tmp is left behind.
os.execute "sleep 1.2"
write_file source, string.rep("c", 137)
copied = Engine.private_library source
assert copied == dest, "mtime refresh returned a different path"
assert read_file(dest) == read_file(source), "same-size newer source was not recopied"
temp = io.open "#{dest}.tmp", "rb"
assert temp == nil, "temporary copy was left behind"
temp\close! if temp
package.loaded.android = saved_android

-- Non-Android still reaches the host/Kobo executable through fork/exec.
exe = os.getenv "SCORETK_ENGRAVE_SERVE"
if exe
  package.loaded.device = { isAndroid: -> false }
  version, err = Engine.version!
  assert version, "exec backend failed: #{tostring err}"
  assert Engine.pid! and Engine.pid! > 0, "no exec child"
  Engine.close!
  assert Engine.pid! == nil, "exec child left running"

print "OK: backend, 4 Android ABIs, 4 Linux arches, private library copy"
