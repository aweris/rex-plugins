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
function rex.tui.style()
  return tostring
end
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

local records = { { state = "blocked" }, { state = "error" }, { state = "idle" } }
function rex.block.call(_, method, args)
  calls[args.block_id] = (calls[args.block_id] or 0) + 1
  assert(method == "program_status")
  if args.block_id == "worker" then
    return { records = records }
  end
end

local env = setmetatable({ rex = rex }, { __index = _G })
local dir = (arg[0]:match("^(.*[/\\])") or "") .. "../"
function env.require(name)
  local module = assert(name:match("^aweris%.supervisor%.(%w+)$"))
  return assert(loadfile(dir .. module .. ".lua", "t", env))()
end
assert(loadfile(dir .. "init.lua", "t", env))()
assert(loadfile(dir .. "block.lua", "t", env))()

local board = { options = { session = "one", origin = "worker" }, cache = {}, state = {} }
local goal = panel.methods.refresh.run(board).goals[1]
assert(goal.attention == 1, "count each terminal once")
assert(goal.windows[1].state == "error", "show the most urgent status")
assert(goal.windows[1].reasons[1] == "Error", "show one failure even with blocked workers")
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

for kind, expected in pairs({
  permission = "Approval",
  auth = "Sign in",
  question = "Question",
  unknown = "Blocked",
}) do
  records = { { state = "blocked" }, { state = "blocked", kind = kind } }
  local tab = panel.methods.refresh.run(board).goals[1].windows[1]
  assert(#tab.reasons == 1 and tab.reasons[1] == expected)
end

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

-- At minimum size a report leaves room for just one attention row.
board.cache.loading = true
local session = board.cache.goals[1]
session.name = "a-very-long-session-name"
session.windows[1] = { label = "Build", reasons = { "Question", "Error" } }
session.attention = 2
local frame = { width = 78, height = 12 }
local rendered = {}
function frame:print(x, y, text)
  assert(x + utf8.len(text) - 1 <= self.width and y <= self.height)
  rendered[text] = true
end
panel.draw(board, frame)
assert(rendered.Question and not rendered.Error and rendered["LAST REPORT"])
assert(rendered["a-very-lon… / Build"], "a long session name must leave room for the tab")
panel.methods.down.run(board)
rendered = {}
panel.draw(board, frame)
assert(rendered.Error and not rendered.Question and rendered["LAST REPORT"])

rex.invoke = function()
  return nil, "scan failed"
end
assert(not pcall(publish, "New report"))
assert(
  panel.methods.snapshot.run(board).report.summary == limit,
  "failed scan replaced a valid report"
)

frame.height = 16
rendered = {}
board.state.report.summary = "Dépôt vérifié côté équipe réseau OK"
panel.draw(board, frame)
assert(rendered["réseau OK"], "wrap accented reports without dropping the final words")

-- Compact scrolling is per tab, independent of the two desktop columns.
local function draw(width, height)
  frame.width, frame.height = width, height
  rendered = {}
  panel.draw(board, frame)
end
session.name = "release"
session.windows[2] = { label = "Lint", state = "working" }
session.tabs = 2
board.options.enabled = true
draw(38, 4)
assert(rendered.Question and rendered.Error and rendered["release / Build"])
assert(not rendered.working)
panel.methods.down.run(board)
draw(38, 4)
assert(rendered.Error and rendered.working and not rendered.Question)
draw(78, 12)
assert(rendered.Question and not rendered.Error)
draw(100, 4)
assert(rendered.Question and not rendered.working)

-- Keep distinguishing suffixes when the full path fits a narrow row.
session.name = "release-staging-a"
draw(38, 7)
assert(rendered["release-staging-a / Build"])
session.name = "release"
draw(53, 49)
assert(rendered["NEEDS ATTENTION  2 ?"] and rendered.Build and rendered.release)
assert(rendered.ACTIVITY and rendered.Lint and rendered["LAST REPORT"])
session.windows[1] = { label = "Build", state = "done" }
session.attention = 0
draw(53, 49)
assert(not rendered["Nothing needs attention"], "missing data is not an all clear")
session.partial = nil
draw(53, 49)
assert(rendered["Nothing needs attention"] and rendered.done)

-- Intermediate sizes during a resize can be smaller than a section label.
board.cache.goals = { { name = "empty", tabs = 0 } }
draw(1, 5)
