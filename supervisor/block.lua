local agent = require("aweris.supervisor.agent")

local panel = rex.block_type({
  name = "dev.aweris.supervisor",
  title = "Session supervisor",
  options = {
    origin = "string",
    session = "string",
    paired = "boolean?",
    host = "string?",
    window = "string?",
    pid = "number?",
    child = "number?",
    path = "string?",
    interactive = "boolean?",
    enabled = "boolean?",
    every = "number?",
    ttl = "number?",
  },
})
agent.bind(panel)

local function refresh(self)
  local result = assert(rex.invoke("aweris_supervisor_goals", { origin = agent.origin(self) }))
  self.cache.goals = result.goals or {}
  self.cache.status = result.status or "unreported"
  self.cache.time = os.date("%H:%M:%S")
  return result
end

-- Server events include other sessions. Weak keys let Rex release closed panels.
local panels = setmetatable({}, { __mode = "k" })
local function changed()
  -- Coalesce bursts into one scan per panel.
  for board in pairs(panels) do
    if not board.cache.refresh_pending then
      board.cache.refresh_pending = true
      board:after(0.25, function()
        board.cache.refresh_pending = nil
        pcall(refresh, board)
      end)
    end
  end
end
rex.on("terminal.program_status_changed", changed)
rex.on("terminal.program_status_removed", changed)
rex.on("terminal.child_exited", changed)
rex.on("session_view_changed", changed)
rex.on("session_created", changed)
rex.on("session_destroyed", changed)

panel.methods.refresh = { title = "Refresh", keys = "r", args = {}, run = refresh }

panel.methods.run_now = {
  title = "Run now",
  keys = "ctrl+shift+r",
  args = {},
  run = function(self)
    return { message = agent.run(self) }
  end,
}

panel.methods.publish = {
  description = "Publish a short supervisor report",
  args = { summary = "string", checked = "string?" },
  run = function(self, args)
    local summary = args.summary
    assert(
      summary:find("%S") and #summary <= 320 and not summary:find("%c"),
      "Use one line up to 320 bytes"
    )
    refresh(self)
    self.cache.checked = self.state.pending and args.checked == tostring(self.state.at)
    self.state.report = { summary = summary, received = os.date("%Y-%m-%d %H:%M") }
    return self.state.report
  end,
}

panel.methods.snapshot = {
  description = "Read the supervisor view",
  args = {},
  run = function(self)
    return {
      goals = self.cache.goals,
      status = self.cache.status,
      report = self.state.report,
      origin = agent.origin(self),
      agent = agent.status(self),
    }
  end,
}

panel.methods.jump = {
  title = "Focus terminal",
  keys = "enter",
  args = {},
  run = function(self)
    assert(
      rex.session.focus_block({ session_id = self.options.session, block_id = agent.origin(self) })
    )
    return {}
  end,
}

local function scroll(by)
  return function(self)
    self.cache.offset = (self.cache.offset or 0) + by
    self.cache.attention_offset = (self.cache.attention_offset or 0) + by
    return {}
  end
end
panel.methods.up = { title = "Scroll up", keys = "up", args = {}, run = scroll(-1) }
panel.methods.down = { title = "Scroll down", keys = "down", args = {}, run = scroll(1) }

local style = rex.tui.style
local ink = style({ bold = true })
local accent = style({ fg = "#238492", bold = true })
local alert = style({ fg = "#bf681d", bold = true })

-- Rex has no cell-width helper. Budget two cells for non-ASCII characters
-- so wide names cannot cover the next column. Leave one cell for the ellipsis.
local function clip_at(s, width)
  local cells, cut = 0, nil
  for i, code in utf8.codes(s) do
    cells = cells + (code < 128 and 1 or 2)
    if cells >= width then
      cut = cut or i
    end
    if cells > width then
      return cut
    end
  end
end

local function label(s, width)
  s = s:gsub("%c", " ")
  local cut = clip_at(s, width)
  return cut and s:sub(1, cut - 1) .. "…" or s
end

local function duration(seconds)
  if seconds >= 3600 then
    return ("%dh %02dm"):format(math.floor(seconds / 3600), math.floor(seconds / 60) % 60)
  end
  if seconds >= 60 then
    return ("%dm %02ds"):format(math.floor(seconds / 60), seconds % 60)
  end
  return math.max(0, seconds) .. "s"
end

local function run_status(state)
  local now, parts = os.time(), {}
  local expiry = state.expires_at
  if state.scheduled and state.next_at and (not expiry or state.next_at < expiry) then
    parts[#parts + 1] = "Next in " .. duration(state.next_at - now)
  end
  if expiry and (state.scheduled or expiry <= now) then
    parts[#parts + 1] = expiry > now and "Expires in " .. duration(expiry - now)
      or "Schedule expired"
  end
  parts[#parts + 1] = state.message or (state.running and "Run in progress" or "Ready")
  return table.concat(parts, "   ·   ")
end

local function draw_sessions(f, c, right, goals, tabs)
  local w, h = f.width, f.height
  local rows = h - 7
  local details = w >= 106 and #goals + tabs <= rows
  local gap = details and 2 * #goals + tabs <= rows and 1 or 0
  local stride = details and 3 * #goals + 2 * tabs <= rows and 2 or 1
  local count = right - (details and 36 or 21)
  f:print(3, 7, accent("SESSIONS  " .. #goals))
  f:print(count, 7, ink("TABS"))
  f:print(count + 7, 7, ink("ATTENTION"))
  if details then
    f:print(count + 20, 7, ink("ACTIVITY"))
  end

  if #goals > rows then
    rows = rows - 1
  end
  c.offset = math.max(0, math.min(c.offset or 0, #goals - rows))
  local y = 8
  for i = 1, math.min(#goals, rows) do
    local g = goals[c.offset + i]
    f:print(3, y, ink(label(g.name or g.id, count - 5)))
    f:print(count, y, tostring(g.tabs or "?"))
    local none = (g.partial or not g.tabs) and "?" or "—"
    local count_label = tostring(g.attention) .. (g.partial and " ?" or "")
    f:print(count + 7, y, g.attention > 0 and alert(count_label) or none)
    y = y + stride
    if details then
      for j, tab in ipairs(g.windows or {}) do
        if stride == 2 and j > 1 then
          f:print(5, y - 1, "│")
        end
        f:print(5, y, (j == g.tabs and "└ " or "├ ") .. label(tab.label, count - 8))
        local state = tab.state or "unreported"
        local urgent = state == "error" or state == "blocked"
        f:print(count + 20, y, urgent and alert(state) or state)
        y = y + stride
      end
      y = y + gap
    end
  end
  if #goals > rows then
    f:print(3, h, "↑ ↓   " .. (c.offset + 1) .. "–" .. (c.offset + rows) .. " / " .. #goals)
  end
end

local function draw_overview(f, right, goals, tabs)
  f:print(right, 7, accent("OVERVIEW"))
  local totals = ("Sessions %d   ·   Tabs %d"):format(#goals, tabs)
  f:print(right, 8, ink(totals))
  for _, goal in ipairs(goals) do
    if goal.partial or not goal.tabs then
      f:print(right, 10, "Some status data unavailable")
      return
    end
  end
  f:print(right, 10, "No local terminals need attention")
end

local function draw_attention(f, c, right, goals, report)
  local items = {}
  for _, goal in ipairs(goals) do
    for _, tab in ipairs(goal.windows or {}) do
      for _, reason in ipairs(tab.reasons or {}) do
        items[#items + 1] = { reason = reason, session = goal.name, tab = tab.label }
      end
    end
  end
  -- Reserve the report heading, timestamp and summary even at the minimum height.
  local rows = math.min(#items, f.height - (report and 11 or 7))
  local offset = math.max(0, math.min(c.attention_offset or 0, #items - rows))
  c.attention_offset = offset
  if rows == 0 then
    return
  end

  local count = #items
  if rows < count then
    local last = rows > 1 and "–" .. (offset + rows) or ""
    count = (offset + 1) .. last .. " / " .. count
  end
  f:print(right, 7, alert("NEEDS ATTENTION  " .. count))
  local width = f.width - right - 14
  for i = 1, rows do
    local item = items[offset + i]
    local session_width = math.min(#item.session, math.floor(width / 2))
    local session = label(item.session, session_width)
    local tab = label(item.tab, width - session_width)
    f:print(right, 7 + i, alert(item.reason))
    f:print(right + 10, 7 + i, session .. " / " .. tab)
  end
  return 9 + rows
end

local function draw_report(f, right, report, top)
  local w, h = f.width, f.height
  f:print(right, top, accent("LAST REPORT"))
  f:print(right, top + 1, "Received   " .. report.received)
  local line, width = "", math.min(w - right - 1, 68)
  local y = math.min(h, top + 3)
  for word in report.summary:gmatch("%S+") do
    local next_line = line == "" and word or line .. " " .. word
    if line ~= "" and clip_at(next_line, width) then
      if y >= h then
        line = line .. "…"
        break
      end
      f:print(right, y, ink(label(line, width)))
      y, line = y + 1, word
    else
      line = next_line
    end
  end
  f:print(right, y, ink(label(line, width)))
end

function panel:draw(f)
  local c, report = self.cache, self.state.report
  if not c.loading then
    c.loading = true
    agent.attach(self, refresh)
    panels[self] = true
    self:after(0, function()
      refresh(self)
    end)
  end
  local w, h = f.width, f.height
  if w < 78 or h < 12 then
    f:print(1, 1, alert("Supervisor   Expand to 78 × 12"))
    return
  end
  local goals, tabs = c.goals or {}, 0
  for _, g in ipairs(goals) do
    tabs = tabs + (g.tabs or 0)
  end

  local right = math.min(w - 36, math.floor(w * 2 / 3))
  local wide = w >= 168
  f:print(3, 2, ink("Supervisor"))
  f:print(17, 2, "This server · " .. (c.time or "…"))
  local status = c.status or "unknown"
  local warn = status == "blocked" or status == "error"
  local info = agent.status(self)
  local target = info.interactive and "Agent" or "Terminal"
  f:print(wide and right or 43, 2, (warn and alert or ink)(target .. " / " .. status))
  local keys = "r Refresh   ↑ ↓ Scroll   Enter Focus " .. target:lower()
  if info.enabled then
    keys = "Ctrl+Shift+R Run now   " .. keys
    f:print(3, 4, ink(label(run_status(info), w - 4)))
  end
  f:print(3, 3, accent(keys))
  f:print(3, 5, string.rep("─", w - 4))

  if not c.goals then
    f:print(3, 7, "Waiting for a session snapshot · r to retry")
    return
  end
  draw_sessions(f, c, right, goals, tabs)
  local top = draw_attention(f, c, right, goals, report)
  if report then
    draw_report(f, right, report, top or 7)
  elseif not top then
    draw_overview(f, right, goals, tabs)
  end
end
