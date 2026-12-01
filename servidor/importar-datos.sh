#!/usr/bin/env bash
# =====================================================================
# Carga un respaldo .sql (o .sql.gz) en la base del servidor y deja listo el usuario de la app.
# Sirve para la migración desde la PC y para restaurar un respaldo:
#   sudo bash importar-datos.sh /home/ubuntu/prestamos_2026-11-29_2338.sql
#   sudo bash importar-datos.sh respaldos/prestamos_2026-12-05_2100.sql.gz
# Antes de cargar, guarda un respaldo del estado actual (salvo --sin-respaldo-previo).
#   sudo bash importar-datos.sh --solo-usuarios   solo crea/actualiza el usuario prestamos_app
# =====================================================================
set -euo pipefail
cd "$(dirname "$0")"
if [ "$(id -u)" -ne 0 ]; then echo "Ejecute con sudo."; exit 1; fi
set -a; . ./.env; set +a

ARCHIVO="${1:-}"
OPCION="${2:-}"
SQL_ROOT='mariadb -uroot -p"$MARIADB_ROOT_PASSWORD" --default-character-set=utf8mb4'

crear_usuarios() {
  # El usuario de la app puede leer, agregar, modificar y ejecutar procedimientos, pero NO borrar tablas ni filas.
  # '%' es seguro porque el puerto de la base no está publicado: solo llegan los contenedores de la red interna.
  docker compose exec -T db sh -c "$SQL_ROOT" <<EOF
CREATE USER IF NOT EXISTS 'prestamos_app'@'%' IDENTIFIED BY '$CLAVE_APP_DB';
ALTER USER 'prestamos_app'@'%' IDENTIFIED BY '$CLAVE_APP_DB';
GRANT SELECT, INSERT, UPDATE, EXECUTE ON prestamos_familiar.* TO 'prestamos_app'@'%';
FLUSH PRIVILEGES;
EOF
  echo "   usuario prestamos_app listo."
}

if [ "$ARCHIVO" = "--solo-usuarios" ]; then crear_usuarios; exit 0; fi
if [ -z "$ARCHIVO" ] || [ ! -f "$ARCHIVO" ]; then echo "No encuentro el archivo: '$ARCHIVO'"; exit 1; fi
if ! head -c 4000 <( (case "$ARCHIVO" in *.gz) zcat "$ARCHIVO";; *) cat "$ARCHIVO";; esac) ) | grep -q 'prestamos_familiar'; then
  echo "El archivo no parece un respaldo de prestamos_familiar. No se cargó nada."; exit 1
fi

if [ "$OPCION" != "--sin-respaldo-previo" ]; then
  echo "   Respaldo del estado actual antes de cargar..."
  bash ./respaldo.sh antes-de-importar
  read -rp "   Esto REEMPLAZA los datos actuales del servidor por los de $(basename "$ARCHIVO"). Escriba SI para seguir: " OK
  [ "$OK" = "SI" ] || { echo "Cancelado."; exit 1; }
  docker compose stop backend >/dev/null 2>&1 || true
fi

echo "   Cargando $(basename "$ARCHIVO")..."
case "$ARCHIVO" in
  *.gz) zcat "$ARCHIVO" | docker compose exec -T db sh -c "$SQL_ROOT" ;;
  *)    docker compose exec -T db sh -c "$SQL_ROOT" < "$ARCHIVO" ;;
esac

PRESTAMOS=$(docker compose exec -T db sh -c "$SQL_ROOT -N -e 'SELECT COUNT(*) FROM prestamos_familiar.prestamo'")
USUARIOS=$(docker compose exec -T db sh -c "$SQL_ROOT -N -e 'SELECT COUNT(*) FROM prestamos_familiar.usuario'")
echo "   Cargado: $PRESTAMOS préstamos y $USUARIOS usuarios."
PENDIENTES=$(docker compose exec -T db sh -c "$SQL_ROOT -N -e 'SELECT GROUP_CONCAT(email) FROM prestamos_familiar.usuario WHERE activo=1 AND debe_cambiar_password=1'")
if [ -n "$PENDIENTES" ] && [ "$PENDIENTES" != "NULL" ]; then
  echo
  echo "   [OJO] Estos usuarios aún tienen la clave inicial: $PENDIENTES"
  echo "   En internet cualquiera que la adivine entra y la cambia. Que ingresen YA y la cambien,"
  echo "   o desactívelos en Administración > Usuarios hasta que puedan hacerlo."
  echo
fi
crear_usuarios

if [ "$OPCION" != "--sin-respaldo-previo" ]; then
  docker compose up -d backend >/dev/null
  echo "   Backend reiniciado."
fi
