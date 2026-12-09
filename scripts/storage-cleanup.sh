#!/bin/bash
# Storage watchdog for the $HERMES_HOME volume (/opt/data in production).
#
# Two tiers, run hourly by the `storage-watchdog` cron job (no_agent):
#   >= CACHE_THRESHOLD (70%): clear package-manager caches + orphaned scratch.
#                             These refill by ~1GB per heavy `uv`/`npm` install,
#                             so they are what pushes the volume to 95%+.
#   >= THRESHOLD (80%) after the cache sweep: also remove repo node_modules/.venv,
#                             old session files (project dependency trees are
#                             never touched unless caches were not enough).
#
# Silent when healthy or when a sweep freed < MIN_REPORT_MB.
#
# Deployed via cont-init.d/03-hermes-mentor-setup, which copies this from
# the image's staging dir onto the volume at every boot (root-owned scripts/
# elsewhere in the image are NOT writable by the hermes user at runtime, so
# this file must live under $HERMES_HOME). A live edit is lost on the next
# restart: change it in the hermes-mentor repo.

MOUNT="${HERMES_HOME:-/opt/data}"
CACHE_THRESHOLD=70
THRESHOLD=80
MIN_REPORT_MB=50

pct()  { df "$MOUNT" | awk 'NR==2 {gsub(/%/,""); print $5}'; }
used() { df -k "$MOUNT" | awk 'NR==2 {print $3}'; }

usage=$(pct)
used_before=$(used)

if [ "$usage" -lt "$CACHE_THRESHOLD" ]; then
  exit 0
fi

cleaned=""
note() { cleaned="$cleaned\n- $1"; }

# True while a package install is running. Patterns are anchored to the start of
# the command line so agent shell wrappers that merely contain the text, and the
# long-running `npm exec` that serves the Notion MCP, do not count.
install_running() {
  pgrep -f '^(.*/)?(uv|pnpm|pip|yarn)[[:space:]]+(sync|pip|install|add|run)([[:space:]]|$)' >/dev/null 2>&1 && return 0
  pgrep -f '^(node [^ ]*/)?(.*/)?npm[[:space:]]+(install|ci|i|add)([[:space:]]|$)' >/dev/null 2>&1 && return 0
  return 1
}

# ---- Tier 1: caches (never break a working tree) ---------------------------
if install_running; then
  note "caches skipped (an install is running)"
else
  # uv: default cache plus any UV_CACHE_DIR the runtime points at
  # (uv is not on the cron job's PATH: fall back to the user-install location)
  UV_BIN=$(command -v uv 2>/dev/null || true)
  [ -n "$UV_BIN" ] || { [ -x "$MOUNT/home/.local/bin/uv" ] && UV_BIN="$MOUNT/home/.local/bin/uv"; }
  if [ -n "$UV_BIN" ]; then
    for d in "$MOUNT/home/.cache/uv" "$MOUNT/cache/uv" "${UV_CACHE_DIR:-}"; do
      [ -n "$d" ] && [ -d "$d" ] || continue
      sz=$(du -sm "$d" 2>/dev/null | cut -f1)
      UV_CACHE_DIR="$d" "$UV_BIN" cache clean >/dev/null 2>&1
      [ "${sz:-0}" -ge 5 ] && note "uv cache $d (${sz}M)"
    done
  fi
  # npm cache (+ npx installs under HOME). /opt/data/.npm/_npx is deliberately
  # NOT touched: the Notion MCP server runs from it.
  if command -v npm >/dev/null 2>&1; then
    sz=$(du -sm "$MOUNT/home/.npm" 2>/dev/null | cut -f1)
    npm cache clean --force >/dev/null 2>&1
    rm -rf "$MOUNT/home/.npm/_npx"
    [ "${sz:-0}" -ge 5 ] && note "npm cache (${sz}M)"
  fi
  # pnpm cache dir (not the content-addressable store)
  if [ -d "$MOUNT/home/.cache/pnpm" ]; then
    sz=$(du -sm "$MOUNT/home/.cache/pnpm" | cut -f1)
    rm -rf "$MOUNT/home/.cache/pnpm"
    note "pnpm cache (${sz}M)"
  fi
  # pip / virtualenv / headless chrome caches
  for d in "$MOUNT/home/.cache/pip" "$MOUNT/home/.cache/virtualenv" "$MOUNT/home/.cache/google-chrome-for-testing-headless"; do
    [ -d "$d" ] || continue
    sz=$(du -sm "$d" | cut -f1)
    rm -rf "$d"
    [ "$sz" -ge 5 ] && note "$(basename "$d") (${sz}M)"
  done
  # Orphaned scratch Postgres (only when no server is running: a live one
  # would be corrupted mid-delete) and compile caches.
  if ! pgrep -x postgres >/dev/null 2>&1; then
    for d in "$MOUNT"/cache/scratch/pgdata* "$MOUNT"/cache/scratch/lumiq-pg-* "$MOUNT"/cache/scratch/v-pg; do
      [ -d "$d" ] || continue
      sz=$(du -sm "$d" | cut -f1)
      rm -rf "$d"
      note "scratch $(basename "$d") (${sz}M)"
    done
  fi
  rm -rf "$MOUNT/cache/scratch/node-compile-cache" "$MOUNT/cache/scratch/pytest-of-hermes"
fi

usage_after=$(pct)

report() {
  freed_mb=$(( (used_before - $(used)) / 1024 ))
  if [ "$freed_mb" -ge "$MIN_REPORT_MB" ] || [ "$(pct)" -ge "$THRESHOLD" ]; then
    echo "⚠️ Storage watchdog (was ${usage}%, now $(pct)%, freed ~${freed_mb}M)"
    echo ""
    echo "Cleaned:"
    echo -e "$cleaned"
    echo ""
    echo "Current: $(df -h "$MOUNT" | awk 'NR==2 {print $3"/"$2" ("$5" used)"}')"
  fi
}

if [ "$usage_after" -lt "$THRESHOLD" ]; then
  report
  exit 0
fi

# ---- Tier 2: still >= THRESHOLD after caches --------------------------------
# 1. pnpm store (fully regenerable)
if [ -d "$MOUNT/.pnpm-store" ]; then
  size=$(du -sh "$MOUNT/.pnpm-store" | cut -f1)
  rm -rf "$MOUNT/.pnpm-store"
  note ".pnpm-store ($size)"
fi
if [ -d "$MOUNT/home/.local/share/pnpm/store" ]; then
  size=$(du -sh "$MOUNT/home/.local/share/pnpm/store" | cut -f1)
  rm -rf "$MOUNT/home/.local/share/pnpm/store"
  note "pnpm store ($size)"
fi

# 2. node_modules in repos
for nm in "$MOUNT"/repos/*/node_modules; do
  if [ -d "$nm" ]; then
    size=$(du -sh "$nm" | cut -f1)
    rm -rf "$nm"
    note "$nm ($size)"
  fi
done

# 3. .venv in repos
for venv in "$MOUNT"/repos/*/.venv; do
  if [ -d "$venv" ]; then
    size=$(du -sh "$venv" | cut -f1)
    rm -rf "$venv"
    note "$venv ($size)"
  fi
done

# 4. LSP node_modules
if [ -d "$MOUNT/lsp/node_modules" ]; then
  size=$(du -sh "$MOUNT/lsp/node_modules" | cut -f1)
  rm -rf "$MOUNT/lsp/node_modules"
  note "lsp/node_modules ($size)"
fi

# 5. Sessions older than 7 days (by filename date)
cutoff=$(date -d '7 days ago' +%Y%m%d)
session_count=0
for f in "$MOUNT"/sessions/session_202*.json "$MOUNT"/sessions/session_cron_*.json; do
  [ -f "$f" ] || continue
  date_part=$(basename "$f" | grep -oP '20\d{6}')
  if [ -n "$date_part" ] && [ "$date_part" -lt "$cutoff" ]; then
    rm -f "$f"
    session_count=$((session_count + 1))
  fi
done
for f in "$MOUNT"/sessions/202*.jsonl; do
  [ -f "$f" ] || continue
  date_part=$(basename "$f" | grep -oP '20\d{6}')
  if [ -n "$date_part" ] && [ "$date_part" -lt "$cutoff" ]; then
    rm -f "$f"
  fi
done
[ "$session_count" -gt 0 ] && note "$session_count old sessions"

report
