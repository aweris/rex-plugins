-- Run the real schedule and publish methods with a fake clock and paired terminal.
local dir = (arg[0]:match("^(.*[/\\])") or "") .. "../"
local now, launches, success, inventory = 0, 0, true, "one"
local panel = { methods = {} }
local rex = { tui = { style = function() end }, on = function() end }
function rex.block_type()
  return panel
end
function rex.invoke(name, args)
  if name == "aweris_supervisor_goals" then
    return { goals = {} }
  end
  assert(name == "aweris_supervisor_run")
  if inventory == false then
    return nil, "unavailable"
  end
  return { instructions = "Check", inventory = args.starting and inventory or nil }
end
local paired = {}
function paired.launch(self)
  launches = launches + 1
  self.state.pending, self.state.at = true, now
  return "Requested"
end
function paired.poll()
  return "Run ended", success
end
local env = setmetatable({
  rex = rex,
  os = {
    time = function()
      return now
    end,
    date = os.date,
  },
}, { __index = _G })
local agent = assert(loadfile(dir .. "agent.lua", "t", env))()
function env.require(name)
  if name == "aweris.supervisor.agent" then
    return agent
  end
  if name == "aweris.supervisor.paired" then
    return paired
  end
  local module = assert(name:match("^aweris%.supervisor%.(%w+)$"))
  return assert(loadfile(dir .. module .. ".lua", "t", env))()
end
assert(loadfile(dir .. "block.lua", "t", env))()
local board = { options = { enabled = true, paired = true, every = 900 }, cache = {}, state = {} }
function board.redraw() end
function board:every(_, tick)
  self.tick = tick
end
agent.attach(board, panel.methods.refresh.run)

local function tick(expected)
  now = now + 900
  board.tick()
  assert(launches == expected, "wrong launch count at " .. now)
end
local function report(checked)
  return panel.methods.publish.run(board, { summary = "Report", checked = checked })
end
local function receipt()
  local instructions = panel.methods.instructions.run(board)
  assert(not instructions.inventory, "private scan leaked to the agent")
  return assert(instructions.instructions:match('"checked":"(%d+)"'))
end

tick(1)
local first = receipt()
report(first)
tick(1) -- no change
panel.methods.run_now.run(board)
assert(launches == 2, "manual run skipped")
tick(3) -- no new report
report(first)
tick(4) -- stale receipt
report(nil)
tick(5) -- partial check
report(receipt())
success = false
tick(6) -- turn failed after publishing
success = true
report(receipt())
inventory = "two"
tick(7) -- work changed during the prior turn
report(receipt())
tick(7)
inventory = false
tick(7) -- Rex unavailable
inventory = "two"
tick(8) -- retry even though the last verified snapshot matched
report(receipt())
inventory = nil
tick(9) -- unreadable inventory
report(nil)
tick(10)
assert(panel.methods.snapshot.run(board).report.checked == nil)
