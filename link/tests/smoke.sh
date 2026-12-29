#!/usr/bin/env bash
set -euo pipefail

tmp=$(mktemp -d /tmp/rex-link.XXXXXXXX)
server=
trap '
  if (( $? != 0 )) && [[ -f "$tmp/server.log" ]]; then
    cat "$tmp/server.log" >&2 || true
  fi
  if [[ -n "$server" ]]; then
    kill "$server" 2>/dev/null || true
    wait "$server" || true
  fi
  rm -rf "$tmp"
' EXIT

config="$tmp/.config/rex"
mkdir -p "$config/aweris/link/adapters/codex"
cp link/*.lua link/rex-link "$config/aweris/link/"
cp link/adapters/codex/attach.lua "$config/aweris/link/adapters/codex/"
echo 'require("aweris.link")' > "$config/init.lua"
socket="unix://$tmp/rex.sock"
clean=(env -i HOME="$tmp" PATH="$tmp:$PWD/link:$PATH" SHELL=/bin/sh REX_RUNTIME_DIR="$tmp"
       REX_CONFIG="$config/init.lua" REX_ENDPOINT="$socket")
cli=("${clean[@]}" rex --autostart=false)
"${cli[@]}" config check >/dev/null
"${cli[@]}" server run --listen "$socket" --state-dir "$tmp/state" --restore=false --log-level error 2>"$tmp/server.log" &
server=$!
cli+=(-S "$socket")
deadline=$((SECONDS + 10))
until "${cli[@]}" block types 2>/dev/null | grep 'dev\.aweris\.link.*[[:space:]]available'; do
  (( SECONDS < deadline )) || exit 1
  kill -0 "$server"
  sleep 0.1
done

# Rex checks the foreground executable when attaching an existing Codex.
mkdir "$tmp/foreground"
cp "$(command -v lua)" "$tmp/foreground/codex"
"${cli[@]}" new smoke --shell=none -- "$tmp/foreground/codex" -e 'io.read()' >/dev/null
"${clean[@]}" REX_SESSION=smoke python3 link/tests/smoke.py "$tmp"
