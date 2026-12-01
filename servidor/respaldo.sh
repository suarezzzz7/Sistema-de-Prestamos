#!/usr/bin/env bash
# =====================================================================
# Respaldo de la base del servidor en servidor/respaldos/prestamos_AAAA-MM-DD_HHMM.sql.gz
# Lo corre el cron todos los días a las 21:00. Borra los de más de 30 días.
# Manual: sudo bash /opt/prestamos/servidor/respaldo.sh
#
# v2.4, copia FUERA del servidor (opcional, ver GUIA-ORACLE-CLOUD.md > Respaldos):
#   RCLONE_DESTINO=oci:prestamos-respaldos   en .env  -> sube cada respaldo con rclone
#   RESPALDO_CLAVE_GPG=una-frase-larga       en .env  -> lo sube cifrado (.sql.gz.gpg, AES256)
# Si la subida falla, el respaldo local se conserva y el error queda en el registro.
# =====================================================================
set -euo pipefail
cd "$(dirname "$0")"
if [ -f .env ]; then set -a; . ./.env; set +a; fi
mkdir -p respaldos
SUFIJO="${1:+_$1}"
ARCHIVO="respaldos/prestamos_$(TZ=America/Lima date +%Y-%m-%d_%H%M)${SUFIJO}.sql.gz"
TMP="$ARCHIVO.tmp"
docker compose exec -T db sh -c 'mariadb-dump -uroot -p"$MARIADB_ROOT_PASSWORD" --single-transaction --routines --triggers --events --default-character-set=utf8mb4 --databases prestamos_familiar' | gzip -9 > "$TMP"
# Un respaldo sano termina con la marca "Dump completed".
if ! zcat "$TMP" | tail -n 3 | grep -q "Dump completed"; then
  echo "$(date '+%F %T') [ERROR] respaldo incompleto"; rm -f "$TMP"; exit 1
fi
mv "$TMP" "$ARCHIVO"
chmod 640 "$ARCHIVO"
# El usuario ubuntu puede leerlos para bajarlos a la PC (servidor\bajar-respaldos.ps1).
getent group ubuntu >/dev/null && chgrp ubuntu "$ARCHIVO" || true
find respaldos -name 'prestamos_*.sql.gz' -mtime +30 -delete
echo "$(date '+%F %T') Respaldo creado: $ARCHIVO ($(du -h "$ARCHIVO" | cut -f1))"

# ---- Copia fuera del servidor (opcional) ----
if [ -n "${RCLONE_DESTINO:-}" ]; then
  SUBIR="$ARCHIVO"
  if [ -n "${RESPALDO_CLAVE_GPG:-}" ]; then
    SUBIR="$ARCHIVO.gpg"
    # La frase va por la entrada estándar (no aparece en la lista de procesos).
    if ! printf '%s' "$RESPALDO_CLAVE_GPG" | gpg --batch --yes --quiet --pinentry-mode loopback --passphrase-fd 0 \
         --symmetric --cipher-algo AES256 -o "$SUBIR" "$ARCHIVO"; then
      echo "$(date '+%F %T') [ERROR] no se pudo cifrar con gpg: no se subió nada"; rm -f "$SUBIR"; exit 0
    fi
  fi
  if ! command -v rclone >/dev/null; then
    echo "$(date '+%F %T') [AVISO] RCLONE_DESTINO está en .env pero rclone no está instalado (sudo apt install rclone)"
  elif rclone copy "$SUBIR" "$RCLONE_DESTINO" ${RCLONE_CONFIG:+--config "$RCLONE_CONFIG"} --retries 3 --low-level-retries 5; then
    echo "$(date '+%F %T') Copia fuera del servidor: $RCLONE_DESTINO/$(basename "$SUBIR")"
  else
    echo "$(date '+%F %T') [ERROR] no se pudo subir el respaldo a $RCLONE_DESTINO (el local sí quedó)"
  fi
  [ "$SUBIR" != "$ARCHIVO" ] && rm -f "$SUBIR"
fi
exit 0