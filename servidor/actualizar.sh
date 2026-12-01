#!/usr/bin/env bash
# =====================================================================
# Pone en el servidor una versión nueva del sistema, sin tocar los datos ni las claves.
#   1. En la PC: servidor\subir-al-servidor.ps1 (sube el paquete nuevo)
#   2. En el servidor: sudo bash /opt/prestamos/servidor/actualizar.sh
#
# v2.4: antes de reiniciar corre TODAS las pruebas, también las de integración, contra una base MariaDB
# temporal en Docker (se crea y se borra sola; nunca toca la base real). Si una prueba falla, no se
# actualiza nada y el sistema sigue con la versión anterior. Para saltarlas (solo en una emergencia):
#   sudo bash actualizar.sh --sin-pruebas            (o con la ruta del paquete: actualizar.sh RUTA --sin-pruebas)
# Además aplica database_v2/06_mejoras_auditoria.sql y 07_interes_socios_refinanciado.sql, en ese orden (se pueden repetir).
# =====================================================================
set -euo pipefail
PAQUETE="/home/${SUDO_USER:-ubuntu}/prestamos-servidor.tar.gz"
SIN_PRUEBAS=0
for a in "$@"; do
  case "$a" in
    --sin-pruebas) SIN_PRUEBAS=1 ;;
    *) PAQUETE="$a" ;;
  esac
done
cd "$(dirname "$0")"
DIR="$(pwd)"
RAIZ="$(dirname "$DIR")"
if [ "$(id -u)" -ne 0 ]; then echo "Ejecute con sudo."; exit 1; fi

probar() {
  echo "==> Pruebas completas con una base MariaDB temporal (tarda unos minutos)"
  local red=prestamos-pruebas db=prestamos-pruebas-db clave
  clave="$(openssl rand -hex 16)"
  limpiar() { docker rm -f "$db" >/dev/null 2>&1 || true; docker network rm "$red" >/dev/null 2>&1 || true; }
  limpiar
  docker network create "$red" >/dev/null
  docker run -d --rm --name "$db" --network "$red" -e MARIADB_ROOT_PASSWORD="$clave" -e TZ=America/Lima \
    -v "$DIR/mariadb.cnf:/etc/mysql/conf.d/prestamos.cnf:ro" mariadb:11.4 >/dev/null
  local n=0
  until docker exec "$db" healthcheck.sh --connect --innodb_initialized >/dev/null 2>&1; do
    n=$((n + 1)); [ "$n" -gt 60 ] && { echo "   La base de pruebas no arrancó."; limpiar; return 1; }
    sleep 2
  done
  if ! docker run --rm --network "$red" -v "$RAIZ:/proyecto" -w /proyecto/backend -v prestamos-m2:/root/.m2 \
       -e PRESTAMOS_IT=1 -e PRESTAMOS_IT_SERVIDOR="jdbc:mariadb://$db:3306/" -e PRESTAMOS_DB_USER=root \
       -e PRESTAMOS_DB_PASSWORD="$clave" -e TZ=America/Lima -e JAVA_TOOL_OPTIONS=-Xmx384m \
       maven:3.9-eclipse-temurin-21 mvn -q -B test; then
    limpiar; return 1
  fi
  limpiar
  echo "   Todas las pruebas pasaron."
}

echo "==> Respaldo antes de actualizar"
bash ./respaldo.sh antes-de-actualizar
echo "==> Copiando el código nuevo (se conservan .env y respaldos/)"
tar -xzf "$PAQUETE" -C "$RAIZ"
chmod +x ./*.sh
if [ "$SIN_PRUEBAS" -eq 0 ]; then
  if ! probar; then
    echo "[ERROR] Fallaron las pruebas: NO se actualizó la app (sigue funcionando la versión anterior)."
    echo "        Revise el detalle arriba. Para forzar (no recomendado): sudo bash $0 --sin-pruebas"
    exit 1
  fi
else
  echo "==> (Pruebas saltadas con --sin-pruebas)"
fi
echo "==> Compilando la imagen nueva"
docker compose build backend
echo "==> Actualizando la base (06 y 07, en ese orden; se pueden repetir)"
for s in 06_mejoras_auditoria.sql 07_interes_socios_refinanciado.sql; do
  docker compose exec -T db sh -c 'mariadb -uroot -p"$MARIADB_ROOT_PASSWORD" --default-character-set=utf8mb4' \
    < "$RAIZ/database_v2/$s"
done
echo "==> Reiniciando"
docker compose up -d
docker image prune -f >/dev/null
echo "Listo. Revise: sudo docker compose logs --tail 50 backend   y   curl -s https://\$DOMINIO/api/salud"