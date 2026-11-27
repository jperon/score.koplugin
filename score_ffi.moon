-- LuaJIT FFI binding to libscoretk_engrave.so.
--
-- The C header below is copied verbatim from scoretk's
-- crates/scoretk-engrave-ffi/include/scoretk_engrave.h. Grey buffers are
-- 8-bit, 0 = black, 255 = white; one byte per pixel, `stride` bytes per row.
--
-- The library is resolved lazily (opening the plugin must not fail just
-- because the Kobo library is not installed): first the bundled
-- <plugin>/lib/libscoretk_engrave.so, then SCORETK_ENGRAVE_LIB for development.

ffi = require "ffi"

ffi.cdef [[
/* SPDX-License-Identifier: GPL-3.0-only */
/*
 * Copyright (C) 2026 jperon
 *
 * Paste this file into LuaJIT's ffi.cdef: no #include, no macro, only typedefs
 * and prototypes. Grey buffers are 8-bit (0 = black, 255 = white), one byte
 * per pixel, `stride` bytes per row, with stride >= width.
 */

typedef struct st_doc st_doc;

/* Reads a score, engraves it for a width_px x height_px screen and returns a
 * handle. The format is inferred from the extension, then the content, as in
 * the CLI. On failure returns NULL and writes a truncated UTF-8 message into
 * err (which may be NULL when err_len is 0). */
st_doc *st_open(const char *path, int width_px, int height_px, char *err, size_t err_len);

/* Number of engraved pages, or a negative code for a NULL handle. */
int st_page_count(const st_doc *doc);

/* Clears the caller's buffer to white and draws page `page` (0-based).
 * Returns 0 on success, or -1 for a NULL handle, -2 for an out-of-range page,
 * -3 for an invalid buffer/geometry, -4 for an internal error. */
int st_render_page(st_doc *doc, int page, uint8_t *buf, int width, int height, int stride);

/* Releases a handle; NULL is accepted. */
void st_close(st_doc *doc);

/* Static, NUL-terminated version string. */
const char *st_version(void);
]]

LIB_NAME = "libscoretk_engrave.so"
ENV_VAR = "SCORETK_ENGRAVE_LIB"

-- Where this compiled module lives; KOReader requires it by bare name.
source = debug.getinfo(1, "S").source
plugin_dir = source\match "^@(.*)/[^/]+$" or "."

cached_lib = nil

candidates = =>
  paths = { plugin_dir .. "/lib/" .. LIB_NAME }
  from_env = os.getenv ENV_VAR
  table.insert paths, from_env if from_env and from_env ~= ""
  paths

load_lib = =>
  return cached_lib if cached_lib
  errors = {}
  for path in *candidates!
    ok, result = pcall ffi.load, path
    if ok
      cached_lib = result
      return result
    table.insert errors, "#{path}: #{result}"
  error "Score: #{LIB_NAME} introuvable (essayez #{table.concat errors, ' ; '}). " ..
        "Copiez la bibliothèque ARM dans lib/ du plugin ou définissez #{ENV_VAR}."

with_lib = (action) ->
  ok, lib = pcall load_lib
  return nil, tostring(lib) unless ok
  action lib

M = {
  :LIB_NAME
  :ENV_VAR

  lib: load_lib

  version: ->
    with_lib (lib) -> ffi.string lib.st_version!

  -- Returns a GC-finalized document, or nil + message.
  open: (path, width, height) ->
    with_lib (lib) ->
      err = ffi.new "char[256]"
      doc = lib.st_open path, width, height, err, ffi.sizeof err
      return nil, ffi.string(err) if doc == nil
      ffi.gc doc, (handle) -> lib.st_close handle
      doc

  page_count: (doc) ->
    with_lib (lib) -> lib.st_page_count doc

  -- Writes one page into a caller-owned uint8_t buffer; 0 = black.
  render: (doc, page, buf, width, height, stride) ->
    with_lib (lib) ->
      code = lib.st_render_page doc, page, buf, width, height, stride
      return true if code == 0
      return false, "st_render_page: erreur #{code} (page #{page})"

  -- Explicit release; the finalizer is removed so st_close runs only once.
  close: (doc) ->
    return unless doc
    ok, lib = pcall load_lib
    return unless ok
    ffi.gc doc, nil
    lib.st_close doc
}

return M
