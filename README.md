# macOS CPU and memory metrics with Vector

This installs [Vector](https://vector.dev/) on macOS and runs it as a per-user `launchd` LaunchAgent. Vector collects system and per-process CPU/memory metrics and sends them to a configurable Prometheus-compatible remote-write endpoint. The installer downloads official Vector release archives from GitHub and verifies their published SHA-256 checksums. **It does not use Homebrew.**

## What is collected

- **System:** Vector `host_metrics` `cpu` and `memory` collectors.
- **Processes:** Vector's native `process` collector, with glob include/exclude filters. It reports per-process CPU and memory; the pipeline drops process virtual-memory and runtime metrics.
- **Cardinality:** process metrics retain `pid` and process `name` so simultaneous processes with the same name remain distinct. The high-cardinality `command` label is removed. PID is necessary for per-process samples, so new processes can create new series over time. System metrics retain the dimensions needed for CPU counters (such as CPU and mode).
- **Frequency:** host metrics are collected every `60` seconds. This produces no more than one sample per time series per minute.

The macOS process CPU value is a usage gauge supplied by Vector's process collector. System CPU is reported as per-CPU counters; sum across CPUs/modes in PromQL for a host-wide total. System memory metrics include the host totals and usage values.

## Requirements

- macOS on Apple Silicon or Intel
- `curl`, `tar`, `shasum`, and `launchctl` (provided by macOS)
- A Prometheus remote-write URL; Basic auth is optional

The installer downloads the Vector archive and checksum from the official `vectordotdev/vector` GitHub release. The current Apple Silicon default is Vector `0.62.0`. The latest upstream release artifact set does not include Intel macOS, so Intel defaults to Vector `0.46.0`, a release with a published Intel macOS archive and the process collector. Set `VECTOR_VERSION` to select a different release if it provides an artifact for your Mac architecture.

## Install

```sh
chmod +x install.sh
./install.sh
```

On the first interactive run, enter the full Prometheus **remote-write URL** (for example `https://prometheus.example/api/v1/write`). Enter a username and password if required; the password prompt is hidden. Leave credentials empty to disable Basic auth. To clear previously saved Basic auth on a rerun, explicitly pass `PROMETHEUS_USERNAME='' PROMETHEUS_PASSWORD=''`.

For unattended installation:

```sh
PROMETHEUS_REMOTE_WRITE_URL='https://prometheus.example/api/v1/write' \
PROMETHEUS_USERNAME='your-user' \
PROMETHEUS_PASSWORD='your-password' \
PROCESS_INCLUDES='*' \
PROCESS_EXCLUDES='*Helper*,mds_stores' \
./install.sh
```

Settings are saved under `~/.config/vector-process-metrics/` with owner-only permissions. The generated Vector config contains credentials and is also owner-only. For a remote endpoint, use HTTPS so Basic-auth credentials are encrypted in transit.

## Process include/exclude filters

`PROCESS_INCLUDES` and `PROCESS_EXCLUDES` accept comma-separated, case-sensitive glob patterns. By default, includes is `*` (all processes) and excludes is empty. Exclusions win over inclusions. You can edit these values in `~/.config/vector-process-metrics/settings.sh` or rerun the installer with updated environment variables; rerunning regenerates and validates the config and restarts the LaunchAgent.

A checked-in example config is [vector.example.toml](vector.example.toml). Its filter block is:

```toml
[sources.host.process.processes]
includes = ["Safari", "Terminal", "com.apple.*"]
excludes = ["*Helper*", "mds_stores"]
```

The generated config is `~/.config/vector-process-metrics/vector.toml`. The pipeline keeps only metrics from the `cpu` and `memory` collectors plus process CPU and resident-memory metrics. It removes the redundant collector tag and the high-cardinality process `command` tag before remote write. Vector currently documents its Prometheus remote-write sink as beta; confirm that status against your chosen Vector release before using it in a production-critical deployment.

## Verify and troubleshoot

```sh
launchctl print "gui/$(id -u)/dev.vector.process-metrics"
"$HOME/Library/Application Support/vector-process-metrics/vector/bin/vector" validate \
  "$HOME/.config/vector-process-metrics/vector.toml"
```

Logs and Vector's data directory are under:

```text
~/Library/Application Support/vector-process-metrics/
```

The LaunchAgent starts at user login (including after a reboot once the user logs in) and is kept alive by `launchd`. It does not run as a privileged boot-time daemon while no user is logged in.

## Uninstall

Run the confirmation-prompted uninstaller:

```sh
./uninstall.sh
```

For unattended use, explicitly confirm deletion of Vector, its LaunchAgent, credentials, config, logs, and buffered data:

```sh
./uninstall.sh --yes
```

The uninstaller leaves the archived Alloy source in this repository and any old Alloy data/config directories untouched.
