local M = {}

local util = require('chat.util')
---@class ChatToolsWriteFileAction
---@field filepath string
---@field action "create"|"overwrite"|"append"|"insert"|"delete"|"replace"|"str_replace"|"remove"|"chmod"
---@field content string?
---@field line_start integer?
---@field line_to integer?
---@field old_str string? -- String to find (for str_replace action)
---@field new_str string? -- String to replace with (for str_replace action)
---@field replace_all boolean? -- Replace all occurrences (for str_replace action)
---@field backup boolean? -- Create backup before modifying
---@field validate boolean? -- Validate syntax after modification (for code files)
---@field fileformat string? -- Line-ending format for writing: "unix"|"dos"|"mac"
---@field mode string? -- Octal permission mode (for chmod action), e.g., "644", "755", "0755"



--- Check if path is within cwd
---@param filepath string normalized absolute path
---@param cwd string normalized absolute cwd path
---@return boolean
local function is_within_cwd(filepath, cwd)
  if not cwd or cwd == '' then
    return false
  end
  return vim.startswith(filepath, cwd)
end

--- Get file extension
---@param filepath string
---@return string?
local function get_file_extension(filepath)
  return filepath:match('%.([^.]+)$')
end

--- Validate Lua syntax
---@param content string
---@return boolean, string? error_message
local function validate_lua_syntax(content)
  local fn, err = loadstring(content)
  if not fn then
    return false, err
  end
  return true, nil
end

--- Validate Python syntax (requires python in PATH)
---@param content string
---@return boolean, string? error_message
local function validate_python_syntax(content)
  local temp_file = vim.fn.tempname() .. '.py'
  vim.fn.writefile(vim.split(content, '\n'), temp_file)

  local result =
    vim.fn.system(string.format('python -m py_compile %s 2>&1', temp_file))
  vim.fn.delete(temp_file)

  if vim.v.shell_error ~= 0 then
    return false, result
  end
  return true, nil
end

--- Validate file syntax based on extension
---@param filepath string
---@param content string
---@return boolean, string? error_message
local function validate_syntax(filepath, content)
  local ext = get_file_extension(filepath)

  if ext == 'lua' then
    return validate_lua_syntax(content)
  elseif ext == 'py' then
    return validate_python_syntax(content)
  end

  -- Unknown file type, skip validation
  return true, nil
end

--- Create backup of file
---@param filepath string
---@return string? backup_path
local function create_backup(filepath)
  local backup_path = filepath .. '.backup.' .. os.time()
  local ok = vim.uv.fs_copyfile(filepath, backup_path)
  if ok then
    return backup_path
  end
  return nil
end

--- Write lines to a file, converting line endings for dos/mac fileformat.
--- - dos: uses a scratch buffer (nvim_create_buf -> nvim_buf_set_lines ->
---   nvim_set_option_value('fileformat') -> :write -> nvim_buf_delete) so
---   Neovim itself performs the EOL conversion, exactly like a real :w.
--- - mac: Neovim's CR-only writer swaps NL/CR bytes, which would corrupt the
---   in-line \r chars that readfile keeps for CR-only files, so write the
---   bytes directly instead.
---@param lines string[]
---@param filepath string absolute path
---@param fileformat string? "unix"|"dos"|"mac" (nil or "unix" = plain writefile)
---@return string? error nil on success
local function write_lines(lines, filepath, fileformat)
  if not fileformat or fileformat == 'unix' then
    vim.fn.writefile(lines, filepath, 'p')
    return nil
  end

  -- Ensure parent directories exist (matches writefile 'p' flag)
  local parent = vim.fs.dirname(filepath)
  if parent and parent ~= '' and vim.fn.isdirectory(parent) == 0 then
    vim.fn.mkdir(parent, 'p')
  end

  if fileformat == 'mac' then
    local out = {}
    for i, line in ipairs(lines) do
      -- CR-only files read back as one line whose content ends with \r
      -- (readfile only splits at \n); the writer appends \r itself, so
      -- strip it to avoid doubling
      if i == #lines and line:sub(-1) == '\r' then
        line = line:sub(1, -2)
      end
      out[#out + 1] = line
      out[#out + 1] = '\r'
    end

    local f, open_err = io.open(filepath, 'wb')
    if not f then
      return string.format(
        'failed to open file for writing: %s',
        tostring(open_err)
      )
    end
    local ok, write_err = pcall(function()
      f:write(table.concat(out))
    end)
    f:close()
    if not ok then
      return string.format('failed to write file: %s', tostring(write_err))
    end
    return nil
  end

  -- dos (CRLF): scratch buffer write
  local buf = vim.api.nvim_create_buf(false, true)
  if not buf then
    return 'failed to create scratch buffer for fileformat conversion'
  end

  local ok, err = pcall(function()
    vim.api.nvim_buf_set_lines(buf, 0, -1, false, lines)
    vim.api.nvim_set_option_value('fileformat', fileformat, { buf = buf })
    vim.api.nvim_buf_call(buf, function()
      vim.cmd(
        ('silent noautocmd write! %s'):format(vim.fn.fnameescape(filepath))
      )
    end)
  end)

  pcall(vim.api.nvim_buf_delete, buf, { force = true })

  if not ok then
    return string.format(
      'failed to write file with fileformat=%s: %s',
      fileformat,
      err
    )
  end
  return nil
end

--- Get context around a line range for error messages
---@param lines string[]
---@param start_line integer
---@param end_line integer
---@param context_lines integer
---@return string
local function get_line_context(lines, start_line, end_line, context_lines)
  local result = {}
  local context_start = math.max(1, start_line - context_lines)
  local context_end = math.min(#lines, end_line + context_lines)

  for i = context_start, context_end do
    local marker = (i >= start_line and i <= end_line) and '>' or ' '
    table.insert(result, string.format('%s%4d: %s', marker, i, lines[i]))
  end

  return table.concat(result, '\n')
end

--- Find all match positions (start, end) of old_str in content
---@param content string
---@param old_str string
---@return table[] matches Array of {start_pos, end_pos}
local function find_all_matches(content, old_str)
  local matches = {}
  local start = 1
  while true do
    local pos = content:find(old_str, start, true)
    if not pos then
      break
    end
    table.insert(matches, { start_pos = pos, end_pos = pos + #old_str - 1 })
    start = pos + #old_str
  end
  return matches
end

--- Get line number from character position in content
---@param content string
---@param pos integer character position
---@return integer
local function get_line_number(content, pos)
  local line = 1
  for i = 1, pos - 1 do
    if content:sub(i, i) == '\n' then
      line = line + 1
    end
  end
  return line
end

---@param action ChatToolsWriteFileAction
---@param ctx ChatToolContext
function M.write_file(action, ctx)
  -- Validate filepath
  if
    not action.filepath
    or type(action.filepath) ~= 'string'
    or action.filepath == ''
  then
    return { error = 'filepath is required and must be a non-empty string.' }
  end

  -- Validate ctx.cwd
  if not ctx.cwd or ctx.cwd == '' then
    return { error = 'No working directory (cwd) specified in context.' }
  end

  local filepath = util.resolve(action.filepath, ctx.cwd)
  if not filepath then
    return { error = 'Failed to resolve filepath.' }
  end

  -- Normalize cwd for comparison
  local cwd = vim.fs.normalize(ctx.cwd)
  -- Ensure cwd ends with separator for proper prefix matching
  if not cwd:match('[/\\]$') then
    cwd = cwd .. '/'
  end

  -- Security check: filepath must be within cwd
  if not is_within_cwd(filepath, cwd) then
    return {
      error = string.format(
        'Security: filepath must be within working directory.\n  filepath: %s\n  cwd: %s',
        filepath,
        cwd
      ),
    }
  end

  -- Security check: filepath must be within the session's allowed paths
  if not util.is_allowed_path(filepath, ctx.session) then
    return {
      error = string.format(
        'Security: filepath is not in allowed_path.\n  filepath: %s',
        filepath
      ),
    }
  end

  -- Validate action type
  local valid_actions = {
    'create',
    'overwrite',
    'append',
    'insert',
    'delete',
    'replace',
    'str_replace',
    'remove',
    'chmod',
  }
  local action_type = action.action or 'create'
  if not vim.tbl_contains(valid_actions, action_type) then
    return {
      error = string.format(
        'Invalid action "%s". Must be one of: %s',
        action_type,
        table.concat(valid_actions, ', ')
      ),
    }
  end

  -- Validate fileformat
  local fileformat = action.fileformat
  if fileformat ~= nil then
    if
      type(fileformat) ~= 'string'
      or not vim.tbl_contains({ 'unix', 'dos', 'mac' }, fileformat)
    then
      return {
        error = string.format(
          'Invalid fileformat "%s". Must be one of: unix (LF), dos (CRLF), mac (CR).',
          tostring(fileformat)
        ),
      }
    end
  end

  -- Handle remove (delete entire file)
  if action_type == 'remove' then
    if vim.fn.filereadable(filepath) == 0 then
      return { error = string.format('File does not exist: %s', filepath) }
    end
    -- vim.fn.delete() reports failure via its return value (-1), not by
    -- raising an error, so pcall alone cannot detect a failed deletion.
    local ok, result = pcall(vim.fn.delete, filepath)
    if not ok then
      return {
        error = string.format(
          'Failed to delete file: %s\n%s',
          filepath,
          result
        ),
      }
    end
    if result ~= 0 then
      return {
        error = string.format(
          'Failed to delete file: %s (delete() returned %s).\n'
            .. 'The file may be locked by another process or read-only. '
            .. 'On Windows this happens when another program still holds an open '
            .. 'handle (editor, terminal, Explorer preview, antivirus) or the '
            .. 'read-only attribute is set. Close the holder or clear the '
            .. 'read-only bit, then retry.',
          filepath,
          tostring(result)
        ),
      }
    end
    return {
      content = string.format('Successfully removed file: %s', filepath),
    }
  end

  -- Handle chmod (change file permissions)
  if action_type == 'chmod' then
    if
      not action.mode
      or type(action.mode) ~= 'string'
      or action.mode == ''
    then
      return {
        error = 'mode is required for chmod action (e.g., "644", "755").',
      }
    end

    -- 3 or 4 octal digits (e.g., "644", "755", "0755", "4755")
    if not action.mode:match('^[0-7]?[0-7][0-7][0-7]$') then
      return {
        error = string.format(
          'Invalid mode "%s". Must be 3 or 4 octal digits (0-7), e.g., "644", "755", "0755".',
          action.mode
        ),
      }
    end

    -- Target must exist (file or directory)
    if
      vim.fn.filereadable(filepath) == 0
      and vim.fn.isdirectory(filepath) == 0
    then
      return { error = string.format('File does not exist: %s', filepath) }
    end

    local mode_num = tonumber(action.mode, 8)
    local old_perm = vim.fn.getfperm(filepath) or ''

    -- vim.uv.fs_chmod is synchronous when no callback is passed
    local ok, err_name = vim.uv.fs_chmod(filepath, mode_num)
    if not ok then
      return {
        error = string.format(
          'Failed to chmod %s to %s: %s',
          filepath,
          action.mode,
          tostring(err_name)
        ),
      }
    end

    local new_perm = vim.fn.getfperm(filepath) or ''
    local canonical = string.format('%04o', mode_num)

    return {
      content = string.format(
        'Successfully changed permissions of %s\n  mode: %s\n  before: %s\n  after: %s',
        filepath,
        canonical,
        old_perm,
        new_perm
      ),
    }
  end

  -- Check if file exists
  local file_exists = vim.fn.filereadable(filepath) == 1

  -- Effective line-ending format for writes:
  -- 1. explicit fileformat param wins
  -- 2. otherwise preserve the existing file's EOL style (CRLF stays CRLF)
  -- 3. new files default to unix (LF)
  local write_fileformat = fileformat
  if not write_fileformat and file_exists then
    write_fileformat = util.detect_fileformat(filepath)
  end

  if action_type == 'create' and file_exists then
    return { error = string.format('File already exists: %s', filepath) }
  end

  if
    vim.tbl_contains(
      { 'overwrite', 'append', 'insert', 'delete', 'replace', 'str_replace' },
      action_type
    ) and not file_exists
  then
    return { error = string.format('File does not exist: %s', filepath) }
  end

  -- Get current content if file exists
  local lines = {}
  if file_exists then
    lines = vim.fn.readfile(filepath)
  end

  -- Perform action
  if action_type == 'create' or action_type == 'overwrite' then
    if not action.content then
      return { error = 'content is required for create/overwrite action' }
    end
    local new_lines = vim.split(action.content, '\n', { plain = true })

    -- Validate syntax if requested
    if action.validate then
      local ok, err = validate_syntax(filepath, action.content)
      if not ok then
        return {
          error = string.format('Syntax validation failed:\n%s', err),
        }
      end
    end

    local write_err = write_lines(new_lines, filepath, write_fileformat)
    if write_err then
      return { error = write_err }
    end

    local result = string.format(
      'Successfully %s file: %s\n%d lines written.',
      action_type == 'create' and 'created' or 'overwritten',
      filepath,
      #new_lines
    )
    if write_fileformat == 'dos' or write_fileformat == 'mac' then
      result = result
        .. string.format(
          '\nLine endings: %s (%s)',
          write_fileformat,
          write_fileformat == 'dos' and 'CRLF' or 'CR'
        )
    end
    return { content = result }
  elseif action_type == 'append' then
    if not action.content then
      return { error = 'content is required for append action' }
    end
    local append_lines = vim.split(action.content, '\n', { plain = true })
    vim.list_extend(lines, append_lines)

    -- Validate syntax if requested
    if action.validate then
      local ok, err = validate_syntax(filepath, table.concat(lines, '\n'))
      if not ok then
        return {
          error = string.format('Syntax validation failed:\n%s', err),
        }
      end
    end

    local write_err = write_lines(lines, filepath, write_fileformat)
    if write_err then
      return { error = write_err }
    end
    return {
      content = string.format(
        'Successfully appended %d lines to: %s',
        #append_lines,
        filepath
      ),
    }
  elseif action_type == 'insert' then
    if not action.content then
      return { error = 'content is required for insert action' }
    end
    local line_num = action.line_start or 1
    if line_num < 1 or line_num > #lines + 1 then
      return {
        error = string.format(
          'line_start must be between 1 and %d (got %d)',
          #lines + 1,
          line_num
        ),
      }
    end
    local insert_lines = vim.split(action.content, '\n', { plain = true })
    for i, line in ipairs(insert_lines) do
      table.insert(lines, line_num + i - 1, line)
    end

    -- Validate syntax if requested
    if action.validate then
      local ok, err = validate_syntax(filepath, table.concat(lines, '\n'))
      if not ok then
        return {
          error = string.format('Syntax validation failed:\n%s', err),
        }
      end
    end

    local write_err = write_lines(lines, filepath, write_fileformat)
    if write_err then
      return { error = write_err }
    end
    return {
      content = string.format(
        'Successfully inserted %d lines at line %d in: %s',
        #insert_lines,
        line_num,
        filepath
      ),
    }
  elseif action_type == 'delete' then
    if not action.line_start then
      return { error = 'line_start is required for delete action' }
    end
    local start_line = action.line_start
    local end_line = action.line_to or start_line

    if start_line < 1 or end_line > #lines or start_line > end_line then
      return {
        error = string.format(
          'Invalid line range: %d-%d (file has %d lines)',
          start_line,
          end_line,
          #lines
        ),
      }
    end

    -- Create backup if requested
    local backup_path = nil
    if action.backup then
      backup_path = create_backup(filepath)
    end

    -- Store deleted content for context
    local deleted_lines = {}
    for i = start_line, end_line do
      table.insert(deleted_lines, lines[i])
    end

    -- Delete lines
    local deleted_count = end_line - start_line + 1
    for _ = 1, deleted_count do
      table.remove(lines, start_line)
    end

    -- Validate syntax if requested
    if action.validate then
      local ok, err = validate_syntax(filepath, table.concat(lines, '\n'))
      if not ok then
        -- Restore from backup if available
        if backup_path and vim.fn.filereadable(backup_path) == 1 then
          vim.fn.rename(backup_path, filepath)
          lines = vim.fn.readfile(filepath)
        end
        return {
          error = string.format(
            'Syntax validation failed after deletion. Changes reverted.\n%s',
            err
          ),
        }
      end
    end

    local write_err = write_lines(lines, filepath, write_fileformat)
    if write_err then
      -- Restore from backup if available
      if backup_path and vim.fn.filereadable(backup_path) == 1 then
        vim.fn.rename(backup_path, filepath)
      end
      return { error = write_err }
    end

    -- Clean up backup on success
    if backup_path and vim.fn.filereadable(backup_path) == 1 then
      vim.fn.delete(backup_path)
    end

    local result = string.format(
      'Successfully deleted lines %d-%d from: %s',
      start_line,
      end_line,
      filepath
    )

    -- Show context if deleted content might be important
    if deleted_count <= 10 then
      result = result
        .. string.format(
          '\n\nDeleted content:\n%s',
          table.concat(deleted_lines, '\n')
        )
    end

    return { content = result }
  elseif action_type == 'replace' then
    if not action.content then
      return { error = 'content is required for replace action' }
    end
    if not action.line_start then
      return { error = 'line_start is required for replace action' }
    end

    local start_line = action.line_start
    local end_line = action.line_to or start_line

    if start_line < 1 or end_line > #lines or start_line > end_line then
      return {
        error = string.format(
          'Invalid line range: %d-%d (file has %d lines)',
          start_line,
          end_line,
          #lines
        ),
      }
    end

    -- Create backup if requested
    local backup_path = nil
    if action.backup then
      backup_path = create_backup(filepath)
    end

    -- Store original content for context
    local original_lines = {}
    for i = start_line, end_line do
      table.insert(original_lines, lines[i])
    end

    local replace_lines = vim.split(action.content, '\n', { plain = true })

    -- Delete old lines first
    local deleted_count = end_line - start_line + 1
    for _ = 1, deleted_count do
      table.remove(lines, start_line)
    end
    -- Insert new lines
    for i, line in ipairs(replace_lines) do
      table.insert(lines, start_line + i - 1, line)
    end

    -- Validate syntax if requested
    if action.validate then
      local ok, err = validate_syntax(filepath, table.concat(lines, '\n'))
      if not ok then
        -- Restore from backup if available
        if backup_path and vim.fn.filereadable(backup_path) == 1 then
          vim.fn.rename(backup_path, filepath)
          lines = vim.fn.readfile(filepath)
        end

        -- Build detailed error message with context
        local context_before = get_line_context(
          lines,
          math.max(1, start_line - 3),
          math.min(#lines, start_line + #replace_lines + 2),
          2
        )

        return {
          error = string.format(
            'Syntax validation failed after replacement. Changes reverted.\n\nOriginal lines (%d-%d):\n%s\n\nNew content:\n%s\n\nValidation error:\n%s',
            start_line,
            end_line,
            table.concat(original_lines, '\n'),
            table.concat(replace_lines, '\n'),
            err
          ),
        }
      end
    end

    local write_err = write_lines(lines, filepath, write_fileformat)
    if write_err then
      -- Restore from backup if available
      if backup_path and vim.fn.filereadable(backup_path) == 1 then
        vim.fn.rename(backup_path, filepath)
      end
      return { error = write_err }
    end

    -- Clean up backup on success
    if backup_path and vim.fn.filereadable(backup_path) == 1 then
      vim.fn.delete(backup_path)
    end

    local result = string.format(
      'Successfully replaced lines %d-%d with %d lines in: %s',
      start_line,
      end_line,
      #replace_lines,
      filepath
    )

    -- Show context for small replacements
    if deleted_count <= 5 and #replace_lines <= 5 then
      result = result
        .. string.format(
          '\n\nOriginal (%d lines):\n%s\n\nNew (%d lines):\n%s',
          deleted_count,
          table.concat(original_lines, '\n'),
          #replace_lines,
          table.concat(replace_lines, '\n')
        )
    end

    return { content = result }
  elseif action_type == 'str_replace' then
    -- Validate parameters
    if not action.old_str then
      return { error = 'old_str is required for str_replace action' }
    end
    if type(action.old_str) ~= 'string' then
      return { error = 'old_str must be a string' }
    end
    if action.old_str == '' then
      return { error = 'old_str must not be empty' }
    end
    -- new_str must be passed explicitly. A missing new_str is NOT the same as
    -- new_str == '': defaulting it to '' silently deleted the matched text, so
    -- a forgotten parameter destroyed code instead of failing loudly. Pass
    -- new_str="" to delete the matched text on purpose.
    if action.new_str == nil then
      local hint = ''
      if action.content ~= nil then
        hint = '\nNote: content is ignored by str_replace (it belongs to'
          .. ' create/overwrite/append/insert/replace).'
          .. ' Put the replacement text in new_str.'
      end
      return {
        error = 'new_str is required for str_replace action.'
          .. ' Pass new_str="" to delete the matched text.'
          .. hint,
      }
    end
    if type(action.new_str) ~= 'string' then
      return { error = 'new_str must be a string' }
    end
    local new_str = action.new_str

    local content = table.concat(lines, '\n')

    -- Find all occurrences
    local matches = find_all_matches(content, action.old_str)
    local match_count = #matches

    if match_count == 0 then
      -- Build a helpful error message showing similar text in the file
      local old_str_first_line = action.old_str:match('^([^\n]*)')
      local similar_lines = {}
      for i, line in ipairs(lines) do
        if line:find(old_str_first_line, 1, true) then
          table.insert(similar_lines, string.format('  Line %d: %s', i, line))
        end
      end

      local hint = ''
      if #similar_lines > 0 then
        hint = '\n\nSimilar lines found (check for whitespace/trailing differences):\n'
          .. table.concat(similar_lines, '\n')
      end

      return {
        error = string.format(
          'old_str not found in file: %s\n\nold_str:\n%s%s',
          filepath,
          action.old_str,
          hint
        ),
      }
    end

    -- If not replace_all, require exactly one match
    if not action.replace_all and match_count > 1 then
      -- Show all match locations
      local locations = {}
      for _, match in ipairs(matches) do
        local line_num = get_line_number(content, match.start_pos)
        table.insert(
          locations,
          string.format('  Line %d (char %d)', line_num, match.start_pos)
        )
      end

      return {
        error = string.format(
          'old_str found %d times in file: %s\nTo replace all occurrences, set replace_all=true.\n\nMatch locations:\n%s',
          match_count,
          filepath,
          table.concat(locations, '\n')
        ),
      }
    end

    -- Create backup if requested
    local backup_path = nil
    if action.backup then
      backup_path = create_backup(filepath)
    end

    -- Perform replacement
    local new_content
    if action.replace_all then
      -- Use string.gsub with literal string (escape pattern chars)
      -- Wrap inner gsub in parentheses to only take the first return value
      -- (gsub returns string + count; count would be passed as 4th arg = max replacements)
      new_content = content:gsub(
        vim.pesc(action.old_str),
        (new_str:gsub('%%', '%%%%'))
      )
    else
      -- Replace only first occurrence
      new_content = content:sub(1, matches[1].start_pos - 1)
        .. new_str
        .. content:sub(matches[1].end_pos + 1)
    end

    -- Validate syntax if requested
    if action.validate then
      local ok, err = validate_syntax(filepath, new_content)
      if not ok then
        -- Restore from backup if available
        if backup_path and vim.fn.filereadable(backup_path) == 1 then
          vim.fn.rename(backup_path, filepath)
        end

        -- Build error with context around the replacement
        local match_line = get_line_number(content, matches[1].start_pos)
        local new_lines = vim.split(new_content, '\n', { plain = true })
        local context = get_line_context(
          new_lines,
          math.max(1, match_line - 3),
          math.min(#new_lines, match_line + 3),
          3
        )

        return {
          error = string.format(
            'Syntax validation failed after str_replace. Changes reverted.\n\nold_str:\n%s\n\nnew_str:\n%s\n\nContext:\n%s\n\nValidation error:\n%s',
            action.old_str,
            new_str,
            context,
            err
          ),
        }
      end
    end

    local new_lines = vim.split(new_content, '\n', { plain = true })
    local write_err = write_lines(new_lines, filepath, write_fileformat)
    if write_err then
      -- Restore from backup if available
      if backup_path and vim.fn.filereadable(backup_path) == 1 then
        vim.fn.rename(backup_path, filepath)
      end
      return { error = write_err }
    end

    -- Clean up backup on success
    if backup_path and vim.fn.filereadable(backup_path) == 1 then
      vim.fn.delete(backup_path)
    end

    local result = string.format(
      'Successfully replaced %d occurrence(s) of old_str with new_str in: %s',
      action.replace_all and match_count or 1,
      filepath
    )

    return { content = result }
  end

  return { error = 'Unknown action' }
end

function M.scheme()
  return {
    type = 'function',
    ['function'] = {
      name = 'write_file',
      description = [[Write, modify, or delete file content.

SECURITY:
- Filepath must be within working directory (cwd)
- Filepath must be within the session's allowed paths

ACTIONS:
- create: Create new file (fails if exists)
- overwrite: Overwrite entire file content
- append: Append content to end of file
- insert: Insert content at specific line
- delete: Delete specific line range
- replace: Replace specific line range with new content
- str_replace: Replace string by matching old_str (no line numbers needed)
- remove: Delete entire file
- chmod: Change file permissions (octal mode, e.g., "755")

VALIDATION:
- Use validate=true to check syntax after modification
- Supported languages: Lua, Python
- Automatically reverts changes if validation fails

BACKUP:
- Use backup=true to create backup before modification
- Backup is automatically cleaned up on success
- Backup format: <filepath>.backup.<timestamp>

STR_REPLACE ACTION:
- Find old_str in file and replace with new_str
- By default, old_str must match exactly once (safer)
- Set replace_all=true to replace all occurrences
- old_str cannot be empty
- new_str is REQUIRED: omitting it is an error, not a deletion
- To delete the matched text, pass new_str="" explicitly
- Uses literal string matching (no regex/patterns)
- content is NOT used by str_replace; put the replacement in new_str

CHMOD ACTION:
- mode is an octal string: 3 or 4 digits 0-7 (e.g., "644", "755", "0755")
- Works on files and directories (target must exist)
- Uses vim.uv.fs_chmod (libuv); on Windows only the read-only bit is honored

FILEFORMAT (line endings):
- fileformat: "unix" (LF), "dos" (CRLF), or "mac" (CR)
- If omitted, the existing file's line endings are preserved automatically
  (modifying a CRLF file keeps CRLF); new files default to unix
- Use @file_info to check a file's detected fileformat

EXAMPLES:
- @write_file filepath="./src/main.lua" action="create" content="print('hello')"
- @write_file filepath="./src/main.lua" action="overwrite" content="new content"
- @write_file filepath="./src/main.lua" action="append" content="\n-- added"
- @write_file filepath="./src/main.lua" action="insert" line_start=5 content="-- comment"
- @write_file filepath="./src/main.lua" action="delete" line_start=5 line_to=10
- @write_file filepath="./src/main.lua" action="replace" line_start=5 line_to=10 content="new lines"
- @write_file filepath="./src/main.lua" action="replace" line_start=5 line_to=10 content="new lines" validate=true
- @write_file filepath="./src/main.lua" action="str_replace" old_str="local x = 1" new_str="local x = 2"
- @write_file filepath="./src/main.lua" action="str_replace" old_str="TODO" new_str="DONE" replace_all=true
- @write_file filepath="./src/main.lua" action="overwrite" content="x=1" fileformat="dos"
- @write_file filepath="./src/main.lua" action="remove"
- @write_file filepath="./scripts/deploy.sh" action="chmod" mode="755"
- @write_file filepath="./docs" action="chmod" mode="0755"
NOTES:
- Line numbers are 1-indexed (first line is line 1)
- line_start and line_to are both inclusive (e.g., line_start=5 line_to=10 deletes lines 5-10, including both)
- Requires the path to be inside the session's allowed paths
- For insert: line_start can be #lines+1 to append at end
- The 'p' flag is used to automatically create parent directories if they don't exist
- Use validate=true for code files to catch syntax errors
      ]],
      parameters = {
        type = 'object',
        properties = {
          filepath = {
            type = 'string',
            description = 'File path (relative to cwd or absolute)',
          },
          action = {
            type = 'string',
            enum = {
              'create',
              'overwrite',
              'append',
              'insert',
              'delete',
              'replace',
              'str_replace',
              'remove',
              'chmod',
            },
            description = 'Action to perform (default: create)',
          },
          content = {
            type = 'string',
            description = 'Content to write (required for create/overwrite/append/insert/replace)',
          },
          line_start = {
            type = 'integer',
            description = 'Starting line number, 1-indexed (for insert/delete/replace)',
            minimum = 1,
          },
          line_to = {
            type = 'integer',
            description = 'Ending line number, 1-indexed (for delete/replace)',
            minimum = 1,
          },
          old_str = {
            type = 'string',
            description = 'String to find (required for str_replace action). Uses literal matching.',
          },
          new_str = {
            type = 'string',
            description = 'String to replace with (required for str_replace action). Pass "" (empty string) explicitly to delete the matched text; omitting new_str is an error.',
          },
          replace_all = {
            type = 'boolean',
            description = 'Replace all occurrences of old_str (default: false, requires exactly one match)',
          },
          backup = {
            type = 'boolean',
            description = 'Create backup before modification (default: false)',
          },
          validate = {
            type = 'boolean',
            description = 'Validate syntax after modification for code files (default: false)',
          },
          fileformat = {
            type = 'string',
            enum = { 'unix', 'dos', 'mac' },
            description = 'Line-ending format for writing: "unix" (LF), "dos" (CRLF), "mac" (CR). If omitted, existing file line endings are preserved automatically; new files default to unix.',
          },
          mode = {
            type = 'string',
            description = 'Octal permission mode (for chmod action): 3 or 4 digits 0-7, e.g., "644", "755", "0755".',
          },
        },
        required = { 'filepath' },
      },
    },
  }
end

function M.info(action, ctx)
  local ok, args = pcall(vim.json.decode, action)
  if ok then
    local filepath = util.resolve(args.filepath, ctx.cwd) or args.filepath
    local action_type = args.action or 'create'
    local info = string.format('write_file %s [%s]', filepath, action_type)

    if args.line_start then
      info = info .. string.format(' lines %d', args.line_start)
      if args.line_to then
        info = info .. string.format('-%d', args.line_to)
      end
    end

    if args.old_str then
      local preview = args.old_str:sub(1, 30)
      if #args.old_str > 30 then
        preview = preview .. '...'
      end
      info = info .. string.format(' old_str="%s"', preview)
      if args.replace_all then
        info = info .. ' [all]'
      end
    end

    if args.validate then
      info = info .. ' [validate]'
    end

    if args.fileformat then
      info = info .. string.format(' [ff=%s]', args.fileformat)
    end

    if args.mode then
      info = info .. string.format(' [mode=%s]', args.mode)
    end

    if args.backup then
      info = info .. ' [backup]'
    end

    return info
  end
  return 'write_file'
end

return M

