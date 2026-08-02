#!/usr/bin/env bash
set -euo pipefail

readonly REQUESTED_VERSION="${1:?Kubernetes version is required}"
readonly NODE_IP="${2:?node IP is required}"

if [[ ! "${REQUESTED_VERSION}" =~ ^v?([0-9]+)\.([0-9]+)(\.([0-9]+))?$ ]]; then
  echo "Kubernetes version must look like 1.35 or 1.35.7" >&2
  exit 1
fi

readonly KUBERNETES_VERSION="${REQUESTED_VERSION#v}"
readonly KUBERNETES_MINOR="${BASH_REMATCH[1]}.${BASH_REMATCH[2]}"

if [[ -f /etc/kubernetes/kubelet.conf ]] && command -v kubelet >/dev/null 2>&1; then
  current_version="$(kubelet --version | awk '{ sub(/^v/, "", $2); print $2 }')"
  if [[ "${KUBERNETES_VERSION}" == *.*.* && "${current_version}" != "${KUBERNETES_VERSION}" ]]; then
    echo "Node already belongs to Kubernetes ${current_version}; refusing implicit change to ${KUBERNETES_VERSION}." >&2
    echo "Follow the kubeadm upgrade procedure or recreate the lab." >&2
    exit 1
  fi
  if [[ "${current_version%.*}" != "${KUBERNETES_MINOR}" ]]; then
    echo "Node already belongs to Kubernetes ${current_version}; refusing implicit minor upgrade to ${KUBERNETES_MINOR}." >&2
    echo "Follow the kubeadm upgrade procedure or recreate the lab." >&2
    exit 1
  fi
  echo "Node already belongs to Kubernetes ${current_version}; leaving installed packages unchanged."
  exit 0
fi

export DEBIAN_FRONTEND=noninteractive

swapoff -a
sed -ri '/[[:space:]]swap[[:space:]]/ s/^([^#])/#\1/' /etc/fstab

cat > /etc/modules-load.d/kubernetes.conf <<'EOF'
overlay
br_netfilter
EOF

modprobe overlay
modprobe br_netfilter

cat > /etc/sysctl.d/99-kubernetes.conf <<'EOF'
net.bridge.bridge-nf-call-ip6tables = 1
net.bridge.bridge-nf-call-iptables = 1
net.ipv4.ip_forward = 1
EOF

sysctl --system >/dev/null

apt-get update
apt-get install -y apt-transport-https ca-certificates curl gpg
install -d -m 0755 /etc/apt/keyrings

curl -fsSL https://download.docker.com/linux/ubuntu/gpg \
  | gpg --dearmor --yes -o /etc/apt/keyrings/docker.gpg
chmod 0644 /etc/apt/keyrings/docker.gpg

. /etc/os-release
cat > /etc/apt/sources.list.d/docker.list <<EOF
deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu ${VERSION_CODENAME} stable
EOF

curl -fsSL "https://pkgs.k8s.io/core:/stable:/v${KUBERNETES_MINOR}/deb/Release.key" \
  | gpg --dearmor --yes -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg
chmod 0644 /etc/apt/keyrings/kubernetes-apt-keyring.gpg

cat > /etc/apt/sources.list.d/kubernetes.list <<EOF
deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/v${KUBERNETES_MINOR}/deb/ /
EOF

apt-get update
apt-get install -y containerd.io

install -d -m 0755 /etc/containerd
containerd config default > /etc/containerd/config.toml
sed -ri 's/^disabled_plugins = \["cri"\]/disabled_plugins = []/' /etc/containerd/config.toml
sed -ri 's/SystemdCgroup = false/SystemdCgroup = true/g' /etc/containerd/config.toml

systemctl enable --now containerd
systemctl restart containerd

apt-mark unhold kubelet kubeadm kubectl >/dev/null 2>&1 || true

if [[ "${KUBERNETES_VERSION}" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
  package_version="${KUBERNETES_VERSION}-1.1"
  if ! apt-cache madison kubeadm | awk '{ print $3 }' | grep -Fxq "${package_version}"; then
    echo "Kubernetes package version ${package_version} is not available in v${KUBERNETES_MINOR} repository" >&2
    exit 1
  fi
  apt-get install -y \
    "kubelet=${package_version}" \
    "kubeadm=${package_version}" \
    "kubectl=${package_version}" \
    cri-tools
else
  apt-get install -y kubelet kubeadm kubectl cri-tools
fi

apt-mark hold kubelet kubeadm kubectl

cat > /etc/default/kubelet <<EOF
KUBELET_EXTRA_ARGS=--node-ip=${NODE_IP}
EOF

cat > /etc/crictl.yaml <<'EOF'
runtime-endpoint: unix:///run/containerd/containerd.sock
image-endpoint: unix:///run/containerd/containerd.sock
timeout: 10
debug: false
EOF

systemctl enable kubelet
systemctl daemon-reload
systemctl restart kubelet || true

crictl info >/dev/null
