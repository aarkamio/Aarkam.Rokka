# Aarkam Rokka Release Notes (`v1.0.5`)

| Release Metadata | Specification |
| :--- | :--- |
| **Product** | Aarkam Rokka — Sovereign Distributed Storage Fabric (`Aarkam.Rokka` & `Aarkam.Rokka.Gateway`) |
| **Release Version** | `v1.0.5` (`V-1.0.5-GA`) |
| **Release Date** | December 2026 |
| **Supported Platforms** | Linux `x86_64`, Windows Server `x64`, Docker (`linux/amd64`) |
| **Compatible Ecosystem** | Abodi `v1.0.5`, AM CLI `v1.0.5`, Kdouja `v1.0.7` |
| **Official Repository** | `https://github.com/aarkamio/Aarkam.Rokka` |
| **Official Docker Image** | `aarkam/aarkam.rokka:v1.0.5` |

---

## 1. Key Achievements in `v1.0.5`

- **Cleaner, Reliable Node Registry Management**: Cluster node registration and removal now automatically normalize node codes, prevent malformed registrations, and cleanly resolve duplicate legacy node entries on startup.
- **Unified Operator Sessions Across the Fabric**: Operator sessions initiated on Rokka Coordinator seamlessly work across the Coordinator, Gateway, and Abodi storage nodes when using **AM CLI `v1.0.5`**.
- **Aligned Storage Engine Foundation (`Kdouja v1.0.7`)**: Updated Rokka Coordinator and Gateway components to align cleanly with **Aarkam Kdouja `v1.0.7`**.
- **Security-Clean Installers & Container Entrypoint**: Removed all key/certificate generation and default secrets from shell installation scripts (`install-rokka.sh`, `install-rokka.ps1`) and the Docker container entrypoint (`entrypoint.sh`). All certificates and runtime credentials are now managed cleanly outside shell scripts, and hardware fingerprints are retrieved directly from the compiled binary.
- **Automatic Local Hostname Setup**: Installers automatically configure local `.aarkam` host resolution on single-host deployments (with opt-out via `--skip-hosts-entry` / `-SkipHostsEntry`).
- **Refactored Documentation**: Updated product README, simplified step-by-step Installation Guide, and streamlined Docker deployment guide.

---

## 2. How to Use the Updates

### Deploying or Upgrading to `v1.0.5`
**Linux (`x86_64`):**
```bash
sha256sum -c SHA256SUMS.txt
unzip rokka-v1.0.5-linux-x64.zip -d rokka-install
cd rokka-install && chmod +x install-rokka.sh
sudo ./install-rokka.sh --ca-pfx /secure/ca.pfx --tls-pfx /secure/rokka-server-tls.pfx
```

**Windows Server (`x64`):**
```powershell
Expand-Archive -Path .\rokka-v1.0.5-win-x64.zip -DestinationPath .\rokka-install
cd .\rokka-install
.\install-rokka.ps1 -CaPfxPath "C:\Secure\ca.pfx" -TlsPfxPath "C:\Secure\rokka-server-tls.pfx"
```

**Docker:**
```bash
docker pull aarkam/aarkam.rokka:v1.0.5
# Provide your operator-managed .env file and mounted PKI volume, then start:
docker compose up -d
```

### Retrieving Cluster Fingerprint & Activating Offline
```bash
# Retrieve hardware fingerprint from the compiled binary
rokka-coordinator --fingerprint

# Inspect and apply your AarkamCP activation bundle offline
am config set --endpoint "https://rokka-coordinator.aarkam:57774"
am license inspect --bundle ./cluster.arkbundle
am license apply --bundle ./cluster.arkbundle
am auth login --username <operator-username>
am cluster status
```

---

## 3. Distribution Packages (`V-1.0.5`)

| Package | Platform | Contents |
| :--- | :--- | :--- |
| **`rokka-v1.0.5-linux-x64.zip`** | Linux `x86_64` | Coordinator, Gateway, `install-rokka.sh`, settings & docs |
| **`rokka-v1.0.5-win-x64.zip`** | Windows Server `x64` | Coordinator, Gateway, `install-rokka.ps1`, settings & docs |
| **`rokka-coordinator-v1.0.5-linux-x64.zip`** | Linux `x86_64` | Standalone Coordinator bundle |
| **`rokka-coordinator-v1.0.5-win-x64.zip`** | Windows Server `x64` | Standalone Coordinator bundle |
| **`rokka-gateway-v1.0.5-linux-x64.zip`** | Linux `x86_64` | Standalone Gateway bundle |
| **`rokka-gateway-v1.0.5-win-x64.zip`** | Windows Server `x64` | Standalone Gateway bundle |
| **`aarkam/aarkam.rokka:v1.0.5`** | Docker (`linux/amd64`) | Unified & split-profile container image |

> Full SHA-256 checksums are published in [`SHA256SUMS.txt`](./SHA256SUMS.txt).
