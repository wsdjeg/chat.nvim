-- Coverage for chat.session_paths: a session is confined to the directory it
-- works in. `allowed_path` in the config is the outer tree; at creation time a
-- session narrows it to its own cwd and stores the result in the session cache
-- as `allowed_paths`, so a session in `<cwd_root>/lark-a` reaches that subtree
-- only — neither its sibling nor the shared root above it.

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

-- ── roots derived from the cwd ───────────────────────────────────────────

function TestSessionPaths:test_roots_for_cwd_is_the_cwd_itself()
  -- The configured tree holds many directories; the session gets exactly one —
  -- the directory it works in.
  local ws = self.root .. '/lark-a'
  lu.assertEquals({ ws }, session_paths.roots_for_cwd(ws))
end

function TestSessionPaths:test_roots_for_cwd_follows_a_subdirectory()
  -- A session pointed at a project subdirectory is confined to that
  -- subdirectory, not to the project root.
  local sub = self.root .. '/src'
  lu.assertEquals({ sub }, session_paths.roots_for_cwd(sub))
end

function TestSessionPaths:test_roots_for_cwd_outside_the_tree_is_empty()
  local outside = vim.fs.normalize(self.test_dir .. 'outside')
  lu.assertEquals({}, session_paths.roots_for_cwd(outside))
end

function TestSessionPaths:test_roots_for_cwd_rejects_directory_prefix_trick()
  -- `/root-project` is not inside `/root`: the boundary check is on whole
  -- directory names, not on a raw string prefix.
  local sibling = self.root .. '-project'
  lu.assertEquals({}, session_paths.roots_for_cwd(sibling))
end

function TestSessionPaths:test_roots_for_cwd_with_empty_config_is_empty()
  config.setup({ allowed_path = '' })
  lu.assertEquals({}, session_paths.roots_for_cwd(self.root .. '/lark-a'))
end

function TestSessionPaths:test_roots_for_cwd_nil_and_empty()
  lu.assertEquals({}, session_paths.roots_for_cwd(nil))
  lu.assertEquals({}, session_paths.roots_for_cwd(''))
end

-- ── session creation records the roots ───────────────────────────────────

function TestSessionPaths:test_new_session_records_its_own_directory()
  local cwd = vim.fs.normalize(vim.fn.getcwd())
  config.setup({ allowed_path = { self.root, cwd } })

  local id = require('chat.sessions').new()
  lu.assertNotNil(id)
  lu.assertEquals({ cwd }, storage.sessions[id].allowed_paths)
end

function TestSessionPaths:test_new_session_outside_the_tree_records_nothing()
  config.setup({ allowed_path = self.root })

  local cwd = vim.fs.normalize(vim.fn.getcwd())
  local id = require('chat.sessions').new()
  lu.assertNotNil(id)
  -- The Neovim cwd is outside the configured tree, so the narrowed list is
  -- empty — the session may touch nothing.
  lu.assertNotEquals(cwd, self.root)
  lu.assertEquals({}, storage.sessions[id].allowed_paths)
end

function TestSessionPaths:test_new_with_id_marks_private_workspace()
  local ws = self.root .. '/lark-p2p'
  local id = require('chat.sessions').new_with_id('lark-p2p', ws)
  lu.assertEquals(id, 'lark-p2p')
  lu.assertTrue(storage.sessions['lark-p2p'].cwd_private)
  lu.assertEquals(vim.fs.normalize(ws), storage.sessions['lark-p2p'].cwd)
  lu.assertEquals({ ws }, storage.sessions['lark-p2p'].allowed_paths)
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

function TestSessionPaths:test_allowed_paths_is_an_array_in_the_cache()
  local ws = self.root .. '/lark-persist'
  vim.fn.mkdir(ws, 'p')
  require('chat.sessions').new_with_id('lark-persist', ws)
  lu.assertTrue(storage.write_cache('lark-persist'))

  local content = table.concat(
    vim.fn.readfile(storage.cache_dir .. 'lark-persist.json'),
    '\n'
  )
  local decoded = vim.json.decode(content)
  lu.assertIsTable(decoded.allowed_paths)
  lu.assertEquals({ ws }, decoded.allowed_paths)
end

function TestSessionPaths:test_change_cwd_recomputes_allowed_paths()
  local sessions = require('chat.sessions')
  local ws = self.root .. '/lark-p2p'
  local other = self.root .. '/project'
  vim.fn.mkdir(ws, 'p')
  vim.fn.mkdir(other, 'p')

  sessions.new_with_id('lark-p2p', ws)
  lu.assertEquals({ ws }, storage.sessions['lark-p2p'].allowed_paths)

  -- `/cwd` and PUT /session/:id/cwd move the jail with the directory.
  sessions.change_cwd('lark-p2p', other)
  lu.assertEquals({ other }, storage.sessions['lark-p2p'].allowed_paths)
  lu.assertFalse(storage.sessions['lark-p2p'].cwd_private)
end

function TestSessionPaths:test_change_cwd_to_outside_the_tree_clears_roots()
  local sessions = require('chat.sessions')
  local ws = self.root .. '/lark-p2p'
  local outside = vim.fs.normalize(self.test_dir .. 'outside')
  vim.fn.mkdir(ws, 'p')
  vim.fn.mkdir(outside, 'p')

  sessions.new_with_id('lark-p2p', ws)
  lu.assertEquals({ ws }, storage.sessions['lark-p2p'].allowed_paths)

  sessions.change_cwd('lark-p2p', outside)
  lu.assertEquals({}, storage.sessions['lark-p2p'].allowed_paths)
end

-- ── confinement ──────────────────────────────────────────────────────────

function TestSessionPaths:test_sibling_workspace_is_not_reachable()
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
end

function TestSessionPaths:test_shared_root_above_the_session_is_not_reachable()
  -- The shared root is the configured tree, not the session's directory: a
  -- session sitting in `<root>/lark-a` works in that subtree only.
  local ws_a = self.root .. '/lark-a'
  add_session('a', ws_a, true)

  session_paths.set_session_scope('a')
  lu.assertFalse(util.is_allowed_path(self.root .. '/project.txt'))
  lu.assertFalse(util.is_allowed_path(self.root))
  lu.assertTrue(util.is_allowed_path(ws_a .. '/nested/file.txt'))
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

function TestSessionPaths:test_session_without_roots_reaches_nothing()
  -- A session created in a directory the config does not allow has an empty
  -- `allowed_paths`: even the configured tree stays out of reach.
  local outside = vim.fs.normalize(self.test_dir .. 'outside')
  add_session('o', outside, false)
  storage.sessions['o'].allowed_paths = {}

  session_paths.set_session_scope('o')
  lu.assertFalse(util.is_allowed_path(self.root .. '/file.txt'))
end

-- ── the session list is the authority for a tool call ────────────────────

function TestSessionPaths:test_is_allowed_path_takes_the_session_explicitly()
  -- The tool passes its own session, so the answer must not depend on the
  -- scope being set: `is_allowed_path(path, ctx.session)` is the call shape.
  local ws_a = self.root .. '/lark-a'
  local ws_b = self.root .. '/lark-b'
  add_session('a', ws_a, true)
  add_session('b', ws_b, true)

  session_paths.set_session_scope(nil)
  lu.assertIsNil(session_paths.get_session_scope())
  lu.assertTrue(util.is_allowed_path(ws_a .. '/notes.txt', 'a'))
  lu.assertFalse(util.is_allowed_path(ws_b .. '/secret.txt', 'a'))
  lu.assertTrue(util.is_allowed_path(ws_b .. '/secret.txt', 'b'))
end

function TestSessionPaths:test_configured_tree_grants_nothing_inside_a_session()
  -- `allowed_path` only decides what a session may be granted when it is
  -- created. A directory the configured tree covers but the session's own list
  -- does not hold is refused.
  local ws = self.root .. '/project'
  add_session('s', ws, true)
  storage.sessions['s'].allowed_paths = { ws }

  session_paths.set_session_scope(nil)
  lu.assertTrue(util.is_allowed_path(ws .. '/main.lua', 's'))
  lu.assertFalse(util.is_allowed_path(self.root .. '/other.txt', 's'))
  lu.assertFalse(util.is_allowed_path(ws:gsub('/project$', '/project2'), 's'))
end

function TestSessionPaths:test_session_list_is_exactly_its_own_directory()
  -- The documented example: a session created in `<root>/foo/abc` carries
  -- `{'<root>/foo/abc'}` and therefore reaches that subtree only.
  local abc = self.root .. '/foo/abc'
  vim.fn.mkdir(abc, 'p')
  vim.fn.mkdir(self.root .. '/foo/other', 'p')
  vim.fn.writefile({ 'mine' }, abc .. '/mine.txt')
  vim.fn.writefile({ 'theirs' }, self.root .. '/foo/other/theirs.txt')

  local id = require('chat.sessions').new_with_id('session-abc', abc)
  lu.assertEquals({ abc }, storage.sessions[id].allowed_paths)

  session_paths.set_session_scope(nil)
  lu.assertTrue(util.is_allowed_path(abc .. '/mine.txt', id))
  lu.assertFalse(util.is_allowed_path(self.root .. '/foo/other/theirs.txt', id))
  lu.assertFalse(util.is_allowed_path(self.root .. '/foo', id))
end

function TestSessionPaths:test_empty_list_denies_everything()
  -- A cwd outside the configured roots yields an empty list, and an empty list
  -- is a real answer: the configured tree is not a fallback for the session.
  local outside = vim.fs.normalize(self.test_dir .. 'outside')
  add_session('o', outside, false)
  storage.sessions['o'].allowed_paths = {}

  session_paths.set_session_scope(nil)
  lu.assertFalse(util.is_allowed_path(self.root .. '/file.txt', 'o'))
  lu.assertFalse(util.is_allowed_path(outside .. '/file.txt', 'o'))
end

function TestSessionPaths:test_no_session_falls_back_to_the_configured_tree()
  -- Only the absence of a session leaves the tree in charge (config
  -- validation, startup, `add_allowed_path`).
  local ws = self.root .. '/lark-a'
  add_session('a', ws, true)

  session_paths.set_session_scope(nil)
  lu.assertTrue(util.is_allowed_path(self.root .. '/file.txt'))
  lu.assertTrue(util.is_allowed_path(self.root .. '/file.txt', nil))
  lu.assertTrue(util.is_allowed_path(self.root .. '/file.txt', 'no-such-session'))
end

function TestSessionPaths:test_recorded_roots_win_over_a_derived_answer()
  -- A stored snapshot is what the session keeps: even if the config tree grows
  -- later, a session does not silently inherit it.
  local ws = self.root .. '/lark-frozen'
  add_session('f', ws, true)
  storage.sessions['f'].allowed_paths = { ws }

  local other = self.root .. '/lark-new'
  session_paths.set_session_scope('f')
  lu.assertFalse(util.is_allowed_path(other .. '/file.txt'))
  lu.assertTrue(util.is_allowed_path(ws .. '/file.txt'))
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
  lu.assertTrue(util.is_allowed_path(self.root .. '/file.txt'))
end

-- ── session_roots lookup ─────────────────────────────────────────────────

function TestSessionPaths:test_session_roots_for_unknown_session_is_nil()
  lu.assertIsNil(session_paths.session_roots('no-such-session'))
  lu.assertIsNil(session_paths.session_roots(''))
  lu.assertIsNil(session_paths.session_roots(nil))
end

function TestSessionPaths:test_session_roots_without_cwd_is_nil()
  -- A synthetic record that carries neither roots nor a directory has nothing
  -- to narrow by; narrowing it to the empty set would deny every path.
  storage.sessions['synth'] = { id = 'synth', messages = {} }
  lu.assertIsNil(session_paths.session_roots('synth'))
end

function TestSessionPaths:test_session_roots_falls_back_to_the_cwd()
  -- A cache file written before the field existed is migrated on the spot.
  local ws = self.root .. '/lark-old'
  add_session('old', ws, true)
  lu.assertEquals({ ws }, session_paths.session_roots('old'))
end

function TestSessionPaths:test_session_roots_uses_the_recorded_list()
  local ws = self.root .. '/lark-rec'
  add_session('rec', ws, true)
  storage.sessions['rec'].allowed_paths = { self.root .. '/one', self.root .. '/two' }
  lu.assertEquals(
    { self.root .. '/one', self.root .. '/two' },
    session_paths.session_roots('rec')
  )
end

function TestSessionPaths:test_session_roots_defaults_to_the_scope()
  local ws = self.root .. '/lark-scoped'
  add_session('scoped', ws, true)
  session_paths.set_session_scope('scoped')
  lu.assertEquals({ ws }, session_paths.session_roots())
end

function TestSessionPaths:test_is_outside_session_roots()
  local ws = self.root .. '/lark-iso'
  add_session('iso', ws, true)

  session_paths.set_session_scope('iso')
  lu.assertTrue(session_paths.is_outside_session_roots(self.root .. '/x'))
  lu.assertFalse(session_paths.is_outside_session_roots(ws .. '/x'))

  -- Unknown session: no roots to narrow by, so nothing is "outside".
  lu.assertFalse(session_paths.is_outside_session_roots(self.root .. '/x', 'nope'))

  -- No scope at all: same answer — the tree is the only rule then.
  session_paths.set_session_scope(nil)
  lu.assertFalse(session_paths.is_outside_session_roots(self.root .. '/x'))
end

-- ── push the roots to the session record ─────────────────────────────────

function TestSessionPaths:test_set_session_roots_records_the_list()
  local ws = self.root .. '/lark-set'
  add_session('set', ws, true)
  local roots = session_paths.set_session_roots('set', ws)
  lu.assertEquals({ ws }, roots)
  lu.assertEquals({ ws }, storage.sessions['set'].allowed_paths)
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

function TestSessionPaths:test_tool_call_cannot_reach_the_shared_root()
  -- A session whose cwd sits in a workspace cannot use the shared root as a
  -- stepping stone, even though the configured tree covers it.
  local ws = self.root .. '/lark-only'
  vim.fn.mkdir(ws, 'p')
  vim.fn.writefile({ 'shared' }, self.root .. '/shared.txt')
  add_session('only', ws, true)

  local res = tools.call('read_file', {
    filepath = self.root .. '/shared.txt',
  }, { cwd = ws, session = 'only' })
  lu.assertNotNil(res.error)
  lu.assertStrContains(res.error, 'not allowed')
end

-- ── recursive search exclusion patterns ──────────────────────────────────

function TestSessionPaths:test_session_exclude_globs_hides_other_workspaces()
  local ws_b = self.root .. '/lark-b'
  add_session('a', self.root .. '/lark-a', true)
  add_session('b', ws_b, true)

  session_paths.set_session_scope('a')
  local globs = session_paths.session_exclude_globs(self.root)
  lu.assertEquals({ '!lark-b/**' }, globs)

  -- a root below the workspace needs no glob: the per-session roots already
  -- refuse the sibling
  lu.assertEquals({}, session_paths.session_exclude_globs(self.root .. '/lark-a'))
  lu.assertEquals({}, session_paths.session_exclude_globs(ws_b))
end

function TestSessionPaths:test_session_exclude_globs_without_scope_is_empty()
  add_session('b', self.root .. '/lark-b', true)
  session_paths.set_session_scope(nil)
  lu.assertEquals({}, session_paths.session_exclude_globs(self.root))
end

return TestSessionPaths

