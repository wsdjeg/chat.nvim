-- test/util_buf_set_lines_spec.lua
--
-- Regression coverage for util.buf_set_lines:
--   * the 'modifiable' toggle is always restored, even when the write fails
--   * a "Keyboard interrupt" raised by a buffer watcher (cmp-buffer wraps its
--     index_range in nvim_buf_call, whose try_leave re-throws a pending Ctrl-C)
--     must not escape into the caller's vim.schedule callback, because that
--     aborted the loop feeding the streamed response
--   * any other error is still reported, so real bugs stay visible

local lu = require('luaunit')
local util = require('chat.util')

TestUtilBufSetLines = {}

local function new_scratch_buf()
  local buf = vim.api.nvim_create_buf(false, false)
  vim.api.nvim_set_option_value('modifiable', false, { buf = buf })
  return buf
end

local function with_set_lines_stub(fn, callback)
  local original = vim.api.nvim_buf_set_lines
  vim.api.nvim_buf_set_lines = fn
  local ok, err = pcall(callback)
  vim.api.nvim_buf_set_lines = original
  if not ok then
    error(err, 0)
  end
end

function TestUtilBufSetLines:testWritesToNonModifiableBuffer()
  local buf = new_scratch_buf()
  lu.assertTrue(util.buf_set_lines(buf, 0, -1, { 'a', 'b' }))
  lu.assertEquals(
    { 'a', 'b' },
    vim.api.nvim_buf_get_lines(buf, 0, -1, false)
  )
end

function TestUtilBufSetLines:testRestoresModifiable()
  local buf = new_scratch_buf()
  util.buf_set_lines(buf, 0, -1, { 'x' })
  lu.assertFalse(
    vim.api.nvim_get_option_value('modifiable', { buf = buf })
  )
end

function TestUtilBufSetLines:testRestoresModifiableWhenModifiableWasTrue()
  local buf = vim.api.nvim_create_buf(false, false)
  vim.api.nvim_set_option_value('modifiable', true, { buf = buf })
  util.buf_set_lines(buf, 0, -1, { 'x' })
  lu.assertTrue(
    vim.api.nvim_get_option_value('modifiable', { buf = buf })
  )
end

function TestUtilBufSetLines:testInvalidBufferReturnsFalse()
  lu.assertFalse(util.buf_set_lines(-1, 0, -1, { 'a' }))
  local buf = new_scratch_buf()
  vim.api.nvim_buf_delete(buf, { force = true })
  lu.assertFalse(util.buf_set_lines(buf, 0, -1, { 'a' }))
end

function TestUtilBufSetLines:testKeyboardInterruptIsSwallowed()
  -- The write landed; only the exit path is interrupted by a buffer watcher.
  local buf = new_scratch_buf()
  local called = 0
  with_set_lines_stub(function()
    called = called + 1
    error('Keyboard interrupt')
  end, function()
    lu.assertTrue(util.buf_set_lines(buf, 0, -1, { 'x' }))
  end)
  lu.assertEquals(1, called, 'the write was attempted exactly once')
  lu.assertFalse(
    vim.api.nvim_get_option_value('modifiable', { buf = buf }),
    'modifiable is restored despite the interrupt'
  )
end

function TestUtilBufSetLines:testOtherErrorsPropagateAndStillRestore()
  local buf = new_scratch_buf()
  with_set_lines_stub(function()
    error('index out of bounds')
  end, function()
    lu.assertErrorMsgContains(
      'index out of bounds',
      util.buf_set_lines,
      buf,
      0,
      -1,
      { 'x' }
    )
  end)
  lu.assertFalse(
    vim.api.nvim_get_option_value('modifiable', { buf = buf }),
    'modifiable is restored before the error is re-raised'
  )
end

return TestUtilBufSetLines

