#!/usr/bin/env bash
set -euo pipefail

tool=$1
bin=${2:-${tool##*:}}
if [[ -z $(mise ls --current --no-header -- "$tool") ]]; then
  echo "No active mise version for $tool. Check the declaration and trust status of mise.toml." >&2
  exit 1
fi

if ! expected=$(mise which -t "$tool" "$bin" 2>/dev/null); then
  echo "Run task setup to install $bin." >&2
  exit 1
fi

actual=$(command -v "$bin" || true)
if [[ ! "$actual" -ef "$expected" && ! "$actual" -ef "$(command -v mise)" ]]; then
  echo "Activate mise or run the task with mise exec -- so $bin resolves to $expected." >&2
  exit 1
fi
