# Session Supervisor

See which Rex sessions are active and which terminals need attention.

![Session Supervisor with four mock sessions, nine tabs and one blocked terminal](preview.png)

## Setup

Add this line to `~/.config/rex/init.lua` for a panel without an agent.

```lua
require("aweris.supervisor")
```

Run `rex config check && rex config reload`. In a tiled terminal, choose **Open session supervisor** from the command palette.

| Key | Action |
| --- | --- |
| `r` | Refresh |
| `↑` `↓` | Scroll |
| `Enter` | Focus the agent or original terminal |
| `Ctrl+Shift+R` | Run once when `agent.run` is configured |

## Configure a supervisor agent

> [!WARNING]
> Scheduled runs can proceed unattended and incur costs. The plugin does not restrict what the agent can do with its permissions.
> Custom instructions can lead to changes beyond your intended scope. Setting `agent.prompt` replaces the default safety guidance.
> Before enabling an agent, review its instructions and grant only the permissions it needs.

With `agent.command`, opening the panel starts the agent immediately. By default, it organizes sessions, renames and groups tabs, and closes exited terminals and empty sessions on **this server and all configured hosts**.

### Options

| Option | Default | Behavior |
| --- | --- | --- |
| `agent.command` | Off | Executable and arguments as a list. Opens a new tab with the panel above an interactive agent. |
| `agent.run` | Off | A command list starts a background process. `"paired"` sends manual and scheduled runs to the current Codex conversation. |
| `agent.cwd` | Paired terminal’s working directory | Sets the working directory for both commands. |
| `agent.prompt` | Built-in organizer | Replaces the default prompt. |
| `agent.instructions` | None | Appends text to the default prompt. Cannot be combined with `agent.prompt`. |
| `schedule.every` | No schedule | Interval such as `30s`, `5m` or `1h`. Requires `agent.run`. The first run waits one interval. |
| `schedule.ttl` | No expiry | Duration such as `8h` from the panel’s first display. Requires `schedule.every`. Active and manual runs can continue after expiry. |

### Examples

Replace the setup line with one example and adjust any project path. Close the panel, reload Rex and reopen it. Only one agent panel can run per server.

#### Enable manual runs

Press `Ctrl+Shift+R` to run the default organizer once.

```lua
require("aweris.supervisor").setup({
  agent = { run = { "codex", "exec" } },
})
```

#### Reuse an open Codex conversation

Open the panel from the Codex terminal you want **Enter** to focus. This example asks that same Codex to run every five minutes. Omit `schedule` for manual runs only.

```lua
require("aweris.supervisor").setup({
  agent = { run = "paired" },
  schedule = { every = "5m" },
})
```

Leave out `agent.command` and `agent.cwd`. Paired runs use the conversation’s current model. The plugin skips a run unless the original Codex process reports idle or done and the prompt appears empty. Use a dedicated conversation because the prompt can change between the check and submission. Reopen the panel after restarting Codex.

#### Schedule runs

In a trusted project, start an interactive agent and run the default organizer every five minutes for eight hours.

```lua
require("aweris.supervisor").setup({
  agent = {
    command = { "codex" },
    run = { "codex", "exec" },
    cwd = rex.fs.home_dir() .. "/projects/example",
  },
  schedule = { every = "5m", ttl = "8h" },
})
```

#### Customize the prompt

Replace the organizer with a read-only request that runs only when you press `Ctrl+Shift+R`.

```lua
require("aweris.supervisor").setup({
  agent = {
    run = { "codex", "exec" },
    prompt = "List blocked terminals on this server only. Make no changes.",
  },
})
```

#### Extend the default prompt

Keep the organizer’s usual behavior and add a naming convention for review tabs.

```lua
require("aweris.supervisor").setup({
  agent = {
    run = { "codex", "exec" },
    instructions = "Prefix review tabs with the pull request number.",
  },
})
```

### Reports

Command lists receive the prompt as their final argument. Paired Codex reads it from the panel’s `instructions` method. Every prompt includes a `rex block call` to publish a report. The agent needs access to `rex` and must send one nonblank line of up to 320 UTF-8 bytes without secrets. **Run ended** means the process exited or the paired turn ended. Check **Last report** for a fresh timestamp.

## Compatibility

Tested with Rex Server `1.1.0-preview.4`.
