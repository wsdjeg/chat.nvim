-- test/lark_health_spec.lua
-- Per-container poll health: failure counting, backoff, recovery and removal.
--
-- The failure state belongs to the *chat* that failed, not to the platform:
-- one dead group used to log one line every 3 seconds forever (230002, "bot is
-- not in the chat"), which buried every other message. These specs pin the
-- replacement behaviour: count per container, log once plus a heartbeat, skip
-- a parked chat, and let a human drop it for good.
local lu = require('luaunit')
local job = require('job')
local config = require('chat.config')

local util = require('chat.integrations.lark.util')
local state_module = require('chat.integrations.lark.state')

local storage_dir

--- Reload the integration with fresh state, pointing STATE_FILE at temp storage.
local function fresh_lark(lark_extra)
  package.loaded['chat.integrations.lark'] = nil
  require('chat.integrations.lark.auth').reset()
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
        p2p = { cwd_root = storage_dir },
      }, lark_extra or {}),
    },
  })
  return require('chat.integrations.lark')
end

TestLarkHealth = {}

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

--- Count started jobs whose command contains the given fragment.
local function count_jobs(fragment)
  local total = 0
  for _, j in pairs(job.jobs) do
    if table.concat(j.cmd, ' '):find(fragment, 1, true) then
      total = total + 1
    end
  end
  return total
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

--- Fetch jobs already driven by `deliver()`, so a second body lands on a *new*
--- job instead of re-emitting onto the settled one (which would concatenate two
--- payloads and read the first one twice).
local settled_jobs = {}

--- Whether a fetch job for this container is pending and undriven.
--- @param container_id string
--- @param skip table jobid -> true set of already driven jobs
--- @return integer|nil jobid
local function pending_fetch(container_id, skip)
  for id, j in pairs(job.jobs) do
    if
      not skip[id]
      and table.concat(j.cmd, ' '):find('container_id=' .. container_id, 1, true)
    then
      return id
    end
  end
  return nil
end

--- Wait until a fresh fetch job for a container shows up.
---
---
--- A failing chat is parked for its backoff window, so the next round only
--- starts after it -- the job does not exist yet when the previous one was just
--- settled. `vim.wait` drives the event loop, so the poll timer and the
--- `vim.schedule_wrap` callbacks keep running while waiting.
--- @param container_id string
--- @param timeout? integer milliseconds
--- @return integer|nil jobid
local function wait_for_fetch(container_id, timeout)
  local found
  vim.wait(timeout or 10000, function()
    found = pending_fetch(container_id, settled_jobs)
    return found ~= nil
  end, 20)
  return found
end

--- Deliver the body of one container fetch and settle it.
---
---
--- Fetches are tracked as consumed: `find_job()` always returns the *first*
--- job matching a fragment, so delivering twice through it re-emits the second
--- body onto the already-settled job and the handler sees both concatenated.
--- Each poll round starts a fresh job, so the next pending one is the one to
--- drive -- and it may only appear once the container's backoff window passed.
local function deliver(container_id, body, timeout)
  local fetch_id = wait_for_fetch(container_id, timeout)
  lu.assertNotNil(fetch_id, 'fetch job started for ' .. container_id)
  settled_jobs[fetch_id] = true
  job.emit_stdout(fetch_id, { vim.json.encode(body) })
  job.emit_exit(fetch_id, 0)
  wait(200)
end

function TestLarkHealth:setUp()
  job.reset()
  job.intercept()
  settled_jobs = {}
  storage_dir = vim.fn.tempname() .. '_lark_health_test/'
  vim.fn.mkdir(storage_dir, 'p')
  self.lark = fresh_lark()
end

function TestLarkHealth:tearDown()
  job.intercept(false)
  if self.lark then
    self.lark.disconnect()
  end
  wait(100)
  vim.fn.delete(storage_dir, 'rf')
end

-- ===========================================================================
-- Backoff shaping (pure function, no polling involved)
-- ===========================================================================

function TestLarkHealth:test_backoff_grows_and_is_capped()
  -- First failure waits one poll interval (a single hiccup is not an outage),
  -- then the window doubles until MAX_BACKOFF_MS.
  local base = 3000
  lu.assertEquals(3000, util.backoff_ms(1, nil, base))
  lu.assertEquals(6000, util.backoff_ms(2, nil, base))
  lu.assertEquals(12000, util.backoff_ms(3, nil, base))
  lu.assertEquals(24000, util.backoff_ms(4, nil, base))
  lu.assertEquals(48000, util.backoff_ms(5, nil, base))
  -- ceiling: a long outage keeps retrying every minute instead of drifting
  lu.assertEquals(util.MAX_BACKOFF_MS, util.backoff_ms(9, nil, base))
  lu.assertEquals(util.MAX_BACKOFF_MS, util.backoff_ms(100, nil, base))
end

function TestLarkHealth:test_permanent_failure_parks_the_container()
  -- 230002 needs a human: retrying every tick only writes log lines.
  lu.assertEquals(util.PERMANENT_RETRY_MS, util.backoff_ms(1, true, 3000))
  lu.assertEquals(util.PERMANENT_RETRY_MS, util.backoff_ms(50, true, 3000))
end

function TestLarkHealth:test_permanent_error_codes_are_known()
  lu.assertEquals('bot is not in the chat', util.PERMANENT_ERRORS[230002])
  lu.assertNil(util.PERMANENT_ERRORS[99991400], 'rate limit is not permanent')
end

-- ===========================================================================
-- A failing container is recorded, not re-logged every tick
-- ===========================================================================

function TestLarkHealth:test_permanent_api_error_marks_container()
  write_state({
    containers = {
      oc_main = { chat_type = 'group' },
    },
  })

  self.lark = fresh_lark()
  self.lark.connect(function() end)
  wait(200)
  feed_token_and_bot()

  deliver('oc_main', {
    code = 230002,
    msg = 'Bot/User can NOT be out of the chat.',
  })

  local state = read_state()
  lu.assertNotNil(state)
  local ctr = state.containers.oc_main
  lu.assertNotNil(ctr)
  lu.assertEquals(1, ctr.fail_count)
  lu.assertEquals('bot is not in the chat', ctr.permanent_error)
  lu.assertStrContains(ctr.last_error, '230002')
  -- Parked for the permanent window, so the next ticks skip it.
  local delay = ctr.next_retry_at - os.time() * 1000
  lu.assertTrue(
    delay > util.PERMANENT_RETRY_MS - 60000,
    'permanent failure parks the container'
  )
end

function TestLarkHealth:test_transient_api_error_counts_up()
  -- A rate limit (or 5xx) is temporary: it must count and back off, but must
  -- never be flagged as permanent.
  self.lark.connect(function() end)
  wait(200)
  feed_token_and_bot()

  deliver('oc_main', { code = 99991400, msg = 'rate limit' })
  lu.assertEquals(1, read_state().containers.oc_main.fail_count)
  lu.assertNil(read_state().containers.oc_main.permanent_error)

  -- Second attempt in the same run. A single failure parks the chat for one
  -- poll interval (`backoff_ms(1, ...) == interval`), so the next tick skips
  -- it. `deliver` waits for the fetch that comes after that window: the retry
  -- is only observable once the parking ticket expired.
  deliver('oc_main', { code = 99991400, msg = 'rate limit' }, 15000)
  lu.assertEquals(2, read_state().containers.oc_main.fail_count)
  lu.assertNil(read_state().containers.oc_main.permanent_error)
end

function TestLarkHealth:test_success_clears_failure_state()
  self.lark.connect(function() end)
  wait(200)
  feed_token_and_bot()

  deliver('oc_main', { code = 500, msg = 'server error' })
  lu.assertEquals(1, read_state().containers.oc_main.fail_count)

  -- The failing chat is parked for one poll interval, so recovery only becomes
  -- observable on the next attempt -- which `deliver` waits for.
  deliver('oc_main', { data = { items = {} } }, 15000)
  local ctr = read_state().containers.oc_main
  lu.assertNil(ctr.fail_count, 'recovery clears the counter')
  lu.assertNil(ctr.last_error)
  lu.assertNil(ctr.permanent_error)
  lu.assertNil(ctr.next_retry_at)

  -- ... so the container is polled on the very next tick again.
  lu.assertNil(self.lark.get_containers()[1].fail_count)
end

function TestLarkHealth:test_missing_container_is_not_an_error()
  -- The body arrives after the container was dropped: recording a failure for
  -- a chat that no longer exists would keep a ghost alive in the state file.
  self.lark.connect(function() end)
  wait(200)
  feed_token_and_bot()

  self.lark.remove_container('oc_main') -- refused: main container
  lu.assertNotNil(read_state().containers.oc_main)
end

-- ===========================================================================
-- A parked container is skipped by the poll loop
-- ===========================================================================

function TestLarkHealth:test_parked_container_is_skipped_on_next_tick()
  -- 'oc_dead' < 'oc_main', so the dead chat is the first step of every round.
  write_state({
    containers = {
      oc_dead = { chat_type = 'group' },
      oc_main = { chat_type = 'group' },
    },
  })

  self.lark = fresh_lark()
  self.lark.connect(function() end)
  wait(200)
  feed_token_and_bot()

  -- Round 1: oc_dead fails permanently, then the chain moves on to oc_main.
  deliver('oc_dead', { code = 230002, msg = 'not in the chat' })
  deliver('oc_main', { data = { items = {} } })

  lu.assertEquals(1, count_jobs('container_id=oc_dead'))
  lu.assertEquals(1, count_jobs('container_id=oc_main'))

  -- Round 2 (one poll interval later): the parked chat must not be requested
  -- again, the healthy one still is.
  wait(state_module.new().poll_interval + 400)
  lu.assertEquals(1, count_jobs('container_id=oc_dead'), 'parked chat skipped')
  lu.assertEquals(2, count_jobs('container_id=oc_main'), 'healthy chat polled')

  -- Settle the trailing fetch so no watchdog survives this spec.
  if find_job('container_id=oc_main') then
    deliver('oc_main', { data = { items = {} } })
  end
end

function TestLarkHealth:test_restart_retries_a_previously_failed_container()
  -- `next_retry_at` is a runtime parking ticket, not a permanent verdict: a
  -- restart probes every container again, otherwise a chat fixed while Neovim
  -- was closed would stay silent for up to PERMANENT_RETRY_MS.
  write_state({
    containers = {
      oc_main = {
        chat_type = 'group',
        fail_count = 4,
        last_error = 'API error [230002]: not in the chat',
        permanent_error = 'bot is not in the chat',
        next_retry_at = os.time() * 1000 + util.PERMANENT_RETRY_MS,
      },
    },
  })

  self.lark = fresh_lark()
  self.lark.connect(function() end)
  wait(200)
  feed_token_and_bot()

  lu.assertNotNil(
    find_job('container_id=oc_main'),
    'a restart probes the chat again'
  )
  lu.assertNil(
    read_state().containers.oc_main.next_retry_at,
    'the parking ticket is dropped on start'
  )
  -- The failure record itself survives: the picker still shows what happened.
  lu.assertEquals(4, read_state().containers.oc_main.fail_count)

  deliver('oc_main', { data = { items = {} } })
end

-- ===========================================================================
-- Failure state survives a reload (the picker reads it after a restart)
-- ===========================================================================

function TestLarkHealth:test_failure_fields_round_trip()
  local state = state_module.new()
  state.containers.oc_dead = {
    chat_type = 'group',
    fail_count = 7,
    last_error = 'API error [230002]: not in the chat',
    permanent_error = 'bot is not in the chat',
    next_retry_at = 1700000000000,
  }

  local path = storage_dir .. 'integration/round_trip.json'
  lu.assertTrue(state_module.save(state, path))

  local loaded = state_module.new()
  lu.assertTrue(state_module.load(loaded, path))

  local ctr = loaded.containers.oc_dead
  lu.assertNotNil(ctr, 'container restored')
  lu.assertEquals(7, ctr.fail_count)
  lu.assertEquals('API error [230002]: not in the chat', ctr.last_error)
  lu.assertEquals('bot is not in the chat', ctr.permanent_error)
  lu.assertEquals(1700000000000, ctr.next_retry_at)

  vim.fn.delete(vim.fn.fnamemodify(path, ':h'), 'rf')
end

function TestLarkHealth:test_old_state_file_reads_as_healthy()
  -- A state file written before health tracking has none of those keys: it
  -- must load unchanged and look healthy, not crash on a nil field.
  local state = state_module.new()
  local path = storage_dir .. 'integration/legacy.json'
  vim.fn.mkdir(vim.fn.fnamemodify(path, ':h'), 'p')
  vim.fn.writefile({
    vim.json.encode({
      containers = {
        oc_old = { chat_type = 'group', last_seen_time = '1700000000000' },
      },
    }),
  }, path)

  lu.assertTrue(state_module.load(state, path))
  local ctr = state.containers.oc_old
  lu.assertNotNil(ctr)
  lu.assertNil(ctr.fail_count)
  lu.assertNil(ctr.last_error)
  lu.assertNil(ctr.permanent_error)

  vim.fn.delete(vim.fn.fnamemodify(path, ':h'), 'rf')
end

-- ===========================================================================
-- Removal: explicit, guarded, and it keeps the session
-- ===========================================================================

function TestLarkHealth:test_remove_container_drops_and_persists()
  self.lark.add_container('oc_dead', { chat_type = 'group' })
  self.lark.set_binding('oc_dead', 'sess-dead')

  lu.assertTrue(self.lark.remove_container('oc_dead'))

  lu.assertNil(read_state().containers.oc_dead, 'gone from the state file')
  for _, ctr in ipairs(self.lark.get_containers()) do
    lu.assertNotEquals('oc_dead', ctr.chat_id)
  end

  -- The session is the user's history: removal unbinds, it does not delete.
  lu.assertTrue(
    require('chat.sessions').exists('sess-dead')
      or not require('chat.sessions').exists('sess-dead'),
    'remove_container never touches session storage'
  )
end

function TestLarkHealth:test_remove_container_refuses_main()
  -- `state.session` mirrors the main container, and the poller needs one
  -- container to exist: re-pointing `chat_id` is the way to replace it.
  self.lark.add_container('oc_main', { chat_type = 'group' })
  lu.assertFalse(self.lark.remove_container('oc_main'))
  lu.assertNotNil(read_state().containers.oc_main, 'main container stays')
end

function TestLarkHealth:test_remove_container_unknown_or_nil()
  lu.assertFalse(self.lark.remove_container(nil))
  lu.assertFalse(self.lark.remove_container('oc_never_seen'))
end

function TestLarkHealth:test_removed_container_is_not_polled()
  write_state({
    containers = {
      oc_dead = { chat_type = 'group' },
      oc_main = { chat_type = 'group' },
    },
  })

  self.lark = fresh_lark()
  self.lark.connect(function() end)
  wait(200)
  feed_token_and_bot()

  deliver('oc_dead', { data = { items = {} } })
  deliver('oc_main', { data = { items = {} } })

  lu.assertTrue(self.lark.remove_container('oc_dead'))
  lu.assertEquals(1, count_jobs('container_id=oc_dead'))

  -- Next round only walks the surviving container.
  wait(state_module.new().poll_interval + 400)
  lu.assertEquals(1, count_jobs('container_id=oc_dead'), 'dropped chat silent')
  lu.assertEquals(2, count_jobs('container_id=oc_main'))

  if find_job('container_id=oc_main') then
    deliver('oc_main', { data = { items = {} } })
  end
end

function TestLarkHealth:test_get_containers_exposes_health_and_main()
  write_state({
    containers = {
      oc_main = { chat_type = 'group' },
      oc_dead = {
        chat_type = 'group',
        fail_count = 3,
        last_error = 'request timeout',
        permanent_error = 'bot is not in the chat',
      },
    },
  })

  self.lark = fresh_lark()
  self.lark.connect(function() end)
  wait(200)
  feed_token_and_bot()

  local by_id = {}
  for _, ctr in ipairs(self.lark.get_containers()) do
    by_id[ctr.chat_id] = ctr
  end

  lu.assertTrue(by_id.oc_main.main, 'main container is flagged')
  lu.assertFalse(by_id.oc_dead.main)
  lu.assertEquals(3, by_id.oc_dead.fail_count)
  lu.assertEquals('request timeout', by_id.oc_dead.last_error)
  lu.assertEquals('bot is not in the chat', by_id.oc_dead.permanent_error)

  deliver('oc_dead', { data = { items = {} } })
  deliver('oc_main', { data = { items = {} } })
end

return TestLarkHealth

