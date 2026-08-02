# kubeadm-vagrant-lab

Настраиваемая лаборатория Kubernetes на Vagrant и VirtualBox. Поддерживает два режима:

- `manual` создаёт только виртуальные машины и сеть - containerd, Kubernetes, control plane, join и CNI настраиваются вручную;
- `full` автоматически создаёт готовый kubeadm-кластер с containerd и Calico.

Проект предназначен для локальных экспериментов и подготовки к CKA. Это не production-инсталлятор: Vagrant, VirtualBox и одиночный HAProxy не обеспечивают полноценную отказоустойчивость инфраструктуры.

## Возможности

- Kubernetes `1.34-1.36` с выбором minor- или точной patch-версии;
- один или несколько control-plane узлов;
- настраиваемое количество worker-нод;
- отдельные CPU/RAM-параметры для каждой роли;
- containerd с `systemd` cgroup driver;
- Calico с VXLAN и Kubernetes NetworkPolicy;
- автоматическая конфигурация HAProxy для нескольких control-plane узлов;
- единая адресация из `lab-config.yml`;
- временные kubeadm token и certificate key не попадают в Git.

На момент обновления лаборатории официальный экзамен CKA использует Kubernetes `v1.35`. Экзаменационная версия меняется вслед за Kubernetes, поэтому перед подготовкой проверьте актуальное значение на странице [Certified Kubernetes Administrator](https://training.linuxfoundation.org/certification/certified-kubernetes-administrator-cka/).

## Требования

- процессор с аппаратной виртуализацией;
- [VirtualBox](https://www.virtualbox.org/wiki/Downloads);
- [Vagrant](https://developer.hashicorp.com/vagrant/install);
- доступ VM к интернету для установки пакетов и скачивания образов.

Ориентировочное потребление памяти:

| Топология | VM | RAM |
|---|---:|---:|
| Compact | 1 control plane + 1 worker | около 4 ГБ |
| Standard | 1 control plane + 2 workers | около 6 ГБ |
| HA lab | 3 control planes + 2 workers + LB | около 10.5 ГБ |

Значения можно уменьшать, но kubeadm рекомендует не менее 2 CPU и 2 ГиБ RAM для control-plane узла. См. [Creating a cluster with kubeadm](https://kubernetes.io/docs/setup/production-environment/tools/kubeadm/create-cluster-kubeadm/).

После публикации репозитория:

```bash
git clone https://github.com/yd-craft/kubeadm-vagrant-lab.git
cd kubeadm-vagrant-lab
```

## Конфигурация

Основные параметры находятся в [`lab-config.yml`](lab-config.yml):

```yaml
mode: manual

kubernetes:
  version: "1.35"
  calico_version: "3.32.1"

topology:
  control_planes: 1
  workers: 1

network:
  node_subnet: 192.168.77.0/24
  pod_cidr: 10.244.0.0/16
  service_cidr: 10.96.0.0/12
```

Если указана minor-версия, например `1.35`, устанавливается последний доступный patch-релиз из репозитория этой ветки. Значение `1.35.7` закрепляет точную версию `kubeadm`, `kubelet` и `kubectl`; совместимая версия `cri-tools` устанавливается из той же minor-ветки репозитория.

Все Kubernetes-компоненты на узле устанавливаются одной версией. Изменение `kubernetes.version` не является способом обновления существующего кластера: обновления выполняются отдельно через `kubeadm upgrade`.

### Адреса по умолчанию

| Роль | Адреса |
|---|---|
| Control plane | `192.168.77.11`, `.12`, `.13` ... |
| Worker | `192.168.77.21`, `.22`, `.23` ... |
| HAProxy | `192.168.77.30` |
| Kubernetes API | `kube-api.local:6443` |
| Pods | `10.244.0.0/16` |
| Services | `10.96.0.0/12` |

Количество узлов не зашито в `/etc/hosts` или HAProxy: обе конфигурации генерируются из `lab-config.yml`.

Чтобы сохранить собственные настройки вне Git, скопируйте конфигурацию в `lab-config.local.yml`. Если этот файл существует, Vagrant автоматически использует его; путь можно также задать переменной `LAB_CONFIG`.

При двух control-plane узлах Vagrant выводит предупреждение. Stacked etcd из двух членов не переносит потерю одного члена, поэтому для HA используйте нечётное количество - обычно три. См. [Creating Highly Available Clusters with kubeadm](https://kubernetes.io/docs/setup/production-environment/tools/kubeadm/high-availability/).

## Выбор сценария

Готовые профили позволяют выбрать режим и топологию без изменения основного `lab-config.yml`:

| Профиль | Режим | Топология |
|---|---|---|
| `examples/manual-compact.yml` | Ручная настройка Kubernetes | 1 control plane + 1 worker |
| `examples/full-compact.yml` | Автоматическая настройка Kubernetes | 1 control plane + 1 worker |
| `examples/full-ha.yml` | Автоматическая настройка Kubernetes и HAProxy | 3 control plane + 2 worker + load balancer |

Выберите профиль перед запуском Vagrant.

### PowerShell

```powershell
$env:LAB_CONFIG = "examples/manual-compact.yml"
vagrant up
```

### Bash

```bash
LAB_CONFIG=examples/manual-compact.yml vagrant up
```

Замените путь на нужный профиль. Используйте тот же `LAB_CONFIG` для последующих команд `vagrant up`, `status`, `ssh` и `destroy`.

## Быстрый готовый кластер (`full`)

Compact-профиль создаёт один control plane и один worker:

### PowerShell

```powershell
$env:LAB_CONFIG = "examples/full-compact.yml"
vagrant up
vagrant ssh controlplane01 -c "kubectl get nodes -o wide"
Remove-Item Env:LAB_CONFIG
```

### Bash

```bash
LAB_CONFIG=examples/full-compact.yml vagrant up
LAB_CONFIG=examples/full-compact.yml vagrant ssh controlplane01 -c "kubectl get nodes -o wide"
```

HA-профиль создаёт три control-plane, два worker-узла и HAProxy:

```powershell
$env:LAB_CONFIG = "examples/full-ha.yml"
vagrant up
vagrant ssh controlplane01 -c "kubectl get nodes -o wide"
```

В full-режиме порядок provisioning имеет значение. Для первоначального создания запускайте общий `vagrant up`, а не отдельные VM и не используйте `--parallel`.

Автоматический режим:

1. отключает swap;
2. загружает `overlay` и `br_netfilter`;
3. включает forwarding и bridge netfilter;
4. устанавливает containerd;
5. устанавливает выбранную версию Kubernetes из `pkgs.k8s.io`;
6. инициализирует первую control-plane ноду;
7. создаёт краткоживущие join credentials;
8. присоединяет остальные узлы;
9. устанавливает Calico через Tigera Operator;
10. удаляет временные join credentials после присоединения последнего worker.

Kubeconfig остаётся только на первой control-plane VM: `/home/vagrant/.kube/config`. Он не копируется на host.

Проверка:

```bash
vagrant ssh controlplane01
kubectl get nodes -o wide
kubectl get pods -A -o wide
kubectl get tigerastatus
```

Если позднее добавлен новый узел, сначала создайте свежие join credentials:

```bash
vagrant provision controlplane01
vagrant up node02
```

## Учебный режим (`manual`)

Конфигурация по умолчанию использует `manual`, поэтому её можно запустить без выбора профиля:

```bash
vagrant up
vagrant status
vagrant ssh controlplane01
```

Явный профиль `examples/manual-compact.yml` создаёт такую же компактную топологию и удобен, если вы всегда выбираете сценарий через `LAB_CONFIG`.

После `vagrant up` настроены только VM, hostname, private IP и `/etc/hosts`. Следующие разделы выполняются вручную на Kubernetes-узлах.

### 1. Подготовка Linux

Официальные требования: [Installing kubeadm](https://kubernetes.io/docs/setup/production-environment/tools/kubeadm/install-kubeadm/) и [Container Runtimes](https://kubernetes.io/docs/setup/production-environment/container-runtimes/).

На каждой control-plane и worker VM:

```bash
sudo swapoff -a
sudo sed -ri '/[[:space:]]swap[[:space:]]/ s/^([^#])/#\1/' /etc/fstab

cat <<'EOF' | sudo tee /etc/modules-load.d/kubernetes.conf
overlay
br_netfilter
EOF

sudo modprobe overlay
sudo modprobe br_netfilter

cat <<'EOF' | sudo tee /etc/sysctl.d/99-kubernetes.conf
net.bridge.bridge-nf-call-ip6tables = 1
net.bridge.bridge-nf-call-iptables = 1
net.ipv4.ip_forward = 1
EOF

sudo sysctl --system
```

Проверьте:

```bash
swapon --show
sysctl net.ipv4.ip_forward
sysctl net.bridge.bridge-nf-call-iptables
```

### 2. Установка containerd

Docker Engine не используется. Начиная с Kubernetes 1.24 встроенный dockershim удалён; Docker требует дополнительный `cri-dockerd`. Для этой лаборатории используется containerd напрямую через CRI. Репозиторий `download.docker.com` ниже служит только источником поддерживаемого пакета `containerd.io`; пакеты `docker-ce` не устанавливаются.

```bash
sudo apt-get update
sudo apt-get install -y ca-certificates curl gpg
sudo install -d -m 0755 /etc/apt/keyrings

curl -fsSL https://download.docker.com/linux/ubuntu/gpg \
  | sudo gpg --dearmor --yes -o /etc/apt/keyrings/docker.gpg
sudo chmod 0644 /etc/apt/keyrings/docker.gpg

. /etc/os-release
echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu ${VERSION_CODENAME} stable" \
  | sudo tee /etc/apt/sources.list.d/docker.list

sudo apt-get update
sudo apt-get install -y containerd.io
sudo mkdir -p /etc/containerd
containerd config default | sudo tee /etc/containerd/config.toml >/dev/null
sudo sed -ri 's/^disabled_plugins = \["cri"\]/disabled_plugins = []/' /etc/containerd/config.toml
sudo sed -ri 's/SystemdCgroup = false/SystemdCgroup = true/g' /etc/containerd/config.toml
sudo systemctl enable --now containerd
sudo systemctl restart containerd
```

Проверка:

```bash
systemctl status containerd --no-pager
sudo grep -n 'SystemdCgroup' /etc/containerd/config.toml
```

### 3. Установка kubeadm, kubelet и kubectl

Legacy repository `apt.kubernetes.io` больше не используется. Для каждой minor-версии существует отдельный repository `pkgs.k8s.io`.

На каждой Kubernetes VM задайте нужную minor-версию:

```bash
KUBERNETES_MINOR=v1.35

curl -fsSL "https://pkgs.k8s.io/core:/stable:/${KUBERNETES_MINOR}/deb/Release.key" \
  | sudo gpg --dearmor --yes -o /etc/apt/keyrings/kubernetes-apt-keyring.gpg

echo "deb [signed-by=/etc/apt/keyrings/kubernetes-apt-keyring.gpg] https://pkgs.k8s.io/core:/stable:/${KUBERNETES_MINOR}/deb/ /" \
  | sudo tee /etc/apt/sources.list.d/kubernetes.list

sudo apt-get update
sudo apt-get install -y kubelet kubeadm kubectl cri-tools
sudo apt-mark hold kubelet kubeadm kubectl
sudo systemctl enable kubelet
```

До `kubeadm init` или `join` kubelet может перезапускаться - это ожидаемо.

На каждой VM явно задайте адрес private-интерфейса, иначе kubelet может выбрать одинаковый NAT-адрес `10.0.2.15`:

```bash
NODE_IP=$(ip -4 -o address show dev enp0s8 | awk '{ sub(/\/.*/, "", $4); print $4 }')
echo "KUBELET_EXTRA_ARGS=--node-ip=${NODE_IP}" | sudo tee /etc/default/kubelet
sudo systemctl daemon-reload
sudo systemctl restart kubelet
```

### 4. HAProxy для нескольких control-plane узлов

Этот раздел нужен только при `topology.control_planes > 1`. Выполняется на VM `lb`.

```bash
vagrant ssh lb
sudo apt-get update
sudo apt-get install -y haproxy
```

Добавьте в `/etc/haproxy/haproxy.cfg` frontend и по одному backend server для каждого фактически созданного control-plane узла:

```haproxy
frontend kubernetes-api
    bind 192.168.77.30:6443
    mode tcp
    option tcplog
    default_backend kubernetes-control-planes

backend kubernetes-control-planes
    mode tcp
    option tcp-check
    balance roundrobin
    server controlplane01 192.168.77.11:6443 check fall 3 rise 2
    server controlplane02 192.168.77.12:6443 check fall 3 rise 2
    server controlplane03 192.168.77.13:6443 check fall 3 rise 2
```

```bash
sudo haproxy -c -f /etc/haproxy/haproxy.cfg
sudo systemctl enable --now haproxy
sudo systemctl restart haproxy
```

До запуска первого API server проверка `nc -zv kube-api.local 6443` вернёт `connection refused`; timeout обычно означает ошибку сети или HAProxy.

### 5. Инициализация первой control-plane ноды

Официальные руководства:

- [Creating a cluster with kubeadm](https://kubernetes.io/docs/setup/production-environment/tools/kubeadm/create-cluster-kubeadm/)
- [Creating Highly Available Clusters with kubeadm](https://kubernetes.io/docs/setup/production-environment/tools/kubeadm/high-availability/)
- [kubeadm configuration API](https://kubernetes.io/docs/reference/config-api/kubeadm-config.v1beta4/)

На `controlplane01`:

```bash
sudo kubeadm init \
  --control-plane-endpoint kube-api.local:6443 \
  --apiserver-advertise-address 192.168.77.11 \
  --pod-network-cidr 10.244.0.0/16 \
  --service-cidr 10.96.0.0/12 \
  --cri-socket unix:///run/containerd/containerd.sock \
  --upload-certs
```

Сохраните обе команды из вывода:

- обычную `kubeadm join` для workers;
- `kubeadm join ... --control-plane --certificate-key ...` для остальных control-plane узлов.

Настройте kubectl:

```bash
mkdir -p "$HOME/.kube"
sudo install -m 0600 -o "$(id -u)" -g "$(id -g)" \
  /etc/kubernetes/admin.conf "$HOME/.kube/config"
kubectl get nodes
```

### 6. Присоединение control-plane и worker-нод

Запускайте команды, которые вернул `kubeadm init`. Для дополнительной control-plane ноды также задайте её private IP:

```bash
sudo kubeadm join kube-api.local:6443 \
  --token '<token>' \
  --discovery-token-ca-cert-hash 'sha256:<hash>' \
  --control-plane \
  --certificate-key '<certificate-key>' \
  --apiserver-advertise-address 192.168.77.12 \
  --cri-socket unix:///run/containerd/containerd.sock
```

Worker join:

```bash
sudo kubeadm join kube-api.local:6443 \
  --token '<token>' \
  --discovery-token-ca-cert-hash 'sha256:<hash>' \
  --cri-socket unix:///run/containerd/containerd.sock
```

Новый worker join command можно создать на control-plane:

```bash
sudo kubeadm token create --ttl 2h --print-join-command
```

Новый certificate key для control-plane join:

```bash
sudo kubeadm init phase upload-certs --upload-certs
```

Certificate key по умолчанию действует два часа. Не сохраняйте token, certificate key и `admin.conf` в Git.

### 7. Установка Calico

Calico `3.32` тестируется с Kubernetes `1.34-1.36`. См. [Calico system requirements](https://docs.tigera.io/calico/latest/getting-started/kubernetes/requirements/) и [официальную on-premises установку](https://docs.tigera.io/calico/latest/getting-started/kubernetes/self-managed-onprem/onpremises).

На `controlplane01`:

```bash
CALICO_VERSION=3.32.1

kubectl create -f "https://raw.githubusercontent.com/projectcalico/calico/v${CALICO_VERSION}/manifests/v1_crd_projectcalico_org.yaml"
kubectl apply --server-side --force-conflicts \
  -f "https://raw.githubusercontent.com/projectcalico/calico/v${CALICO_VERSION}/manifests/tigera-operator.yaml"
```

Создайте `calico-installation.yml`:

```yaml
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
        cidr: 10.244.0.0/16
        encapsulation: VXLAN
        natOutgoing: Enabled
        nodeSelector: all()
```

```bash
kubectl apply -f calico-installation.yml
kubectl get tigerastatus --watch
```

`pod_cidr` в kubeadm и Calico должен совпадать и не должен пересекаться с node или service сетями.

### 8. Проверка кластера

```bash
kubectl get nodes -o wide
kubectl get pods -A -o wide
kubectl cluster-info
kubectl get --raw='/readyz?verbose'
```

Минимальная проверка DNS:

```bash
kubectl run dns-test --image=busybox:1.36 --restart=Never \
  --command -- nslookup kubernetes.default.svc.cluster.local
kubectl logs dns-test
kubectl delete pod dns-test
```

Для проверки NetworkPolicy используйте официальный раздел [Declare Network Policy](https://kubernetes.io/docs/tasks/administer-cluster/declare-network-policy/).

## Практика обновления kubeadm-кластера

Kubernetes обновляется последовательно, без пропуска minor-версий. Например, лабораторию на `1.34` сначала обновляют до `1.35`, затем до `1.36`.

Рекомендуемый учебный сценарий:

1. создайте кластер с `kubernetes.version: "1.34"`;
2. прочитайте [Upgrading kubeadm clusters](https://kubernetes.io/docs/tasks/administer-cluster/kubeadm/kubeadm-upgrade/);
3. переключите APT repository с `v1.34` на `v1.35`;
4. обновите `kubeadm` на первой control-plane ноде;
5. выполните `kubeadm upgrade plan` и `kubeadm upgrade apply`;
6. последовательно обновите остальные control-plane ноды;
7. для каждого узла выполните drain, обновите kubelet/kubectl, перезапустите kubelet и сделайте uncordon;
8. проверьте версии и состояние workload.

Обязательно сверяйтесь с актуальной страницей обновления для целевой версии и с [Version Skew Policy](https://kubernetes.io/releases/version-skew-policy/). `kubernetes.version` в YAML управляет созданием нового стенда и не заменяет процедуру upgrade.

## Полезные CKA-упражнения

- пересоздать join token и добавить worker;
- добавить и удалить control-plane ноду;
- выполнить minor upgrade;
- проверить и обновить kubeadm certificates;
- сломать kubelet или containerd и восстановить Node;
- создать default-deny и разрешающую NetworkPolicy;
- выполнить drain/cordon/uncordon;
- проверить static Pods и etcd manifests;
- использовать `kubeadm reset` и повторно присоединить узел.

Официальные ссылки:

- [kubeadm commands](https://kubernetes.io/docs/reference/setup-tools/kubeadm/)
- [Troubleshooting kubeadm](https://kubernetes.io/docs/setup/production-environment/tools/kubeadm/troubleshooting-kubeadm/)
- [Certificate management with kubeadm](https://kubernetes.io/docs/tasks/administer-cluster/kubeadm/kubeadm-certs/)
- [Operating etcd clusters](https://kubernetes.io/docs/tasks/administer-cluster/configure-upgrade-etcd/)
- [Safely drain a node](https://kubernetes.io/docs/tasks/administer-cluster/safely-drain-node/)

## Управление лабораторией

```bash
vagrant status
vagrant halt
vagrant up
vagrant provision controlplane01
```

Полное удаление VM и данных кластера:

```bash
vagrant destroy -f
```

При переходе с Weave на Calico пересоздайте disposable-стенд. Не устанавливайте Calico поверх существующего CNI.

## Безопасность

Не добавляйте в Git:

- `.vagrant/` - содержит локальное состояние VM и SSH keys;
- `.cluster-state/` - временные kubeadm join credentials;
- `admin.conf`, `super-admin.conf` и другие kubeconfig;
- certificate keys, bootstrap tokens и содержимое `/etc/kubernetes/pki`;
- локальные `.env` и конфигурации с секретами.

Эти пути закрыты в `.gitignore`, но перед публикацией всё равно проверяйте:

```bash
git status --short
git diff --cached
```

Временные bootstrap token создаются с TTL два часа. Full-режим удаляет локальные join-файлы после последнего worker join.

## Ограничения

- Поддерживается IPv4 и VirtualBox private network.
- Основная проверяемая комбинация - Kubernetes `1.34-1.36` и Calico `3.32.1`.
- Одиночный HAProxy остаётся точкой отказа и подходит только для лаборатории.
- Автоматический режим рассчитан на создание нового кластера, а не на in-place upgrade.
- Ubuntu `jammy64` используется потому, что Canonical прекратил выпуск Vagrant images начиная с Ubuntu 24.04. См. [Ubuntu Vagrant images](https://documentation.ubuntu.com/public-images/public-images-explanation/vagrant/).

## License

[MIT](LICENSE)
