local packages = require 'custom.packages'
local eq = MiniTest.expect.equality

local T = MiniTest.new_set()

local tools_text = table.concat({
  'M.mason = {',
  '  -- Python, started by enabling `pyright` in `servers` (init.lua).',
  "  { 'pyright', version = '1.1.414' },",
  "  { 'kotlin-lsp', version = 'kotlin-lsp/v263.7084.0' },",
  '}',
  '',
}, '\n')

T['set_pin changes only the named version'] = function()
  local expected = tools_text:gsub("'1%.1%.414'", "'1.2.0'")
  eq(packages.set_pin(tools_text, 'pyright', '1.2.0'), expected)
end

T['set_pin keeps a name that is a prefix of another'] = function()
  local text = "  { 'kotlin', version = '1' },\n  { 'kotlin-lsp', version = '2' },\n"
  eq(packages.set_pin(text, 'kotlin', '3'), "  { 'kotlin', version = '3' },\n  { 'kotlin-lsp', version = '2' },\n")
end

T['set_pin refuses an unknown tool'] = function() eq(pcall(packages.set_pin, tools_text, 'nope', '1.0.0'), false) end

T['is_major flags a changed major, or a changed minor below 1.0'] = function()
  eq(packages.is_major('v1.63.0', 'v2.0.0'), true)
  eq(packages.is_major('0.4.4', '0.5.0'), true)
  eq(packages.is_major('1.1.414', '1.2.0'), false)
  eq(packages.is_major('0.4.4', '0.4.5'), false)
  eq(packages.is_major('v2.6.0', 'v2.7.1'), false)
end

T['pin_changes lists only pins whose version moved'] = function()
  local old = { { 'pyright', version = '1.1.414' }, { 'stylua', version = 'v2.6.0' } }
  local new = { { 'pyright', version = '2.0.0' }, { 'stylua', version = 'v2.6.0' } }
  eq(packages.pin_changes(old, new), { { name = 'pyright', from = '1.1.414', to = '2.0.0', major = true } })
end

T['plugin_changes lists moved and new revisions, sorted by name'] = function()
  local old = { LuaSnip = { rev = 'aaaaaaaa11' }, ['blink.cmp'] = { rev = 'bbbbbbbb22' } }
  local new = { LuaSnip = { rev = 'cccccccc33' }, ['blink.cmp'] = { rev = 'bbbbbbbb22' }, ['new.nvim'] = { rev = 'dddddddd44' } }
  eq(packages.plugin_changes(old, new), {
    { name = 'LuaSnip', from = 'aaaaaaaa11', to = 'cccccccc33' },
    { name = 'new.nvim', from = nil, to = 'dddddddd44' },
  })
end

T['newest_tag picks the highest version by number, not by text'] = function()
  local tags = {
    'kotlin-lsp/v263.7084.0',
    'kotlin-lsp/v9.1.0',
    'kotlin-lsp/v271.2085.0',
    'kotlin-lsp/v0.253.10629',
    'kotlin-lsp/v262.7569.0-copy',
    'pycharm/999.1.1',
  }
  eq(packages.newest_tag(tags, 'kotlin-lsp/v'), 'kotlin-lsp/v271.2085.0')
end

T['newest_tag ignores tags that do not match the prefix and pattern'] = function()
  eq(packages.newest_tag({ 'other/v1.0.0', 'kotlin-lsp/v1.0.0-rc1' }, 'kotlin-lsp/v'), nil)
end

T['missing_download names the first download that is gone'] = function()
  local statuses = { ['https://x/ok'] = 200, ['https://x/gone'] = 404 }
  local function status(url) return statuses[url] end
  eq(packages.missing_download({ 'https://x/ok', 'https://x/gone' }, status), 'https://x/gone')
  eq(packages.missing_download({ 'https://x/ok' }, status), nil)
  eq(packages.missing_download({}, status), nil)
end

T['missing_download does not take a failed connection or server error for a missing file'] = function()
  for _, code in ipairs { 0, 403, 500, 503 } do
    eq(packages.missing_download({ 'https://x/a' }, function() return code end), nil)
  end
end

T['report writes one line per change, short revisions, major flagged'] = function()
  local body = packages.report(
    { { name = 'jdtls', from = 'v1.63.0', to = 'v2.0.0', major = true } },
    { { name = 'LuaSnip', from = 'aaaaaaaa11', to = 'cccccccc33' }, { name = 'new.nvim', to = 'dddddddd44' } }
  )
  eq(
    body,
    table.concat({
      '- plugin LuaSnip: aaaaaaaa → cccccccc',
      '- plugin new.nvim: new → dddddddd',
      '- mason jdtls: v1.63.0 → v2.0.0 (major)',
    }, '\n')
  )
end

T['dropped_plugins lists plugins missing from the new lockfile, sorted'] = function()
  local old = { b = { rev = '1' }, a = { rev = '2' }, c = { rev = '3' } }
  local new = { c = { rev = '4' }, d = { rev = '5' } }
  eq(packages.dropped_plugins(old, new), { 'a', 'b' })
  eq(packages.dropped_plugins(old, vim.tbl_extend('force', old, new)), {})
end

-- tests/bin/git: a fake "real" git later on PATH fails to connect a number of times (counted in a file), then succeeds.
local function run_git_wrapper(failures, stderr)
  local dir = vim.fn.tempname()
  vim.fn.mkdir(dir .. '/real', 'p')
  local count = dir .. '/count'
  local fake = dir .. '/real/git'
  vim.fn.writefile({
    '#!/usr/bin/env bash',
    ('n=$(cat %q 2>/dev/null || echo 0); echo $((n + 1)) > %q'):format(count, count),
    ('if [ "$n" -lt %d ]; then echo %q >&2; exit 128; fi'):format(failures, stderr),
    'echo "out $*"',
  }, fake)
  vim.fn.setfperm(fake, 'rwxr-xr-x')
  local wrapper = vim.fn.fnamemodify('tests/bin', ':p'):gsub('/$', '')
  local result = vim
    .system({ 'git', 'clone', 'x' }, { env = { PATH = wrapper .. ':' .. dir .. '/real:' .. vim.env.PATH, GIT_RETRY_DELAY = '0' }, text = true })
    :wait()
  return result, tonumber(vim.fn.readfile(count)[1])
end

T['git wrapper retries a failed connection, passes stdout through'] = function()
  local result, calls = run_git_wrapper(2, "fatal: unable to access 'https://github.com/a/b/': Failed to connect to github.com port 443")
  eq({ result.code, result.stdout, calls }, { 0, 'out clone x\n', 3 })
end

T['git wrapper does not retry other failures'] = function()
  local result, calls = run_git_wrapper(5, 'fatal: not a git repository')
  eq({ result.code, result.stderr, calls }, { 128, 'fatal: not a git repository\n', 1 })
end

T['git wrapper gives up after its attempts'] = function()
  local result, calls = run_git_wrapper(99, 'fatal: Could not resolve host: github.com')
  eq({ result.code, calls }, { 128, 4 })
end

return T
