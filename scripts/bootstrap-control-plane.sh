#!/usr/bin/env bash
set -euo pipefail

readonly NODE_IP="${1:?node IP is required}"
readonly CONTROL_PLANE_ENDPOINT="${2:?control-plane endpoint is required}"
readonly POD_CIDR="${3:?pod CIDR is required}"
readonly SERVICE_CIDR="${4:?service CIDR is required}"
readonly CALICO_VERSION="${5:?Calico version is required}"
readonly STATE_DIR="${6:?state directory is required}"
readonly CRI_SOCKET="unix:///run/containerd/containerd.sock"
readonly KUBEADM_CONFIG_PATH="/tmp/kubeadm-init.yml"
readonly API_RETRY_ATTEMPTS=6
readonly API_RETRY_DELAY_SECONDS=10

install -d -m 0700 "${STATE_DIR}"
rm -f "${STATE_DIR}/ready"

wait_for_api_server() {
  local attempt

  for ((attempt = 1; attempt <= API_RETRY_ATTEMPTS; attempt++)); do
    if kubectl get --raw=/readyz >/dev/null 2>&1; then
      return 0
    fi

    if ((attempt < API_RETRY_ATTEMPTS)); then
      echo "Kubernetes API is not ready yet; retrying in ${API_RETRY_DELAY_SECONDS}s (${attempt}/${API_RETRY_ATTEMPTS})" >&2
      sleep "${API_RETRY_DELAY_SECONDS}"
    fi
  done

  echo "Kubernetes API did not become ready after ${API_RETRY_ATTEMPTS} attempts" >&2
  return 1
}

create_join_command() {
  local attempt
  local output

  for ((attempt = 1; attempt <= API_RETRY_ATTEMPTS; attempt++)); do
    if output="$(kubeadm token create --ttl 2h --print-join-command)" && [[ "${output}" == kubeadm\ join\ * ]]; then
      printf '%s\n' "${output}"
      return 0
    fi

    if ((attempt < API_RETRY_ATTEMPTS)); then
      echo "Could not create a kubeadm join command; retrying in ${API_RETRY_DELAY_SECONDS}s (${attempt}/${API_RETRY_ATTEMPTS})" >&2
      sleep "${API_RETRY_DELAY_SECONDS}"
    fi
  done

  echo "Could not create a kubeadm join command after ${API_RETRY_ATTEMPTS} attempts" >&2
  return 1
}

upload_certificate_key() {
  local attempt
  local output
  local certificate_key

  for ((attempt = 1; attempt <= API_RETRY_ATTEMPTS; attempt++)); do
    if output="$(kubeadm init phase upload-certs --upload-certs --config "${KUBEADM_CONFIG_PATH}")"; then
      certificate_key="$(grep -E '^[a-f0-9]{64}$' <<<"${output}" | tail -n 1 || true)"
      if [[ -n "${certificate_key}" ]]; then
        printf '%s\n' "${certificate_key}"
        return 0
      fi
    fi

    if ((attempt < API_RETRY_ATTEMPTS)); then
      echo "Could not upload control-plane certificates; retrying in ${API_RETRY_DELAY_SECONDS}s (${attempt}/${API_RETRY_ATTEMPTS})" >&2
      sleep "${API_RETRY_DELAY_SECONDS}"
    fi
  done

  echo "Could not upload control-plane certificates after ${API_RETRY_ATTEMPTS} attempts" >&2
  return 1
}

installed_version="$(kubeadm version -o short)"

cat > "${KUBEADM_CONFIG_PATH}" <<EOF
apiVersion: kubeadm.k8s.io/v1beta4
kind: InitConfiguration
localAPIEndpoint:
  advertiseAddress: ${NODE_IP}
  bindPort: 6443
nodeRegistration:
  criSocket: ${CRI_SOCKET}
---
apiVersion: kubeadm.k8s.io/v1beta4
kind: ClusterConfiguration
clusterName: kubeadm-vagrant-lab
kubernetesVersion: ${installed_version}
controlPlaneEndpoint: ${CONTROL_PLANE_ENDPOINT}
networking:
  dnsDomain: cluster.local
  podSubnet: ${POD_CIDR}
  serviceSubnet: ${SERVICE_CIDR}
apiServer:
  certSANs:
    - ${CONTROL_PLANE_ENDPOINT%:*}
    - ${NODE_IP}
EOF

if [[ ! -f /etc/kubernetes/admin.conf ]]; then
  kubeadm init --config "${KUBEADM_CONFIG_PATH}"
fi

install -d -m 0700 -o vagrant -g vagrant /home/vagrant/.kube
install -m 0600 -o vagrant -g vagrant /etc/kubernetes/admin.conf /home/vagrant/.kube/config

export KUBECONFIG=/etc/kubernetes/admin.conf

wait_for_api_server

if ! kubectl get customresourcedefinition installations.operator.tigera.io >/dev/null 2>&1; then
  existing_cni_config="$(find /etc/cni/net.d -maxdepth 1 -type f ! -name '.kubernetes-cni-keep' -print -quit 2>/dev/null || true)"
  if [[ -n "${existing_cni_config}" ]]; then
    echo "Existing CNI configuration '${existing_cni_config}' detected; refusing an in-place migration to Calico." >&2
    echo "Recreate this disposable lab before changing the CNI." >&2
    exit 1
  fi
fi

for existing_cni in weave-net kube-flannel-ds cilium; do
  if kubectl --namespace kube-system get daemonset "${existing_cni}" >/dev/null 2>&1; then
    echo "Existing CNI daemonset '${existing_cni}' detected; refusing an in-place migration to Calico." >&2
    echo "Recreate this disposable lab before changing the CNI." >&2
    exit 1
  fi
done

umask 077
join_command="$(create_join_command)"
certificate_key="$(upload_certificate_key)"

if ! kubectl get customresourcedefinition installations.operator.tigera.io >/dev/null 2>&1; then
  kubectl create -f "https://raw.githubusercontent.com/projectcalico/calico/v${CALICO_VERSION}/manifests/v1_crd_projectcalico_org.yaml"
fi

kubectl apply --server-side --force-conflicts \
  -f "https://raw.githubusercontent.com/projectcalico/calico/v${CALICO_VERSION}/manifests/tigera-operator.yaml"
kubectl wait --for=condition=Established customresourcedefinition/installations.operator.tigera.io --timeout=120s

cat > /tmp/calico-installation.yml <<EOF
apiVersion: operator.tigera.io/v1
kind: Installation
metadata:
  name: default
spec:
  calicoNetwork:
    bgp: Disabled
    nodeAddressAutodetectionV4:
      kubernetes: NodeInternalIP
    ipPools:
      - blockSize: 26
        cidr: ${POD_CIDR}
        encapsulation: VXLAN
        natOutgoing: Enabled
        nodeSelector: all()
---
apiVersion: operator.tigera.io/v1
kind: APIServer
metadata:
  name: default
spec: {}
EOF

kubectl apply -f /tmp/calico-installation.yml

cat > "${STATE_DIR}/join-worker.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail
${join_command} --cri-socket ${CRI_SOCKET}
EOF

cat > "${STATE_DIR}/join-control-plane.sh" <<EOF
#!/usr/bin/env bash
set -euo pipefail
readonly NODE_IP="\${1:?node IP is required}"
${join_command} --control-plane --certificate-key ${certificate_key} --apiserver-advertise-address "\${NODE_IP}" --cri-socket ${CRI_SOCKET}
EOF

touch "${STATE_DIR}/ready"
