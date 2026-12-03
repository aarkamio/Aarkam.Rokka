# Aarkam Rokka — Sovereign Distributed Storage Fabric (`v1.0.5`)

[![Version](https://img.shields.io/badge/version-rokka--v1.0.5-blue.svg?style=for-the-badge&logo=semver)](https://github.com/aarkamio/Aarkam.Rokka)
[![Docker Image](https://img.shields.io/badge/docker-aarkam%2Faarkam.rokka%3Av1.0.5-2496ED.svg?style=for-the-badge&logo=docker)](https://hub.docker.com/r/aarkam/aarkam.rokka)
[![Abodi Agent](https://img.shields.io/badge/Abodi-v1.0.5-008080.svg?style=for-the-badge)](https://github.com/aarkamio/Aarkam.Abodi)
[![Kdouja Engine](https://img.shields.io/badge/Kdouja-v1.0.7-purple.svg?style=for-the-badge)](https://github.com/aarkamio/Aarkam.Kdouja)
[![Platform](https://img.shields.io/badge/Platform-Linux%20x64%20%7C%20Windows%20x64-333333.svg?style=for-the-badge&logo=linux)](https://github.com/aarkamio/Aarkam.Rokka)
[![Air-Gapped](https://img.shields.io/badge/Network-100%25%20Air--Gapped-darkgreen.svg?style=for-the-badge)](https://github.com/aarkamio/Aarkam.Rokka)

**Aarkam Rokka (`v1.0.5`)** is the sovereign distributed storage control plane and S3/Key-Value data gateway of the **Aarkam Storage Fabric**. Engineered for 100% air-gapped enterprise and sovereign environments, Rokka consists of two self-contained services:

1. **`Aarkam.Rokka` (`rokka-coordinator`)** — Cluster control plane, Raft consensus quorum, node registry, placement coordinator, and operator authentication (`:57774` HTTPS / `:7774` HTTP/2).
2. **`Aarkam.Rokka.Gateway` (`rokka-gateway`)** — High-throughput S3-compatible REST and Key-Value data gateway with SIMD erasure coding (`4+2`, `8+3`, `8+4`, `16+4`) (`:57772` HTTPS / `:7772` HTTP).

> **v1.0.5 Documentation:** [Installation Guide](./V-1.0.5/INSTALLATION_GUIDE.md) · [Docker Deployment Guide](./DOCKER_README.md) · [v1.0.5 Release Notes](./V-1.0.5/RELEASE_NOTES.md) · [Checksums](./V-1.0.5/SHA256SUMS.txt)

---

## Ecosystem Compatibility (`v1.0.5`)

| Component | Version | Service / Container | Default Ports |
| :--- | :---: | :--- | :---: |
| **Aarkam Rokka Coordinator** | **`v1.0.5`** | `Aarkam.Rokka` / `aarkam/aarkam.rokka:v1.0.5` | `57774`, `7774` |
| **Aarkam Rokka Gateway** | **`v1.0.5`** | `Aarkam.Rokka.Gateway` / `aarkam/aarkam.rokka:v1.0.5` | `57772`, `7772` |
| **Aarkam Abodi Node Agent** | **`v1.0.5`** | `Aarkam.Abodi` / `aarkam/aarkam.abodi:v1.0.5` | `57775`, `57776`, `7775`, `7776` |
| **Aarkam Kdouja Engine** | **`v1.0.7`** | `KdoujaServer` / `aarkam/aarkam.kdouja:v1.0.7` | `57777`, `7777` |
| **Aarkam AM CLI** | **`v1.0.5`** | `am` / `aarkam/aarkam.am:v1.0.5` | — |

---

## Quick Start

### Linux x64
```bash
sha256sum -c SHA256SUMS.txt
unzip rokka-v1.0.5-linux-x64.zip -d rokka-install
cd rokka-install && chmod +x install-rokka.sh
sudo ./install-rokka.sh --ca-pfx /secure/ca.pfx --tls-pfx /secure/rokka-server-tls.pfx
```

### Windows Server x64
```powershell
Expand-Archive -Path .\rokka-v1.0.5-win-x64.zip -DestinationPath .\rokka-install
cd .\rokka-install
.\install-rokka.ps1 -CaPfxPath "C:\Secure\ca.pfx" -TlsPfxPath "C:\Secure\rokka-server-tls.pfx"
```

### Docker
```bash
docker pull aarkam/aarkam.rokka:v1.0.5
# See DOCKER_README.md and docker-compose.yml for full container deployment
```

---

## Cluster Activation & Verification

```bash
# 1. Print canonical cluster hardware fingerprint from the compiled binary
rokka-coordinator --fingerprint

# 2. Configure AM CLI and activate offline using your AarkamCP bundle
am config set --endpoint "https://rokka-coordinator.aarkam:57774"
am license inspect --bundle ./cluster.arkbundle
am license apply --bundle ./cluster.arkbundle
am auth login --username <operator-username>
am cluster status
```

---

## Release Archives (`V-1.0.5`)

- **Unified Linux x64:** `V-1.0.5/rokka-v1.0.5-linux-x64.zip` + `V-1.0.5/install-rokka.sh`
- **Unified Windows x64:** `V-1.0.5/rokka-v1.0.5-win-x64.zip` + `V-1.0.5/install-rokka.ps1`
- **Component Bundles:** `rokka-coordinator-v1.0.5-*.zip` and `rokka-gateway-v1.0.5-*.zip`
- **Integrity Manifest:** `V-1.0.5/SHA256SUMS.txt`
- **License:** See [`LICENSE`](./LICENSE)
