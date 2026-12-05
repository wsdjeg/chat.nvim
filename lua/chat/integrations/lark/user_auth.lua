-- lua/chat/integrations/lark/user_auth.lua
-- User identity (user_access_token) for the Lark/Feishu Open API.
--
-- Until this module existed, every Lark tool spoke as the *app*
-- (tenant_access_token, see lark/auth.lua): the bot reads and writes only what
-- it was explicitly added to as a collaborator. A Bitable that belongs to a
-- person therefore answers 91403/1254302 even though the app holds the
-- `bitable:app` scope, because the bot was never invited to that base.
--
-- A user_access_token carries the permissions of the person who authorized the
-- app, so it reaches documents the bot is not a collaborator of. That is the
-- whole point of this module.
--
-- Obtaining one is an out-of-band OAuth step, not something a tool call can do:
-- the user opens the authorization URL, consents, and copies the `code` from
-- the redirect. `login()` drives that; `ensure()` hands the token to callers
-- and renews it with the stored refresh token once it expires, so an
-- authorization survives a restart instead of being repeated every two hours.
--
-- Two callback conventions, on purpose:
--   * `ensure()` / `refresh()` mirror auth.lua: `callback(token, err)`
--   * `login()` / `exchange()` describe an operation that either happened or
--     did not: `callback(ok, err)`
--
-- The token file lives next to the integration state
-- ({storage_dir}/integration/lark_user.json) and is written atomically: a
-- half-written token file would break authorization on the next start.
local M = {}

local config = require('chat.config')
local curl = require('chat.curl')
local job = require('job')
local log = require('chat.log')
local atomic = require('chat.memory.atomic')
local auth = require('chat.integrations.lark.auth')

local TOKEN_URL = 'https://open.feishu.cn/open-apis/authen/v2/oauth/token'

-- OAuth 2.0 style consent endpoint (client_id / response_type=code). Apps whose
-- tenant only exposes the legacy `authen/v1/index` page can override it through
-- `integrations.lark.user.authorize_url`.
local AUTHORIZE_URL =
  'https://accounts.feishu.cn/open-apis/authen/v1/authorize'

-- Feishu compares `redirect_uri` against the list registered in the app's
-- security settings (开发配置 -> 安全设置 -> 重定向 URL). This default is only a
-- placeholder: it has to be registered there, or the consent page answers
-- 20029 (redirect_uri 请求不合法).
local DEFAULT_REDIRECT_URI = 'https://localhost/callback'

-- `offline_access` is what makes Feishu issue a refresh token. Without it the
-- user has to authorize again every two hours.
local DEFAULT_SCOPE = 'bitable:app offline_access'

local NOT_AUTHORIZED = 'user_access_token is not available: '
  .. 'run `:Chat lark auth` to authorize Lark as yourself'

local state = {
  -- The file is read lazily and once: `load()` is called by every public
  -- entry point, so a missing file simply leaves the table empty.
  loaded = false,
  access_token = nil,
  refresh_token = nil,
  -- Absolute times (os.time()) rather than TTLs: the file outlives the
  -- process, so a duration stored on disk would restart the clock at every
  -- launch and hand out an already expired token.
  expires_at = 0,
  refresh_expires_at = 0,
  scope = nil,
}

-- Single in-flight refresh. A tool call and `:Chat lark status` can both find
-- the token expired at the same moment; running two refreshes would consume
-- the refresh token twice and Feishu rotates it on every use.
local refreshing = false
local waiters = {}

--- Token file path for the current `storage_dir`.
--- @return string
local function state_path()
  return config.config.storage_dir .. 'integration/lark_user.json'
end

--- Expose the path for status output and tests.
--- @return string
function M.state_path()
  return state_path()
end

--- OAuth-relevant settings from `integrations.lark`.
--- @return table|nil
local function settings()
  local lark = config.config.integrations and config.config.integrations.lark
  if not lark then
    return nil
  end
  local user = type(lark.user) == 'table' and lark.user or {}
  return {
    app_id = lark.app_id,
    app_secret = lark.app_secret,
    authorize_url = user.authorize_url or AUTHORIZE_URL,
    redirect_uri = user.redirect_uri or DEFAULT_REDIRECT_URI,
    scope = user.scope or DEFAULT_SCOPE,
  }
end

--- Read the token file into `state` (idempotent).
--- @return boolean true when a token file was read
function M.load()
  if state.loaded then
    return state.access_token ~= nil or state.refresh_token ~= nil
  end
  state.loaded = true

  local path = state_path()
  local file = io.open(path, 'r')
  if not file then
    return false
  end

  local content = file:read('*a')
  file:close()
  if not content or content == '' then
    return false
  end

  local ok, data = pcall(vim.json.decode, content)
  if not ok or type(data) ~= 'table' then
    -- A corrupt file must not abort every later call: report it and let the
    -- user re-authorize instead.
    log.error('[Lark] Ignoring unreadable user token file: ' .. path)
    return false
  end

  state.access_token = data.access_token
  state.refresh_token = data.refresh_token
  state.expires_at = tonumber(data.expires_at) or 0
  state.refresh_expires_at = tonumber(data.refresh_expires_at) or 0
  state.scope = data.scope
  return state.access_token ~= nil or state.refresh_token ~= nil
end

--- Persist `state` atomically.
--- @return boolean
local function save()
  local path = state_path()
  local data = {
    access_token = state.access_token,
    refresh_token = state.refresh_token,
    expires_at = state.expires_at,
    refresh_expires_at = state.refresh_expires_at,
    scope = state.scope,
  }

  local ok, encoded = pcall(vim.json.encode, data)
  if not ok then
    log.error('[Lark] Failed to encode user token state')
    return false
  end

  local dir = vim.fn.fnamemodify(path, ':h')
  if vim.fn.isdirectory(dir) == 0 then
    vim.fn.mkdir(dir, 'p')
  end

  if not atomic.atomic_write(path, encoded) then
    log.error('[Lark] Failed to save user token state: ' .. path)
    return false
  end
  return true
end

--- Drop in-memory state so the next `load()` re-reads the file.
function M.reset()
  state.loaded = false
  state.access_token = nil
  state.refresh_token = nil
  state.expires_at = 0
  state.refresh_expires_at = 0
  state.scope = nil
  refreshing = false
  waiters = {}
end

--- Valid cached access token, or nil.
--- @return string|nil
function M.cached()
  M.load()
  if state.access_token and os.time() < state.expires_at then
    return state.access_token
  end
  return nil
end

--- The stored refresh token, when there is one.
--- @return string|nil
function M.refresh_token()
  M.load()
  if type(state.refresh_token) == 'string' and state.refresh_token ~= '' then
    return state.refresh_token
  end
  return nil
end

--- Describe the authorization for `:Chat lark status`.
--- @return table
function M.status()
  M.load()
  local now = os.time()
  return {
    -- A refresh token is what survives a restart and makes the authorization
    -- reusable, so that is what "authorized" means here.
    authorized = M.refresh_token() ~= nil,
    has_access_token = state.access_token ~= nil and now < state.expires_at,
    -- 300s of lead time is already subtracted in `apply`, so a non-zero value
    -- means "still usable".
    expires_in = math.max(0, state.expires_at - now),
    refresh_expires_in = state.refresh_expires_at > 0
        and math.max(0, state.refresh_expires_at - now)
      or nil,
    scope = state.scope,
    path = state_path(),
  }
end

--- Forget the stored tokens without touching the in-flight refresh queue.
---
--- `logout()` cannot be used from inside the refresh callback: it calls
--- `reset()`, which drops `waiters`, so the callbacks queued behind the failing
--- refresh would never fire. The tool that triggered the refresh would hang
--- instead of reporting the error.
--- @return boolean true when a token file was removed
local function clear_tokens()
  state.access_token = nil
  state.refresh_token = nil
  state.expires_at = 0
  state.refresh_expires_at = 0
  state.scope = nil
  -- A stale `loaded = false` would send the next `load()` back to a file that
  -- no longer holds a token; the file is removed right below.
  state.loaded = true

  local path = state_path()
  if vim.fn.filereadable(path) == 1 then
    vim.fn.delete(path)
    return true
  end
  return false
end

--- Clear the stored authorization.
--- @return boolean true when a token file was removed
function M.logout()
  local removed = clear_tokens()
  M.reset()
  return removed
end

--- Seed the cache without a network round-trip (internal export for tests,
--- same convention as auth._set_token).
--- @param tokens table { access_token, refresh_token, expires_in, refresh_expires_in, scope }
function M._set_tokens(tokens)
  tokens = tokens or {}
  state.loaded = true
  state.access_token = tokens.access_token
  state.refresh_token = tokens.refresh_token
  state.expires_at = os.time() + (tokens.expires_in or 7200) - 300
  state.refresh_expires_at = tokens.refresh_expires_in
      and (os.time() + tokens.refresh_expires_in)
    or 0
  state.scope = tokens.scope
  refreshing = false
  waiters = {}
end

--- Build the authorization URL the user has to open.
--- @param opts? table { redirect_uri, scope, state }
--- @return string|nil url
--- @return string|nil err
function M.authorize_url(opts)
  opts = opts or {}
  local s = settings()
  if not s or not s.app_id then
    return nil, 'lark app_id is not configured'
  end

  local query = {
    'client_id=' .. vim.uri_encode(s.app_id),
    'redirect_uri=' .. vim.uri_encode(opts.redirect_uri or s.redirect_uri),
    'scope=' .. vim.uri_encode(opts.scope or s.scope),
    -- `state` is echoed back on the redirect; it only helps the user tell
    -- which consent page this was.
    'state=' .. vim.uri_encode(opts.state or 'chat.nvim'),
    'response_type=code',
  }
  return s.authorize_url .. '?' .. table.concat(query, '&')
end

--- Test-only pin for the host platform.
local platform_override = nil

--- Whether Neovim runs on Android, where the desktop openers do not exist.
---
--- Termux builds report the `android` feature; other Android packages do not,
--- so the `PREFIX` directory Termux exports is the second signal.
--- @return boolean
local function is_android()
  if vim.fn.has('android') == 1 then
    return true
  end
  local prefix = vim.env.PREFIX
  return type(prefix) == 'string' and prefix:find('com.termux', 1, true) ~= nil
end

--- Host platform, used to pick the browser command (internal export for
--- tests, so the assertions mean the same thing on every CI runner).
--- @return 'win32'|'mac'|'android'|'unix'
function M._platform()
  if platform_override then
    return platform_override
  end
  if vim.fn.has('win32') == 1 then
    return 'win32'
  elseif vim.fn.has('mac') == 1 then
    return 'mac'
  elseif is_android() then
    -- Checked before the `unix` fallback: Termux is a unix build with no
    -- `xdg-open`, which is exactly why it needs its own opener.
    return 'android'
  end
  return 'unix'
end

--- Pin the platform for tests (nil restores detection).
--- @param platform? 'win32'|'mac'|'android'|'unix'
function M._set_platform(platform)
  platform_override = platform
end

--- Test-only pin for the executable lookup (nil restores `vim.fn.executable`).
local executable_override = nil

--- Whether `cmd` is installed and reachable on `$PATH`.
--- @param cmd string
--- @return integer 1 when found, 0 otherwise
local function is_executable(cmd)
  if executable_override then
    return executable_override(cmd)
  end
  return vim.fn.executable(cmd)
end

--- Pin the executable lookup for tests (nil restores detection).
--- @param lookup? fun(cmd: string): integer
function M._set_executable(lookup)
  executable_override = lookup
end

--- Test-only pin for `vim.ui.open`'s own escaping (nil restores detection).
local ui_escapes_override = nil

--- Whether the running `vim.ui.open` already escapes cmd metacharacters.
---
--- 0.12 hands the URL to `cmd.exe /c start` verbatim, so a query string is cut
--- at the first `&` unless the caller escapes it. master (0.13) added that
--- escaping inside `vim.ui.open` itself:
---
---     elseif open_cmd[1] == 'cmd.exe' and not path:find('[%s"]') then
---       path = path:gsub('([&|<>^%%!])', '^%1')
---
--- Escaping twice is not harmless: `^&` becomes `^^^&`, cmd reads `^^` as one
--- literal `^` and `^&` as one literal `&`, so the browser receives
--- `client_id=cli_x^&response_type=code` - the caret leaks into the parameter
--- value. Hence the version check instead of an unconditional `gsub`.
--- @return boolean
function M._ui_open_escapes()
  if ui_escapes_override ~= nil then
    return ui_escapes_override
  end
  local v = vim.version()
  -- 0.13 is where the escaping landed; anything older needs ours.
  return v.major > 0 or v.minor >= 13
end

--- Pin `vim.ui.open`'s escaping for tests (nil restores detection).
--- @param value? boolean
function M._set_ui_open_escapes(value)
  ui_escapes_override = value
end

--- Escape `url` for the command line cmd.exe parses (internal export for tests).
---
--- `^` is cmd's own escape character, so it has to be doubled *first*.
--- Escaping `&` before `^` would rewrite the caret that was just inserted
--- (`^&` -> `^^&`) and turn an escaped `&` into a literal `^` plus an escaped
--- `&`.
--- @param url string
--- @return string
function M._cmd_escape(url)
  if type(url) ~= 'string' then
    return url
  end
  return (url:gsub('%^', '^^'):gsub('&', '^&'))
end

--- The URL to hand to `vim.ui.open`, escaped only when that is needed
--- (internal export for tests).
--- @param url string
--- @param platform 'win32'|'mac'|'android'|'unix'
--- @param ui_escapes boolean Whether `vim.ui.open` escapes on its own
--- @return string
function M._ui_open_url(url, platform, ui_escapes)
  if type(url) ~= 'string' then
    return url
  end
  -- `open`, `xdg-open` and `termux-open-url` receive argv directly: a `^` would
  -- reach the browser instead of the shell, and corrupt the URL.
  if platform ~= 'win32' then
    return url
  end
  -- A newer Neovim escapes inside `vim.ui.open`; see `_ui_open_escapes()`.
  if ui_escapes then
    return url
  end
  -- libuv quotes an argv element that contains whitespace or `"`, and cmd
  -- treats `&` inside double quotes literally. Escaping there would inject a
  -- literal `^` into the URL, so leave such paths alone.
  if url:find('[%s"]') then
    return url
  end
  return M._cmd_escape(url)
end

--- Openers to try on Android (internal export for tests).
---
--- `termux-open-url` ships with `termux-tools`, which every Termux install has;
--- plain Android has no such helper, but `/system/bin/am` can start the intent
--- itself.
--- @param url string
--- @return table[] { { cmd, argv-tail }, ... }
local function android_openers(url)
  return {
    { 'termux-open-url', { url } },
    { 'am', { 'start', '-a', 'android.intent.action.VIEW', '-d', url } },
  }
end

--- Openers to try on Linux and WSL (internal export for tests).
--- @param url string
--- @return table[] { { cmd, argv-tail }, ... }
local function unix_openers(url)
  return {
    { 'xdg-open', { url } },
    { 'wslview', { url } },
  }
end

--- Spawn command for opening `url`, per platform (internal export for tests).
---
--- The URL MUST travel as a single argv element. Anything that re-parses a
--- command line treats `&` as a command separator and cuts the URL at the
--- first query parameter, which drops `redirect_uri`, `scope` and
--- `response_type` and leaves the consent page with nothing to work with.
---
--- The opener is chosen by looking it up on `$PATH`, not by asking whether
--- `vim.ui.open` exists: that function is present in every Neovim 0.10+ build,
--- Termux included, where it resolves to an `xdg-open` that was never
--- installed. Selecting a command that is known to be missing is what made
--- `:Chat lark auth` silently open nothing on Android.
--- @param url string
--- @param platform? 'win32'|'mac'|'android'|'unix' Override for tests
--- @param executable? fun(cmd: string): integer Lookup override for tests
--- @return string[]|nil command
--- @return string|nil err
function M._browser_command(url, platform, executable)
  platform = platform or M._platform()
  executable = executable or is_executable

  if platform == 'win32' then
    -- `cmd.exe /c start <url>` is the trap: cmd re-parses its arguments and
    -- an unquoted `&` ends the command, so the browser received only
    -- `?client_id=...`. rundll32 gets the URL as one argv element and runs no
    -- shell at all, so `&`, `%` and `^` stay literal. No escaping here either:
    -- `_cmd_escape()` is for the shell path, and a literal `^` would show up
    -- in the browser's address bar.
    return { 'rundll32.exe', 'url.dll,FileProtocolHandler', url }
  elseif platform == 'mac' then
    return { 'open', url }
  end

  local candidates = platform == 'android' and android_openers(url)
    or unix_openers(url)
  for _, candidate in ipairs(candidates) do
    if executable(candidate[1]) == 1 then
      local cmd = { candidate[1] }
      vim.list_extend(cmd, candidate[2])
      return cmd
    end
  end

  if platform == 'android' then
    return nil, 'no Android opener found: install termux-tools '
      .. '(termux-open-url), or use a browser-extension hand-off'
  end
  return nil, 'no browser opener found: install xdg-open '
    .. '(package xdg-utils) or wslview on WSL'
end

--- Open a URL in the browser, best effort.
---
--- A `false` return is not an error: `login()` prints the URL either way, so
--- the user can copy it by hand on a headless box.
--- @param url string
--- @return boolean opened
function M.open_browser(url)
  -- `vim.ui.open` exists in every Neovim 0.10+ build, Termux included, so its
  -- *presence* says nothing about whether a browser can be launched; only its
  -- result does (`(nil, err)` when it finds no handler, never a raise). It
  -- runs first anyway because a plugin may have overridden it.
  --
  -- On Windows 0.12 the URL travels through cmd.exe, which cuts the query at
  -- the first `&`; `_ui_open_url()` escapes it there and leaves every other
  -- platform (and newer Neovim) untouched.
  if type(vim.ui.open) == 'function' then
    local ok, handle = pcall(
      vim.ui.open,
      M._ui_open_url(url, M._platform(), M._ui_open_escapes())
    )
    if ok and handle ~= nil then
      return true
    end
  end

  local cmd = M._browser_command(url)
  if not cmd then
    -- Starting a job for a missing binary only yields exit code 127 after the
    -- job is already detached, i.e. it reports success and opens nothing.
    -- Returning false here is what the caller can act on.
    return false
  end

  -- Detached: the browser must not keep Neovim's job list busy, and its exit
  -- code is irrelevant.
  return vim.fn.jobstart(cmd, { detach = true }) > 0
end

--- Turn an OAuth error response into a message.
--- @param res table Decoded response body
--- @return string|nil
local function oauth_error(res)
  -- OAuth 2.0 shape: { error = "invalid_grant",
  -- error_description = "..." }
  if type(res.error) == 'string' and res.error ~= '' then
    local msg = res.error
    if
      type(res.error_description) == 'string'
      and res.error_description ~= ''
    then
      msg = msg .. ': ' .. res.error_description
    end
    return msg
  end

  -- Feishu envelope: { code = 20001, msg = "...", error = { log_id = ... } }
  if res.code and res.code ~= 0 then
    local log_id = type(res.error) == 'table' and res.error.log_id or '-'
    return string.format(
      'Feishu API error %s: %s (log_id: %s)',
      tostring(res.code),
      res.msg or 'unknown',
      log_id or '-'
    )
  end

  return nil
end

--- POST to the OAuth token endpoint.
---
--- The body carries `client_secret`, so it travels over stdin: argv is visible
--- to other users through `ps`, and a leaked secret is worse than a leaked
--- token.
--- @param body table JSON body
--- @param callback fun(fields: table|nil, err: string|nil)
--- @return integer|nil jobid
local function post_token(body, callback)
  if not curl.is_available() then
    callback(
      nil,
      'curl is not installed or not in PATH. Please install curl first.'
    )
    return nil
  end

  local cmd = curl.build_request({
    url = TOKEN_URL,
    method = 'POST',
    headers = {
      'Content-Type: application/json',
    },
    stdin_body = true,
    -- Keep curl's transport diagnostics on stderr instead of silencing them.
    show_error = true,
  })

  local stdout = {}
  local stderr = {}
  local done = false

  local function finish(fields, err)
    if done then
      return
    end
    done = true
    callback(fields, err)
  end

  local jobid = job.start(cmd, {
    on_stdout = function(_, lines)
      vim.list_extend(stdout, lines)
    end,
    on_stderr = function(_, lines)
      vim.list_extend(stderr, lines)
    end,
    on_exit = function(_, code, signal)
      if signal ~= 0 then
        finish(
          nil,
          string.format('OAuth token request cancelled (signal: %d)', signal)
        )
        return
      end

      local raw = table.concat(stdout, '\n')
      local err_output = table.concat(stderr, '\n')

      local ok, res = pcall(vim.json.decode, raw)
      if not ok or type(res) ~= 'table' then
        local msg = 'Invalid JSON from the OAuth token endpoint'
        if code ~= 0 then
          msg = string.format('%s (curl exit code %d)', msg, code)
          local hint = curl.get_error_message(code)
          if hint then
            msg = msg .. ': ' .. hint
          end
        end
        local detail = err_output ~= '' and err_output or raw
        if detail ~= '' then
          msg = msg .. '\nResponse: ' .. detail:sub(1, 500)
        end
        finish(nil, msg)
        return
      end

      local err_msg = oauth_error(res)
      if err_msg then
        finish(nil, err_msg)
        return
      end

      local fields = type(res.data) == 'table' and res.data or res
      if
        type(fields.access_token) ~= 'string' or fields.access_token == ''
      then
        finish(
          nil,
          'OAuth response carries no access_token: ' .. raw:sub(1, 500)
        )
        return
      end

      finish(fields)
    end,
  })

  if not jobid or jobid <= 0 then
    finish(nil, 'failed to start the OAuth token request')
    return nil
  end

  job.send(jobid, vim.json.encode(body))
  job.send(jobid, nil)
  return jobid
end

--- Store a token response in memory and on disk.
--- @param fields table Token fields from the OAuth endpoint
--- @return string access token
local function apply(fields)
  state.access_token = fields.access_token
  -- Subtracting 300s mirrors auth.lua: a token that expires while the request
  -- is in flight would otherwise be handed out already dead.
  state.expires_at = os.time() + (tonumber(fields.expires_in) or 7200) - 300

  if
    type(fields.refresh_token) == 'string' and fields.refresh_token ~= ''
  then
    state.refresh_token = fields.refresh_token
    local refresh_in = tonumber(fields.refresh_token_expires_in)
    -- 0 means "unknown": `refresh()` then still tries, and a rejected refresh
    -- token clears the state. Guessing a lifetime here would either drop a
    -- usable token too early or keep a dead one around.
    state.refresh_expires_at = refresh_in and (os.time() + refresh_in) or 0
  end

  if type(fields.scope) == 'string' then
    state.scope = fields.scope
  end

  save()
  return state.access_token
end

--- Accept either a bare code or the whole redirect URL.
--- @param input string
--- @return string|nil code
function M.extract_code(input)
  if type(input) ~= 'string' then
    return nil
  end
  local text = vim.trim(input)
  if text == '' then
    return nil
  end
  -- Users paste the whole redirect URL; the code is its `code=` parameter.
  local code = text:match('code=([^&#%s]+)')
  if code and code ~= '' then
    return code
  end
  return text
end

--- Exchange an authorization code for a user token.
--- @param code string Authorization code from the redirect
--- @param opts? table { redirect_uri }
--- @param callback? fun(ok: boolean, err: string|nil)
--- @return integer|nil jobid
function M.exchange(code, opts, callback)
  opts = opts or {}
  callback = callback or function() end

  local s = settings()
  if not s or not s.app_id or not s.app_secret then
    callback(false, 'lark app_id or app_secret is not configured')
    return nil
  end

  local normalized = M.extract_code(code)
  if not normalized then
    callback(false, 'authorization code is empty')
    return nil
  end

  return post_token({
    grant_type = 'authorization_code',
    client_id = s.app_id,
    client_secret = s.app_secret,
    code = normalized,
    redirect_uri = opts.redirect_uri or s.redirect_uri,
  }, function(fields, err)
    if not fields then
      callback(false, err)
      return
    end
    apply(fields)
    callback(true, nil)
  end)
end

--- Renew the access token with the stored refresh token (single-flight).
---
--- A nil return is NOT a failure: when a refresh is already in flight the call
--- joins it and `callback` still fires. Callers that only care about the token
--- use `ensure()`.
--- @param callback? fun(token: string|nil, err: string|nil)
--- @return integer|nil jobid
function M.refresh(callback)
  callback = callback or function() end

  if refreshing then
    -- Join the in-flight refresh instead of spending the refresh token twice:
    -- Feishu rotates the refresh token on every use, so the second request
    -- would present an already invalidated one.
    waiters[#waiters + 1] = callback
    return nil
  end

  M.load()
  local refresh_token = M.refresh_token()
  if not refresh_token then
    callback(nil, NOT_AUTHORIZED)
    return nil
  end

  if
    state.refresh_expires_at > 0 and os.time() >= state.refresh_expires_at
  then
    -- Expired refresh token: retrying cannot work, and keeping it around would
    -- hide the real reason behind an "invalid_grant" from the server.
    M.logout()
    callback(nil, 'refresh token expired: run `:Chat lark auth` again')
    return nil
  end

  local s = settings()
  if not s or not s.app_id or not s.app_secret then
    callback(nil, 'lark app_id or app_secret is not configured')
    return nil
  end

  refreshing = true
  waiters[#waiters + 1] = callback

  local function flush(token, err)
    refreshing = false
    local queue = waiters
    waiters = {}
    for _, cb in ipairs(queue) do
      cb(token, err)
    end
  end

  -- `post_token` invokes its callback synchronously on its own failure paths
  -- (curl missing, job.start failing), and `flush` has already run there. A
  -- second flush here would only drain an empty queue, so it is not repeated.
  return post_token({
    grant_type = 'refresh_token',
    client_id = s.app_id,
    client_secret = s.app_secret,
    refresh_token = refresh_token,
  }, function(fields, err)
    if not fields then
      -- `invalid_grant` means the refresh token was revoked or already used;
      -- the stored token has to go, otherwise every later call retries a dead
      -- token instead of telling the user to re-authorize. `clear_tokens()` is
      -- used rather than `logout()`: the latter also drops `waiters`, and the
      -- callbacks queued behind this refresh would then never fire.
      if err and err:lower():find('invalid_grant', 1, true) then
        clear_tokens()
      end
      flush(nil, err)
      return
    end
    flush(apply(fields))
  end)
end

--- Usable user token, renewing it when the cache is cold.
--- @param callback fun(token: string|nil, err: string|nil)
function M.ensure(callback)
  local token = M.cached()
  if token then
    callback(token)
    return
  end
  M.refresh(callback)
end

---@class ChatLarkUserLoginOptions
---@field code? string Authorization code (or redirect URL) to exchange directly
---@field redirect_uri? string Override the configured redirect URI
---@field scope? string Override the configured scope
---@field open? boolean Open the consent page in the browser (default: true)
---@field callback? fun(ok: boolean, err: string|nil)

--- Authorize the app as the user, interactively.
--- @param opts? ChatLarkUserLoginOptions
--- @return boolean|nil started
--- @return string|nil err
function M.login(opts)
  opts = opts or {}
  local done = opts.callback or function() end

  local s = settings()
  if not s or not s.app_id or not s.app_secret then
    return nil, 'lark app_id or app_secret is not configured'
  end

  local function exchange(code)
    M.exchange(code, {
      redirect_uri = opts.redirect_uri,
    }, done)
  end

  if opts.code then
    exchange(M.extract_code(opts.code))
    return true
  end

  local url, err = M.authorize_url({
    redirect_uri = opts.redirect_uri,
    scope = opts.scope,
  })
  if not url then
    return nil, err
  end

  -- The notify below always carries the URL, so `open_browser` failing is not
  -- fatal: on a headless box (or a Termux without an opener) the user still
  -- gets something to copy.
  if opts.open ~= false then
    if not M.open_browser(url) then
      log.warn('[Lark] Could not open a browser automatically; open the URL '
        .. 'below by hand.')
    end
  end

  log.notify(
    'Lark authorization: open '
      .. url
      .. ' then paste the code from the redirected URL'
  )

  vim.ui.input({
    prompt = 'Lark authorization code (or the full redirect URL): ',
  }, function(input)
    if input == nil or input == '' then
      done(false, 'authorization cancelled')
      return
    end
    exchange(M.extract_code(input))
  end)

  return true
end

--- Tenant token, re-exported so callers can pick one module.
--- @param callback fun(token: string|nil, err: string|nil)
function M.ensure_tenant(callback)
  auth.ensure_token(callback)
end

return M

