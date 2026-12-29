local M = {}
local terminal = "com.superlogical.terminal"

local function call(opts, method, args)
  args = args or {}
  args.session_id, args.block_id = opts.session, opts.origin
  return rex.block.call(terminal, method, args) or {}
end

-- A shell may be the terminal's child. Bind to the foreground Codex only once.
function M.bind(opts, origin, window)
  if origin.host or not origin.host_id then
    return false
  end
  local process = call(opts, "process")
  local fg = process.foreground or {}
  local child = process.child or {}
  if fg.name ~= "codex" or not (fg.path or ""):match("/codex$") then
    return false
  end
  if not (fg.pid and child.pid and window) then
    return false
  end
  opts.paired = true
  opts.pid, opts.path, opts.child = fg.pid, fg.path, child.pid
  opts.host, opts.window = origin.host_id, window
  return true
end

local function status(opts)
  local records = call(opts, "program_status").records or {}
  local record = records[1]
  if #records ~= 1 or record.id or record.app ~= "codex" or not record.updated_at then
    return
  end
  local owner = record.owner or {}
  local process = call(opts, "process")
  local fg = process.foreground or {}
  if
    owner.name == "codex"
    and owner.pid == opts.pid
    and fg.name == "codex"
    and fg.pid == opts.pid
    and fg.path == opts.path
    and (process.child or {}).pid == opts.child
  then
    return record
  end
end

local function ready(record)
  return record and not record.kind and (record.state == "idle" or record.state == "done")
end

local function empty_prompt(opts)
  local cursor = call(opts, "format", {
    area = { from = "cursor", to = "cursor" },
    format = "vt",
    extra_cursor = true,
  })
  if not (cursor.content or ""):match("\27%[%d+;3H$") then
    return false
  end
  local prompt = call(opts, "format", {
    area = { from = "cursor" },
    format = "html",
    trim = true,
    max_bytes = 2048,
  })
  return (prompt.content or ""):match(
    '^<div [^>]+><div [^>]*opacity: 0%.5;">Ask Codex to do anything</div>'
  )
end

local function bracketed(opts)
  for _, mode in ipairs(call(opts, "modes").modes or {}) do
    if mode.name == "bracketed_paste" then
      return mode.set
    end
  end
end

-- Check placement using only session metadata before querying the terminal.
local function local_origin(opts)
  local list = rex.session.list_blocks({ session_id = opts.session })
  for _, block in ipairs(list and list.blocks or {}) do
    if block.block_id == opts.origin then
      return not block.host and block.host_id == opts.host and block.window_id == opts.window
    end
  end
  return false
end

function M.launch(self)
  local opts, state = self.options, self.state
  if not local_origin(opts) then
    return "Original pane unavailable"
  end
  local record = status(opts)
  if not ready(record) then
    return "Waiting for the paired Codex to be idle"
  end
  if state.sent == record.updated_at or (state.at and os.time() - state.at < 10) then
    return "Already requested"
  end
  if not opts.session:match("^session:[%x%-]+$") or not self.id:match("^block:[%x%-]+$") then
    return "Invalid supervisor target"
  end
  -- Send only a fixed line with Rex IDs. Never paste configured text into a shell.
  local request = "Run the supervisor task returned by rex block call -s "
    .. opts.session
    .. " -b "
    .. self.id
    .. " instructions"
  if not bracketed(opts) or not empty_prompt(opts) then
    return "Could not verify an empty Codex prompt"
  end
  local latest = status(opts)
  if not ready(latest) or latest.updated_at ~= record.updated_at then
    return "Paired Codex changed"
  end
  state.sent, state.at, state.pending = record.updated_at, os.time(), true
  local input = call(opts, "input", { parts = { { paste = request }, { key = "enter" } } })
  return input.bytes_written and "Run requested" or "Delivery uncertain"
end

-- The terminal survives a turn. Wait for a new status instead of a block exit.
function M.poll(self)
  local record, s = local_origin(self.options) and status(self.options), self.state
  if not record then
    return "Paired Codex unavailable"
  end
  self.cache.status = record.state
  if record.updated_at == s.sent then
    if os.time() - s.at >= 10 then
      return "Delivery uncertain"
    end
  elseif ready(record) or record.state == "error" then
    return "Run ended", ready(record)
  end
end

return M
