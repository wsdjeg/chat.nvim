-- test/images_spec.lua
-- Multimodal image input: reference-only history plus protocol expansion.
--
-- The session keeps `{ path, media_type }` per image and the bytes are read
-- and base64-encoded only while a request body is built, so the cache file
-- and the prefix fingerprint stay tiny. These specs cover that contract:
-- validation gates, the three wire dialects, and the downstream consumers
-- that used to assume `content` is always a non-empty string.

local lu = require('luaunit')
local config = require('chat.config')
local sessions = require('chat.sessions')
local images = require('chat.protocol.images')

-- 1x1 transparent PNG: tiny enough to keep the fixtures inline, real enough
-- for `vim.base64.encode` to produce a data URL.
local PNG_BYTES =
  '\137PNG\r\n\26\n\0\0\0\rIHDR\0\0\0\1\0\0\0\1\8\6\0\0\0\31\21\196\137'
  .. '\0\0\0\nIDATx\156c\0\1\0\0\5\0\1\r\n\45\180\0\0\0\0IEND\174B\96\130'

local function write_file(path, data)
  vim.fn.mkdir(vim.fs.dirname(path), 'p')
  local fd = assert(io.open(path, 'wb'))
  fd:write(data)
  fd:close()
end

TestProtocolImages = {}

function TestProtocolImages:setUp()
  self.tmp = vim.fn.tempname() .. '_images_test/'
  vim.fn.mkdir(self.tmp, 'p')
  config.setup({
    storage_dir = self.tmp,
    memory = { enable = true, storage_dir = self.tmp .. 'memory/' },
    allowed_path = self.tmp,
    image = { enable = true, max_bytes = 1024, max_per_message = 2 },
  })
  sessions.set_cache_dir(self.tmp .. 'sessions/')
  self.sid = sessions.new()
  sessions.change_cwd(self.sid, self.tmp)
  write_file(self.tmp .. 'shot.png', PNG_BYTES)
  write_file(self.tmp .. 'big.png', string.rep('x', 2048))
  write_file(self.tmp .. 'note.txt', 'not an image')
end

function TestProtocolImages:tearDown()
  if self.tmp and vim.fn.isdirectory(self.tmp) == 1 then
    vim.fn.delete(self.tmp, 'rf')
  end
end

--------------------------------------------------------------------
-- validate / load
--------------------------------------------------------------------

function TestProtocolImages:test_validate_accepts_png()
  local info, err = images.validate({ path = 'shot.png' }, self.tmp, self.sid)
  lu.assertNil(err)
  lu.assertEquals(info.media_type, 'image/png')
  lu.assertTrue(info.size > 0)
end

function TestProtocolImages:test_validate_bare_string_path()
  local info = images.validate('shot.png', self.tmp, self.sid)
  lu.assertNotNil(info)
  lu.assertEquals(info.media_type, 'image/png')
end

function TestProtocolImages:test_validate_rejects_missing_file()
  local info, err, code = images.validate({ path = 'nope.png' }, self.tmp, self.sid)
  lu.assertNil(info)
  lu.assertStrContains(err, 'not found')
  lu.assertEquals(code, 'not_found')
end

function TestProtocolImages:test_validate_rejects_unknown_extension()
  local info, err, code = images.validate({ path = 'note.txt' }, self.tmp, self.sid)
  lu.assertNil(info)
  lu.assertStrContains(err, 'Unsupported image type')
  lu.assertEquals(code, 'bad_type')
end

function TestProtocolImages:test_validate_rejects_remote_url()
  local info, err, code =
    images.validate({ path = 'https://example.com/a.png' }, self.tmp, self.sid)
  lu.assertNil(info)
  lu.assertStrContains(err, 'Remote image URLs')
  lu.assertEquals(code, 'invalid')
end

function TestProtocolImages:test_validate_rejects_too_large()
  local info, err, code = images.validate({ path = 'big.png' }, self.tmp, self.sid)
  lu.assertNil(info)
  lu.assertStrContains(err, 'too large')
  lu.assertEquals(code, 'too_large')
end

function TestProtocolImages:test_validate_rejects_outside_allowed_path()
  local outside = vim.fn.tempname() .. '.png'
  write_file(outside, PNG_BYTES)
  local info, err, code = images.validate({ path = outside }, self.tmp, self.sid)
  lu.assertNil(info)
  lu.assertStrContains(err, 'not in allowed_path')
  lu.assertEquals(code, 'not_allowed')
  vim.fn.delete(outside)
end

function TestProtocolImages:test_validate_rejects_when_disabled()
  config.setup({ image = { enable = false } })
  local info, err, code = images.validate({ path = 'shot.png' }, self.tmp, self.sid)
  lu.assertNil(info)
  lu.assertStrContains(err, 'disabled')
  lu.assertEquals(code, 'disabled')
end

function TestProtocolImages:test_load_returns_base64()
  local data, media_type =
    images.load({ path = 'shot.png' }, self.tmp, self.sid)
  lu.assertNotNil(data)
  lu.assertEquals(media_type, 'image/png')
  lu.assertEquals(vim.base64.decode(data), PNG_BYTES)
end

--------------------------------------------------------------------
-- wire dialects
--------------------------------------------------------------------

function TestProtocolImages:test_openai_part_shape()
  local part = images.openai_part({ path = 'shot.png' }, self.tmp, self.sid)
  lu.assertEquals(part.type, 'image_url')
  lu.assertTrue(vim.startswith(part.image_url.url, 'data:image/png;base64,'))
end

function TestProtocolImages:test_anthropic_block_shape()
  local block = images.anthropic_block({ path = 'shot.png' }, self.tmp, self.sid)
  lu.assertEquals(block.type, 'image')
  lu.assertEquals(block.source.type, 'base64')
  lu.assertEquals(block.source.media_type, 'image/png')
  lu.assertNotNil(block.source.data)
end

function TestProtocolImages:test_gemini_part_shape()
  local part = images.gemini_part({ path = 'shot.png' }, self.tmp, self.sid)
  lu.assertEquals(part.inline_data.mime_type, 'image/png')
  lu.assertNotNil(part.inline_data.data)
end

function TestProtocolImages:test_parts_enforces_max_per_message()
  local refs = {
    { path = 'shot.png' },
    { path = 'shot.png' },
    { path = 'shot.png' },
  }
  local parts, err = images.parts(refs, 'openai', self.tmp, self.sid)
  lu.assertNil(parts)
  lu.assertStrContains(err, 'Too many images')
end

function TestProtocolImages:test_apply_expands_only_messages_with_images()
  local messages = {
    { role = 'system', content = 'prompt' },
    { role = 'user', content = 'plain' },
    { role = 'user', content = 'what is this?', images = { { path = 'shot.png' } } },
  }
  local out = images.apply(messages, 'openai', self.tmp, self.sid)
  lu.assertNotNil(out)
  -- untouched messages keep their original shape
  lu.assertEquals(out[1].content, 'prompt')
  lu.assertEquals(out[2].content, 'plain')
  -- the image turn becomes a content-part array: text first, then images
  -- (the same order anthropic and gemini emit)
  lu.assertIsTable(out[3].content)
  lu.assertEquals(out[3].content[1].type, 'text')
  lu.assertEquals(out[3].content[1].text, 'what is this?')
  lu.assertEquals(out[3].content[2].type, 'image_url')
  lu.assertNil(out[3].images)
  -- the input list is never mutated
  lu.assertEquals(messages[3].content, 'what is this?')
  lu.assertNotNil(messages[3].images)
end

function TestProtocolImages:test_apply_returns_input_when_no_images()
  local messages = { { role = 'user', content = 'hi' } }
  lu.assertEquals(images.apply(messages, 'openai', self.tmp, self.sid), messages)
end

function TestProtocolImages:test_apply_reports_unusable_image()
  local messages = {
    { role = 'user', content = 'x', images = { { path = 'nope.png' } } },
  }
  local out, err = images.apply(messages, 'openai', self.tmp, self.sid)
  lu.assertNil(out)
  lu.assertStrContains(err, 'not found')
end

function TestProtocolImages:test_validate_messages_returns_error_code()
  local ok, err, code = images.validate_messages(
    { { images = { { path = 'big.png' } } } },
    self.tmp,
    self.sid
  )
  lu.assertNil(ok)
  lu.assertStrContains(err, 'too large')
  lu.assertEquals(code, 'too_large')
end

function TestProtocolImages:test_validate_messages_accepts_plain_history()
  lu.assertTrue(images.validate_messages({ { role = 'user', content = 'x' } }))
  lu.assertTrue(images.validate_messages(nil))
end

function TestProtocolImages:test_status_text_reports_configuration()
  local text = images.status_text()
  lu.assertStrContains(text, 'enabled')
  lu.assertStrContains(text, '1 KB')
  lu.assertStrContains(text, '2')
  lu.assertStrContains(text, 'png=image/png')
end

--------------------------------------------------------------------
-- history plumbing
--------------------------------------------------------------------

function TestProtocolImages:test_history_keeps_reference_not_bytes()
  sessions.append_message(self.sid, {
    role = 'user',
    content = 'look',
    images = { { path = 'shot.png', media_type = 'image/png' } },
    created = os.time(),
  })

  local stored = sessions.get_messages(self.sid)
  local last = stored[#stored]
  lu.assertEquals(#last.images, 1)
  lu.assertEquals(last.images[1].path, 'shot.png')
  lu.assertNil(last.images[1].data)

  local request = sessions.get_request_messages(self.sid)
  local user_request
  for _, m in ipairs(request) do
    if m.role == 'user' then
      user_request = m
    end
  end
  lu.assertNotNil(user_request)
  lu.assertEquals(user_request.images[1].path, 'shot.png')
  lu.assertEquals(user_request.content, 'look')
end

function TestProtocolImages:test_formatter_renders_image_reference()
  local formatter = require('chat.formatter')
  local lines = formatter.generate_message({
    role = 'user',
    content = '',
    images = { { path = 'shot.png' } },
    created = os.time(),
  }, self.sid)
  local joined = table.concat(lines, '\n')
  lu.assertStrContains(joined, '[image: shot.png]')
end

--------------------------------------------------------------------
-- /image skill
--------------------------------------------------------------------

function TestProtocolImages:test_image_skill_returns_content_result()
  local skills = require('chat.skills')
  local result = skills._builtin_image.handler('shot.png what is this?', {
    session = self.sid,
  })
  lu.assertIsTable(result)
  lu.assertEquals(result.role, 'user')
  lu.assertTrue(result.request)
  lu.assertEquals(result.content, 'what is this?')
  lu.assertEquals(#result.images, 1)
  lu.assertEquals(result.images[1].media_type, 'image/png')
end

function TestProtocolImages:test_image_skill_supports_caption_only_image()
  local skills = require('chat.skills')
  local result = skills._builtin_image.handler('shot.png', { session = self.sid })
  lu.assertIsTable(result)
  lu.assertEquals(result.content, '')
  lu.assertEquals(#result.images, 1)
end

function TestProtocolImages:test_image_skill_quoted_path_with_spaces()
  write_file(self.tmp .. 'my shot.png', PNG_BYTES)
  local skills = require('chat.skills')
  local result = skills._builtin_image.handler(
    '"my shot.png" why?',
    { session = self.sid }
  )
  lu.assertIsTable(result)
  lu.assertEquals(result.content, 'why?')
  lu.assertTrue(vim.endswith(result.images[1].path, 'my shot.png'))
end

function TestProtocolImages:test_image_skill_status_is_state_receipt()
  local skills = require('chat.skills')
  local notified = {}
  local log = require('chat.log')
  local orig = log.notify
  log.notify = function(msg)
    notified[#notified + 1] = msg
  end
  local ok, result = pcall(
    skills._builtin_image.handler,
    'status',
    { session = self.sid, origin = 'local' }
  )
  log.notify = orig
  lu.assertTrue(ok)
  lu.assertNil(result)
  lu.assertStrContains(table.concat(notified, '\n'), 'Image input')
end

function TestProtocolImages:test_image_skill_rejects_missing_file()
  local skills = require('chat.skills')
  local log = require('chat.log')
  local orig = log.notify
  local notified = {}
  log.notify = function(msg)
    notified[#notified + 1] = msg
  end
  local result = skills._builtin_image.handler('ghost.png', {
    session = self.sid,
    origin = 'local',
  })
  log.notify = orig
  lu.assertNil(result)
  lu.assertStrContains(table.concat(notified, '\n'), 'not found')
end

--------------------------------------------------------------------
-- downstream consumers
--------------------------------------------------------------------

function TestProtocolImages:test_context_keeps_image_only_turn()
  local context = require('chat.context')
  -- An assistant message whose tool_calls were truncated away must survive
  -- when it still carries an image reference, even with an empty caption.
  local messages = {}
  for i = 1, 12 do
    messages[#messages + 1] = { role = 'user', content = 'q' .. i }
  end
  messages[#messages + 1] = {
    role = 'assistant',
    content = '',
    images = { { path = 'shot.png' } },
    tool_calls = { { id = 'dead', ['function'] = { name = 't', arguments = '{}' } } },
  }
  local kept = context.truncate_messages(messages, {
    trigger_threshold = 5,
    keep_recent = 4,
  })
  local found = false
  for _, m in ipairs(kept) do
    if m.images then
      found = true
    end
  end
  lu.assertTrue(found)
end

function TestProtocolImages:test_cache_probe_hashes_image_reference()
  local probe = require('chat.sessions.cache_probe')
  local a = probe.hash_message({
    role = 'user',
    content = 'x',
    images = { { path = self.tmp .. 'shot.png', media_type = 'image/png' } },
  })
  local b = probe.hash_message({
    role = 'user',
    content = 'x',
    images = { { path = self.tmp .. 'big.png', media_type = 'image/png' } },
  })
  lu.assertNotEquals(a, b)
  -- the same reference is stable
  local c = probe.hash_message({
    role = 'user',
    content = 'x',
    images = { { path = self.tmp .. 'shot.png', media_type = 'image/png' } },
  })
  lu.assertEquals(a, c)
end

function TestProtocolImages:test_get_history_returns_image_metadata()
  local get_history = require('chat.tools.get_history')
  sessions.append_message(self.sid, {
    role = 'user',
    content = 'caption',
    images = { { path = 'shot.png', media_type = 'image/png' } },
    created = os.time(),
  })
  local result = get_history.get_history({}, { session = self.sid })
  local decoded = vim.json.decode(result.content)
  local entry = decoded.messages[#decoded.messages]
  lu.assertEquals(entry.role, 'user')
  lu.assertEquals(entry.images[1].path, 'shot.png')
  lu.assertEquals(entry.images[1].media_type, 'image/png')
end

--------------------------------------------------------------------
-- HTTP: POST / with images
--------------------------------------------------------------------

TestImagesHTTP = {}

function TestImagesHTTP:setUp()
  self.tmp = vim.fn.tempname() .. '_images_http/'
  vim.fn.mkdir(self.tmp, 'p')
  config.setup({
    storage_dir = self.tmp,
    memory = { enable = true, storage_dir = self.tmp .. 'memory/' },
    allowed_path = self.tmp,
    image = { enable = true, max_bytes = 1024, max_per_message = 2 },
    http = {
      enabled = true,
      host = '127.0.0.1',
      port = 9878,
      api_key = 'images-test-key',
    },
  })
  sessions.set_cache_dir(self.tmp .. 'sessions/')
  self.sid = sessions.new()
  sessions.change_cwd(self.sid, self.tmp)
  write_file(self.tmp .. 'shot.png', PNG_BYTES)
  write_file(self.tmp .. 'big.png', string.rep('x', 2048))

  self.orig_windows = package.loaded['chat.windows']
  package.loaded['chat.windows'] = {
    is_open = function() return false end,
    open = function() end,
    current_session = function() return '' end,
    render_result_buf = function() end,
    set_result_win_title = function() end,
    send_message = function() return true end,
    on_message = function() end,
  }
end

function TestImagesHTTP:tearDown()
  package.loaded['chat.windows'] = self.orig_windows
  if self.tmp and vim.fn.isdirectory(self.tmp) == 1 then
    vim.fn.delete(self.tmp, 'rf')
  end
end

function TestImagesHTTP:request(method, path, body)
  local routes = require('chat.http.routes')
  local written = {}
  local c = {
    write = function(_, data, cb)
      written[#written + 1] = data
      if cb then
        cb()
      end
      return true
    end,
    close = function() end,
    is_closing = function() return false end,
  }
  body = body or ''
  routes.handle_request(c, method, path, { ['x-api-key'] = 'images-test-key' },
    body, #body)
  if #written == 0 then
    return nil, nil
  end
  local head, text = written[1]:match('^(.-)\r\n\r\n(.*)$')
  return tonumber(head:match('^HTTP/1%.1 (%d+)')), text
end

function TestImagesHTTP:test_post_with_images_is_accepted()
  local status = self:request('POST', '/', vim.json.encode({
    session = self.sid,
    content = 'what is this?',
    images = { { path = 'shot.png' } },
  }))
  lu.assertEquals(status, 204)
end

function TestImagesHTTP:test_post_accepts_bare_path_strings()
  local status = self:request('POST', '/', vim.json.encode({
    session = self.sid,
    images = { 'shot.png' },
  }))
  lu.assertEquals(status, 204)
end

function TestImagesHTTP:test_post_picture_only_without_content()
  local status = self:request('POST', '/', vim.json.encode({
    session = self.sid,
    images = { { path = 'shot.png' } },
  }))
  lu.assertEquals(status, 204)
end

function TestImagesHTTP:test_post_empty_body_rejected()
  local status = self:request('POST', '/', vim.json.encode({
    session = self.sid,
    content = '',
  }))
  lu.assertEquals(status, 400)
end

function TestImagesHTTP:test_post_missing_image_400()
  local status, body = self:request('POST', '/', vim.json.encode({
    session = self.sid,
    content = 'x',
    images = { { path = 'ghost.png' } },
  }))
  lu.assertEquals(status, 400)
  lu.assertStrContains(body, 'not found')
end

function TestImagesHTTP:test_post_oversized_image_413()
  local status, body = self:request('POST', '/', vim.json.encode({
    session = self.sid,
    content = 'x',
    images = { { path = 'big.png' } },
  }))
  lu.assertEquals(status, 413)
  lu.assertStrContains(body, 'too large')
end

function TestImagesHTTP:test_post_disallowed_path_403()
  local outside = vim.fn.tempname() .. '.png'
  write_file(outside, PNG_BYTES)
  local status, body = self:request('POST', '/', vim.json.encode({
    session = self.sid,
    content = 'x',
    images = { { path = outside } },
  }))
  lu.assertEquals(status, 403)
  lu.assertStrContains(body, 'not in allowed_path')
  vim.fn.delete(outside)
end

