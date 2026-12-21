-- Coverage for chat.session_paths: a private workspace (`<cwd_root>/lark-<id>`
-- and friends) belongs to exactly one session, so `allowed_path` must not make
-- it reachable from another session even though the shared root covers it.

local lu = require('luaunit')
local config = require('chat.config')
local util = require('chat.util')
local tools = require('chat.tools')
local storage = require('chat.sessions.storage')
local session_paths = require('chat.session_paths')

TestSessionPaths = {}

function TestSessionPaths:setUp()
  self.test_dir = vim.fn.tempname() .. '_session_paths/'
  vim.fn.mkdir(self.test_dir, 'p')

  self.orig_sessions = storage.sessions
  self.orig_cache_dir = storage.cache_dir
  require('chat.sessions').set_cache_dir(self.test_dir .. 'sessions/')

  self.root = vim.fs.normalize(self.test_dir .. 'root')
  vim.fn.mkdir(self.root, 'p')

  config.setup({
    storage_dir = self.test_dir,
    allowed_path = self.root,
  })
  session_paths.set_session_scope(nil)
end

function TestSessionPaths:tearDown()
  session_paths.set_session_scope(nil)
  storage.sessions = self.orig_sessions
  storage.cache_dir = self.orig_cache_dir
  vim.fn.delete(self.test_dir, 'rf')
end

--- Register a session record directly, bypassing session creation.
---@param id string
---@param cwd string
---@param private boolean?
local function add_session(id, cwd, private)
  storage.sessions[id] = {
    id = id,
    messages = {},
    cwd = cwd,
    cwd_private = private,
  }
end

-- ── ownership ────────────────────────────────────────────────────────────

function TestSessionPaths:test_private_workspace_is_hidden_from_other_sessions()
  local ws_a = self.root .. '/lark-a'
  local ws_b = self.root .. '/lark-b'
  add_session('a', ws_a, true)
  add_session('b', ws_b, true)

  session_paths.set_session_scope('a')
  lu.assertFalse(
    util.is_allowed_path(ws_b .. '/secret.txt'),
    'session a must not reach session b workspace'
  )
  lu.assertTrue(
    util.is_allowed_path(ws_a .. '/mine.txt'),
    'a may always reach its own workspace'
  )
  lu.assertTrue(
    util.is_allowed_path(self.root .. '/project.txt'),
    'the shared root itself stays reachable'
  )
end

function TestSessionPaths:test_workspace_is_hidden_for_every_other_session()
  local ws_b = self.root .. '/lark-b'
  add_session('b', ws_b, true)
  add_session('c', self.root .. '/other', true)

  -- Not only the workspace's owner-to-owner relation: any session that is not
  -- the owner is refused, including one sitting in the shared root.
  session_paths.set_session_scope('c')
  lu.assertFalse(util.is_allowed_path(ws_b))
  lu.assertFalse(util.is_allowed_path(ws_b .. '/nested/file.txt'))
end

function TestSessionPaths:test_shared_cwd_stays_reachable()
  -- Plain sessions share the Neovim cwd; cwd_private is false for them, so
  -- one session must not lock the others out of the tree.
  add_session('a', self.root, false)
  add_session('b', self.root, false)

  session_paths.set_session_scope('a')
  lu.assertTrue(util.is_allowed_path(self.root .. '/file.txt'))
end

function TestSessionPaths:test_shared_private_cwd_is_not_exclusive()
  -- The same workspace handed to two sessions is not exclusive: both keep
  -- access, since neither can be called the sole owner.
  local ws = self.root .. '/shared'
  add_session('a', ws, true)
  add_session('b', ws, true)

  session_paths.set_session_scope('a')
  lu.assertTrue(util.is_allowed_path(ws .. '/file.txt'))
  session_paths.set_session_scope('b')
  lu.assertTrue(util.is_allowed_path(ws .. '/file.txt'))
end

function TestSessionPaths:test_no_scope_applies_the_tree_only()
  local ws_b = self.root .. '/lark-b'
  add_session('b', ws_b, true)

  -- Outside a tool call there is no session to isolate from: config
  -- validation and startup checks must still see the whole allowed tree.
  session_paths.set_session_scope(nil)
  lu.assertIsNil(session_paths.get_session_scope())
  lu.assertTrue(util.is_allowed_path(ws_b .. '/file.txt'))
end

-- ── creation / cwd ownership marking ─────────────────────────────────────

function TestSessionPaths:test_new_with_id_marks_private_workspace()
  local ws = self.root .. '/lark-p2p'
  local id = require('chat.sessions').new_with_id('lark-p2p', ws)
  lu.assertEquals(id, 'lark-p2p')
  lu.assertTrue(storage.sessions['lark-p2p'].cwd_private)
  lu.assertEquals(vim.fs.normalize(ws), storage.sessions['lark-p2p'].cwd)
end

function TestSessionPaths:test_new_with_id_without_cwd_is_shared()
  require('chat.sessions').new_with_id('lark-main')
  lu.assertFalse(storage.sessions['lark-main'].cwd_private)
end

function TestSessionPaths:test_new_marks_shared_cwd()
  local sessions = require('chat.sessions')
  local id = sessions.new()
  lu.assertNotNil(id)
  lu.assertFalse(storage.sessions[id].cwd_private)
end

function TestSessionPaths:test_change_cwd_clears_private_flag()
  local sessions = require('chat.sessions')
  sessions.new_with_id('lark-p2p', self.root .. '/lark-p2p')
  lu.assertTrue(storage.sessions['lark-p2p'].cwd_private)

  -- `/cwd` and PUT /session/:id/cwd point a session at an ordinary project
  -- directory: it belongs to no session exclusively.
  sessions.change_cwd('lark-p2p', self.root .. '/project')
  lu.assertFalse(storage.sessions['lark-p2p'].cwd_private)
end

-- ── scope plumbing ───────────────────────────────────────────────────────

function TestSessionPaths:test_scope_set_and_restore()
  lu.assertIsNil(session_paths.set_session_scope('s1'))
  lu.assertEquals('s1', session_paths.get_session_scope())
  -- returns the previous scope so the caller can restore it
  lu.assertEquals('s1', session_paths.set_session_scope(nil))
  lu.assertIsNil(session_paths.get_session_scope())
  -- empty string is "no scope", not a session id
  session_paths.set_session_scope('')
  lu.assertIsNil(session_paths.get_session_scope())
end

-- ── tool dispatch ────────────────────────────────────────────────────────

function TestSessionPaths:test_tools_call_applies_and_restores_scope()
  local ws_a = self.root .. '/lark-a'
  local ws_b = self.root .. '/lark-b'
  vim.fn.mkdir(ws_a, 'p')
  vim.fn.mkdir(ws_b, 'p')
  vim.fn.writefile({ 'b secret' }, ws_b .. '/secret.txt')
  vim.fn.writefile({ 'a notes' }, ws_a .. '/notes.txt')
  add_session('a', ws_a, true)
  add_session('b', ws_b, true)

  -- session a cannot read session b's workspace
  local denied = tools.call('read_file', {
    filepath = ws_b .. '/secret.txt',
  }, { cwd = self.root, session = 'a' })
  lu.assertNotNil(denied.error)
  lu.assertStrContains(denied.error, 'not allowed')

  -- ... but reaches its own
  local own = tools.call('read_file', {
    filepath = ws_a .. '/notes.txt',
  }, { cwd = self.root, session = 'a' })
  lu.assertNil(own.error)
  lu.assertStrContains(own.content, 'a notes')

  -- session b reading its own file is allowed (the rule is per-session, not
  -- a blanket refusal of workspaces)
  local b_own = tools.call('read_file', {
    filepath = ws_b .. '/secret.txt',
  }, { cwd = self.root, session = 'b' })
  lu.assertNil(b_own.error)

  -- the scope never survives the call
  lu.assertIsNil(session_paths.get_session_scope())
end

function TestSessionPaths:test_tools_call_restores_scope_on_error()
  -- A tool that raises must not leave the scope set for the next call. The
  -- module is injected so the failure is guaranteed rather than depending on
  -- some tool's argument validation.
  package.loaded['chat.tools.boom'] = {
    boom = function()
      error('boom')
    end,
  }
  local ok = pcall(tools.call, 'boom', {}, {
    cwd = self.root,
    session = 'a',
  })
  package.loaded['chat.tools.boom'] = nil

  lu.assertFalse(ok, 'the tool error must propagate to the caller')
  lu.assertIsNil(session_paths.get_session_scope())
end

function TestSessionPaths:test_unknown_tool_leaves_no_scope()
  -- An unknown tool answers with an error table instead of raising, so the
  -- scope has to be restored on that path too.
  local res = tools.call('no_such_tool_at_all', {}, {
    cwd = self.root,
    session = 'a',
  })
  lu.assertNotNil(res.error)
  lu.assertIsNil(session_paths.get_session_scope())
end

function TestSessionPaths:test_write_file_cannot_escape_into_other_workspace()
  local ws_a = self.root .. '/lark-a'
  local ws_b = self.root .. '/lark-b'
  vim.fn.mkdir(ws_a, 'p')
  vim.fn.mkdir(ws_b, 'p')
  add_session('a', ws_a, true)
  add_session('b', ws_b, true)

  local res = tools.call('write_file', {
    filepath = ws_b .. '/pwned.txt',
    action = 'create',
    content = 'x',
  }, { cwd = ws_b, session = 'a' })
  lu.assertNotNil(res.error)
  lu.assertEquals(vim.fn.filereadable(ws_b .. '/pwned.txt'), 0)
end

-- ── recursive search exclusion patterns ──────────────────────────────────

function TestSessionPaths:test_session_exclude_globs_hides_other_workspaces()
  local ws_b = self.root .. '/lark-b'
  add_session('a', self.root .. '/lark-a', true)
  add_session('b', ws_b, true)

  session_paths.set_session_scope('a')
  local globs = session_paths.session_exclude_globs(self.root)
  lu.assertEquals({ '!lark-b/**' }, globs)

  -- a root inside the workspace needs no glob: `is_allowed_path` refuses it
  lu.assertEquals({}, session_paths.session_exclude_globs(self.root .. '/lark-a'))
  lu.assertEquals({}, session_paths.session_exclude_globs(ws_b))
end

function TestSessionPaths:test_session_exclude_globs_without_scope_is_empty()
  add_session('b', self.root .. '/lark-b', true)
  session_paths.set_session_scope(nil)
  lu.assertEquals({}, session_paths.session_exclude_globs(self.root))
end

return TestSessionPaths

