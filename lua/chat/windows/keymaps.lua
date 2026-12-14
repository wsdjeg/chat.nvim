local M = {}

-- Setup keymaps for result buffer
function M.setup_result_keymaps(buf, opts)
  local close_fn = opts.close_fn
  local focus_prompt_fn = opts.focus_prompt_fn
  local delete_message_fn = opts.delete_message_fn
  local load_more_fn = opts.load_more_fn

  vim.api.nvim_buf_set_keymap(buf, 'n', 'q', '', {
    callback = close_fn,
    silent = true,
  })

  vim.api.nvim_buf_set_keymap(buf, 'n', '<C-o>', '<Nop>', {})

  -- Delete message at cursor position
  if delete_message_fn then
    vim.api.nvim_buf_set_keymap(buf, 'n', 'dd', '', {
      callback = delete_message_fn,
      silent = true,
    })
  end

  -- Load one more page of older messages. The callback itself checks that the
  -- cursor is on the hint line, so <Enter> anywhere else stays a no-op instead
  -- of scrolling content out from under the reader.
  if load_more_fn then
    vim.api.nvim_buf_set_keymap(buf, 'n', '<Enter>', '', {
      callback = load_more_fn,
      silent = true,
    })
  end

  -- Picker keymaps (if available)
  if vim.fn.exists(':Picker') == 2 then
    vim.api.nvim_buf_set_keymap(
      buf,
      'n',
      '<leader>fr',
      '<cmd>Picker chat<Cr>',
      { noremap = true, silent = true }
    )
  end

  vim.api.nvim_buf_set_keymap(buf, 'n', '<Tab>', '', {
    callback = focus_prompt_fn,
  })
end

-- Setup keymaps for prompt buffer
function M.setup_prompt_keymaps(buf, opts)
  local close_fn = opts.close_fn
  local focus_result_fn = opts.focus_result_fn
  local cancel_progress_fn = opts.cancel_progress_fn
  local send_message_fn = opts.send_message_fn
  local retry_message_fn = opts.retry_message_fn
  local rename_title_fn = opts.rename_title_fn
  local scroll_to_bottom_fn = opts.scroll_to_bottom_fn

  -- Disable <C-o> in prompt buffer
  vim.api.nvim_buf_set_keymap(buf, 'n', '<C-o>', '<Nop>', {})

  -- Picker keymaps (if available)
  if vim.fn.exists(':Picker') == 2 then
    vim.api.nvim_buf_set_keymap(
      buf,
      'n',
      '<leader>fr',
      '<cmd>Picker chat<Cr>',
      { noremap = true, silent = true }
    )
    vim.api.nvim_buf_set_keymap(
      buf,
      'n',
      '<leader>fp',
      '<cmd>Picker chat_provider<Cr>',
      { noremap = true, silent = true }
    )
    vim.api.nvim_buf_set_keymap(
      buf,
      'n',
      '<leader>fm',
      '<cmd>Picker chat_model<Cr>',
      { noremap = true, silent = true }
    )
    -- Deleted sessions: /trash lists them, this restores or purges one.
    vim.api.nvim_buf_set_keymap(
      buf,
      'n',
      '<leader>fx',
      '<cmd>Picker chat_trash<Cr>',
      { noremap = true, silent = true }
    )
  end

  -- New session
  vim.api.nvim_buf_set_keymap(
    buf,
    'n',
    '<C-n>',
    '<cmd>Chat new<Cr>',
    { silent = true }
  )

  -- Delete session
  vim.api.nvim_buf_set_keymap(
    buf,
    'n',
    '<C-d>',
    '<cmd>Chat delete<Cr>',
    { silent = true }
  )

  -- Send message (Enter)
  vim.api.nvim_buf_set_keymap(buf, 'n', '<Enter>', '', {
    callback = send_message_fn,
    silent = true,
  })

  -- Close window
  vim.api.nvim_buf_set_keymap(buf, 'n', 'q', '', {
    callback = close_fn,
    silent = true,
  })

  -- Switch focus to result window
  vim.api.nvim_buf_set_keymap(buf, 'n', '<Tab>', '', {
    callback = focus_result_fn,
  })

  -- Cancel current request
  vim.api.nvim_buf_set_keymap(buf, 'n', '<C-c>', '', {
    callback = cancel_progress_fn,
  })

  -- Navigate sessions
  vim.api.nvim_buf_set_keymap(
    buf,
    'n',
    '<M-h>',
    '<cmd>Chat prev<Cr>',
    { silent = true }
  )
  vim.api.nvim_buf_set_keymap(
    buf,
    'n',
    '<M-l>',
    '<cmd>Chat next<Cr>',
    { silent = true }
  )

  -- Retry last message
  vim.api.nvim_buf_set_keymap(buf, 'n', 'r', '', {
    callback = retry_message_fn,
  })

  -- Jump the result window cursor to its last line without leaving the input
  -- window, so a long response can be read from the bottom after replying.
  if scroll_to_bottom_fn then
    vim.api.nvim_buf_set_keymap(buf, 'n', '<M-b>', '', {
      callback = scroll_to_bottom_fn,
      silent = true,
    })
  end

  -- Rename session title
  if rename_title_fn then
    vim.api.nvim_buf_set_keymap(buf, 'n', '<M-t>', '', {
      callback = rename_title_fn,
      silent = true,
    })
  end
end

return M

