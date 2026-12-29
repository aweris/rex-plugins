local agent = require("aweris.supervisor.agent")
local config = agent.configure({})

if not rex.plugin then
  rex.log("warn", "Session supervisor requires Rex with Lua block support")
  return { setup = function() end }
end

rex.plugin({ name = "aweris.supervisor", module = "aweris.supervisor.block" })

local terminal = "com.superlogical.terminal"
local flavor = "dev.aweris.supervisor"
local blocked = { permission = "Approval", question = "Question", auth = "Sign in" }
local priority = { error = 5, blocked = 4, working = 3, done = 2, idle = 1 }

local function local_host()
  local status = assert(rex.call("server.status"))
  assert(status.host_id and status.host_id ~= "", "Cannot identify this Rex server")
  return status.host_id
end

local function is_local(block, host)
  return not block.host and block.host_id == host
end

-- A terminal can report several processes. Count it once for attention and
-- show the most urgent activity across local terminals in its tab.
local function activity(session_id, window, host, origin)
  local state, reasons, partial = nil, {}, false
  local origin_status
  for _, layer in ipairs(window.layers or {}) do
    for _, block in ipairs(layer.blocks or {}) do
      if block.creator_name == terminal and is_local(block, host) then
        local status = rex.block.call(terminal, "program_status", {
          session_id = session_id,
          block_id = block.block_id,
        })
        if not status then
          partial = true
        end
        local records = status and status.records or {}
        if block.block_id == origin and records[1] then
          origin_status = records[1].state
        end
        local reason
        for _, record in ipairs(records) do
          if (priority[record.state] or 0) > (priority[state] or 0) then
            state = record.state
          end
          if record.state == "error" then
            reason = "Error"
          elseif record.state == "blocked" and (not reason or reason == "Blocked") then
            reason = blocked[record.kind] or "Blocked"
          end
        end
        if reason then
          reasons[#reasons + 1] = reason
        end
      end
    end
  end
  return state, reasons, partial, origin_status
end

-- The block's session API is scoped to its own session. This config action
-- returns only the metadata it needs from other sessions on the same server.
rex.action({
  name = "aweris_supervisor_goals",
  title = "Read session supervisor goals",
  args = { origin = "string?" },
  run = function(_, args)
    local host = local_host()
    local goals, status = {}, nil
    for _, session in ipairs(assert(rex.call("session.list")).sessions or {}) do
      local id = session.session_id
      local view = rex.session.view({ session_id = id })
      local goal = { name = session.label ~= "" and session.label or id, id = id, attention = 0 }
      if view then
        goal.tabs = #(view.windows or {})
        goal.windows = {}
        for i, window in ipairs(view.windows or {}) do
          local state, reasons, partial, origin_status = activity(id, window, host, args.origin)
          status = origin_status or status
          goal.windows[i] = {
            label = window.label ~= "" and window.label or "Tab " .. i,
            state = state,
            reasons = #reasons > 0 and reasons or nil,
          }
          goal.attention = goal.attention + #reasons
          if partial then
            goal.partial = true
          end
        end
      end
      goals[#goals + 1] = goal
    end
    return { goals = goals, status = status }
  end,
})

local job = "Session supervisor run"

local function snapshot(session, block)
  return assert(
    rex.block.call("dev.aweris", "snapshot", { session_id = session, block_id = block })
  )
end

-- Resolve runs by their own panel ID. Only opening a schedule inspects other panels.
local function active(host, target, scheduled_only)
  local board, busy
  for _, session in ipairs(assert(rex.call("session.list")).sessions or {}) do
    local id = session.session_id
    local list = assert(rex.session.list_blocks({ session_id = id }))
    for _, b in ipairs(list.blocks or {}) do
      if is_local(b, host) and b.flavor == flavor and (not target or b.block_id == target) then
        if not scheduled_only or snapshot(id, b.block_id).agent.scheduled then
          board = { session = id, id = b.block_id, window = b.window_id, blocks = list.blocks }
        end
      elseif is_local(b, host) and b.creator_name == terminal and b.label == job then
        busy = true
      end
    end
  end
  return board, busy
end

local function options(command, session, panel, origin, once)
  local cwd = config.cwd
  if not cwd then
    local process =
      assert(rex.block.call(terminal, "process", { session_id = session, block_id = origin }))
    cwd = (process.foreground or {}).cwd or (process.child or {}).cwd
    assert(cwd, "Cannot determine current directory, set agent.cwd")
  end
  return {
    command = agent.argv(command, config.prompt, session, panel),
    cwd = cwd,
    shell = "none",
    login = false,
    exit = { on_completion = once },
  }
end

local function run(ctx, args)
  -- Config reloads can change the schedule while an old panel is still open.
  if args.every > 0 and (args.every ~= config.every or args.ttl ~= (config.ttl or 0)) then
    return { stop = true, message = "Schedule changed. Reopen the panel" }
  end
  if args.paired ~= config.paired or (not args.paired and not config.run) then
    return { stop = true, message = "Run mode changed. Reopen the panel" }
  end
  local host = local_host()
  local board, busy = active(host, ctx.block_id)
  if
    not board
    or not board.window
    or board.id ~= ctx.block_id
    or board.session ~= ctx.session_id
  then
    return { message = "Open the supervisor first" }
  end
  if busy then
    return { message = "Run in progress" }
  end
  local paired = false
  for _, b in ipairs(board.blocks) do
    if
      is_local(b, host)
      and b.block_id == args.origin
      and b.creator_name == terminal
      and b.window_id == board.window
    then
      paired = true
    end
  end
  if not paired then
    return { message = "Original pane unavailable" }
  end
  if config.paired then
    local result = { instructions = agent.instructions(config.prompt, board.session, board.id) }
    if config.organizer and args.starting then
      local scan = require("aweris.supervisor.inventory")
      local ok, inventory = pcall(scan, host, board.id, args.origin)
      if ok then
        result.inventory = inventory
      end
    end
    return result
  end
  if config.command then
    local status = rex.block.call(
      terminal,
      "program_status",
      { session_id = board.session, block_id = args.origin }
    )
    if not status then
      return { message = "Agent unavailable" }
    end
    for _, r in ipairs(status.records or {}) do
      if r.state == "working" or r.state == "blocked" then
        return { message = "Agent busy" }
      end
    end
  end
  local block, err = rex.session.new_block({
    session_id = board.session,
    label = job,
    flavor = terminal .. ".shell",
    options = options(config.run, board.session, board.id, args.origin, true),
  })
  if not block then
    return { message = "Could not start " .. config.run[1] .. ": " .. tostring(err) }
  end
  return { block_id = block.block_id, message = "Run started" }
end

local function open(ctx, view, window)
  local host = local_host()
  if config.command or config.run then
    local board, busy = active(host)
    if board then
      assert(board.session == view.session_id, "A supervisor is already open in " .. board.session)
      assert(rex.session.focus_block({ block_id = board.id }))
      return { block_id = board.id }
    end
    assert(not busy, "Run in progress")
  end
  local layer = window.layers[1]
  local anchor = ctx.block_id or window.focused_block_id
  local origin
  for _, block in ipairs(layer.blocks) do
    if is_local(block, host) and block.flavor == flavor then
      if config.paired and anchor ~= block.block_id then
        assert(
          snapshot(view.session_id, block.block_id).origin == anchor,
          "The supervisor in this tab belongs to another terminal"
        )
      end
      assert(rex.session.focus_block({ block_id = block.block_id }))
      return { block_id = block.block_id }
    end
    if is_local(block, host) and block.block_id == anchor and block.creator_name == terminal then
      origin = block
    end
  end
  assert(origin, "Open the session supervisor from a local tiled terminal")

  -- Split above the whole tiled layout. Only size the initial split.
  local tree = layer.layout
  local size = rex.block.call(terminal, "size", { block_id = anchor }) or {}
  local ratio = math.max(1 / 3, math.min(2 / 3, 56 / math.max(1, size.rows or 1)))
  local opts = {
    origin = anchor,
    session = view.session_id,
    enabled = config.run ~= nil,
    interactive = config.command ~= nil,
  }
  if config.paired then
    opts.enabled = require("aweris.supervisor.paired").bind(opts, origin, window.window_id)
    if opts.enabled and config.every then
      assert(not active(host, nil, true), "A supervisor is already scheduled on this server")
    end
  end
  if opts.enabled then
    opts.every, opts.ttl = config.every, config.ttl
  end
  local panel = rex.layout.block({
    flavor = flavor,
    label = "Session supervisor",
    options = opts,
  })
  if config.command then
    local tab = assert(
      rex.session.new_window({ window_label = "Session supervisor", focus = true, layout = panel })
    )
    local id = tab.block_ids[1]
    local ok, split = pcall(function()
      return assert(rex.session.new_split({
        anchor_id = id,
        direction = "vertical",
        side = "after",
        ratio = ratio,
        focus = false,
        layout = rex.layout.block({
          flavor = terminal .. ".shell",
          label = "Supervisor agent",
          options = options(config.command, view.session_id, id, anchor, false),
        }),
      }))
    end)
    if not ok then
      -- Only the new, empty panel belongs to this failed launch.
      rex.call("block.close", { session_id = view.session_id, block_id = id })
      error(split)
    end
    assert(rex.block.call("dev.aweris", "bind", { block_id = id, worker = split.block_ids[1] }))
    return { block_id = id }
  end
  local split = assert(rex.session.new_split({
    anchor_id = tree.block_id or tree.split.split_id,
    direction = "vertical",
    side = "before",
    ratio = ratio,
    focus = true,
    layout = panel,
  }))
  return { block_id = split.block_ids[1] }
end

rex.action({
  name = "aweris_supervisor",
  title = "Open session supervisor",
  run = function(ctx)
    local view = assert(rex.session.view({}))
    for _, window in ipairs(view.windows or {}) do
      if window.window_id == view.active_window_id then
        return open(ctx, view, window)
      end
    end
    error("Select a terminal first")
  end,
})

rex.action({
  name = "aweris_supervisor_run",
  title = "Run session supervisor",
  args = {
    origin = "string",
    every = "number",
    ttl = "number",
    paired = "boolean",
    starting = "boolean?",
  },
  run = run,
})

return {
  setup = function(opts)
    config = agent.configure(opts)
  end,
}
