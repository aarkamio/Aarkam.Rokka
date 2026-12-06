# Aarkam Rokka (`v1.0.6-GA`) — Installation Guide

**Aarkam Rokka** is the sovereign distributed storage control plane (`Aarkam.Rokka`) and high-throughput S3 / Key-Value data gateway (`Aarkam.Rokka.Gateway`). Choose the dedicated installation guide for your target platform:

| Platform | Target Environments | Dedicated Guide |
| :--- | :--- | :--- |
| **Windows Server** | Windows Server 2022 / 2025, Windows 10/11 x64 (`install-rokka.ps1`) | **[Windows Server Installation Guide](INSTALLATION_GUIDE_WINDOWS.md)** |
| **Linux (Bare-Metal / VM)** | Ubuntu 22.04/24.04 LTS, Debian 12+, RHEL / Rocky / AlmaLinux 9+ (`install-rokka.sh`) | **[Linux Production Installation Guide](INSTALLATION_GUIDE_LINUX.md)** |
| **Containers** | Docker Engine 24+, Docker Compose v2, Air-Gapped Container Hosts | **[Containers Installation Guide](INSTALLATION_GUIDE_CONTAINERS.md)** |
| **Multi-Language Clients** | Java, Go, Rust, Python, Node.js, AWS CLI, MinIO `mc` (S3 / REST KV / gRPC) | **[Multi-Language Client & Protocol Guide](CLIENT_INTEGRATION_GUIDE.md)** |

---

## Core Architecture & Port Topology

| Service | Binary / Unit | Default Ports | Purpose |
| :--- | :--- | :---: | :--- |
| **`Aarkam.Rokka`** | `rokka-coordinator` | **57774** (HTTPS/mTLS)<br>**7774** (HTTP/2 gRPC & `/health`) | Raft MON Quorum, HRW Placement, Node Enrollment CA, Operator Auth, Metadata LSM Store |
| **`Aarkam.Rokka.Gateway`** | `rokka-gateway` | **57772** (HTTPS)<br>**7772** (HTTP & `/health`) | S3-Compatible REST & Key-Value Data Plane, AES-256-GCM Envelope Encryption, Ahmodi Cauchy RS |

---

## Ecosystem Compatibility Matrix (`v1.0.6-GA`)

| Component | Version |
| :--- | :---: |
| **Aarkam Rokka (`Aarkam.Rokka` & `Aarkam.Rokka.Gateway`)** | **`v1.0.6-GA`** |
| **Aarkam Abodi Node Agent (`Aarkam.Abodi`)** | **`>= v1.0.5`** |
| **Aarkam Kdouja SAT Engine** | **`v1.0.7`** |
| **Aarkam Ahmodi Cauchy EC** | **`v1.0.1`** |
| **Aarkam AM Fleet CLI (`am`)** | **`>= v1.0.5`** |

---

## Security Architecture Highlights (All Platforms)

- **Zero-Secret Installers:** Shell scripts (`install-rokka.ps1`, `install-rokka.sh`) never generate cryptographic keys, never create certificates, and never accept sensitive PKI/key parameters.
- **Compiled Security Bootstrap:** All key generation, PKI creation (`ca.pfx`, `ca.crt`, `rokka-server-tls.pfx`), and **immutable `ClusterCode`** generation execute strictly inside the compiled `rokka-coordinator --init-security` binary.
- **Automatic Local Trust:** The installers automatically register the **public** `ca.crt` certificate (never private keys) in the local OS trust store so `am auth login` and local clients work immediately without insecure TLS flags.
- **Immutable Code vs. Mutable State:** Binaries live in `C:\Program Files\Aarkam\Rokka\bin\` (Windows) or `/opt/aarkam/rokka/bin/` (Linux), while all configs, security vaults, Kdouja metadata/catalogs, and Serilog logs live cleanly in `C:\ProgramData\Aarkam\Rokka\` (Windows) or `/etc/aarkam/rokka`, `/var/lib/aarkam/rokka`, `/var/log/aarkam/rokka` (Linux).
