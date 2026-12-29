local dir = (arg[0]:match("^(.*[/\\])") or "") .. "../"
local hub = { methods = {}, events = {}, id = "block:one", state = {}, cache = {} }
local rex = {
  block_type = function()
    return hub
  end,
  json = {
    decode = function()
      return {}
    end,
  },
}
local env = setmetatable({ rex = rex }, { __index = _G })
function env.require(name)
  local source = assert(name:match("^aweris%.link%.(.+)$")):gsub("%.", "/")
  return assert(loadfile(dir .. source .. ".lua", "t", env))()
end
assert(loadfile(dir .. "block.lua", "t", env))()

local function call(method, args)
  return hub.methods[method].run(hub, args)
end

function hub:emit(event, hint)
  if event == "posted" then
    assert(hint.id == #self.state.history)
    assert(next(hint) == "id" and not next(hint, "id"))
  end
end

local serial = 0
local function register(name, client)
  serial = serial + 1
  return call("register", { name = name, token = string.format("%032x", serial), client = client }).id
end

local function claim(id)
  return call("claim", { id = id }).id
end

local function answer(id, number)
  return call("reply", { id = id, reply = number, text = "answer" }).id
end

local a, b, c = register("ash"), register("oak"), register("elm")
assert(not pcall(register, "oak"))
assert(not pcall(call, "request", { id = a, to = a, text = "self" }))
call("send", { id = a, to = a, text = "self" })
call("join", { id = a, channel = "notes" })
call("join", { id = b, channel = "notes" })
local channel = call("publish", { id = a, channel = "notes", text = "quiet" }).id
answer(b, channel)
assert(not claim(a) and not claim(b))

local direct = call("send", { id = a, to = b, text = "one way" }).id
assert(claim(b) == direct and not claim(b))
answer(b, direct)
assert(not claim(a))

-- Each request can wake its sender once, even when replies arrive in reverse order.
local one = call("request", { id = a, to = "oak", text = "first" }).id
local two = call("request", { id = a, to = b, text = "second" }).id
assert(not pcall(answer, c, one))
local first = answer(b, two)
answer(b, two)
local second = answer(b, one)
assert(claim(a) == first and claim(a) == second and not claim(a))
answer(a, second)
assert(claim(b) == one and claim(b) == two and not claim(b))

-- A receipt stays readable but can never be redirected by reusing a name.
call("rename", { id = b, name = "birch" })
local replacement = register("oak")
assert(not pcall(call, "get", { id = replacement, number = one }))
local reply = answer(a, first)
assert(call("get", { id = b, number = reply }).sender == a)
call("unregister", { id = b })
assert(not pcall(answer, a, first))
assert(not pcall(claim, b))
assert(not pcall(call, "send", { id = a, to = b, text = "stale" }))
assert(not pcall(call, "read", { id = a, after = -1 }))
assert(call("get", { id = a, number = first }).sender == b)
assert(#call("read", { id = replacement }).messages == 0)

-- A restored block may have old state. Only manual registrations survive.
local native = register("bee", "pi")
call("bind", { id = native, binding = "pi:original" })
call("send", { id = a, to = native, text = "pending" })
hub.cache = {}
assert(not pcall(call, "claim", { id = native, binding = "pi:original" }))
assert(not pcall(call, "send", { id = a, to = native, text = "stale" }))
assert(register("bee", "pi") ~= native)

-- The owner may close or switch processes while a callback is pending.
local origin = { block_id = "source", creator_name = "com.superlogical.terminal" }
local fg = { pid = 10, path = "/test/codex", name = "codex" }
rex.session = {
  list_blocks = function()
    return { blocks = { origin } }
  end,
}
rex.block = {
  call = function()
    return { child = { pid = 1 }, foreground = fg }
  end,
}
env.os = {
  getenv = function(key)
    if key == "HOME" then
      return "/home"
    end
  end,
}
local checks = 0
function rex.exec(command)
  assert(table.concat(command, " ") == "codex queue --help", "queued a stale wake")
  checks = checks + 1
  return { ok = true }
end
local queued
function hub.after(_, delay, callback)
  if delay == 0 then
    queued = callback
  end
end
local binding = "codex:12345678-1000-4000-8000-0123456789ab"
for _, action in ipairs({ "close", "exit" }) do
  local id = register("owner", "codex")
  local args = { id = id, origin = "source", session = "test", binding = binding, home = "/other" }
  assert(not pcall(call, "bind", args))
  args.home = "/home/.codex"
  call("bind", args)
  assert(call("attached", args).id == id)
  assert(call("attached", { origin = "source", binding = "other" }).conflict)
  call("send", { id = a, to = id, text = "pending" })
  assert(queued)
  if action == "close" then
    call("close", args)
  else
    fg.pid = 11
  end
  queued()
  queued = nil
  assert(not call("attached", args).id)
end
assert(checks == 2)
