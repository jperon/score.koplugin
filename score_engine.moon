-- Persistent scoretk engraving subprocess, spoken to over stdin/stdout.
--
-- All layout memory lives in the child and returns to the system when it
-- exits. KOReader only keeps two pipe descriptors and one BB8 page buffer,
-- sized to the engraved page (which may be taller than the screen).
-- Protocol: `version`, `scores <path>`, `set <key> <value>`,
-- `open <w> <h> <path>`, `parts`, `page <n>`, `measures <n>`, `close`, `quit`.
-- The `set` keys are `scale` (0.07..3), `text` (0.1..3), `part <index>
-- <percent>` (10..300, 100 clears the override), `parts reset`, `overlap`
-- (0..8), `hide-empty` (on|off), `syllabic-beams` (on|off), `transpose <n>`
-- (-12..12) and `ly-score <index>|auto`; all of them affect the next `open`
-- only. `scores` lists a LilyPond file's `\score` candidates
-- (`ok <n>` then one line per candidate, `*` marking the recommendation).
-- Replies are `ok …` / `err <message>`; a page reply (`ok <bytes> <H>`) is
-- followed by exactly w*H raw grey bytes (0 = black), row by row, without
-- padding. H is the full engraved page height, at least the screen height;
-- the old `ok <bytes>` reply is still accepted and means H = h.

ffi = require "ffi"
require "ffi/posix_h"

C = ffi.C

-- Not declared by KOReader's posix_h; SIG_IGN is (void (*)(int))1 on Linux.
pcall ffi.cdef, [[struct utsname {
  char sysname[65];
  char nodename[65];
  char release[65];
  char version[65];
  char machine[65];
  char domainname[65];
};]]
pcall ffi.cdef, [[
int execv(const char *, char *const[]);
typedef void (*st_signal_handler_t)(int);
st_signal_handler_t signal(int, st_signal_handler_t);
int uname(struct utsname *);
void *dlopen(const char *, int);
void *dlsym(void *, const char *);
]]
pcall -> C.signal(13, ffi.cast("st_signal_handler_t", 1)) -- SIGPIPE

import max, min from math

OPEN_TIMEOUT = 30000      -- ms; engraving a large score
PAGE_TIMEOUT = 10000      -- ms; one page render
VERSION_TIMEOUT = 5000

BIN_NAME = "scoretk-engrave-serve"
ENV_VAR = "SCORETK_ENGRAVE_SERVE"
LIB_NAME = "libscoretk_ffi.so"
RTLD_NOW = 2
ABI_BY_ARCH = {
  arm64: "arm64-v8a"
  arm: "armeabi-v7a"
  x64: "x86_64"
  x86: "x86"
}
ABI_BY_MACHINE = {
  aarch64: "arm64-v8a"
  arm64: "arm64-v8a"
  armv7l: "armeabi-v7a"
  armv8l: "armeabi-v7a"
  armv6l: "armeabi-v7a"
  x86_64: "x86_64"
  i686: "x86"
  i386: "x86"
}
LINUX_ARCH_BY_MACHINE = {
  aarch64: "aarch64"
  arm64: "aarch64"
  armv7l: "armv7"
  armv8l: "armv7"
  x86_64: "x86_64"
  i686: "i686"
  i386: "i686"
}
VALID_ABIS = {
  ["arm64-v8a"]: true
  ["armeabi-v7a"]: true
  x86: true
  x86_64: true
}

lfs = nil
for nom in *{ "libs/libkoreader-lfs", "lfs" }
  ok, mod = pcall require, nom
  if ok and mod and mod.currentdir
    lfs = mod
    break

source = debug.getinfo(1, "S").source
plugin_dir = source\match "^@(.*)/[^/]+$" or "."

-- Android forbids execve of a file in the app's data directory, so the forked
-- child loads the cdylib instead. Kobo keeps its static musl process. KOReader
-- has already loaded its Device module; host-side tests may not have it.
is_android = ->
  ok, Device = pcall require, "device"
  return false unless ok
  return Device\isAndroid! if type(Device.isAndroid) == "function"
  false

abi_for_arch = (arch) -> ABI_BY_ARCH[arch]
abi_for_machine = (machine) -> ABI_BY_MACHINE[machine]
linux_arch_for_machine = (machine) -> LINUX_ARCH_BY_MACHINE[machine]

uname_machine = ->
  ok, buf = pcall ffi.new, "struct utsname"
  return nil unless ok
  ok, ret = pcall C.uname, buf
  return nil unless ok and ret == 0
  ffi.string buf.machine

-- android.abi on recent KOReader, then `uname -m`, then LuaJIT's arch.
abi_android = ->
  ok, android = pcall require, "android"
  if ok and type(android) == "table" and type(android.abi) == "string" and android.abi ~= ""
    return android.abi
  machine = uname_machine!
  abi = abi_for_machine machine if machine
  return abi if abi
  abi_for_arch jit and jit.arch

lib_path_for_arch = (arch) ->
  abi = ABI_BY_ARCH[arch] or arch
  return nil, "unsupported architecture: #{tostring arch}" unless VALID_ABIS[abi]
  "#{plugin_dir}/lib/#{abi}/#{LIB_NAME}"

find_library = ->
  abi = abi_android!
  return nil, "unknown Android ABI: #{tostring abi}" unless abi
  path, err = lib_path_for_arch abi
  return nil, err unless path
  return nil, "#{path}: introuvable" unless C.access(path, 0) == 0 -- F_OK
  path

-- /sdcard is mounted noexec and the app's seccomp forbids memfd_create: the
-- library must live in KOReader's private directory before dlopen. Copy it in
-- the parent, before the fork; recopy when its size OR its modification time
-- changed. Write beside the destination and rename only once the copy is
-- complete, so an interrupted copy never leaves a truncated library.
private_library = (source) ->
  ok, android = pcall require, "android"
  return nil, "android.dir unavailable" unless ok and type(android) == "table" and type(android.dir) == "string"
  dest = "#{android.dir}/#{LIB_NAME}"
  if lfs and lfs.attributes
    src_size = lfs.attributes source, "size"
    dst_size = lfs.attributes dest, "size"
    src_time = lfs.attributes source, "modification"
    dst_time = lfs.attributes dest, "modification"
    if src_size and dst_size and src_time and dst_time
      return dest if src_size == dst_size and src_time <= dst_time
  input = io.open source, "rb"
  return nil, "cannot read #{source}" unless input
  temp = "#{dest}.tmp"
  output = io.open temp, "wb"
  unless output
    input\close!
    return nil, "cannot write #{temp}"
  while true
    block = input\read 65536
    break unless block
    output\write block
  input\close!
  output\close!
  renamed, err = os.rename temp, dest
  unless renamed
    os.remove temp
    return nil, "cannot install #{dest}: #{tostring err}"
  dest

-- Pages can be taller than the screen, so the page buffer is allocated here,
-- after the reply gives its height. KOReader's ffi/blitbuffer is required
-- lazily: host-side tests run without KOReader's C libraries.
Blitbuffer = nil
get_blitbuffer = ->
  unless Blitbuffer
    ok, mod = pcall require, "ffi/blitbuffer"
    Blitbuffer = mod if ok
  Blitbuffer

new_page_buffer = (width, height) ->
  bb_class = get_blitbuffer!
  return bb_class.new width, height, bb_class.TYPE_BB8 if bb_class
  -- Test fallback shaped like a BB8: uint8_t data, byte stride, no padding.
  return {
    data: ffi.new "uint8_t[?]", width * height
    stride: width
    w: width
    h: height
  }

free_page_buffer = (bb) ->
  bb\free! if bb and bb.free
  true

pid = nil
read_fd = -1
write_fd = -1
down = true
last_path = nil
last_w = 0
last_h = 0

strerror = (err) -> ffi.string C.strerror(err or ffi.errno!)

now_ms = ->
  ts = ffi.new "struct timespec"
  return 0 if C.clock_gettime(C.CLOCK_MONOTONIC, ts) ~= 0
  tonumber(ts.tv_sec) * 1000 + math.floor tonumber(ts.tv_nsec) / 1000000

find_executable = ->
  candidates = {}
  from_env = os.getenv ENV_VAR
  table.insert candidates, from_env if from_env and from_env ~= ""
  machine = uname_machine!
  arch = linux_arch_for_machine machine if machine
  table.insert candidates, "#{plugin_dir}/bin/linux-#{arch}/#{BIN_NAME}" if arch
  errors = {}
  for path in *candidates
    if C.access(path, 1) == 0 -- X_OK
      return path
    table.insert errors, "#{path}: #{strerror!}"
  error "Score: #{BIN_NAME} introuvable ou non exécutable (#{table.concat errors, ' ; '}). " ..
        "Copiez l'exécutable dans bin/ du plugin ou définissez #{ENV_VAR}."

close_fds = ->
  C.close read_fd if read_fd >= 0
  C.close write_fd if write_fd >= 0
  read_fd = -1
  write_fd = -1

-- Blocking reaping after a timeout or a broken pipe: SIGKILL was sent first.
kill_and_reap = ->
  return unless pid and pid > 0
  C.kill pid, 9
  status = ffi.new "int[1]"
  while true
    ret = C.waitpid pid, status, 0
    break if ret == pid or ret == -1
    break if ffi.errno! ~= C.EINTR
    -- retry
  pid = nil
  down = true
  close_fds!

start = ->
  return true if pid and pid > 0
  -- Resolve the backend path in the parent: the child only calls ffi.load,
  -- scoretk_ffi_serve and _exit (KOReader's Android process is multithreaded).
  android = is_android!
  exe = nil
  private_path = nil
  nom_bib = nil
  nom_symbole = nil
  if android
    ok, found = pcall find_library
    return nil, tostring(found) unless ok
    -- Copy into the app's private dir and allocate the C strings here: in the
    -- child nothing but native calls may happen after forking a JVM process.
    ok, copied = pcall private_library, found
    return nil, tostring(copied) unless ok
    return nil, "cannot install FFI library: #{tostring copied}" unless copied
    private_path = copied
    nom_bib = ffi.new "char[?]", #private_path + 1
    ffi.copy nom_bib, private_path
    nom_symbole = ffi.new "char[?]", 20
    ffi.copy nom_symbole, "scoretk_ffi_serve"
  else
    ok, found = pcall find_executable
    return nil, tostring(found) unless ok
    exe = found

  to_child = ffi.new "int[2]"
  from_child = ffi.new "int[2]"
  return nil, "pipe failed: #{strerror!}" if C.pipe(to_child) ~= 0
  return nil, "pipe failed: #{strerror!}" if C.pipe(from_child) ~= 0

  child = C.fork!
  if child < 0
    err = strerror!
    C.close to_child[0]
    C.close to_child[1]
    C.close from_child[0]
    C.close from_child[1]
    return nil, "fork failed: #{err}"

  if child == 0
    if android
      -- No require, logger or Lua string work here: drop the parent's pipe
      -- ends so our own serve sees EOF if KOReader dies, then dlopen the
      -- private copy, dlsym the shared serve loop and serve on our two ends.
      C.close to_child[1]
      C.close from_child[0]
      bib = C.dlopen nom_bib, RTLD_NOW
      C._exit 127 unless bib
      sym = C.dlsym bib, nom_symbole
      C._exit 127 unless sym
      fn = ffi.cast "int (*)(int, int)", sym
      code = fn to_child[0], from_child[1]
      C._exit code == 0 and 0 or 1
    -- Kobo: stdin/stdout are the protocol pipes; stderr stays in KOReader's
    -- log. This path is unchanged from the static musl executable.
    C.dup2 to_child[0], 0
    C.dup2 from_child[1], 1
    for fd = 3, 256
      C.close fd
    argv = ffi.new "char *[2]"
    argv[0] = ffi.cast "char *", exe
    C.execv exe, argv
    C._exit 127

  pid = child
  C.close to_child[0]
  C.close from_child[1]
  C.fcntl to_child[1], C.F_SETFD, C.FD_CLOEXEC
  C.fcntl from_child[0], C.F_SETFD, C.FD_CLOEXEC
  write_fd = to_child[1]
  read_fd = from_child[0]
  down = false
  true

write_all = (fd, text) ->
  ptr = ffi.cast "const char *", text
  sent = 0
  while sent < #text
    n = C.write fd, ptr + sent, #text - sent
    if n > 0
      sent = sent + n
    elseif n < 0
      err = ffi.errno!
      if err == C.EINTR
        continue
      if err == C.EPIPE
        return nil, "score engine died (broken pipe)"
      return nil, "write failed: #{strerror err}"
    else
      return nil, "score engine died (short write)"
  true

wait_readable = (fd, deadline) ->
  pfd = ffi.new "struct pollfd[1]"
  while true
    remaining = max 0, deadline - now_ms!
    return nil, "timeout waiting for score engine" if remaining == 0
    pfd[0].fd = fd
    pfd[0].events = C.POLLIN
    pfd[0].revents = 0
    n = C.poll pfd, 1, remaining
    if n > 0
      return true if pfd[0].revents ~= 0
    elseif n == 0
      return nil, "timeout waiting for score engine"
    elseif ffi.errno! ~= C.EINTR
      return nil, "poll failed: #{strerror!}"

read_exact = (fd, ptr, count, deadline) ->
  got = 0
  while got < count
    ok, err = wait_readable fd, deadline
    return nil, err unless ok
    n = C.read fd, ptr + got, count - got
    if n > 0
      got = got + n
    elseif n == 0
      return nil, "score engine closed the pipe (#{got}/#{count} bytes)"
    elseif ffi.errno! ~= C.EINTR
      return nil, "read failed: #{strerror!}"
  true

read_line = (deadline) ->
  byte = ffi.new "uint8_t[1]"
  parts = {}
  while true
    ok, err = wait_readable read_fd, deadline
    return nil, err unless ok
    n = C.read read_fd, byte, 1
    if n == 1
      break if byte[0] == 10
      parts[#parts + 1] = string.char byte[0]
    elseif n == 0
      return nil, "score engine closed the pipe"
    elseif ffi.errno! ~= C.EINTR
      return nil, "read failed: #{strerror!}"
  table.concat parts

parse_reply = (line) ->
  return line\sub 4 if line\match "^ok"
  return nil, line\sub 5 if line\match "^err "
  nil, "unexpected reply: #{line}"

-- A `scores` line looks like ` 0 * book=1 staves=2 elements=8 groups=Staff
-- flags=layout title="…" piece="…" suffix="…"`. The quoted values may contain
-- spaces; only the title/piece/suffix are used to build a readable label.
quoted_field = (text, key) ->
  prefix = key .. '="'
  pos = text\find prefix, 1, true
  return nil unless pos
  i = pos + #prefix
  chars = {}
  while i <= #text
    ch = text\sub i, i
    if ch == "\\"
      following = text\sub i + 1, i + 1
      if following == '"'
        chars[#chars + 1] = '"'
        i += 2
        continue
      chars[#chars + 1] = ch
      i += 1
      continue
    break if ch == '"'
    chars[#chars + 1] = ch
    i += 1
  table.concat chars

parse_score_line = (line) ->
  index_text, marker, rest = line\match "^%s*(%d+)%s+([* ])%s+(.-)%s*$"
  return nil unless index_text
  index = tonumber index_text
  flags = rest\match "flags=(%S+)"
  midi_only = false
  if flags
    for flag in flags\gmatch "[^,]+"
      midi_only = true if flag == "midi-only"
  title = quoted_field rest, "title"
  piece = quoted_field rest, "piece"
  suffix = quoted_field rest, "suffix"
  book = rest\match "book=(%S+)"
  staves = tonumber rest\match "staves=(%d+)"
  elements = tonumber rest\match "elements=(%d+)"
  groups = rest\match "groups=(%S*)"
  name = nil
  for candidate in *{title, piece, suffix}
    if candidate and candidate ~= ""
      name = candidate
      break
  name = "Score #{index + 1}" unless name
  details = {}
  -- The engine's book numbers start at 0, candidates and labels at 1. Keep
  -- the raw `book` field (and, above all, `index`) untouched: only the label
  -- shown in the dialog is renumbered.
  book_number = tonumber book
  book_number += 1 if book_number
  book_label = book_number or book
  table.insert details, "book #{book_label}" if book and book ~= "-"
  table.insert details, "#{staves} staves" if staves
  table.insert details, "★ recommended" if marker == "*"
  label = "#{index + 1}. #{name}"
  label = label .. " — " .. table.concat(details, ", ") if #details > 0
  {
    :index
    :label
    :midi_only
    recommended: marker == "*"
    :staves, :elements, :groups, :book, :title, :piece, :suffix
  }

-- Lists the `\score` candidates of a LilyPond file without opening it. The
-- reply is `ok <n>` followed by n lines; an engine predating `scores` answers
-- `err`, which the caller treats as "no choice to offer".
scores = (path) ->
  ok, err = start!
  return nil, err unless ok
  ok, err = write_all write_fd, "scores #{path}\n"
  unless ok
    kill_and_reap!
    return nil, err
  deadline = now_ms! + VERSION_TIMEOUT
  line, err = read_line deadline
  unless line
    kill_and_reap!
    return nil, err
  payload, err = parse_reply line
  return nil, err unless payload
  count = tonumber payload\match "^%s*(%d+)%s*$"
  return nil, "unexpected scores reply: #{payload}" unless count
  candidates = {}
  bad = nil
  for _ = 1, count
    row, err = read_line deadline
    unless row
      kill_and_reap!
      return nil, err
    candidate = parse_score_line row
    if candidate
      table.insert candidates, candidate
    else
      bad = "unexpected score line: #{row}"
  return nil, bad if bad
  candidates

-- Sends a command and reads its one-line reply; a dead engine is reaped.
request = (command, timeout) ->
  ok, err = start!
  return nil, err unless ok
  ok, err = write_all write_fd, command .. "\n"
  unless ok
    kill_and_reap!
    return nil, err
  line, err = read_line now_ms! + timeout
  unless line
    kill_and_reap!
    return nil, err
  parse_reply line

-- Sizes applied to every subsequent open. `set` never changes the document
-- already open, so M.open sends them first (including after a reopen
-- triggered by a dead or suspended engine). Part overrides are 0-based part
-- indexes → percent (never 100, which means "default"): `set parts reset`
-- clears the engine's copy, then one `set part` per entry restores ours.
note_scale = 1.0
text_scale = 1.0
part_sizes = {}
overlap = 0
hide_empty = false
syllabic_beams = true
-- Semitone shift of the engraved pitches; 0 keeps the written pitch.
transpose = 0
-- nil means `auto`: let the engine engrave its recommended candidate.
ly_score = nil

-- An old engine answers `err` to `set overlap`: that must not prevent the
-- score from opening. Keep the message in KOReader's log (stdout in tests).
log_warning = (message) ->
  ok, logger = pcall require, "logger"
  if ok and logger.warn
    logger.warn "Score: #{message}"
  else
    print "Score: #{message}"
  true

set_sizes = ->
  ok, err = request "set parts reset", VERSION_TIMEOUT
  return nil, err unless ok
  indices = [index for index in pairs part_sizes]
  table.sort indices
  for index in *indices
    ok, err = request "set part #{index} #{part_sizes[index]}", VERSION_TIMEOUT
    return nil, err unless ok
  ok, err = request "set scale #{string.format '%.2f', note_scale}", VERSION_TIMEOUT
  return nil, err unless ok
  ok, err = request "set text #{string.format '%.2f', text_scale}", VERSION_TIMEOUT
  return nil, err unless ok
  true

-- A transport failure reaped the child: a fresh one knows none of our
-- settings. Replay them all in the order `open` expects, without recursing
-- through the individual apply_* functions.
replay_settings = ->
  ok, err = set_sizes!
  return nil, err unless ok
  ok, err = request "set overlap #{overlap}", VERSION_TIMEOUT
  return nil, err unless ok
  ok, err = request "set hide-empty #{hide_empty and 'on' or 'off'}", VERSION_TIMEOUT
  return nil, err unless ok
  ok, err = request "set syllabic-beams #{syllabic_beams and 'on' or 'off'}", VERSION_TIMEOUT
  return nil, err unless ok
  ok, err = request "set transpose #{transpose}", VERSION_TIMEOUT
  return nil, err unless ok
  ok, err = request "set ly-score #{ly_score and (tostring ly_score) or 'auto'}", VERSION_TIMEOUT
  return nil, err unless ok
  true

-- Sent on every open, like the sizes: a reopen after suspend or after the
-- engine died starts a fresh child, which must receive the overlap again.
-- A protocol `err` is harmless; a transport failure replays every setting.
apply_overlap = ->
  ok, err = request "set overlap #{overlap}", VERSION_TIMEOUT
  return true if ok
  return replay_settings! if down
  log_warning "set overlap ignored: #{err}"
  true

-- Hides staves with no notes from the second system on. Sent on every open,
-- like overlap: a new child after suspend or a crash needs it again. An old
-- engine answering `err` is logged and ignored; a transport failure replays
-- all persistent settings before continuing.
apply_hide_empty = ->
  value = hide_empty and "on" or "off"
  ok, err = request "set hide-empty #{value}", VERSION_TIMEOUT
  return true if ok
  return replay_settings! if down
  log_warning "set hide-empty ignored: #{err}"
  true

-- Breaks beams between notes of different syllables on sung staves. Sent on
-- every open, like hide-empty: a new child after suspend or a crash needs it
-- again. An old engine answering `err` is logged and ignored; a transport
-- failure replays all persistent settings before continuing.
apply_syllabic_beams = ->
  value = syllabic_beams and "on" or "off"
  ok, err = request "set syllabic-beams #{value}", VERSION_TIMEOUT
  return true if ok
  return replay_settings! if down
  log_warning "set syllabic-beams ignored: #{err}"
  true

-- Shifts the engraved pitches by `transpose` semitones. Sent on every open,
-- like the other settings: a new child after suspend or a crash needs it
-- again. An old engine answering `err` is logged and ignored; a transport
-- failure replays all persistent settings before continuing.
apply_transpose = ->
  ok, err = request "set transpose #{transpose}", VERSION_TIMEOUT
  return true if ok
  return replay_settings! if down
  log_warning "set transpose ignored: #{err}"
  true

-- Selects the LilyPond candidate for the next `open`, just like the other
-- runtime settings. An old engine answering `err` is logged and ignored; a
-- transport failure replays the whole setting set on the new child.
apply_ly_score = ->
  value = ly_score and (tostring ly_score) or "auto"
  ok, err = request "set ly-score #{value}", VERSION_TIMEOUT
  return true if ok
  return replay_settings! if down
  log_warning "set ly-score ignored: #{err}"
  true

-- One page attempt; transport failures mark the engine down, protocol errors
-- (e.g. an out-of-range page) do not. Returns the allocated page buffer and
-- its full height.
page_once = (n, width, height) ->
  ok, err = start!
  return nil, err unless ok
  deadline = now_ms! + PAGE_TIMEOUT
  ok, err = write_all write_fd, "page #{n}\n"
  unless ok
    kill_and_reap!
    return nil, err
  line, err = read_line deadline
  unless line
    kill_and_reap!
    return nil, err
  payload, err = parse_reply line
  return nil, err unless payload
  count_text, page_h_text = payload\match "^%s*(%d+)%s*(%d*)%s*$"
  count = tonumber count_text
  return nil, "unexpected page reply: #{payload}" unless count
  page_h = tonumber(page_h_text) or height
  if page_h < height
    return nil, "page height #{page_h} is below screen height #{height}"
  expected = width * page_h
  return nil, "unexpected page size: #{payload}" unless count == expected

  bb = new_page_buffer width, page_h
  ptr = ffi.cast "uint8_t*", bb.data
  if bb.stride == width
    ok, err = read_exact read_fd, ptr, expected, deadline
  else
    for row = 0, page_h - 1
      ok, err = read_exact read_fd, ptr + row * bb.stride, width, deadline
      break unless ok
  unless ok
    kill_and_reap!
    free_page_buffer bb
    return nil, err
  bb, page_h

local ^  -- forward declare M for the restart closures below
M = {
  :BIN_NAME
  :ENV_VAR

  -- Platform helpers, used by start() and exposed for host-side tests.
  is_android: -> is_android!
  backend: -> is_android! and "ffi" or "exec"
  abi_for_arch: (arch) -> abi_for_arch arch
  abi_for_machine: (machine) -> abi_for_machine machine
  linux_arch_for_machine: (machine) -> linux_arch_for_machine machine
  lib_path_for_arch: (arch) -> lib_path_for_arch arch
  machine: -> uname_machine!
  private_library: (path) -> private_library path

  -- For tests only: PID of our own child, or nil.
  pid: -> pid
  is_down: -> down

  -- Multipliers used by the next open. The engine accepts 0.07..3 for `scale`
  -- and 0.1..3 for `text`. Our note setting goes to 400 % but is multiplied by
  -- BASE_NOTE_SCALE (0.7) before reaching the engine, so 400 % sends 2.8; the
  -- text setting goes to 300 % and sends 3.0. Every value we send is within
  -- the engine's bounds.
  set_sizes: (scale, text) ->
    note_scale = scale
    text_scale = text

  -- Number of systems of the previous page repeated at the top of the next
  -- one, for all subsequent opens; bounded to the engine's 0..8 range.
  -- An unsupported command is logged and ignored by apply_overlap.
  set_overlap: (n) ->
    n = tonumber(n) or 0
    overlap = math.max 0, math.min 8, math.floor n
    true

  -- Hide staves without notes from the second system on (protocol value
  -- `on`/`off`, default off). Persisted by the caller and replayed before
  -- every open, including after a restart of the engine.
  set_hide_empty: (value) ->
    hide_empty = value == true or value == "on"
    true

  hide_empty: -> hide_empty

  -- Break beams between notes of different syllables on sung staves
  -- (protocol value `on`/`off`, default on). Persisted by the caller and
  -- replayed before every open, including after a restart of the engine.
  set_syllabic_beams: (value) ->
    syllabic_beams = value == true or value == "on"
    true

  syllabic_beams: -> syllabic_beams

  -- Shift of the engraved pitches in semitones (-12..12, default 0). Sent
  -- before every open and replayed after a restart, like hide-empty.
  set_transpose: (value) ->
    value = tonumber(value) or 0
    transpose = math.max -12, math.min 12, math.floor value
    true

  transpose: -> transpose

  -- LilyPond `\score` candidates of a file: { { index:, label:, recommended:,
  -- midi_only:, … }, … }, in file order. No document is opened, and an engine
  -- without `scores` returns nil plus its `err` message (no choice to offer).
  scores: (path) -> scores path

  -- Candidate index to engrave for the next opens; nil (or "auto") restores
  -- the engine's recommendation. Replayed before every open, like the sizes.
  set_ly_score: (index) ->
    index = tonumber index
    ly_score = index and math.floor index or nil
    ly_score = nil if ly_score and ly_score < 0
    true

  ly_score: -> ly_score

  -- Part percentages (0-based index → percent) used by the next opens, e.g.
  -- { [0] = 70 }. 100 removes the override; out-of-range values are dropped.
  set_part_sizes: (sizes) ->
    part_sizes = {}
    for index, percent in pairs sizes or {}
      index = tonumber index
      percent = tonumber percent
      continue unless index and percent
      percent = math.floor percent
      if percent >= 10 and percent <= 300 and percent ~= 100
        part_sizes[index] = percent
    true

  -- Parts of the open score, in the engine's order: { { index:, name: }, … }.
  -- `index` is the key of set_part_sizes. Requires an open document; a dead
  -- engine is reopened first, which keeps the same document and sizes.
  parts: ->
    if down and last_path
      pages, err = M.reopen!
      return nil, err unless pages
    ok, err = start!
    return nil, err unless ok
    ok, err = write_all write_fd, "parts\n"
    unless ok
      kill_and_reap!
      return nil, err
    deadline = now_ms! + VERSION_TIMEOUT
    line, err = read_line deadline
    unless line
      kill_and_reap!
      return nil, err
    payload, err = parse_reply line
    return nil, err unless payload
    count = tonumber payload\match "^%s*(%d+)%s*$"
    return nil, "unexpected parts reply: #{payload}" unless count

    parts = {}
    bad = nil
    for _ = 1, count
      row, err = read_line deadline
      unless row
        kill_and_reap!
        return nil, err
      index_text, name = row\match "^(%d+)\t(.*)$"
      if index_text
        table.insert parts, { index: tonumber(index_text), name: name }
      else
        bad = "unexpected part line: #{row}"
    return nil, bad if bad
    parts

  -- First and last measure of one page (0-based n), plus the total count.
  -- All three are 1-based ordinals. An old engine answers `err`: the caller
  -- then falls back to page numbers; a transport failure follows the same
  -- reopen-and-report path as the other requests.
  measures: (n) ->
    if down and last_path
      pages, err = M.reopen!
      return nil, err unless pages
    payload, err = request "measures #{n}", VERSION_TIMEOUT
    return nil, err unless payload
    first_text, last_text, total_text = payload\match "^%s*(%d+)%s+(%d+)%s+(%d+)%s*$"
    return nil, "unexpected measures reply: #{payload}" unless first_text
    tonumber(first_text), tonumber(last_text), tonumber(total_text)

  -- Pure helper used by the viewer's progress bar: a position in [0, 1] gives
  -- a 0-based page index. `measure_fn(page)` returns first, last, total (1-based
  -- ordinals), or nil on an engine without `measures`. Since first/last grow
  -- with the page, the page holding a measure is found by binary search; all
  -- replies are expected to come from a cache supplied by the caller.
  -- Returns `page, exact`: `exact` is false on an old engine / failed probe,
  -- where page arithmetic is used instead.
  page_for_ratio: (ratio, pages, measure_fn) ->
    return 0, false unless pages and pages > 0
    ratio = max 0, min 1, tonumber(ratio) or 0
    first, last, total = measure_fn 0
    if first and last and total and total > 0
      target = math.ceil(ratio * total)
      target = 1 if target < 1
      lo, hi = 0, pages - 1
      exact = true
      while lo < hi
        mid = math.floor((lo + hi) / 2)
        _, mid_last = measure_fn mid
        unless mid_last
          exact = false
          break
        if mid_last >= target
          hi = mid
        else
          lo = mid + 1
      if exact
        return lo, true
    page = math.ceil(ratio * pages) - 1
    page = max 0, min(pages - 1, page)
    page, false

  version: ->
    line, err = request "version", VERSION_TIMEOUT
    return nil, err unless line
    line

  open: (path, width, height) ->
    ok, err = set_sizes!
    return nil, err unless ok
    ok, err = apply_overlap!
    return nil, err unless ok
    ok, err = apply_hide_empty!
    return nil, err unless ok
    ok, err = apply_syllabic_beams!
    return nil, err unless ok
    ok, err = apply_transpose!
    return nil, err unless ok
    ok, err = apply_ly_score!
    return nil, err unless ok
    line, err = request "open #{width} #{height} #{path}", OPEN_TIMEOUT
    return nil, err unless line
    pages = tonumber line\match "^(%d+)$"
    return nil, "invalid page count: #{line}" unless pages and pages > 0
    last_path = path
    last_w = width
    last_h = height
    down = false
    pages

  -- Stops the old child and opens the same score again. Arguments default to
  -- the last successful open(), so callers can also pass explicit geometry.
  reopen: (path, width, height) ->
    path = path or last_path
    return nil, "no score to reopen" unless path
    width = width or last_w
    height = height or last_h
    M.close!
    open_path, open_w, open_h = path, width, height
    pages, err = M.open open_path, open_w, open_h
    return nil, err unless pages
    pages

  -- Reads one page into a freshly allocated BB8 of width × H and returns it
  -- with H. A dead engine (kill, broken pipe, timeout, suspend) is restarted
  -- once. The caller owns the buffer and must free it.
  page: (n, width, height) ->
    if down and last_path
      pages, err = M.reopen!
      return nil, err unless pages
    bb, msg = page_once n, width, height
    return bb, msg if bb
    return nil, msg unless down and last_path
    pages, err = M.reopen!
    return nil, msg unless pages
    bb2, msg2 = page_once n, width, height
    return bb2, msg2 if bb2
    nil, msg2

  -- Graceful quit, then reap (WNOHANG first, SIGKILL if needed): no zombie.
  close: ->
    down = true
    return true unless pid and pid > 0
    child = pid
    pcall write_all, write_fd, "quit\n"
    close_fds!
    status = ffi.new "int[1]"
    ret = C.waitpid child, status, C.WNOHANG
    if ret ~= child and ret ~= -1
      for _ = 1, 20
        C.usleep 10000
        ret = C.waitpid child, status, C.WNOHANG
        break if ret == child or ret == -1
    if ret ~= child and ret ~= -1
      C.kill child, 9
      while true
        ret = C.waitpid child, status, 0
        break if ret == child or ret == -1
        break if ffi.errno! ~= C.EINTR
    pid = nil
    true
}

return M
