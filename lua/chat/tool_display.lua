--- Helpers for rendering a tool call line in the chat buffer.
---
--- A tool's `M.info()` returns the summary printed after `🔧 Executing tool: `.
--- That shape works for short scalar arguments, but a commit message is prose:
--- keeping it inline produces one enormous header line, and letting the
--- formatter indent its lines pushes the body to the right margin, so it stops
--- reading like text. `format_message` keeps the header short (`... message=`)
--- and returns the value as a `>` blockquote instead, the same shape used for
--- reasoning content.
local M = {}

--- Format a tool's `message` argument for the tool-call header line.
---
--- - single line: stays inline as `message="fix: crash on start"`, so ordinary
---   commits keep the familiar one-line summary
--- - multi-line: the header keeps only the key (`message=`) and the value is
---   returned as a `>` blockquote block below it
---
--- Trailing blank lines are dropped, so a message ending in `\n` does not leave
--- a dangling `>` marker at the end of the block.
---@param message any value of a `message` argument
---@return string formatted parameter, possibly spanning several lines
function M.format_message(message)
  if type(message) ~= 'string' or message == '' then
    return ''
  end

  if not message:find('\n', 1, true) then
    return string.format('message="%s"', message)
  end

  local lines = {}
  for _, line in ipairs(vim.split(message, '\n', { plain = true })) do
    lines[#lines + 1] = line == '' and '>' or ('> ' .. line)
  end
  while #lines > 0 and lines[#lines] == '>' do
    table.remove(lines)
  end

  return 'message=\n' .. table.concat(lines, '\n')
end

--- Check whether a line of a rendered tool info is a blockquote line produced
--- by `format_message`, which must be drawn flush left instead of indented
--- under the header.
---@param line string
---@return boolean
function M.is_block_line(line)
  if type(line) ~= 'string' then
    return false
  end
  return line == '>' or line:sub(1, 2) == '> '
end

return M

