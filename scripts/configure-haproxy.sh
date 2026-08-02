#!/usr/bin/env bash
set -euo pipefail

readonly LOAD_BALANCER_IP="${1:?load balancer IP is required}"
readonly BACKENDS_PAYLOAD="${2:?base64 encoded backends are required}"

export DEBIAN_FRONTEND=noninteractive
apt-get update
apt-get install -y haproxy

if [[ ! -e /etc/haproxy/haproxy.cfg.distribution ]]; then
  cp -a /etc/haproxy/haproxy.cfg /etc/haproxy/haproxy.cfg.distribution
fi

cat > /etc/haproxy/haproxy.cfg <<EOF
global
    log /dev/log local0
    log /dev/log local1 notice
    daemon

defaults
    log global
    mode tcp
    option tcplog
    timeout connect 5s
    timeout client 50s
    timeout server 50s

frontend kubernetes-api
    bind ${LOAD_BALANCER_IP}:6443
    default_backend kubernetes-control-planes

backend kubernetes-control-planes
    option tcp-check
    balance roundrobin
$(printf '%s' "${BACKENDS_PAYLOAD}" | base64 --decode | sed 's/^/    /')
EOF

haproxy -c -f /etc/haproxy/haproxy.cfg
systemctl enable --now haproxy
systemctl restart haproxy
