local codex = require("aweris.link.adapters.codex.attach")
local M = {}

-- A conversation started outside Link has no launcher to retire its ID.
-- Pin the foreground process in its original local terminal.
local function foreground(owner)
  local blocks = rex.session.list_blocks({ session_id = owner.session })
  for _, block in ipairs(blocks and blocks.blocks or {}) do
    if
      block.block_id == owner.origin
      and not block.host
      and block.creator_name == "com.superlogical.terminal"
    then
      local process = rex.block.call(block.creator_name, "process", {
        session_id = owner.session,
        block_id = owner.origin,
      })
      local fg = process and process.foreground
      if fg and fg.path and fg.path ~= "" and process.child then
        return fg.pid, fg.path, process.child.pid, fg.name
      end
    end
  end
end

local function active(self, owner)
  local pid, path, child = foreground(owner)
  if not self.cache.owner or self.cache.owner.id ~= owner.id then
    return false
  end
  if pid == owner.pid and path == owner.path and child == owner.child then
    return true
  end
  -- participants() drops expired native registrations.
  self.cache[owner.id] = nil
  self.cache.owner = nil
  return false
end

local function monitor(self, owner)
  self:after(5, function()
    if active(self, owner) then
      monitor(self, owner)
    end
  end)
end

function M.attach(self, args)
  assert(not self.cache.owner, "Link already attached")
  local owner = { id = args.id, origin = args.origin, session = assert(args.session) }
  local name
  owner.pid, owner.path, owner.child, name = foreground(owner)
  local client = args.binding:match("^([a-z]+):")
  assert(
    owner.pid and owner.child and name == client,
    "Attach from a local " .. client .. " terminal"
  )
  if client == "codex" then
    owner.thread = codex.prepare(args, owner.path)
  end
  self.cache.owner = owner
  monitor(self, owner)
end

function M.lookup(self, args)
  local owner = self.cache.owner
  if not owner or owner.origin ~= args.origin or not active(self, owner) then
    return {}
  end
  local peer = self.state.peers[owner.id]
  if peer.binding ~= args.binding then
    return { conflict = true }
  end
  return { id = peer.id, name = peer.name }
end

-- Claude and Pi use their native listeners. Only Codex needs a queue call.
function M.queue(self, owner, number)
  if active(self, owner) then
    codex.queue(owner, number)
  end
end

return M
