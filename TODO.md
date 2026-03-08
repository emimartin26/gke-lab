# TODO

Mejoras pendientes identificadas comparando con https://github.com/Neutrollized/free-tier-gke

---

## Features faltantes

- [ ] **Habilitar APIs de GCP explícitamente** (`iac/main.tf`)
  - El repo upstream tiene `google_project_service` para `compute.googleapis.com` y `container.googleapis.com`
  - Hoy asumimos que ya están habilitadas en el proyecto

- [ ] **`gce_pd_csi_driver_enabled = true`** (`iac/main.tf`)
  - El repo upstream lo tiene habilitado por defecto
  - Sin este driver no se pueden usar PersistentVolumeClaims con discos de GCP

- [ ] **Subnet proxy-only** (`iac/network.tf`)
  - Requerida para Internal HTTP(S) Load Balancers (L7 interno) y Gateway API
  - CIDR sugerido: `192.168.254.0/23`

- [ ] **Subnet PSC (Private Service Connect)** (`iac/network.tf`)
  - Permite acceder a servicios gestionados de GCP (Cloud SQL, Memorystore) con IP privada
  - CIDR sugerido: `192.168.253.0/26`

- [ ] **Private Service Access** (`iac/network.tf`)
  - `google_compute_global_address` + `google_service_networking_connection`
  - Necesario para conectar pods a Cloud SQL via IP privada

- [ ] **GPU support en node pool** (`iac/main.tf`)
  - El repo upstream tiene `guest_accelerator` block con soporte para NVIDIA L4
  - Útil si se quieren correr workloads de ML/IA

- [ ] **`dns_cache_config` addon** (`iac/main.tf`)
  - NodeLocal DNSCache: mejora performance de DNS en clusters grandes
  - Actualmente no está en `addons_config`
