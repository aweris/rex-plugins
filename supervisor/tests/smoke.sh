#!/usr/bin/env bash
set -euo pipefail

tmp=$(mktemp -d /tmp/rex-smoke.XXXXXXXX)
server=
trap '
  if [[ -n "$server" ]]; then
    kill "$server" 2>/dev/null || true
    wait "$server" || true
  fi
  rm -rf "$tmp"
' EXIT

# Keep the server and CLI independent of any active Rex session.
config="$tmp/.config/rex"
mkdir -p "$config/aweris/supervisor"
cp supervisor/*.lua "$config/aweris/supervisor/"
echo 'require("aweris.supervisor")' > "$config/init.lua"
socket="unix://$tmp/rex.sock"
cli=(env -i HOME="$tmp" PATH="$PATH" SHELL=/bin/sh REX_RUNTIME_DIR="$tmp"
     REX_CONFIG="$config/init.lua" rex --autostart=false)
"${cli[@]}" config check >/dev/null
"${cli[@]}" server run --listen "$socket" --state-dir "$tmp/state" --restore=false --log-level error &
server=$!
cli+=(-S "$socket")

# The socket can be ready before the Lua block is registered.
deadline=$((SECONDS + 10))
until "${cli[@]}" block types 2>/dev/null | grep 'dev\.aweris\.supervisor.*[[:space:]]available'; do
  if (( SECONDS >= deadline )); then
    echo "Timed out waiting for the supervisor block" >&2
    exit 1
  fi
  kill -0 "$server"
  sleep 0.1
done

"${cli[@]}" new smoke --shell=none -- /bin/sleep 60
"${cli[@]}" "do" -s smoke aweris_supervisor
# A headless block needs a size before it can draw.
"${cli[@]}" block call -s smoke resize '{"columns":120,"rows":24}'
"${cli[@]}" block call -s smoke refresh
for _ in {1..30}; do
  if "${cli[@]}" capture -s smoke --trim | grep -E '^ +smoke +1 '; then
    exit 0
  fi
  sleep 0.1
done
echo "Supervisor did not render the smoke session" >&2
exit 1
