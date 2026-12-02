-- `<F3>`: IntelliJ Go to Declaration or Usages. On a usage it goes to the declaration; on the declaration it shows the
-- usages. Pure choice in custom.declaration_or_usages; the keymap is checked in a child nvim with a fake server.
local helpers = require 'tests.helpers'
local M = require 'custom.declaration_or_usages'
local eq = MiniTest.expect.equality

local function at(line, character) return { line = line, character = character } end
local function range(line, character) return { start = at(line, character), ['end'] = at(line, character + 3) } end

local T = MiniTest.new_set()

T['on_declaration()'] = MiniTest.new_set()

T['on_declaration()']['is true when a definition holds the cursor'] = function()
  eq(M.on_declaration({ { uri = 'file:///a', range = range(0, 4) } }, 'file:///a', at(0, 6)), true)
end

T['on_declaration()']['reads LocationLinks'] = function()
  local link = { targetUri = 'file:///a', targetRange = range(0, 0), targetSelectionRange = range(0, 4) }
  eq(M.on_declaration({ link }, 'file:///a', at(0, 5)), true)
end

T['on_declaration()']['is false on a usage: the definition is elsewhere in the file or in another file'] = function()
  eq(M.on_declaration({ { uri = 'file:///a', range = range(0, 4) } }, 'file:///a', at(2, 10)), false)
  eq(M.on_declaration({ { uri = 'file:///b', range = range(2, 10) } }, 'file:///a', at(2, 10)), false)
end

T['on_declaration()']['is true without definitions: the usages are all there is to show'] = function() eq(M.on_declaration({}, 'file:///a', at(0, 0)), true) end

local child = helpers.new_child()

T['<F3>'] = MiniTest.new_set {
  hooks = {
    pre_case = function()
      child.start()
      local root = helpers.tree { ['Foo.kt'] = 'val foo = 1\n\nval bar = foo\n\n\nfoo + 1\n' }
      child.cmd('edit ' .. root .. '/Foo.kt')
      child.lua [=[
        local uri = vim.uri_from_bufnr(0)
        local function loc(l, c) return { uri = uri, range = { start = { line = l, character = c }, ['end'] = { line = l, character = c + 3 } } } end
        _G.loc = loc
        -- Like some servers, it lists the declaration even when asked not to.
        _G.usages = { loc(0, 4), loc(2, 10), loc(5, 0) }
        _G.fake_handlers = {
          ['textDocument/definition'] = function() return { loc(0, 4) } end,
          ['textDocument/references'] = function() return _G.usages end,
        }
        _G.picked = nil
        require('custom.implementations').pick = function(locations, title) _G.picked = { locations = locations, title = title } end
      ]=]
      helpers.start_fake_server(child, { definitionProvider = true, referencesProvider = true })
    end,
    post_case = function() child.stop() end,
  },
}

local function cursor_at(row, col)
  child.lua(('vim.wait(2000, function() local c = vim.api.nvim_win_get_cursor(0) return c[1] == %d and c[2] == %d end)'):format(row, col))
  eq(child.lua_get 'vim.api.nvim_win_get_cursor(0)', { row, col })
end

T['<F3>']['on a usage goes to the declaration'] = function()
  child.lua [=[ vim.api.nvim_win_set_cursor(0, { 6, 1 }) ]=]
  child.type_keys '<F3>'
  cursor_at(1, 4)
end

T['<F3>']['on the declaration shows its usages, the declaration left out'] = function()
  child.lua [=[ vim.api.nvim_win_set_cursor(0, { 1, 5 }) ]=]
  child.type_keys '<F3>'
  child.lua [=[ vim.wait(2000, function() return _G.picked ~= nil end) ]=]
  eq(child.lua_get '_G.picked', { locations = child.lua_get '{ _G.loc(2, 10), _G.loc(5, 0) }', title = 'Usages of foo' })
end

T['<F3>']['on the declaration with one usage goes to it'] = function()
  child.lua [=[
    _G.usages = { _G.loc(0, 4), _G.loc(5, 0) }
    vim.api.nvim_win_set_cursor(0, { 1, 5 })
  ]=]
  child.type_keys '<F3>'
  cursor_at(6, 0)
end

T['<F3>']['on the declaration without usages says so and stays'] = function()
  child.lua [=[
    _G.usages = { _G.loc(0, 4) }
    vim.api.nvim_win_set_cursor(0, { 1, 5 })
  ]=]
  child.cmd 'messages clear'
  child.type_keys '<F3>'
  child.lua [=[ vim.wait(2000, function() return vim.fn.execute('messages'):match('No usages') ~= nil end) ]=]
  eq(child.lua_get "vim.fn.execute('messages'):match('No usages of foo') ~= nil", true)
  eq(child.lua_get 'vim.api.nvim_win_get_cursor(0)', { 1, 5 })
end

return T
