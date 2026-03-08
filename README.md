# GKE Lab

Cluster de GKE en GCP optimizado para mínimo costo, desplegado con OpenTofu.

Basado en [github.com/Neutrollized/free-tier-gke](https://github.com/Neutrollized/free-tier-gke), simplificado para facilitar la lectura.

## Paso a paso

### 1. Instalar dependencias

- [OpenTofu](https://opentofu.org/docs/intro/install/) >= 1.6
- [kubectl](https://kubernetes.io/docs/tasks/tools/)
- [gcloud CLI](https://cloud.google.com/sdk/docs/install)
- [gke-gcloud-auth-plugin](https://cloud.google.com/kubernetes-engine/docs/how-to/cluster-access-for-kubectl#install_plugin)

```bash
gcloud components install gke-gcloud-auth-plugin
```

### 2. Autenticarse en GCP

OpenTofu usa Application Default Credentials (ADC). Loguearse con la cuenta que tenga permisos en el proyecto:

```bash
gcloud auth login
gcloud auth application-default login
```

### 3. Configurar variables

Editar `iac/terraform.tfvars` con tu project ID:

```hcl
project_id   = "TU_PROJECT_ID"
cluster_name = "gke-lab"
region       = "us-central1"
zone         = "us-central1-c"
```

### 4. Inicializar OpenTofu

```bash
cd iac/
tofu init
```

Esto descarga los providers de Google (`google` y `google-beta`).

### 5. Revisar el plan

```bash
tofu plan
```

Esto muestra todos los recursos que se van a crear sin aplicar cambios:

- **Red**: VPC, subred y firewall para health checks
- **IAM**: Service accounts para nodos y Workload Identity
- **Cluster**: Control plane zonal con Cilium/eBPF
- **Node pool**: Nodos Spot `e2-medium` con autoscaling (1-3 nodos)

### 6. Crear el cluster

```bash
tofu apply
```

El proceso tarda aproximadamente 10 minutos.

### 7. Conectarse al cluster

El output `connect` te da el comando exacto:

```bash
tofu output -raw connect | bash
```

O manualmente:

```bash
gcloud container clusters get-credentials gke-lab \
  --location us-central1-c \
  --project TU_PROJECT_ID \
  --dns-endpoint
```

El acceso usa el DNS endpoint de GKE. No se necesita VPN ni bastion host — la autenticación es via IAM.

### 8. Verificar

```bash
# Ver nodos
kubectl get nodes

# Verificar que los nodos son Spot
kubectl get nodes -o jsonpath='{.items[*].metadata.labels.cloud\.google\.com/gke-spot}'
```

### 9. Configurar Workload Identity (opcional)

Para que los pods se autentiquen con APIs de GCP sin credenciales hardcodeadas:

```bash
kubectl annotate serviceaccount default \
  iam.gke.io/gcp-service-account=$(tofu output -raw wi_gsa_email)
```

### 10. Destruir el cluster

Para no seguir pagando cuando no lo usás:

```bash
tofu destroy
```

---

## Estructura del proyecto

```
iac/
├── provider.tf      # versiones y configuración de providers
├── variables.tf     # inputs del módulo
├── terraform.tfvars # valores concretos
├── data.tf          # data sources (rangos de IP de health checks)
├── network.tf       # VPC y subred
├── iam.tf           # service accounts y permisos
├── main.tf          # cluster y node pool
└── outputs.tf       # valores útiles post-deploy
```

## Variables

| Variable | Descripción | Default |
|----------|-------------|---------|
| `project_id` | GCP project ID | — (requerido) |
| `cluster_name` | Nombre del cluster | `gke-lab` |
| `region` | Región de GCP | `us-central1` |
| `zone` | Zona de GCP (debe pertenecer a la región) | `us-central1-c` |

## Outputs

| Output | Descripción |
|--------|-------------|
| `connect` | Comando `gcloud` para configurar kubectl con el DNS endpoint |
| `wi_gsa_email` | Email de la GSA de Workload Identity para anotar KSAs |

---

## Configuración del cluster

### Control plane

| Parámetro | Valor | Motivo |
|-----------|-------|--------|
| Tipo | Zonal | GKE otorga $74.40/mes en créditos que cubren el management de un cluster zonal (~$72/mes) |
| Private endpoint | `true` | El API server no tiene IP pública |
| Private nodes | `false` | Los nodos sí tienen IP pública, lo que evita necesitar Cloud NAT |
| DNS endpoint | `true` | Acceso al API server via hostname DNS en lugar de IP. No requiere VPN |
| Tráfico externo en DNS endpoint | `true` | Permite conectarse con `gcloud` desde cualquier red, autenticando via IAM |
| Release channel | `REGULAR` | GKE actualiza Kubernetes automáticamente a versiones estables |
| Ventana de mantenimiento | `03:00 UTC` | Actualizaciones en horario de bajo tráfico |
| Deletion protection | `false` | Permite destruir el cluster con `tofu destroy` |

### Nodos

| Parámetro | Valor | Motivo |
|-----------|-------|--------|
| Machine type | `e2-medium` | 2 vCPU, 4 GB RAM. Suficiente para labs |
| Tipo de nodo | Spot | ~60% más barato que on-demand. Pueden ser interrumpidos por GCP |
| OS | `COS_CONTAINERD` | Container-Optimized OS de Google: minimalista, superficie de ataque reducida |
| Disco | `50 GB` | Mínimo razonable para un lab |
| Autoscaling | 1-3 nodos | El cluster autoscaler agrega nodos si hay pods pendientes |
| Auto-repair | `true` | GKE reemplaza nodos en mal estado automáticamente |
| Auto-upgrade | `true` | Mantiene la versión del node pool sincronizada con el control plane |

### Seguridad de nodos

| Parámetro | Valor | Motivo |
|-----------|-------|--------|
| Shielded nodes | `true` | Verificación criptográfica de identidad del nodo al unirse al cluster |
| Secure Boot | `true` | Verifica la firma del bootloader y kernel. Previene malware en el arranque |
| Integrity Monitoring | `true` | Detecta modificaciones no autorizadas al OS comparando mediciones de boot |
| Kubelet readonly port | `FALSE` | Cierra el puerto 10255 que expone info del nodo sin autenticación |
| Legacy metadata endpoints | deshabilitados | Bloquea SSRF via la API de metadata vieja (v1beta1) |
| Workload Identity en node pool | `GKE_METADATA` | Los pods ven el metadata server de GKE, no las credenciales de la VM |

### Red

| Parámetro | Valor | Motivo |
|-----------|-------|--------|
| Networking mode | `VPC_NATIVE` | Los pods reciben IPs reales de la VPC (alias IPs). Requerido por la mayoría de features de GKE |
| CIDR de nodos | `192.168.0.0/24` | Hasta 254 nodos |
| CIDR de pods | `10.0.0.0/16` | ~65k IPs para pods |
| CIDR de services | `10.1.0.0/20` | ~4k IPs para Services (ClusterIP) |
| Dataplane | Cilium / eBPF (DPv2) | Mejor performance que iptables + enforcement de Network Policies incluido |

### Recursos de red creados

| Recurso | Nombre | Descripción |
|---------|--------|-------------|
| VPC | `{cluster_name}-vpc` | Red privada del cluster, sin subredes automáticas |
| Subnet | `{cluster_name}-subnet` | Subred de nodos (`192.168.0.0/24`) con Private Google Access |
| Firewall | `{cluster_name}-allow-health-check` | Permite health checks de los load balancers de GCP |

### Addons

| Addon | Estado | Descripción |
|-------|--------|-------------|
| Horizontal Pod Autoscaling | habilitado | Ajusta réplicas de Deployments según CPU/memoria u otras métricas |
| HTTP Load Balancing | habilitado | Crea GCP Load Balancers automáticamente al definir un `Service` de tipo `LoadBalancer` |

---

## IAM

### Service Account de nodos

Se crea una Service Account dedicada (`{cluster_name}-nodes-sa`) con los roles mínimos necesarios:

| Rol | Motivo |
|-----|--------|
| `container.defaultNodeServiceAccount` | Rol base para nodos GKE |
| `artifactregistry.reader` | Permite bajar imágenes de Artifact Registry |
| `stackdriver.resourceMetadata.writer` | Permite enviar metadata de recursos a Cloud Monitoring |

### Workload Identity

Habilitado a nivel cluster (`{project_id}.svc.id.goog`). Permite que los pods asuman Service Accounts de GCP sin credenciales hardcodeadas.

Se crea una GSA dedicada (`{cluster_name}-wi-gsa`) con los siguientes roles:

| Rol | Motivo |
|-----|--------|
| `cloudtrace.agent` | Enviar traces a Cloud Trace |
| `monitoring.metricWriter` | Escribir métricas en Cloud Monitoring |
| `cloudprofiler.agent` | Enviar perfiles a Cloud Profiler |

El binding conecta la KSA `default/default` con esta GSA.

---

## Costo estimado

GKE otorga **$74.40/mes en créditos** por cuenta de billing, lo que cubre la tarifa de management (~$72/mes) de un cluster zonal. Los nodos siempre se pagan.

| Concepto | Detalle | $/mes |
|----------|---------|-------|
| Cluster management fee | 1 cluster zonal (cubierto por créditos de $74.40/mes) | ~$0 |
| 2x e2-medium Spot | ~$0.0243/hora por nodo | ~$36 |
| 2x disco 50 GB (pd-balanced) | $0.10/GB/mes | ~$10 |
| Red | Egress mínimo en lab | ~$0 |
| **Total** | | **~$46** |

> En la práctica arranca con **2 nodos** aunque `min_nodes = 1`, porque los pods del sistema de GKE (Cilium, Fluent Bit, konnectivity, etc.) superan la capacidad allocatable de un solo e2-medium (~940m CPU).
>
> Para un lab de uso esporádico lo más económico es `tofu destroy` al terminar y `tofu apply` cuando se necesita.
