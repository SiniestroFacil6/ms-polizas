# ms-polizas

Microservicio de **SiniestroFácil** que gestiona a los **asegurados**, sus **pólizas** de vehículo con las coberturas contratadas, y la **verificación de vigencia** de una póliza por patente. Esta verificación permite saber si un siniestro denunciado tiene cobertura.

## Stack

Java 21 · Spring Boot 4 (Web MVC, Data JPA, Validation, Actuator) · MySQL 8 (Amazon RDS en AWS; H2 en pruebas) · springdoc-openapi · Docker / Docker Swarm + nginx (API Gateway) · AWS Lambda + API Gateway + RDS (Serverless Framework v3) · GitHub Actions + GHCR

## Arquitectura en la nube

```
                  x-api-key + plan de uso (throttling)
 Cliente ──HTTPS──► API Gateway ──► Lambda "api" (ms-polizas Spring Boot) ──► Amazon RDS MySQL
                    (dev-ms-polizas)                                           (db_poliza)
```

- **API Gateway** exige el header `x-api-key` en todas las rutas. Su plan de uso limita a 10 peticiones/s (ráfaga de 20) y 5.000 por día, y responde `403` sin API key y `429` si se excede el límite.
- **Lambda** ejecuta el microservicio completo con `aws-serverless-java-container`. Escala según la demanda.
- **Amazon RDS** es compartida por todas las instancias de la Lambda. Si no se configura, se usa H2 en memoria (modo demo).

## Estructura

```
├── .github/workflows/ci-cd.yml   Pipeline: CI (test, Docker, Trivy, GHCR) → provisión RDS → despliegue AWS → verificación
├── infra/aws/provisionar-rds.sh  Crea/inicia la base Amazon RDS MySQL (idempotente, opcional)
├── serverless.yml                Lambda api + API Gateway (API key, plan de uso)
├── Dockerfile                    Imagen multi-etapa y por capas (JRE Alpine, usuario no root, HEALTHCHECK)
└── src/main/java/cl/duoc/siniestrofacil/ms_poliza
    ├── controller/   AseguradoController, PolizaController
    ├── service/      Lógica de asegurados, pólizas y vigencia
    ├── repository/   Spring Data JPA
    ├── model/        Asegurado (1) ──< Poliza (1) ──< Cobertura (N)
    ├── dto/ exception/
    ├── config/       DatosInicialesAws (asegurado y póliza de ejemplo en el perfil aws)
    └── lambda/       StreamLambdaHandler (API en AWS Lambda)
```

## Ejecución local

```bash
git clone https://github.com/SiniestroFacil6/ms-polizas.git
cd ms-polizas

# MySQL en el puerto 3309 (o ajustar DB_HOST / DB_PORT / DB_USERNAME / DB_PASSWORD)
docker run -d --name mysql-polizas -p 3309:3306 -e MYSQL_ROOT_PASSWORD=root -e MYSQL_DATABASE=db_poliza mysql:8.0

./mvnw clean package            # Windows: .\mvnw clean package
java -jar target/ms-poliza-0.0.1-SNAPSHOT.jar
```

- API: http://localhost:8084/api/v2/polizas
- Swagger UI: http://localhost:8084/swagger-ui.html
- Health: http://localhost:8084/actuator/health

### Con Docker

```bash
docker build -t ms-polizas .
docker run -p 8084:8084 -e DB_HOST=host.docker.internal -e DB_PORT=3309 -e DB_USERNAME=root -e DB_PASSWORD=root ms-polizas
docker ps          # la columna STATUS muestra (healthy) cuando /actuator/health responde UP
```

La imagen se construye en tres etapas:

1. Compila el `.jar` con el JDK.
2. Separa el `.jar` en capas (dependencias, *loader* y aplicación), para que cada build nuevo solo cambie la capa de la aplicación, que pesa unos pocos KB.
3. Lo ejecuta sobre `eclipse-temurin:21-jre-alpine`, con un usuario sin privilegios, `HEALTHCHECK` y la memoria de la JVM ajustada al límite del contenedor (`MaxRAMPercentage`).

La imagen no incluye credenciales: se entregan en tiempo de ejecución.

### Sistema completo con Docker Compose y Docker Swarm

Los archivos para levantar los 4 microservicios, sus bases de datos y el API Gateway nginx, y para desplegarlos en un clúster **Docker Swarm** (inicializar el clúster, unir nodos manager y worker, desplegar, escalar y prueba de carga), están en el repositorio **ms-talleres**, carpeta [`swarm/`](https://github.com/SiniestroFacil6/ms-talleres/tree/main/swarm). Allí, ms-polizas corre con 2 réplicas y se accede por el gateway en `http://localhost:8000/api/v2/polizas` y `/api/v2/asegurados`.

## Endpoints principales

| Método | Ruta | Descripción |
|---|---|---|
| `POST` | `/api/v2/asegurados` | Registra un asegurado (valida el RUT con módulo 11) |
| `GET` | `/api/v2/asegurados` | Lista asegurados |
| `GET` | `/api/v2/asegurados/rut/{rut}` | Busca un asegurado por RUT |
| `GET` | `/api/v2/asegurados/{id}/polizas` | Pólizas de un asegurado |
| `POST` | `/api/v2/polizas` | Emite una póliza con sus coberturas |
| `GET` | `/api/v2/polizas?estado=&patente=` | Lista pólizas (ACTIVA, SUSPENDIDA, VENCIDA) |
| `GET` | `/api/v2/polizas/vigencia?patente=&fecha=` | Indica si el vehículo tiene póliza vigente en una fecha |
| `GET` | `/api/v2/polizas/{id}/coberturas` | Coberturas de una póliza |
| `PATCH` | `/api/v2/polizas/{id}/estado` | Suspende o reactiva una póliza |

## Pruebas

```bash
./mvnw test
```

Incluye pruebas de servicios (Mockito), controlador (MockMvc) y repositorio (H2): emisión, vigencia, cambio de estado, pólizas duplicadas por patente y validación del RUT con módulo 11.

## Pipeline CI/CD (GitHub Actions)

Archivo: `.github/workflows/ci-cd.yml`

| Etapa | Cuándo se ejecuta | Qué hace |
|---|---|---|
| 1. Integración continua | PR a `develop`/`main` y push a `main` | `mvn test`, `mvn package -Plambda` (.jar + .zip para Lambda), lint del Dockerfile (hadolint), `docker build`, escaneo de vulnerabilidades (Trivy) y, en `main`, publica la imagen en `ghcr.io/siniestrofacil6/ms-polizas:<sha>` |
| 2. Provisión cloud | push a `main` o ejecución manual | `provisionar-rds.sh`: base MySQL en Amazon RDS (la crea, o la inicia si AWS Academy la detuvo) |
| 3. Despliegue continuo | después de la etapa 2 | `serverless deploy`: Lambda, API Gateway, API key, plan de uso y conexión a RDS |
| 4. Verificación | después de la etapa 3 | Sin API key → **403**; con API key → **200**; consulta de vigencia de la póliza de ejemplo (`ABCD12` vigente); ráfaga de 100 peticiones contra API Gateway (200 / 429) |

### Secrets requeridos

En **Settings → Secrets and variables → Actions → Repository secrets**:

| Secret | Valor |
|---|---|
| `AWS_ACCESS_KEY_ID` | AWS Academy → AWS Details → AWS CLI |
| `AWS_SECRET_ACCESS_KEY` | ídem |
| `AWS_SESSION_TOKEN` | ídem. **Vence con cada sesión del laboratorio**: hay que actualizarlo antes de desplegar |
| `POLIZAS_API_KEY` | Texto libre de **al menos 20 caracteres**. Es la API key del API Gateway |
| `POLIZAS_DB_PASSWORD` | *Opcional*: clave de la base RDS, de **al menos 8 caracteres**, sin `/`, `@`, `"` ni espacios. Si no existe, la Lambda usa H2 en memoria (modo demo) |

Después de renovar las credenciales, se puede volver a desplegar sin hacer commit: **Actions → Pipeline CI/CD → Run workflow**.

## Probar en la nube

La URL aparece en el resumen del pipeline (etapa 3) y tiene la forma `https://<id>.execute-api.us-east-1.amazonaws.com/dev`.

```bash
API=https://<id>.execute-api.us-east-1.amazonaws.com/dev
KEY=<valor del secret POLIZAS_API_KEY>

curl -i $API/api/v2/polizas                                       # 403 Forbidden: API Gateway bloquea sin API key
curl -H "x-api-key: $KEY" $API/api/v2/polizas                     # 200 con la póliza de ejemplo
curl -H "x-api-key: $KEY" "$API/api/v2/polizas/vigencia?patente=ABCD12"   # "vigente": true

aws logs tail /aws/lambda/ms-polizas-dev-api --since 10m          # logs de la función
```

Cuando la base está vacía, se carga un asegurado (`19123456-1`) y una póliza vigente para la patente `ABCD12`.

> **Seguridad en el laboratorio:** la Lambda corre fuera de una VPC y no tiene IP fija. Por eso la instancia RDS es pública y el puerto 3306 acepta cualquier origen, protegido solo por la clave. En producción la Lambda iría dentro de la VPC y el *security group* solo aceptaría tráfico desde ella (o se usaría RDS Proxy).

## Flujo de ramas

`feature/*` → PR a `develop` → PR a `main`, que despliega a AWS. Los commits siguen *Conventional Commits* (`feat:`, `fix:`, `ci:`, `docs:`, `test:`, `build:`).
