#!/usr/bin/env bash
set -euo pipefail

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "This uninstaller supports macOS only." >&2
  exit 1
fi

if [[ $# -gt 1 ]]; then
  echo "Usage: $0 [-y|--yes]" >&2
  exit 2
fi
case "${1-}" in
  ""|-y|--yes) ;;
  *) echo "Usage: $0 [-y|--yes]" >&2; exit 2 ;;
esac

if [[ $# -eq 0 ]]; then
  if [[ ! -t 0 ]]; then
    echo "Refusing to delete Vector data without confirmation. Rerun with -y to confirm." >&2
    exit 2
  fi
  read -r -p "Remove Vector, its config/credentials, logs, and buffered data? [y/N] " answer
  case "$answer" in
    y|Y|yes|YES|Yes) ;;
    *) echo "Uninstall cancelled."; exit 0 ;;
  esac
fi

APP_DIR="$HOME/Library/Application Support/vector-process-metrics"
CONFIG_DIR="$HOME/.config/vector-process-metrics"
PLIST="$HOME/Library/LaunchAgents/dev.vector.process-metrics.plist"
LABEL="dev.vector.process-metrics"
uid=$(id -u)

# A missing or already-unloaded LaunchAgent is not an uninstall failure.
launchctl bootout "gui/$uid" "$PLIST" >/dev/null 2>&1 || true
launchctl bootout "gui/$uid/$LABEL" >/dev/null 2>&1 || true
rm -f "$PLIST"

# Removes Vector, its WAL/data and logs, plus endpoint credentials and filters.
rm -rf "$APP_DIR" "$CONFIG_DIR"

echo "Removed Vector process metrics, its LaunchAgent, configuration, credentials, and local data."
echo "The archived Alloy source in this repository and any previous Alloy data directories were left untouched."
