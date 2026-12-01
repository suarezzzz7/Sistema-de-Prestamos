#!/usr/bin/env bash
# =====================================================================
# Sistema de Préstamos · instalación en el servidor (Ubuntu en Oracle Cloud). Ejecutar UNA vez:
#   sudo bash /opt/prestamos/servidor/instalar.sh ~/prestamos_AAAA-MM-DD_HHMM.sql
# Hace: memoria de intercambio, Docker, firewall 80/443, hora de Lima, claves aleatorias en .env,
# importa su respaldo, crea el usuario de la app sin permisos de borrar, arranca todo y programa
# el respaldo diario (21:00) y la actualización de DuckDNS (cada 5 min).
# Se puede volver a ejecutar: no cambia las claves que ya existen ni vuelve a importar si ya hay datos.
# =====================================================================
set -euo pipefail
cd "$(dirname "$0")"
DIR="$(pwd)"
RESPALDO="${1:-}"

if [ "$(id -u)" -ne 0 ]; then echo "Ejecute con sudo: sudo bash $0 $*"; exit 1; fi
paso() { echo; echo "==> $*"; }

paso "1/8 Memoria de intercambio (swap) de 2 GB, para compilar sin quedarse sin memoria"
if ! swapon --show | grep -q .; then
  fallocate -l 2G /swapfile && chmod 600 /swapfile && mkswap /swapfile >/dev/null && swapon /swapfile
  grep -q '^/swapfile' /etc/fstab || echo '/swapfile none swap sw 0 0' >> /etc/fstab
  echo "   swap creado."
else
  echo "   ya existe."
fi

paso "2/8 Hora del servidor: America/Lima"
timedatectl set-timezone America/Lima || true

paso "3/8 Firewall del sistema: abrir 80 y 443 (las imágenes de Oracle traen todo cerrado)"
# Va antes de instalar Docker, para que las reglas guardadas no incluyan las de Docker.
command -v netfilter-persistent >/dev/null || \
  { apt-get update -qq && DEBIAN_FRONTEND=noninteractive apt-get install -y -qq iptables-persistent >/dev/null; }
for p in 80 443; do
  iptables -C INPUT -p tcp --dport "$p" -m state --state NEW -j ACCEPT 2>/dev/null || \
    iptables -I INPUT 5 -p tcp --dport "$p" -m state --state NEW -j ACCEPT
done
netfilter-persistent save >/dev/null 2>&1 || true

paso "4/8 Docker"
if ! command -v docker >/dev/null; then
  curl -fsSL https://get.docker.com | sh
fi
systemctl enable --now docker
USUARIO="${SUDO_USER:-ubuntu}"
usermod -aG docker "$USUARIO" || true

paso "5/8 Claves (archivo .env, solo lo puede leer root)"
if [ ! -f .env ]; then
  read -rp "   Su dominio completo (ej. prestamos-familia.duckdns.org): " DOMINIO
  read -rp "   Solo la parte de DuckDNS (ej. prestamos-familia): " SUBDOMINIO
  read -rsp "   Token de DuckDNS (no se verá al escribir): " TOKEN; echo
  clave() { openssl rand -hex "$1"; }
  MEM=$(awk '/MemTotal/ {print int($2/1024)}' /proc/meminfo)
  if [ "$MEM" -lt 2000 ]; then MEMJ=256m; else MEMJ=512m; fi
  umask 077
  cat > .env <<EOF
# Creado por instalar.sh el $(date '+%Y-%m-%d %H:%M'). NO lo comparta ni lo suba a ningún lado.
DOMINIO=$DOMINIO
DUCKDNS_SUBDOMINIO=$SUBDOMINIO
DUCKDNS_TOKEN=$TOKEN
CLAVE_ROOT_DB=$(clave 24)
CLAVE_APP_DB=$(clave 24)
JWT_SECRETO=$(clave 48)
MEMORIA_JAVA=$MEMJ
EOF
  chmod 600 .env
  echo "   .env creado con claves aleatorias."
else
  echo "   .env ya existe: se conservan las claves."
fi
set -a; . ./.env; set +a
umask 022
mkdir -p respaldos && chmod 755 respaldos
chmod +x "$DIR"/*.sh
echo "   Avisando a DuckDNS la IP de este servidor..."
bash "$DIR/duckdns.sh" || echo "   (DuckDNS no respondió OK: revise DUCKDNS_TOKEN y DUCKDNS_SUBDOMINIO en .env)"

paso "6/8 Base de datos"
docker compose up -d db
echo -n "   esperando a MariaDB"
until [ "$(docker inspect -f '{{.State.Health.Status}}' prestamos-db-1 2>/dev/null)" = "healthy" ]; do echo -n "."; sleep 3; done; echo
TABLAS=$(docker compose exec -T db sh -c 'mariadb -uroot -p"$MARIADB_ROOT_PASSWORD" -N -e "SELECT COUNT(*) FROM information_schema.tables WHERE table_schema=\"prestamos_familiar\""')
if [ "$TABLAS" -eq 0 ]; then
  if [ -z "$RESPALDO" ]; then
    echo "   La base está vacía y no indicó respaldo. Vuelva a ejecutar con la ruta del .sql:"
    echo "   sudo bash $0 /home/ubuntu/prestamos_AAAA-MM-DD_HHMM.sql"; exit 1
  fi
  bash "$DIR/importar-datos.sh" "$RESPALDO" --sin-respaldo-previo
else
  echo "   La base ya tiene $TABLAS tablas: no se importa nada."
  bash "$DIR/importar-datos.sh" --solo-usuarios
fi

paso "7/8 Compilar y arrancar la app (la primera vez tarda 5 a 15 minutos)"
docker compose up -d --build

paso "8/8 Tareas programadas: respaldo diario 21:00 y DuckDNS cada 5 minutos"
cat > /etc/cron.d/prestamos <<EOF
SHELL=/bin/bash
CRON_TZ=America/Lima
0 21 * * * root $DIR/respaldo.sh >> /var/log/prestamos-respaldo.log 2>&1
*/5 * * * * root $DIR/duckdns.sh >/dev/null 2>&1
EOF
bash "$DIR/respaldo.sh"

echo
echo "Listo. En 1 o 2 minutos abra:  https://$DOMINIO"
echo "Ver el estado:  cd $DIR && sudo docker compose ps     Ver errores:  sudo docker compose logs -f backend"
