#!/usr/bin/env bash
# =========================================================================
# Aarkam Rokka Sovereign Storage Fabric Container Entrypoint (v1.0.3-GA)
# Services: Aarkam.Rokka (rokka-coordinator) & Aarkam.Rokka.Gateway (rokka-gateway)
# Supports: ROKKA_ROLE = "all" (default), "coordinator", or "gateway"
# =========================================================================

set -Eeuo pipefail

if [ "$#" -gt 0 ]; then
    exec "$@"
fi

ROLE="${ROKKA_ROLE:-all}"
ROKKA_URL="${ROKKA_COORDINATOR_URL:-https://rokka-coordinator.aarkam:57774}"
GATEWAY_URL="${ROKKA_GATEWAY_URL:-https://rokka-gateway.aarkam:57772}"
AARKAMCP_LOGIN_URL="https://aarkam.io/Administration/Auth/Login"
AARKAMCP_SUBSCRIPTION_URL="https://aarkam.io/Administration/CurrentSubscription"

# Query canonical hardware fingerprint directly from compiled binary (no crypto logic in shell)
FOOTPRINT="$(/app/rokka-coordinator --fingerprint 2>/dev/null | head -n1 | tr -d '\r\n' || echo 'Run: /app/rokka-coordinator --fingerprint')"

# Ensure Cluster Root CA exists for Zero-Trust Node Enrollment
SECURITY_DIR="/var/lib/rokka/security"
META_DIR="/var/lib/rokka/metadata"
mkdir -p "${SECURITY_DIR}" "${META_DIR}" /app/aarkam_metadata
CA_PASS="${ROKKA_CLUSTER_CA_PASSWORD:-AARKAM_SOVEREIGN_CA_SECRET_PASSPHRASE}"
export ROKKA_CLUSTER_CA_PASSWORD="${CA_PASS}"

if [[ ! -f "${META_DIR}/ca.pfx" ]] && command -v openssl >/dev/null 2>&1; then
    openssl ecparam -name prime256v1 -genkey -noout -out "${SECURITY_DIR}/ca.key" 2>/dev/null
    openssl req -new -x509 -sha256 -key "${SECURITY_DIR}/ca.key" -out "${SECURITY_DIR}/ca.crt" -days 3650 \
        -subj "/CN=Aarkam Cluster Root CA/O=Aarkam Cluster/OU=Sovereign PKI" 2>/dev/null
    openssl pkcs12 -export -out "${META_DIR}/ca.pfx" -inkey "${SECURITY_DIR}/ca.key" -in "${SECURITY_DIR}/ca.crt" \
        -passout "pass:${CA_PASS}" 2>/dev/null
    cp -f "${META_DIR}/ca.pfx" "${SECURITY_DIR}/ca.pfx"
    cp -f "${META_DIR}/ca.pfx" "/app/aarkam_metadata/ca.pfx"
fi

echo "=============================================================================="
echo " Aarkam Rokka Sovereign Storage Fabric (v1.0.3-GA)"
echo " Services: Aarkam.Rokka (Coordinator) & Aarkam.Rokka.Gateway (Gateway)"
echo " Role: ${ROLE}"
echo "------------------------------------------------------------------------------"
echo " Rokka Coordinator:              ${ROKKA_URL} (Ports: 57774 HTTPS / 7774 gRPC)"
echo " Rokka Gateway:                  ${GATEWAY_URL} (Ports: 57772 HTTPS / 7772 HTTP)"
echo " Rokka Coordinator Footprint:    ${FOOTPRINT}"
echo " AarkamCP (Customer Portal) Url: ${AARKAMCP_LOGIN_URL}"
echo " AarkamCP Subscription Portal:   ${AARKAMCP_SUBSCRIPTION_URL}"
echo "=============================================================================="

case "${ROLE,,}" in
    coordinator|aarkam.rokka)
        echo "[INFO] Launching Aarkam.Rokka (rokka-coordinator)..."
        exec /app/rokka-coordinator
        ;;
    gateway|aarkam.rokka.gateway)
        echo "[INFO] Launching Aarkam.Rokka.Gateway (rokka-gateway)..."
        exec /app/rokka-gateway
        ;;
    all|both|cluster)
        echo "[INFO] Launching both Aarkam.Rokka (rokka-coordinator) and Aarkam.Rokka.Gateway (rokka-gateway)..."
        /app/rokka-coordinator &
        COORD_PID=$!

        sleep 2

        /app/rokka-gateway &
        GW_PID=$!

        trap "echo '[INFO] Terminating Aarkam.Rokka and Aarkam.Rokka.Gateway daemons...'; kill -TERM $COORD_PID $GW_PID 2>/dev/null || true; wait $COORD_PID $GW_PID 2>/dev/null || true" SIGINT SIGTERM

        wait -n "$COORD_PID" "$GW_PID"
        ;;
    *)
        echo "[ERROR] Unknown ROKKA_ROLE: '${ROLE}'. Expected: 'coordinator', 'gateway', or 'all'."
        exit 1
        ;;
esac
