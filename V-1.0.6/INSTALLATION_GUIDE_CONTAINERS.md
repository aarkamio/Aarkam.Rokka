# Aarkam Rokka (`v1.0.6-GA`) — Containers (Docker & Compose) Installation Guide

This guide provides a complete reference for deploying, securing, networking, activating, and operating **Aarkam Rokka Sovereign Storage Engine (`v1.0.6-GA`)** using **Docker Engine** and **Docker Compose** (including air-gapped environments).

> **Other Platforms:**
> - **Windows Server 2022 / 2025:** [INSTALLATION_GUIDE_WINDOWS.md](INSTALLATION_GUIDE_WINDOWS.md)
> - **Linux (Ubuntu / Debian / RHEL / Rocky / AlmaLinux):** [INSTALLATION_GUIDE_LINUX.md](INSTALLATION_GUIDE_LINUX.md)
> - **Overview & Platform Matrix:** [INSTALLATION_GUIDE.md](INSTALLATION_GUIDE.md)

---

## 1. Container Image & Deployment Modes

A single hardened Linux image (`aarkam/aarkam.rokka:v1.0.6`) contains both `rokka-coordinator` and `rokka-gateway`. Control which daemons run via `ROKKA_ROLE`:

| `ROKKA_ROLE` | Services Started | Exposed Ports | Recommended Use Case |
| :--- | :--- | :---: | :--- |
| **`all`** *(default)* | Coordinator (`Aarkam.Rokka`) + Gateway (`Aarkam.Rokka.Gateway`) | `57774`, `7774`, `57772`, `7772` | Single-host production, evaluation, edge appliances |
| **`coordinator`** | Coordinator (`Aarkam.Rokka`) only | `57774`, `7774` | Dedicated Raft MON quorum nodes |
| **`gateway`** | Gateway (`Aarkam.Rokka.Gateway`) only | `57772`, `7772` | Horizontally scaled S3 / KV data-plane tiers |

---

## 2. Ecosystem Container Compatibility Matrix

| Component | Image & Tag | Default Ports |
| :--- | :--- | :---: |
| **Aarkam Rokka (Coordinator & Gateway)** | `aarkam/aarkam.rokka:v1.0.6` | `57774`, `7774`, `57772`, `7772` |
| **Aarkam Abodi Node Agent** | `aarkam/aarkam.abodi:v1.0.6` | `57775`, `57776`, `7775`, `7776` |
| **Aarkam Kdouja Engine** | `aarkam/aarkam.kdouja:v1.0.7` | `57777`, `7777` |
| **Aarkam AM Fleet CLI** | `aarkam/aarkam.am:v1.0.6` | — |

---

## 3. Prerequisites

- **Docker Engine:** `24.0+` with **Docker Compose v2** (`docker compose version`).
- **Host Architecture:** 64-bit Linux (`x86_64` or `arm64`), or Windows/macOS with Docker Desktop / WSL2 for evaluation.
- **Host Clock Sync:** Ensure `chronyd` / `systemd-timesyncd` (Linux) or `w32time` (Windows) is active — containers inherit the host kernel clock.
- **Persistent Storage:** **Never** run Rokka without persistent volumes mounted for `security`, `metadata`, and `catalog`. Losing the `security` volume loses `ca.pfx`, `cluster.code`, and `rokka.env`; losing `metadata` loses the Raft/Kdouja state and `kdouja.license`.

---

## 4. Persistent Volume & Mount Architecture

| Container Path | Purpose | Persistence Requirement |
| :--- | :--- | :--- |
| `/var/lib/rokka/security` | PKI vault (`ca.pfx`, `ca.crt`, `rokka-server-tls.pfx`, `cluster.code`, `rokka.env`) | **Mandatory** — backup & restrict host permissions (`0700`) |
| `/var/lib/rokka/metadata` | Coordinator Kdouja LSM database, encrypted WAL, and `kdouja.license` | **Mandatory** — fast SSD/NVMe volume |
| `/var/lib/rokka/catalog` | Gateway S3 bucket/object catalog and `kdouja.license` | **Mandatory** — fast SSD/NVMe volume |
| `/var/lib/rokka/data` | Local staging / spool directory | Recommended |
| `/var/log/rokka` | Serilog structured hourly-rolling log files | Recommended (or ship via stdout/Docker logging driver) |

> **Security Architecture:** On first start, the container entrypoint invokes the compiled `rokka-coordinator --init-security` binary to initialize any missing keys, PKI bundles, and immutable `ClusterCode` inside `/var/lib/rokka/security` — **zero cryptographic logic runs in shell scripts**.

---

## 5. Deployment Options

### Option A — Docker Compose (Unified `ROKKA_ROLE=all`, Recommended for Single Host)

Create a project directory (e.g., `/opt/aarkam-compose/`) and save `docker-compose.yml`:

```yaml
services:
  aarkam-rokka:
    image: aarkam/aarkam.rokka:v1.0.6
    container_name: aarkam-rokka
    hostname: rokka-coordinator.aarkam
    restart: unless-stopped
    ports:
      - "7774:7774"     # Coordinator internal HTTP/2 gRPC & /health
      - "57774:57774"   # Coordinator HTTPS / mTLS control plane
      - "7772:7772"     # Gateway HTTP S3 REST & /health
      - "57772:57772"   # Gateway HTTPS S3 / KV data plane
    environment:
      ASPNETCORE_ENVIRONMENT: "Production"
      DOTNET_CLI_TELEMETRY_OPTOUT: "1"
      ROKKA_ROLE: "all"
      ROKKA_COORDINATOR_URL: "https://rokka-coordinator.aarkam:57774"
      ROKKA_GATEWAY_URL: "https://rokka-gateway.aarkam:57772"
      ROKKA_TRUST_DOMAIN: "aarkam.cluster"
    volumes:
      - rokka_security:/var/lib/rokka/security
      - rokka_metadata:/var/lib/rokka/metadata
      - rokka_catalog:/var/lib/rokka/catalog
      - rokka_data:/var/lib/rokka/data
      - rokka_logs:/var/log/rokka
    networks:
      aarkam-net:
        aliases:
          - rokka-coordinator.aarkam
          - rokka-gateway.aarkam
    healthcheck:
      test: ["CMD-SHELL", "curl -fsS http://127.0.0.1:7774/health && curl -fsS http://127.0.0.1:7772/health"]
      interval: 15s
      timeout: 5s
      retries: 5
      start_period: 20s

volumes:
  rokka_security:
  rokka_metadata:
  rokka_catalog:
  rokka_data:
  rokka_logs:

networks:
  aarkam-net:
    driver: bridge
```

Start the stack and inspect the initial bootstrap output (including the hardware fingerprint and recovery keys):
```bash
docker compose up -d
docker logs -f aarkam-rokka
```

---

### Option B — Docker Compose (Split Coordinator & Gateway Containers)

Use split mode when scaling Gateways independently of the Coordinator:

```yaml
services:
  rokka-coordinator:
    image: aarkam/aarkam.rokka:v1.0.6
    container_name: aarkam-rokka-coordinator
    hostname: rokka-coordinator.aarkam
    restart: unless-stopped
    ports:
      - "7774:7774"
      - "57774:57774"
    environment:
      ASPNETCORE_ENVIRONMENT: "Production"
      DOTNET_CLI_TELEMETRY_OPTOUT: "1"
      ROKKA_ROLE: "coordinator"
      ROKKA_COORDINATOR_URL: "https://rokka-coordinator.aarkam:57774"
    volumes:
      - rokka_security:/var/lib/rokka/security
      - rokka_metadata:/var/lib/rokka/metadata
      - rokka_logs:/var/log/rokka
    networks:
      aarkam-net:
        aliases:
          - rokka-coordinator.aarkam

  rokka-gateway:
    image: aarkam/aarkam.rokka:v1.0.6
    container_name: aarkam-rokka-gateway
    hostname: rokka-gateway.aarkam
    restart: unless-stopped
    depends_on:
      - rokka-coordinator
    ports:
      - "7772:7772"
      - "57772:57772"
    environment:
      ASPNETCORE_ENVIRONMENT: "Production"
      DOTNET_CLI_TELEMETRY_OPTOUT: "1"
      ROKKA_ROLE: "gateway"
      ROKKA_COORDINATOR_URL: "https://rokka-coordinator.aarkam:57774"
      ROKKA_GATEWAY_URL: "https://rokka-gateway.aarkam:57772"
      Rokka__CoordinatorAddress: "http://rokka-coordinator.aarkam:7774"
    volumes:
      - rokka_security:/var/lib/rokka/security:ro
      - rokka_catalog:/var/lib/rokka/catalog
      - rokka_logs:/var/log/rokka
    networks:
      aarkam-net:
        aliases:
          - rokka-gateway.aarkam

volumes:
  rokka_security:
  rokka_metadata:
  rokka_catalog:
  rokka_logs:

networks:
  aarkam-net:
    driver: bridge
```

> **Note:** In split mode, both containers share `rokka_security` (Coordinator read-write, Gateway read-only) so the Gateway automatically loads the same TLS certificate (`rokka-server-tls.pfx`) and security environment.

---

### Option C — Direct `docker run`

```bash
docker run -d \
  --name aarkam-rokka \
  --hostname rokka-coordinator.aarkam \
  --restart unless-stopped \
  -p 7774:7774 -p 57774:57774 \
  -p 7772:7772 -p 57772:57772 \
  -v rokka_security:/var/lib/rokka/security \
  -v rokka_metadata:/var/lib/rokka/metadata \
  -v rokka_catalog:/var/lib/rokka/catalog \
  -v rokka_data:/var/lib/rokka/data \
  -v rokka_logs:/var/log/rokka \
  -e ASPNETCORE_ENVIRONMENT=Production \
  -e DOTNET_CLI_TELEMETRY_OPTOUT=1 \
  -e ROKKA_ROLE=all \
  -e ROKKA_COORDINATOR_URL="https://rokka-coordinator.aarkam:57774" \
  -e ROKKA_GATEWAY_URL="https://rokka-gateway.aarkam:57772" \
  aarkam/aarkam.rokka:v1.0.6
```

---

### Option D — Air-Gapped / Offline Image Transfer

1. On an internet-connected staging host:
   ```bash
   docker pull aarkam/aarkam.rokka:v1.0.6
   docker save aarkam/aarkam.rokka:v1.0.6 | gzip > aarkam-rokka-v1.0.6.tar.gz
   sha256sum aarkam-rokka-v1.0.6.tar.gz > aarkam-rokka-v1.0.6.tar.gz.sha256
   ```
2. Transfer the `.tar.gz` and `.sha256` files to the air-gapped server, verify, and load:
   ```bash
   sha256sum -c aarkam-rokka-v1.0.6.tar.gz.sha256
   docker load < aarkam-rokka-v1.0.6.tar.gz
   ```

---

## 6. Environment Variables & Secret Management

If you prefer externally injected secrets (e.g., Kubernetes Secrets, Docker Swarm Secrets, or a restricted `0600` `.env` file) instead of letting `--init-security` auto-initialize them inside `/var/lib/rokka/security`:

| Variable | Applies To | Description |
| :--- | :--- | :--- |
| `ROKKA_ROLE` | All | `all` (default), `coordinator`, or `gateway` |
| `ROKKA_COORDINATOR_URL` | All | Coordinator HTTPS endpoint (`https://rokka-coordinator.aarkam:57774`) |
| `ROKKA_GATEWAY_URL` | All / Gateway | Gateway HTTPS endpoint (`https://rokka-gateway.aarkam:57772`) |
| `ROKKA_MASTER_KEY` | All / Gateway | 64-hex AES-256 master key (also supports Docker secret `/run/secrets/rokka_master_key`) |
| `ROKKA_WAL_ENCRYPTION_KEY` | All | 64-hex Kdouja WAL encryption key |
| `ROKKA_CLUSTER_CA_PASSWORD` | All / Coordinator | Passphrase protecting `ca.pfx` and `rokka-server-tls.pfx` |
| `ROKKA_CLUSTER_SECRET` | All | Cluster internal signing secret |
| `ROKKA_ACCESS_KEY_ID` | All / Gateway | S3 root access key ID (auto-generated `RKA...` if omitted) |
| `ROKKA_SECRET_ACCESS_KEY` | All / Gateway | S3 root signing secret (distinct from `ROKKA_MASTER_KEY`) |

> **Never** commit `.env` files containing secrets to Git. Set `chmod 0600 .env` on Linux hosts.

---

## 7. Hostname Resolution & Trusting the Container's Root CA

### 7.1 — Hostname Resolution
- **Between containers on `aarkam-net`:** The `aliases: [rokka-coordinator.aarkam, rokka-gateway.aarkam]` block allows `Aarkam.Abodi` and `Aarkam.AM` containers on the same Docker network to resolve `rokka-coordinator.aarkam` automatically via Docker's embedded DNS.
- **From the Docker host or external machines:** Add `rokka-coordinator.aarkam` and `rokka-gateway.aarkam` to your internal DNS or `hosts` file pointing to the Docker host's IP (`127.0.0.1` for local host CLI):
  ```text
  127.0.0.1  rokka-coordinator.aarkam rokka-gateway.aarkam
  ```

### 7.2 — Export & Trust Public `ca.crt` on Host / Workstations
Extract the **public** Root CA certificate (never `ca.pfx`) from the container and import it so `am` CLI and local clients trust TLS without insecure flags:

```bash
docker cp aarkam-rokka:/var/lib/rokka/security/ca.crt ./ca.crt
```

- **Linux (Ubuntu/Debian):**
  ```bash
  sudo cp ./ca.crt /usr/local/share/ca-certificates/aarkam-rokka-ca.crt
  sudo update-ca-certificates
  ```
- **Linux (RHEL/Rocky/Alma):**
  ```bash
  sudo cp ./ca.crt /etc/pki/ca-trust/source/anchors/aarkam-rokka-ca.crt
  sudo update-ca-trust extract
  ```
- **Windows (Administrator PowerShell):**
  ```powershell
  Import-Certificate -FilePath ".\ca.crt" -CertStoreLocation "Cert:\LocalMachine\Root"
  ```

---

## 8. Licensing & Sovereign Genesis Activation

### 8.1 — Embedded Kdouja Engine License (`.arklic`)
Copy your commercial `.arklic` license into both the metadata and catalog volumes:
```bash
docker cp ./ARK-SOV-SAT-KDOUJA-ENTERPRISE-*.arklic aarkam-rokka:/var/lib/rokka/metadata/kdouja.license
docker cp ./ARK-SOV-SAT-KDOUJA-ENTERPRISE-*.arklic aarkam-rokka:/var/lib/rokka/catalog/kdouja.license
docker restart aarkam-rokka
```

### 8.2 — Cluster Genesis Bundle Activation (`.arkbundle`) via AM CLI
1. Query hardware fingerprint and immutable `ClusterCode` from the container:
   ```bash
   docker exec aarkam-rokka /app/rokka-coordinator --fingerprint
   ```
2. Register the `ARK-FP-...` fingerprint and `ClusterCode` in **AarkamCP** (`https://aarkam.io/Administration/CurrentSubscription`) and download your `.arkbundle`.
3. Apply offline via **AM CLI**:
   ```bash
   am config set --endpoint "https://rokka-coordinator.aarkam:57774"
   am license inspect --bundle ./cluster-genesis.arkbundle
   am license apply --bundle ./cluster-genesis.arkbundle
   am auth login --username "<operator-username>"
   am cluster status
   ```

---

## 9. Operations, Upgrades, Backup & Troubleshooting

### Health & Logs
```bash
curl -s http://127.0.0.1:7774/health
curl -s http://127.0.0.1:7772/health
docker logs --tail 100 -f aarkam-rokka
```

### Upgrading to a Newer Image Tag
```bash
# Update image tag in docker-compose.yml (e.g., v1.0.6 -> v1.0.7), then:
docker compose pull
docker compose up -d
```
All persistent volumes (`rokka_security`, `rokka_metadata`, `rokka_catalog`) remain intact across container recreations.

### Backing Up Named Volumes
```bash
docker compose stop aarkam-rokka
docker run --rm \
  -v rokka_security:/backup/security:ro \
  -v rokka_metadata:/backup/metadata:ro \
  -v rokka_catalog:/backup/catalog:ro \
  -v "$(pwd)/backups:/out" \
  alpine tar -czf "/out/rokka-volumes-$(date +%Y%m%d-%H%M).tar.gz" -C /backup .
docker compose start aarkam-rokka
```

### Troubleshooting

| Symptom | Root Cause | Resolution |
| :--- | :--- | :--- |
| **Container restart loop with `LicenseViolationException`** | Commercial node missing `kdouja.license` in `/var/lib/rokka/metadata/`. | Copy `.arklic` into `/var/lib/rokka/metadata/kdouja.license` and `/var/lib/rokka/catalog/kdouja.license`, then `docker restart aarkam-rokka`. |
| **`TLS_CERTIFICATE_ERROR` from host `am` CLI** | Container's public `ca.crt` not imported into host OS trust store. | Run `docker cp aarkam-rokka:/var/lib/rokka/security/ca.crt ./ca.crt` and import it (Section 7.2). |
| **Gateway cannot reach Coordinator in split mode** | Missing `Rokka__CoordinatorAddress` or shared Docker network alias. | Ensure both containers are on `aarkam-net` with alias `rokka-coordinator.aarkam` and `Rokka__CoordinatorAddress=http://rokka-coordinator.aarkam:7774`. |
| **Container loses identity/keys on rebuild** | `/var/lib/rokka/security` was not mounted as a persistent volume. | Always mount a named volume or host bind mount at `/var/lib/rokka/security`. |
