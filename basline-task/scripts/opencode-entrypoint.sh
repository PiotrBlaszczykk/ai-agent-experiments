#!/bin/sh
set -eu

config_root="${XDG_CONFIG_HOME:-/tmp/opencode-config}/opencode"
mkdir -p "$config_root"
cp /etc/experiment-AGENTS.md "$config_root/AGENTS.md"

exec /usr/local/bin/opencode "$@"

