-- lua/picker/sources/chat_container.lua
-- One row per platform chat (container): what it is, which session it talks in,
-- and whether polling it still works.
--
-- The three container-aware platforms (lark, discord, telegram) all expose
-- `get_containers()`; lark additionally exposes `remove_container()`. The
-- source only *asks* the integration, so a platform that cannot drop a
-- container simply refuses the key instead of reaching into its state.
local M = {}

local log = require('chat.log')
local sessions = require('chat.sessions')
local formatter = require('chat.formatter')

local previewer = require('picker.previewer.buffer')

--- Readable name of a container.
---
--- Discord and Telegram learn a human title; Lark has none, so the `oc_...` id
--- is shown as-is (it is what `:Chat bridge lark <chat_id>` needs). A p2p chat
--- is identified by the peer, which is the only identity that matters there.
--- @param ctr table
--- @return string
local function container_label(ctr)
  if ctr.chat_type == 'p2p' and ctr.peer then
    return tostring(ctr.peer)
  end
  return tostring(ctr.name or ctr.title or ctr.peer or ctr.chat_id or '?')
end

--- Health suffix of a container, and the highlight group to paint it with.
---
--- Healthy containers get no suffix: the list stays quiet, and anything that
--- shows a marker is worth reading.
--- @param ctr table
--- @return string|nil text
--- @return string|nil highlight
local function health_text(ctr)
  if ctr.permanent_error then
    return 'FAILED · ' .. tostring(ctr.permanent_error), 'ErrorMsg'
  end
  if (ctr.fail_count or 0) > 0 then
    local retry = ''
    if ctr.next_retry_at then
      local secs = math.floor((ctr.next_retry_at - os.time() * 1000) / 1000)
      if secs > 0 then
        retry = string.format(' · retry in %ds', secs)
      end
    end
    return string.format('failing ×%d%s', ctr.fail_count, retry),
      'DiagnosticWarn'
  end
  return nil, nil
end

--- Build the display line plus its highlight ranges.
---
--- Offsets are computed while appending instead of hard-coded: platform names,
--- chat ids and error texts all have different lengths, and a fixed offset
--- would paint the wrong columns for every one of them.
--- @param platform string
--- @param ctr table
--- @return string str
--- @return table[] highlight
local function render(platform, ctr)
  local text = ''
  local hl = {}

  --- Append one chunk, optionally highlighting it.
  ---
  --- Highlight ranges are `{start, end, group}` with `end` **exclusive**, which
  --- is what picker.nvim passes to `nvim_buf_add_highlight`. `#text` after the
  --- append is therefore the correct end, and `#text - 1` would leave the last
  --- character of every chunk unpainted.
  --- @param chunk string
  --- @param group string|nil
  local function add(chunk, group)
    if chunk == '' then
      return
    end
    local start = #text
    text = text .. chunk
    if group then
      table.insert(hl, { start, #text, group })
    end
  end

  add('[', 'Comment')
  add(platform, 'String')
  add('] [', 'Comment')
  add(ctr.chat_type == 'p2p' and 'p2p' or 'group', 'Identifier')
  add('] ', 'Comment')
  add(container_label(ctr), 'Normal')
  if ctr.main then
    add(' · main', 'Comment')
  end

  local health, group = health_text(ctr)
  if health then
    add('  ' .. health, group)
  end

  return text, hl
end

--- Every container of every platform that publishes them.
function M.get()
  local items = {}
  local integrations = require('chat.integrations')

  for _, platform in ipairs(integrations.list_platforms()) do
    local integration = integrations.platform(platform)
    if integration and type(integration.get_containers) == 'function' then
      -- A platform that fails here must not take the whole list down: the
      -- other platforms still have containers worth showing.
      local ok, containers = pcall(integration.get_containers)
      if not ok then
        log.debug('[picker] get_containers failed for ' .. platform)
      elseif type(containers) == 'table' then
        for _, ctr in ipairs(containers) do
          if type(ctr) == 'table' and ctr.chat_id then
            local str, highlight = render(platform, ctr)
            table.insert(items, {
              str = str,
              -- `value` stays the chat id so a default action or a future
              -- key can address the container without unpacking `entry`.
              value = ctr.chat_id,
              platform = platform,
              entry = ctr,
              highlight = highlight,
            })
          end
        end
      end
    end
  end

  return items
end

--- Drop one container.
---
--- Shared by `actions()` (picker closes afterwards) and `redraw_actions()`
--- (picker stays open and rebuilds the list), so cleaning up several dead
--- chats does not need the source reopened.
--- @param entry table|nil Picker entry
--- @return boolean dropped true when the container is gone
local function drop(entry)
  -- `redraw_actions()` also runs when the filtered list is empty, and then it
  -- calls the action with no argument at all.
  if not entry or not entry.value or not entry.platform then
    return false
  end

  local integrations = require('chat.integrations')
  local integration = integrations.platform(entry.platform)
  if not integration or type(integration.remove_container) ~= 'function' then
    log.notify(
      'Cannot drop a container on ' .. tostring(entry.platform) .. ' (yet)',
      'WarningMsg'
    )
    return false
  end

  -- The integration decides what may be dropped (lark refuses the main
  -- container, which the platform-level session mirrors) and writes the state
  -- file itself; this key only forwards the intent.
  if not integration.remove_container(entry.value) then
    log.notify(
      string.format(
        'Not dropped: %s %s',
        entry.platform,
        tostring(entry.value)
      ),
      'WarningMsg'
    )
    return false
  end

  log.notify(string.format('Dropped %s %s', entry.platform, entry.value))
  return true
end

function M.actions()
  return {
    ['<C-d>'] = drop,
  }
end

--- Keys that keep the picker open and refresh the list afterwards.
---
--- picker.nvim >= 1.7.0 binds these *instead* of the matching `actions()`
--- entry, so dropping one dead chat no longer closes the picker. Older versions
--- ignore this table and keep the closing mapping, which is why <C-d> is
--- registered in both.
function M.redraw_actions()
  return {
    ['<C-d>'] = drop,
  }
end

function M.default_action(item)
  local session = item.entry and item.entry.session
  if session and sessions.exists(session) then
    require('chat').open({ session = session })
    return
  end
  log.notify('No session bound to this container', 'WarningMsg')
end

M.preview_win = true

function M.preview(item, win, buf)
  local ctr = item.entry or {}
  local session = ctr.session
  local lines

  if session and sessions.exists(session) then
    -- Newest page only: the preview buffer is rebuilt on every cursor move, and
    -- it has no paging keys of its own.
    lines = formatter.generate_preview(sessions.get_messages(session), session)
  else
    lines = {
      '## Container',
      '',
      string.format('- platform: `%s`', tostring(item.platform)),
      string.format('- chat_id: `%s`', tostring(ctr.chat_id)),
      string.format('- type: `%s`', tostring(ctr.chat_type or 'group')),
      string.format('- session: %s', session and ('`' .. session .. '`') or 'none'),
    }
  end

  previewer.buflines = lines
  previewer.filetype = 'markdown'
  previewer.preview(1, win, buf, true)
end

return M

