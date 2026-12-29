local style = rex.tui.style
local M = {}
M.ink = style({ bold = true })
M.accent = style({ fg = "#238492", bold = true })
M.alert = style({ fg = "#bf681d", bold = true })

-- Rex has no cell-width helper. Budget two cells for non-ASCII characters
-- so wide names cannot cover the next column. Leave one cell for the ellipsis.
-- Return the first byte to drop and how much of the budget was used.
function M.clip_at(s, width)
  local cells, cut = 0, nil
  for i, code in utf8.codes(s) do
    cells = cells + (code < 128 and 1 or 2)
    if cells >= width then
      cut = cut or i
    end
    if cells > width then
      return cut, width
    end
  end
  return nil, cells
end

function M.label(s, width)
  s = s:gsub("%c", " ")
  local cut = M.clip_at(s, width)
  return cut and s:sub(1, cut - 1) .. "…" or s
end

function M.tab_label(item, width)
  local full = item.session .. " / " .. item.tab
  if not M.clip_at(full, width) then
    return M.label(full, width)
  end
  local budget = width - 3
  local _, session_width = M.clip_at(item.session, math.floor(budget / 2))
  return M.label(item.session, session_width) .. " / " .. M.label(item.tab, budget - session_width)
end

function M.attention(goals)
  local items = {}
  for _, goal in ipairs(goals) do
    for _, tab in ipairs(goal.windows or {}) do
      for _, reason in ipairs(tab.reasons or {}) do
        items[#items + 1] = { reason = reason, session = goal.name, tab = tab.label }
      end
    end
  end
  return items
end

return M
