#!/bin/bash
set -euo pipefail

if [[ "$(uname -s)" != Darwin || $# -gt 1 ]]; then
  printf '%s\n' 'Usage on macOS: test.sh [AGENT_MAIL_EXECUTABLE]' >&2
  exit 2
fi

cli="${1:-$HOME/.local/bin/agent-mail}"
if [[ "$cli" != /* ]]; then cli="$PWD/$cli"; fi
if [[ ! -x "$cli" ]]; then
  printf 'Agent Mail CLI is unavailable at %s\n' "$cli" >&2
  exit 2
fi

source_dir=$(cd -- "$(dirname -- "$0")" && pwd -P)
sqlite_source="$source_dir/../../packages/agent-mail/node_modules/better-sqlite3/deps/sqlite3/sqlite3.c"
if [[ ! -f "$sqlite_source" ]]; then
  printf '%s\n' 'Run npm ci in packages/agent-mail to install the locked SQLite source.' >&2
  exit 2
fi

stage=$(mktemp -d "${TMPDIR:-/tmp}/agent-mail-status-test.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
project="$stage/test project"
mkdir -p "$project"
"$cli" init --path "$project" >/dev/null

/usr/bin/xcrun --sdk macosx clang -Os -mmacosx-version-min=12.0 \
  -fvisibility=hidden -DSQLITE_OMIT_LOAD_EXTENSION -c "$sqlite_source" -o "$stage/sqlite3.o"
/usr/bin/xcrun --sdk macosx swiftc -swift-version 5 \
  -target "$(uname -m)-apple-macosx12.0" -module-cache-path "$stage/module-cache" \
  -framework AppKit "$source_dir/WorkspaceData.swift" "$source_dir/ReadOnlyTaskSender.swift" \
  "$source_dir/DesktopDiagnostics.swift" "$source_dir/test/Smoke.swift" "$stage/sqlite3.o" \
  -o "$stage/smoke"
"$stage/smoke" "$project" "$cli"
