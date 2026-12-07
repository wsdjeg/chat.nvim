-- Coverage for lua/chat/integrations/lark/poll.lua.
--
-- The poll loop is a chain: one container request per step, the next one
-- scheduled from the previous `done()`. These specs pin the chain's edges:
-- what a tick does when the poller stops mid-round, how a brand new container
-- gets its cursor, and how non-text payloads reach the shared handler.
local lu = require('luaunit')
local job = require('job')
local config = require('chat.config')

local storage_dir

--- Reload the integration with fresh state, pointing STATE_FILE at temp storage.
local function fresh_lark(lark_extra)
  package.loaded['chat.integrations.lark'] = nil
  -- The tenant token cache is shared and survives reloads.
  require('chat.integrations.lark.auth').reset()
  -- config.setup() deep-merges: drop lists from previous specs explicitly.
  if config.config.integrations and config.config.integrations.lark then
    local lark = config.config.integrations.lark
    lark.acl = nil
    lark.p2p = nil
    lark.chat_id = nil
  end
  config.setup({
    storage_dir = storage_dir,
    integrations = {
      lark = vim.tbl_deep_extend('force', {
        app_id = 'cli_test_app',
        app_secret = 'secret_test',
        chat_id = 'oc_main',
        -- p2p workspaces must never land in the repository root:
        -- `p2p_cwd_root()` falls back to `allowed_path` when unset, so point
        -- it at this spec's temp storage instead.
        p2p = { cwd_root = storage_dir },
      }, lark_extra or {}),
    },
  })
  return require('chat.integrations.lark')
end

TestLarkPoll = {}

local function wait(ms)
  vim.wait(ms or 300, function()
    return false
  end, 20)
end

--- Find a started job whose command contains the given fragment.
local function find_job(fragment)
  for id, j in pairs(job.jobs) do
    if table.concat(j.cmd, ' '):find(fragment, 1, true) then
      return id, j
    end
  end
end

local TOKEN_JSON = vim.json.encode({
  tenant_access_token = 't-abc123',
  expire = 7200,
})

local BOT_JSON = vim.json.encode({ bot = { open_id = 'ou_bot_1' } })

local function feed_token_and_bot()
  for id, j in pairs(job.jobs) do
    if table.concat(j.cmd, ' '):find('tenant_access_token', 1, true) then
      job.emit_stdout(id, { TOKEN_JSON })
    end
  end
  wait(100)
  local bot_id = find_job('/bot/v3/info')
  if bot_id then
    job.emit_stdout(bot_id, { BOT_JSON })
    wait(50)
  end
end

--- Write a state file before connect() so load_state() is exercised.
local function write_state(data)
  local dir = storage_dir .. 'integration'
  vim.fn.mkdir(dir, 'p')
  vim.fn.writefile({ vim.json.encode(data) }, dir .. '/lark.json')
end

local function read_state()
  local path = storage_dir .. 'integration/lark.json'
  if vim.fn.filereadable(path) ~= 1 then
    return nil
  end
  local ok, data = pcall(vim.json.decode, table.concat(vim.fn.readfile(path)))
  return ok and data or nil
end

local function make_msg(id, text, opts)
  opts = opts or {}
  return {
    message_id = id,
    chat_id = opts.chat_id or 'oc_main',
    create_time = opts.create_time or '1700000000000',
    msg_type = opts.msg_type or 'text',
    body = {
      content = opts.content
        or vim.json.encode({ text = text }),
    },
    mentions = opts.mentions or {},
    sender = {
      id = opts.sender_id or 'ou_user_9',
      sender_type = opts.sender_type or 'user',
    },
  }
end

--- Deliver one fetch response for a specific container.
local function deliver(container_id, items)
  local fetch_id = find_job('container_id=' .. container_id)
  lu.assertNotNil(fetch_id, 'fetch job started for ' .. container_id)
  job.emit_stdout(fetch_id, {
    vim.json.encode({ data = { items = items } }),
  })
  job.emit_exit(fetch_id, 0)
  wait(200)
end

function TestLarkPoll:setUp()
  job.reset()
  job.intercept()
  storage_dir = vim.fn.tempname() .. '_lark_poll_test/'
  vim.fn.mkdir(storage_dir, 'p')
  self.lark = fresh_lark()
end

function TestLarkPoll:tearDown()
  job.intercept(false)
  if self.lark then
    self.lark.disconnect()
  end
  wait(100)
  vim.fn.delete(storage_dir, 'rf')
end

-- ===========================================================================
-- disconnect() stops the round it interrupted
-- ===========================================================================

function TestLarkPoll:test_disconnect_aborts_container_traversal()
  -- The chain owns `state.is_fetching` and the next step: a response that
  -- settles after disconnect() must end the round, not process its body and
  -- fetch the containers still queued.
  --
  -- Sorted ids: 'oc_b' < 'oc_main', so oc_b is the step in flight.
  write_state({
    containers = {
      oc_b = { chat_type = 'group' },
      oc_main = { chat_type = 'group' },
    },
  })

  local received = {}
  self.lark = fresh_lark()
  self.lark.connect(function(msg)
    received[#received + 1] = msg
  end)
  wait(200)
  feed_token_and_bot()

  local first_id = find_job('container_id=oc_b')
  lu.assertNotNil(first_id, 'first container fetched')
  lu.assertNil(
    find_job('container_id=oc_main'),
    'second container waits for the first to settle'
  )

  local before = read_state()
  lu.assertNotNil(before)

  -- Stop the poller while the request is still in flight.
  self.lark.disconnect()
  wait(50)

  -- ... then let the request settle. Its body holds a perfectly valid group
  -- message (bot mention + allowed sender), so only the chain check can keep
  -- it out of the handler.
  local new_ms = tostring((os.time() + 60) * 1000)
  job.emit_stdout(first_id, {
    vim.json.encode({
      data = {
        items = {
          make_msg('om_after_disconnect', 'hello', {
            chat_id = 'oc_b',
            create_time = new_ms,
            mentions = { { id = 'ou_bot_1', name = 'chat.nvim' } },
          }),
        },
      },
    }),
  })
  job.emit_exit(first_id, 0)
  wait(200)

  lu.assertEquals(0, #received, 'a stopped poller must not answer')
  lu.assertNil(
    find_job('container_id=oc_main'),
    'the queued container must not be fetched'
  )

  -- Neither cursor nor dedup cache moved: the body was dropped, not handled.
  local after = read_state()
  lu.assertNotNil(after)
  lu.assertEquals(
    before.containers.oc_b.last_seen_time,
    after.containers.oc_b.last_seen_time,
    'cursor must not advance after disconnect'
  )
  lu.assertNil(
    after.processed_ids.om_after_disconnect,
    'message must not be marked processed'
  )
end

-- ===========================================================================
-- A container registered while running starts at "now", not in the past
-- ===========================================================================

function TestLarkPoll:test_container_added_while_running_owns_a_cursor()
  -- connect() resets the cursors of every container it loads, but a container
  -- registered afterwards (add_container, or a p2p chat provisioned later)
  -- would otherwise start with no cursor at all. The first fetch then omits
  -- `start_time`, the API answers with the newest 50 messages and each one is
  -- treated as unread: a peer's whole history gets answered in one burst.
  self.lark.connect(function() end)
  wait(200)
  feed_token_and_bot()

  -- Settle the main fetch so the chain is idle before registering.
  deliver('oc_main', {})

  local before = os.time()
  lu.assertTrue(
    self.lark.add_container('oc_new', { chat_type = 'p2p', peer = 'ou_peer' }),
    'container registered'
  )

  local cursor
  for _, ctr in ipairs(self.lark.get_containers()) do
    if ctr.chat_id == 'oc_new' then
      cursor = ctr.last_seen_time
    end
  end
  lu.assertNotNil(cursor, 'a newly registered container must own a cursor')
  cursor = tonumber(cursor)
  lu.assertTrue(cursor >= before * 1000, 'cursor starts at registration time')
  lu.assertTrue(cursor <= (os.time() + 1) * 1000, 'cursor is not in the future')

  -- Persisted with the container, so the very first fetch uses it even after
  -- an immediate restart.
  local state = read_state()
  lu.assertNotNil(state)
  lu.assertNotNil(state.containers.oc_new)
  lu.assertNotNil(
    state.containers.oc_new.last_seen_time,
    'cursor must survive a reload'
  )
end

function TestLarkPoll:test_stopped_poller_skips_request_after_token_resolution()
  -- `ensure_token` is asynchronous, so a tick can be inside it when
  -- disconnect() runs. Starting the request afterwards would keep a stopped
  -- poller reading containers.
  write_state({
    containers = {
      oc_b = { chat_type = 'group' },
    },
  })

  local received = {}
  self.lark = fresh_lark()
  self.lark.connect(function(msg)
    received[#received + 1] = msg
  end)
  wait(200)

  -- The token request is in flight, no fetch has been built yet.
  local token_id = find_job('tenant_access_token')
  lu.assertNotNil(token_id, 'token request started')
  lu.assertNil(find_job('container_id=oc_b'), 'no fetch before a token')

  self.lark.disconnect()
  wait(50)

  -- Resolve the token now: the callback runs with a stale chain.
  job.emit_stdout(token_id, { TOKEN_JSON })
  wait(200)

  lu.assertNil(
    find_job('container_id=oc_b'),
    'a fetch must not start after disconnect'
  )
  lu.assertEquals(0, #received)
end

-- ===========================================================================
-- The poll timer handle is released on disconnect
-- ===========================================================================

--- True when one of the frames above the wrapper is the lark poll module.
---
--- `debug.getinfo` reports the allocating chunk, so this attributes each
--- handle to its owner. Scanning a traceback string instead would be
--- unreliable: LuaJIT truncates long chunk names from the left, and the path
--- separator differs per platform.
---
--- The level walk starts at 2 (the frame that called this helper) and tolerates
--- a short wrapper chain, so an extra indirection in `uv.new_timer` cannot
--- silently turn the filter into "record nothing".
---
---@return boolean
local function is_poll_allocation()
  for level = 2, 5 do
    local info = debug.getinfo(level, 'S')
    if not info then
      break
    end
    -- Chunk names are prefixed with '@' for file-backed chunks; normalize the
    -- separator so both `lark/poll.lua` and `lark\poll.lua` match.
    local source = info.source:gsub('\\', '/')
    if source:find('lark/poll.lua', 1, true) then
      return true
    end
  end
  return false
end

function TestLarkPoll:test_disconnect_closes_poll_timer()
  -- connect() allocates a fresh timer every time, so a disconnect() that only
  -- stops it leaks one uv handle per connect/disconnect cycle. The handle is
  -- captured by wrapping new_timer: `state.timer` is cleared by disconnect(),
  -- so the reference has to be kept outside the integration.
  --
  -- A fetch in flight owns a second timer, its 5s watchdog. An intercepted job
  -- never exits, so nothing but disconnect() can release it here: leaving it
  -- armed is exactly the regression this test pins.
  --
  -- Only handles allocated *by the poll module* are recorded. The vim.wait()
  -- calls below pump the event loop, and unrelated modules (message queue,
  -- memory persistence, scheduler, typing timers) lazily create timers of
  -- their own. Counting those made the assertion order-dependent: it failed
  -- on a handle this test never owned.
  local created = {}
  local real_new_timer = vim.uv.new_timer
  vim.uv.new_timer = function()
    local timer = real_new_timer()
    if is_poll_allocation() then
      created[#created + 1] = timer
    end
    return timer
  end

  local ok, err = pcall(function()
    self.lark.connect(function() end)
    wait(200)

    -- Resolve the token so the poll tick reaches fetch_container: without it
    -- the request never starts, no watchdog is armed, and the assertion below
    -- would pass while testing nothing.
    feed_token_and_bot()
    wait(200)
    lu.assertNotNil(
      find_job('container_id=oc_main'),
      'the container fetch must be in flight'
    )

    -- The polling timer, plus the watchdog of the fetch in flight.
    lu.assertTrue(#created > 1, 'timers created while polling')

    self.lark.disconnect()
    wait(100)
  end)

  vim.uv.new_timer = real_new_timer

  lu.assertTrue(ok, tostring(err))
  -- A stopped-but-open handle keeps libuv resources for the whole process
  -- lifetime, and a closed one reports is_closing() == true.
  for index, timer in ipairs(created) do
    lu.assertTrue(
      timer:is_closing(),
      'poll timer #' .. index .. ' must be closed, not only stopped'
    )
  end
end

-- ===========================================================================
-- Only readable content reaches the shared handler
-- ===========================================================================

--- A poll instance with no network and no state file.
---
--- `message_text()` is pure, so the dependencies only need to exist: nothing
--- here starts a request or touches disk.
local function poll_module()
  local poll = require('chat.integrations.lark.poll').new({
    state = require('chat.integrations.lark.state').new(),
    save_state = function()
      return true
    end,
    state_io = {
      load = function()
        return false
      end,
      save = function()
        return true
      end,
      reset_cursors_to_now = function()
        return tostring(os.time() * 1000)
      end,
    },
    container = {
      ensure_container = function(_, opts)
        return opts or { chat_type = 'group' }
      end,
      container_cursor = function()
        return nil
      end,
      set_container_cursor = function() end,
    },
    acl = {
      record_sender = function() end,
      is_p2p_allowed = function()
        return true
      end,
      is_admin = function()
        return true
      end,
      is_allowed = function()
        return true
      end,
      parse_acl_command = function()
        return nil
      end,
    },
  })
  return poll
end

function TestLarkPoll:test_text_message_is_decoded()
  local poll = poll_module()
  local msg = make_msg('om_text', 'hello world')
  lu.assertEquals('hello world', poll.message_text(msg))
end

function TestLarkPoll:test_image_message_is_not_raw_json()
  -- An image body is `{"image_key":"img_v2_..."}`: a reference, not content.
  -- Feeding it to the model verbatim teaches nothing and looks like a bug in
  -- the transcript.
  local poll = poll_module()
  local msg = make_msg('om_img', nil, {
    msg_type = 'image',
    content = vim.json.encode({ image_key = 'img_v2_abc' }),
  })
  local text = poll.message_text(msg)
  lu.assertStrContains(text, '[image]')
  lu.assertNotStrContains(text, 'image_key', 'raw payload must not leak')
  lu.assertNotStrContains(text, 'img_v2_abc')
end

function TestLarkPoll:test_file_message_keeps_the_name()
  -- A file bubble carries a name, which is the only useful part.
  local poll = poll_module()
  local msg = make_msg('om_file', nil, {
    msg_type = 'file',
    content = vim.json.encode({ file_key = 'file_v3_1', file_name = 'notes.md' }),
  })
  local text = poll.message_text(msg)
  lu.assertEquals('[file: notes.md]', text)
end

function TestLarkPoll:test_attachment_without_name_uses_type_marker()
  local poll = poll_module()
  local cases = {
    { msg_type = 'audio', content = vim.json.encode({ file_key = 'a' }) },
    { msg_type = 'media', content = vim.json.encode({ file_key = 'm' }) },
    { msg_type = 'sticker', content = vim.json.encode({ file_key = 's' }) },
  }
  for _, case in ipairs(cases) do
    local msg = make_msg('om_x', nil, case)
    lu.assertEquals('[' .. case.msg_type .. ']', poll.message_text(msg))
  end
end

function TestLarkPoll:test_post_message_is_flattened()
  -- Rich text arrives as paragraphs of inline nodes; attachments inside them
  -- are nodes too.
  local poll = poll_module()
  local body = {
    title = 'Deploy plan',
    content = {
      {
        { tag = 'text', text = 'step one ' },
        { tag = 'a', text = 'docs', href = 'https://example.com' },
      },
      {
        { tag = 'img', image_key = 'img_v2_1' },
        { tag = 'text', text = ' step two' },
      },
    },
  }
  local msg = make_msg('om_post', nil, {
    msg_type = 'post',
    content = vim.json.encode(body),
  })

  local text = poll.message_text(msg)
  lu.assertStrContains(text, 'Deploy plan')
  lu.assertStrContains(text, 'step one docs')
  lu.assertStrContains(text, '[image]')
  lu.assertStrContains(text, 'step two')
  lu.assertNotStrContains(text, 'img_v2_1', 'no raw key in the text')
  lu.assertNotStrContains(text, '"tag"', 'no JSON structure in the text')
end

function TestLarkPoll:test_post_message_unwraps_locale_wrapper()
  local poll = poll_module()
  local body = {
    zh_cn = {
      title = '标题',
      content = { { { tag = 'text', text = '内容' } } },
    },
  }
  local msg = make_msg('om_post_locale', nil, {
    msg_type = 'post',
    content = vim.json.encode(body),
  })

  local text = poll.message_text(msg)
  lu.assertStrContains(text, '标题')
  lu.assertStrContains(text, '内容')
end

function TestLarkPoll:test_mislabelled_text_body_is_still_read()
  local poll = poll_module()
  local msg = make_msg('om_odd', nil, {
    msg_type = 'post',
    content = vim.json.encode({ text = 'plain after all' }),
  })
  lu.assertEquals('plain after all', poll.message_text(msg))
end

function TestLarkPoll:test_malformed_body_does_not_crash()
  local poll = poll_module()
  local msg = make_msg('om_bad', nil, {
    msg_type = 'image',
    content = '{not json',
  })
  lu.assertEquals('[image]', poll.message_text(msg))
end

function TestLarkPoll:test_empty_text_is_skipped()
  -- Nothing to say: the caller has to skip the message instead of passing an
  -- empty prompt on.
  local poll = poll_module()
  lu.assertEquals('', poll.message_text(make_msg('om_empty', '')))
end

function TestLarkPoll:test_image_message_delivered_with_marker()
  -- End to end: a group image with a bot mention reaches the callback with a
  -- readable marker instead of the raw payload.
  write_state({
    containers = { oc_main = { chat_type = 'group' } },
  })

  local received = {}
  self.lark = fresh_lark()
  self.lark.connect(function(msg)
    received[#received + 1] = msg
  end)
  wait(200)
  feed_token_and_bot()

  deliver('oc_main', {
    make_msg('om_img', nil, {
      msg_type = 'image',
      content = vim.json.encode({ image_key = 'img_v2_abc' }),
      mentions = { { id = 'ou_bot_1', name = 'chat.nvim' } },
    }),
  })

  lu.assertEquals(1, #received)
  lu.assertEquals('[image]', received[1].content)
end

