#!/usr/bin/env bash
set -euo pipefail

readonly STATE_DIR="${1:?state directory is required}"
readonly CLEANUP_STATE="${2:-false}"

if [[ ! -f /etc/kubernetes/kubelet.conf ]]; then
  for _ in $(seq 1 60); do
    [[ -f "${STATE_DIR}/ready" && -f "${STATE_DIR}/join-worker.sh" ]] && break
    sleep 5
  done

  if [[ ! -f "${STATE_DIR}/join-worker.sh" ]]; then
    echo "Worker join data is unavailable. Provision controlplane01 first." >&2
    exit 1
  fi

  bash "${STATE_DIR}/join-worker.sh"
else
  echo "Node is already joined; skipping kubeadm join"
fi

if [[ "${CLEANUP_STATE}" == "true" ]]; then
  rm -f \
    "${STATE_DIR}/join-worker.sh" \
    "${STATE_DIR}/join-control-plane.sh" \
    "${STATE_DIR}/ready"
fi
