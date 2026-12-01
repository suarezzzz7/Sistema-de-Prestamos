#!/usr/bin/env bash
# Avisa a DuckDNS la IP pública actual del servidor (el cron lo corre cada 5 minutos).
set -euo pipefail
cd "$(dirname "$0")"
set -a; . ./.env; set +a
R=$(curl -fsS --max-time 20 "https://www.duckdns.org/update?domains=${DUCKDNS_SUBDOMINIO}&token=${DUCKDNS_TOKEN}&ip=")
[ "$R" = "OK" ] && echo "DuckDNS: OK" || { echo "DuckDNS respondió: $R"; exit 1; }
