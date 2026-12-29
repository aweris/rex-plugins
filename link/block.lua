local attachment = require("aweris.link.attachment")
local hub = rex.block_type({ name = "dev.aweris.link", title = "Link" })
hub.events.posted = { id = "number" }
hub.events.changed = {}

local function label(value)
  assert(#value <= 48 and value:match("^[a-zA-Z0-9][a-zA-Z0-9_.-]*$"), "Invalid name")
  return value
end

-- Preserve the JSON spelling across Rex's Lua conversion (nulls and empty arrays).
local function metadata(json)
  assert(
    #json <= 8192 and json:match("^%s*{") and rex.json.decode(json),
    "Expected a JSON object up to 8192 bytes"
  )
  return json
end

local function describe(peer)
  local channels = {}
  for name in pairs(peer.channels) do
    channels[#channels + 1] = name
  end
  table.sort(channels)
  return { id = peer.id, name = peer.name, channels = channels, metadata = peer.metadata }
end

local function named(peers, name)
  for _, peer in pairs(peers) do
    if peer.name == name then
      return peer
    end
  end
end

-- Restoring an older Rex snapshot can roll back a claim cursor. Native
-- registrations live only as long as this instance of the block.
local function participants(self)
  local peers = self.state.peers or {}
  for id, peer in pairs(peers) do
    if peer.client and not self.cache[id] then
      peers[id] = nil
    end
  end
  return peers
end

local function directory(self)
  local list = {}
  for _, peer in pairs(participants(self)) do
    list[#list + 1] = describe(peer)
  end
  table.sort(list, function(a, b)
    return a.name < b.name
  end)
  return { participants = list }
end

hub.methods.list = { run = directory }
hub.methods.resolve = {
  args = { name = "string" },
  run = function(self, args)
    return describe(assert(named(participants(self), label(args.name)), "Unknown name"))
  end,
}

hub.methods.register = {
  args = { name = "string", token = "string", metadata = "string?", client = "string?" },
  run = function(self, args)
    local peers = participants(self)
    assert(not named(peers, label(args.name)), "Name already registered")
    assert(#args.token == 32 and args.token:match("^%x+$"), "Expected a UUID token")
    -- The serial protects against repeated tokens, the UUID against rolled-back serials.
    local serial = (self.state.serial or 0) + 1
    local id = "p:" .. args.token .. ":" .. serial
    local peer = {
      id = id,
      name = args.name,
      channels = {},
      metadata = metadata(args.metadata or "{}"),
      client = args.client,
      cursor = 0,
    }
    peers[id] = peer
    self.state.serial = serial
    if peer.client then
      self.cache[id] = true
    end
    self.state.peers = peers
    return describe(peer)
  end,
}

-- The launcher owns cleanup, even after its child closed the conversation.
hub.methods.unregister = {
  args = { id = "string" },
  run = function(self, args)
    local peers = participants(self)
    peers[args.id] = nil
    self.cache[args.id] = nil
    if self.cache.owner and self.cache.owner.id == args.id then
      self.cache.owner = nil
    end
    self.state.peers = peers
    self:emit("changed", {})
    return { ok = true }
  end,
}

local function member(schema, run)
  schema.id = "string"
  schema.binding = "string?"
  return {
    args = schema,
    run = function(self, args)
      local peers = participants(self)
      local peer = assert(peers[args.id], "Inactive participant ID")
      if peer.client then
        assert(peer.binding, "Bind this conversation first")
        assert(peer.binding == args.binding, "Different Link conversation")
      end
      return run(self, args, peer, peers)
    end,
  }
end

local function change(schema, edit)
  return member(schema, function(self, args, peer, peers)
    edit(peer, args, peers)
    self.state.peers = peers
    return describe(peer)
  end)
end

hub.methods.rename = change({ name = "string" }, function(peer, args, peers)
  assert(peer.name == args.name or not named(peers, label(args.name)), "Name already registered")
  peer.name = args.name
end)
hub.methods.update = change({ metadata = "string" }, function(peer, args)
  peer.metadata = metadata(args.metadata)
end)
hub.methods.join = change({ channel = "string" }, function(peer, args)
  peer.channels[label(args.channel)] = true
end)
hub.methods.leave = change({ channel = "string" }, function(peer, args)
  peer.channels[label(args.channel)] = nil
end)

hub.methods.attached = {
  args = { origin = "string", binding = "string" },
  run = attachment.lookup,
}

hub.methods.bind = {
  args = {
    id = "string",
    binding = "string",
    origin = "string?",
    session = "string?",
    home = "string?",
  },
  run = function(self, args)
    local peers = participants(self)
    local peer = assert(peers[args.id], "Inactive participant ID")
    assert(peer.client and args.binding:match("^([a-z]+):.+$") == peer.client, "Wrong Link client")
    assert(not peer.binding or peer.binding == args.binding, "Different Link conversation")
    if args.origin then
      attachment.attach(self, args)
    end
    peer.binding = args.binding
    self.state.peers = peers
    self:emit("changed", {})
    return { ok = true }
  end,
}

-- The launcher can start listening before its child knows the conversation ID.
hub.methods.binding = {
  args = { id = "string" },
  run = function(self, args)
    local peer = assert(participants(self)[args.id], "Inactive participant ID")
    return { binding = peer.binding, client = peer.client }
  end,
}

hub.methods.close = {
  args = { id = "string", binding = "string" },
  run = function(self, args)
    local peer = participants(self)[args.id]
    if not peer then
      return { ok = true }
    end
    assert(peer.binding == args.binding, "Different Link conversation")
    return hub.methods.unregister.run(self, args)
  end,
}

local function post(self, args, sender, peers, request)
  assert(args.text:find("%S") and #args.text <= 8192, "Expected nonblank text up to 8192 bytes")
  local history = self.state.history or {}
  local audience = {}
  local message = { id = #history + 1, sender = sender.id, name = sender.name, text = args.text }
  local wake
  if args.channel then
    assert(sender.channels[args.channel], "Join the channel first")
    message.channel = args.channel
    for id, peer in pairs(peers) do
      if peer ~= sender and peer.channels[args.channel] then
        audience[id] = true
      end
    end
  else
    local target
    if args.reply then
      local parent = history[args.reply]
      assert(parent and parent.audience[sender.id], "Reply requires a received message")
      target = peers[parent.message.sender]
      message.reply = args.reply
      -- Only the first answer from the original recipient can wake a requester.
      wake = parent.message.request and parent.message.to == sender.id and not parent.answered
      parent.answered = true
    else
      target = peers[args.to] or named(peers, args.to)
      assert(not request or target ~= sender, "Cannot request a reply from yourself")
      message.request = request
      wake = target ~= sender
    end
    message.to = assert(target, "Unknown name or inactive participant ID").id
    audience[message.to] = true
  end

  -- Membership and wake eligibility are fixed before publishing the hint.
  local owner = self.cache.owner
  local deliver = wake and owner and owner.thread and owner.id == message.to
  history[message.id] = { message = message, audience = audience, wake = wake and not deliver }
  self.state.history = history
  self:emit("posted", { id = message.id })
  if deliver then
    self:after(0, function()
      attachment.queue(self, owner, message.id)
    end)
  end
  return { id = message.id }
end

hub.methods.send = member({ to = "string", text = "string" }, post)
hub.methods.request = member({ to = "string", text = "string" }, function(self, args, sender, peers)
  return post(self, args, sender, peers, true)
end)
hub.methods.publish = member({ channel = "string", text = "string" }, post)
hub.methods.reply = member({ reply = "number", text = "string" }, post)

hub.methods.get = member({ number = "number" }, function(self, args, peer)
  local row = (self.state.history or {})[args.number]
  assert(row and row.audience[peer.id], "Message not received")
  return row.message
end)

hub.methods.read = member({ after = "number?" }, function(self, args, peer)
  local history = self.state.history or {}
  local after = args.after or 0
  assert(after >= 0 and after <= #history and after % 1 == 0, "Invalid cursor")
  local messages = {}
  for i = after + 1, #history do
    if history[i].audience[peer.id] then
      messages[#messages + 1] = history[i].message
    end
  end
  return { cursor = #history, messages = messages }
end)

-- Each watcher takes one notice at a time. Reads never move this cursor.
hub.methods.claim = member({}, function(self, args, peer, peers)
  assert(peer.binding == args.binding, "Bind this conversation first")
  local history = self.state.history or {}
  local id
  if peer.cursor < #history then
    for i = peer.cursor + 1, #history do
      local row = history[i]
      peer.cursor = i
      if row.wake and row.message.to == peer.id then
        id = i
        break
      end
    end
    self.state.peers = peers
  end
  return { cursor = peer.cursor, id = id }
end)

function hub:draw(frame)
  frame:print(1, 1, "Link")
  for i, peer in ipairs(directory(self).participants) do
    if i + 1 > frame.height then
      break
    end
    frame:print(1, i + 1, peer.name .. "   " .. table.concat(peer.channels, "  "))
  end
end
