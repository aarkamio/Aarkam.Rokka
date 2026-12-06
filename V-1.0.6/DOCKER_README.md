<div align="center">

# Aarkam Rokka — Sovereign Distributed Storage Fabric (`v1.0.6`)
### Cluster Control Plane (`Aarkam.Rokka`) & High-Throughput S3 / Key-Value Gateway (`Aarkam.Rokka.Gateway`)

[![Version](https://img.shields.io/badge/version-v1.0.6--GA-blue.svg?style=for-the-badge&logo=semver)](https://github.com/aarkamio/Aarkam.Rokka)
[![Docker Image](https://img.shields.io/badge/docker-aarkam%2Faarkam.rokka%3Av1.0.6-2496ED.svg?style=for-the-badge&logo=docker)](https://hub.docker.com/r/aarkam/aarkam.rokka)
[![Abodi Node Agent](https://img.shields.io/badge/Aarkam.Abodi-v1.0.6-008080.svg?style=for-the-badge)](https://hub.docker.com/r/aarkam/aarkam.abodi)
[![Kdouja Engine](https://img.shields.io/badge/Kdouja-v1.0.7-purple.svg?style=for-the-badge)](https://hub.docker.com/r/aarkam/aarkam.kdouja)
[![Target OS](https://img.shields.io/badge/platform-Linux%20x64-333333.svg?style=for-the-badge&logo=linux)](https://github.com/aarkamio/Aarkam.Rokka)
[![Air-Gapped](https://img.shields.io/badge/network-100%25%20Air--Gapped-darkgreen.svg?style=for-the-badge)](https://github.com/aarkamio/Aarkam.Rokka)

</div>

---

## 1. Overview

**Aarkam Rokka (`v1.0.6`)** packages both the **Rokka Coordinator** (`Aarkam.Rokka`) and **Rokka Gateway** (`Aarkam.Rokka.Gateway`) into a single production-hardened container image. Use `ROKKA_ROLE` to run both services together (`all`, default) or deploy them as independent containers (`coordinator` and `gateway`).

---

## 2. Version Compatibility Matrix

| Component | Version / Tag | Container Image | Ports |
| :--- | :---: | :--- | :---: |
| **Aarkam Rokka Coordinator** | **`v1.0.6`** (`latest`) | `aarkam/aarkam.rokka:v1.0.6` | `57774`, `7774` |
| **Aarkam Rokka Gateway** | **`v1.0.6`** (`latest`) | `aarkam/aarkam.rokka:v1.0.6` | `57772`, `7772` |
| **Aarkam Abodi Node Agent** | **`v1.0.6`** (`latest`) | `aarkam/aarkam.abodi:v1.0.6` | `57775`, `57776`, `7775`, `7776` |
| **Aarkam Kdouja Engine** | **`v1.0.7`** (`latest`) | `aarkam/aarkam.kdouja:v1.0.7` | `57777`, `7777` |
| **Aarkam AM CLI** | **`v1.0.6`** (`latest`) | `aarkam/aarkam.am:v1.0.6` | — |

---

## 3. Port Topology

| Service | Port | Protocol | Purpose |
| :--- | :---: | :--- | :--- |
| **`Aarkam.Rokka`** | **`57774`** | HTTPS / mTLS | Control plane, Raft quorum, node enrollment & operator auth |
| **`Aarkam.Rokka`** | **`7774`** | HTTP/2 | Internal gRPC & liveness probe (`/health`) |
| **`Aarkam.Rokka.Gateway`** | **`57772`** | HTTPS | S3-compatible REST API & Key-Value data plane |
| **`Aarkam.Rokka.Gateway`** | **`7772`** | HTTP | Internal VPC S3 REST API & liveness probe (`/health`) |

---

## 4. Quick Start

```bash
docker pull aarkam/aarkam.rokka:v1.0.6
```

> **Security Architecture:** All cluster keys, PKI bundles, and hardware fingerprints are managed strictly by the compiled `rokka-coordinator` binary (`--init-security` and `--fingerprint`) — zero cryptographic logic or hardcoded secrets exist in shell scripts. You may also override any key or mount pre-provisioned certificates in `/var/lib/rokka/security`.

### Option A: Docker Compose — Unified Container (`ROKKA_ROLE=all`, Default)

Create a restricted `.env` file (mode `0600`) with your operator-provisioned values and mount your pre-provisioned PKI directory to `/var/lib/rokka/security`:

```bash
# Start Rokka Coordinator + Gateway
docker compose up -d

# View startup summary and hardware fingerprint
docker logs aarkam-rokka
```

### Option B: Docker Compose — Split Coordinator & Gateway (`--profile split`)

```bash
docker compose --profile split up -d
```

### Option C: Direct `docker run`

```bash
docker run -d \
  --name aarkam-rokka \
  --hostname rokka-coordinator.aarkam \
  --restart unless-stopped \
  -p 7774:7774 -p 57774:57774 \
  -p 7772:7772 -p 57772:57772 \
  -v /etc/aarkam/rokka/security:/var/lib/rokka/security:ro \
  -v rokka_metadata:/var/lib/rokka/metadata \
  -v rokka_catalog:/var/lib/rokka/catalog \
  -v rokka_data:/var/lib/rokka/data \
  -v rokka_logs:/var/log/rokka \
  -e ASPNETCORE_ENVIRONMENT=Production \
  -e DOTNET_CLI_TELEMETRY_OPTOUT=1 \
  -e ROKKA_ROLE=all \
  -e ROKKA_COORDINATOR_URL="https://rokka-coordinator.aarkam:57774" \
  -e ROKKA_GATEWAY_URL="https://rokka-gateway.aarkam:57772" \
  -e ROKKA_MASTER_KEY="<your-64-hex-master-key>" \
  -e ROKKA_WAL_ENCRYPTION_KEY="<your-64-hex-wal-key>" \
  -e ROKKA_CLUSTER_CA_PASSWORD="<your-ca-passphrase>" \
  -e ROKKA_CLUSTER_SECRET="<your-cluster-secret>" \
  aarkam/aarkam.rokka:v1.0.6
```

---

## 5. Required Environment Variables

| Variable | Applies To | Description |
| :--- | :--- | :--- |
| `ROKKA_ROLE` | All | `all` (default), `coordinator`, or `gateway` |
| `ROKKA_COORDINATOR_URL` | All | Coordinator HTTPS endpoint (`https://rokka-coordinator.aarkam:57774`) |
| `ROKKA_GATEWAY_URL` | All / Gateway | Gateway HTTPS endpoint (`https://rokka-gateway.aarkam:57772`) |
| `ROKKA_MASTER_KEY` | All / Gateway | Storage encryption key (optional override; auto-initialized by compiled binary if omitted) |
| `ROKKA_WAL_ENCRYPTION_KEY` | All | Metadata WAL encryption key (optional override; auto-initialized by compiled binary if omitted) |
| `ROKKA_CLUSTER_CA_PASSWORD` | All / Coordinator | Passphrase for Cluster CA / TLS bundles (optional override; auto-initialized if omitted) |
| `ROKKA_CLUSTER_SECRET` | All | Cluster signing secret (optional override; auto-initialized if omitted) |
| `ROKKA_ACCESS_KEY_ID` | All / Gateway | Unique S3 root access key ID (optional override; auto-generated `RKA...` ID if omitted) |
| `ROKKA_SECRET_ACCESS_KEY` | All / Gateway | Dedicated S3 root signing secret, separate from `ROKKA_MASTER_KEY` (auto-initialized if omitted) |

---

## 6. Verification & Offline Activation

```bash
# Query canonical hardware fingerprint directly from the compiled binary
docker exec aarkam-rokka /app/rokka-coordinator --fingerprint

# Probe liveness endpoints
curl -s http://127.0.0.1:7774/health
curl -s http://127.0.0.1:7772/health
```

After binding the cluster fingerprint in **AarkamCP** (`https://aarkam.io/Administration/CurrentSubscription`), apply your `.arkbundle` offline with **AM CLI `v1.0.6`**:

```bash
am config set --endpoint "https://rokka-coordinator.aarkam:57774"
am license inspect --bundle ./cluster.arkbundle
am license apply --bundle ./cluster.arkbundle
am auth login --username <operator-username>
am cluster status
```
