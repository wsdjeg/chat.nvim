-- test/lark_user_auth_spec.lua
-- Covers lua/chat/integrations/lark/user_auth.lua: the OAuth exchange,
-- refresh-token renewal, persistence across restarts, and the failure paths
-- that decide whether a tool call reports an error or hangs forever.
local lu = require('luaunit')
local job = require('job')
local config = require('chat.config')
local curl = require('chat.curl')
local log = require('chat.log')

local user_auth = require('chat.integrations.lark.user_auth')

local TOKEN_FRAGMENT = 'authen/v2/oauth/token'

--- Job whose command line contains `fragment`.
local function find_job(fragment)
  for id, j in pairs(job.jobs) do
    if table.concat(j.cmd, ' '):find(fragment, 1, true) then
      return j, id
    end
  end
end

--- A successful OAuth token response.
--- @param opts? table Field overrides
--- @return string JSON
local function token_json(opts)
  opts = opts or {}
  return vim.json.encode({
    code = 0,
    data = {
      access_token = opts.access_token or 'u-new',
      refresh_token = opts.refresh_token or 'r-new',
      expires_in = opts.expires_in or 7200,
      refresh_token_expires_in = opts.refresh_token_expires_in or 2592000,
      scope = opts.scope or 'bitable:app offline_access',
    },
  })
end

TestLarkUserAuth = {}

function TestLarkUserAuth:setUp()
  job.reset()
  job.intercept()
  user_auth.reset()

  -- Both pins decide how the URL reaches `vim.ui.open`; leaving them on
  -- detection would make the assertions depend on the CI runner's OS and
  -- Neovim version.
  user_auth._set_platform(nil)
  user_auth._set_ui_open_escapes(nil)

  -- Which opener exists is a property of the machine, not of the code:
  -- Termux has no `xdg-open`, and no desktop runner has `termux-open-url`.
  -- Pinning the lookup keeps every assertion true on all of them.
  self._executables = { ['xdg-open'] = 1, wslview = 1 }
  user_auth._set_executable(function(cmd)
    return self._executables[cmd] or 0
  end)

  self.storage_dir = vim.fn.tempname() .. '_lark_user_auth_test/'
  vim.fn.mkdir(self.storage_dir, 'p')
  config.setup({
    storage_dir = self.storage_dir,
    integrations = {
      lark = {
        app_id = 'cli_test_app',
        app_secret = 'secret_test',
      },
    },
  })

  self._orig_available = curl.is_available
  curl.is_available = function()
    return true
  end

  -- `open_browser` shells out to these; keep the originals so a failing
  -- assertion cannot leave a stub behind for the next test.
  self._orig_ui_open = vim.ui.open
  self._orig_jobstart = vim.fn.jobstart
  self._orig_notify = log.notify
end

function TestLarkUserAuth:tearDown()
  curl.is_available = self._orig_available
  vim.ui.open = self._orig_ui_open
  vim.fn.jobstart = self._orig_jobstart
  log.notify = self._orig_notify
  user_auth._set_platform(nil)
  user_auth._set_ui_open_escapes(nil)
  user_auth._set_executable(nil)
  job.reset()
  user_auth.reset()
  vim.fn.delete(self.storage_dir, 'rf')
end

--- Write a token file directly, as a previous session would have left it.
--- @param data table
local function write_token_file(data)
  local path = user_auth.state_path()
  vim.fn.mkdir(vim.fn.fnamemodify(path, ':h'), 'p')
  vim.fn.writefile({ vim.json.encode(data) }, path)
end

-- ─── cache ────────────────────────────────────────────────

function TestLarkUserAuth:test_cached_nil_when_cold()
  lu.assertNil(user_auth.cached())
end

function TestLarkUserAuth:test_set_tokens_seeds_cache()
  user_auth._set_tokens({ access_token = 'u-seeded', refresh_token = 'r-1' })
  lu.assertEquals(user_auth.cached(), 'u-seeded')
  lu.assertEquals(user_auth.refresh_token(), 'r-1')
end

function TestLarkUserAuth:test_expired_access_token_is_not_cached()
  -- A negative TTL pushes expires_at into the past: the access token is dead
  -- while the refresh token still makes the authorization reusable.
  user_auth._set_tokens({
    access_token = 'u-stale',
    refresh_token = 'r-1',
    expires_in = -1,
  })
  lu.assertNil(user_auth.cached())
  lu.assertEquals(user_auth.status().authorized, true)
  lu.assertEquals(user_auth.status().has_access_token, false)
end

function TestLarkUserAuth:test_reset_drops_authorization()
  user_auth._set_tokens({ access_token = 'u-1', refresh_token = 'r-1' })
  user_auth.reset()
  lu.assertNil(user_auth.cached())
  lu.assertNil(user_auth.refresh_token())
end

-- ─── persistence ──────────────────────────────────────────

function TestLarkUserAuth:test_load_reads_file()
  write_token_file({
    access_token = 'u-file',
    refresh_token = 'r-file',
    expires_at = os.time() + 3600,
    refresh_expires_at = os.time() + 86400,
    scope = 'bitable:app offline_access',
  })

  lu.assertEquals(user_auth.cached(), 'u-file')
  local st = user_auth.status()
  lu.assertTrue(st.authorized)
  lu.assertTrue(st.has_access_token)
  lu.assertNotNil(st.refresh_expires_in)
  lu.assertEquals(st.scope, 'bitable:app offline_access')
end

function TestLarkUserAuth:test_expired_file_token_is_not_cached()
  -- Absolute times on disk are what make this work: a TTL stored in the file
  -- would restart its clock at every launch and hand out a dead token.
  write_token_file({
    access_token = 'u-file',
    refresh_token = 'r-file',
    expires_at = os.time() - 10,
    refresh_expires_at = os.time() + 86400,
  })

  lu.assertNil(user_auth.cached())
  lu.assertTrue(user_auth.status().authorized)
end

function TestLarkUserAuth:test_corrupt_file_is_ignored()
  local path = user_auth.state_path()
  vim.fn.mkdir(vim.fn.fnamemodify(path, ':h'), 'p')
  vim.fn.writefile({ 'not json {{{' }, path)

  -- Reading a corrupt file must not raise: the next call simply has no token.
  lu.assertNil(user_auth.cached())
  lu.assertEquals(user_auth.status().authorized, false)
end

function TestLarkUserAuth:test_logout_removes_file()
  write_token_file({
    access_token = 'u-file',
    refresh_token = 'r-file',
    expires_at = os.time() + 3600,
  })
  lu.assertTrue(user_auth.logout())
  lu.assertEquals(vim.fn.filereadable(user_auth.state_path()), 0)
  lu.assertNil(user_auth.cached())
end

function TestLarkUserAuth:test_logout_without_file_is_false()
  lu.assertFalse(user_auth.logout())
end

-- ─── authorization URL ────────────────────────────────────

function TestLarkUserAuth:test_extract_code_accepts_bare_code()
  lu.assertEquals(user_auth.extract_code('abc-123'), 'abc-123')
  lu.assertEquals(user_auth.extract_code('  abc-123  '), 'abc-123')
end

function TestLarkUserAuth:test_extract_code_accepts_redirect_url()
  -- Users paste the whole redirect URL, not just the code.
  lu.assertEquals(
    user_auth.extract_code(
      'https://localhost/callback?code=abc-123&state=chat.nvim'
    ),
    'abc-123'
  )
  lu.assertNil(user_auth.extract_code(''))
  lu.assertNil(user_auth.extract_code(nil))
end

function TestLarkUserAuth:test_authorize_url_carries_oauth_params()
  local url = user_auth.authorize_url()
  lu.assertNotNil(url)
  lu.assertStrContains(url, 'client_id=cli_test_app')
  lu.assertStrContains(url, 'response_type=code')
  -- `offline_access` is what makes Feishu issue a refresh token, so it has to
  -- be part of the default scope.
  lu.assertStrContains(url, 'offline_access')
end

function TestLarkUserAuth:test_authorize_url_requires_app_id()
  user_auth.reset()
  config.config.integrations.lark.app_id = nil
  local url, err = user_auth.authorize_url()
  lu.assertNil(url)
  lu.assertStrContains(err, 'app_id')
end

-- ─── opening the consent page ─────────────────────────────

function TestLarkUserAuth:test_cmd_escape_doubles_caret_before_ampersand()
  -- `^` is cmd's own escape character, so it has to be doubled *first*.
  -- Escaping `&` before `^` would rewrite the caret that was just inserted
  -- and turn the separator into a literal `^` followed by a bare `&`.
  lu.assertEquals(user_auth._cmd_escape('a&b'), 'a^&b')
  lu.assertEquals(user_auth._cmd_escape('a^b'), 'a^^b')
  lu.assertEquals(user_auth._cmd_escape('a^&b'), 'a^^^&b')
  lu.assertEquals(user_auth._cmd_escape('plain'), 'plain')
end

function TestLarkUserAuth:test_ui_open_url_escapes_only_for_windows_012()
  local url = 'https://accounts.feishu.cn/x?client_id=a&response_type=code'

  -- 0.12 Windows hands the URL to `cmd.exe /c start`, which cuts it at the
  -- first `&`: the browser only got `?client_id=...` and the consent page was
  -- left without redirect_uri, scope and response_type.
  lu.assertEquals(
    user_auth._ui_open_url(url, 'win32', false),
    'https://accounts.feishu.cn/x?client_id=a^&response_type=code'
  )

  -- 0.13 escapes inside `vim.ui.open` itself; escaping twice yields `^^^&`,
  -- which cmd collapses to a literal `^` plus a bare `&` - the same truncation
  -- with a caret leaking into the query.
  lu.assertEquals(user_auth._ui_open_url(url, 'win32', true), url)

  -- `open`, `xdg-open` and `termux-open-url` receive argv directly, so a `^`
  -- would reach the browser instead of the shell.
  lu.assertEquals(user_auth._ui_open_url(url, 'mac', false), url)
  lu.assertEquals(user_auth._ui_open_url(url, 'unix', false), url)
  lu.assertEquals(user_auth._ui_open_url(url, 'android', false), url)
end

function TestLarkUserAuth:test_ui_open_url_leaves_quoted_urls_alone()
  -- libuv quotes an argv element containing whitespace or `"`, and cmd keeps
  -- `&` literal inside double quotes. Escaping there would inject a `^` into
  -- the address bar.
  local url = 'https://accounts.feishu.cn/x?q=a b&response_type=code'
  lu.assertEquals(user_auth._ui_open_url(url, 'win32', false), url)
end

function TestLarkUserAuth:test_browser_command_windows_never_goes_through_cmd()
  local url = user_auth.authorize_url()
  local cmd = user_auth._browser_command(url, 'win32')

  -- The URL has to be exactly one argv element. `cmd.exe /c start <url>` was
  -- the bug: cmd re-parses its arguments, an unquoted `&` ends the command,
  -- and the browser only received `?client_id=...` — every other parameter
  -- silently disappeared.
  lu.assertEquals(#cmd, 3)
  lu.assertEquals(cmd[3], url)

  local line = table.concat(cmd, ' ')
  lu.assertNil(line:find('cmd.exe', 1, true), 'no shell in front of the URL')
  lu.assertNil(line:find('start', 1, true), 'no `start` argument parsing')

  -- rundll32 runs no shell, so the URL must reach it unescaped: a `^` here
  -- would end up in the browser's address bar.
  lu.assertNil(cmd[3]:find('^', 1, true), 'no cmd escaping on the spawn path')

  -- The parameters that went missing must still be inside that single argv
  -- element, not split across several.
  lu.assertStrContains(cmd[3], 'client_id=cli_test_app')
  lu.assertStrContains(cmd[3], 'redirect_uri=')
  lu.assertStrContains(cmd[3], 'response_type=code')
end

function TestLarkUserAuth:test_browser_command_keeps_url_whole_on_mac_and_linux()
  local url = 'https://accounts.feishu.cn/open-apis/authen/v1/authorize'
    .. '?client_id=cli_x&redirect_uri=https%3A%2F%2Flocalhost%2Fcallback'
    .. '&response_type=code'

  lu.assertEquals(user_auth._browser_command(url, 'mac'), { 'open', url })
  lu.assertEquals(user_auth._browser_command(url, 'unix'), { 'xdg-open', url })

  -- `open` and `xdg-open` receive argv directly, so `&` is literal for them;
  -- a shell would need quoting here, which is why no string command is used.
  for _, platform in ipairs({ 'mac', 'unix' }) do
    local cmd = user_auth._browser_command(url, platform)
    lu.assertEquals(cmd[#cmd], url)
  end
end

function TestLarkUserAuth:test_browser_command_android_never_selected_xdg_open()
  local url = 'https://accounts.feishu.cn/x?client_id=a&response_type=code'
  self._executables = { ['termux-open-url'] = 1, am = 1 }

  local cmd, err = user_auth._browser_command(url, 'android')
  lu.assertNil(err)
  -- `termux-open-url` (termux-tools) is present in every Termux install; it is
  -- tried before the raw `am` intent form.
  lu.assertEquals(cmd, { 'termux-open-url', url })
  lu.assertNil(
    table.concat(cmd, ' '):find('xdg-open', 1, true),
    'xdg-open does not exist on Android'
  )
end

function TestLarkUserAuth:test_browser_command_android_falls_back_to_am()
  local url = 'https://accounts.feishu.cn/x?code=1'
  -- Plain Android has no termux-tools, but `/system/bin/am` can start the
  -- intent itself. The URL still has to be a single argv element.
  self._executables = { am = 1 }

  local cmd = user_auth._browser_command(url, 'android')
  lu.assertEquals(cmd[1], 'am')
  lu.assertEquals(cmd[#cmd], url, 'the URL stays one argv element')
  lu.assertStrContains(table.concat(cmd, ' '), 'android.intent.action.VIEW')
end

function TestLarkUserAuth:test_browser_command_unix_falls_back_to_wslview()
  local url = 'https://accounts.feishu.cn/x?code=1'
  -- WSL images often ship no `xdg-open`; `wslview` opens the Windows browser.
  self._executables = { wslview = 1 }

  lu.assertEquals(
    user_auth._browser_command(url, 'unix'),
    { 'wslview', url }
  )
end

function TestLarkUserAuth:test_browser_command_reports_missing_opener()
  local url = 'https://accounts.feishu.cn/x?code=1'
  self._executables = {}

  local cmd, err = user_auth._browser_command(url, 'android')
  lu.assertNil(cmd)
  lu.assertStrContains(err, 'termux-open-url')

  local cmd2, err2 = user_auth._browser_command(url, 'unix')
  lu.assertNil(cmd2)
  lu.assertStrContains(err2, 'xdg-open')
end

function TestLarkUserAuth:test_platform_detects_termux_through_prefix()
  if vim.fn.has('win32') == 1 or vim.fn.has('mac') == 1 then
    -- Those platforms short-circuit before the Android check.
    return
  end

  local original = vim.env.PREFIX
  -- Only Termux publishes `has('android')`; any other Android package - and a
  -- Linux runner - is identified by the PREFIX Termux exports.
  vim.env.PREFIX = '/data/data/com.termux/files/usr'
  local platform = user_auth._platform()
  vim.env.PREFIX = original

  lu.assertEquals(platform, 'android')
end

function TestLarkUserAuth:test_open_browser_escapes_for_cmd_on_windows_012()
  local url = 'https://accounts.feishu.cn/x?client_id=a&response_type=code'
  local opened

  user_auth._set_platform('win32')
  user_auth._set_ui_open_escapes(false)
  vim.ui.open = function(u)
    opened = u
    return { wait = function() end }
  end
  vim.fn.jobstart = function()
    error('fallback must not run when vim.ui.open handled the URL')
  end

  lu.assertTrue(user_auth.open_browser(url))
  lu.assertEquals(
    opened,
    'https://accounts.feishu.cn/x?client_id=a^&response_type=code',
    'the query has to survive cmd.exe on 0.12'
  )
end

function TestLarkUserAuth:test_open_browser_leaves_url_alone_where_no_shell_runs()
  local url = 'https://accounts.feishu.cn/x?client_id=a&response_type=code'

  for _, case in ipairs({
    { platform = 'mac', ui_escapes = false },
    { platform = 'unix', ui_escapes = false },
    -- 0.13+ escapes inside `vim.ui.open`; a second pass would corrupt it.
    { platform = 'win32', ui_escapes = true },
  }) do
    local opened
    user_auth._set_platform(case.platform)
    user_auth._set_ui_open_escapes(case.ui_escapes)
    vim.ui.open = function(u)
      opened = u
      return { wait = function() end }
    end

    lu.assertTrue(user_auth.open_browser(url))
    lu.assertEquals(
      opened,
      url,
      case.platform .. ' ui_escapes=' .. tostring(case.ui_escapes)
    )
  end
end

function TestLarkUserAuth:test_open_browser_falls_back_when_ui_open_returns_nil()
  local url = user_auth.authorize_url()
  local started

  user_auth._set_platform('win32')
  user_auth._set_ui_open_escapes(false)

  -- `vim.ui.open` signals failure by returning nil; it does not raise. A bare
  -- `pcall` therefore treated every failure as a success and kept the broken
  -- command path, which is what left the consent page without parameters.
  vim.ui.open = function()
    return nil, 'no handler found'
  end
  vim.fn.jobstart = function(cmd, opts)
    started = { cmd = cmd, opts = opts }
    return 1
  end

  lu.assertTrue(user_auth.open_browser(url))
  lu.assertNotNil(started, 'the fallback has to run when ui.open reported failure')
  -- rundll32 runs no shell, so the fallback must receive the raw URL: carrying
  -- the cmd-level `^` over would put it in the browser's address bar.
  lu.assertEquals(started.cmd[#started.cmd], url, 'the full URL, query intact')
  lu.assertNil(started.cmd[#started.cmd]:find('^', 1, true), 'unescaped fallback')
  lu.assertTrue(started.opts.detach, 'the browser must not block Neovim')
end

function TestLarkUserAuth:test_open_browser_falls_back_when_ui_open_raises()
  local url = 'https://accounts.feishu.cn/x?client_id=a&response_type=code'
  local started

  -- The platform has to be pinned: the fallback now resolves its opener on
  -- `$PATH`, and detection on a Termux CI box would pick `am` instead.
  user_auth._set_platform('unix')
  vim.ui.open = function()
    error('no handler')
  end
  vim.fn.jobstart = function(cmd)
    started = cmd
    return 1
  end

  lu.assertTrue(user_auth.open_browser(url))
  lu.assertNotNil(started)
  lu.assertEquals(started[#started], url)
end

function TestLarkUserAuth:test_open_browser_reports_no_opener_instead_of_spawning_it()
  local url = 'https://accounts.feishu.cn/x?client_id=a&response_type=code'

  -- The Termux case: `vim.ui.open` exists in every 0.10+ build and resolves to
  -- `xdg-open`, which was never installed. Asking whether the *function* is
  -- there therefore said nothing; the old fallback then spawned the same
  -- missing binary and `detach` hid the exit code 127.
  self._executables = {}
  user_auth._set_platform('android')
  vim.ui.open = function()
    return nil, 'no handler'
  end
  vim.fn.jobstart = function()
    error('a missing opener must not be spawned')
  end

  lu.assertFalse(
    user_auth.open_browser(url),
    'a failed launch has to surface as false, not as a detached job'
  )
end

function TestLarkUserAuth:test_open_browser_uses_android_opener_when_ui_open_fails()
  local url = 'https://accounts.feishu.cn/x?client_id=a&response_type=code'
  local started

  user_auth._set_platform('android')
  self._executables = { ['termux-open-url'] = 1 }
  vim.ui.open = function()
    return nil, 'no handler'
  end
  vim.fn.jobstart = function(cmd, opts)
    started = { cmd = cmd, opts = opts }
    return 1
  end

  lu.assertTrue(user_auth.open_browser(url))
  lu.assertEquals(started.cmd, { 'termux-open-url', url })
  lu.assertTrue(started.opts.detach, 'the browser must not block Neovim')
end

-- ─── exchange ─────────────────────────────────────────────

function TestLarkUserAuth:test_exchange_sends_secret_over_stdin()
  user_auth.exchange('code-1', {}, function() end)

  local j = find_job(TOKEN_FRAGMENT)
  lu.assertNotNil(j, 'token request started')

  -- The body carries client_secret: argv is readable by other users via ps,
  -- so it must travel over stdin instead. `string.find` returns nil (not
  -- false) when there is no match, hence assertNil.
  local cmd = table.concat(j.cmd, ' ')
  lu.assertNil(cmd:find('secret_test', 1, true), 'secret must not be in argv')

  local body = vim.json.decode(j.stdin[1])
  lu.assertEquals(body.grant_type, 'authorization_code')
  lu.assertEquals(body.code, 'code-1')
  lu.assertEquals(body.client_id, 'cli_test_app')
  lu.assertEquals(body.client_secret, 'secret_test')
end

function TestLarkUserAuth:test_exchange_stores_and_persists_tokens()
  local captured
  user_auth.exchange('code-1', {}, function(ok, err)
    captured = { ok = ok, err = err }
  end)

  local _, id = find_job(TOKEN_FRAGMENT)
  lu.assertNotNil(id)
  job.emit_stdout(id, { token_json() })
  job.emit_exit(id, 0)

  lu.assertTrue(captured.ok)
  lu.assertNil(captured.err)
  lu.assertEquals(user_auth.cached(), 'u-new')

  -- The authorization has to survive a restart: drop the in-memory state and
  -- let `cached()` read the file back.
  user_auth.reset()
  lu.assertEquals(user_auth.cached(), 'u-new')
end

function TestLarkUserAuth:test_exchange_reports_oauth_error()
  local captured
  user_auth.exchange('bad-code', {}, function(ok, err)
    captured = { ok = ok, err = err }
  end)

  local _, id = find_job(TOKEN_FRAGMENT)
  job.emit_stdout(id, {
    vim.json.encode({
      code = 20078,
      msg = 'code is invalid',
      error = { log_id = 'log-9' },
    }),
  })
  job.emit_exit(id, 0)

  lu.assertFalse(captured.ok)
  lu.assertStrContains(captured.err, '20078')
  lu.assertStrContains(captured.err, 'code is invalid')
  lu.assertStrContains(captured.err, 'log-9')
end

function TestLarkUserAuth:test_exchange_requires_credentials()
  config.config.integrations.lark.app_secret = nil
  local captured
  user_auth.exchange('code-1', {}, function(ok, err)
    captured = { ok = ok, err = err }
  end)
  lu.assertFalse(captured.ok)
  lu.assertStrContains(captured.err, 'app_secret')
  lu.assertNil(find_job(TOKEN_FRAGMENT), 'no request without credentials')
end

function TestLarkUserAuth:test_transport_failure_surfaces_stderr()
  local captured
  user_auth.exchange('code-1', {}, function(ok, err)
    captured = { ok = ok, err = err }
  end)

  local _, id = find_job(TOKEN_FRAGMENT)
  job.emit_stderr(id, { "curl: (6) Could not resolve host: open.feishu.cn" })
  job.emit_exit(id, 6)

  lu.assertFalse(captured.ok)
  lu.assertStrContains(captured.err, 'Could not resolve host')
end

-- ─── refresh ──────────────────────────────────────────────

function TestLarkUserAuth:test_refresh_without_authorization_hints_the_command()
  local captured
  user_auth.ensure(function(token, err)
    captured = { token = token, err = err }
  end)

  lu.assertNil(captured.token)
  -- The message names the command the user has to run; otherwise they are left
  -- guessing why identity="user" suddenly stopped working.
  lu.assertStrContains(captured.err, ':Chat lark auth')
  lu.assertNil(find_job(TOKEN_FRAGMENT), 'no request without a refresh token')
end

function TestLarkUserAuth:test_refresh_rotates_tokens()
  user_auth._set_tokens({
    access_token = 'u-stale',
    refresh_token = 'r-old',
    expires_in = -1,
  })

  local captured
  user_auth.ensure(function(token, err)
    captured = { token = token, err = err }
  end)

  local j, id = find_job(TOKEN_FRAGMENT)
  lu.assertNotNil(j, 'refresh request started')
  local body = vim.json.decode(j.stdin[1])
  lu.assertEquals(body.grant_type, 'refresh_token')
  lu.assertEquals(body.refresh_token, 'r-old')

  job.emit_stdout(id, { token_json({ access_token = 'u-fresh', refresh_token = 'r-new' }) })
  job.emit_exit(id, 0)

  lu.assertEquals(captured.token, 'u-fresh')
  lu.assertEquals(user_auth.refresh_token(), 'r-new')

  -- Feishu rotates the refresh token; a stale one would break the next renewal.
  user_auth.reset()
  lu.assertEquals(user_auth.refresh_token(), 'r-new')
end

function TestLarkUserAuth:test_refresh_single_flight()
  user_auth._set_tokens({
    access_token = 'u-stale',
    refresh_token = 'r-old',
    expires_in = -1,
  })

  local first, second = {}, {}
  user_auth.ensure(function(token, err)
    first = { token = token, err = err }
  end)
  -- The second caller arrives while the first refresh is still in flight.
  user_auth.ensure(function(token, err)
    second = { token = token, err = err }
  end)

  -- Exactly one request: Feishu invalidates the refresh token on use, so a
  -- second request would present an already spent one.
  local count = 0
  for _, j in pairs(job.jobs) do
    if table.concat(j.cmd, ' '):find(TOKEN_FRAGMENT, 1, true) then
      count = count + 1
    end
  end
  lu.assertEquals(count, 1, 'one refresh request for both callers')

  local _, id = find_job(TOKEN_FRAGMENT)
  job.emit_stdout(id, { token_json({ access_token = 'u-fresh' }) })
  job.emit_exit(id, 0)

  lu.assertEquals(first.token, 'u-fresh')
  lu.assertEquals(second.token, 'u-fresh', 'joined caller still gets the token')
end

function TestLarkUserAuth:test_refresh_invalid_grant_clears_state_and_notifies_all()
  write_token_file({
    access_token = 'u-stale',
    refresh_token = 'r-dead',
    expires_at = os.time() - 10,
    refresh_expires_at = os.time() + 86400,
  })

  local waiters = {}
  user_auth.ensure(function(token, err)
    waiters[1] = { token = token, err = err }
  end)
  user_auth.ensure(function(token, err)
    waiters[2] = { token = token, err = err }
  end)

  local _, id = find_job(TOKEN_FRAGMENT)
  job.emit_stdout(id, {
    vim.json.encode({
      error = 'invalid_grant',
      error_description = 'refresh token is invalid',
    }),
  })
  job.emit_exit(id, 0)

  -- Both callers have to hear about it: silently dropping the queued callback
  -- would leave the tool that triggered the refresh waiting forever.
  for i = 1, 2 do
    lu.assertNotNil(waiters[i], 'waiter ' .. i .. ' notified')
    lu.assertNil(waiters[i].token)
    lu.assertStrContains(waiters[i].err, 'invalid_grant')
  end

  -- A revoked refresh token is unusable: keeping it would make every later
  -- call retry a dead token instead of asking for a new authorization.
  lu.assertEquals(user_auth.status().authorized, false)
  lu.assertEquals(vim.fn.filereadable(user_auth.state_path()), 0)
end

function TestLarkUserAuth:test_refresh_expired_refresh_token_hints_reauth()
  write_token_file({
    access_token = 'u-stale',
    refresh_token = 'r-old',
    expires_at = os.time() - 10,
    refresh_expires_at = os.time() - 10,
  })

  local captured
  user_auth.ensure(function(token, err)
    captured = { token = token, err = err }
  end)

  lu.assertNil(captured.token)
  lu.assertStrContains(captured.err, ':Chat lark auth')
  -- Retrying cannot work, so no request may be fired.
  lu.assertNil(find_job(TOKEN_FRAGMENT))
end

function TestLarkUserAuth:test_refresh_requires_credentials()
  user_auth._set_tokens({
    access_token = 'u-stale',
    refresh_token = 'r-old',
    expires_in = -1,
  })
  config.config.integrations.lark.app_id = nil

  local captured
  user_auth.ensure(function(token, err)
    captured = { token = token, err = err }
  end)

  lu.assertNil(captured.token)
  lu.assertStrContains(captured.err, 'app_id or app_secret')
end

-- ─── login ────────────────────────────────────────────────

function TestLarkUserAuth:test_login_with_code_skips_the_prompt()
  local orig_input = vim.ui.input
  local prompted = false
  vim.ui.input = function(_, on_input)
    prompted = true
    if on_input then
      on_input(nil)
    end
  end

  local captured
  local started, err = user_auth.login({
    code = 'code-1',
    open = false,
    callback = function(ok, login_err)
      captured = { ok = ok, err = login_err }
    end,
  })

  vim.ui.input = orig_input

  lu.assertNil(err)
  lu.assertTrue(started)
  lu.assertFalse(prompted, 'a supplied code needs no prompt')

  local _, id = find_job(TOKEN_FRAGMENT)
  lu.assertNotNil(id)
  job.emit_stdout(id, { token_json() })
  job.emit_exit(id, 0)
  lu.assertTrue(captured.ok)
end

function TestLarkUserAuth:test_login_cancelled_prompt()
  local orig_input = vim.ui.input
  vim.ui.input = function(_, on_input)
    if on_input then
      on_input(nil)
    end
  end

  local captured
  local started = user_auth.login({
    open = false,
    callback = function(ok, err)
      captured = { ok = ok, err = err }
    end,
  })

  vim.ui.input = orig_input

  lu.assertTrue(started)
  lu.assertFalse(captured.ok)
  lu.assertStrContains(captured.err, 'cancelled')
end

function TestLarkUserAuth:test_login_without_credentials()
  config.config.integrations.lark.app_id = nil
  local started, err = user_auth.login({ open = false })
  lu.assertNil(started)
  lu.assertStrContains(err, 'app_id')
end

function TestLarkUserAuth:test_login_still_shows_the_url_without_a_browser()
  local url_shown

  -- A headless box (or a Termux without an opener) cannot launch a browser.
  -- The URL has to reach the user anyway: pasting it elsewhere is the whole
  -- fallback, so a failed `open_browser` must not abort the authorization.
  self._executables = {}
  user_auth._set_platform('android')
  vim.ui.open = function()
    return nil, 'no handler'
  end
  vim.fn.jobstart = function()
    error('no opener to start')
  end
  log.notify = function(msg)
    url_shown = msg
  end

  local orig_input = vim.ui.input
  local captured
  vim.ui.input = function(_, on_input)
    if on_input then
      on_input(nil)
    end
  end

  local started = user_auth.login({
    callback = function(ok, err)
      captured = { ok = ok, err = err }
    end,
  })

  vim.ui.input = orig_input

  lu.assertTrue(started)
  lu.assertStrContains(url_shown, 'https://accounts.feishu.cn')
  lu.assertStrContains(url_shown, 'client_id=cli_test_app')
  -- No opener means no exchange: the user cancelled instead.
  lu.assertStrContains(captured.err, 'cancelled')
end

function TestLarkUserAuth:test_status_reports_path()
  local st = user_auth.status()
  lu.assertEquals(st.path, self.storage_dir .. 'integration/lark_user.json')
end

return TestLarkUserAuth

