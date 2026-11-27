local ffi = require("ffi")
ffi.cdef([[/* SPDX-License-Identifier: GPL-3.0-only */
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
]])
local LIB_NAME = "libscoretk_engrave.so"
local ENV_VAR = "SCORETK_ENGRAVE_LIB"
local source = debug.getinfo(1, "S").source
local plugin_dir = source:match("^@(.*)/[^/]+$" or ".")
local cached_lib = nil
local candidates
candidates = function(self)
  local paths = {
    plugin_dir .. "/lib/" .. LIB_NAME
  }
  local from_env = os.getenv(ENV_VAR)
  if from_env and from_env ~= "" then
    table.insert(paths, from_env)
  end
  return paths
end
local load_lib
load_lib = function(self)
  if cached_lib then
    return cached_lib
  end
  local errors = { }
  local _list_0 = candidates()
  for _index_0 = 1, #_list_0 do
    local path = _list_0[_index_0]
    local ok, result = pcall(ffi.load, path)
    if ok then
      cached_lib = result
      return result
    end
    table.insert(errors, tostring(path) .. ": " .. tostring(result))
  end
  return error(("Score: " .. tostring(LIB_NAME) .. " introuvable (essayez " .. tostring(table.concat(errors, ' ; ')) .. "). ") .. "Copiez la bibliothèque ARM dans lib/ du plugin ou définissez " .. tostring(ENV_VAR) .. ".")
end
local with_lib
with_lib = function(action)
  local ok, lib = pcall(load_lib)
  if not (ok) then
    return nil, tostring(lib)
  end
  return action(lib)
end
local M = {
  LIB_NAME = LIB_NAME,
  ENV_VAR = ENV_VAR,
  lib = load_lib,
  version = function()
    return with_lib(function(lib)
      return ffi.string(lib.st_version())
    end)
  end,
  open = function(path, width, height)
    return with_lib(function(lib)
      local err = ffi.new("char[256]")
      local doc = lib.st_open(path, width, height, err, ffi.sizeof(err))
      if doc == nil then
        return nil, ffi.string(err)
      end
      ffi.gc(doc, function(handle)
        return lib.st_close(handle)
      end)
      return doc
    end)
  end,
  page_count = function(doc)
    return with_lib(function(lib)
      return lib.st_page_count(doc)
    end)
  end,
  render = function(doc, page, buf, width, height, stride)
    return with_lib(function(lib)
      local code = lib.st_render_page(doc, page, buf, width, height, stride)
      if code == 0 then
        return true
      end
      return false, "st_render_page: erreur " .. tostring(code) .. " (page " .. tostring(page) .. ")"
    end)
  end,
  close = function(doc)
    if not (doc) then
      return 
    end
    local ok, lib = pcall(load_lib)
    if not (ok) then
      return 
    end
    ffi.gc(doc, nil)
    return lib.st_close(doc)
  end
}
return M
