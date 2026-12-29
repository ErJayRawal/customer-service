# Customer Service

Customer Service owns customer profile data and maps authenticated OIDC identities to immutable customer UUIDs. An external identity is identified by the pair `(issuer, subject)` from the validated access token; the email address is profile data, not an identity key.

## API

All endpoints require a bearer access token whose issuer matches the configured OIDC issuer and whose audience contains `customer-service`.

## Authentication and authorization model

The client application (for example, a web frontend) authenticates users with Keycloak using Authorization Code with PKCE and sends the resulting access token to the target API. Services do not request a new user token from Keycloak per API call. Each service validates incoming tokens locally: it verifies the signature using Keycloak's JWKS endpoint, then checks issuer, audience, expiry, and subject. Quarkus refreshes signing keys as needed.

Authorization is enforced by the service that owns the resource. Customer Service derives the caller identity from the validated `(issuer, subject)` and restricts `/me` operations to that identity; callers cannot supply another customer's ID. When backend-to-backend operations are introduced, the calling service should obtain a separate client-credentials token for the target audience and narrowly scoped permission. Propagate a user's token only when a downstream operation must explicitly act on that user's behalf; do not use service credentials as a substitute for user ownership checks.

| Method | Path | Purpose |
|---|---|---|
| `GET` | `/api/v1/customers/me` | Retrieve the caller's profile; returns `404` until the profile is created |
| `PUT` | `/api/v1/customers/me` | Create or update the caller's profile; returns `201` on creation and `200` on update |
| `GET` | `/api/v1/customers/me/addresses` | List the caller's saved addresses |
| `POST` | `/api/v1/customers/me/addresses` | Add a saved address; the first address becomes the default |
| `PUT` | `/api/v1/customers/me/addresses/{addressId}` | Replace an address owned by the caller |
| `DELETE` | `/api/v1/customers/me/addresses/{addressId}` | Delete an address owned by the caller; deleting the default promotes another saved address |

Example request body:

```json
{
  "fullName": "Ada Lovelace",
  "email": "ada@example.com"
}
```

The server derives ownership exclusively from the validated token claims. The request cannot choose a customer ID, issuer, or subject. Database uniqueness on `(issuer, subject)` prevents one identity from mapping to multiple customer records. Address operations require an existing profile, return only the caller's addresses, and allow at most 50 saved addresses per customer. Address country codes must be assigned ISO 3166-1 alpha-2 codes. A future customer merge or identity-linking flow must be an explicit, audited operation; this API never reassigns identities.

## Run and test locally

Requirements: JDK 27, Maven Wrapper, and Docker Desktop. The container runs on Java 27; Maven continues compiling Java 21-compatible bytecode. Quarkus Dev Services starts PostgreSQL for local development and tests. Tests use a disposable PostgreSQL database named `customer_service_test`, separate from the persistent platform database.

The JVM container starts with an initial heap target of 10% and a maximum heap of 50% of its container memory limit. The Kubernetes deployment requests 256 MiB and limits the service to 512 MiB; review live usage under representative load before lowering those values further.

```powershell
.\mvnw.cmd test
.\mvnw.cmd quarkus:dev
```

The API listens on `http://localhost:8080`; OpenAPI is available at `/q/openapi`, Swagger UI at `/q/swagger-ui/`, and health checks at `/q/health`.

In dev mode, Quarkus Dev Services starts PostgreSQL when Docker is available. For production mode, configure `DB_JDBC_URL`, `DB_USERNAME`, and `DB_PASSWORD`; all are required. Use a dedicated database and provide credentials through the platform's secret manager. Flyway applies migrations from `src/main/resources/db/migration`; Hibernate validates the schema rather than modifying it.

Configure OIDC discovery with `OIDC_AUTH_SERVER_URL`, the JWKS endpoint path with `OIDC_JWKS_PATH` (default `/protocol/openid-connect/certs`), and the externally asserted issuer with `OIDC_TOKEN_ISSUER`. These may differ when the application reaches Keycloak through a cluster-internal address but tokens contain a public issuer URL or discovery advertises a host-local JWKS URL. The access token must include the `customer-service` audience. Do not disable issuer, signature, subject, or audience validation outside tests.

## Deploy to Docker Desktop Kubernetes

This local setup uses a dedicated PostgreSQL StatefulSet and PVC in the `customer-service` namespace. It is a single-node development deployment, not a highly available production setup. NetworkPolicies deny ingress and egress by default, then permit gateway traffic, this service's database, Keycloak, and cluster DNS. NetworkPolicies require a policy-capable CNI such as Calico; Minikube's default bridge CNI does not enforce them. Create the local database Secret once without committing credentials:

```powershell
$passwordFile = [System.IO.Path]::GetTempFileName()
try {
  $bytes = New-Object byte[] 32
  [System.Security.Cryptography.RandomNumberGenerator]::Create().GetBytes($bytes)
  [System.IO.File]::WriteAllText($passwordFile, [Convert]::ToBase64String($bytes))
  kubectl create namespace customer-service --dry-run=client -o yaml | kubectl apply -f -
  kubectl create secret generic customer-db-credentials --namespace customer-service `
    --from-literal=username=customer_service --from-file=password=$passwordFile
}
finally {
  Remove-Item $passwordFile -ErrorAction SilentlyContinue
  $bytes = $null
}
```

Build and deploy the independent service:

```powershell
.\mvnw.cmd verify
docker build -f src/main/docker/Dockerfile.jvm -t customer-service:local-java27 .
minikube image load customer-service:local-java27
kubectl apply -k k8s
kubectl rollout status statefulset/customer-postgres --namespace customer-service
kubectl rollout status deployment/customer-service --namespace customer-service
kubectl port-forward service/customer-service 8090:80 --namespace customer-service
```

Customer Service is available at `http://localhost:8090`. The existing Order Service Swagger UI is available at `http://localhost:8080/q/swagger-ui/` while its port-forward is running. Start both port-forwards to load and try the Customer Service API from its Customer Service selector. Customer Service OpenAPI is available at `http://localhost:8090/q/openapi`. It discovers Keycloak at `keycloak.identity.svc.cluster.local`; the required external token issuer remains `http://localhost:8180/realms/orders`. The deployment expects the Keycloak access token to contain the `customer-service` audience.

The local Keycloak development client issues both the `order-service` and `customer-service` audiences so its tokens can be used with either API. The realm import configures both audience mappers for fresh deployments; when updating an existing realm, add the `customer-service` audience mapper through Keycloak's Admin Console or Admin REST API because realm imports do not reconcile persisted realms. Keep the two service repositories independent; the Customer Service UUID mapping is not yet wired into Order Service, which continues using its current customer identifier until a coordinated migration is designed and tested.

The Customer OpenAPI document sets its local API server to `http://localhost:8090`; set `CUSTOMER_SERVICE_BASE_URL` to the browser-reachable Customer Service URL when hosting the Swagger UI elsewhere. The Customer Service CORS allow-list defaults to the local Order Service Swagger UI origin (`http://localhost:8080`); set `SWAGGER_UI_ORIGIN` to the UI origin when it is hosted elsewhere.

To connect a local PostgreSQL client to the persistent Customer Service database, forward its port and read the password from the Kubernetes Secret in your local PowerShell session:

```powershell
kubectl port-forward service/customer-postgres 5433:5432 --namespace customer-service
# In a second terminal:
$dbPassword = kubectl get secret customer-db-credentials --namespace customer-service -o jsonpath='{.data.password}'
$dbPassword = [Text.Encoding]::UTF8.GetString([Convert]::FromBase64String($dbPassword))
```

Use host `localhost`, port `5433`, database `customers`, username `customer_service`, and the password in `$dbPassword`. The JDBC URL is `jdbc:postgresql://localhost:5433/customers`. Keep the port-forward running while connected, and clear the local variable when finished with `Remove-Variable dbPassword`.

Run the end-to-end live API checks while the Customer Service and Keycloak port-forwards are running:

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\tests\integration\CustomerService-OidcSmokeTest.ps1
```

The script creates temporary Keycloak identities and Customer Service records, tests authenticated profile/address behavior and edge cases, then removes the temporary records.

## Data ownership and integration boundary

Customer Service is the source of truth for profile fields and identity-to-customer mapping. Order Service remains responsible for order lifecycle and does not synchronously depend on this service yet. When integrating the internal customer UUID into orders, define the backfill and dual-read/write transition before changing existing `customer_id` values; do not reinterpret existing OIDC subjects as UUIDs.
