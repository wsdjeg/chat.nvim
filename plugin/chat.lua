vim.api.nvim_create_user_command('Chat', function(opt)
  local windows = require('chat.windows')
  local sessions = require('chat.sessions')

  if #opt.fargs > 0 and opt.fargs[1] == 'new' then
    require('chat').open({
      session = sessions.new(),
    })
  elseif #opt.fargs > 0 and opt.fargs[1] == 'prev' then
    require('chat').open({
      session = sessions.previous(),
    })
  elseif #opt.fargs > 0 and opt.fargs[1] == 'next' then
    require('chat').open({
      session = sessions.next(),
    })
  elseif #opt.fargs > 0 and opt.fargs[1] == 'delete' then
    require('chat').open({
      session = sessions.delete(),
    })
  elseif #opt.fargs > 0 and opt.fargs[1] == 'bridge' then
    local ims = require('chat.integrations')
    local log = require('chat.log')
    local platform = opt.fargs[2]
    -- Optional third argument: bind one conversation instead of the whole
    -- integration (`:Chat bridge lark oc_xxx`), which is how a group other than
    -- the configured `chat_id` is addressed without editing the config.
    local chat_id = opt.fargs[3]

    if not platform then
      log.notify(
        'Usage: :Chat bridge <platform> [chat_id]\nAvailable: '
          .. table.concat(ims.list_platforms(), ', '),
        'WarningMsg'
      )
      return
    end

    local session = windows.current_session()

    -- Per-chat binding first: it has its own contract (`false` unknown
    -- platform, `nil` nothing to bind) and leaves the platform level alone.
    if chat_id then
      if session == nil then
        log.notify('No active window session to bridge', 'WarningMsg')
        return
      end

      -- `:Chat unbridge` takes several platforms, so `bridge lark weixin` is a
      -- plausible reading of "bind both". Taken as a chat id it would bind a
      -- container that does not exist. Bind one platform per command instead,
      -- and say so rather than calling a platform name an invalid chat id.
      if ims.platform(chat_id) then
        log.notify(
          chat_id
            .. ' is a platform, not a chat id\n'
            .. 'Bind one platform per command: :Chat bridge '
            .. platform
            .. '\n                     :Chat bridge '
            .. chat_id,
          'WarningMsg'
        )
        return
      end

      local bound = ims.bind_chat(platform, chat_id, session)
      if bound == false then
        log.notify(
          'Unknown integration: '
            .. platform
            .. '\nAvailable: '
            .. table.concat(ims.list_platforms(), ', '),
          'WarningMsg'
        )
        return
      elseif bound == nil then
        -- Either the platform cannot address a single conversation, or the
        -- chat id was unusable. Both are reported instead of silently
        -- binding nothing.
        if ims.supports_chat(platform) then
          log.notify('Invalid chat id: ' .. tostring(chat_id), 'WarningMsg')
        else
          log.notify(
            platform
              .. ' cannot bind a single chat; use :Chat bridge '
              .. platform,
            'WarningMsg'
          )
        end
        return
      end

      log.notify('Bridged ' .. session .. ' to ' .. platform .. ' ' .. chat_id)
      require('chat.windows').redraw_title()
      return
    end

    -- Same contract as `PUT /session/:id/bridge`: false = unknown platform,
    -- nil = no session to bind. Reporting it here closes the gap where the
    -- command said nothing while the HTTP route returned 400.
    local result = ims.set_session(platform, session)
    if result == false then
      log.notify(
        'Unknown integration: '
          .. platform
          .. '\nAvailable: '
          .. table.concat(ims.list_platforms(), ', '),
        'WarningMsg'
      )
      return
    elseif result == nil then
      log.notify('No active window session to bridge', 'WarningMsg')
      return
    end

    log.notify('Bridged ' .. platform)
    require('chat.windows').redraw_title()
  elseif #opt.fargs > 0 and opt.fargs[1] == 'unbridge' then
    local ims = require('chat.integrations')
    if not windows.current_session() then
      require('chat.log').notify('No active window session to unbridge', 'WarningMsg')
      return
    end

    local targets = vim.list_slice(opt.fargs, 2)
    if #targets > 0 then
      local unbound = {}
      local not_found = {}
      local not_bound = {}

      for _, target in ipairs(targets) do
        local result = ims.unbridge(target)
        if result == true then
          table.insert(unbound, target)
        elseif result == false then
          table.insert(not_found, target)
        elseif result == nil then
          table.insert(not_bound, target)
        end
      end

      if #unbound > 0 then
        require('chat.log').notify('Unbridged: ' .. table.concat(unbound, ', '))
      end
      if #not_found > 0 then
        require('chat.log').notify('Unknown: ' .. table.concat(not_found, ', '), 'WarningMsg')
      end
      if #not_bound > 0 then
        require('chat.log').notify('Not bound to current session: ' .. table.concat(not_bound, ', '), 'WarningMsg')
      end
    else
      -- `false` means nothing was actually bound; reporting "Unbridged all"
      -- there would contradict the title bar that never showed a bridge.
      if ims.unbridge() then
        require('chat.log').notify('Unbridged all integrations from current session')
      else
        require('chat.log').notify('Nothing bound to current session', 'WarningMsg')
      end
    end
    require('chat.windows').redraw_title()
  elseif #opt.fargs > 0 and opt.fargs[1] == 'clear' then
    require('chat').open({
      redraw = sessions.clear(),
    })
  elseif #opt.fargs >= 2 and opt.fargs[1] == 'mcp' then
    local mcp = require('chat.mcp')
    local subcmd = opt.fargs[2]

    if subcmd == 'stop' then
      mcp.stop()
      require('chat.log').notify('MCP servers stopped')
    elseif subcmd == 'start' then
      mcp.connect()
      require('chat.log').notify('MCP servers starting')
    elseif subcmd == 'restart' then
      mcp.stop()
      vim.defer_fn(function()
        mcp.connect()
      end, 1000)
      require('chat.log').notify('MCP servers restarting')
    end
  elseif #opt.fargs > 0 and opt.fargs[1] == 'lark' then
    -- User-identity authorization for the Lark tools. The tools default to the
    -- app (tenant) token, which only reaches documents the bot was added to as
    -- a collaborator; a user token reaches the bases and sheets that belong to
    -- the authorizing person. The consent flow is inherently interactive, so
    -- it lives here rather than in a tool call.
    local user_auth = require('chat.integrations.lark.user_auth')
    local log = require('chat.log')
    local subcmd = opt.fargs[2]

    if subcmd == 'auth' then
      -- `:Chat lark auth <code|redirect-url>` skips the browser + prompt step,
      -- which is what a re-authorization from an already copied URL needs.
      local code = opt.fargs[3]
      local started, err = user_auth.login({
        code = code,
        callback = function(ok, cb_err)
          vim.schedule(function()
            if ok then
              log.notify('Lark user authorization stored')
            else
              log.notify(
                'Lark authorization failed: ' .. (cb_err or 'unknown'),
                'WarningMsg'
              )
            end
          end)
        end,
      })
      if not started then
        log.notify(
          'Lark authorization: ' .. (err or 'unknown'),
          'WarningMsg'
        )
      end
    elseif subcmd == 'status' then
      local info = user_auth.status()
      local lines = { 'Lark user authorization' }

      if info.authorized then
        lines[#lines + 1] = '  state: authorized'
        if info.has_access_token then
          lines[#lines + 1] = string.format(
            '  access token: valid (%d min left)',
            math.floor(info.expires_in / 60)
          )
        else
          -- Expected between sessions: the next authenticated call renews it
          -- with the refresh token instead of asking the user again.
          lines[#lines + 1] = '  access token: expired (renewed on next call)'
        end
        if info.refresh_expires_in then
          lines[#lines + 1] = string.format(
            '  refresh token: valid (%d days left)',
            math.floor(info.refresh_expires_in / 86400)
          )
        else
          lines[#lines + 1] = '  refresh token: present'
        end
        if info.scope then
          lines[#lines + 1] = '  scope: ' .. info.scope
        end
      else
        lines[#lines + 1] = '  state: not authorized'
        lines[#lines + 1] = '  run :Chat lark auth to authorize as yourself'
      end

      lines[#lines + 1] = '  file: ' .. info.path
      log.notify(table.concat(lines, '\n'))
    elseif subcmd == 'logout' then
      if user_auth.logout() then
        log.notify('Lark user authorization removed')
      else
        log.notify('No stored Lark user authorization', 'WarningMsg')
      end
    else
      log.notify('Usage: :Chat lark auth|status|logout', 'WarningMsg')
    end
  elseif #opt.fargs > 0 and opt.fargs[1] == 'weixin' then
    -- Personal WeChat sign-in. Login is a QR-code handshake that has to run
    -- inside the editor (the QR is drawn in a floating window), so it belongs
    -- in a user command rather than a tool call.
    local weixin = require('chat.integrations.weixin')
    local log = require('chat.log')
    local subcmd = opt.fargs[2]

    if subcmd == 'login' then
      -- The facade answers `(started, err)`; the outcome of an accepted
      -- attempt arrives later through the callback, which needs vim.schedule:
      -- it runs from a job callback and must not touch notify directly.
      local started, err = weixin.login(function(result, login_err)
        vim.schedule(function()
          if login_err then
            log.notify(
              'Weixin login failed: ' .. login_err,
              'WarningMsg'
            )
          elseif result then
            log.notify('Weixin logged in as ' .. (result.account_id or '?'))
          end
        end)
      end)
      if not started then
        log.notify('Weixin login: ' .. (err or 'unknown'), 'WarningMsg')
      end
    elseif subcmd == 'status' then
      log.notify(weixin.status())
    elseif subcmd == 'logout' then
      if weixin.logout() then
        log.notify('Weixin logged out, credentials cleared')
      else
        log.notify('Weixin was not logged in', 'WarningMsg')
      end
    else
      log.notify('Usage: :Chat weixin login|status|logout', 'WarningMsg')
    end
  elseif #opt.fargs > 0 and opt.fargs[1] == 'cd' then
    if #opt.fargs >= 2 then
      local dir = vim.fs.normalize(vim.fn.fnamemodify(opt.fargs[2], ':p'))
      if vim.fn.isdirectory(dir) == 1 then
        require('chat').open({
          cwd = dir,
        })
      else
        require('chat.log').notify(
          string.format('%s is not valid directory', dir)
        )
      end
    else
      require('chat.log').notify(':Chat cd <directory>')
    end
  elseif #opt.fargs > 0 and opt.fargs[1] == 'save' then
    -- Save current session to file
    local current_session = windows.current_session()
    if not current_session then
      require('chat.log').notify('No active session to save', 'WarningMsg')
      return
    end
    if #opt.fargs >= 2 then
      sessions.save_to_file(current_session, opt.fargs[2])
    else
      require('chat.log').notify(':Chat save <filepath>')
    end
  elseif #opt.fargs > 0 and opt.fargs[1] == 'load' then
    -- Load session from file or URL
    if #opt.fargs >= 2 then
      local source = opt.fargs[2]
      local session_id

      -- Only treat as URL if it starts with http:// or https://
      if source:match('^https?://') then
        session_id = sessions.load_from_url(source)
      else
        session_id = sessions.load_from_file(source)
      end

      if session_id then
        require('chat').open({
          session = session_id,
        })
      end
    else
      require('chat.log').notify(':Chat load <filepath|url>')
    end
  elseif #opt.fargs > 0 and opt.fargs[1] == 'share' then
    -- Share current session to pastebin
    local current_session = windows.current_session()
    if not current_session then
      require('chat.log').notify('No active session to share', 'WarningMsg')
      return
    end
    sessions.share(current_session)
  elseif #opt.fargs > 0 and opt.fargs[1] == 'preview' then
    local current_session = require('chat.windows').current_session()
    if not current_session then
      require('chat.log').notify('No active session', 'WarningMsg')
      return
    end

    local config = require('chat.config')
    local url = string.format(
      'http://%s:%d/session?id=%s',
      config.config.http.host,
      config.config.http.port,
      current_session
    )

    -- Open in browser
    if vim.fn.has('win32') == 1 then
      vim.fn.system('start "" "' .. url .. '"')
    elseif vim.fn.has('mac') == 1 then
      vim.fn.system('open "' .. url .. '"')
    else
      vim.fn.system('xdg-open "' .. url .. '"')
    end

    require('chat.log').notify('Opening preview: ' .. url)
  else
    require('chat').open()
  end
end, {
  nargs = '*',
  complete = function(arglead, cmdline, pos)
    local pre_cursor = string.sub(cmdline, 1, pos)

    -- File path completion for save/load
    if pre_cursor:match('^Chat save ') then
      local path_arg = pre_cursor:match('^Chat save%s+(.*)$')
      return vim.fn.getcompletion(path_arg or '', 'file')
    end

    if pre_cursor:match('^Chat load ') then
      local path_arg = pre_cursor:match('^Chat load%s+(.*)$')
      return vim.fn.getcompletion(path_arg or '', 'file')
    end

    if pre_cursor:match('^Chat bridge ') then
      local rest = pre_cursor:match('^Chat bridge%s+(.*)$') or ''
      -- Split on spaces: `lark` / `lark oc_` / `lark oc_abc`.
      local parts = vim.split(rest, '%s', { trimempty = false })
      if #parts >= 2 then
        -- A platform is already given: complete the chat ids it knows about.
        -- Lazy and guarded: completion must never fail because a platform
        -- module or its state is not ready.
        local ok, ids = pcall(function()
          local integration = require('chat.integrations').platform(parts[1])
          if not integration or not integration.get_containers then
            return {}
          end
          local out = {}
          for _, ctr in ipairs(integration.get_containers() or {}) do
            if ctr.chat_id then
              table.insert(out, ctr.chat_id)
            end
          end
          return out
        end)
        if ok then
          return vim.tbl_filter(function(t)
            return vim.startswith(t, arglead)
          end, ids)
        end
        return {}
      end
      return vim.tbl_filter(
        function(t)
          return t ~= 'init' and vim.startswith(t, arglead)
        end,
        vim.tbl_map(
          function(t)
            return vim.fn.fnamemodify(t, ':t:r')
          end,
          vim.api.nvim_get_runtime_file('lua/chat/integrations/*.lua', true)
        )
      )
    end

    if pre_cursor:match('^Chat unbridge ') then
      return vim.tbl_filter(
        function(t)
          return t ~= 'init' and vim.startswith(t, arglead)
        end,
        vim.tbl_map(
          function(t)
            return vim.fn.fnamemodify(t, ':t:r')
          end,
          vim.api.nvim_get_runtime_file('lua/chat/integrations/*.lua', true)
        )
      )
    end

    if pre_cursor:match('^Chat cd ') then
      local path_arg = pre_cursor:match('^Chat cd%s+(.*)$')
      return vim.fn.getcompletion(path_arg or '', 'dir')
    end
    if pre_cursor:match('^Chat mcp ') then
      -- MCP Subcommand completion
      return vim.tbl_filter(function(t)
        return vim.startswith(t, arglead)
      end, {
        'stop',
        'start',
        'restart',
      })
    end

    if pre_cursor:match('^Chat lark ') then
      return vim.tbl_filter(function(t)
        return vim.startswith(t, arglead)
      end, {
        'auth',
        'status',
        'logout',
      })
    end

    if pre_cursor:match('^Chat weixin ') then
      return vim.tbl_filter(function(t)
        return vim.startswith(t, arglead)
      end, {
        'login',
        'status',
        'logout',
      })
    end

    -- Subcommand completion
    return vim.tbl_filter(function(t)
      return vim.startswith(t, arglead)
    end, {
      'new',
      'prev',
      'next',
      'delete',
      'cd',
      'clear',
      'save',
      'load',
      'share',
      'mcp',
      'lark',
      'weixin',
      'preview',
      'bridge',
      'unbridge',
    })
  end,
})

