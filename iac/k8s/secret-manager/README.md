# Secret Manager en GKE con Secrets Store CSI Driver

## Que es Secret Manager

Secret Manager es el servicio de GCP para guardar datos sensibles (API keys, passwords, certificados, etc.). En vez de hardcodear secretos en tu codigo o en variables de entorno, los guardas en Secret Manager y tu aplicacion los lee en runtime.

Un secreto en Secret Manager tiene dos conceptos:
- **Secret**: es el "contenedor". Tiene un nombre (ej: `demo-api-key`) y configuracion de replicacion.
- **Secret Version**: es el valor en si. Un secret puede tener multiples versiones (v1, v2, ...). Siempre podes pedir `latest` para obtener la mas reciente.

## Como llegan los secretos a un pod en GKE

Hay varias formas de consumir secretos de Secret Manager desde un pod:

1. **SDK/API directa**: tu app llama a la API de Secret Manager con el SDK de GCP. Simple pero acopla tu codigo a GCP.
2. **Secrets Store CSI Driver** (lo que usamos aca): GKE monta el secreto como un archivo dentro del pod, sin que tu app sepa que existe Secret Manager. Tu app solo lee un archivo.

### Que es el Secrets Store CSI Driver

CSI = **Container Storage Interface**. Es un estandar de Kubernetes para conectar distintos sistemas de almacenamiento. El Secrets Store CSI Driver es un plugin que "monta" secretos de un vault externo como si fueran archivos en un volumen.

GKE tiene una version managed de este driver. Cuando lo habilitas, GKE instala automaticamente:
- El **CSI driver** (`secrets-store-gke.csi.k8s.io`): el componente generico que sabe montar secretos como volumenes
- El **GCP provider**: el plugin especifico que sabe hablar con Secret Manager

## Como funciona el flujo completo

```
Pod spec
  |
  v
Volume type: CSI (driver: secrets-store-gke.csi.k8s.io)
  |
  v
SecretProviderClass (dice: "anda a buscar este secreto de Secret Manager")
  |
  v
CSI Driver: "necesito autenticarme como este pod"
  |
  v
Workload Identity Federation: el KSA del pod se convierte en un principal de IAM
  |
  v
Secret Manager: "este principal tiene roles/secretmanager.secretAccessor, OK"
  |
  v
El secreto se monta como archivo en /var/secrets/api-key
  |
  v
Tu app lee el archivo normalmente (cat, open(), etc.)
```

## Workload Identity Federation

### Que es y que problema resuelve

Workload Identity Federation **no es algo exclusivo de GKE**. Es un mecanismo general de GCP que permite que cualquier identidad externa (que no es de Google) acceda a recursos de GCP **sin necesitar service account keys**.

Antes de Federation, si una app externa (en AWS, GitHub Actions, tu propio Kubernetes, etc.) queria acceder a GCP, tenias que:

1. Crear una Service Account en GCP
2. Generar una **key JSON** (credencial estatica)
3. Copiar esa key a tu sistema externo
4. Rotar la key periodicamente

Esas keys son peligrosas: son credenciales de larga vida, si alguien las roba tiene acceso hasta que las revoques. Federation elimina las keys por completo. En vez de "dame una credencial de GCP", el flujo es "demostrame quien sos y te dejo pasar".

### Como funciona (el flujo general)

Federation sigue el estandar **OAuth 2.0 Token Exchange**: tu sistema emite un token, GCP lo valida y lo intercambia por uno propio.

```
Tu workload (GKE pod, GitHub Action, app en AWS, etc.)
  |
  v
Identity Provider (emite un token diciendo "soy X")
  |
  v
Google Security Token Service (STS)
  -> verifica el token con el Identity Provider
  -> lo intercambia por un token federado de GCP
  |
  v
El workload usa el token federado para acceder a recursos GCP
```

### Pools y Providers

Dos conceptos centrales:

- **Workload Identity Pool**: una agrupacion de identidades externas. Google recomienda uno por entorno (dev, staging, prod). En GKE, el pool se crea automaticamente al habilitar Workload Identity: `terraform-gcp-457500.svc.id.goog`

- **Provider**: describe la relacion entre GCP y tu proveedor de identidad. Define como se autentican y como se mapean los atributos. En GKE, el provider es el API server del cluster.

### No solo GKE

Federation soporta muchos proveedores de identidad:

| Proveedor | Caso de uso |
|---|---|
| **GKE / Kubernetes** | Pods accediendo a GCP (nuestro caso) |
| **GitHub Actions** | CI/CD pipelines desplegando a GCP |
| **GitLab** | CI/CD pipelines |
| **AWS** | Apps en AWS accediendo a GCP (multi-cloud) |
| **Azure / AD** | Apps en Azure o Active Directory on-premise |
| **Okta** | Apps autenticadas con Okta |
| **Cualquier OIDC/SAML 2.0** | Cualquier sistema que emita tokens estandar |

### Las dos formas de dar acceso con Federation

Una vez que Federation reconoce la identidad, hay dos caminos:

**1. Acceso directo** (lo que hicimos nosotros) — la identidad federada recibe roles directamente sobre el recurso, sin intermediarios:
```hcl
resource "google_secret_manager_secret_iam_member" "accessor" {
  secret_id = google_secret_manager_secret.this.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "principal://iam.googleapis.com/projects/${var.project_number}/..."
}
```

**2. Impersonacion de Service Account** — la identidad federada no tiene permisos propios, actua a traves de una GSA:
```hcl
# Primero: la identidad federada puede impersonar una GSA
resource "google_service_account_iam_member" "wi_binding" {
  service_account_id = google_service_account.my_gsa.name
  role               = "roles/iam.workloadIdentityUser"
  member             = "principal://iam.googleapis.com/projects/${var.project_number}/..."
}

# Despues: la GSA tiene los permisos reales
resource "google_secret_manager_secret_iam_member" "accessor" {
  secret_id = google_secret_manager_secret.this.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "serviceAccount:${google_service_account.my_gsa.email}"
}
```

El acceso directo es mas simple (menos recursos) y mas seguro (no hay GSA compartida).

Google recomienda acceso directo como primera opcion ([doc](https://cloud.google.com/iam/docs/workload-identity-federation)):

> "Te recomendamos que uses la federacion de identidades para cargas de trabajo para proporcionar acceso directamente a un recurso de Google Cloud."

La impersonacion queda como alternativa para servicios de GCP que todavia no soportan `principal://`.

### Nuestro caso en contexto

Todo el proyecto usa Federation con acceso directo. Tanto los roles de observabilidad (trace, monitoring, profiler) como el acceso a Secret Manager usan el mismo patron `principal://`:

```
Proveedor de identidad:  API server del cluster GKE
Pool:                    terraform-gcp-457500.svc.id.goog (creado automaticamente)
Identidad externa:       KSA default/default
Metodo de acceso:        directo (principal://)
```

El CSI driver, cuando necesita leer el secreto para el pod, le dice al STS de Google "soy el ServiceAccount `default` del namespace `default` de este cluster", Google valida eso contra el API server del cluster, y le da un token con `secretAccessor` sobre ese secreto.

### El formato del principal

```
principal://iam.googleapis.com/projects/PROJECT_NUMBER/locations/global/workloadIdentityPools/PROJECT_ID.svc.id.goog/subject/ns/NAMESPACE/sa/KSA_NAME
```

Ejemplo real:
```
principal://iam.googleapis.com/projects/617397463558/locations/global/workloadIdentityPools/terraform-gcp-457500.svc.id.goog/subject/ns/default/sa/default
```

Desglose:

| Parte | Valor | Que significa |
|---|---|---|
| `principal://iam.googleapis.com` | - | Prefijo fijo. Indica que es una identidad federada |
| `projects/617397463558` | `project_number` | El proyecto de GCP (usa el numero, no el ID string) |
| `locations/global` | - | Fijo. El pool de identidades es global |
| `workloadIdentityPools/...svc.id.goog` | `project_id.svc.id.goog` | El pool de Workload Identity del cluster |
| `subject/ns/default` | `ksa_namespace` | El namespace de Kubernetes |
| `sa/default` | `ksa_name` | El nombre del Kubernetes ServiceAccount |

A este principal le damos `roles/secretmanager.secretAccessor` sobre el secreto especifico, y listo: el pod puede leerlo.

Para que Federation funcione, el cluster necesita tres cosas configuradas en Terraform:

**1. Workload Identity habilitado en el cluster** (`main.tf`):
```hcl
workload_identity_config {
  workload_pool = "${var.project_id}.svc.id.goog"
}
```

**2. GKE metadata server en los nodos** (`main.tf`, dentro de `node_config`):
```hcl
workload_metadata_config {
  mode = "GKE_METADATA"
}
```

**3. nodeSelector en el pod** para asegurar que corra en nodos con el metadata server:
```yaml
nodeSelector:
  iam.gke.io/gke-metadata-server-enabled: "true"
```

## Que configuramos con Terraform

### 1. IAM base del proyecto (`iam.tf`)

El proyecto tiene dos tipos de identidad:

**Node pool service account** — una GSA clasica para los nodos del cluster. Los nodos necesitan permisos de infra (pull de imagenes, escribir logs, etc.) que no tienen nada que ver con Workload Identity:

```hcl
resource "google_service_account" "gke_nodes" {
  account_id   = "${var.cluster_name}-nodes-sa"
  display_name = "GKE node pool service account"
}

resource "google_project_iam_member" "gke_nodes" {
  for_each = toset([
    "roles/container.defaultNodeServiceAccount",
    "roles/artifactregistry.reader",
    "roles/stackdriver.resourceMetadata.writer",
  ])

  project = var.project_id
  role    = each.value
  member  = "serviceAccount:${google_service_account.gke_nodes.email}"
}
```

**Workload Identity Federation** — roles de observabilidad para los pods, directamente al KSA via `principal://`. Sin GSA intermedia:

```hcl
resource "google_project_iam_member" "wi_federation" {
  for_each = toset([
    "roles/cloudtrace.agent",
    "roles/monitoring.metricWriter",
    "roles/cloudprofiler.agent",
  ])

  project = var.project_id
  role    = each.value
  member  = "principal://iam.googleapis.com/projects/${data.google_project.this.number}/locations/global/workloadIdentityPools/${var.project_id}.svc.id.goog/subject/ns/default/sa/default"
}
```

Nota: estos roles son a **nivel proyecto** (cualquier recurso de monitoring/trace/profiler). En cambio, el rol de Secret Manager que veremos mas adelante es a **nivel recurso** (solo el secreto especifico).

### 2. Habilitar el CSI driver en el cluster (`main.tf`)


```hcl
# Bloque top-level del recurso google_container_cluster (NO va dentro de addons_config)
secret_manager_config {
  enabled = true  # installs Secrets Store CSI Driver + GCP provider
}
```

Esto le dice a GKE que instale el Secrets Store CSI Driver managed. Importante: en Terraform es un bloque top-level del recurso `google_container_cluster`, no va dentro de `addons_config`.

Contexto completo en `main.tf` — el bloque queda al mismo nivel que `addons_config`:

```hcl
resource "google_container_cluster" "primary" {
  # ...

  addons_config {
    horizontal_pod_autoscaling {
      disabled = false
    }
    http_load_balancing {
      disabled = false
    }
    gcp_filestore_csi_driver_config {
      enabled = false
    }
    gcs_fuse_csi_driver_config {
      enabled = false
    }
  }

  # Secret Manager CSI Driver (top-level block, not inside addons_config)
  secret_manager_config {
    enabled = true
  }

  # ...
}
```

### 3. Obtener el project number (`data.tf`)

Workload Identity Federation usa el `project_number` (numerico, ej: `617397463558`), no el `project_id` (string, ej: `terraform-gcp-457500`). Para obtenerlo automaticamente:

```hcl
data "google_project" "this" {
  project_id = var.project_id
}
```

Despues lo usamos como `data.google_project.this.number`.

### 4. Crear el secreto (`modules/secret-manager/main.tf`)

```hcl
# Habilita la API (sin esto no podes crear secretos)
resource "google_project_service" "secretmanager" {
  service            = "secretmanager.googleapis.com"
  disable_on_destroy = false
}

# El contenedor del secreto
resource "google_secret_manager_secret" "this" {
  secret_id = var.secret_id

  replication {
    auto {}  # GCP elige donde replicar automaticamente
  }

  depends_on = [google_project_service.secretmanager]
}

# El valor del secreto (una "version")
resource "google_secret_manager_secret_version" "this" {
  secret      = google_secret_manager_secret.this.id
  secret_data = var.secret_data
}
```

### 5. Dar permisos al KSA (`modules/secret-manager/iam.tf`)

```hcl
# Grant the KSA (via Workload Identity Federation) permission to read this secret
# The CSI driver authenticates as the pod's KSA principal
resource "google_secret_manager_secret_iam_member" "accessor" {
  secret_id = google_secret_manager_secret.this.id
  role      = "roles/secretmanager.secretAccessor"
  member    = "principal://iam.googleapis.com/projects/${var.project_number}/locations/global/workloadIdentityPools/${var.project_id}.svc.id.goog/subject/ns/${var.ksa_namespace}/sa/${var.ksa_name}"
}
```

Notas importantes:
- El permiso es **sobre el secreto especifico**, no a nivel proyecto. Principio de minimo privilegio.
- Usa `project_number` (numerico), no `project_id` (string). Por eso necesitamos el data source del paso 2.
- Si quisieras que otro namespace/KSA acceda, necesitas otro binding.

### 6. Invocacion del modulo (`secret-manager.tf`)

Este archivo en la raiz del proyecto conecta el modulo con los valores del root:

```hcl
module "secret_manager" {
  source = "./modules/secret-manager"

  project_id     = var.project_id
  project_number = data.google_project.this.number
  secret_id      = "demo-api-key"
  secret_data    = "change-me-super-secret-value"
  ksa_name       = "default"
  ksa_namespace  = "default"
}
```

Cada feature nueva que se agregue al lab (kuberay, api-gateway, etc.) seguira este patron: un archivo `<feature>.tf` en la raiz que invoca a `modules/<feature>/`.

## Que configuramos en Kubernetes

### 1. SecretProviderClass (`secret-provider-class.yaml`)

```yaml
apiVersion: secrets-store.csi.x-k8s.io/v1
kind: SecretProviderClass
metadata:
  name: demo-secret
spec:
  provider: gke
  parameters:
    secrets: |
      - resourceName: "projects/terraform-gcp-457500/secrets/demo-api-key/versions/latest"
        path: "api-key"
```

Esto es un recurso custom de Kubernetes (CRD) que instala el CSI driver. Define:
- **provider: `gke`**: usa el provider managed de GKE (no el open-source `gcp`)
- **resourceName**: la ruta completa del secreto en Secret Manager (formato: `projects/PROJECT/secrets/SECRET/versions/VERSION`)
- **path**: nombre del archivo donde se montara el secreto dentro del volumen

Podes listar multiples secretos agregando mas entradas bajo `secrets:`.

### 2. Pod de demo (`demo-pod.yaml`)

```yaml
apiVersion: v1
kind: Pod
metadata:
  name: demo-secret-reader
spec:
  serviceAccountName: default          # (A) el KSA que tiene permisos en IAM
  containers:
    - name: reader
      image: busybox:1.36
      command: ["sh", "-c", "cat /var/secrets/api-key"]
      volumeMounts:
        - name: secrets
          mountPath: /var/secrets       # (B) donde aparecen los archivos
          readOnly: true
  volumes:
    - name: secrets
      csi:
        driver: secrets-store-gke.csi.k8s.io  # (C) el driver managed de GKE
        readOnly: true
        volumeAttributes:
          secretProviderClass: demo-secret      # (D) referencia al SecretProviderClass
  nodeSelector:
    iam.gke.io/gke-metadata-server-enabled: "true"  # (E) necesario para WI Federation
  restartPolicy: Never
```

Puntos clave marcados:
- **(A)** `serviceAccountName`: debe coincidir con el KSA al que le diste permisos en Terraform
- **(B)** `mountPath`: el directorio donde el CSI driver monta los secretos como archivos
- **(C)** `driver`: `secrets-store-gke.csi.k8s.io` es el managed de GKE. El open-source es `secrets-store.csi.k8s.io` (distinto, no usar)
- **(D)** `secretProviderClass`: nombre del SecretProviderClass que creaste
- **(E)** `nodeSelector`: asegura que el pod corra en un nodo con el GKE metadata server habilitado (necesario para que Workload Identity Federation funcione)

## Como probarlo

```bash
# 1. Levantar la infra
tofu apply

# 2. Conectarse al cluster
gcloud container clusters get-credentials gke-lab \
  --location us-central1-c \
  --project terraform-gcp-457500 \
  --dns-endpoint

# 3. Aplicar los manifests
kubectl apply -f k8s/secret-manager/secret-provider-class.yaml
kubectl apply -f k8s/secret-manager/demo-pod.yaml

# 4. Ver el secreto
kubectl logs demo-secret-reader
# Output:
# --- Secret from CSI volume mount ---
# change-me-super-secret-value
# --- Done ---

# 5. Limpiar el demo
kubectl delete pod demo-secret-reader
kubectl delete secretproviderclass demo-secret

# 6. Destruir la infra
tofu destroy
```

## Estructura de archivos

```
iac/
├── main.tf                                  # cluster con secret_manager_config enabled
├── data.tf                                  # data source para obtener project_number
├── iam.tf                                   # node SA + WI Federation (observabilidad)
├── secret-manager.tf                        # invoca el modulo
├── modules/secret-manager/
│   ├── main.tf                              # API + secret + version
│   ├── iam.tf                               # secretAccessor via WI Federation
│   ├── variables.tf                         # inputs del modulo
│   └── outputs.tf                           # secret name y version
├── k8s/secret-manager/
│   ├── secret-provider-class.yaml           # CRD que mapea secretos a archivos
│   ├── demo-pod.yaml                        # pod de prueba
│   └── README.md                            # este archivo
```

## Troubleshooting

### El pod queda en `ContainerCreating`
El CSI driver no puede montar el secreto. Revisar:
```bash
kubectl describe pod demo-secret-reader
```
Causas comunes:
- El SecretProviderClass no existe o tiene un nombre distinto
- El `resourceName` del secreto esta mal escrito
- El KSA no tiene permisos (falta el IAM binding)

### PermissionDenied al montar
El KSA no tiene `secretAccessor` sobre el secreto:
```bash
# Verificar el binding
gcloud secrets get-iam-policy demo-api-key --project=terraform-gcp-457500
```

### El secreto esta vacio
Verificar que exista una version:
```bash
gcloud secrets versions list demo-api-key --project=terraform-gcp-457500
```

## Referencias

- [Doc oficial: Secret Manager CSI en GKE](https://cloud.google.com/secret-manager/docs/secret-manager-managed-csi-component)
- [Workload Identity Federation en GKE](https://cloud.google.com/kubernetes-engine/docs/concepts/workload-identity)
- [Secrets Store CSI Driver (upstream)](https://secrets-store-csi-driver.sigs.k8s.io/)
