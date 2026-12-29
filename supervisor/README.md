# Session Supervisor

See active sessions on this Rex server. **Needs attention** shows which session and tab need input or reported an error. Entries clear automatically as work resumes.

![Session Supervisor showing an approval request, a question and an error in mock sessions](preview.png)

## Small screens

<img src="preview-mobile.png" width="383" alt="Supervisor on a phone showing three mock alerts above activity grouped by session">

## Setup

Add this line to `~/.config/rex/init.lua`.

```lua
require("aweris.supervisor")
```

Run `rex config check && rex config reload`. In a local tiled Codex terminal, choose **Open session supervisor** from the command palette. **Run** uses that conversation and its current model. Opening the panel starts no work. Other local terminals get the panel without Run.

| Key | Action |
| --- | --- |
| `r` | Refresh immediately |
| `↑` / `↓` | Scroll |
| `Enter` | Focus the agent or original terminal |
| `Ctrl+Shift+R` | Run once |

> [!WARNING]
> The default task organizes sessions, renames and groups tabs, and closes exited terminals and empty sessions on **this Rex server only**. It skips sessions with remote blocks or blocks whose host it cannot verify.
> Scheduled runs can proceed unattended and incur costs. The plugin does not restrict the agent’s permissions. Review instructions and limit permissions before running. Custom instructions can expand the scope, and `agent.prompt` replaces the default safety guidance.

Use a dedicated Codex conversation. Run checks for the original process, an idle or done status and an empty prompt. The prompt can change between the check and submission. Reopen the panel after restarting Codex.

## Options

| Option | Default | Behavior |
| --- | --- | --- |
| `schedule.every` | Off | Wait one interval before the first run, then repeat. Use a positive duration such as `30s`, `5m` or `1h`. |
| `schedule.ttl` | No expiry | Stop scheduling after this duration from the panel’s first display. Active and manual runs can continue. |
| `agent.prompt` | Built-in organizer | Replace the default prompt. |
| `agent.instructions` | None | Append text to the default prompt. Cannot be combined with `agent.prompt`. |
| `agent.run` | Existing Codex | Supply a command list to launch each run as a separate background process. |
| `agent.command` | Off | Start an interactive agent immediately in a new tab under the panel. Set `agent.run` separately to enable Run or scheduling with this option. |
| `agent.cwd` | Terminal’s working directory | Set the working directory for explicit commands. |

Replace the setup line with one example. Close the panel, reload Rex and reopen it.

### Schedule runs

Only one panel can be scheduled per server. This example checks every five minutes in the current Codex conversation.

The built-in organizer skips intervals when Rex reports no changes since a verified run. Use **Run now** for work that leaves no session, process or status change. Custom prompts, extra instructions and background commands still run every interval.

```lua
require("aweris.supervisor").setup({ schedule = { every = "5m" } })
```

### Customize the prompt

Request a read-only summary instead of organizing sessions.

```lua
require("aweris.supervisor").setup({
  agent = { prompt = "List blocked terminals on this server only. Make no changes." },
})
```

### Extend the default prompt

Keep the organizer’s usual behavior and add a naming convention for review tabs.

```lua
require("aweris.supervisor").setup({
  agent = { instructions = "Prefix review tabs with the pull request number." },
})
```

### Run in the background

Start a separate process each time you press `Ctrl+Shift+R`.

```lua
require("aweris.supervisor").setup({ agent = { run = { "codex", "exec" } } })
```

## Reports

Codex reads the prompt from the panel’s `instructions` method. Explicit commands receive it as their final argument. The agent needs access to `rex` to publish a report of one nonblank line up to 320 UTF-8 bytes without secrets. **Run ended** means the process exited or the turn ended. Check **Last report** for a fresh timestamp.

## Compatibility

Tested with Rex Server `1.1.0-preview.4`.
