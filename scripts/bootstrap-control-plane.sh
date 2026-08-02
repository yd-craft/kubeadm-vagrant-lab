#!/usr/bin/env bash
set -euo pipefail

readonly NODE_IP="${1:?node IP is required}"
readonly CONTROL_PLANE_ENDPOINT="${2:?control-plane endpoint is required}"
readonly POD_CIDR="${3:?pod CIDR is required}"
readonly SERVICE_CIDR="${4:?service CIDR is required}"
readonly CALICO_VERSION="${5:?Calico version is required}"
readonly STATE_DIR="${6:?state directory is required}"
readonly CRI_SOCKET="unix:///run/containerd/containerd.sock"

install -d -m 0700 "${STATE_DIR}"

if [[ ! -f /etc/kubernetes/admin.conf ]]; then
  installed_version="$(kubeadm version -o short)"

  cat > /tmp/kubeadm-init.yml <<EOF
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

  kubeadm init --config /tmp/kubeadm-init.yml --upload-certs
fi

install -d -m 0700 -o vagrant -g vagrant /home/vagrant/.kube
install -m 0600 -o vagrant -g vagrant /etc/kubernetes/admin.conf /home/vagrant/.kube/config

export KUBECONFIG=/etc/kubernetes/admin.conf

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
EOF

kubectl apply -f /tmp/calico-installation.yml

umask 077
join_command="$(kubeadm token create --ttl 2h --print-join-command)"
certificate_key="$(kubeadm init phase upload-certs --upload-certs | grep -E '^[a-f0-9]{64}$' | tail -n 1)"

if [[ -z "${certificate_key}" ]]; then
  echo "kubeadm did not return a control-plane certificate key" >&2
  exit 1
fi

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
