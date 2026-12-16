#!/usr/bin/env bash
#
# Save or restore the Rex app preferences (themes, appearance, sidebar, tabs,
# server options) that are shared across all my Macs.
#
# Rex keeps these in the macOS preferences domain com.superlogical.rex, next to
# per-machine state (window frames, updater timestamps, last focused session,
# server sync records). "save" exports the domain and drops that state, so the
# committed plist holds only settings. "restore" imports the plist with
# `defaults import`, which merges its keys into the domain and leaves this
# machine's own state alone.
#
# Keybindings live in rex/init.lua, which install.sh links into ~/.config/rex.

set -o errexit
set -o pipefail
set -o nounset

DOMAIN=com.superlogical.rex
PREFS_FILE="$(cd "$(dirname "$0")" && pwd)/$DOMAIN.plist"

usage() {
    cat <<EOF
Usage: $0 save|restore

  save     Export this Mac's Rex preferences to $PREFS_FILE,
           without per-machine state. Review with git diff, then commit.
  restore  Merge $PREFS_FILE into this Mac's Rex preferences.
           Quit Rex first; a running Rex can overwrite the change.
EOF
}

function die {
    echo "$@" >&2
    exit 1
}

function save_prefs {
    local exported
    exported="$(mktemp)"
    trap 'rm -f "$exported"' RETURN
    defaults export "$DOMAIN" "$exported" || die "Could not export $DOMAIN. Has Rex been run on this Mac?"
    python3 - "$exported" "$PREFS_FILE" <<'PY'
import plistlib
import sys

# Per-machine state: window and panel geometry, updater bookkeeping,
# one-time migration flags, session focus, activity alerts, server routes.
STATE_KEYS = {
    "NSOSPLastRootDirectory",
    "Onboarding.firstRun",
    "RexSync.servers",
    "SUHasLaunchedBefore",
    "SULastCheckTime",
    "SUUpdateGroupIdentifier",
    "Workspace.lastFocusedSession",
    "Workspace.programActivitySeen",
    "rex.local-server.cached-route.v1",
    "rex.server.hosted-web-client-origin-removed",
    "rex.sync.hosts-migrated.v1",
}
STATE_PREFIXES = ("NSWindow Frame ", "NSNavPanel")

src, dst = sys.argv[1], sys.argv[2]
with open(src, "rb") as f:
    prefs = plistlib.load(f)
shared = {
    key: value
    for key, value in prefs.items()
    if key not in STATE_KEYS and not key.startswith(STATE_PREFIXES)
}
with open(dst, "wb") as f:
    plistlib.dump(shared, f, fmt=plistlib.FMT_XML, sort_keys=True)
print(f"Saved {len(shared)} settings to {dst} ({len(prefs) - len(shared)} state keys left out)")
PY
}

function restore_prefs {
    [[ -f "$PREFS_FILE" ]] || die "No saved preferences at $PREFS_FILE"
    if pgrep -xq Rex; then
        die "Rex is running. Quit it (cmd+q), then run this from another terminal."
    fi
    defaults import "$DOMAIN" "$PREFS_FILE"
    echo "Restored Rex preferences from $PREFS_FILE"
}

case "${1:-}" in
    save) save_prefs ;;
    restore) restore_prefs ;;
    -h | --help) usage ;;
    *)
        usage >&2
        exit 1
        ;;
esac
