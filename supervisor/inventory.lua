-- Only compare metadata. Never use a cached result to close a block.
local terminal = "com.superlogical.terminal"

-- Keep the split tree, but ignore focus, pixel dimensions and divider positions.
local function layout(node)
  if not node then
    return ""
  end
  if node.block_id then
    return node.block_id
  end
  local split = node.split
  return { split.direction, layout(split.before), layout(split.after) }
end

local function inspect(add, session, host, board, origin)
  local args = { session_id = session.session_id }
  local blocks = assert(rex.session.list_blocks(args).blocks)
  -- A detached remote block also disqualifies the whole session.
  for _, b in ipairs(blocks) do
    assert(b.host_id and b.host_id ~= "")
    if b.host or b.host_id ~= host then
      return
    end
  end
  assert(#blocks > 0) -- An empty session still needs attention.

  add(session.session_id, session.label or "")
  for i, w in ipairs(assert(rex.session.view(args).windows)) do
    add(session.session_id, i, w.window_id, w.label or "")
    for _, layer in ipairs(w.layers or {}) do
      add(w.window_id, layer.layer_id, layout(layer.layout))
    end
  end
  for _, b in ipairs(blocks) do
    local id = assert(b.block_id)
    if id ~= board and id ~= origin then
      add(
        session.session_id,
        b.window_id or "",
        id,
        b.label or "",
        b.flavor or "",
        b.placement or ""
      )
      if b.creator_name == terminal then
        local target = { session_id = session.session_id, block_id = id }
        local process = assert(rex.block.call(terminal, "process", target))
        local fg, child = process.foreground or {}, process.child or {}
        assert(fg.pid or child.pid) -- Exited or uncertain, so never skip.
        add(id, child.pid or 0, fg.pid or 0, fg.cwd or child.cwd or "")
        local status = assert(rex.block.call(terminal, "program_status", target))
        for _, record in ipairs(assert(status.records)) do
          -- A new turn in the same tab can end in exactly the same state.
          add(id, record.app or "", record.state or "", assert(record.updated_at))
        end
      end
    end
  end
end

return function(host, board, origin)
  local rows = {}
  local function add(...)
    rows[#rows + 1] = assert(rex.json.encode({ ... }))
  end
  for _, session in ipairs(assert(rex.call("session.list").sessions)) do
    inspect(add, session, host, board, origin)
  end
  table.sort(rows)
  return table.concat(rows, "\n")
end
