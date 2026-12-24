-- lua/chat/protocol/images.lua
-- Multimodal image input: the session keeps a *reference* per image and the
-- bytes are read and encoded only where the request body is built.
--
-- A cache file is rewritten on every append, so base64 inside the history
-- would mean megabytes of JSON per turn and a prefix fingerprint that
-- changes whenever an image is resent. Storing `{ path, media_type }`
-- instead keeps the history small and the provider prefix cache intact
-- (see `chat.sessions.cache_probe`), at the cost of re-reading the file for
-- every request that still carries the message.
--
-- Attach path vs send path: a reference is gated strictly when it is
-- attached (`/image`, `POST /`), so a typo, an oversized file or a remote
-- URL is refused before it is recorded. History is different -- a reference
-- recorded weeks ago keeps pointing at a file that may have been deleted,
-- grown past `max_bytes`, moved out of the session roots, or lost its media
-- type when `image.media_types` changed. Re-gating those on every request
-- made such a session unusable (every turn ended with the same "Image file
-- not found" error and nothing was ever sent again), so the send path calls
-- `M.degrade_messages`: an unusable reference becomes an
-- `[image unavailable: ...]` line and the turn keeps going.
--
-- Wire shapes differ per dialect, so the expansion lives here and every
-- producer calls one of the three builders:
--
--   openai     -> { type='image_url', image_url={ url='data:<mime>;base64,<b64>' } }
--   anthropic  -> { type='image', source={ type='base64', media_type=..., data=... } }
--   gemini     -> { inline_data = { mime_type=..., data=... } }
--
-- Security: a path is resolved against the session cwd and must pass
-- `util.is_allowed_path(path, session)` -- the same gate `read_file` walks
-- through. Remote URLs are refused outright: fetching one would let the model
-- choose where the plugin sends requests (and leak tokens into URLs).
--
-- The upload area has its own gate, `M.resolve_upload_path`: `POST
-- /session/:id/upload` writes through it and `GET /session/:id/file` reads
-- through it, so the two directions of the same directory cannot drift.

local M = {}

local util = require('chat.util')

---@class ChatMessageImage
---@field path string File path relative to the session cwd (or absolute)
---@field media_type? string 'image/png'|'image/jpeg'|'image/webp'|'image/gif'

local DEFAULT_MAX_BYTES = 5 * 1024 * 1024
local DEFAULT_MAX_PER_MESSAGE = 4

--- Default extension -> mime table. Config `image.media_types` replaces the
--- whole table, so a user who only wants png can express exactly that.
M.DEFAULT_MEDIA_TYPES = {
  png = 'image/png',
  jpg = 'image/jpeg',
  jpeg = 'image/jpeg',
  webp = 'image/webp',
  gif = 'image/gif',
}

--- Effective image settings (config values with defaults applied).
--- @return table { enable, max_bytes, max_per_message, media_types }
local function settings()
  local ok, config = pcall(require, 'chat.config')
  local c = ok and type(config.config) == 'table' and config.config.image
    or nil
  if type(c) ~= 'table' then
    c = {}
  end
  return {
    enable = c.enable ~= false,
    max_bytes = tonumber(c.max_bytes) or DEFAULT_MAX_BYTES,
    max_per_message = tonumber(c.max_per_message)
      or DEFAULT_MAX_PER_MESSAGE,
    media_types = type(c.media_types) == 'table' and c.media_types
      or M.DEFAULT_MEDIA_TYPES,
  }
end

--- Whether image input is enabled (`image.enable ~= false`).
--- @return boolean
function M.enabled()
  return settings().enable
end

--- Maximum number of images one message may carry.
--- @return integer
function M.max_per_message()
  return settings().max_per_message
end

--- Largest single image accepted, in bytes (`image.max_bytes`).
---
--- Shared by the request path (refusing an oversized attachment) and the
--- file endpoint (refusing to serve one, so a client cannot download what
--- it would not be allowed to send).
--- @return integer
function M.max_bytes()
  return settings().max_bytes
end

--- Media type of a file path, from its extension and the configured
--- `image.media_types` whitelist. No byte sniffing: an extension missing
--- from the table has no media type.
--- @param path string
--- @return string|nil media_type
function M.media_type(path)
  if type(path) ~= 'string' then
    return nil
  end
  local ext = path:match('%.([%w]+)$')
  if not ext then
    return nil
  end
  return settings().media_types[ext:lower()]
end

--- Human-readable size (MB) for receipts and error text.
--- @param bytes integer
--- @return string
local function format_size(bytes)
  local n = tonumber(bytes) or 0
  if n >= 1024 * 1024 then
    return string.format('%.1f MB', n / (1024 * 1024))
  elseif n >= 1024 then
    return string.format('%.0f KB', n / 1024)
  end
  return string.format('%d B', n)
end

--- One-line description of the current image configuration, for `/image
--- status` (state-type receipt: it describes settings, not session content).
--- @return string
function M.status_text()
  local s = settings()
  local pairs_list = {}
  for ext, mime in pairs(s.media_types) do
    pairs_list[#pairs_list + 1] = string.format('%s=%s', ext, mime)
  end
  table.sort(pairs_list)
  return string.format(
    'Image input: %s · max %s per image · up to %d image(s) per message · %s',
    s.enable and 'enabled' or 'disabled',
    format_size(s.max_bytes),
    s.max_per_message,
    #pairs_list > 0 and table.concat(pairs_list, ' ') or 'no types allowed'
  )
end

--- Resolve one caller-supplied path inside a session's upload area.
---
--- The single gate for both `POST /session/:id/upload` and
--- `GET /session/:id/file`: a relative path, no `..`, resolved against the
--- session's `upload_dir` (or its cwd) and required to stay inside that
--- directory *and* inside `allowed_path` (which also rejects `.git`). The two
--- endpoints answer different HTTP methods, so a duplicated check would let
--- one of them be tightened later while the other keeps serving the file.
--- @param session string Session id
--- @param rel string|nil Relative path as supplied by the caller
--- @return string|nil full Normalized absolute path
--- @return string|nil err User-facing reason
--- @return string|nil code 'invalid' | 'not_allowed'
function M.resolve_upload_path(session, rel)
  if type(rel) ~= 'string' or rel == '' then
    return nil, 'Missing file path', 'invalid'
  end

  -- Upload area: the directory the caller configured for this session, or
  -- the session cwd when none is set.
  local sessions = require('chat.sessions')
  local session_data = sessions.get()[session]
  local base = sessions.get_upload_dir(session)
    or (session_data and session_data.cwd)
    or vim.fn.getcwd()
  local base_normalized = vim.fs.normalize(base)

  -- Security: the base itself must be inside the session's allowed paths.
  if not util.is_allowed_path(base_normalized, session) then
    return nil,
      'Upload directory is not in allowed_path: ' .. base_normalized,
      'not_allowed'
  end

  -- Security: reject path traversal
  if rel:find('%.%.') then
    return nil, 'Path traversal not allowed', 'not_allowed'
  end

  -- Reject absolute paths (Unix / or Windows C:\)
  if rel:match('^/') or rel:match('^%a:[/\\]') or rel:match('^\\\\') then
    return nil, 'Absolute paths not allowed', 'not_allowed'
  end

  -- Verify the resolved path stays inside the upload area (boundary
  -- comparison, so /base/foo cannot match /base/foobar)
  local full = vim.fs.normalize(base_normalized .. '/' .. rel)
  if full:sub(1, #base_normalized) ~= base_normalized then
    return nil,
      'Path must be within session upload directory',
      'not_allowed'
  end

  -- Security: the final path must pass allowed_path checks (.git protection)
  if not util.is_allowed_path(full, session) then
    return nil, 'Upload path is not allowed: ' .. full, 'not_allowed'
  end

  return full, nil, nil
end

--- Resolve the mime type of an image reference.
---
--- An explicit `media_type` wins, but only when it is one the config allows;
--- otherwise the file extension decides and an unknown one is refused. No
--- byte sniffing: a mislabelled file is the caller's problem, and sniffing
--- would guess wrong on the truncated fixtures tests use.
--- @param ref ChatMessageImage|string
--- @param full string Normalized absolute path
--- @return string|nil media_type
local function resolve_media_type(ref, full)
  local s = settings()
  local explicit = type(ref) == 'table' and ref.media_type or nil
  if type(explicit) == 'string' and explicit ~= '' then
    for _, value in pairs(s.media_types) do
      if value == explicit then
        return explicit
      end
    end
  end
  return M.media_type(full)
end

--- Validate one image reference.
---
--- Returns a descriptor on success, or nil plus a user-facing reason and a
--- machine code the HTTP layer maps to a status:
---   'disabled'    image input is switched off       -> 400
---   'invalid'     unusable reference (not a path)   -> 400
---   'bad_type'    extension not in `media_types`    -> 400
---   'not_found'   file missing / not a regular file -> 400
---   'not_allowed' outside allowed_path / .git       -> 403
---   'too_large'   over `max_bytes`                  -> 413
--- @param ref ChatMessageImage|string
--- @param cwd string|nil Session cwd for relative paths
--- @param session string|nil Session whose allowed paths apply
--- @return table|nil info { full, media_type, size }
--- @return string|nil err
--- @return string|nil code
function M.validate(ref, cwd, session)
  local s = settings()
  if not s.enable then
    return nil, 'Image input is disabled (image.enable = false).', 'disabled'
  end

  local path = type(ref) == 'table' and ref.path or ref
  if type(path) ~= 'string' or path == '' then
    return nil, 'Image reference needs a non-empty path.', 'invalid'
  end

  -- Remote URLs are a hard no: the plugin would be fetching a location the
  -- caller chose. Download it first (`@fetch_web`) and reference the file.
  if path:match('^%a[%w+.-]*://') then
    return nil,
      'Remote image URLs are not supported; download the file and reference it.',
      'invalid'
  end

  local dir = cwd or vim.fn.getcwd()
  local full = util.resolve(path, dir)
  if not full then
    return nil, 'Invalid image path: ' .. path, 'invalid'
  end

  if not util.is_allowed_path(full, session) then
    return nil,
      'Image path is not in allowed_path: ' .. full,
      'not_allowed'
  end

  local media_type = resolve_media_type(ref, full)
  if not media_type then
    return nil, 'Unsupported image type: ' .. full, 'bad_type'
  end

  local uv = vim.uv or vim.loop
  local stat = uv.fs_stat(full)
  if not stat or stat.type ~= 'file' then
    return nil, 'Image file not found: ' .. full, 'not_found'
  end
  if stat.size > s.max_bytes then
    return nil,
      string.format(
        'Image too large: %s (%d bytes, limit %d).',
        full,
        stat.size,
        s.max_bytes
      ),
      'too_large'
  end

  return { full = full, media_type = media_type, size = stat.size }
end

--- Read one image and return its base64 payload.
--- @param ref ChatMessageImage|string
--- @param cwd string|nil
--- @param session string|nil
--- @return string|nil data Base64 payload
--- @return string|nil media_type
--- @return string|nil err
function M.load(ref, cwd, session)
  local info, err = M.validate(ref, cwd, session)
  if not info then
    return nil, nil, err
  end

  local fd = io.open(info.full, 'rb')
  if not fd then
    return nil, nil, 'Cannot read image file: ' .. info.full
  end
  local data = fd:read('*a')
  fd:close()

  if not data or data == '' then
    return nil, nil, 'Image file is empty: ' .. info.full
  end

  return vim.base64.encode(data), info.media_type, nil
end

--- Build the wire part for a dialect from an already-encoded payload.
--- @param dialect '"openai"'|'"anthropic"'|'"gemini"'
--- @param data string Base64 payload
--- @param media_type string
--- @return table|nil
local function build_part(dialect, data, media_type)
  if dialect == 'openai' then
    return {
      type = 'image_url',
      image_url = {
        url = string.format('data:%s;base64,%s', media_type, data),
      },
    }
  elseif dialect == 'anthropic' then
    return {
      type = 'image',
      source = {
        type = 'base64',
        media_type = media_type,
        data = data,
      },
    }
  elseif dialect == 'gemini' then
    return {
      inline_data = {
        mime_type = media_type,
        data = data,
      },
    }
  end
  return nil
end

--- Expand a message's image references into dialect parts.
---
--- All images of one message are loaded in a single pass, so the file is read
--- once per request even though the part shape differs per dialect.
--- @param refs ChatMessageImage[]
--- @param dialect '"openai"'|'"anthropic"'|'"gemini"'
--- @param cwd string|nil
--- @param session string|nil
--- @return table[]|nil parts
--- @return string|nil err Why the expansion failed
function M.parts(refs, dialect, cwd, session)
  if type(refs) ~= 'table' or #refs == 0 then
    return nil, nil
  end

  local limit = M.max_per_message()
  if limit > 0 and #refs > limit then
    return nil,
      string.format(
        'Too many images in one message: %d (limit %d).',
        #refs,
        limit
      )
  end

  local parts = {}
  for _, ref in ipairs(refs) do
    local data, media_type, err = M.load(ref, cwd, session)
    if not data then
      return nil, err
    end
    local part = build_part(dialect, data, media_type)
    if not part then
      return nil, 'Unsupported image dialect: ' .. tostring(dialect)
    end
    parts[#parts + 1] = part
  end
  return parts, nil
end

--- OpenAI chat/completions image part.
--- @param ref ChatMessageImage|string
--- @param cwd string|nil
--- @param session string|nil
--- @return table|nil part
--- @return string|nil err
function M.openai_part(ref, cwd, session)
  local data, media_type, err = M.load(ref, cwd, session)
  if not data then
    return nil, err
  end
  return build_part('openai', data, media_type), nil
end

--- Anthropic image content block.
--- @param ref ChatMessageImage|string
--- @param cwd string|nil
--- @param session string|nil
--- @return table|nil block
--- @return string|nil err
function M.anthropic_block(ref, cwd, session)
  local data, media_type, err = M.load(ref, cwd, session)
  if not data then
    return nil, err
  end
  return build_part('anthropic', data, media_type), nil
end

--- Gemini `inline_data` part.
--- @param ref ChatMessageImage|string
--- @param cwd string|nil
--- @param session string|nil
--- @return table|nil part
--- @return string|nil err
function M.gemini_part(ref, cwd, session)
  local data, media_type, err = M.load(ref, cwd, session)
  if not data then
    return nil, err
  end
  return build_part('gemini', data, media_type), nil
end

--- Text view of a message, whatever its content shape.
---
--- `content` stays a string in this project's history, so this only guards
--- against a hand-built message (tests, imported session) that carries nil.
--- @param msg table
--- @return string
function M.text(msg)
  if type(msg) ~= 'table' or type(msg.content) ~= 'string' then
    return ''
  end
  return msg.content
end

--- Validate every image reference carried by a request's messages.
---
--- Runs at the protocol funnel before any provider builds a body, so an
--- unusable image (missing file, oversized, outside allowed_path) ends the
--- turn with a readable reason for every dialect. Without it, Anthropic and
--- Gemini would only discover the problem while encoding and could not
--- report it as a message.
---
--- This is the *attach* gate (`POST /` calls it before queueing). The send
--- path degrades history first (see M.degrade_messages), so a reference that
--- went stale after it was recorded never reaches this check.
--- @param messages table[]
--- @param cwd string|nil
--- @param session string|nil
--- @return boolean|nil ok True when everything is usable
--- @return string|nil err First failure reason
--- @return string|nil code Failure class of `err` (see M.validate), so an
---   HTTP caller can answer 403 / 413 instead of a flat 400
function M.validate_messages(messages, cwd, session)
  if type(messages) ~= 'table' then
    return true
  end
  local limit = M.max_per_message()
  for _, msg in ipairs(messages) do
    local refs = type(msg) == 'table' and msg.images or nil
    if type(refs) == 'table' and #refs > 0 then
      if limit > 0 and #refs > limit then
        return nil,
          string.format(
            'Too many images in one message: %d (limit %d).',
            #refs,
            limit
          ),
          'invalid'
      end
      for _, ref in ipairs(refs) do
        local info, err, code = M.validate(ref, cwd, session)
        if not info then
          return nil, err, code
        end
      end
    end
  end
  return true
end

--- Drop unusable image references from a request, keeping the turn alive.
---
--- The attach paths (`/image`, `POST /`) validate strictly, so a typo, an
--- oversized file or a remote URL is refused before it is recorded. History
--- is different: a `{ path, media_type }` reference recorded weeks ago keeps
--- pointing at a file that may have been deleted, grown past `max_bytes`,
--- moved out of the session roots, or lost its media type when
--- `image.media_types` changed. Re-gating those on every request made the
--- session unusable -- every turn ended with the same "Image file not found"
--- error and nothing was ever sent again.
---
--- So a reference that no longer loads is dropped from `images` and replaced
--- by an `[image unavailable: ...]` line in the message text: the model
--- learns a picture was attached and why it cannot see it, and the rest of
--- the turn (and the session) keeps working. The same limit that M.parts
--- enforces is applied here, so a lowered `max_per_message` cannot fail a
--- request either.
---
--- The input list is never mutated: the session history and the cache file
--- must keep the reference, only the request sees the placeholder.
--- @param messages table[]
--- @param cwd string|nil
--- @param session string|nil
--- @return table[] messages Copy with the unusable references removed (the
---   same table back when every reference still loads)
--- @return table[] dropped `{ path, err }` per reference that was dropped
function M.degrade_messages(messages, cwd, session)
  if type(messages) ~= 'table' then
    return messages, {}
  end

  local limit = M.max_per_message()
  local dropped = {}
  local changed = false
  local out = {}

  for i, msg in ipairs(messages) do
    local refs = type(msg) == 'table' and msg.images or nil
    if type(refs) ~= 'table' or #refs == 0 then
      out[i] = msg
    else
      local kept = {}
      local unavailable = {}
      for index, ref in ipairs(refs) do
        local path = type(ref) == 'table' and ref.path or ref
        local info, err
        if limit > 0 and index > limit then
          err = string.format('more than %d image(s) in one message', limit)
        else
          info, err = M.validate(ref, cwd, session)
        end
        if info then
          kept[#kept + 1] = ref
        else
          dropped[#dropped + 1] = { path = path, err = err }
          unavailable[#unavailable + 1] =
            util.sanitize_utf8('[image unavailable: ' .. tostring(err) .. ']')
        end
      end

      if #unavailable == 0 then
        out[i] = msg
      else
        changed = true
        local copy = {}
        for k, v in pairs(msg) do
          copy[k] = v
        end
        copy.images = #kept > 0 and kept or nil
        local text = M.text(msg)
        local note = table.concat(unavailable, '\n')
        copy.content = text == '' and note or (text .. '\n' .. note)
        out[i] = copy
      end
    end
  end

  if not changed then
    return messages, {}
  end
  return out, dropped
end

--- Expand every message that carries images into the openai dialect.
---
--- This is the funnel for the ~28 flat OpenAI-compatible providers: none of
--- them knows about `images`, they all put `opt.messages` into the body
--- verbatim, so converting once in `chat.protocol.request` covers all of
--- them and new providers get image support for free. Anthropic and Gemini
--- have their own converters (they need a different block shape) and call
--- `M.parts` themselves.
---
--- The returned list is a copy: the session history (and the cache file) must
--- never see the expanded form, only the reference.
--- @param messages table[]
--- @param dialect '"openai"'|'"anthropic"'|'"gemini"'
--- @param cwd string|nil
--- @param session string|nil
--- @return table[]|nil messages Expanded copy, or nil on failure
--- @return string|nil err Why the expansion failed
function M.apply(messages, dialect, cwd, session)
  if type(messages) ~= 'table' then
    return messages
  end

  local changed = false
  local out = {}
  for i, msg in ipairs(messages) do
    local images = type(msg) == 'table' and msg.images or nil
    if type(images) == 'table' and #images > 0 then
      local parts, err = M.parts(images, dialect, cwd, session)
      if not parts then
        return nil, err
      end
      local copy = {}
      for k, v in pairs(msg) do
        copy[k] = v
      end
      copy.images = nil

      local blocks = {}
      local text = M.text(msg)
      if text ~= '' then
        blocks[#blocks + 1] = { type = 'text', text = text }
      end
      for _, part in ipairs(parts) do
        blocks[#blocks + 1] = part
      end
      copy.content = blocks
      out[i] = copy
      changed = true
    else
      out[i] = msg
    end
  end

  if not changed then
    return messages
  end
  return out
end

return M

