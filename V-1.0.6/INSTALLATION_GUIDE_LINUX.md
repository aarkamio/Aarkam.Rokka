# Aarkam Rokka (`v1.0.6-GA`) — Linux Production Installation Guide

This guide provides a complete, step-by-step reference for installing, securing, activating, and operating **Aarkam Rokka Sovereign Storage Engine (`v1.0.6-GA`)** on **Linux** (**Ubuntu 22.04 / 24.04 LTS**, **Debian 12+**, **RHEL / Rocky / AlmaLinux 9+**).

> **Other Platforms:**
> - **Windows Server 2022 / 2025:** [INSTALLATION_GUIDE_WINDOWS.md](INSTALLATION_GUIDE_WINDOWS.md)
> - **Docker & Docker Compose:** [INSTALLATION_GUIDE_CONTAINERS.md](INSTALLATION_GUIDE_CONTAINERS.md)
> - **Overview & Platform Matrix:** [INSTALLATION_GUIDE.md](INSTALLATION_GUIDE.md)

---

## 1. Architecture & Components Installed

A standard Linux installation deploys **both** sovereign daemons as hardened `systemd` services running under a dedicated unprivileged system account (`rokka:rokka`):

| Systemd Unit | Binary | Default Ports | Role |
| :--- | :--- | :---: | :--- |
| **`Aarkam.Rokka.service`** | `/opt/aarkam/rokka/bin/rokka-coordinator` | **57774** (HTTPS/mTLS)<br>**7774** (Internal gRPC / HTTP/2) | Control Plane: Raft MON Quorum, HRW Placement, Node Enrollment CA, Operator Auth, Metadata LSM Store |
| **`Aarkam.Rokka.Gateway.service`** | `/opt/aarkam/rokka/bin/rokka-gateway` | **57772** (HTTPS S3/KV)<br>**7772** (HTTP S3/KV) | Data Plane: S3-Compatible REST & Key-Value Gateway, AES-256-GCM Envelope Encryption, Ahmodi Cauchy Reed-Solomon EC |

`Aarkam.Rokka.Gateway.service` declares `After=Aarkam.Rokka.service` and `Requires=Aarkam.Rokka.service` so the Coordinator always initializes first.

---

## 2. Ecosystem Version Compatibility Matrix

| Component | Required Version | Notes |
| :--- | :---: | :--- |
| **Aarkam Rokka (`Aarkam.Rokka` & `Aarkam.Rokka.Gateway`)** | **`v1.0.6-GA`** | Self-contained single-file .NET 10.0 native binaries (`linux-x64` / `linux-arm64`) |
| **Aarkam Abodi Node Agent (`Aarkam.Abodi`)** | **`>= v1.0.5`** | Storage node daemon (`:57775` / `:57776` mTLS) |
| **Aarkam Kdouja SAT Engine** | **`v1.0.7`** | Embedded LSM metadata & catalog storage engine |
| **Aarkam Ahmodi Cauchy EC** | **`v1.0.1`** | SIMD Reed-Solomon erasure coding (`4+2`, `8+3`, `8+4`, `16+4`) |
| **Aarkam AM Fleet CLI (`am`)** | **`>= v1.0.5`** | Operator CLI for licensing, auth, and cluster management |

---

## 3. Prerequisites & Hardware Baseline

### Operating System & Privileges
- **Supported Distributions:** Ubuntu 22.04 / 24.04 LTS, Debian 12+, RHEL 9+, Rocky Linux 9+, AlmaLinux 9+ (64-bit `x86_64` or `arm64`, `systemd` init).
- **Privileges:** Run `install-rokka.sh` as `root` (via `sudo`).
- **Time Synchronization:** `chronyd` or `systemd-timesyncd` must be active. Raft quorum and mTLS certificates require synchronized clocks (skew < 5 seconds).
- **Dependencies:** `curl`, `ca-certificates`, `openssl`, `unzip`, `libicu`, `libssl3`, `sqlite3`, `iproute2` (automatically installed by `install-rokka.sh` unless `--offline` is passed).

### Hardware Recommendations

| Resource | Evaluation / Lab | Production Minimum | Production Recommended |
| :--- | :---: | :---: | :---: |
| **CPU** | 2 vCPU (`x86_64` / `arm64`) | 4 Cores (AVX2 / NEON) | 8+ Cores (AVX2/AVX-512) |
| **RAM** | 4 GB | 8 GB | 16–32 GB |
| **Metadata Disk (`/var/lib/aarkam/rokka`)** | 10 GB free | 50 GB NVMe/SSD (`ext4`/`xfs`) | 100+ GB Enterprise NVMe (RAID-1) |
| **Network** | 1 Gbps | 10 Gbps | 25/100 Gbps (RDMA optional) |

### Required Network Ports (Inbound on Coordinator/Gateway Host)

| Port | Protocol | Direction | Purpose |
| :---: | :---: | :---: | :--- |
| **`57774`** | TCP (HTTPS / mTLS) | Inbound | Coordinator control plane, `am` CLI, `Aarkam.Abodi` heartbeats & enrollment |
| **`7774`** | TCP (HTTP/2 gRPC) | Internal / Loopback | Local Gateway → Coordinator gRPC & `/health` liveness probe |
| **`57772`** | TCP (HTTPS) | Inbound | S3-compatible REST API & Key-Value data plane |
| **`7772`** | TCP (HTTP) | Internal / VPC | Internal S3 REST API & `/health` liveness probe |

---

## 4. Linux FHS Directory Architecture

Rokka follows the Linux Filesystem Hierarchy Standard (FHS) strictly:

```text
/opt/aarkam/rokka/                            # Immutable Binaries (0755, safe to replace on upgrade)
└── bin/
    ├── rokka-coordinator                     # Symlinked to /usr/local/bin/rokka-coordinator
    └── rokka-gateway                         # Symlinked to /usr/local/bin/rokka-gateway

/etc/aarkam/rokka/                            # Machine Configuration & Restricted Env Vault (0750)
├── coordinator.settings.json                 # Coordinator runtime config (0640, zero plaintext secrets)
├── gateway.settings.json                     # Gateway runtime config (0640, zero plaintext secrets)
└── rokka.env                                 # Systemd EnvironmentFile (0600, rokka:rokka)

/var/lib/aarkam/rokka/                        # Persistent Cluster State (0750, Backup/DR target)
├── security/                                 # Restricted PKI Vault (0700, rokka:rokka)
│   ├── ca.pfx                                # Cluster Root CA private bundle (0600)
│   ├── ca.crt                                # Cluster Root CA public certificate (PEM — safe to distribute)
│   ├── rokka-server-tls.pfx                  # Server TLS certificate for Coordinator & Gateway (0600)
│   └── cluster.code                          # Immutable cluster identifier (generated once)
├── metadata/                                 # Coordinator Kdouja LSM store (0750)
│   ├── kdouja.license                        # Commercial Kdouja SAT license (.arklic)
│   ├── ca.pfx                                # Synced Root CA copy (0600)
│   ├── manifest/
│   ├── pages/
│   └── wal/                                  # Encrypted Write-Ahead Log
└── catalog/                                  # Gateway S3 catalog (Kdouja LSM, 0750)
    ├── kdouja.license                        # Commercial Kdouja SAT license (.arklic)
    └── ...

/var/log/aarkam/rokka/                        # Serilog hourly-rolling structured logs (0750)
```

### Automatic Legacy Migration
If upgrading from an older installation under `/var/lib/rokka` or `/etc/rokka`, `install-rokka.sh` automatically copies missing state files (`security`, `metadata`, `catalog`, `rokka.env`) into `/var/lib/aarkam/rokka` and `/etc/aarkam/rokka` without overwriting existing destination files.

---

## 5. Step-by-Step Installation

### Step 5.1 — Download & Verify Release Artifacts
1. Copy the release archive (`rokka-v1.0.6-linux-x64.zip` or `rokka-v1.0.6-linux-arm64.zip`), `install-rokka.sh`, and `SHA256SUMS.txt` into a staging directory (e.g., `/tmp/rokka-install/`).
2. Verify the SHA-256 checksum:
   ```bash
   sha256sum rokka-v1.0.6-linux-x64.zip
   grep "linux-x64" SHA256SUMS.txt
   ```
3. Ensure the installer is executable:
   ```bash
   chmod +x ./install-rokka.sh
   ```

### Step 5.2 — Run Pre-Flight Check (Optional)
```bash
sudo ./install-rokka.sh --check-only
```

### Step 5.3 — Run the Automated Production Installer
```bash
sudo ./install-rokka.sh
```
For completely air-gapped environments (no `apt` / `dnf` network access):
```bash
sudo ./install-rokka.sh --offline --source ./rokka-v1.0.6-linux-x64.zip
```

#### What the Installer Does Under the Hood (Step by Step)
1. **System & Resource Validation:** Detects OS distribution, architecture (`x86_64`/`arm64`), `systemd`, RAM, disk space on `/var/lib/aarkam/rokka`, and computes the hardware footprint.
2. **Service Account & Directory Hierarchy:** Creates system user/group `rokka:rokka` (`/usr/sbin/nologin`) and provisions `/opt/aarkam/rokka`, `/etc/aarkam/rokka`, `/var/lib/aarkam/rokka`, and `/var/log/aarkam/rokka` with strict POSIX permissions (`0700` on `security/`).
3. **Graceful Stop & Legacy Migration:** Stops any active `Aarkam.Rokka` / `Aarkam.Rokka.Gateway` (or legacy `rokka-coordinator` / `rokka-gateway`) units and migrates any legacy state from `/var/lib/rokka` non-destructively.
4. **Binary Deployment:** Installs `rokka-coordinator` and `rokka-gateway` into `/opt/aarkam/rokka/bin/` (`0755`) and symlinks them into `/usr/local/bin/`. Keeps `/opt/aarkam/rokka/bin/` strictly binaries-only.
5. **Decoupled Configuration Generation:** Writes `/etc/aarkam/rokka/coordinator.settings.json` and `/etc/aarkam/rokka/gateway.settings.json` (including `SerilogConfig:LogDirectory: "/var/log/aarkam/rokka"`) with **zero plaintext secrets**.
6. **Compiled Security Bootstrap (`rokka-coordinator --init-security`):** Delegates all key generation, PKI creation (`ca.pfx`, `ca.crt`, `rokka-server-tls.pfx`), immutable `ClusterCode` generation, and `/etc/aarkam/rokka/rokka.env` (`0600`) writing strictly to the compiled `rokka-coordinator` binary. **Zero cryptographic logic runs in Bash.**
7. **Local OS Root CA Trust:** Automatically installs the **public** `/var/lib/aarkam/rokka/security/ca.crt` into:
   - Debian/Ubuntu: `/usr/local/share/ca-certificates/aarkam-rokka-ca.crt` + `update-ca-certificates`
   - RHEL/Rocky/Alma/Fedora: `/etc/pki/ca-trust/source/anchors/aarkam-rokka-ca.crt` + `update-ca-trust extract`
8. **Kernel & Network Tuning:** Applies `/etc/sysctl.d/99-aarkam-rokka.conf` (`fs.file-max`, `fs.aio-max-nr`, `vm.swappiness=1`, `net.core.somaxconn`, TCP buffer tuning).
9. **Local `/etc/hosts` Provisioning:** Appends `127.0.0.1 rokka-coordinator.aarkam rokka-gateway.aarkam` to `/etc/hosts` if unresolved via DNS.
10. **Firewall Configuration:** Opens TCP `7774`, `57774`, `7772`, `57772` via `ufw` or `firewalld` if active.
11. **Systemd Unit Registration & Startup:** Installs hardened `Aarkam.Rokka.service` and `Aarkam.Rokka.Gateway.service` with `EnvironmentFile=/etc/aarkam/rokka/rokka.env`, `LimitNOFILE=1048576`, `Restart=always`, starts both units, and probes `/health`.

---

## 6. Installer Flags Reference

| Flag | Default | Description |
| :--- | :--- | :--- |
| `--rokka-url <url>` | `https://rokka-coordinator.aarkam:57774` | Coordinator HTTPS endpoint |
| `--gateway-url <url>` | `https://rokka-gateway.aarkam:57772` | Gateway HTTPS endpoint |
| `--trust-domain <domain>` | `aarkam.cluster` | Zero-Trust SPIFFE trust domain |
| `--coordinator-port <port>` | `7774` | Coordinator internal gRPC & `/health` port |
| `--coordinator-https-port <port>` | `57774` | Coordinator HTTPS / mTLS control plane port |
| `--gateway-port <port>` | `7772` | Gateway HTTP REST & `/health` port |
| `--gateway-https-port <port>` | `57772` | Gateway HTTPS REST port |
| `--storage-policy <policy>` | `4+2` | Default Ahmodi Cauchy RS policy (`4+2`, `8+3`, `8+4`, `16+4`) |
| `--source <path>` | *(Auto-detected)* | Path to release `.zip` archive or extracted binary folder |
| `--reset-metadata` | `false` | Clears `metadata` and `catalog` directories before starting (fresh reinstall only) |
| `--offline` | `false` | Skips `apt` / `dnf` package installation for air-gapped hosts |
| `--skip-sysctl` | `false` | Skips kernel `sysctl` tuning |
| `--skip-firewall` | `false` | Skips `ufw` / `firewalld` rule creation |
| `--skip-start` | `false` | Registers `systemd` units without starting them immediately |
| `--run-as-root` | `false` | Runs services as `root` instead of `rokka` (not recommended unless required) |
| `--check-only` | `false` | Runs pre-flight checks and prints footprint without modifying the system |

---

## 7. Security Model & How Linux Environment Variables Work

Unlike Windows (which uses the system Registry), Linux `systemd` loads runtime secrets directly from an ACL-protected environment file:

```ini
# Inside /etc/systemd/system/Aarkam.Rokka.service
EnvironmentFile=/etc/aarkam/rokka/rokka.env
```

- `/etc/aarkam/rokka/rokka.env` is owned by `rokka:rokka` with mode **`0600`** (unreadable by other local users).
- It is populated **exclusively** by the compiled `rokka-coordinator --init-security` binary and contains:
  - `ROKKA_CLUSTER_CODE` & `CLUSTER_CODE` (immutable, generated once)
  - `ROKKA_MASTER_KEY`, `ROKKA_WAL_ENCRYPTION_KEY`, `ROKKA_CLUSTER_CA_PASSWORD`, `ROKKA_CLUSTER_SECRET`
  - `ROKKA_ACCESS_KEY_ID`, `ROKKA_SECRET_ACCESS_KEY`
  - `Kestrel__Certificates__Default__Path` & `Kestrel__Certificates__Default__Password`
- Interactive shells (`bash`) do **not** contain these secrets; only `/etc/profile.d/rokka.sh` exports non-secret `PATH`, `ROKKA_COORDINATOR_URL`, and `ROKKA_GATEWAY_URL`.

> **Important:** Back up the recovery keys printed by `--init-security` in your enterprise secret vault immediately after initial bootstrap.

---

## 8. Licensing & Sovereign Genesis Activation

### 8.1 — Embedded Kdouja Engine License (`.arklic`)
Place your commercial `.arklic` file as `kdouja.license` in both Kdouja directories and set ownership to `rokka:rokka`:

```bash
sudo cp ./ARK-SOV-SAT-KDOUJA-ENTERPRISE-*.arklic /var/lib/aarkam/rokka/metadata/kdouja.license
sudo cp ./ARK-SOV-SAT-KDOUJA-ENTERPRISE-*.arklic /var/lib/aarkam/rokka/catalog/kdouja.license
sudo chown rokka:rokka /var/lib/aarkam/rokka/metadata/kdouja.license /var/lib/aarkam/rokka/catalog/kdouja.license
sudo chmod 0600 /var/lib/aarkam/rokka/metadata/kdouja.license /var/lib/aarkam/rokka/catalog/kdouja.license
sudo systemctl restart Aarkam.Rokka Aarkam.Rokka.Gateway
```

### 8.2 — Cluster Genesis Bundle Activation (`.arkbundle`) via AM CLI
1. Query hardware fingerprint and immutable `ClusterCode`:
   ```bash
   rokka-coordinator --fingerprint
   ```
2. Register the `ARK-FP-...` fingerprint and `ClusterCode` in **AarkamCP** (`https://aarkam.io/Administration/CurrentSubscription`) and download your signed `.arkbundle`.
3. Apply the bundle offline via **AM CLI**:
   ```bash
   am config set --endpoint "https://rokka-coordinator.aarkam:57774"
   am license inspect --bundle ./cluster-genesis.arkbundle
   am license apply --bundle ./cluster-genesis.arkbundle
   am auth login --username "<operator-username>"
   am cluster status
   ```

---

## 9. Connecting Remote `Aarkam.Abodi` Nodes & Operator Workstations

1. **DNS / `/etc/hosts`:** Map `rokka-coordinator.aarkam` and `rokka-gateway.aarkam` to this server's LAN IP in internal DNS or `/etc/hosts` on every remote node:
   ```text
   10.20.30.10  rokka-coordinator.aarkam rokka-gateway.aarkam
   ```
2. **Distribute & Trust Public Root CA (`ca.crt`):** Copy **only** `/var/lib/aarkam/rokka/security/ca.crt` (never `ca.pfx`) to remote machines:
   - **Ubuntu/Debian:**
     ```bash
     sudo cp ./ca.crt /usr/local/share/ca-certificates/aarkam-rokka-ca.crt
     sudo update-ca-certificates
     ```
   - **RHEL/Rocky/AlmaLinux:**
     ```bash
     sudo cp ./ca.crt /etc/pki/ca-trust/source/anchors/aarkam-rokka-ca.crt
     sudo update-ca-trust extract
     ```
   - **Windows Workstation:**
     ```powershell
     Import-Certificate -FilePath ".\ca.crt" -CertStoreLocation "Cert:\LocalMachine\Root"
     ```

---

## 10. Operations, Logs, Upgrades & Backup

### Service Management & Health Probes
```bash
sudo systemctl status Aarkam.Rokka Aarkam.Rokka.Gateway
sudo systemctl restart Aarkam.Rokka Aarkam.Rokka.Gateway
curl -s http://127.0.0.1:7774/health
curl -s http://127.0.0.1:7772/health
```

### Viewing Logs
- **Systemd Journal:**
  ```bash
  sudo journalctl -u Aarkam.Rokka -u Aarkam.Rokka.Gateway -f --no-pager
  ```
- **Serilog Structured Log Files:**
  ```bash
  ls -lt /var/log/aarkam/rokka/
  tail -f /var/log/aarkam/rokka/$(ls -t /var/log/aarkam/rokka/ | head -n1)
  ```

### Upgrading & Backup
- **Upgrade:** Download the new release archive and run `sudo ./install-rokka.sh --source ./rokka-vX.Y.Z-linux-x64.zip`. Binaries in `/opt/aarkam/rokka/bin/` are replaced while `/etc/aarkam/rokka/` and `/var/lib/aarkam/rokka/` are preserved.
- **Backup:**
  ```bash
  sudo systemctl stop Aarkam.Rokka.Gateway Aarkam.Rokka
  sudo tar -czf /backup/rokka-state-$(date +%Y%m%d-%H%M).tar.gz /etc/aarkam/rokka /var/lib/aarkam/rokka
  sudo systemctl start Aarkam.Rokka Aarkam.Rokka.Gateway
  ```

### Clean Uninstall
```bash
sudo systemctl stop Aarkam.Rokka.Gateway Aarkam.Rokka || true
sudo systemctl disable Aarkam.Rokka.Gateway Aarkam.Rokka || true
sudo rm -f /etc/systemd/system/Aarkam.Rokka.service /etc/systemd/system/Aarkam.Rokka.Gateway.service
sudo systemctl daemon-reload
sudo rm -rf /opt/aarkam/rokka /usr/local/bin/rokka-coordinator /usr/local/bin/rokka-gateway /etc/profile.d/rokka.sh
# Optional: remove all data, configs, logs, and certificates (IRREVERSIBLE)
# sudo rm -rf /etc/aarkam/rokka /var/lib/aarkam/rokka /var/log/aarkam/rokka
```

---

## 11. Troubleshooting Runbook

| Symptom | Root Cause | Resolution |
| :--- | :--- | :--- |
| **`LicenseViolationException` in `journalctl`** | `kdouja.license` is missing from `/var/lib/aarkam/rokka/metadata/` or `catalog/`. | Copy your `.arklic` to both paths, `chown rokka:rokka`, `chmod 0600`, and restart services. |
| **`TLS_CERTIFICATE_ERROR` from `am auth login`** | Public `ca.crt` not registered in OS trust store. | Copy `/var/lib/aarkam/rokka/security/ca.crt` to `/usr/local/share/ca-certificates/aarkam-rokka-ca.crt` and run `sudo update-ca-certificates` (or `update-ca-trust extract` on RHEL). |
| **Permission denied on `ca.pfx` or `rokka.env`** | Ownership mismatch after manual copy as `root`. | Run `sudo chown -R rokka:rokka /etc/aarkam/rokka /var/lib/aarkam/rokka /var/log/aarkam/rokka`. |
| **Abodi storage nodes go `Offline` after 30s** | `rokka-coordinator.aarkam` does not resolve on the Abodi node. | Add DNS A-record or `/etc/hosts` entry mapping `rokka-coordinator.aarkam` to the Coordinator LAN IP. |
