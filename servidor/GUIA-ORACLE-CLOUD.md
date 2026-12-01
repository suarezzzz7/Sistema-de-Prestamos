# Publicar el Sistema de Préstamos en internet (Oracle Cloud, gratis)

Al terminar tendrá el sistema en una dirección como **https://prestamos-familia.duckdns.org**, con
candado, que abre desde la PC y el celular en cualquier red. La base de datos vive en el servidor:
la PC ya no tiene que estar prendida ni hace falta XAMPP.

Tiempo: unos 60 a 90 minutos la primera vez. Costo: S/ 0 (Oracle pide la tarjeta solo para
verificar identidad; mientras use recursos *Always Free* no cobra).

**Quién hace qué:** lo que pide su cuenta, su tarjeta o sus claves lo hace usted (pasos 1, 2, 3 y 4).
Lo demás son comandos que ya están listos para copiar.

---

## Antes de empezar (5 minutos, obligatorio)

1. **Jhon y Jasmín todavía tienen la clave inicial.** En internet cualquiera que la conozca podría
   entrar antes que ellos. Pídales que ingresen hoy en la app de la casa y la cambien. Si no pueden,
   desactívelos en *Administración > Usuarios* y actívelos cuando estén listos.
2. Encienda MariaDB en XAMPP (el script de subida saca un respaldo nuevo antes de subirlo).
3. **Desde el momento de la mudanza, use solo la versión de internet.** Si alguien registra un pago
   en la PC después, ese pago no pasa al servidor.

---

## Paso 1. Crear la cuenta de Oracle Cloud (lo hace usted)

1. Entre a <https://www.oracle.com/cloud/free/> y pulse **Start for free**.
2. País: Perú. Use su correo y su tarjeta (hace un cobro de prueba que devuelve).
3. **Home Region:** elija **Chile Central (Santiago)** o **Colombia Central (Bogotá)**, las más cercanas
   a Lima. *No se puede cambiar después*, y los recursos gratis solo existen en esa región.
4. Deje la cuenta como **Free Tier**. No la pase a *Pay As You Go*: así es imposible que le cobren.

## Paso 2. Crear el servidor (lo hace usted, en la consola de Oracle)

1. Menú ☰ > **Compute > Instances > Create instance**.
2. **Name:** `prestamos`.
3. **Image and shape > Edit:**
   - Image: **Canonical Ubuntu 24.04**.
   - Shape: **Ampere > VM.Standard.A1.Flex** con **1 OCPU y 6 GB** de memoria (dice *Always Free-eligible*).
   - Si sale *Out of capacity*, pruebe otro *Availability domain* o más tarde; o elija
     **VM.Standard.E2.1.Micro** (AMD, 1 GB). El sistema también funciona ahí, solo que compila más lento.
4. **Networking:** deje *Create new virtual cloud network* y *Assign a public IPv4 address* marcado.
5. **Add SSH keys:** elija **Generate a key pair for me** y pulse **Save private key**. Guarde el
   archivo `.key` en una carpeta suya fuera de OneDrive, por ejemplo `C:\Users\gaara\.ssh\`.
   **Es la llave del servidor: no la comparta ni la pierda.**
6. Pulse **Create**. Cuando diga *Running*, copie la **Public IP address** (ej. `129.151.10.20`).

## Paso 3. Abrir los puertos 80 y 443 (lo hace usted)

1. En la página de la instancia, en *Primary VNIC*, entre al enlace de la **Subnet**.
2. **Security Lists > Default Security List > Add Ingress Rules**, y agregue dos reglas:

   | Source CIDR | IP Protocol | Destination Port Range |
   |---|---|---|
   | `0.0.0.0/0` | TCP | `80` |
   | `0.0.0.0/0` | TCP | `443` |

   El puerto 22 (SSH) ya viene abierto. **No abra el 8080 ni el 3306**: la app y la base no deben
   verse directo desde internet.

## Paso 4. Dominio gratis con DuckDNS (lo hace usted)

1. Entre a <https://www.duckdns.org> e ingrese con Google o GitHub.
2. En *sub domain* escriba un nombre (ej. `prestamos-familia`) y pulse **add domain**.
3. En *current ip* pegue la IP pública del paso 2 y pulse **update ip**.
4. Copie el **token** que sale arriba. Lo pedirá el instalador (el servidor lo usa para avisar a
   DuckDNS si la IP cambia).

---

## Paso 5. Subir el sistema y sus datos (desde la PC)

Abra PowerShell en la carpeta del proyecto y ejecute (cambie la IP y la ruta de la llave):

```powershell
cd "C:\Users\gaara\OneDrive\Documentos\SISTEMA PRESTAMOS"
```

```powershell
powershell -ExecutionPolicy Bypass -File .\servidor\subir-al-servidor.ps1 -IP 129.151.10.20 -Llave "C:\Users\gaara\.ssh\ssh-key-2026-11-30.key" -ConDatos
```

Hace un respaldo nuevo de XAMPP, empaqueta el código (sin claves) y sube los dos archivos al
servidor. Al final le muestra el nombre del respaldo subido, ej. `~/prestamos_2026-11-30_1015.sql`.
La primera vez puede preguntar *Are you sure you want to continue connecting?*: escriba `yes`.

## Paso 6. Instalar en el servidor

Conéctese al servidor:

```powershell
ssh -i "C:\Users\gaara\.ssh\ssh-key-2026-11-30.key" ubuntu@129.151.10.20
```

Ya dentro (la línea empieza con `ubuntu@prestamos`), copie estos comandos uno por uno:

```bash
sudo mkdir -p /opt/prestamos
sudo tar -xzf ~/prestamos-servidor.tar.gz -C /opt/prestamos
sudo bash /opt/prestamos/servidor/instalar.sh ~/prestamos_2026-11-30_1015.sql
```

(Use el nombre de respaldo que le mostró el paso 5.) El instalador le pedirá:

- su dominio completo: `prestamos-familia.duckdns.org`
- solo la parte de DuckDNS: `prestamos-familia`
- el token de DuckDNS (no se ve mientras lo pega; es normal)

Luego, solo:

1. activa memoria de intercambio, la hora de Lima y abre 80/443 en el firewall interno de Ubuntu
   (las imágenes de Oracle lo traen cerrado aunque abra el paso 3);
2. instala Docker;
3. crea el archivo `.env` con **claves aleatorias** para la base y para las sesiones;
4. importa su respaldo y le dice cuántos préstamos y usuarios cargó (deben ser los 10 préstamos);
5. crea el usuario `prestamos_app` de la base, que **no puede borrar** tablas ni filas;
6. compila y arranca la app (la primera vez tarda de 5 a 15 minutos);
7. programa el respaldo diario a las 21:00 y la actualización de DuckDNS cada 5 minutos.

## Paso 7. Probar

1. En la PC y en el celular, con datos móviles (sin Wi-Fi), abra `https://prestamos-familia.duckdns.org`.
   El certificado tarda uno o dos minutos la primera vez.
2. Ingrese con su usuario y **su misma clave** de siempre: se mudaron con los datos.
3. Revise que estén los 10 préstamos y abra *Administración > Sistema*: debe decir que hay un
   respaldo de hoy.
4. En el celular: menú del navegador > **Agregar a la pantalla de inicio**, y queda como una app.

Si todo está bien, apague XAMPP en la PC. Guarde la carpeta `respaldos\` tal como está: es su copia
de la base antes de la mudanza.

---

## Respaldos

| Qué | Cómo |
|---|---|
| Automático | Todos los días 21:00 en `/opt/prestamos/servidor/respaldos/`, comprimidos, 30 días. |
| Manual | En el servidor: `sudo bash /opt/prestamos/servidor/respaldo.sh` |
| Copia en su PC | Una vez por semana, en la PC: `powershell -ExecutionPolicy Bypass -File .\servidor\bajar-respaldos.ps1 -IP 129.151.10.20 -Llave "C:\Users\gaara\.ssh\ssh-key-2026-11-30.key"`. Quedan en `respaldos\servidor\`, que va a OneDrive. |
| Restaurar | En el servidor: `sudo bash /opt/prestamos/servidor/importar-datos.sh /opt/prestamos/servidor/respaldos/prestamos_AAAA-MM-DD_HHMM.sql.gz`. Antes saca un respaldo del estado actual y le pide escribir `SI`. |

**Baje la copia a la PC cada semana.** Si Oracle borrara el servidor o usted perdiera la cuenta, los
respaldos del servidor se van con él.

### Copia automática fuera del servidor (OCI Object Storage, gratis) — v2.4

`respaldo.sh` puede subir cada respaldo a un *bucket* de Object Storage de Oracle (la capa gratis incluye
20 GB; cada respaldo pesa unos pocos cientos de KB). Así, aunque se pierda la VM, los respaldos quedan aparte.
Se configura una sola vez:

1. **Crear el bucket.** Consola de Oracle > *Storage* > *Object Storage & Archive Storage* > *Buckets* >
   **Create Bucket**. Nombre: `prestamos-respaldos`, *Default Storage Tier*: Standard, sin acceso público
   (*Visibility: Private*, que es lo que viene).
2. **Crear una clave de acceso (Customer Secret Key).** Arriba a la derecha, su perfil > *My profile* >
   *Customer secret keys* > **Generate secret key**, nombre `rclone-respaldos`. Copie la **clave secreta**
   (solo se muestra una vez) y el **Access key** que aparece en la lista.
3. **Anotar dos datos:** el *namespace* (perfil > *Tenancy* > *Object storage namespace*) y la región
   (por ejemplo `sa-saopaulo-1`; sale en la barra de arriba).
4. **En el servidor**, instalar rclone y crear su configuración (solo root la lee):

   ```bash
   sudo apt-get install -y rclone gnupg
   sudo mkdir -p /root/.config/rclone
   sudo tee /root/.config/rclone/rclone.conf >/dev/null <<'EOF'
   [oci]
   type = s3
   provider = Other
   access_key_id = SU_ACCESS_KEY
   secret_access_key = SU_CLAVE_SECRETA
   endpoint = https://SU_NAMESPACE.compat.objectstorage.SU_REGION.oraclecloud.com
   region = SU_REGION
   EOF
   sudo chmod 600 /root/.config/rclone/rclone.conf
   sudo rclone lsd oci:          # debe listar prestamos-respaldos
   ```

5. **Activarlo** agregando al final de `/opt/prestamos/servidor/.env` (con `sudo nano`):

   ```
   RCLONE_DESTINO=oci:prestamos-respaldos
   # Opcional: cifrar lo que se sube (AES-256). GUARDE ESTA FRASE en un lugar seguro fuera del servidor:
   # sin ella, los respaldos subidos no se pueden abrir.
   RESPALDO_CLAVE_GPG=una frase larga que solo usted conozca
   ```

6. **Probar:** `sudo bash /opt/prestamos/servidor/respaldo.sh` debe terminar con
   `Copia fuera del servidor: oci:prestamos-respaldos/...`, y `sudo rclone ls oci:prestamos-respaldos`
   debe mostrar el archivo. Si la subida falla, el respaldo local igual se guarda y el error queda en
   `/var/log/prestamos-respaldo.log`.

Para que el bucket no crezca para siempre: bucket > *Lifecycle Policy Rules* > **Create Rule**, acción
*Delete*, objetos de más de **90 días**.

### Probar una restauración cada mes (10 minutos)

Un respaldo solo sirve si se puede restaurar. El primer domingo de cada mes:

1. En la PC, baje el último respaldo (`bajar-respaldos.ps1`) o, desde el bucket,
   `sudo rclone copy oci:prestamos-respaldos/prestamos_AAAA-MM-DD_2100.sql.gz.gpg .` en el servidor.
2. Si está cifrado: `gpg -d prestamos_AAAA-MM-DD_2100.sql.gz.gpg > prueba.sql.gz` (pide la frase).
3. Cárguelo en una base **aparte**, sin tocar la real (en el servidor):

   ```bash
   cd /opt/prestamos/servidor
   zcat prueba.sql.gz | sed 's/`prestamos_familiar`/`prestamos_prueba`/g' \
     | sudo docker compose exec -T db sh -c 'mariadb -uroot -p"$MARIADB_ROOT_PASSWORD"'
   sudo docker compose exec -T db sh -c 'mariadb -uroot -p"$MARIADB_ROOT_PASSWORD" -e \
     "SELECT COUNT(*) AS prestamos FROM prestamos_prueba.prestamo; SELECT COUNT(*) AS pagos FROM prestamos_prueba.pago;"'
   sudo docker compose exec -T db sh -c 'mariadb -uroot -p"$MARIADB_ROOT_PASSWORD" -e "DROP DATABASE prestamos_prueba"'
   ```

   Los números deben coincidir con lo que ve en la app. En la PC se puede hacer igual con XAMPP
   (`mysql -u root`), también cargando en una base con otro nombre.

## Monitoreo gratis con UptimeRobot — v2.4

La app tiene un chequeo público, sin datos de préstamos ni de personas:
`https://SU-DOMINIO/api/salud` responde `{"estado":"ok","base":"ok","devengo":"ok",...}` con código 200, o
código **503** si la base no responde o si el cálculo diario de intereses no corrió en el último día.

1. Cree una cuenta gratis en <https://uptimerobot.com> (plan *Free*: 50 monitores cada 5 minutos).
2. **Add New Monitor** > tipo **HTTP(s)** > *URL*: `https://SU-DOMINIO/api/salud` > intervalo 5 minutos.
3. En *Alert Contacts* deje su correo (y si quiere, la app de UptimeRobot en el celular).
4. Opcional, para que avise también si responde pero con error: tipo **Keyword**, palabra
   `"estado":"ok"`, *Alert when keyword not exists*.

Si llega una alerta: `sudo docker compose ps` y `sudo docker compose logs --tail 80 backend`. En la app,
*Administración > Sistema* muestra en rojo si el cálculo de intereses está atrasado o falló.

## Actualizar a una versión nueva del sistema

```powershell
powershell -ExecutionPolicy Bypass -File .\servidor\subir-al-servidor.ps1 -IP 129.151.10.20 -Llave "C:\Users\gaara\.ssh\ssh-key-2026-11-30.key"
```

y en el servidor:

```bash
sudo bash /opt/prestamos/servidor/actualizar.sh
```

Saca un respaldo, reemplaza el código, **corre todas las pruebas** (también las de integración, contra
una base MariaDB temporal que se crea y se borra sola), aplica `06_mejoras_auditoria.sql` (se puede
repetir), conserva sus datos y claves, y reinicia. Si una prueba falla **no se actualiza nada** y la
versión anterior sigue funcionando. La primera vez descarga la imagen de Maven y las dependencias
(unos minutos más); después quedan guardadas. Solo en una emergencia:
`sudo bash /opt/prestamos/servidor/actualizar.sh --sin-pruebas`.

Al compilar la imagen (`Dockerfile`) también corren las pruebas que no necesitan base: si fallan, la
imagen no se construye.

## Comandos útiles en el servidor

```bash
cd /opt/prestamos/servidor
sudo docker compose ps                     # ¿están arriba db, backend y caddy?
sudo docker compose logs --tail 80 backend # errores de la app
sudo docker compose logs --tail 40 caddy   # problemas con el certificado HTTPS
sudo docker compose restart backend        # reiniciar la app
```

## Si algo falla

| Problema | Qué revisar |
|---|---|
| *Out of capacity* al crear la VM | Otro *Availability domain*, otra hora, o la forma E2.1.Micro. |
| `ssh` dice *UNPROTECTED PRIVATE KEY FILE* | El script de subida corrige los permisos; si usa `ssh` antes, ejecute primero el paso 5. |
| La página no abre | Reglas 80 y 443 del paso 3; `sudo docker compose ps` debe mostrar los tres servicios *Up*. |
| Error de certificado o *no es seguro* | En DuckDNS la IP debe ser la del servidor. Mire `logs caddy`; Caddy reintenta solo. |
| *Correo o contraseña incorrectos* tras mudarse | Las claves son las mismas de la PC. Tras 5 fallos seguidos, ese usuario queda en espera solo desde ese equipo (1, 2, 4, 8 y hasta 15 minutos); desde otro equipo puede entrar. |
| Oracle avisa que la instancia está *idle* | Oracle puede detener instancias gratis casi sin uso. Si pasa, enciéndala en la consola: los datos siguen ahí. Por eso también la copia semanal en la PC. |

## Qué protege esta instalación

- Solo entra tráfico por HTTPS (443) y el 80, que redirige a HTTPS. La base y el backend no tienen
  puerto hacia internet.
- Claves aleatorias y propias de este servidor, en `/opt/prestamos/servidor/.env` (solo root lo lee).
  Nunca se suben al código ni a OneDrive.
- El backend **se niega a arrancar** en el servidor si la base no tiene clave, si entra como `root` o
  si falta el secreto de las sesiones.
- La app entra a la base con un usuario que no puede borrar tablas ni filas.
- El límite de intentos de ingreso usa la IP real de cada persona (no la del proxy), así un extraño
  que prueba claves no bloquea a la familia. Desde la v2.4 el bloqueo es por usuario **y** equipo: aunque
  alguien escriba mal la clave de un familiar muchas veces, el familiar sigue entrando desde su celular.
- Cabecera *Content-Security-Policy*: el navegador solo ejecuta código de este mismo sitio.
- Respaldo diario comprobado (si sale incompleto, no se guarda y queda anotado en
  `/var/log/prestamos-respaldo.log`).
