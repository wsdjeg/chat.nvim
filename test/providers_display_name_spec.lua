-- Coverage for the `display_name` field of the built-in providers.
--
-- Every provider module in `lua/chat/providers/` declares a readable name, so
-- the prompt window title, the picker row, the `GET /providers` listing and
-- the `/status` reply never fall back to the module name. The module name
-- stays the key in sessions, `api_key`, key rotation, quota snapshots and the
-- `/provider <name>` argument (see chat.providers.display_name).
local lu = require('luaunit')

TestProviderDisplayNames = {}

--- Every provider module found on the runtime path, loaded or not.
--- @return table[] { name = string, module = table|nil }
local function built_in_providers()
  local provider_list = require('chat.providers')
  local entries = {}
  for _, name in ipairs(provider_list.list()) do
    local ok, module = pcall(require, 'chat.providers.' .. name)
    table.insert(entries, {
      name = name,
      module = ok and type(module) == 'table' and module or nil,
    })
  end
  return entries
end

function TestProviderDisplayNames:test_every_built_in_provider_declares_a_display_name()
  local entries = built_in_providers()
  lu.assertTrue(#entries > 0, 'no provider modules found on the runtime path')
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

return TestProviderDisplayNames

