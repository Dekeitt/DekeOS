#!/usr/bin/env bash
# Instala $PACKAGES desde los .deb de $1 si vienen de la caché; si no, los descarga ahí.
set -euo pipefail
debs=$1
read -ra packages <<< "$PACKAGES"
apt=(sudo apt-get -y --no-install-recommends -o Acquire::Retries=3
     -o Acquire::http::Timeout=30 -o Acquire::https::Timeout=30)

if [ "${CACHE_HIT:-}" = true ]; then
  if "${apt[@]}" install --no-download "$debs"/*.deb && dpkg -s "${packages[@]}" > /dev/null; then
    echo "Paquetes instalados desde la caché"
    exit 0
  fi
  echo "::warning::La caché de paquetes no sirve; se usa la red"
fi
mkdir -p "$debs/partial"
"${apt[@]}" update
"${apt[@]}" -o Dir::Cache::archives="$debs" -o APT::Keep-Downloaded-Packages=true install "${packages[@]}"
# Restos de apt propiedad de root: la caché no podría leerlos.
sudo rm -rf "$debs/partial" "$debs/lock"
