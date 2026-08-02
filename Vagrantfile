# -*- mode: ruby -*-
# vi: set ft=ruby sw=2 ts=2 sts=2:

require "base64"
require "fileutils"
require "ipaddr"
require "yaml"

ROOT_DIR = File.expand_path(__dir__)
LOCAL_CONFIG = File.join(ROOT_DIR, "lab-config.local.yml")
DEFAULT_CONFIG = File.file?(LOCAL_CONFIG) ? LOCAL_CONFIG : File.join(ROOT_DIR, "lab-config.yml")
CONFIG_PATH = File.expand_path(ENV.fetch("LAB_CONFIG", DEFAULT_CONFIG), ROOT_DIR)

abort "Configuration file not found: #{CONFIG_PATH}" unless File.file?(CONFIG_PATH)

LAB = YAML.safe_load(File.read(CONFIG_PATH), permitted_classes: [], aliases: false) || {}

def fetch_hash(parent, key)
  value = parent.fetch(key, {})
  abort "Configuration key '#{key}' must be a mapping" unless value.is_a?(Hash)
  value
end

def positive_integer(value, name, minimum: 1)
  parsed = Integer(value)
  abort "Configuration key '#{name}' must be at least #{minimum}" if parsed < minimum
  parsed
rescue ArgumentError, TypeError
  abort "Configuration key '#{name}' must be an integer"
end

def ip_at(network, offset)
  address = IPAddr.new(network.to_i + offset, network.family)
  if !network.include?(address) || address == network.to_range.last
    abort "IP offset #{offset} is outside the usable host range of #{network}"
  end
  address.to_s
end

def networks_overlap?(first, second)
  first.include?(second.to_range.first) || second.include?(first.to_range.first)
end

mode = LAB.fetch("mode", "manual")
abort "mode must be either 'manual' or 'full'" unless %w[manual full].include?(mode)

project_name = LAB.fetch("project_name", "kubeadm-vagrant-lab")
abort "project_name contains unsupported characters" unless project_name.match?(/\A[a-zA-Z0-9][a-zA-Z0-9_-]*\z/)

box = fetch_hash(LAB, "box")
box_name = box.fetch("name", "ubuntu/jammy64")
box_check_update = box.fetch("check_update", true)

topology = fetch_hash(LAB, "topology")
control_plane_count = positive_integer(topology.fetch("control_planes", 1), "topology.control_planes")
worker_count = positive_integer(topology.fetch("workers", 1), "topology.workers")

network = fetch_hash(LAB, "network")
node_network = IPAddr.new(network.fetch("node_subnet", "192.168.77.0/24"))
abort "Only IPv4 node subnets are supported" unless node_network.ipv4?

private_interface = network.fetch("private_interface", "enp0s8")
control_plane_offset = positive_integer(network.fetch("control_plane_start", 11), "network.control_plane_start", minimum: 1)
worker_offset = positive_integer(network.fetch("worker_start", 21), "network.worker_start", minimum: 1)
load_balancer_offset = positive_integer(network.fetch("load_balancer", 30), "network.load_balancer", minimum: 1)
pod_cidr = network.fetch("pod_cidr", "10.244.0.0/16")
service_cidr = network.fetch("service_cidr", "10.96.0.0/12")
api_endpoint = network.fetch("api_endpoint", "kube-api.local")
abort "api_endpoint must be a DNS name" unless api_endpoint.match?(/\A[a-zA-Z0-9][a-zA-Z0-9.-]*\z/)

pod_network = IPAddr.new(pod_cidr)
service_network = IPAddr.new(service_cidr)
abort "Only IPv4 pod and service CIDRs are supported" unless pod_network.ipv4? && service_network.ipv4?
abort "pod_cidr must be /26 or larger for the configured Calico block size" if pod_network.prefix > 26
abort "node_subnet overlaps pod_cidr" if networks_overlap?(node_network, pod_network)
abort "node_subnet overlaps service_cidr" if networks_overlap?(node_network, service_network)
abort "pod_cidr overlaps service_cidr" if networks_overlap?(pod_network, service_network)

kubernetes = fetch_hash(LAB, "kubernetes")
kubernetes_version = kubernetes.fetch("version", "1.35").to_s.delete_prefix("v")
abort "kubernetes.version must look like 1.35 or 1.35.7" unless kubernetes_version.match?(/\A\d+\.\d+(?:\.\d+)?\z/)
calico_version = kubernetes.fetch("calico_version", "3.32.1").to_s.delete_prefix("v")
abort "kubernetes.calico_version must be an exact semantic version" unless calico_version.match?(/\A\d+\.\d+\.\d+\z/)

kubernetes_major, kubernetes_minor = kubernetes_version.split(".").first(2).map(&:to_i)
if mode == "full" && (kubernetes_major < 1 || (kubernetes_major == 1 && kubernetes_minor < 31))
  abort "full mode requires Kubernetes 1.31 or newer because it uses kubeadm v1beta4 configuration"
end

resources = fetch_hash(LAB, "resources")
control_plane_resources = fetch_hash(resources, "control_plane")
worker_resources = fetch_hash(resources, "worker")
load_balancer_resources = fetch_hash(resources, "load_balancer")

control_plane_cpus = positive_integer(control_plane_resources.fetch("cpus", 2), "resources.control_plane.cpus")
control_plane_memory = positive_integer(control_plane_resources.fetch("memory_mb", 2048), "resources.control_plane.memory_mb", minimum: 512)
worker_cpus = positive_integer(worker_resources.fetch("cpus", 2), "resources.worker.cpus")
worker_memory = positive_integer(worker_resources.fetch("memory_mb", 2048), "resources.worker.memory_mb", minimum: 512)
load_balancer_cpus = positive_integer(load_balancer_resources.fetch("cpus", 1), "resources.load_balancer.cpus")
load_balancer_memory = positive_integer(load_balancer_resources.fetch("memory_mb", 512), "resources.load_balancer.memory_mb", minimum: 256)

control_planes = (1..control_plane_count).map do |index|
  { name: format("controlplane%02d", index), ip: ip_at(node_network, control_plane_offset + index - 1) }
end

workers = (1..worker_count).map do |index|
  { name: format("node%02d", index), ip: ip_at(node_network, worker_offset + index - 1) }
end

load_balancer = { name: "lb", ip: ip_at(node_network, load_balancer_offset) }
endpoint_ip = control_plane_count > 1 ? load_balancer[:ip] : control_planes.first[:ip]

all_addresses = (control_planes + workers + (control_plane_count > 1 ? [load_balancer] : [])).map { |host| host[:ip] }
abort "Generated node addresses contain duplicates" unless all_addresses.uniq.length == all_addresses.length

hosts_lines = ["#{endpoint_ip} #{api_endpoint}"]
hosts_lines.concat(control_planes.map { |host| "#{host[:ip]} #{host[:name]} #{host[:name]}.local" })
hosts_lines.concat(workers.map { |host| "#{host[:ip]} #{host[:name]} #{host[:name]}.local" })
hosts_lines << "#{load_balancer[:ip]} #{load_balancer[:name]} #{load_balancer[:name]}.local" if control_plane_count > 1
hosts_payload = Base64.strict_encode64(hosts_lines.join("\n") + "\n")

if control_plane_count.even?
  warn "WARNING: #{control_plane_count} control-plane nodes do not provide optimal etcd quorum. Use an odd count for HA."
end

if mode == "full" && !%w[1.34 1.35 1.36].any? { |minor| kubernetes_version.start_with?(minor) }
  warn "WARNING: Calico v#{calico_version} is tested here only with Kubernetes 1.34-1.36."
end

state_host_path = File.join(ROOT_DIR, ".cluster-state")
state_guest_path = "/var/lib/kubeadm-vagrant-lab/state"
FileUtils.mkdir_p(state_host_path) if mode == "full"

Vagrant.configure("2") do |config|
  config.vm.box = box_name
  config.vm.box_check_update = box_check_update
  config.vm.synced_folder ".", "/vagrant", disabled: true

  configure_common = lambda do |machine, host, share_state|
    machine.vm.hostname = host[:name]
    machine.vm.network :private_network, ip: host[:ip]

    machine.vm.provider "virtualbox" do |vb|
      vb.name = "#{project_name}-#{host[:name]}"
    end

    machine.vm.provision "configure-hosts", type: "shell", path: "scripts/configure-hosts.sh" do |shell|
      shell.args = [host[:ip], private_interface, hosts_payload]
    end

    if mode == "full" && share_state
      machine.vm.synced_folder state_host_path, state_guest_path,
                               type: "virtualbox",
                               mount_options: ["dmode=700", "fmode=600"]
    end
  end

  if control_plane_count > 1
    config.vm.define load_balancer[:name] do |machine|
      configure_common.call(machine, load_balancer, false)

      machine.vm.provider "virtualbox" do |vb|
        vb.memory = load_balancer_memory
        vb.cpus = load_balancer_cpus
      end

      if mode == "full"
        backends = control_planes.map { |host| "server #{host[:name]} #{host[:ip]}:6443 check fall 3 rise 2" }
        machine.vm.provision "configure-haproxy", type: "shell", path: "scripts/configure-haproxy.sh" do |shell|
          shell.args = [load_balancer[:ip], Base64.strict_encode64(backends.join("\n") + "\n")]
        end
      end
    end
  end

  control_planes.each_with_index do |host, index|
    config.vm.define host[:name], primary: index.zero? do |machine|
      configure_common.call(machine, host, true)

      machine.vm.provider "virtualbox" do |vb|
        vb.memory = control_plane_memory
        vb.cpus = control_plane_cpus
      end

      next unless mode == "full"

      machine.vm.provision "prepare-kubernetes-node", type: "shell", path: "scripts/prepare-kubernetes-node.sh" do |shell|
        shell.args = [kubernetes_version, host[:ip]]
      end

      if index.zero?
        machine.vm.provision "bootstrap-control-plane", type: "shell", path: "scripts/bootstrap-control-plane.sh" do |shell|
          shell.args = [
            host[:ip], "#{api_endpoint}:6443", pod_cidr, service_cidr,
            calico_version, state_guest_path
          ]
        end
      else
        machine.vm.provision "join-control-plane", type: "shell", path: "scripts/join-control-plane.sh" do |shell|
          shell.args = [host[:ip], state_guest_path]
        end
      end
    end
  end

  workers.each_with_index do |host, index|
    config.vm.define host[:name] do |machine|
      configure_common.call(machine, host, true)

      machine.vm.provider "virtualbox" do |vb|
        vb.memory = worker_memory
        vb.cpus = worker_cpus
      end

      next unless mode == "full"

      machine.vm.provision "prepare-kubernetes-node", type: "shell", path: "scripts/prepare-kubernetes-node.sh" do |shell|
        shell.args = [kubernetes_version, host[:ip]]
      end

      machine.vm.provision "join-worker", type: "shell", path: "scripts/join-worker.sh" do |shell|
        shell.args = [state_guest_path, index == workers.length - 1 ? "true" : "false"]
      end
    end
  end
end
