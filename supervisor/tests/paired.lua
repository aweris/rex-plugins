local dir = (arg[0]:match("^(.*[/\\])") or "") .. "../"
local rex = { block = {}, session = {} }
local now = 100
local env = setmetatable(
  { rex = rex, os = {
    time = function()
      return now
    end,
  } },
  { __index = _G }
)
local paired = assert(loadfile(dir .. "paired.lua", "t", env))()
local board = {
  id = "block:abcd",
  state = {},
  cache = {},
  options = { session = "session:1234", origin = "term" },
}
local origin = {
  block_id = "term",
  creator_name = "com.superlogical.terminal",
  host_id = "host",
  window_id = "tab",
}
local fg = { pid = 42, name = "codex", path = "/bin/codex" }
local record =
  { state = "idle", app = "codex", owner = { pid = 42, name = "codex" }, updated_at = "first" }
local empty = '<div style="a"><div style="opacity: 0.5;">Ask Codex to do anything</div></div>'
local replies = {
  process = { child = { pid = 7 }, foreground = fg },
  program_status = { records = { record } },
  modes = { modes = { { name = "bracketed_paste", set = true } } },
  cursor = { content = "\27[4;3H" },
  format = { content = empty },
}
local sent = {}
function rex.session.list_blocks()
  return { blocks = { origin } }
end
function rex.block.call(_, method, args)
  assert(not origin.host, "queried a remote terminal")
  assert(args.block_id == "term")
  if method == "format" and args.format == "vt" then
    return replies.cursor
  end
  if method == "input" then
    table.insert(sent, args.parts)
    return { bytes_written = 123 }
  end
  return assert(replies[method], method)
end

origin.host = "host:proxy"
assert(not paired.bind(board.options, origin, "tab"))
origin.host = nil

local process = replies.process
process.foreground = { pid = 7, name = "sh", path = "/bin/sh" }
assert(not paired.bind(board.options, origin, "tab"), "a shell was paired")
process.foreground = fg
assert(paired.bind(board.options, origin, "tab"))
assert(#sent == 0, "opening the panel sent a request")

local function refuse(object, key, value)
  local original = object[key]
  object[key] = value
  paired.launch(board)
  assert(#sent == 0, "unexpected input for " .. key)
  object[key] = original
end
refuse(record, "state", "blocked")
refuse(record, "state", "working")
refuse(record.owner, "pid", 999)
refuse(replies.modes.modes[1], "set", false)
refuse(fg, "pid", 999)
record.owner.pid = 999
refuse(fg, "pid", 999) -- A different Codex process started in the same shell.
record.owner.pid = 42
refuse(replies.cursor, "content", "\27[4;8H")
refuse(replies.format, "content", "my draft")
refuse(origin, "window_id", "other")
origin.host = "host:proxy"
assert(paired.poll(board) == "Paired Codex unavailable")
paired.launch(board)
origin.host = nil
refuse(origin, "host_id", "peer")

paired.launch(board)
now = now + 15
paired.launch(board)
assert(#sent == 1, "a stale idle signal submitted a duplicate")
assert(sent[1][1].paste:find("rex block call -s session:1234 -b block:abcd instructions", 1, true))
assert(sent[1][2].key == "enter")

record.state, record.updated_at = "working", "second"
assert(not paired.poll(board), "turn ended before completion")
record.state, record.updated_at = "done", "third"
assert(paired.poll(board), "completion was not detected")
paired.launch(board)
assert(#sent == 2, "the next turn was blocked")
