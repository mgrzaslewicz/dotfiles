-- `<F3>`: IntelliJ Go to Declaration or Usages (Ctrl+B / Cmd+B). On a usage it goes to the declaration (several
-- open in a picker); on the declaration itself it shows the usages: one is jumped to, several open in a picker, none
-- is said. "On the declaration" means a definition the server answers holds the cursor; a server with no definition
-- is taken as being on it. The declaration is dropped from the usages, as some servers list it even when asked not to.
-- Plain definition, unlike `grd`, which resolves an override to the interface method. Language-agnostic.
-- Tests: tests/test_declaration_or_usages.lua.

local implementations = require 'custom.implementations'

local M = {}

--- Whether `pos` in `uri` is on the declaration: a definition holds it, or there is no definition.
---@param definitions table[] Location or LocationLink results
---@param uri string
---@param pos {line: integer, character: integer} 0-based, utf-16
---@return boolean
function M.on_declaration(definitions, uri, pos)
  if #definitions == 0 then return true end
  for _, raw in ipairs(definitions) do
    local loc = implementations.normalize(raw)
    if loc.uri == uri and implementations.contains(loc.range, pos) then return true end
  end
  return false
end

local function go(locations, title)
  if #locations == 1 then
    vim.lsp.util.show_document(locations[1], 'utf-16', { focus = true })
  else
    implementations.pick(locations, title)
  end
end

--- Goes to the declaration of the word under the cursor, or shows its usages when on the declaration.
function M.go()
  local word = vim.fn.expand '<cword>'
  local params = vim.lsp.util.make_position_params(0, 'utf-16')
  local uri, pos = params.textDocument.uri, params.position
  implementations.request_all('textDocument/definition', params, function(definitions)
    if not M.on_declaration(definitions, uri, pos) then return go(implementations.merge { definitions }, ('Declarations of %s'):format(word)) end
    local at = vim.tbl_extend('force', params, { context = { includeDeclaration = false } })
    implementations.request_all('textDocument/references', at, function(references)
      local usages = vim.tbl_filter(
        function(loc) return not (loc.uri == uri and implementations.contains(loc.range, pos)) end,
        implementations.merge { references }
      )
      for _, raw in ipairs(definitions) do
        local decl = implementations.normalize(raw)
        usages = vim.tbl_filter(function(loc) return not (loc.uri == decl.uri and vim.deep_equal(loc.range.start, decl.range.start)) end, usages)
      end
      if #usages == 0 then return vim.notify(('No usages of %s'):format(word), vim.log.levels.INFO) end
      go(usages, ('Usages of %s'):format(word))
    end)
  end)
end

return M
