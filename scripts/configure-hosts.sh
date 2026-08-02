#!/usr/bin/env bash
set -euo pipefail

readonly EXPECTED_IP="${1:?expected node IP is required}"
readonly PRIVATE_INTERFACE="${2:?private interface is required}"
readonly HOSTS_PAYLOAD="${3:?base64 encoded hosts payload is required}"
readonly HOSTS_FILE="/etc/hosts"
readonly BEGIN_MARKER="# BEGIN KUBEADM-VAGRANT-LAB"
readonly END_MARKER="# END KUBEADM-VAGRANT-LAB"

actual_ip="$(ip -4 -o address show dev "${PRIVATE_INTERFACE}" scope global | awk 'NR == 1 { sub(/\/.*/, "", $4); print $4 }')"
if [[ "${actual_ip}" != "${EXPECTED_IP}" ]]; then
  echo "Expected ${EXPECTED_IP} on ${PRIVATE_INTERFACE}, found '${actual_ip:-none}'" >&2
  exit 1
fi

if [[ ! -e "${HOSTS_FILE}.vagrant-original" ]]; then
  cp -a "${HOSTS_FILE}" "${HOSTS_FILE}.vagrant-original"
fi

temporary_file="$(mktemp)"
trap 'rm -f "${temporary_file}"' EXIT

sed "/^${BEGIN_MARKER}$/,/^${END_MARKER}$/d; /^127\.0\.1\.1[[:space:]]/d" "${HOSTS_FILE}" > "${temporary_file}"

{
  printf '\n%s\n' "${BEGIN_MARKER}"
  printf '%s' "${HOSTS_PAYLOAD}" | base64 --decode
  printf '%s\n' "${END_MARKER}"
} >> "${temporary_file}"

cat "${temporary_file}" > "${HOSTS_FILE}"
