#!/usr/bin/env bash
# Instala Zig desde $1 o ziglang.org. El SHA-256 se comprueba siempre, también con caché.
set -euo pipefail
file=$1/zig.tar.xz
verify() { echo "02aa270f183da276e5b5920b1dac44a63f1a49e55050ebde3aecc9eb82f93239  $file" | sha256sum -c -; }

if [ ! -f "$file" ] || ! verify; then
  mkdir -p "$1"
  curl --fail --silent --show-error --location --retry 3 --connect-timeout 20 --max-time 300 \
    https://ziglang.org/download/0.15.2/zig-x86_64-linux-0.15.2.tar.xz -o "$file"
  verify
fi
tar -xf "$file" -C "$RUNNER_TEMP"
echo "$RUNNER_TEMP/zig-x86_64-linux-0.15.2" >> "$GITHUB_PATH"
