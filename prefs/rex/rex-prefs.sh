#!/usr/bin/env bash
#
# Save or restore the Rex app preferences (themes, appearance, sidebar, tabs,
# server options) that are shared across all my Macs.
#
# Rex keeps these in the macOS preferences domain com.superlogical.rex, next to
# per-machine state (window frames, updater timestamps, last focused session,
# server sync records). "save" exports the domain and drops that state, so the
# committed plist holds only settings. Rex stores the custom themes as one JSON
# blob, which a plist shows as base64; "save" writes them to rex-themes.json
# instead, formatted so git diffs show which colors changed.
#
# "restore" packs the themes back into the settings and loads them with
# `defaults import`, which merges its keys into the domain and leaves this
# machine's own state alone.
#
# Keybindings live in rex/init.lua, which install.sh links into ~/.config/rex.

set -o errexit
set -o pipefail
set -o nounset

DOMAIN=com.superlogical.rex
PREFS_DIR="$(cd "$(dirname "$0")" && pwd)"
PREFS_FILE="$PREFS_DIR/$DOMAIN.plist"
THEMES_FILE="$PREFS_DIR/rex-themes.json"

usage() {
    cat <<EOF
Usage: $0 save|restore

  save     Export this Mac's Rex preferences to $PREFS_FILE
           and its custom themes to $THEMES_FILE,
           without per-machine state. Review with git diff, then commit.
  restore  Merge both files into this Mac's Rex preferences.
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
    python3 - "$exported" "$PREFS_FILE" "$THEMES_FILE" <<'PY'
import json
import plistlib
import sys

THEMES_KEY = "Workspace.customThemes"

# Per-machine state: window and panel geometry, updater bookkeeping,
# one-time migration flags, session focus, activity alerts, server routes,
# and who can reach this Mac's server over the tailnet.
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
    "rex.server.tailnet-allow-tailnet-members",
    "rex.server.tailnet-tags",
    "rex.sync.hosts-migrated.v1",
}
STATE_PREFIXES = ("NSWindow Frame ", "NSNavPanel", "NSSplitView Subview Frames ")

src, prefs_dst, themes_dst = sys.argv[1], sys.argv[2], sys.argv[3]
with open(src, "rb") as f:
    prefs = plistlib.load(f)
shared = {
    key: value
    for key, value in prefs.items()
    if key not in STATE_KEYS and not key.startswith(STATE_PREFIXES)
}
state_count = len(prefs) - len(shared)
themes = json.loads(shared.pop(THEMES_KEY, b"[]"))
with open(prefs_dst, "wb") as f:
    plistlib.dump(shared, f, fmt=plistlib.FMT_XML, sort_keys=True)
with open(themes_dst, "w", encoding="utf-8") as f:
    json.dump(themes, f, indent=2, ensure_ascii=False)
    f.write("\n")
print(f"Saved {len(shared)} settings to {prefs_dst} ({state_count} state keys left out)")
print(f"Saved {len(themes)} custom themes to {themes_dst}")
PY
}

function restore_prefs {
    [[ -f "$PREFS_FILE" ]] || die "No saved preferences at $PREFS_FILE"
    [[ -f "$THEMES_FILE" ]] || die "No saved themes at $THEMES_FILE"
    if pgrep -xq Rex; then
        die "Rex is running. Quit it (cmd+q), then run this from another terminal."
    fi
    combined_prefs | defaults import "$DOMAIN" -
    echo "Restored Rex preferences from $PREFS_FILE and $THEMES_FILE"
}

# Prints the saved settings as one plist, with the themes packed back into the
# compact JSON bytes Rex stores.
function combined_prefs {
    python3 - "$PREFS_FILE" "$THEMES_FILE" <<'PY'
import json
import plistlib
import sys

with open(sys.argv[1], "rb") as f:
    prefs = plistlib.load(f)
with open(sys.argv[2], encoding="utf-8") as f:
    themes = json.load(f)
prefs["Workspace.customThemes"] = json.dumps(
    themes, separators=(",", ":"), ensure_ascii=False
).encode("utf-8")
sys.stdout.buffer.write(plistlib.dumps(prefs, fmt=plistlib.FMT_XML))
PY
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
