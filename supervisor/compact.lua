local view = require("aweris.supervisor.view")
local label = view.label
local quiet = rex.tui.style({ fg = "#7b8189" })
local failure = rex.tui.style({ fg = "#cf5963", bold = true })
local active = rex.tui.style({ fg = "#258993" })

-- Urgent terminals go first. Keep the remaining tabs in session order.
local function activity(goals)
  local rows = view.attention(goals)
  local alerts, groups, partial = #rows, 0, false
  for _, goal in ipairs(goals) do
    partial = partial or goal.partial or not goal.tabs
    local start = #rows + 1
    if not goal.tabs or goal.tabs == 0 then
      rows[start] =
        { session = goal.name, tab = goal.tabs and "No tabs" or "Unavailable", state = "unknown" }
    end
    for _, tab in ipairs(goal.windows or {}) do
      if not tab.reasons then
        rows[#rows + 1] =
          { session = goal.name, tab = tab.label, state = tab.state or "unreported" }
      end
    end
    if rows[start] then
      rows[start].first = true
      groups = groups + 1
    end
  end
  local heading = ("NEEDS ATTENTION  %d"):format(alerts) .. (partial and " ?" or "")
  if alerts == 0 then
    heading = partial and "Some status data unavailable" or "Nothing needs attention"
  end
  return rows, alerts, groups, heading
end

local function state(item, width)
  if item.reason then
    local tone = item.reason == "Error" and failure or view.alert
    return tone(label(item.reason, width))
  end
  local tone = item.state == "working" and active or quiet
  return tone(label(item.state, width))
end

local function draw_alert(f, data, item, y)
  local x, width = data.x, data.width
  f:print(x, y, state(item, 8))
  f:print(x + 10, y, label(item.tab, width - 10))
  f:print(x + 10, y + 1, quiet(label(item.session, width - 10)))
end

local function keys(width, enabled, page)
  local hints = page or ""
  for _, key in ipairs({ enabled and "Ctrl+Shift+R Run now" or "", "r Refresh", "Enter Focus" }) do
    local next_hint = hints == "" and key or hints .. "   " .. key
    if key ~= "" and not view.clip_at(next_hint, width) then
      hints = next_hint
    end
  end
  return label(hints, width)
end

local function portrait(f, data, gap)
  local x, width = data.x, data.width
  local y = 1 + gap
  local function rule()
    f:print(x, y, quiet(string.rep("─", width)))
    y = y + 1 + gap
  end
  f:print(x, y, view.ink("Supervisor"))
  local status = data.status
  if status and not view.clip_at(status, width - #data.totals - 15) then
    f:print(x + 13, y, active(status))
    status = nil
  end
  f:print(x + width - #data.totals, y, quiet(data.totals))
  y = y + 1
  rule()
  f:print(x, y, data.heading)
  y = y + 1 + gap
  for i, item in ipairs(data.rows) do
    if item.reason then
      draw_alert(f, data, item, y)
      y = y + 2 + gap
    else
      if i == data.alerts + 1 then
        rule()
        f:print(x, y, view.accent("ACTIVITY"))
        y = y + 1
      end
      if item.first then
        y = y + gap
        f:print(x, y, view.ink(label(item.session, width)))
        y = y + 1
      end
      f:print(x + 2, y, label(item.tab, width - #item.state - 3))
      f:print(x + width - #item.state, y, state(item, #item.state))
      y = y + 1
    end
  end
  y = y + gap
  rule()
  if data.report then
    f:print(x, y, view.accent("LAST REPORT"))
    f:print(x + width - 5, y, quiet(data.report.received:sub(-5)))
    f:print(x, y + 1, label(data.report.summary, width))
    y = y + 2
  end
  if status then
    f:print(x, y, quiet(label(status, width)))
    y = y + 1
  end
  f:print(x, y + gap, active(keys(width, data.status)))
end

local function list(f, data, cache)
  local x, width, bottom = data.x, data.width, f.height
  f:print(x, 1, data.heading)
  if data.show_totals then
    f:print(x + width - #data.totals, 1, quiet(data.totals))
  end
  if bottom < 2 then
    return
  end
  if f.height >= 4 then
    bottom = bottom - 1
  end
  if data.status and f.height >= 6 then
    f:print(x, bottom, quiet(label(data.status, width)))
    bottom = bottom - 1
  end
  if data.report and f.height >= 9 then
    f:print(
      x,
      bottom,
      quiet(label(data.report.received:sub(-5) .. "  " .. data.report.summary, width))
    )
    bottom = bottom - 1
  end
  local visible = math.min(#data.rows, bottom - 1)
  local offset = math.max(0, math.min(cache.compact_offset, #data.rows - visible))
  cache.compact_offset = offset
  -- Only spend spare rows on section breaks and session labels.
  local spare = bottom - 1 - #data.rows
  local sections = width >= 8 and spare >= 2 and data.alerts < #data.rows
  local details = sections and f.height >= 9 and width >= 24 and spare >= data.alerts + 2
  local y = 2
  for i = 1, visible do
    local item = data.rows[offset + i]
    if sections and i == data.alerts + 1 then
      f:print(x, y + 1, view.accent("ACTIVITY"))
      y = y + 2
    end
    if item.reason and details then
      draw_alert(f, data, item, y)
      y = y + 2
    else
      f:print(x, y, state(item, math.min(width, 8)))
      if width >= 14 then
        f:print(x + 9, y, view.tab_label(item, width - 9))
      end
      y = y + 1
    end
  end
  if f.height >= 4 then
    local page = visible < #data.rows
      and ("↑↓ %d-%d/%d"):format(offset + 1, offset + visible, #data.rows)
    f:print(x, f.height, active(keys(width, data.status, page)))
  end
end

return function(f, cache, tabs, report, status)
  cache.compact_offset = cache.compact_offset or 0
  if f.width < 1 or f.height < 1 then
    return
  end
  if not cache.goals then
    f:print(1, 1, label("Loading sessions", f.width))
    return
  end
  local rows, alerts, groups, heading = activity(cache.goals)
  local inset = f.width >= 44 and 2 or 0
  local width = f.width - 2 * inset
  local totals = ("%d sessions   %d tabs"):format(#cache.goals, tabs)
  local data = {
    x = 1 + inset,
    width = width,
    rows = rows,
    alerts = alerts,
    totals = totals,
    show_totals = width >= #heading + 2 + #totals,
    heading = (alerts > 0 and view.alert or view.accent)(label(heading, width)),
    report = report,
    status = status,
  }
  -- Budget a second line per alert and a heading per session before adding gaps.
  local height = #rows + alerts + groups + 7 + (report and 2 or 0) + (status and 1 or 0)
  if width >= math.max(32, #data.totals + 12) and f.height >= height then
    cache.compact_offset = 0
    local roomy = f.height >= height + alerts + groups + 7
    portrait(f, data, roomy and 1 or 0)
  else
    list(f, data, cache)
  end
end
