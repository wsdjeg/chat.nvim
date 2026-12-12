-- Coverage for lua/chat/tool_display.lua
local lu = require('luaunit')

local tool_display = require('chat.tool_display')

TestToolDisplay = {}

function TestToolDisplay:testSingleLineStaysInline()
  lu.assertEquals(
    'message="fix: crash on start"',
    tool_display.format_message('fix: crash on start')
  )
end

function TestToolDisplay:testEmptyReturnsEmptyString()
  lu.assertEquals('', tool_display.format_message(''))
  lu.assertEquals('', tool_display.format_message(nil))
  lu.assertEquals('', tool_display.format_message(42))
end

function TestToolDisplay:testMultilineBecomesBlockWithBareKey()
  lu.assertEquals(
    'message=\n> refactor(客户): 统一口径\n>\n> - 第一条',
    tool_display.format_message(
      'refactor(客户): 统一口径\n\n- 第一条'
    )
  )
end

function TestToolDisplay:testBlankLinesUseBareMarker()
  -- an empty message line renders as `>` so the paragraph break survives
  local out = tool_display.format_message('a\n\nb')
  lu.assertEquals({ 'message=', '> a', '>', '> b' }, vim.split(out, '\n'))
end

function TestToolDisplay:testTrailingNewlinesTrimmed()
  local out = tool_display.format_message('subject\n\n')
  lu.assertEquals('message=\n> subject', out)
  -- no dangling `>` marker at the end of the block
  lu.assertEquals('>', vim.split(out, '\n')[2]:sub(1, 1))
end

function TestToolDisplay:testSecondLineIsBlockLine()
  local out = tool_display.format_message('subject\nbody')
  local lines = vim.split(out, '\n')
  lu.assertFalse(tool_display.is_block_line(lines[1]))
  lu.assertTrue(tool_display.is_block_line(lines[2]))
end

function TestToolDisplay:testIsBlockLineRejectsNonBlock()
  lu.assertFalse(tool_display.is_block_line('>no-space'))
  lu.assertFalse(tool_display.is_block_line('message="a>b"'))
  lu.assertFalse(tool_display.is_block_line(''))
  lu.assertFalse(tool_display.is_block_line(nil))
  lu.assertTrue(tool_display.is_block_line('>'))
  lu.assertTrue(tool_display.is_block_line('> x'))
end

return TestToolDisplay

