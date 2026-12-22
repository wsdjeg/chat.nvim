-- Coverage for the `display_name` field of the built-in providers.
--
-- Every provider module in this repository's `lua/chat/providers/` declares a
-- readable name, so the prompt window title, the picker row, the
-- `GET /providers` listing and the `/status` reply never fall back to the
-- module name. The module name stays the key in sessions, `api_key`, key
-- rotation, quota snapshots and the `/provider <name>` argument (see
-- chat.providers.display_name).
--
-- `docs/providers.md` is checked too: its `### N. <name>` headings are what a
-- reader sees in the table of contents, so a heading that disagrees with the
-- field the UI prints is the same drift, one layer up.
--
-- The provider list comes from this checkout, not from
-- `chat.providers.list()`: that one walks the runtime path, so a second copy
-- of chat.nvim installed in a user's plugin directory (or a private provider
-- dropped into `~/.config/nvim/lua/chat/providers/`) would be counted as a
-- built-in and compared against a docs file it has no section in. The spec
-- exists to keep *this* repository's providers and *this* repository's docs in
-- step, so both sides are resolved from the repository root.
local lu = require('luaunit')

TestProviderDisplayNames = {}

--- Repository root, derived from this file's own location.
---
--- `make test` runs from the repository root, but the specs also get run
--- directly; anchoring on the file keeps the directory listing and the docs
--- read independent of the working directory.
--- @return string
local function repo_root()
  local src = debug.getinfo(1, 'S').source
  if src:sub(1, 1) == '@' then
    src = src:sub(2)
  end
  -- <root>/test/providers_display_name_spec.lua -> <root>
  return vim.fs.dirname(vim.fs.dirname(vim.fn.fnamemodify(src, ':p')))
end

--- Every provider module shipped in this repository, loaded or not.
---
--- Enumerating the directory instead of the runtime path is the point: only
--- files that live in this checkout are built-in providers.
--- @return table[] { name = string, module = table|nil }
local function built_in_providers()
  local dir = repo_root() .. '/lua/chat/providers'
  local entries = {}
  for _, file in ipairs(vim.fn.glob(dir .. '/*.lua', true, true)) do
    local name = vim.fn.fnamemodify(file, ':t:r')
    if name ~= '' then
      local ok, module = pcall(require, 'chat.providers.' .. name)
      table.insert(entries, {
        name = name,
        module = ok and type(module) == 'table' and module or nil,
      })
    end
  end
  table.sort(entries, function(a, b)
    return a.name < b.name
  end)
  return entries
end

--- Read the `### N. <title>` headings of the "Built-in Providers" section of
--- docs/providers.md together with the module each section configures.
---
--- The heading carries the display name, the `provider = '<module>'` line
--- inside the section carries the module name, so the pairing has to come from
--- the document itself: the sections are not in alphabetical order.
---
--- @return table[]|nil { number = integer, title = string, name = string } —
---   nil when the docs are not present (a packaged install ships no docs/)
local function documented_providers()
  local path = repo_root() .. '/docs/providers.md'
  if vim.fn.filereadable(path) == 0 then
    return nil
  end

  local lines = vim.fn.readfile(path)
  local entries = {}
  local inside, current = false, nil

  for _, line in ipairs(lines) do
    if line:match('^## ') then
      inside = line:match('^## Built%-in Providers') ~= nil
      current = nil
    elseif inside then
      local number, title = line:match('^### (%d+)%. (.+)$')
      if number then
        current = { number = tonumber(number), title = vim.trim(title) }
        table.insert(entries, current)
      elseif current and not current.name then
        current.name = line:match("^provider = '([%w_]+)'")
      end
    end
  end

  return entries
end

function TestProviderDisplayNames:test_every_built_in_provider_declares_a_display_name()
  local entries = built_in_providers()
  lu.assertTrue(#entries > 0, 'no provider modules found in lua/chat/providers')
  for _, entry in ipairs(entries) do
    lu.assertNotNil(entry.module, entry.name .. ' should load')
    local shown = entry.module.display_name
    lu.assertEquals('string', type(shown), entry.name .. ' declares a display_name')
    lu.assertNotEquals('', vim.trim(shown), entry.name .. ' display_name is not blank')
  end
end

function TestProviderDisplayNames:test_display_names_are_unique()
  -- Two providers reading the same in the picker would be a coin flip for a
  -- user who picks by the label, so every name has to be distinct.
  local seen = {}
  for _, entry in ipairs(built_in_providers()) do
    local shown = entry.module and entry.module.display_name
    if type(shown) == 'string' then
      lu.assertNil(seen[shown], 'duplicate display_name: ' .. shown)
      seen[shown] = entry.name
    end
  end
end

function TestProviderDisplayNames:test_display_name_differs_from_the_module_name()
  -- A name equal to the module name would be pointless decoration: the field
  -- exists so a pill reads better than `aliyuncs_coding_plan_anthropic`.
  for _, entry in ipairs(built_in_providers()) do
    local shown = entry.module and entry.module.display_name
    if type(shown) == 'string' then
      lu.assertNotEquals(entry.name, shown, entry.name .. ' has a readable name')
    end
  end
end

function TestProviderDisplayNames:test_display_name_stays_within_the_title_bar_budget()
  -- The pill sits in the prompt window title next to the model, the reasoning
  -- effort and the cwd. The longest built-in name (`Bailian Coding Plan
  -- (Anthropic)`, 32 chars) is the accepted ceiling; anything longer would
  -- push the model pill out of an 80-column window.
  for _, entry in ipairs(built_in_providers()) do
    local shown = entry.module and entry.module.display_name
    if type(shown) == 'string' then
      lu.assertTrue(
        #shown <= 32,
        string.format(
          '%s display_name is %d chars, over the 32-char ceiling',
          entry.name,
          #shown
        )
      )
    end
  end
end

function TestProviderDisplayNames:test_docs_heading_matches_the_display_name()
  -- The docs section title is the first place a user meets a provider, so it
  -- has to read exactly like the pill, the picker row and `GET /providers`.
  local documented = documented_providers()
  if not documented then
    return
  end

  local provider_list = require('chat.providers')
  lu.assertEquals(
    #documented,
    #built_in_providers(),
    'docs/providers.md should have one section per built-in provider'
  )

  for _, entry in ipairs(documented) do
    lu.assertNotNil(entry.name, entry.title .. ' should configure a provider')
    lu.assertEquals(
      provider_list.display_name(entry.name),
      entry.title,
      string.format(
        'docs/providers.md section %d (%s) is titled %q',
        entry.number,
        entry.name,
        entry.title
      )
    )
  end
end

function TestProviderDisplayNames:test_docs_sections_are_numbered_in_order()
  local documented = documented_providers()
  if not documented then
    return
  end
  for index, entry in ipairs(documented) do
    lu.assertEquals(index, entry.number, entry.title .. ' is numbered out of order')
  end
end

return TestProviderDisplayNames

