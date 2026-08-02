#!/usr/bin/env bash
set -euo pipefail

readonly NODE_IP="${1:?node IP is required}"
readonly STATE_DIR="${2:?state directory is required}"

if [[ -f /etc/kubernetes/kubelet.conf ]]; then
  echo "Node is already joined; skipping kubeadm join"
  exit 0
fi

for _ in $(seq 1 60); do
  [[ -f "${STATE_DIR}/ready" && -f "${STATE_DIR}/join-control-plane.sh" ]] && break
  sleep 5
done

if [[ ! -f "${STATE_DIR}/join-control-plane.sh" ]]; then
  echo "Control-plane join data is unavailable. Provision controlplane01 first." >&2
  exit 1
fi

bash "${STATE_DIR}/join-control-plane.sh" "${NODE_IP}"
