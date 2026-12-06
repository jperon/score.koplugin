local ffi = require("ffi")
local KOROOT = os.getenv("KOROOT") or "/home/jacques/programmes/liseuse/koreader"
package.path = (tostring(KOROOT) .. "/base/?.lua;./?.lua;") .. package.path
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
for arch, want in pairs({
  arm64 = "arm64-v8a",
  arm = "armeabi-v7a",
  x64 = "x86_64",
  x86 = "x86"
}) do
  local got = Engine.abi_for_arch(arch)
  assert(got == want, "arch " .. tostring(arch) .. " gave " .. tostring(tostring(got)) .. ", expected " .. tostring(want))
end
for machine, want in pairs({
  aarch64 = "arm64-v8a",
  armv7l = "armeabi-v7a",
  x86_64 = "x86_64",
  i686 = "x86"
}) do
  local got = Engine.abi_for_machine(machine)
  assert(got == want, "machine " .. tostring(machine) .. " gave " .. tostring(tostring(got)) .. ", expected " .. tostring(want))
end
for machine, want in pairs({
  armv7l = "armv7",
  aarch64 = "aarch64",
  x86_64 = "x86_64",
  i686 = "i686"
}) do
  local got = Engine.linux_arch_for_machine(machine)
  assert(got == want, "machine " .. tostring(machine) .. " gave " .. tostring(tostring(got)) .. ", expected " .. tostring(want))
end
local _list_0 = {
  "arm64-v8a",
  "armeabi-v7a",
  "x86",
  "x86_64"
}
for _index_0 = 1, #_list_0 do
  local abi = _list_0[_index_0]
  local path = Engine.lib_path_for_arch(abi)
  assert(path and path:find("/lib/" .. tostring(abi) .. "/libscoretk_ffi.so", 1, true), "wrong library path for " .. tostring(abi) .. ": " .. tostring(tostring(path)))
end
assert(Engine.lib_path_for_arch("sparc") == nil, "unknown ABI accepted")
local dir = "tmp/kop-ffi-private-test"
os.execute("mkdir -p " .. tostring(dir))
local source = tostring(dir) .. "/source.bin"
local dest = tostring(dir) .. "/libscoretk_ffi.so"
local saved_android = package.loaded.android
package.loaded.android = {
  dir = dir
}
local write_file
write_file = function(path, bytes)
  local f = assert(io.open(path, "wb"))
  f:write(bytes)
  return f:close()
end
write_file(source, string.rep("a", 100))
local copied = Engine.private_library(source)
assert(copied == dest, "unexpected private path: " .. tostring(tostring(copied)))
local read_file
read_file = function(path)
  local f = assert(io.open(path, "rb"))
  local text = f:read("*a")
  f:close()
  return text
end
assert(#(read_file(dest)) == 100, "first copy has the wrong size")
assert(#(read_file(dest)) == #(read_file(source)), "first copy differs")
write_file(source, string.rep("b", 137))
copied = Engine.private_library(source)
assert(copied == dest, "refresh returned a different path: " .. tostring(tostring(copied)))
assert(read_file(dest) == read_file(source), "changed source was not recopied")
os.execute("sleep 1.2")
write_file(source, string.rep("c", 137))
copied = Engine.private_library(source)
assert(copied == dest, "mtime refresh returned a different path")
assert(read_file(dest) == read_file(source), "same-size newer source was not recopied")
local temp = io.open(tostring(dest) .. ".tmp", "rb")
assert(temp == nil, "temporary copy was left behind")
if temp then
  temp:close()
end
package.loaded.android = saved_android
local exe = os.getenv("SCORETK_ENGRAVE_SERVE")
if exe then
  package.loaded.device = {
    isAndroid = function()
      return false
    end
  }
  local version, err = Engine.version()
  assert(version, "exec backend failed: " .. tostring(tostring(err)))
  assert(Engine.pid() and Engine.pid() > 0, "no exec child")
  Engine.close()
  assert(Engine.pid() == nil, "exec child left running")
end
return print("OK: backend, 4 Android ABIs, 4 Linux arches, private library copy")
