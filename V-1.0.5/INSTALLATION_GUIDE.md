# Aarkam Rokka Installation & Deployment Guide (`V-1.0.5`)

This guide walks you step-by-step through installing, configuring, activating, and upgrading **Aarkam Rokka `v1.0.5`** (`Aarkam.Rokka` Coordinator and `Aarkam.Rokka.Gateway`) on **Linux (`x86_64`)**, **Windows Server (`x64`)**, and **Docker**.

All release archives are **self-contained `.NET 10` bundles** requiring zero host `.NET` runtime downloads and zero internet egress.

---

## 1. Prerequisites & Network Ports

### System Requirements
- **Architecture:** 64-bit `x86_64` / `amd64`
- **OS:** Ubuntu 22.04/24.04 LTS, Debian 12+, RHEL/Rocky/AlmaLinux 9+, or Windows Server 2022/2025
- **Memory:** Minimum 4 GB RAM (16 GB+ recommended for production)
- **Pre-Provisioned Security Artifacts:** Your organization's PKI bundles (`ca.pfx` and `rokka-server-tls.pfx`) and runtime environment secrets managed via your enterprise secret manager

### Network Ports

| Service | Port | Protocol | Purpose |
| :--- | :---: | :--- | :--- |
| **`Aarkam.Rokka`** | **`57774`** | HTTPS / mTLS | Control plane, Raft quorum, node enrollment & operator auth |
| **`Aarkam.Rokka`** | **`7774`** | HTTP/2 | Internal gRPC & liveness probe (`/health`) |
| **`Aarkam.Rokka.Gateway`** | **`57772`** | HTTPS | S3-compatible REST API & Key-Value data plane |
| **`Aarkam.Rokka.Gateway`** | **`7772`** | HTTP | Internal VPC S3 REST API & liveness probe (`/health`) |

> **Security Architecture:** The Rokka installers (`install-rokka.sh` and `install-rokka.ps1`) are pure deployment scripts. They never generate cryptographic keys, Root CAs, TLS certificates, or default passphrases. Pre-provisioned certificates can be staged with `--ca-pfx` / `--tls-pfx` (Linux) or `-CaPfxPath` / `-TlsPfxPath` (Windows), and runtime secrets are supplied through your environment file or secret manager.

---

## 2. Linux Installation (`install-rokka.sh`)

### Step 1: Verify & Extract the Release Archive
```bash
sha256sum -c SHA256SUMS.txt
unzip rokka-v1.0.5-linux-x64.zip -d rokka-install
cd rokka-install
chmod +x install-rokka.sh
```

### Step 2: Run the Installer
```bash
# Deploy both Coordinator and Gateway (default role: All)
sudo ./install-rokka.sh \
  --cluster-code "ARK-PROD-0001" \
  --ca-pfx "/secure/ca.pfx" \
  --tls-pfx "/secure/rokka-server-tls.pfx"

# Optional: Deploy Coordinator only or Gateway only
sudo ./install-rokka.sh --role Coordinator --ca-pfx "/secure/ca.pfx" --tls-pfx "/secure/rokka-server-tls.pfx"
sudo ./install-rokka.sh --role Gateway --rokka-url "https://rokka-coordinator.aarkam:57774" --tls-pfx "/secure/rokka-server-tls.pfx"
```

### Step 3: Supply Runtime Environment Variables & Start Services
Populate your operator-managed runtime secrets in `/etc/rokka/rokka.env` (file permissions `0600`, owned by `rokka:rokka`), then start and verify the services:

```bash
sudo systemctl start Aarkam.Rokka Aarkam.Rokka.Gateway
sudo systemctl status Aarkam.Rokka Aarkam.Rokka.Gateway

# Verify local health endpoints
curl -s http://127.0.0.1:7774/health
curl -s http://127.0.0.1:7772/health
```

### Linux Installer Options (`install-rokka.sh`)

| Option | Default | Description |
| :--- | :--- | :--- |
| `--cluster-code <id>` | Auto-assigned `XXXX-XXXX-XXXXX` | Unique cluster identifier |
| `--role <mode>` | `All` | Deployment role: `All`, `Coordinator`, or `Gateway` |
| `--rokka-url <url>` | `https://rokka-coordinator.aarkam:57774` | Coordinator public endpoint |
| `--gateway-url <url>` | `https://rokka-gateway.aarkam:57772` | Gateway public endpoint |
| `--ca-pfx <path>` | *(none)* | Copies pre-provisioned `ca.pfx` into `/var/lib/rokka/security` |
| `--tls-pfx <path>` | *(none)* | Copies pre-provisioned `rokka-server-tls.pfx` into `/var/lib/rokka/security` |
| `--storage-policy <p>` | `4+2` | Default erasure coding profile (`4+2`, `8+3`, `8+4`, `16+4`) |
| `--install-dir <path>` | `/opt/aarkam/rokka` | Installation directory |
| `--data-dir <path>` | `/var/lib/rokka` | Metadata, catalog, and security directory root |
| `--source <path>` | Current directory | Path to binaries directory or `rokka-v1.0.5-linux-x64.zip` |
| `--skip-firewall` | Off | Skip UFW / firewalld port configuration |
| `--skip-hosts-entry` | Off | Skip automatic local `/etc/hosts` entry for `.aarkam` hostnames |
| `--skip-start` | Off | Register systemd units without starting immediately |
| `--offline` | Off | Air-gapped mode (skips online package manager calls) |
| `--check-only` | Off | Run pre-flight hardware and compatibility checks only |

---

## 3. Windows Server Installation (`install-rokka.ps1`)

### Step 1: Verify & Extract the Release Archive
Open **PowerShell as Administrator**:
```powershell
Get-FileHash .\rokka-v1.0.5-win-x64.zip -Algorithm SHA256
Expand-Archive -Path .\rokka-v1.0.5-win-x64.zip -DestinationPath .\rokka-install
cd .\rokka-install
```

### Step 2: Run the Installer
```powershell
# Deploy both Aarkam.Rokka and Aarkam.Rokka.Gateway Windows Services
.\install-rokka.ps1 `
  -ClusterCode "ARK-PROD-0001" `
  -CaPfxPath "C:\Secure\ca.pfx" `
  -TlsPfxPath "C:\Secure\rokka-server-tls.pfx"

# Optional: Coordinator-only or Gateway-only deployment
.\install-rokka.ps1 -Role Coordinator -CaPfxPath "C:\Secure\ca.pfx" -TlsPfxPath "C:\Secure\rokka-server-tls.pfx"
.\install-rokka.ps1 -Role Gateway -RokkaUrl "https://rokka-coordinator.aarkam:57774" -TlsPfxPath "C:\Secure\rokka-server-tls.pfx"
```

### Step 3: Supply Runtime Environment Variables & Start Services
Configure your operator-managed runtime environment variables (`ROKKA_MASTER_KEY`, `ROKKA_WAL_ENCRYPTION_KEY`, `ROKKA_CLUSTER_CA_PASSWORD`, `ROKKA_CLUSTER_SECRET`, `Kestrel__Certificates__Default__Password`) at Machine scope via your secret management workflow, then start and verify the services:

```powershell
Start-Service -Name "Aarkam.Rokka", "Aarkam.Rokka.Gateway"
Get-Service -Name "Aarkam.Rokka", "Aarkam.Rokka.Gateway"

# Verify local health endpoints
Invoke-RestMethod http://127.0.0.1:7774/health
Invoke-RestMethod http://127.0.0.1:7772/health
```

### Windows Installer Parameters (`install-rokka.ps1`)

| Parameter | Default | Description |
| :--- | :--- | :--- |
| `-ClusterCode` | Auto-assigned `XXXX-XXXX-XXXXX` | Unique cluster identifier |
| `-Role` | `All` | Deployment role: `All`, `Coordinator`, or `Gateway` |
| `-RokkaUrl` | `https://rokka-coordinator.aarkam:57774` | Coordinator public endpoint |
| `-GatewayUrl` | `https://rokka-gateway.aarkam:57772` | Gateway public endpoint |
| `-CaPfxPath` | *(none)* | Copies pre-provisioned `ca.pfx` into security directory |
| `-TlsPfxPath` | *(none)* | Copies pre-provisioned `rokka-server-tls.pfx` into security directory |
| `-DefaultStoragePolicy` | `4+2` | Erasure coding profile (`4+2`, `8+3`, `8+4`, `16+4`) |
| `-InstallDir` | `C:\Program Files\Aarkam\Rokka` | Installation directory |
| `-DataDir` | `C:\ProgramData\Rokka` | Metadata, catalog, and security root |
| `-SourcePath` | Script directory | Path to extracted binaries or `rokka-v1.0.5-win-x64.zip` |
| `-SkipFirewall` | Off | Skip Windows Defender Firewall rules |
| `-SkipHostsEntry` | Off | Skip automatic local hosts file entry |
| `-SkipStartServices` | Off | Register Windows Services without starting them |
| `-CheckOnly` | Off | Run pre-flight checks without modifying the system |

---

## 4. Offline Cluster Activation (AarkamCP + AM CLI)

1. Retrieve the cluster hardware fingerprint from the compiled binary:
   ```bash
   # Linux
   /opt/aarkam/rokka/bin/rokka-coordinator --fingerprint

   # Windows
   & "C:\Program Files\Aarkam\Rokka\bin\rokka-coordinator.exe" --fingerprint
   ```
2. Sign in to **AarkamCP** (`https://aarkam.io/Administration/CurrentSubscription`), register the fingerprint and cluster code, configure operators, and download your `.arkbundle` file.
3. Activate offline using **AM CLI `v1.0.5`**:
   ```bash
   am config set --endpoint "https://rokka-coordinator.aarkam:57774"
   am license inspect --bundle ./cluster.arkbundle
   am license apply --bundle ./cluster.arkbundle
   am auth login --username <operator-username>
   am cluster status
   ```

---

## 5. Multi-Node Hostname Resolution

For single-host setups, the installer automatically adds `127.0.0.1 rokka-coordinator.aarkam rokka-gateway.aarkam` to your local `hosts` file if unresolved (opt out via `--skip-hosts-entry` / `-SkipHostsEntry`).

For multi-node clusters, add internal DNS `A` records pointing `rokka-coordinator.aarkam` and `rokka-gateway.aarkam` to the Coordinator/Gateway LAN IP addresses so all Abodi nodes and AM CLI workstations resolve them cleanly.

---

## 6. Docker Deployment

See [`DOCKER_README.md`](./DOCKER_README.md) for Docker Compose (unified and split profiles) and `docker run` instructions.

---

## 7. Upgrading from Earlier Versions

1. Download and verify `rokka-v1.0.5-linux-x64.zip` or `rokka-v1.0.5-win-x64.zip`.
2. Re-run `install-rokka.sh` (Linux) or `install-rokka.ps1` (Windows). Existing `ClusterCode`, metadata, security bundles, and `/etc/rokka/rokka.env` / Machine environment secrets are preserved automatically.
3. Confirm cluster health with `am cluster status` and `am node list`.
