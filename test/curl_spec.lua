local lu = require('luaunit')
local curl = require('chat.curl')

TestCurl = {}

function TestCurl:test_errors_table()
  lu.assertEquals(curl.ERRORS[6], "Couldn't resolve host. Check your network connection.")
  lu.assertEquals(curl.ERRORS[28], 'Operation timeout. The server took too long to respond.')
  lu.assertStrContains(curl.ERRORS[22], '400')
end

function TestCurl:test_get_error_message()
  lu.assertEquals(curl.get_error_message(6), curl.ERRORS[6])
  lu.assertNil(curl.get_error_message(999))
end

function TestCurl:test_error_codes_used_by_protocols()
  -- anthropic/gemini 之前各自维护本地 CURL_ERRORS 表，
  -- 现已统一委托 curl.get_error_message。确保所有依赖的错误码都有映射。
  for _, code in ipairs({ 6, 7, 22, 28, 35, 52, 56, 92 }) do
    lu.assertNotNil(curl.get_error_message(code), 'missing mapping for curl code ' .. code)
  end
end

function TestCurl:test_http2_stream_error_is_mapped()
  -- 92 = CURLE_HTTP2_STREAM: the h2 stream was reset mid-response. Without a
  -- mapping the user only sees the generic "Run `curl --help`" fallback.
  lu.assertNotNil(curl.get_error_message(92))
  lu.assertStrContains(curl.get_error_message(92), 'HTTP/2')
end

function TestCurl:test_is_retryable_error()
  lu.assertTrue(curl.is_retryable_error(6))
  lu.assertTrue(curl.is_retryable_error(7))
  lu.assertTrue(curl.is_retryable_error(28))
  lu.assertTrue(curl.is_retryable_error(35))
  lu.assertTrue(curl.is_retryable_error(52))
  lu.assertTrue(curl.is_retryable_error(56))
  -- a reset h2 stream is transient: the connection itself is healthy
  lu.assertTrue(curl.is_retryable_error(92))
  lu.assertFalse(curl.is_retryable_error(22))
  lu.assertFalse(curl.is_retryable_error(0))
end

function TestCurl:test_is_available()
  -- On CI/dev machines curl exists; value is cached after first call
  local ok, result = pcall(curl.is_available)
  lu.assertTrue(ok)
  lu.assertEquals(type(result), 'boolean')
end

function TestCurl:test_build_request_minimal()
  local cmd = curl.build_request({ url = 'https://example.com' })
  lu.assertEquals(cmd[1], 'curl')
  lu.assertEquals(cmd[2], '-s')
  lu.assertEquals(cmd[#cmd], 'https://example.com')
  -- no method/headers/body flags
  local has_X = vim.tbl_contains(cmd, '-X')
  lu.assertFalse(has_X)
end

function TestCurl:test_build_request_not_silent()
  local cmd = curl.build_request({ url = 'https://example.com', silent = false })
  lu.assertFalse(vim.tbl_contains(cmd, '-s'))
end

function TestCurl:test_build_request_show_error()
  -- `-S` keeps curl's error text on stderr; without it `-s` swallows the
  -- diagnostics and callers only ever see an empty stderr.
  local cmd = curl.build_request({
    url = 'https://example.com',
    show_error = true,
  })
  lu.assertTrue(vim.tbl_contains(cmd, '-s'))
  lu.assertTrue(vim.tbl_contains(cmd, '-S'))
end

function TestCurl:test_build_request_show_error_needs_silent()
  -- -S only has meaning alongside -s, so it must not appear when silent is off.
  local cmd = curl.build_request({
    url = 'https://example.com',
    silent = false,
    show_error = true,
  })
  lu.assertFalse(vim.tbl_contains(cmd, '-s'))
  lu.assertFalse(vim.tbl_contains(cmd, '-S'))
end

function TestCurl:test_build_request_default_has_no_show_error()
  local cmd = curl.build_request({ url = 'https://example.com' })
  lu.assertFalse(vim.tbl_contains(cmd, '-S'))
end

function TestCurl:test_build_request_no_http_version_by_default()
  -- curl negotiates over ALPN when nothing is passed; providers that want a
  -- pinned version must ask for it explicitly.
  local cmd = curl.build_request({ url = 'https://example.com' })
  for _, flag in ipairs({ '--http1.0', '--http1.1', '--http2', '--http2-prior-knowledge', '--http3' }) do
    lu.assertFalse(vim.tbl_contains(cmd, flag), 'unexpected ' .. flag)
  end
end

function TestCurl:test_build_request_http_version_flags()
  local cases = {
    ['1.0'] = '--http1.0',
    ['1.1'] = '--http1.1',
    ['2'] = '--http2',
    ['2-prior-knowledge'] = '--http2-prior-knowledge',
    ['3'] = '--http3',
  }
  for version, flag in pairs(cases) do
    local cmd = curl.build_request({
      url = 'https://example.com',
      http_version = version,
    })
    lu.assertTrue(
      vim.tbl_contains(cmd, flag),
      'http_version=' .. version .. ' should add ' .. flag
    )
    lu.assertEquals(cmd[#cmd], 'https://example.com')
  end
end

function TestCurl:test_build_request_http_version_invalid()
  local ok, err = pcall(curl.build_request, {
    url = 'https://example.com',
    http_version = '9.9',
  })
  lu.assertFalse(ok)
  lu.assertStrContains(tostring(err), 'http_version')
end

function TestCurl:test_build_request_all_flags()
  local cmd = curl.build_request({
    url = 'https://example.com/api',
    method = 'POST',
    headers = { 'Authorization: Bearer k', 'Accept: application/json' },
    no_buffer = true,
    tcp_nodelay = true,
    connect_timeout = 5,
    include_headers = true,
    compressed = true,
    follow_redirects = true,
    max_redirects = 3,
    max_time = 60,
    insecure = true,
    no_proxy = true,
    user_agent = 'test-agent',
    http_version = '1.1',
    output = '/tmp/out.json',
    write_out = '%{http_code}',
  })

  -- vim.fn.index is 0-based, Lua tables are 1-based: value sits at index+2
  local function flag_value(cmd, flag)
    return cmd[vim.fn.index(cmd, flag) + 2]
  end

  lu.assertTrue(vim.tbl_contains(cmd, '-N'))
  lu.assertTrue(vim.tbl_contains(cmd, '--tcp-nodelay'))
  lu.assertTrue(vim.tbl_contains(cmd, '--http1.1'))
  lu.assertEquals(flag_value(cmd, '--connect-timeout'), '5')
  lu.assertTrue(vim.tbl_contains(cmd, '-i'))
  lu.assertTrue(vim.tbl_contains(cmd, '--compressed'))
  lu.assertTrue(vim.tbl_contains(cmd, '-L'))
  lu.assertTrue(vim.tbl_contains(cmd, '--max-redirs'))
  lu.assertTrue(vim.tbl_contains(cmd, '--max-time'))
  lu.assertEquals(flag_value(cmd, '--max-time'), '60')
  lu.assertTrue(vim.tbl_contains(cmd, '-k'))
  lu.assertTrue(vim.tbl_contains(cmd, '--noproxy'))
  lu.assertEquals(flag_value(cmd, '-A'), 'test-agent')
  lu.assertEquals(flag_value(cmd, '-X'), 'POST')
  -- headers each have -H prefix
  lu.assertEquals(vim.tbl_count(vim.tbl_filter(function(x)
    return x == '-H'
  end, cmd)), 2)
  lu.assertTrue(vim.tbl_contains(cmd, 'Authorization: Bearer k'))
  lu.assertEquals(flag_value(cmd, '-o'), '/tmp/out.json')
  lu.assertEquals(flag_value(cmd, '-w'), '%{http_code}')
  lu.assertEquals(cmd[#cmd], 'https://example.com/api')
end

function TestCurl:test_build_request_body_inline()
  local cmd = curl.build_request({
    url = 'https://example.com',
    body = '{"a":1}',
  })
  lu.assertTrue(vim.tbl_contains(cmd, '-d'))
  lu.assertTrue(vim.tbl_contains(cmd, '{"a":1}'))
end

function TestCurl:test_build_request_body_stdin()
  local cmd = curl.build_request({
    url = 'https://example.com',
    stdin_body = true,
  })
  lu.assertTrue(vim.tbl_contains(cmd, '-d'))
  lu.assertTrue(vim.tbl_contains(cmd, '@-'))
end

function TestCurl:test_build_request_body_binary()
  local cmd = curl.build_request({
    url = 'https://example.com',
    body = 'raw-bytes',
    body_binary = true,
  })
  lu.assertTrue(vim.tbl_contains(cmd, '--data-binary'))
  lu.assertFalse(vim.tbl_contains(cmd, '-d'))
  lu.assertTrue(vim.tbl_contains(cmd, 'raw-bytes'))
end

function TestCurl:test_build_request_stdin_binary()
  local cmd = curl.build_request({
    url = 'https://example.com',
    stdin_body = true,
    body_binary = true,
  })
  lu.assertTrue(vim.tbl_contains(cmd, '--data-binary'))
  lu.assertTrue(vim.tbl_contains(cmd, '@-'))
end

function TestCurl:test_build_request_max_redirects_implies_follow()
  local cmd = curl.build_request({
    url = 'https://example.com',
    max_redirects = 2,
  })
  lu.assertTrue(vim.tbl_contains(cmd, '-L'))
  lu.assertTrue(vim.tbl_contains(cmd, '--max-redirs'))
end

------------------------------------------------- multipart form (opts.form)

--- Collect the `-F` values in order, so field name and value stay paired.
local function form_fields(cmd)
  local out = {}
  for i, arg in ipairs(cmd) do
    if arg == '-F' then
      table.insert(out, cmd[i + 1])
    end
  end
  return out
end

function TestCurl:test_build_request_form_fields()
  local cmd = curl.build_request({
    url = 'https://api.example.com/asr',
    method = 'POST',
    form = {
      { 'file', '@"/tmp/voice.wav"' },
      { 'model', 'whisper-1' },
    },
  })
  lu.assertEquals(form_fields(cmd), {
    'file=@"/tmp/voice.wav"',
    'model=whisper-1',
  })
  -- `-F` replaces the body: curl cannot mix form fields and -d in one request
  lu.assertFalse(vim.tbl_contains(cmd, '-d'))
  lu.assertFalse(vim.tbl_contains(cmd, '--data-binary'))
  local count_F = 0
  for _, arg in ipairs(cmd) do
    if arg == '-F' then
      count_F = count_F + 1
    end
  end
  lu.assertEquals(count_F, 2)
  lu.assertEquals(cmd[#cmd], 'https://api.example.com/asr')
end

function TestCurl:test_build_request_form_wins_over_body()
  local cmd = curl.build_request({
    url = 'https://api.example.com/asr',
    form = { { 'file', '@"/tmp/voice.wav"' } },
    body = 'IGNORED',
    stdin_body = true,
  })
  lu.assertEquals(form_fields(cmd), { 'file=@"/tmp/voice.wav"' })
  lu.assertFalse(vim.tbl_contains(cmd, 'IGNORED'))
  lu.assertFalse(vim.tbl_contains(cmd, '@-'))
end

function TestCurl:test_build_request_form_empty_table_sends_nothing()
  -- An empty `form` is not a body: the request must stay a plain one rather
  -- than emit a -F without a value.
  local cmd = curl.build_request({
    url = 'https://example.com',
    form = {},
  })
  lu.assertEquals(form_fields(cmd), {})
  lu.assertFalse(vim.tbl_contains(cmd, '-d'))
end

return TestCurl

