local ffi = require("ffi")
require("ffi/posix_h")
local C = ffi.C
pcall(ffi.cdef, [[struct utsname {
  char sysname[65];
  char nodename[65];
  char release[65];
  char version[65];
  char machine[65];
  char domainname[65];
};]])
pcall(ffi.cdef, [[int execv(const char *, char *const[]);
typedef void (*st_signal_handler_t)(int);
st_signal_handler_t signal(int, st_signal_handler_t);
int uname(struct utsname *);
void *dlopen(const char *, int);
void *dlsym(void *, const char *);
]])
pcall(function()
  return C.signal(13, ffi.cast("st_signal_handler_t", 1))
end)
local max, min
do
  local _obj_0 = math
  max, min = _obj_0.max, _obj_0.min
end
local OPEN_TIMEOUT = 30000
local PAGE_TIMEOUT = 10000
local VERSION_TIMEOUT = 5000
local BIN_NAME = "scoretk-engrave-serve"
local ENV_VAR = "SCORETK_ENGRAVE_SERVE"
local LIB_NAME = "libscoretk_ffi.so"
local RTLD_NOW = 2
local ABI_BY_ARCH = {
  arm64 = "arm64-v8a",
  arm = "armeabi-v7a",
  x64 = "x86_64",
  x86 = "x86"
}
local ABI_BY_MACHINE = {
  aarch64 = "arm64-v8a",
  arm64 = "arm64-v8a",
  armv7l = "armeabi-v7a",
  armv8l = "armeabi-v7a",
  armv6l = "armeabi-v7a",
  x86_64 = "x86_64",
  i686 = "x86",
  i386 = "x86"
}
local LINUX_ARCH_BY_MACHINE = {
  aarch64 = "aarch64",
  arm64 = "aarch64",
  armv7l = "armv7",
  armv8l = "armv7",
  x86_64 = "x86_64",
  i686 = "i686",
  i386 = "i686"
}
local VALID_ABIS = {
  ["arm64-v8a"] = true,
  ["armeabi-v7a"] = true,
  x86 = true,
  x86_64 = true
}
local lfs = nil
local _list_0 = {
  "libs/libkoreader-lfs",
  "lfs"
}
for _index_0 = 1, #_list_0 do
  local nom = _list_0[_index_0]
  local ok, mod = pcall(require, nom)
  if ok and mod and mod.currentdir then
    lfs = mod
    break
  end
end
local source = debug.getinfo(1, "S").source
local plugin_dir = source:match("^@(.*)/[^/]+$" or ".")
local is_android
is_android = function()
  local ok, Device = pcall(require, "device")
  if not (ok) then
    return false
  end
  if type(Device.isAndroid) == "function" then
    return Device:isAndroid()
  end
  return false
end
local abi_for_arch
abi_for_arch = function(arch)
  return ABI_BY_ARCH[arch]
end
local abi_for_machine
abi_for_machine = function(machine)
  return ABI_BY_MACHINE[machine]
end
local linux_arch_for_machine
linux_arch_for_machine = function(machine)
  return LINUX_ARCH_BY_MACHINE[machine]
end
local uname_machine
uname_machine = function()
  local ok, buf = pcall(ffi.new, "struct utsname")
  if not (ok) then
    return nil
  end
  local ret
  ok, ret = pcall(C.uname, buf)
  if not (ok and ret == 0) then
    return nil
  end
  return ffi.string(buf.machine)
end
local abi_android
abi_android = function()
  local ok, android = pcall(require, "android")
  if ok and type(android) == "table" and type(android.abi) == "string" and android.abi ~= "" then
    return android.abi
  end
  local machine = uname_machine()
  local abi
  if machine then
    abi = abi_for_machine(machine)
  end
  if abi then
    return abi
  end
  return abi_for_arch(jit and jit.arch)
end
local lib_path_for_arch
lib_path_for_arch = function(arch)
  local abi = ABI_BY_ARCH[arch] or arch
  if not (VALID_ABIS[abi]) then
    return nil, "unsupported architecture: " .. tostring(tostring(arch))
  end
  return tostring(plugin_dir) .. "/lib/" .. tostring(abi) .. "/" .. tostring(LIB_NAME)
end
local find_library
find_library = function()
  local abi = abi_android()
  if not (abi) then
    return nil, "unknown Android ABI: " .. tostring(tostring(abi))
  end
  local path, err = lib_path_for_arch(abi)
  if not (path) then
    return nil, err
  end
  if not (C.access(path, 0) == 0) then
    return nil, tostring(path) .. ": introuvable"
  end
  return path
end
local private_library
private_library = function(source)
  local ok, android = pcall(require, "android")
  if not (ok and type(android) == "table" and type(android.dir) == "string") then
    return nil, "android.dir unavailable"
  end
  local dest = tostring(android.dir) .. "/" .. tostring(LIB_NAME)
  if lfs and lfs.attributes then
    local src_size = lfs.attributes(source, "size")
    local dst_size = lfs.attributes(dest, "size")
    local src_time = lfs.attributes(source, "modification")
    local dst_time = lfs.attributes(dest, "modification")
    if src_size and dst_size and src_time and dst_time then
      if src_size == dst_size and src_time <= dst_time then
        return dest
      end
    end
  end
  local input = io.open(source, "rb")
  if not (input) then
    return nil, "cannot read " .. tostring(source)
  end
  local temp = tostring(dest) .. ".tmp"
  local output = io.open(temp, "wb")
  if not (output) then
    input:close()
    return nil, "cannot write " .. tostring(temp)
  end
  while true do
    local block = input:read(65536)
    if not (block) then
      break
    end
    output:write(block)
  end
  input:close()
  output:close()
  local renamed, err = os.rename(temp, dest)
  if not (renamed) then
    os.remove(temp)
    return nil, "cannot install " .. tostring(dest) .. ": " .. tostring(tostring(err))
  end
  return dest
end
local Blitbuffer = nil
local get_blitbuffer
get_blitbuffer = function()
  if not (Blitbuffer) then
    local ok, mod = pcall(require, "ffi/blitbuffer")
    if ok then
      Blitbuffer = mod
    end
  end
  return Blitbuffer
end
local new_page_buffer
new_page_buffer = function(width, height)
  local bb_class = get_blitbuffer()
  if bb_class then
    return bb_class.new(width, height, bb_class.TYPE_BB8)
  end
  return {
    data = ffi.new("uint8_t[?]", width * height),
    stride = width,
    w = width,
    h = height
  }
end
local free_page_buffer
free_page_buffer = function(bb)
  if bb and bb.free then
    bb:free()
  end
  return true
end
local pid = nil
local read_fd = -1
local write_fd = -1
local down = true
local last_path = nil
local last_w = 0
local last_h = 0
local strerror
strerror = function(err)
  return ffi.string(C.strerror(err or ffi.errno()))
end
local now_ms
now_ms = function()
  local ts = ffi.new("struct timespec")
  if C.clock_gettime(C.CLOCK_MONOTONIC, ts) ~= 0 then
    return 0
  end
  return tonumber(ts.tv_sec) * 1000 + math.floor(tonumber(ts.tv_nsec) / 1000000)
end
local find_executable
find_executable = function()
  local candidates = { }
  local from_env = os.getenv(ENV_VAR)
  if from_env and from_env ~= "" then
    table.insert(candidates, from_env)
  end
  local machine = uname_machine()
  local arch
  if machine then
    arch = linux_arch_for_machine(machine)
  end
  if arch then
    table.insert(candidates, tostring(plugin_dir) .. "/bin/linux-" .. tostring(arch) .. "/" .. tostring(BIN_NAME))
  end
  local errors = { }
  for _index_0 = 1, #candidates do
    local path = candidates[_index_0]
    if C.access(path, 1) == 0 then
      return path
    end
    table.insert(errors, tostring(path) .. ": " .. tostring(strerror()))
  end
  return error(("Score: " .. tostring(BIN_NAME) .. " introuvable ou non exécutable (" .. tostring(table.concat(errors, ' ; ')) .. "). ") .. "Copiez l'exécutable dans bin/ du plugin ou définissez " .. tostring(ENV_VAR) .. ".")
end
local close_fds
close_fds = function()
  if read_fd >= 0 then
    C.close(read_fd)
  end
  if write_fd >= 0 then
    C.close(write_fd)
  end
  read_fd = -1
  write_fd = -1
end
local kill_and_reap
kill_and_reap = function()
  if not (pid and pid > 0) then
    return 
  end
  C.kill(pid, 9)
  local status = ffi.new("int[1]")
  while true do
    local ret = C.waitpid(pid, status, 0)
    if ret == pid or ret == -1 then
      break
    end
    if ffi.errno() ~= C.EINTR then
      break
    end
  end
  pid = nil
  down = true
  return close_fds()
end
local start
start = function()
  if pid and pid > 0 then
    return true
  end
  local android = is_android()
  local exe = nil
  local private_path = nil
  local nom_bib = nil
  local nom_symbole = nil
  if android then
    local ok, found = pcall(find_library)
    if not (ok) then
      return nil, tostring(found)
    end
    local copied
    ok, copied = pcall(private_library, found)
    if not (ok) then
      return nil, tostring(copied)
    end
    if not (copied) then
      return nil, "cannot install FFI library: " .. tostring(tostring(copied))
    end
    private_path = copied
    nom_bib = ffi.new("char[?]", #private_path + 1)
    ffi.copy(nom_bib, private_path)
    nom_symbole = ffi.new("char[?]", 20)
    ffi.copy(nom_symbole, "scoretk_ffi_serve")
  else
    local ok, found = pcall(find_executable)
    if not (ok) then
      return nil, tostring(found)
    end
    exe = found
  end
  local to_child = ffi.new("int[2]")
  local from_child = ffi.new("int[2]")
  if C.pipe(to_child) ~= 0 then
    return nil, "pipe failed: " .. tostring(strerror())
  end
  if C.pipe(from_child) ~= 0 then
    return nil, "pipe failed: " .. tostring(strerror())
  end
  local child = C.fork()
  if child < 0 then
    local err = strerror()
    C.close(to_child[0])
    C.close(to_child[1])
    C.close(from_child[0])
    C.close(from_child[1])
    return nil, "fork failed: " .. tostring(err)
  end
  if child == 0 then
    if android then
      C.close(to_child[1])
      C.close(from_child[0])
      local bib = C.dlopen(nom_bib, RTLD_NOW)
      if not (bib) then
        C._exit(127)
      end
      local sym = C.dlsym(bib, nom_symbole)
      if not (sym) then
        C._exit(127)
      end
      local fn = ffi.cast("int (*)(int, int)", sym)
      local code = fn(to_child[0], from_child[1])
      C._exit(code == 0 and 0 or 1)
    end
    C.dup2(to_child[0], 0)
    C.dup2(from_child[1], 1)
    for fd = 3, 256 do
      C.close(fd)
    end
    local argv = ffi.new("char *[2]")
    argv[0] = ffi.cast("char *", exe)
    C.execv(exe, argv)
    C._exit(127)
  end
  pid = child
  C.close(to_child[0])
  C.close(from_child[1])
  C.fcntl(to_child[1], C.F_SETFD, C.FD_CLOEXEC)
  C.fcntl(from_child[0], C.F_SETFD, C.FD_CLOEXEC)
  write_fd = to_child[1]
  read_fd = from_child[0]
  down = false
  return true
end
local write_all
write_all = function(fd, text)
  local ptr = ffi.cast("const char *", text)
  local sent = 0
  while sent < #text do
    local _continue_0 = false
    repeat
      local n = C.write(fd, ptr + sent, #text - sent)
      if n > 0 then
        sent = sent + n
      elseif n < 0 then
        local err = ffi.errno()
        if err == C.EINTR then
          _continue_0 = true
          break
        end
        if err == C.EPIPE then
          return nil, "score engine died (broken pipe)"
        end
        return nil, "write failed: " .. tostring(strerror(err))
      else
        return nil, "score engine died (short write)"
      end
      _continue_0 = true
    until true
    if not _continue_0 then
      break
    end
  end
  return true
end
local wait_readable
wait_readable = function(fd, deadline)
  local pfd = ffi.new("struct pollfd[1]")
  while true do
    local remaining = max(0, deadline - now_ms())
    if remaining == 0 then
      return nil, "timeout waiting for score engine"
    end
    pfd[0].fd = fd
    pfd[0].events = C.POLLIN
    pfd[0].revents = 0
    local n = C.poll(pfd, 1, remaining)
    if n > 0 then
      if pfd[0].revents ~= 0 then
        return true
      end
    elseif n == 0 then
      return nil, "timeout waiting for score engine"
    elseif ffi.errno() ~= C.EINTR then
      return nil, "poll failed: " .. tostring(strerror())
    end
  end
end
local read_exact
read_exact = function(fd, ptr, count, deadline)
  local got = 0
  while got < count do
    local ok, err = wait_readable(fd, deadline)
    if not (ok) then
      return nil, err
    end
    local n = C.read(fd, ptr + got, count - got)
    if n > 0 then
      got = got + n
    elseif n == 0 then
      return nil, "score engine closed the pipe (" .. tostring(got) .. "/" .. tostring(count) .. " bytes)"
    elseif ffi.errno() ~= C.EINTR then
      return nil, "read failed: " .. tostring(strerror())
    end
  end
  return true
end
local read_line
read_line = function(deadline)
  local byte = ffi.new("uint8_t[1]")
  local parts = { }
  while true do
    local ok, err = wait_readable(read_fd, deadline)
    if not (ok) then
      return nil, err
    end
    local n = C.read(read_fd, byte, 1)
    if n == 1 then
      if byte[0] == 10 then
        break
      end
      parts[#parts + 1] = string.char(byte[0])
    elseif n == 0 then
      return nil, "score engine closed the pipe"
    elseif ffi.errno() ~= C.EINTR then
      return nil, "read failed: " .. tostring(strerror())
    end
  end
  return table.concat(parts)
end
local parse_reply
parse_reply = function(line)
  if line:match("^ok") then
    return line:sub(4)
  end
  if line:match("^err ") then
    return nil, line:sub(5)
  end
  return nil, "unexpected reply: " .. tostring(line)
end
local quoted_field
quoted_field = function(text, key)
  local prefix = key .. '="'
  local pos = text:find(prefix, 1, true)
  if not (pos) then
    return nil
  end
  local i = pos + #prefix
  local chars = { }
  while i <= #text do
    local _continue_0 = false
    repeat
      local ch = text:sub(i, i)
      if ch == "\\" then
        local following = text:sub(i + 1, i + 1)
        if following == '"' then
          chars[#chars + 1] = '"'
          i = i + 2
          _continue_0 = true
          break
        end
        chars[#chars + 1] = ch
        i = i + 1
        _continue_0 = true
        break
      end
      if ch == '"' then
        break
      end
      chars[#chars + 1] = ch
      i = i + 1
      _continue_0 = true
    until true
    if not _continue_0 then
      break
    end
  end
  return table.concat(chars)
end
local parse_score_line
parse_score_line = function(line)
  local index_text, marker, rest = line:match("^%s*(%d+)%s+([* ])%s+(.-)%s*$")
  if not (index_text) then
    return nil
  end
  local index = tonumber(index_text)
  local flags = rest:match("flags=(%S+)")
  local midi_only = false
  if flags then
    for flag in flags:gmatch("[^,]+") do
      if flag == "midi-only" then
        midi_only = true
      end
    end
  end
  local title = quoted_field(rest, "title")
  local piece = quoted_field(rest, "piece")
  local suffix = quoted_field(rest, "suffix")
  local book = rest:match("book=(%S+)")
  local staves = tonumber(rest:match("staves=(%d+)"))
  local elements = tonumber(rest:match("elements=(%d+)"))
  local groups = rest:match("groups=(%S*)")
  local name = nil
  local _list_1 = {
    title,
    piece,
    suffix
  }
  for _index_0 = 1, #_list_1 do
    local candidate = _list_1[_index_0]
    if candidate and candidate ~= "" then
      name = candidate
      break
    end
  end
  if not (name) then
    name = "Score " .. tostring(index + 1)
  end
  local details = { }
  local book_number = tonumber(book)
  if book_number then
    book_number = book_number + 1
  end
  local book_label = book_number or book
  if book and book ~= "-" then
    table.insert(details, "book " .. tostring(book_label))
  end
  if staves then
    table.insert(details, tostring(staves) .. " staves")
  end
  if marker == "*" then
    table.insert(details, "★ recommended")
  end
  local label = tostring(index + 1) .. ". " .. tostring(name)
  if #details > 0 then
    label = label .. " — " .. table.concat(details, ", ")
  end
  return {
    index = index,
    label = label,
    midi_only = midi_only,
    recommended = marker == "*",
    staves = staves,
    elements = elements,
    groups = groups,
    book = book,
    title = title,
    piece = piece,
    suffix = suffix
  }
end
local scores
scores = function(path)
  local ok, err = start()
  if not (ok) then
    return nil, err
  end
  ok, err = write_all(write_fd, "scores " .. tostring(path) .. "\n")
  if not (ok) then
    kill_and_reap()
    return nil, err
  end
  local deadline = now_ms() + VERSION_TIMEOUT
  local line
  line, err = read_line(deadline)
  if not (line) then
    kill_and_reap()
    return nil, err
  end
  local payload
  payload, err = parse_reply(line)
  if not (payload) then
    return nil, err
  end
  local count = tonumber(payload:match("^%s*(%d+)%s*$"))
  if not (count) then
    return nil, "unexpected scores reply: " .. tostring(payload)
  end
  local candidates = { }
  local bad = nil
  for _ = 1, count do
    local row
    row, err = read_line(deadline)
    if not (row) then
      kill_and_reap()
      return nil, err
    end
    local candidate = parse_score_line(row)
    if candidate then
      table.insert(candidates, candidate)
    else
      bad = "unexpected score line: " .. tostring(row)
    end
  end
  if bad then
    return nil, bad
  end
  return candidates
end
local request
request = function(command, timeout)
  local ok, err = start()
  if not (ok) then
    return nil, err
  end
  ok, err = write_all(write_fd, command .. "\n")
  if not (ok) then
    kill_and_reap()
    return nil, err
  end
  local line
  line, err = read_line(now_ms() + timeout)
  if not (line) then
    kill_and_reap()
    return nil, err
  end
  return parse_reply(line)
end
local note_scale = 1.0
local text_scale = 1.0
local part_sizes = { }
local overlap = 0
local hide_empty = false
local syllabic_beams = true
local transpose = 0
local ly_score = nil
local log_warning
log_warning = function(message)
  local ok, logger = pcall(require, "logger")
  if ok and logger.warn then
    logger.warn("Score: " .. tostring(message))
  else
    print("Score: " .. tostring(message))
  end
  return true
end
local set_sizes
set_sizes = function()
  local ok, err = request("set parts reset", VERSION_TIMEOUT)
  if not (ok) then
    return nil, err
  end
  local indices
  do
    local _accum_0 = { }
    local _len_0 = 1
    for index in pairs(part_sizes) do
      _accum_0[_len_0] = index
      _len_0 = _len_0 + 1
    end
    indices = _accum_0
  end
  table.sort(indices)
  for _index_0 = 1, #indices do
    local index = indices[_index_0]
    ok, err = request("set part " .. tostring(index) .. " " .. tostring(part_sizes[index]), VERSION_TIMEOUT)
    if not (ok) then
      return nil, err
    end
  end
  ok, err = request("set scale " .. tostring(string.format('%.2f', note_scale)), VERSION_TIMEOUT)
  if not (ok) then
    return nil, err
  end
  ok, err = request("set text " .. tostring(string.format('%.2f', text_scale)), VERSION_TIMEOUT)
  if not (ok) then
    return nil, err
  end
  return true
end
local replay_settings
replay_settings = function()
  local ok, err = set_sizes()
  if not (ok) then
    return nil, err
  end
  ok, err = request("set overlap " .. tostring(overlap), VERSION_TIMEOUT)
  if not (ok) then
    return nil, err
  end
  ok, err = request("set hide-empty " .. tostring(hide_empty and 'on' or 'off'), VERSION_TIMEOUT)
  if not (ok) then
    return nil, err
  end
  ok, err = request("set syllabic-beams " .. tostring(syllabic_beams and 'on' or 'off'), VERSION_TIMEOUT)
  if not (ok) then
    return nil, err
  end
  ok, err = request("set transpose " .. tostring(transpose), VERSION_TIMEOUT)
  if not (ok) then
    return nil, err
  end
  ok, err = request("set ly-score " .. tostring(ly_score and (tostring(ly_score)) or 'auto'), VERSION_TIMEOUT)
  if not (ok) then
    return nil, err
  end
  return true
end
local apply_overlap
apply_overlap = function()
  local ok, err = request("set overlap " .. tostring(overlap), VERSION_TIMEOUT)
  if ok then
    return true
  end
  if down then
    return replay_settings()
  end
  log_warning("set overlap ignored: " .. tostring(err))
  return true
end
local apply_hide_empty
apply_hide_empty = function()
  local value = hide_empty and "on" or "off"
  local ok, err = request("set hide-empty " .. tostring(value), VERSION_TIMEOUT)
  if ok then
    return true
  end
  if down then
    return replay_settings()
  end
  log_warning("set hide-empty ignored: " .. tostring(err))
  return true
end
local apply_syllabic_beams
apply_syllabic_beams = function()
  local value = syllabic_beams and "on" or "off"
  local ok, err = request("set syllabic-beams " .. tostring(value), VERSION_TIMEOUT)
  if ok then
    return true
  end
  if down then
    return replay_settings()
  end
  log_warning("set syllabic-beams ignored: " .. tostring(err))
  return true
end
local apply_transpose
apply_transpose = function()
  local ok, err = request("set transpose " .. tostring(transpose), VERSION_TIMEOUT)
  if ok then
    return true
  end
  if down then
    return replay_settings()
  end
  log_warning("set transpose ignored: " .. tostring(err))
  return true
end
local apply_ly_score
apply_ly_score = function()
  local value = ly_score and (tostring(ly_score)) or "auto"
  local ok, err = request("set ly-score " .. tostring(value), VERSION_TIMEOUT)
  if ok then
    return true
  end
  if down then
    return replay_settings()
  end
  log_warning("set ly-score ignored: " .. tostring(err))
  return true
end
local page_once
page_once = function(n, width, height)
  local ok, err = start()
  if not (ok) then
    return nil, err
  end
  local deadline = now_ms() + PAGE_TIMEOUT
  ok, err = write_all(write_fd, "page " .. tostring(n) .. "\n")
  if not (ok) then
    kill_and_reap()
    return nil, err
  end
  local line
  line, err = read_line(deadline)
  if not (line) then
    kill_and_reap()
    return nil, err
  end
  local payload
  payload, err = parse_reply(line)
  if not (payload) then
    return nil, err
  end
  local count_text, page_h_text = payload:match("^%s*(%d+)%s*(%d*)%s*$")
  local count = tonumber(count_text)
  if not (count) then
    return nil, "unexpected page reply: " .. tostring(payload)
  end
  local page_h = tonumber(page_h_text) or height
  if page_h < height then
    return nil, "page height " .. tostring(page_h) .. " is below screen height " .. tostring(height)
  end
  local expected = width * page_h
  if not (count == expected) then
    return nil, "unexpected page size: " .. tostring(payload)
  end
  local bb = new_page_buffer(width, page_h)
  local ptr = ffi.cast("uint8_t*", bb.data)
  if bb.stride == width then
    ok, err = read_exact(read_fd, ptr, expected, deadline)
  else
    for row = 0, page_h - 1 do
      ok, err = read_exact(read_fd, ptr + row * bb.stride, width, deadline)
      if not (ok) then
        break
      end
    end
  end
  if not (ok) then
    kill_and_reap()
    free_page_buffer(bb)
    return nil, err
  end
  return bb, page_h
end
local M
M = {
  BIN_NAME = BIN_NAME,
  ENV_VAR = ENV_VAR,
  is_android = function()
    return is_android()
  end,
  backend = function()
    return is_android() and "ffi" or "exec"
  end,
  abi_for_arch = function(arch)
    return abi_for_arch(arch)
  end,
  abi_for_machine = function(machine)
    return abi_for_machine(machine)
  end,
  linux_arch_for_machine = function(machine)
    return linux_arch_for_machine(machine)
  end,
  lib_path_for_arch = function(arch)
    return lib_path_for_arch(arch)
  end,
  machine = function()
    return uname_machine()
  end,
  private_library = function(path)
    return private_library(path)
  end,
  pid = function()
    return pid
  end,
  is_down = function()
    return down
  end,
  set_sizes = function(scale, text)
    note_scale = scale
    text_scale = text
  end,
  set_overlap = function(n)
    n = tonumber(n) or 0
    overlap = math.max(0, math.min(8, math.floor(n)))
    return true
  end,
  set_hide_empty = function(value)
    hide_empty = value == true or value == "on"
    return true
  end,
  hide_empty = function()
    return hide_empty
  end,
  set_syllabic_beams = function(value)
    syllabic_beams = value == true or value == "on"
    return true
  end,
  syllabic_beams = function()
    return syllabic_beams
  end,
  set_transpose = function(value)
    value = tonumber(value) or 0
    transpose = math.max(-12, math.min(12, math.floor(value)))
    return true
  end,
  transpose = function()
    return transpose
  end,
  scores = function(path)
    return scores(path)
  end,
  set_ly_score = function(index)
    index = tonumber(index)
    ly_score = index and math.floor(index or nil)
    if ly_score and ly_score < 0 then
      ly_score = nil
    end
    return true
  end,
  ly_score = function()
    return ly_score
  end,
  set_part_sizes = function(sizes)
    part_sizes = { }
    for index, percent in pairs(sizes or { }) do
      local _continue_0 = false
      repeat
        index = tonumber(index)
        percent = tonumber(percent)
        if not (index and percent) then
          _continue_0 = true
          break
        end
        percent = math.floor(percent)
        if percent >= 10 and percent <= 300 and percent ~= 100 then
          part_sizes[index] = percent
        end
        _continue_0 = true
      until true
      if not _continue_0 then
        break
      end
    end
    return true
  end,
  parts = function()
    if down and last_path then
      local pages, err = M.reopen()
      if not (pages) then
        return nil, err
      end
    end
    local ok, err = start()
    if not (ok) then
      return nil, err
    end
    ok, err = write_all(write_fd, "parts\n")
    if not (ok) then
      kill_and_reap()
      return nil, err
    end
    local deadline = now_ms() + VERSION_TIMEOUT
    local line
    line, err = read_line(deadline)
    if not (line) then
      kill_and_reap()
      return nil, err
    end
    local payload
    payload, err = parse_reply(line)
    if not (payload) then
      return nil, err
    end
    local count = tonumber(payload:match("^%s*(%d+)%s*$"))
    if not (count) then
      return nil, "unexpected parts reply: " .. tostring(payload)
    end
    local parts = { }
    local bad = nil
    for _ = 1, count do
      local row
      row, err = read_line(deadline)
      if not (row) then
        kill_and_reap()
        return nil, err
      end
      local index_text, name = row:match("^(%d+)\t(.*)$")
      if index_text then
        table.insert(parts, {
          index = tonumber(index_text),
          name = name
        })
      else
        bad = "unexpected part line: " .. tostring(row)
      end
    end
    if bad then
      return nil, bad
    end
    return parts
  end,
  measures = function(n)
    if down and last_path then
      local pages, err = M.reopen()
      if not (pages) then
        return nil, err
      end
    end
    local payload, err = request("measures " .. tostring(n), VERSION_TIMEOUT)
    if not (payload) then
      return nil, err
    end
    local first_text, last_text, total_text = payload:match("^%s*(%d+)%s+(%d+)%s+(%d+)%s*$")
    if not (first_text) then
      return nil, "unexpected measures reply: " .. tostring(payload)
    end
    return tonumber(first_text), tonumber(last_text), tonumber(total_text)
  end,
  page_for_ratio = function(ratio, pages, measure_fn)
    if not (pages and pages > 0) then
      return 0, false
    end
    ratio = max(0, min(1, tonumber(ratio) or 0))
    local first, last, total = measure_fn(0)
    if first and last and total and total > 0 then
      local target = math.ceil(ratio * total)
      if target < 1 then
        target = 1
      end
      local lo, hi = 0, pages - 1
      local exact = true
      while lo < hi do
        local mid = math.floor((lo + hi) / 2)
        local _, mid_last = measure_fn(mid)
        if not (mid_last) then
          exact = false
          break
        end
        if mid_last >= target then
          hi = mid
        else
          lo = mid + 1
        end
      end
      if exact then
        return lo, true
      end
    end
    local page = math.ceil(ratio * pages) - 1
    page = max(0, min(pages - 1, page))
    return page, false
  end,
  version = function()
    local line, err = request("version", VERSION_TIMEOUT)
    if not (line) then
      return nil, err
    end
    return line
  end,
  open = function(path, width, height)
    local ok, err = set_sizes()
    if not (ok) then
      return nil, err
    end
    ok, err = apply_overlap()
    if not (ok) then
      return nil, err
    end
    ok, err = apply_hide_empty()
    if not (ok) then
      return nil, err
    end
    ok, err = apply_syllabic_beams()
    if not (ok) then
      return nil, err
    end
    ok, err = apply_transpose()
    if not (ok) then
      return nil, err
    end
    ok, err = apply_ly_score()
    if not (ok) then
      return nil, err
    end
    local line
    line, err = request("open " .. tostring(width) .. " " .. tostring(height) .. " " .. tostring(path), OPEN_TIMEOUT)
    if not (line) then
      return nil, err
    end
    local pages = tonumber(line:match("^(%d+)$"))
    if not (pages and pages > 0) then
      return nil, "invalid page count: " .. tostring(line)
    end
    last_path = path
    last_w = width
    last_h = height
    down = false
    return pages
  end,
  reopen = function(path, width, height)
    path = path or last_path
    if not (path) then
      return nil, "no score to reopen"
    end
    width = width or last_w
    height = height or last_h
    M.close()
    local open_path, open_w, open_h = path, width, height
    local pages, err = M.open(open_path, open_w, open_h)
    if not (pages) then
      return nil, err
    end
    return pages
  end,
  page = function(n, width, height)
    if down and last_path then
      local pages, err = M.reopen()
      if not (pages) then
        return nil, err
      end
    end
    local bb, msg = page_once(n, width, height)
    if bb then
      return bb, msg
    end
    if not (down and last_path) then
      return nil, msg
    end
    local pages, err = M.reopen()
    if not (pages) then
      return nil, msg
    end
    local bb2, msg2 = page_once(n, width, height)
    if bb2 then
      return bb2, msg2
    end
    return nil, msg2
  end,
  close = function()
    down = true
    if not (pid and pid > 0) then
      return true
    end
    local child = pid
    pcall(write_all, write_fd, "quit\n")
    close_fds()
    local status = ffi.new("int[1]")
    local ret = C.waitpid(child, status, C.WNOHANG)
    if ret ~= child and ret ~= -1 then
      for _ = 1, 20 do
        C.usleep(10000)
        ret = C.waitpid(child, status, C.WNOHANG)
        if ret == child or ret == -1 then
          break
        end
      end
    end
    if ret ~= child and ret ~= -1 then
      C.kill(child, 9)
      while true do
        ret = C.waitpid(child, status, 0)
        if ret == child or ret == -1 then
          break
        end
        if ffi.errno() ~= C.EINTR then
          break
        end
      end
    end
    pid = nil
    return true
  end
}
return M
