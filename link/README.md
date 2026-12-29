# Link

Ask your current Codex, Claude Code or Pi conversation to start another agent in a Rex tab and bring the result back.

## Setup

Install the plugins if you haven’t already.

```sh
git clone https://github.com/aweris/rex-plugins.git ~/.config/rex/aweris
```

Add this line to `~/.config/rex/init.lua`.

```lua
require("aweris.link")
```

Run `rex config check && rex config reload`. Use a local Rex terminal with Python 3.8+, the agents you want to run and access to the Rex socket. Restarting Rex ends active agent connections.

## Connect your supervisor

Run your supervisor’s commands once, then restart it. Workers need compatible CLIs but can skip the symlinks.

If `$dest` already exists, check that it links to the intended directory.

### Codex

Codex needs `codex queue` support in either role. For a Codex supervisor, the Rex server also needs `codex` on its PATH and the same `CODEX_HOME` as your terminal. Ask Codex to disconnect from Link before switching threads. Queued turns can still run when you resume.

```sh
mkdir -p ~/.agents/skills
dest=~/.agents/skills/delegate-in-rex
test ! -d "$dest" && ln -s ~/.config/rex/aweris/link/skills/delegate-in-rex "$dest"
```

### Claude Code

Claude Code needs plugin hooks and experimental monitors. Restart Claude Code after `/clear` or `/branch` before delegating again.

```sh
mkdir -p ~/.claude/skills
dest=~/.claude/skills/link
test ! -d "$dest" && ln -s ~/.config/rex/aweris/link/adapters/claude "$dest"
```

### Pi

Use the standalone `pi` executable.

```sh
mkdir -p ~/.pi/agent/extensions
dest=~/.pi/agent/extensions/rex-link
test ! -d "$dest" && ln -s ~/.config/rex/aweris/link/adapters/pi "$dest"
```

## Delegate work

> [!WARNING]
> Launching agents and receiving messages can start paid turns with the agents’ existing permissions. Use Link only with trusted peers.

From any connected conversation, ask for the work in your own words.

> Ask Claude to review the current diff for missing tests. Have it report back here without editing files.

Or ask from Claude Code.

> Have Pi investigate the flaky test and send me its findings.
