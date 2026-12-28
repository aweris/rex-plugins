-- Local, remote and unknown hosts can share a tab.
local actions, panel = {}, { methods = {} }
local terminal = "com.superlogical.terminal"
local server = { host_id = "local" }
local calls = {}
local blocks = {
  { creator_name = terminal, block_id = "worker", host_id = "local" },
  { creator_name = terminal, block_id = "missing", host_id = "local" },
  { creator_name = terminal, block_id = "remote", host_id = "peer" },
  { creator_name = terminal, block_id = "unknown" },
  { creator_name = terminal, block_id = "proxy", host_id = "local", host = "host:other" },
}
local rex = { block = {}, session = {}, tui = {} }

function rex.plugin() end
function rex.on() end
function rex.tui.style() end
function rex.block_type()
  return panel
end

function rex.action(action)
  actions[action.name] = action.run
end

function rex.invoke(name, args)
  return actions[name]({}, args)
end

function rex.call(method)
  if method == "server.status" then
    return server
  end
  return { sessions = { { session_id = "one" } } }
end

function rex.session.view()
  local window = { window_id = "tab", layers = { { blocks = blocks } } }
  return { session_id = "one", active_window_id = "tab", windows = { window } }
end

function rex.block.call(_, method, args)
  calls[args.block_id] = (calls[args.block_id] or 0) + 1
  assert(method == "program_status")
  if args.block_id == "worker" then
    return { records = { { state = "blocked" }, { state = "error" }, { state = "idle" } } }
  end
end

local env = setmetatable({ rex = rex }, { __index = _G })
local dir = (arg[0]:match("^(.*[/\\])") or "") .. "../"
function env.require(name)
  assert(name == "aweris.supervisor.agent")
  return assert(loadfile(dir .. "agent.lua", "t", env))()
end
assert(loadfile(dir .. "init.lua", "t", env))()
assert(loadfile(dir .. "block.lua", "t", env))()

local board = { options = { session = "one", origin = "worker" }, cache = {}, state = {} }
local goal = panel.methods.refresh.run(board).goals[1]
assert(goal.attention == 1, "count each terminal once")
assert(goal.windows[1].state == "error", "show the most urgent status")
assert(goal.partial, "flag missing status data")

assert(calls.worker == 1 and calls.missing == 1, "read local terminals once per refresh")
assert(board.cache.status == "blocked", "use the origin's own status")

for _, id in ipairs({ "remote", "unknown", "proxy" }) do
  assert(not pcall(actions.aweris_supervisor, { block_id = id }), "accepted a nonlocal origin")
  assert(not calls[id], "queried a nonlocal terminal")
end
server.host_id = nil
assert(not pcall(panel.methods.refresh.run, board), "missing server identity must stop the scan")
assert(calls.worker == 1 and not calls.unknown)
server.host_id = "local"

local function publish(summary)
  return panel.methods.publish.run(board, { summary = summary })
end

local limit = string.rep("é", 160)
assert(publish(limit).summary == limit)
for _, invalid in ipairs({ "   ", "two\nlines", limit .. "x" }) do
  assert(not pcall(publish, invalid), "invalid report accepted")
end
assert(
  panel.methods.snapshot.run(board).report.summary == limit,
  "invalid report replaced a valid one"
)

rex.invoke = function()
  return nil, "scan failed"
end
assert(not pcall(publish, "New report"))
assert(
  panel.methods.snapshot.run(board).report.summary == limit,
  "failed scan replaced a valid report"
)
