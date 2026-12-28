-- One terminal reports multiple urgent statuses. A second has no status data.
local actions, panel = {}, { methods = {} }
local terminal = "com.superlogical.terminal"
local blocks = {
  { creator_name = terminal, block_id = "worker" },
  { creator_name = terminal, block_id = "missing" },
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

function rex.invoke(name)
  return actions[name]()
end

function rex.call()
  return { sessions = { { session_id = "one" } } }
end

function rex.session.view()
  return { windows = { { layers = { { blocks = blocks } } } } }
end

function rex.block.call(_, method, args)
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
