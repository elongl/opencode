#!/usr/bin/env bash
# Builds this checkout's desktop app and installs it as ~/Applications/OpenCode.app, without
# ever touching the wrong profile. See FORK.md.
#
#   fork/install.sh              detached (the build takes minutes), logs to
#                                $TMPDIR/opencode-fork-install.log, posts a macOS notification
#   fork/install.sh --foreground same, attached to this terminal
#   fork/install.sh --when-idle  relaunch only once the app is in the background or the user has
#                                been idle for 5 minutes (for unattended installs)
#
# Safety:
# - Builds `release-quick`: optimized, minutes not the hour `release` takes, and never with debug
#   assertions. A debug-assertions build reads `rune-opencode.debug`, an empty profile, so the app
#   looks reset (`apps/desktop/src/workspace/system/dirs.rs`).
# - Backs up the real profile's database before installing (last 10 kept).
# - After the relaunch, checks the app is writing the real profile, not the debug one.
set -euo pipefail

LOG="${TMPDIR:-/tmp}/opencode-fork-install.log"
foreground=0
for arg in "$@"; do
  case "$arg" in
    --foreground) foreground=1 ;;
    # mac-app waits until the app isn't frontmost or the user is idle this long, and also while
    # the app reports it is busy.
    --when-idle) export MAC_APP_FLAGS="--wait-idle 300" ;;
    *) echo "unknown argument: $arg" >&2; exit 2 ;;
  esac
done
if [[ $foreground == 0 ]]; then
  # A build of several minutes shouldn't hold the caller's shell. The OpenCode server runs apart
  # from the app, so the relaunch doesn't stop it or a session that started this.
  nohup perl -MPOSIX=setsid -e 'setsid; exec @ARGV' "$0" --foreground "$@" >"$LOG" 2>&1 </dev/null &
  disown
  echo "installing in the background; log: $LOG"
  exit 0
fi

export PATH="/opt/homebrew/bin:/usr/local/bin:$PATH"
DESKTOP="$(cd "$(dirname "$0")/../packages/desktop" && pwd)"
cd "$DESKTOP"
export PATH="$(dirname "$(rustup which cargo)"):$PATH"

SUPPORT="$HOME/Library/Application Support"
REAL="$SUPPORT/rune-opencode"
DEBUG="$SUPPORT/rune-opencode.debug"
BACKUPS="$SUPPORT/rune-opencode.backups"
PROFILE=release-quick

say() { echo "$(date '+%F %T') $*"; }
notify() { osascript -e "display notification \"$1\" with title \"OpenCode install\"" >/dev/null 2>&1 || true; }
fail() { say "FAILED: $1"; notify "Failed: $1 (log: $LOG)"; exit 1; }

# A stray override must not turn debug assertions (and so the debug profile) back on, and a
# packaged channel would pick another profile folder.
unset CARGO_PROFILE_RELEASE_QUICK_DEBUG_ASSERTIONS CARGO_PROFILE_RELEASE_DEBUG_ASSERTIONS \
  OPENCODE_RUNE_BUILD_CHANNEL OPENCODE_RUNE_PACKAGED OPENCODE_RUNE_BUNDLE_ID RUNE_DIRS_ROOT
# Named and drawn like the regular app, not "OpenCode Dev" with the blue dev icon. The title is
# compiled in (window title, menus); the name and icon are the bundle's.
export OPENCODE_RUNE_WINDOW_TITLE=OpenCode OPENCODE_RUNE_APP_NAME=OpenCode
export OPENCODE_RUNE_ICON="$DESKTOP/apps/desktop/assets/icon-prod/icon.icns"

say "building $(git rev-parse --short HEAD) ($PROFILE)"
cargo build -p opencode-desktop --profile "$PROFILE" || fail "build"
bin="$DESKTOP/target/$PROFILE/opencode-desktop"
[[ -x "$bin" ]] || fail "no binary at $bin"

if [[ -f "$REAL/opencode.sqlite" ]]; then
  mkdir -p "$BACKUPS"
  backup="$BACKUPS/opencode-$(date '+%Y%m%d-%H%M%S').sqlite"
  # The app holds its database with `locking_mode = EXCLUSIVE`, so SQLite's online backup can't
  # read it. Clone the database and its WAL instead (APFS `cp -c` is instant), fold the WAL into
  # the copy, and keep it only if it checks out; a copy taken mid-write is retried.
  ok=0
  for _ in 1 2 3 4 5; do
    rm -f "$backup" "$backup-wal" "$backup-shm"
    cp -c "$REAL/opencode.sqlite" "$backup"
    [[ -f "$REAL/opencode.sqlite-wal" ]] && cp -c "$REAL/opencode.sqlite-wal" "$backup-wal"
    if [[ "$(sqlite3 "$backup" "PRAGMA wal_checkpoint(TRUNCATE); PRAGMA journal_mode = DELETE; PRAGMA quick_check;" 2>/dev/null | tail -1)" == ok ]]; then
      ok=1
      break
    fi
    sleep 1
  done
  rm -f "$backup-wal" "$backup-shm"
  [[ $ok == 1 ]] || { rm -f "$backup"; fail "profile backup (no consistent copy after 5 tries)"; }
  say "profile backed up to $backup"
  ls -1t "$BACKUPS"/opencode-*.sqlite | tail -n +11 | while read -r old; do rm -f "$old"; done
fi

# The app used to install as "OpenCode Dev.app". The installer only quits a running copy at the
# path it installs to, so quit the old one and move it to the Trash first.
old_app="$HOME/Applications/OpenCode Dev.app"
if [[ -d "$old_app" ]]; then
  say "retiring $old_app"
  old_exe="$old_app/Contents/MacOS/opencode-desktop"
  osascript -e 'quit app "OpenCode Dev"' >/dev/null 2>&1 || true
  for _ in $(seq 1 20); do pgrep -f "$old_exe" >/dev/null || break; sleep 1; done
  pgrep -f "$old_exe" >/dev/null && fail "the old OpenCode Dev app did not quit"
  mv "$old_app" "$HOME/.Trash/OpenCode Dev $(date '+%Y%m%d-%H%M%S').app" || fail "moving the old app to the Trash"
fi

say "installing and relaunching"
apps/desktop/scripts/bundle.sh "$bin" --live >/dev/null || fail "install (bundle.sh)"

# Which profile database the relaunched app holds open.
exe="$HOME/Applications/OpenCode.app/Contents/MacOS/opencode-desktop"
for _ in $(seq 1 30); do
  open_dbs="$(for pid in $(pgrep -f "$exe"); do lsof -p "$pid" -Fn 2>/dev/null; done | grep '/opencode.sqlite$' || true)"
  if grep -qF "n$DEBUG/" <<<"$open_dbs"; then
    fail "the app opened the debug profile ($DEBUG)"
  fi
  if grep -qF "n$REAL/" <<<"$open_dbs"; then
    say "done: the app is using $REAL"
    notify "Installed $(git rev-parse --short HEAD); profile OK"
    exit 0
  fi
  sleep 1
done
fail "could not confirm the app opened $REAL within 30s of relaunching"
