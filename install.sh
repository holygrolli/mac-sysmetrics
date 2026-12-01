#!/usr/bin/env bash
set -euo pipefail

# Install Vector from its official public GitHub release artifacts and configure
# a per-user launchd agent. No package manager is used.

if [[ "$(uname -s)" != "Darwin" ]]; then
  echo "This installer supports macOS only." >&2
  exit 1
fi

APP_DIR="$HOME/Library/Application Support/vector-process-metrics"
CONFIG_DIR="$HOME/.config/vector-process-metrics"
LOG_DIR="$APP_DIR/logs"
SETTINGS_FILE="$CONFIG_DIR/settings.sh"
CONFIG_FILE="$CONFIG_DIR/vector.toml"
VECTOR_PREFIX="$APP_DIR/vector"
VECTOR_BIN="$VECTOR_PREFIX/bin/vector"
AGENT_DIR="$HOME/Library/LaunchAgents"
PLIST="$AGENT_DIR/dev.vector.process-metrics.plist"

mkdir -p "$APP_DIR" "$CONFIG_DIR" "$LOG_DIR" "$AGENT_DIR"
chmod 700 "$CONFIG_DIR"

input_url=${PROMETHEUS_REMOTE_WRITE_URL-}
input_username=${PROMETHEUS_USERNAME-}
input_password=${PROMETHEUS_PASSWORD-}
input_includes=${PROCESS_INCLUDES-}
input_excludes=${PROCESS_EXCLUDES-}
has_url=${PROMETHEUS_REMOTE_WRITE_URL+x}
has_username=${PROMETHEUS_USERNAME+x}
has_password=${PROMETHEUS_PASSWORD+x}
has_includes=${PROCESS_INCLUDES+x}
has_excludes=${PROCESS_EXCLUDES+x}

REMOTE_WRITE_URL=""
PROM_USER=""
PROM_PASSWORD=""
PROCESS_INCLUDES="*"
PROCESS_EXCLUDES=""
if [[ -f "$SETTINGS_FILE" ]]; then
  # This is an owner-only file written below using shell-safe %q quoting.
  # shellcheck disable=SC1090
  source "$SETTINGS_FILE"
fi
[[ -n "$has_url" ]] && REMOTE_WRITE_URL=$input_url
[[ -n "$has_username" ]] && PROM_USER=$input_username
[[ -n "$has_password" ]] && PROM_PASSWORD=$input_password
[[ -n "$has_includes" ]] && PROCESS_INCLUDES=$input_includes
[[ -n "$has_excludes" ]] && PROCESS_EXCLUDES=$input_excludes

if [[ -z "$REMOTE_WRITE_URL" && -t 0 ]]; then
  read -r -p "Prometheus remote_write URL: " REMOTE_WRITE_URL
fi
if [[ -z "$REMOTE_WRITE_URL" ]]; then
  echo "Set PROMETHEUS_REMOTE_WRITE_URL before installing." >&2
  exit 1
fi

if [[ -t 0 ]]; then
  if [[ -z "$has_username" ]]; then
    read -r -p "Basic-auth username [${PROM_USER}]: " entered
    [[ -n "$entered" ]] && PROM_USER=$entered
  fi
  if [[ -z "$has_password" ]]; then
    read -r -s -p "Basic-auth password (press Enter to keep existing): " entered
    printf '\n'
    [[ -n "$entered" ]] && PROM_PASSWORD=$entered
  fi
  if [[ -z "$has_includes" ]]; then
    read -r -p "Process include globs, comma-separated [${PROCESS_INCLUDES}]: " entered
    [[ -n "$entered" ]] && PROCESS_INCLUDES=$entered
  fi
  if [[ -z "$has_excludes" ]]; then
    read -r -p "Process exclude globs, comma-separated [${PROCESS_EXCLUDES}]: " entered
    [[ -n "$entered" ]] && PROCESS_EXCLUDES=$entered
  fi
fi
if [[ -n "$PROM_USER" && -z "$PROM_PASSWORD" ]]; then
  echo "A basic-auth username requires a password." >&2
  exit 1
fi
if [[ -z "$PROM_USER" && -n "$PROM_PASSWORD" ]]; then
  echo "A basic-auth password requires a username." >&2
  exit 1
fi
[[ -z "$PROCESS_INCLUDES" ]] && PROCESS_INCLUDES='*'

# Vector's newest macOS release artifacts are arm64. Keep Intel Macs working
# with the newest upstream Intel macOS artifact that includes the process source.
VECTOR_ARCH=$(uname -m)
case "$VECTOR_ARCH" in
  arm64|aarch64)
    VECTOR_TARGET="arm64-apple-darwin"
    DEFAULT_VECTOR_VERSION="0.62.0"
    ;;
  x86_64)
    VECTOR_TARGET="x86_64-apple-darwin"
    DEFAULT_VECTOR_VERSION="0.46.0"
    ;;
  *)
    echo "Unsupported Mac architecture: $VECTOR_ARCH" >&2
    exit 1
    ;;
esac
VECTOR_VERSION=${VECTOR_VERSION:-$DEFAULT_VECTOR_VERSION}
VECTOR_ARCHIVE="vector-${VECTOR_VERSION}-${VECTOR_TARGET}.tar.gz"
RELEASE_URL="https://github.com/vectordotdev/vector/releases/download/v${VECTOR_VERSION}"

# Quote a value as one TOML basic string.
toml_quote() {
  local value=$1
  value=${value//\\/\\\\}
  value=${value//\"/\\\"}
  value=${value//$'\n'/\\n}
  value=${value//$'\r'/\\r}
  value=${value//$'\t'/\\t}
  printf '"%s"' "$value"
}

# Convert comma-separated glob patterns into a TOML string array.
toml_pattern_array() {
  local csv=$1 item first=1
  case "$csv" in
    *[![:space:],]*) ;;
    *) printf '[]'; return ;;
  esac
  local -a items=()
  IFS=',' read -r -a items <<< "$csv"
  printf '['
  for item in "${items[@]}"; do
    item="${item#"${item%%[![:space:]]*}"}"
    item="${item%"${item##*[![:space:]]}"}"
    [[ -z "$item" ]] && continue
    [[ $first -eq 1 ]] || printf ', '
    toml_quote "$item"
    first=0
  done
  printf ']'
}

# Store installer settings securely so reruns can keep existing values.
printf -v quoted_url '%q' "$REMOTE_WRITE_URL"
printf -v quoted_user '%q' "$PROM_USER"
printf -v quoted_password '%q' "$PROM_PASSWORD"
printf -v quoted_includes '%q' "$PROCESS_INCLUDES"
printf -v quoted_excludes '%q' "$PROCESS_EXCLUDES"
{
  printf 'REMOTE_WRITE_URL=%s\n' "$quoted_url"
  printf 'PROM_USER=%s\n' "$quoted_user"
  printf 'PROM_PASSWORD=%s\n' "$quoted_password"
  printf 'PROCESS_INCLUDES=%s\n' "$quoted_includes"
  printf 'PROCESS_EXCLUDES=%s\n' "$quoted_excludes"
} > "$SETTINGS_FILE"
chmod 600 "$SETTINGS_FILE"

# Prepare a temporary install and validate the generated config before replacing
# a working Vector binary or stopping an already-running LaunchAgent.
TMP_DIR=$(mktemp -d "${TMPDIR:-/tmp}/vector-process-metrics.XXXXXX")
trap 'rm -rf "$TMP_DIR"' EXIT
mkdir -p "$TMP_DIR/unpacked" "$TMP_DIR/bin"
curl --fail --location --silent --show-error --proto '=https' --tlsv1.2 \
  "$RELEASE_URL/$VECTOR_ARCHIVE" -o "$TMP_DIR/$VECTOR_ARCHIVE"
curl --fail --location --silent --show-error --proto '=https' --tlsv1.2 \
  "$RELEASE_URL/vector-${VECTOR_VERSION}-SHA256SUMS" -o "$TMP_DIR/SHA256SUMS"
(
  cd "$TMP_DIR"
  grep -F "  $VECTOR_ARCHIVE" SHA256SUMS | shasum -a 256 -c -
)
tar -xzf "$TMP_DIR/$VECTOR_ARCHIVE" -C "$TMP_DIR/unpacked" --strip-components=2
if [[ ! -x "$TMP_DIR/unpacked/bin/vector" ]]; then
  echo "Vector archive did not contain bin/vector." >&2
  exit 1
fi

includes_toml=$(toml_pattern_array "$PROCESS_INCLUDES")
excludes_toml=$(toml_pattern_array "$PROCESS_EXCLUDES")
url_toml=$(toml_quote "$REMOTE_WRITE_URL")
{
  printf 'data_dir = %s\n\n' "$(toml_quote "$APP_DIR/data")"
  cat <<'TOML'
[sources.host]
type = "host_metrics"
collectors = ["cpu", "memory", "process"]
scrape_interval_secs = 60

[sources.host.process.processes]
TOML
  printf 'includes = %s\n' "$includes_toml"
  printf 'excludes = %s\n\n' "$excludes_toml"
  cat <<'TOML'
[transforms.cpu_memory_only]
type = "filter"
inputs = ["host"]

[transforms.cpu_memory_only.condition]
type = "vrl"
source = '''
collector = string!(.tags.collector)
name = string!(.name)
process_metric = collector == "process" && includes(["process_cpu_usage", "host_process_cpu_usage", "process_memory_usage", "host_process_memory_usage"], name)
collector == "cpu" || collector == "memory" || process_metric
'''

[transforms.minimal_process_labels]
type = "remap"
inputs = ["cpu_memory_only"]
source = '''
collector = string!(.tags.collector)
del(.tags.collector)
if collector == "process" {
  # PID distinguishes simultaneously running processes with the same name;
  # command is high-cardinality and not needed for CPU/memory monitoring.
  del(.tags.command)
}
'''

[sinks.prometheus]
type = "prometheus_remote_write"
inputs = ["minimal_process_labels"]
TOML
  printf 'endpoint = %s\n' "$url_toml"
  if [[ -n "$PROM_USER" ]]; then
    printf '\n[sinks.prometheus.auth]\nstrategy = "basic"\n'
    printf 'user = %s\n' "$(toml_quote "$PROM_USER")"
    printf 'password = %s\n' "$(toml_quote "$PROM_PASSWORD")"
  fi
} > "$TMP_DIR/vector.toml"
chmod 600 "$TMP_DIR/vector.toml"
mkdir -p "$APP_DIR/data"
"$TMP_DIR/unpacked/bin/vector" validate --skip-healthchecks "$TMP_DIR/vector.toml"

# Install the verified binary and config, then restart the user's login agent.
uid=$(id -u)
launchctl bootout "gui/$uid" "$PLIST" >/dev/null 2>&1 || true
mkdir -p "$VECTOR_PREFIX/bin" "$APP_DIR/data"
install -m 755 "$TMP_DIR/unpacked/bin/vector" "$VECTOR_BIN"
install -m 600 "$TMP_DIR/vector.toml" "$CONFIG_FILE"

xml_escape() {
  printf '%s' "$1" | sed -e 's/&/\&amp;/g' -e 's/</\&lt;/g' -e 's/>/\&gt;/g' -e 's/\"/\&quot;/g' -e "s/'/\&apos;/g"
}
plist_string() { printf '    <string>%s</string>\n' "$(xml_escape "$1")"; }
cat > "$PLIST" <<PLIST_XML
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>Label</key><string>dev.vector.process-metrics</string>
  <key>ProgramArguments</key><array>
$(plist_string "$VECTOR_BIN")$(plist_string "--config")$(plist_string "$CONFIG_FILE")
  </array>
  <key>RunAtLoad</key><true/>
  <key>KeepAlive</key><true/>
  <key>StandardOutPath</key><string>$(xml_escape "$LOG_DIR/vector.out.log")</string>
  <key>StandardErrorPath</key><string>$(xml_escape "$LOG_DIR/vector.err.log")</string>
</dict></plist>
PLIST_XML
chmod 600 "$PLIST"
plutil -lint "$PLIST" >/dev/null
launchctl bootstrap "gui/$uid" "$PLIST"
launchctl kickstart -k "gui/$uid/dev.vector.process-metrics"

echo "Installed Vector $VECTOR_VERSION from the official GitHub release and started its LaunchAgent."
echo "Config: $CONFIG_FILE"
echo "Rerun this script to apply endpoint, credentials, or process-filter changes."
