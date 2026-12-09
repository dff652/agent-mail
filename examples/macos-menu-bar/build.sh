#!/bin/bash
set -euo pipefail

usage() {
  printf '%s\n' 'Usage' \
    '  build.sh --output APP [--path PROJECT] [--agent-mail EXECUTABLE]' \
    '  PROJECT defaults to the working directory. EXECUTABLE defaults to ~/.local/bin/agent-mail.'
}

project=$PWD
output=
cli="$HOME/.local/bin/agent-mail"
while (( $# )); do
  case "$1" in
    --path|--output|--agent-mail)
      if (( $# < 2 )) || [[ -z "$2" ]]; then
        printf 'Missing value for %s\n' "$1" >&2
        exit 2
      fi
      case "$1" in
        --path) project=$2 ;;
        --output) output=$2 ;;
        --agent-mail) cli=$2 ;;
      esac
      shift 2
      ;;
    --help|-h) usage; exit 0 ;;
    *) usage >&2; exit 2 ;;
  esac
done

if [[ "$(uname -s)" != Darwin ]]; then
  printf '%s\n' 'Building Agent Mail for macOS requires macOS.' >&2
  exit 2
fi
if [[ "$output" != *.app ]]; then
  usage >&2
  exit 2
fi
if [[ "$output" != /* ]]; then output="$PWD/$output"; fi
if [[ "$cli" != /* ]]; then cli="$PWD/$cli"; fi
if [[ ! -x "$cli" ]]; then
  printf 'Agent Mail CLI is unavailable at %s\n' "$cli" >&2
  exit 2
fi
if [[ -e "$output" || -L "$output" ]]; then
  printf 'The output already exists at %s\n' "$output" >&2
  exit 2
fi

project=$(cd -- "$project" && pwd -P)
source_dir=$(cd -- "$(dirname -- "$0")" && pwd -P)
repo_dir=$(cd -- "$source_dir/../.." && pwd -P)
sqlite_source="$repo_dir/packages/agent-mail/node_modules/better-sqlite3/deps/sqlite3/sqlite3.c"
if [[ ! -f "$sqlite_source" ]]; then
  printf '%s\n' 'Run npm ci in packages/agent-mail to install the locked SQLite source.' >&2
  exit 2
fi
stage=$(mktemp -d "${TMPDIR:-/tmp}/agent-mail-app.XXXXXX")
trap 'rm -rf -- "$stage"' EXIT
app="$stage/Agent Mail.app"
contents="$app/Contents"
mkdir -p "$contents/MacOS" "$contents/Resources"

cp "$source_dir/Info.plist" "$contents/Info.plist"
cp -R "$source_dir/zh-Hans.lproj" "$contents/Resources/"
cp "$repo_dir/LICENSE" "$contents/Resources/LICENSE.txt"
cp "$repo_dir/NOTICE" "$contents/Resources/NOTICE.txt"
cp "$source_dir/CHANGELOG.md" "$contents/Resources/CHANGELOG.md"
/usr/bin/xcrun --sdk macosx swift -module-cache-path "$stage/module-cache" \
  "$source_dir/generate-icon.swift" "$stage/AppIcon.iconset"
/usr/bin/iconutil -c icns "$stage/AppIcon.iconset" -o "$contents/Resources/AppIcon.icns"
/usr/bin/plutil -replace AgentMailProject -string "$project" "$contents/Info.plist"
/usr/bin/plutil -replace AgentMailExecutable -string "$cli" "$contents/Info.plist"
if revision=$(git -C "$repo_dir" rev-parse --short=12 HEAD 2>/dev/null); then
  /usr/bin/plutil -replace AgentMailSourceRevision -string "$revision" "$contents/Info.plist"
  if [[ -n "$(git -C "$repo_dir" status --porcelain -- examples/macos-menu-bar LICENSE NOTICE packages/agent-mail/package-lock.json)" ]]; then
    /usr/bin/plutil -replace AgentMailLocalChanges -bool YES "$contents/Info.plist"
  fi
fi
launcher="$contents/Resources/Open Agent Mail.command"
{
  printf '#!/bin/bash\n'
  printf 'exec %q tui --path %q\n' "$cli" "$project"
} > "$launcher"
chmod 755 "$launcher"

# Match the mailbox's SQLite implementation for read-only WAL access.
/usr/bin/xcrun --sdk macosx clang -Os -mmacosx-version-min=12.0 \
  -fvisibility=hidden -DSQLITE_OMIT_LOAD_EXTENSION -c "$sqlite_source" -o "$stage/sqlite3.o"
/usr/bin/xcrun --sdk macosx swiftc -O -swift-version 5 \
  -target "$(uname -m)-apple-macosx12.0" -module-cache-path "$stage/module-cache" \
  -framework AppKit "$source_dir/AgentMailStatus.swift" "$source_dir/WorkspaceData.swift" \
  "$source_dir/WorkspaceView.swift" "$source_dir/DesktopAboutView.swift" \
  "$source_dir/DesktopDiagnostics.swift" \
  "$source_dir/ReadOnlyTaskSender.swift" "$stage/sqlite3.o" \
  -o "$contents/MacOS/AgentMailStatus"
/usr/bin/plutil -lint "$contents/Info.plist" >/dev/null
/usr/bin/codesign --force --sign - --timestamp=none "$app"
mkdir -p "$(dirname -- "$output")"
if [[ -e "$output" || -L "$output" ]]; then
  printf 'The output already exists at %s\n' "$output" >&2
  exit 2
fi
mv "$app" "$output"
printf '%s\n' "$output"
