# Imagen del Sistema de Préstamos para el servidor: compila la app web y el backend,
# y deja solo Java 21 + el .jar + la app web compilada. Funciona en servidores ARM (Ampere) y x86.
# Se construye desde la carpeta raíz del proyecto: docker compose lo hace solo.

# ---------- 1. App web (React + Vite) ----------
FROM node:22-alpine AS web
WORKDIR /web
COPY frontend/package.json frontend/package-lock.json ./
RUN npm ci --no-audit --no-fund
COPY frontend/ ./
RUN rm -rf dist && npm run build

# ---------- 2. Backend (Spring Boot) ----------
FROM maven:3.9-eclipse-temurin-21 AS api
WORKDIR /api
COPY backend/pom.xml ./
RUN --mount=type=cache,target=/root/.m2 mvn -q -B dependency:go-offline || true
COPY backend/src ./src
# v2.4: ya no se saltan las pruebas. Aquí corren las que no necesitan base (las de integración se activan
# con PRESTAMOS_IT=1 y las corre actualizar.sh antes, con una MariaDB temporal). database_v2 va al lado
# para que la prueba del separador de scripts SQL lea los scripts reales.
COPY database_v2 /database_v2
RUN --mount=type=cache,target=/root/.m2 mvn -q -B package \
 && cp target/prestamos-backend-*.jar /api/app.jar

# ---------- 3. Imagen final ----------
FROM eclipse-temurin:21-jre
ENV TZ=America/Lima LANG=C.UTF-8
RUN groupadd --system prestamos && useradd --system --gid prestamos --home /app prestamos \
 && mkdir -p /app/datos /app/respaldos && chown -R prestamos:prestamos /app
WORKDIR /app
COPY --from=api /api/app.jar /app/app.jar
COPY --from=web /web/dist /app/frontend
USER prestamos
EXPOSE 8080
ENV PRESTAMOS_FRONTEND=/app/frontend \
    PRESTAMOS_DATOS=/app/datos \
    PRESTAMOS_RESPALDOS=/app/respaldos \
    PRESTAMOS_MODO_SERVIDOR=true \
    PRESTAMOS_PROXY_CONFIABLE=red-privada
ENTRYPOINT ["java", "-XX:+UseSerialGC", "-XX:MaxRAMPercentage=60", "-Djava.awt.headless=true", "-jar", "/app/app.jar"]
