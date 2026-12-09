#!/usr/bin/env bash

# Description: This script provisions a k3d cluster.
# Requires k3d to be installed (run install-k3d.sh once beforehand).
# Environment variables:
# - K3D_CONFIGURATION - configuration preset, used to load configurations/${K3D_CONFIGURATION}/vars.sh

set -eo pipefail
script_dir="$(dirname "$(readlink -f "$0")")"
# shellcheck source=../common.sh
source "${script_dir}/../common.sh"

echo "Started provision script"

require_vars K3D_CONFIGURATION
load_configuration "${K3D_CONFIGURATION}"
setup_local_bin

K3S_IMAGE="rancher/k3s:v${KUBERNETES_VERSION}-k3s1"

echo "Configuration:"
echo "  Kubernetes version: ${KUBERNETES_VERSION}"
echo "  k3d version: ${K3D_VERSION}"
echo "  k3s image: ${K3S_IMAGE}"
echo "  Agents: ${AGENTS}"
echo "  Servers: ${SERVERS}"
echo "  Servers memory: ${SERVERS_MEMORY}g"
echo "  Use Calico: ${USE_CALICO}"
echo "  Calico version: ${CALICO_VERSION}"
echo "  Use KWOK: ${USE_KWOK}"
echo "  KWOK version: ${KWOK_VERSION}"
echo "  Kwok nodes: ${KWOK_NODES}"

# Downloads a manifest and verifies its SHA256 against an expected value.
# On success the verified local copy is at "${manifest_tmp_dir}/<basename>".
# Must be called as its own statement (not inside $(...)) so that a checksum
# mismatch aborts the script under 'set -e'.
# Usage: verified_manifest <url> <expected_sha256>
manifest_tmp_dir="$(mktemp -d)"
trap 'rm -rf "${manifest_tmp_dir}"' EXIT
verified_manifest() {
    local url="$1"
    local expected="$2"
    local out="${manifest_tmp_dir}/$(basename "${url}")"
    curl -fsSL "${url}" -o "${out}"
    echo "${expected}  ${out}" | shasum -a 256 --check --quiet
}

# Retry cluster create to ride out a transient "bind host port ... already in
# use" on a fresh runner. k3d rolls a failed create back, so retries start clean.
create_cluster_with_retries() {
    local attempt
    for attempt in 1 2 3; do
        if "$@"; then
            return 0
        fi
        echo "k3d cluster create failed (attempt ${attempt}/3)."
        if [ "${attempt}" -lt 3 ]; then
            echo "Processes holding ports 80/443:"
            ss -tlnp 'sport = :80 or sport = :443' || true
            k3d cluster delete k3s-default || true   # clear any partial rollback before retry
            sleep 10
        fi
    done
    echo "Error: k3d cluster create failed after 3 attempts." >&2
    return 1
}

# Function to provision cluster with Calico
provision_calico_cluster() {
    if [ "${AGENTS}" -gt 0 ]; then
        echo "Error: script does not support calico setup with AGENTS > 0. Please use AGENTS=0."
        exit 1
    fi

    echo "Provisioning k3d cluster with Calico CNI..."

    create_cluster_with_retries k3d cluster create \
        --agents "${AGENTS}" \
        --servers "${SERVERS}" \
        --servers-memory "${SERVERS_MEMORY}g" \
        --port 80:80@loadbalancer \
        --port 443:443@loadbalancer \
        --k3s-arg "--flannel-backend=none@all" \
        --k3s-arg "--disable=traefik@server:*" \
        --k3s-arg '--tls-san=host.docker.internal@server:*' \
        --image "${K3S_IMAGE}"

    echo "Installing Calico ${CALICO_VERSION}..."
    local calico_base="https://raw.githubusercontent.com/projectcalico/calico/${CALICO_VERSION}/manifests"
    verified_manifest "${calico_base}/operator-crds.yaml" "${CALICO_CHECKSUM_OPERATOR_CRDS}"
    kubectl create -f "${manifest_tmp_dir}/operator-crds.yaml"
    verified_manifest "${calico_base}/tigera-operator.yaml" "${CALICO_CHECKSUM_TIGERA_OPERATOR}"
    kubectl create -f "${manifest_tmp_dir}/tigera-operator.yaml"
    verified_manifest "${calico_base}/custom-resources.yaml" "${CALICO_CHECKSUM_CUSTOM_RESOURCES}"
    kubectl create -f "${manifest_tmp_dir}/custom-resources.yaml"

    kubectl rollout status -n kube-system deployment coredns
    kubectl patch installation default --type=merge -p '{"spec":{"cni":{"binDir":"/var/lib/rancher/k3s/data/cni", "confDir":"/var/lib/rancher/k3s/agent/etc/cni/net.d"}}}'

}

# Function to provision regular cluster (without traefik)
provision_regular_cluster() {
    echo "Provisioning k3d cluster (regular, without traefik)..."

    create_cluster_with_retries k3d cluster create \
        --agents "${AGENTS}" \
        --servers-memory "${SERVERS_MEMORY}g" \
        --port 80:80@loadbalancer \
        --port 443:443@loadbalancer \
        --k3s-arg '--disable=traefik@server:*' \
        --image "${K3S_IMAGE}"
}

setup_kwok() {
    echo "Installing KWOK"
    # KWOK repository
    KWOK_REPO=kubernetes-sigs/kwok
    local kwok_base="https://github.com/${KWOK_REPO}/releases/download/${KWOK_VERSION}"
    verified_manifest "${kwok_base}/kwok.yaml" "${KWOK_CHECKSUM_KWOK}"
    kubectl apply -f "${manifest_tmp_dir}/kwok.yaml"
    verified_manifest "${kwok_base}/stage-fast.yaml" "${KWOK_CHECKSUM_STAGE_FAST}"
    kubectl apply -f "${manifest_tmp_dir}/stage-fast.yaml"
    kubectl apply -f "hack/manifests/chaos/job-pod-running.yaml"

    if [[ "${KWOK_NODES}" -gt 0 ]]; then
        echo "Creating ${KWOK_NODES} fake Nodes..."
        for i in $(seq 1 "${KWOK_NODES}"); do
            (
                export KWOK_NODE_NAME="kwok-node-${i}"
                check_envsubst_vars "${script_dir}/kwok-node-template.yaml"
                envsubst < "${script_dir}/kwok-node-template.yaml" | kubectl apply -f -
            )
        done
    fi
}

echo "Provision cluster"
if [ "${USE_CALICO}" = true ]; then
    provision_calico_cluster
else
    provision_regular_cluster
fi

if [ "${USE_KWOK}" = true ]; then
    echo "Setup KWOK"
    setup_kwok
fi

echo "Provision script finished"
