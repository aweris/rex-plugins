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
echo 'require("aweris.supervisor").setup({schedule={every="15m"}})' > "$config/init.lua"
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

wait_for() {
  for _ in {1..30}; do
    if "${cli[@]}" capture -s smoke --trim | grep -E "$1"; then
      return 0
    fi
    sleep 0.1
  done
  echo "Supervisor did not display $1" >&2
  return 1
}
wait_for '^ +smoke +1 '

# Wide labels must leave the tab and counts visible at the desktop boundary.
"${cli[@]}" block call -s smoke resize '{"columns":78,"rows":12}'
wide=部署工作管理控制中心组
"${cli[@]}" new "$wide" --shell=none -- /bin/sh -c '
  printf "\033]7501;app=review:state=blocked:kind=permission\007"
  read -r line
  printf "\033]7501;app=review:state=working\007"
  sleep 60
'
wait_for '^ +部署工作管理控… +1 +1'
wait_for 'Approval +部署工作管… / Window [[:xdigit:]]+'
# Phone and keyboard-sized panes must follow the same live events.
"${cli[@]}" block call -s smoke resize '{"columns":53,"rows":49}'
wait_for 'Approval +Window [[:xdigit:]]+'
wait_for "^ +$wide"
"${cli[@]}" block call -s smoke resize '{"columns":38,"rows":7}'
wait_for '^Approval +部署.* / Window'
"${cli[@]}" block call -s "$wide" input '{"parts":[{"key":"enter"}]}'
wait_for 'Nothing needs attention'
wait_for '^working +部署'
"${cli[@]}" block call -s smoke resize '{"columns":120,"rows":24}'
wait_for ' +working'

# Change an existing terminal in another session without refreshing the panel.
"${cli[@]}" new worker --shell=none -- /bin/sh -c '
  printf "\033]7501;app=review:state=blocked\007"
  read -r line
  printf "\033]7501;app=review:state=done\007"
  sleep 60
'
wait_for '^ +worker +1 +1'
"${cli[@]}" block call -s worker input '{"parts":[{"key":"enter"}]}'
wait_for ' +done'
wait_for '^ +worker +1 +—'

# Probe the production launch check without submitting a turn to a real agent.
origin=$("${cli[@]}" block call -s smoke snapshot | sed -n 's/.*"origin":"\([^"]*\)".*/\1/p')
scan() {
  "${cli[@]}" do -s smoke aweris_supervisor_run origin="$origin" every=900 ttl=0 paired=true starting=true --json
}
"${cli[@]}" new other --shell=none -- /bin/sh -c '
  printf "\033]7501;app=test:state=done\007"
  read -r line
  printf "\033]7501;app=test:state=blocked\007"
  read -r line
  exit 1
'
wait_for '^ +other +1 '
before=$(scan)
grep -q '"inventory"' <<<"$before"
"${cli[@]}" session move worker --index 1
[[ $(scan) == "$before" ]]

"${cli[@]}" block call -s other input '{"parts":[{"key":"enter"}]}'
wait_for '^ +other +1 +1'
after=$(scan)
[[ $after != "$before" ]]
grep -q '"inventory"' <<<"$after"
"${cli[@]}" block swap -s smoke shell 'Session supervisor'
swapped=$(scan)
grep -q '"inventory"' <<<"$swapped"
[[ $swapped != "$after" ]]
"${cli[@]}" block call -s other input '{"parts":[{"key":"enter"}]}'
for _ in {1..30}; do
  ended=$(scan)
  if ! grep -q '"inventory"' <<<"$ended"; then
    grep -q '"instructions"' <<<"$ended"
    exit 0
  fi
  sleep 0.1
done
echo "Exited terminal was considered unchanged" >&2
exit 1
