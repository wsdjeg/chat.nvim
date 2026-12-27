local lu = require('luaunit')
local tools = require('chat.tools')
local config = require('chat.config')
local git_commit = require('chat.tools.git_commit')

-- Helper function to test async tools
local function call_async_tool(func, arguments, ctx, timeout)
  timeout = timeout or 5000
  local result_received = false
  local actual_result = nil
  local result = tools.call(
    func,
    arguments,
    vim.tbl_extend('force', ctx, {
      callback = function(res)
        result_received = true
        actual_result = res
      end,
    })
  )
  if result.error then
    return result
  end
  local wait_ok = vim.wait(timeout, function()
    return result_received
  end, 50)
  if not wait_ok then
    return { error = 'Async tool did not complete within ' .. timeout .. 'ms' }
  end
  return actual_result
end

-- Create a temporary git repo in cache directory
local function create_temp_git_repo(name)
  name = name or 'git_commit'
  local cache_dir = vim.fs.normalize(vim.fn.stdpath('data'))
  local temp_dir = cache_dir
    .. '/test_'
    .. name
    .. '_'
    .. os.time()
    .. '_'
    .. math.random(10000, 99999)
  vim.fn.mkdir(temp_dir, 'p')
  vim.fn.system('git -C "' .. temp_dir .. '" init')
  -- Hermetic config: disable GPG signing. Machines with
  -- tag.gpgsign/commit.gpgsign=true invoke gpg on tag/commit, which
  -- blocks headless nvim forever waiting for a passphrase.
  vim.fn.system('git -C "' .. temp_dir .. '" config commit.gpgsign false')
  vim.fn.system('git -C "' .. temp_dir .. '" config tag.gpgsign false')
  vim.fn.system(
    'git -C "' .. temp_dir .. '" config user.email "test@test.com"'
  )
  vim.fn.system('git -C "' .. temp_dir .. '" config user.name "Test User"')
  return vim.fs.normalize(temp_dir)
end

-- Set allowed path directly
local function set_allowed_path(path)
  config.config.allowed_path = vim.fs.normalize(path)
end

TestGitCommit = {}

function TestGitCommit:setUp()
  -- Reset to project directory
  set_allowed_path(vim.fn.getcwd())
end

function TestGitCommit:tearDown()
  -- Reset to project directory
  set_allowed_path(vim.fn.getcwd())
end

function TestGitCommit:testGitCommitAvailable()
  local available = tools.available_tools()
  local tool_names = {}
  for _, tool in ipairs(available) do
    tool_names[tool['function'].name] = true
  end
  lu.assertTrue(
    tool_names['git_commit'],
    'git_commit tool should be available'
  )
end

function TestGitCommit:testGitCommitNoMessage()
  local result = tools.call(
    'git_commit',
    {},
    { cwd = vim.fs.normalize(vim.fn.getcwd()) }
  )

  lu.assertNotNil(result)
  lu.assertNotNil(result.error, 'Should require commit message')
  lu.assertStrContains(result.error:lower(), 'message')
end

function TestGitCommit:testGitCommitEmptyMessage()
  local result = tools.call('git_commit', {
    message = '',
  }, { cwd = vim.fs.normalize(vim.fn.getcwd()) })

  lu.assertNotNil(result)
  lu.assertNotNil(result.error, 'Should reject empty commit message')
  lu.assertStrContains(result.error:lower(), 'message')
end

function TestGitCommit:testGitCommitSecurityOutsideAllowedPath()
  -- Create a temp git repo
  local temp_dir = create_temp_git_repo('security')

  -- allowed_path is set to project dir in setUp, so temp_dir should be outside
  local result = tools.call('git_commit', {
    message = 'test commit',
  }, { cwd = temp_dir })

  lu.assertNotNil(result)
  lu.assertNotNil(result.error, 'Should reject path outside allowed_path')
  lu.assertStrContains(result.error, 'allowed')

  vim.fn.delete(temp_dir, 'rf')
end

function TestGitCommit:testGitCommitNothingToCommit()
  if vim.fn.executable('git') ~= 1 then
    print('Skipping testGitCommitNothingToCommit: git not available')
    return
  end

  local git_repo = create_temp_git_repo('nothing')

  -- Update allowed_path to include the temp git repo
  set_allowed_path(git_repo)

  local result = call_async_tool('git_commit', {
    message = 'test commit',
  }, { cwd = git_repo }, 5000)

  lu.assertNotNil(result)
  lu.assertNotNil(
    result.error,
    'Should fail when nothing to commit, got: '
      .. (result.content or 'no content')
  )
  lu.assertStrContains(result.error:lower(), 'nothing')

  vim.fn.delete(git_repo, 'rf')
end

function TestGitCommit:testGitCommitWithStagedChanges()
  if vim.fn.executable('git') ~= 1 then
    print('Skipping testGitCommitWithStagedChanges: git not available')
    return
  end

  local git_repo = create_temp_git_repo('staged')

  -- Update allowed_path to include the temp git repo
  set_allowed_path(git_repo)

  local test_file = git_repo .. '/test.lua'
  vim.fn.writefile({ 'print("test")' }, test_file)
  vim.fn.system('git -C "' .. git_repo .. '" add ' .. test_file)

  local result = call_async_tool('git_commit', {
    message = 'Initial commit',
  }, { cwd = git_repo }, 5000)

  lu.assertNotNil(result)
  lu.assertNotNil(
    result.content,
    'Expected content, got error: ' .. (result.error or 'unknown')
  )
  lu.assertStrContains(result.content:lower(), 'success')
  lu.assertStrContains(result.content, 'Initial commit')

  vim.fn.delete(git_repo, 'rf')
end

function TestGitCommit:testGitCommitAllowEmpty()
  if vim.fn.executable('git') ~= 1 then
    print('Skipping testGitCommitAllowEmpty: git not available')
    return
  end

  local git_repo = create_temp_git_repo('empty')

  -- Update allowed_path to include the temp git repo
  set_allowed_path(git_repo)

  local result = call_async_tool('git_commit', {
    message = 'Empty commit',
    allow_empty = true,
  }, { cwd = git_repo }, 5000)

  lu.assertNotNil(result)
  lu.assertNotNil(
    result.content,
    'Expected content, got error: ' .. (result.error or 'unknown')
  )
  lu.assertStrContains(result.content:lower(), 'success')

  vim.fn.delete(git_repo, 'rf')
end

function TestGitCommit:testGitCommitAmend()
  if vim.fn.executable('git') ~= 1 then
    print('Skipping testGitCommitAmend: git not available')
    return
  end

  local git_repo = create_temp_git_repo('amend')

  -- Update allowed_path to include the temp git repo
  set_allowed_path(git_repo)

  local test_file = git_repo .. '/test.lua'
  vim.fn.writefile({ 'print("test")' }, test_file)
  vim.fn.system('git -C "' .. git_repo .. '" add ' .. test_file)
  vim.fn.system('git -C "' .. git_repo .. '" commit -m "Initial commit"')

  local result = call_async_tool('git_commit', {
    message = 'Amended commit',
    amend = true,
  }, { cwd = git_repo }, 5000)

  lu.assertNotNil(result)
  lu.assertNotNil(
    result.content,
    'Expected content, got error: ' .. (result.error or 'unknown')
  )
  lu.assertStrContains(result.content:lower(), 'success')

  vim.fn.delete(git_repo, 'rf')
end

-- ===== AI attribution trailer stripping =====
-- A model cannot know which engine serves it, so a `Co-Authored-By: Claude`
-- trailer is always invented. It is removed before git sees the message.

TestGitCommitSanitize = {}

function TestGitCommitSanitize:testStripsClaudeCoAuthorTrailer()
  local message = table.concat({
    'feat(git): add commit helper',
    '',
    '- stage the change',
    '- build the message',
    '',
    'Co-Authored-By: Claude Opus 4.5 <noreply@anthropic.com>',
  }, '\n')

  local cleaned, removed = git_commit.sanitize_message(message)

  lu.assertEquals(cleaned, table.concat({
    'feat(git): add commit helper',
    '',
    '- stage the change',
    '- build the message',
  }, '\n'))
  lu.assertEquals(#removed, 1)
  lu.assertStrContains(removed[1], 'Claude Opus 4.5')
end

function TestGitCommitSanitize:testKeepsHumanCoAuthorTrailer()
  local message = table.concat({
    'fix(ui): repaint the prompt window',
    '',
    'Co-Authored-By: Jane Roe <jane@example.com>',
  }, '\n')

  local cleaned, removed = git_commit.sanitize_message(message)

  lu.assertEquals(cleaned, message)
  lu.assertEquals(#removed, 0)
end

function TestGitCommitSanitize:testStripsGeneratedWithFooter()
  local message = table.concat({
    'docs: document the asr engines',
    '',
    'Generated with [Claude Code](https://claude.com/claude-code)',
  }, '\n')

  local cleaned, removed = git_commit.sanitize_message(message)

  lu.assertEquals(cleaned, 'docs: document the asr engines')
  lu.assertEquals(#removed, 1)
end

function TestGitCommitSanitize:testStripsAllKnownAssistantNames()
  local names = {
    'Claude Opus 4.5 <noreply@anthropic.com>',
    'ChatGPT <noreply@openai.com>',
    'Gemini <noreply@google.com>',
    'GitHub Copilot <noreply@github.com>',
    'Cursor <noreply@cursor.com>',
    'DeepSeek <noreply@deepseek.com>',
  }

  for _, name in ipairs(names) do
    local message = 'feat: x\n\nCo-Authored-By: ' .. name
    local cleaned, removed = git_commit.sanitize_message(message)
    lu.assertEquals(cleaned, 'feat: x')
    lu.assertEquals(#removed, 1)
  end
end

function TestGitCommitSanitize:testStripsMultipleTrailers()
  local message = table.concat({
    'feat: x',
    '',
    'Co-Authored-By: Claude Opus 4.5 <noreply@anthropic.com>',
    'Assisted-By: ChatGPT <noreply@openai.com>',
  }, '\n')

  local cleaned, removed = git_commit.sanitize_message(message)

  lu.assertEquals(cleaned, 'feat: x')
  lu.assertEquals(#removed, 2)
end

function TestGitCommitSanitize:testStripsTrailerInMiddleOfBody()
  local message = table.concat({
    'fix: y',
    '',
    'Explains the root cause.',
    '',
    'Co-Authored-By: Claude <noreply@anthropic.com>',
    '',
    'Refs: #12',
  }, '\n')

  local cleaned, removed = git_commit.sanitize_message(message)

  lu.assertEquals(cleaned, table.concat({
    'fix: y',
    '',
    'Explains the root cause.',
    '',
    '',
    'Refs: #12',
  }, '\n'))
  lu.assertEquals(#removed, 1)
end

function TestGitCommitSanitize:testLeavesPlainMessageUntouched()
  local message = 'chore: bump deps'
  local cleaned, removed = git_commit.sanitize_message(message)

  lu.assertEquals(cleaned, message)
  lu.assertEquals(#removed, 0)
end

function TestGitCommitSanitize:testDoesNotTouchSignedOffBySelf()
  local message = 'fix: z\n\nSigned-off-by: Eric Wong <wsdjeg@outlook.com>'
  local cleaned, removed = git_commit.sanitize_message(message)

  lu.assertEquals(cleaned, message)
  lu.assertEquals(#removed, 0)
end

function TestGitCommitSanitize:testStripsTrailerOnlyMessageRejectedByTool()
  if vim.fn.executable('git') ~= 1 then
    print('Skipping testStripsTrailerOnlyMessageRejectedByTool: git not available')
    return
  end

  local git_repo = create_temp_git_repo('traileronly')
  set_allowed_path(git_repo)

  local result = tools.call('git_commit', {
    message = 'Co-Authored-By: Claude Opus 4.5 <noreply@anthropic.com>',
    allow_empty = true,
  }, { cwd = git_repo })

  lu.assertNotNil(result)
  lu.assertNotNil(
    result.error,
    'A message that is only a trailer must be rejected'
  )
  lu.assertStrContains(result.error:lower(), 'attribution')

  vim.fn.delete(git_repo, 'rf')
end

function TestGitCommitSanitize:testCommitRecordsSanitizedMessage()
  if vim.fn.executable('git') ~= 1 then
    print('Skipping testCommitRecordsSanitizedMessage: git not available')
    return
  end

  local git_repo = create_temp_git_repo('sanitized')
  set_allowed_path(git_repo)

  local test_file = git_repo .. '/test.lua'
  vim.fn.writefile({ 'print("test")' }, test_file)
  vim.fn.system('git -C "' .. git_repo .. '" add ' .. test_file)

  local result = call_async_tool('git_commit', {
    message = table.concat({
      'feat: add a thing',
      '',
      'Co-Authored-By: Claude Opus 4.5 <noreply@anthropic.com>',
    }, '\n'),
  }, { cwd = git_repo }, 5000)

  lu.assertNotNil(result)
  lu.assertNotNil(
    result.content,
    'Expected content, got error: ' .. (result.error or 'unknown')
  )
  lu.assertStrContains(result.content, 'Removed AI attribution')

  local log = vim.fn.system({
    'git', '-C', git_repo, 'log', '-1', '--pretty=%B',
  })
  lu.assertStrContains(log, 'feat: add a thing')
  lu.assertNotStrContains(log, 'Co-Authored-By')

  vim.fn.delete(git_repo, 'rf')
end

