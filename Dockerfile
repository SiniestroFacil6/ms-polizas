# syntax=docker/dockerfile:1
# ============================================================
# ms-polizas - Imagen Docker (build multi-etapa)
#   Etapa 1 (build)  : compila y empaqueta el .jar con Maven (JDK 21)
#   Etapa 2 (layers) : separa el .jar en capas (dependencias / loader / aplicacion)
#   Etapa 3 (runtime): JRE 21 sobre Alpine, usuario sin privilegios y HEALTHCHECK
#
# Construir:  docker build -t ms-polizas .
# Ejecutar :  docker run -p 8084:8084 -e DB_HOST=host.docker.internal -e DB_PORT=3309 \
#                        -e DB_USERNAME=root -e DB_PASSWORD=root ms-polizas
# ============================================================

# ---------- Etapa 1: compilacion ----------
FROM eclipse-temurin:21-jdk AS build
WORKDIR /app

# Primero solo los archivos de Maven, para cachear las dependencias:
# si cambia el codigo pero no el pom.xml, Docker reutiliza esta capa.
COPY .mvn/ .mvn/
COPY mvnw pom.xml ./
RUN chmod +x mvnw && ./mvnw -B -q dependency:go-offline

# Luego el codigo fuente. Los tests se ejecutan en el pipeline (mvn test), no aqui.
COPY src ./src
RUN ./mvnw -B -q package -DskipTests \
 && cp target/ms-poliza-*.jar application.jar

# ---------- Etapa 2: capas del jar ----------
# Spring Boot separa el jar en capas; las dependencias casi nunca cambian, asi que en cada
# nuevo build solo se reconstruye (y se sube al registro) la capa "application", de pocos KB.
FROM eclipse-temurin:21-jdk AS layers
WORKDIR /layers
COPY --from=build /app/application.jar application.jar
RUN java -Djarmode=tools -jar application.jar extract --layers --destination extracted

# ---------- Etapa 3: ejecucion ----------
FROM eclipse-temurin:21-jre-alpine
WORKDIR /app

LABEL org.opencontainers.image.title="ms-polizas" \
      org.opencontainers.image.description="SiniestroFacil - asegurados, polizas y verificacion de cobertura" \
      org.opencontainers.image.source="https://github.com/SiniestroFacil6/ms-polizas"

# Usuario sin privilegios de administrador
RUN addgroup -S spring && adduser -S -G spring spring

# Capas ordenadas de la que menos cambia a la que mas cambia
COPY --from=layers --chown=spring:spring /layers/extracted/dependencies/ ./
COPY --from=layers --chown=spring:spring /layers/extracted/spring-boot-loader/ ./
COPY --from=layers --chown=spring:spring /layers/extracted/snapshot-dependencies/ ./
COPY --from=layers --chown=spring:spring /layers/extracted/application/ ./

USER spring

# La JVM respeta el limite de memoria del contenedor (por ejemplo, el limite de Docker Swarm).
# La conexion a MySQL se entrega en tiempo de ejecucion (DB_HOST, DB_PORT, DB_USERNAME, DB_PASSWORD):
# la imagen no incluye credenciales.
ENV JAVA_TOOL_OPTIONS="-XX:MaxRAMPercentage=75 -XX:+ExitOnOutOfMemoryError" \
    DB_PORT=3306

EXPOSE 8084

# Docker y Docker Swarm consideran la replica sana solo cuando Spring Boot responde UP
HEALTHCHECK --interval=15s --timeout=5s --start-period=60s --retries=3 \
  CMD wget -qO- http://127.0.0.1:8084/actuator/health | grep -q '"status":"UP"' || exit 1

ENTRYPOINT ["java", "-jar", "application.jar"]
