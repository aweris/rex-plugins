local dir = (arg[0]:match("^(.*[/\\])") or "") .. "../"
local now, launches, alive = 0, 0, false
local rex = { session = {} }
local env = { rex = rex, os = {
  time = function()
    return now
  end,
} }
local agent = assert(loadfile(dir .. "agent.lua", "t", setmetatable(env, { __index = _G })))()

local command = { "mock", "once" }
local once = { run = command }
for _, invalid in ipairs({
  { agent = { command = {} } },
  { agent = { run = "mock" } },
  { agent = { run = "paired" } },
  { agent = { run = command, prompt = "replace", instructions = "extend" } },
  { agent = { command = command }, schedule = { every = "1m" } },
  { agent = once, schedule = { every = "0s" } },
  { agent = once, schedule = { every = "1d" } },
  { agent = once, schedule = { every = "1s", ttl = "-1h" } },
}) do
  assert(not pcall(agent.configure, invalid), "invalid configuration accepted")
end

local default = agent.configure({})
assert(default.paired and not default.every)
local scheduled = agent.configure({ schedule = { every = "5m" } })
assert(scheduled.paired and scheduled.every == 300)
assert(not agent.configure({ agent = once }).paired)
local extra = agent.configure({ agent = { instructions = "Only inspect" } })
assert(
  extra.prompt:find(default.prompt, 1, true) == 1 and extra.prompt:find("Only inspect", 1, true)
)
local opts = agent.configure({
  agent = { run = command, prompt = "Custom" },
  schedule = { every = "5m", ttl = "1h" },
})
assert(opts.prompt == "Custom" and opts.every == 300 and opts.ttl == 3600)
local argv = agent.argv(command, opts.prompt, "session", "board")
assert(#command == 2 and #argv == 3 and argv[3]:find("Custom", 1, true) == 1)
assert(argv[3]:find("rex block call -s session -b board publish -", 1, true))

-- Advance the clock by hand. Only the mock job appears in the session.
function rex.invoke()
  launches = launches + 1
  alive = true
  return { block_id = "job", message = "ok" }
end
function rex.session.list_blocks()
  return { blocks = alive and { { block_id = "job" } } or {} }
end

local panel = { options = {}, cache = {}, state = {} }
function panel.redraw() end
function panel:every(_, tick)
  self.tick = tick
end
agent.run(panel)
assert(launches == 0, "panel-only mode launched a job")

panel.options = { enabled = true, every = opts.every, ttl = opts.ttl, session = "one" }
agent.attach(panel, function() end)
local function advance(seconds)
  now = now + seconds
  panel.tick()
end
advance(299)
assert(launches == 0, "schedule fired early")
advance(1)
assert(launches == 1 and agent.status(panel).running)
agent.run(panel)
advance(300)
assert(launches == 1, "overlapping launch")
alive = false
advance(1)
assert(not agent.status(panel).running)
advance(opts.ttl - now)
assert(launches == 1 and not agent.status(panel).scheduled, "schedule continued beyond its TTL")
agent.run(panel)
assert(launches == 2, "expiry disabled manual runs")

-- A failed launch must not permanently mark the board busy.
alive = false
advance(1)
rex.invoke = function()
  return nil, "unavailable"
end
assert(agent.run(panel):find("unavailable", 1, true))
assert(not agent.status(panel).running)
