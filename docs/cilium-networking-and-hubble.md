# Cilium, eBPF, VXLAN, and Hubble

This guide documents the lab's transition from Calico to Cilium, the current Cilium networking design, the role of eBPF, VXLAN, cluster-pool IPAM, kube-proxy replacement, Hubble observability, and the way Cilium was handled during the application benchmark campaign.

> **Historical runtime snapshot: 22 December 2026.** The live Cilium release reported by Helm was chart/app version 1.20.2. The previous cluster used VXLAN tunnelling, cluster-pool IPAM with a `10.234.0.0/16` pool and `/24` per-node allocations, and kube-proxy replacement. Calico was its original CNI. The new fresh-cluster rebuild target is Cilium 1.20.6 with Kubernetes 1.36.4; see [the rebuild version matrix](rebuild/version-matrix.md) and [REBUILD.md](../REBUILD.md).

This is a record of this homelab, not a generic step-by-step recipe for migrating another production cluster. The exact temporary Helm values and Kubespray command-line arguments used during the migration were not fully preserved. Do not reproduce an in-place multi-CNI transition from this historical narrative without a migration plan and verified rollback procedure.

## 1. Why move from Calico to Cilium?

Calico was selected as the initial Kubernetes CNI and used for the first WorkSync employee-management benchmark campaign. Later, the main motivation for moving to Cilium was to learn eBPF-based Kubernetes networking and compare application performance under a different CNI.

The two network stacks represent different approaches:

- **Calico** provided the initial pod networking and was the networking baseline for the first benchmark campaign.
- **Cilium** uses eBPF programs in the Linux kernel for networking, service handling, and network visibility. It provides a platform for studying kernel-level packet processing and Kubernetes service load balancing without kube-proxy.

The migration was therefore both an infrastructure change and a learning experiment. It was not performed because the Calico deployment was necessarily broken or unsuitable.

## 2. Cilium in the Kubernetes networking stack

Cilium is a Kubernetes CNI plugin and networking dataplane. It integrates with Kubernetes to discover nodes, pods, services, and policies, then uses eBPF programs and maps in the Linux kernel to implement networking behaviour.

A simplified view of the current lab is:

~~~text
Kubernetes API
      |
      | watches Nodes, Pods, Services, and Cilium resources
      v
Cilium Operator (2 replicas)
      |
      | cluster-level IPAM and coordination
      v
Cilium agent on every Kubernetes node
      |
      +---- CNI plugin: configures networking for new pods
      |
      +---- eBPF programs and maps in the Linux kernel
      |       |
      |       +---- pod endpoint connectivity
      |       +---- service load balancing
      |       +---- policy enforcement
      |       +---- packet forwarding / encapsulation
      |
      +---- Hubble server (flow visibility)
      |
      +---- Cilium Envoy integration for L7 proxy features
~~~

Cilium is not one ordinary Deployment that sits between every pod and the network. The Cilium agent runs on each node and programs the local kernel datapath. Each node can therefore process traffic close to where it enters or leaves the host.

### 2.1 eBPF explained

eBPF (extended Berkeley Packet Filter) is a Linux-kernel facility that allows verified programs to run at selected kernel hooks. Networking software can use these programs to inspect and process packets and socket operations without sending every packet through a separate userspace proxy.

In Cilium, eBPF programs and maps are used for functions such as:

- Connecting pod network endpoints to the host networking datapath.
- Applying network policy decisions.
- Looking up Kubernetes Service backends and performing load balancing.
- Forwarding, redirecting, or encapsulating packets.
- Collecting networking events used by Hubble.

An eBPF map is a kernel data structure shared with the programs that use it. Cilium uses maps to hold information such as endpoint, identity, service, and connection state. The Cilium agent maintains and updates the relevant state as Kubernetes objects and endpoints change.

This does not mean every aspect of Kubernetes networking is "inside eBPF". Kubernetes still provides the API objects and desired state. Cilium agents and the operator observe that state and program the kernel datapath accordingly.

### 2.2 Components observed in this lab

The 22 December 2026 cluster snapshot showed:

| Component | Workload type | Observed state |
|---|---|---|
| Cilium agent | DaemonSet | 3 desired, 3 ready; one agent on every node |
| Cilium Envoy | DaemonSet | 3 desired, 3 ready |
| Cilium Operator | Deployment | 2 replicas, 2 ready |
| Hubble Relay | Deployment | Running |
| Hubble UI | Deployment | Running; both UI containers ready |

The Cilium and Envoy DaemonSets run on the control plane and both workers. The control-plane node has a `NoSchedule` taint for ordinary application workloads, but infrastructure DaemonSets can tolerate the node taint and run there.

The Envoy DaemonSet is part of the installed Cilium deployment. Its presence does not by itself prove that the lab currently enforces any particular L7 policy; inspect the active policies and Helm values before making that claim.

## 3. Current Cilium configuration

The live Helm release is named `cilium` in namespace `kube-system`.

| Setting | Captured value |
|---|---|
| Helm release | `cilium` |
| Namespace | `kube-system` |
| Chart version | 1.20.2 |
| Application version | 1.20.2 |
| Routing mode | Tunnel |
| Tunnel protocol | VXLAN |
| IPAM mode | Cluster-pool |
| Cluster pod pool | `10.234.0.0/16` |
| Per-node pod allocation | `/24` |
| kube-proxy replacement | Enabled |
| Hubble | Enabled |
| Hubble Relay | Enabled |
| Hubble UI | Enabled |

The live pod IPs observed in the cluster, including addresses from the `10.234.0.x` and `10.234.2.x` ranges, are consistent with the Cilium pool.

The Kubernetes Service CIDR remains `10.233.0.0/18`. The Service CIDR and Cilium pod pool have different purposes and are not interchangeable.

### 3.1 Repository configuration versus live Helm configuration

The repository contains:

- `inventory/k8s-lab/group_vars/k8s_cluster/k8s-net-cilium.yml`
- `inventory/k8s-lab/group_vars/k8s_cluster/k8s-cluster.yml`

The rebuild branch replaces the mostly-commented Kubespray option reference with explicit values for the new Cilium-first profile. Those values define the intended new cluster configuration; they are not a byte-for-byte export of every effective Helm value from the previous 1.20.2 runtime.

The 22 December runtime evidence came from the previous cluster's live Helm release and Kubernetes resources. The rebuild branch now contains a Cilium-first Kubespray profile in `k8s-cluster.yml`, `k8s-net-cilium.yml`, and `versions.yml`. That profile describes the new target, not a complete export of every effective Helm value from the previous runtime.

**Runtime evidence gap:** a complete, sanitized export of every effective Helm value from the previous 1.20.2 live release was not preserved. The new rebuild uses Kubespray's declarative inventory rather than claiming to reproduce that old release byte-for-byte. For a future live Helm-managed deployment, capture and review its effective values separately; never assume that historical runtime defaults and the new Kubespray profile are identical.

## 4. Cilium IP address management: cluster-pool

The current Cilium IPAM mode is `cluster-pool`.

IPAM (IP Address Management) allocates addresses for pod endpoints. In cluster-pool mode, Cilium manages a cluster-wide pool and allocates a smaller pod CIDR block to each node. In this lab:

~~~text
Cluster pool:        10.234.0.0/16
Per-node allocation: /24

Example observed pod ranges:
  10.234.0.x
  10.234.2.x
~~~

A `/16` contains 65,536 IPv4 addresses in total. Dividing it into `/24` blocks yields 256 node-sized blocks before reserving addresses for network and operational use. A `/24` has 256 addresses, conventionally 254 usable host addresses.

The Cilium Operator coordinates IPAM and records allocated pod CIDRs in Cilium node resources. The per-node block gives the node a range from which pod addresses can be assigned.

The former Calico pool was `10.233.64.0/18`. The Cilium pool is a different range, `10.234.0.0/16`. This distinction matters when checking old NetworkPolicies, database access rules, or application allow-lists.

Do not change the IPAM mode or pod CIDR pool on a live cluster as an ordinary Helm values edit. Addressing changes affect pod interfaces and node routing; use a documented migration plan and preserve the necessary cluster and workload recovery information.

## 5. VXLAN tunnel routing

Cilium uses tunnel routing with VXLAN in this lab.

VXLAN (Virtual eXtensible LAN) is an overlay encapsulation protocol. When a pod on one Kubernetes node sends traffic to a pod on another node, the packet can be encapsulated inside an outer packet addressed between the node hosts. The receiving node decapsulates it and delivers the original pod packet to the destination endpoint.

Conceptually:

~~~text
Pod A on Worker 01
  10.234.0.x
      |
      | original pod packet
      v
Cilium / eBPF on Worker 01
      |
      | VXLAN encapsulation
      v
Outer packet between VM node addresses
  192.168.122.21  --->  192.168.122.22
      |
      | virtual network carries the outer packet
      v
Cilium on Worker 02
      |
      | VXLAN decapsulation
      v
Pod B on Worker 02
  10.234.2.x
~~~

The VM addresses belong to the libvirt guest network `192.168.122.0/24`. The pod addresses belong to Cilium's cluster-pool network `10.234.0.0/16`. VXLAN lets the pod network operate as an overlay across the node network without requiring the physical/home network to route every pod CIDR directly.

### 5.1 Why use an overlay here?

The three nodes are virtual machines on the same libvirt NAT network. VXLAN provides a straightforward way to connect pod networks across those VMs without building and maintaining direct routes for each pod subnet in the host or home router.

Overlay encapsulation adds an outer packet header, so it has overhead compared with some direct-routing designs. That overhead is one of the reasons CNI mode and tunnel configuration should be recorded when comparing performance.

The current configuration is not a proof that VXLAN is always faster or slower than Calico. Benchmark results must be interpreted with the rest of the workload and test environment in view.

## 6. kube-proxy replacement

The original Kubespray cluster used:

~~~yaml
kube_proxy_mode: ipvs
~~~

This selected kube-proxy in IPVS mode for the Calico stage. IPVS is a Linux kernel load-balancing facility that kube-proxy can use to implement Kubernetes Service virtual IPs and backend selection.

The later Cilium deployment enabled kube-proxy replacement. Cilium implements Kubernetes Service forwarding in its eBPF datapath, so the standalone kube-proxy component was removed during the transition.

The current distinction is:

| Stage | Service forwarding |
|---|---|
| Original Calico cluster | kube-proxy with IPVS |
| Current Cilium cluster | Cilium eBPF kube-proxy replacement |

A Kubernetes Service is still the same API abstraction: it provides a stable virtual address and selects backends through its associated endpoints. What changed is the datapath implementing service forwarding.

With Cilium kube-proxy replacement, Cilium programs the kernel to perform service lookup and backend selection. This can avoid parts of the traditional per-packet kube-proxy/iptables or IPVS path. The service API itself does not disappear.

The old Calico installation used kube-proxy in IPVS mode. The fresh Cilium-first rebuild instead sets `cilium_kube_proxy_replacement: true` and `kube_proxy_remove: true`; `kube_proxy_mode` is not the datapath used in that profile.

Verify the current service datapath rather than assuming it from an inventory file:

~~~bash
cilium status -n kube-system
kubectl get pods -n kube-system -o wide | grep -E 'cilium|kube-proxy'
kubectl get daemonset -n kube-system
kubectl get configmap cilium-config -n kube-system -o yaml
~~~

The captured transition history and node state indicate kube-proxy was removed. The Cilium Helm release must continue to have kube-proxy replacement enabled for this design.

## 7. Calico-to-Cilium migration history

The migration was performed as a learning exercise, and the final working procedure was not a clean remove-first sequence.

### 7.1 Before migration

Calico was already installed by Kubespray and had been used for the first WorkSync benchmark campaign.

The original cluster network settings recorded in Kubespray were:

| Setting | Original Calico value |
|---|---|
| CNI | Calico |
| Pod CIDR | `10.233.64.0/18` |
| Per-node pod prefix | `/24` |
| Service CIDR | `10.233.0.0/18` |
| kube-proxy | IPVS |

Before the Cilium migration, backup and inspection work preserved important cluster state. The backup directory structure includes:

- Kubernetes node, workload, Service, ConfigMap, and network policy exports.
- StorageClass, PersistentVolume, and PersistentVolumeClaim exports.
- Helm release information.
- A pre-migration VM disk and libvirt domain XML set dated 17 December 2026.
- Supporting LINSTOR persistence-test data.

Some backup files contain credentials, populated Secret data, database information, or other sensitive content. They are not reproduced in this guide and must not be committed to the public repository.

### 7.2 First attempt: Helm while Calico was still present

The operator first attempted to install Cilium using Helm while Calico was still present in the cluster. This attempt encountered problems.

The exact failing Helm values, command flags, error messages, and intermediate resource state have not been fully reconstructed from the retained repository files. This guide therefore does not invent a failed command or claim a specific failure cause.

Running two CNI configurations during a transition can leave ambiguity about which plugin owns pod networking, which CNI configuration is selected for new pods, and which plugin's routes or datapath are expected to handle traffic. A migration needs an explicit plan for those states.

### 7.3 Kubespray-based transition and cleanup

After the first Helm attempt encountered problems, Kubespray was used for the Cilium transition instead. The later cleanup included removing Calico remnants and removing kube-proxy because the selected Cilium configuration used kube-proxy replacement.

The final observed state on 22 December 2026 was:

- Cilium DaemonSet running on all three nodes.
- Cilium Envoy DaemonSet running on all three nodes.
- Cilium Operator Deployment at 2/2 ready.
- Hubble Relay and UI running.
- Cilium CRDs present.
- CNI configuration file `05-cilium.conflist` on each node.
- No Calico/Tigera workloads or CRDs in the captured API output.
- No Calico CNI configuration file shown in the captured `/etc/cni/net.d` directory listing.
- kube-proxy removed from the active service datapath.

This describes the final observed state and the high-level migration story. It does not provide a safe generic procedure for migrating a different running cluster.

### 7.4 Why the migration backup matters

The pre-migration copy was important because CNI replacement changes a core part of Kubernetes networking. The backup set provides multiple recovery references:

- VM disk images and libvirt XML preserve the node-machine state at the pre-migration point.
- Kubernetes resource exports help identify workload, Service, storage, and policy configuration.
- Helm release information records installed chart metadata.
- Storage exports provide an inventory of persistent data claims and volumes.

A resource export is not automatically a complete backup of the data inside a PersistentVolume. The VM images, Kubernetes manifests, and application/database backups serve different purposes and should not be treated as interchangeable.

## 8. Hubble: network observability

Hubble is the observability layer associated with Cilium. It consumes flow visibility provided by the Cilium agents and makes that information available for inspection.

Hubble helps answer questions such as:

- Which pod initiated a connection?
- Which destination pod or Service was selected?
- Was the flow forwarded or dropped?
- Which protocol or port was involved?
- Does a failed application request correspond with a dropped or denied network flow?

### 8.1 Hubble components

~~~text
Cilium agent on each node
      |
      | Hubble server embedded in agent
      | local flow events and gRPC API
      v
Hubble Relay
      |
      | aggregates access to Hubble servers
      v
Hubble CLI / Hubble UI
      |
      +---- flow queries
      +---- service dependency views
      +---- source/destination inspection
~~~

- **Hubble server:** runs as part of the Cilium agent on each node and exposes flow information.
- **Hubble Relay:** connects to Hubble servers across nodes and provides a cluster-wide view.
- **Hubble CLI:** queries flow data from a local server or Relay.
- **Hubble UI:** presents network communication and service relationships visually.

The current installation has Hubble enabled, with Relay and UI running.

### 8.2 Hubble metrics

The Cilium/Hubble configuration history for this lab records metrics for categories including:

- DNS
- Dropped flows
- TCP
- Flow events
- ICMP
- HTTP

These metrics describe observed network behaviour; they are not the same as Kubernetes CPU/memory resource metrics from Metrics Server. Cilium metrics, Hubble metrics, and Kubernetes resource metrics answer different questions.

The current runtime snapshot confirms Hubble and its Relay/UI components are running. For the exact set of currently enabled Hubble metric endpoints and Prometheus scrape configuration, inspect the live Helm values and Services instead of assuming every historical metric option remains enabled.

### 8.3 Hubble during the benchmark runs

Hubble was temporarily disabled during the Cilium benchmark work to reduce observability overhead. After the benchmark work, Hubble, Relay, UI, and metrics were enabled again through a Cilium Helm upgrade.

This is an important experimental condition: the Cilium benchmark runs were performed with Hubble disabled during the test period, while the current environment has Hubble enabled. Observability components can consume CPU, memory, and network resources, so their state needs to be recorded alongside each benchmark run.

## 9. Inspect and operate the current Cilium release

The following commands are for inspection. They do not install, upgrade, or remove Cilium.

### 9.1 Helm release and revision

~~~bash
helm list -n kube-system
helm history cilium -n kube-system
helm status cilium -n kube-system
~~~

The captured release was named `cilium`, in `kube-system`, with chart and application version 1.20.2.

### 9.2 Read the effective Helm values

~~~bash
helm get values cilium -n kube-system
helm get values cilium -n kube-system --all
~~~

The first command reports values supplied to the release; the second also includes chart defaults. Review the output before sharing it. Do not publish credential-bearing values, certificates, private keys, or any secret content.

For the current cluster, pay particular attention to:
- `routingMode`
- `tunnelProtocol`
- `ipam.mode`
- `ipam.operator.clusterPoolIPv4PodCIDRList`
- `ipam.operator.clusterPoolIPv4MaskSize`
- `kubeProxyReplacement`
- `hubble.enabled`
- `hubble.relay.enabled`
- `hubble.ui.enabled`
- `hubble.metrics.enabled`
- `prometheus.enabled`

The live values should be compared with any proposed values file before an upgrade.

### 9.3 Agent and operator health

~~~bash
cilium status -n kube-system

kubectl get pods -n kube-system -o wide | grep -E 'cilium|hubble'
kubectl get daemonsets -n kube-system | grep -E 'cilium'
kubectl get deployments -n kube-system | grep -E 'cilium|hubble'
~~~

Expected shape in the captured lab:
- One Cilium agent per Kubernetes node.
- One Envoy pod per node.
- Two Cilium Operator replicas.
- Hubble Relay and Hubble UI deployments.

### 9.4 Pod address allocation and Cilium node state

~~~bash
kubectl get ciliumnodes
kubectl get ciliumnodes -o yaml
kubectl get pods -A -o wide
~~~

The CiliumNode resources expose node-level Cilium state, including pod CIDR allocation. Check that the assigned blocks belong to the configured Cilium pool and do not overlap the VM network or Kubernetes Service CIDR.

### 9.5 Cilium resources and network policies

~~~bash
kubectl get crds | grep cilium
kubectl get ciliumnetworkpolicies,ciliumclusterwidenetworkpolicies -A
kubectl get networkpolicies -A
~~~

Cilium provides Cilium-specific policy resources in addition to Kubernetes NetworkPolicy. The existence of a Cilium CRD does not mean a policy of that kind is currently applied.

When investigating connectivity, distinguish:
- Kubernetes NetworkPolicy objects.
- CiliumNetworkPolicy objects.
- CiliumClusterwideNetworkPolicy objects.
- Network rules embedded in application or database configuration, such as PostgreSQL host-based authentication.

### 9.6 Hubble flow inspection

With the Hubble CLI connected to the cluster's Relay, useful inspection patterns include:

~~~bash
hubble status
hubble observe --last 20
hubble observe --verdict DROPPED --last 50
hubble observe --namespace employee-benchmark --last 50
~~~

Command availability and flags depend on the installed Hubble CLI version and connection configuration. These examples are inspection patterns; confirm the CLI help if an option differs.

Hubble can help identify whether a request reached the intended destination or was dropped at the networking layer. It cannot by itself prove that the application handler, database query, or business logic succeeded.

## 10. Cilium benchmark integration

The WorkSync benchmark project keeps Calico and Cilium result archives separate:

~~~text
projects/employee-management-benchmark/benchmarks/results/
├── calico/
│   ├── django/
│   └── go/
└── cilium/
    ├── django/
    └── go/
~~~

The benchmark runner in `projects/employee-management-benchmark/benchmarks/benchmark.sh` sets:

~~~bash
CNI="cilium"
~~~

It verifies that the Cilium DaemonSet exists before running Cilium-labelled tests. It records the CNI, backend, cache mode, workload profile, virtual-user count, duration, Git commit, Helm revision, frontend URL, application pod node, and pod inventory in each run's metadata.

The runner can test Django, Go, or both. When both are selected, they run sequentially, not concurrently. It also configures the selected backend's cache mode and waits for the Deployment rollout before executing the workload. For cache-enabled runs, it checks that at least two Redis HA pods are ready.

### 10.1 Test profiles

| Profile | Load shape | Duration |
|---|---:|---:|
| Smoke | 1 VU | 10 seconds |
| Baseline | 5 VUs | 60 seconds |
| Load 20 | 20 VUs | 120 seconds |
| Load 50 | 50 VUs | 120 seconds |
| Stress | 125 VUs | 195 seconds |
| Spike | Up to 100 VUs | 165 seconds |
| Soak | 20 VUs | 30 minutes |
| Breakpoint | Up to 150 VUs | 255 seconds |
| Availability | 1 VU | 30 minutes |
| Downtime/recovery | 1 VU | 8 minutes |

The runner stores each run under a timestamped directory below the relevant CNI/backend/cache/profile path.

### 10.2 Conditions to record for a fair CNI comparison

A CNI comparison is only meaningful when the application and infrastructure conditions are also understood. The benchmark project was designed to keep several factors stable:

- Same WorkSync application workflows for Django and Go.
- Separate but functionally corresponding backend deployments.
- A declared cache-enabled or cache-disabled mode.
- Sequential execution when testing both backends.
- Application pod placement recorded in run metadata.
- Git commit and Helm release revision recorded for each run.
- Pod inventory saved alongside the k6 summaries.
- Hubble temporarily disabled during the Cilium benchmark runs to reduce observability overhead, then enabled again afterwards.

The historical Calico tests were run before Metrics Server was available. Therefore, CPU/memory usage from the Calico campaign cannot be compared directly with Cilium resource metrics as though both campaigns had the same telemetry.

The benchmark design intended to keep application pods on Worker 01 and PostgreSQL primary on Worker 01, with the replica on Worker 02. The latest Patroni snapshot can have a different leader placement. Verify current application placement, Redis pod placement, and Patroni roles before a new run.

Do not interpret an application-level difference as a pure CNI effect without considering:
- Database primary/replica placement.
- Redis placement and cache mode.
- Node resource pressure and pod restarts.
- Hubble and other observability components.
- Metrics collection availability.
- Benchmark run date, code commit, chart revision, and test profile.

### 10.3 The Cilium benchmark runner

From the repository root:

~~~bash
cd /mnt/k8s-lab/kubernetes-infrastructure-lab/projects/employee-management-benchmark/benchmarks

# Example read-only inspection of supported arguments:
sed -n '1,120p' benchmark.sh
~~~

The runner itself changes application Deployment environment variables to select cache mode and, for its downtime profile, can request a controlled API Deployment restart after explicit confirmation. Review the script before running it. The downtime profile is not a read-only network diagnostic.

Full benchmark instructions and results belong in the [Employee Management Benchmark documentation](../employee-management-benchmark/README.md) and its reports.

## 11. Common troubleshooting approach

When a pod cannot connect to another pod or Service, do not immediately assume that the CNI is at fault. Work from Kubernetes object state toward node datapath state.

### 11.1 Check Kubernetes objects

~~~bash
kubectl get nodes -o wide
kubectl get pods -A -o wide
kubectl get services -A
kubectl get endpointslices -A
kubectl get networkpolicies -A
~~~

Check that:
- Both source and destination pods are Running and Ready.
- The destination Service selects the intended pods.
- EndpointSlices list the expected ready backends.
- No applicable Kubernetes or Cilium policy unexpectedly denies the flow.

### 11.2 Check Cilium

~~~bash
cilium status -n kube-system
kubectl get pods -n kube-system -o wide | grep cilium
kubectl logs -n kube-system daemonset/cilium --tail=100
~~~

The Cilium agent logs and status can reveal agent startup, API connectivity, endpoint, or datapath problems. When the problem is node-specific, identify which Cilium agent runs on that node before reading logs.

### 11.3 Check routes, interfaces, and CNI files on a node

~~~bash
ip -br link
ip -br address
ip route
sudo find /etc/cni/net.d -maxdepth 1 -type f -printf '%f\\n'
~~~

In this lab, the current CNI configuration file observed on each node was:

~~~text
05-cilium.conflist
~~~

Do not delete CNI files or eBPF state as a troubleshooting shortcut. The CNI configuration determines how the container runtime invokes the network plugin for new pods, and manually deleting it can make networking worse.

### 11.4 Use Hubble to check the flow

When Hubble is enabled and Relay is available, inspect the relevant namespace, source pod, destination, and verdict. A dropped flow points toward a network policy or datapath issue; a forwarded flow means the packet passed that observed Cilium path, but does not prove that the receiving application accepted or processed it.

## 12. Important configuration drift and rebuild warnings

The previous cluster's historical install and runtime snapshot must be distinguished from the new rebuild target.

| Item | Original Calico phase | Previous runtime snapshot (22 Dec 2026) | New rebuild target |
|---|---|---|---|
| Kubernetes | 1.36.4 | 1.36.4 | 1.36.4 (explicitly pinned) |
| CNI | Calico | Cilium 1.20.2 | Cilium 1.20.6 |
| Pod pool | `10.233.64.0/18` | `10.234.0.0/16` | `10.234.0.0/16` |
| Per-node allocation | `/24` | `/24` | `/24` |
| Service CIDR | `10.233.0.0/18` | `10.233.0.0/18` | `10.233.0.0/18` |
| Service datapath | kube-proxy / IPVS | Cilium kube-proxy replacement | Cilium kube-proxy replacement; kube-proxy omitted |

Some older application/database configuration still contains Calico-era pod CIDR references. The Patroni PostgreSQL host-based authentication rules are one known example. Such rules need review against the actual Cilium pod network before rebuilding or changing the cluster.

The new Kubespray inventory is the declarative source for the selected rebuild profile, but does not reproduce every effective value from the previous Helm-managed runtime. Before changing that profile or adopting it for another cluster:

1. Read the current Helm release metadata and effective values.
2. Save a reviewed, non-sensitive values file in the repository.
3. Confirm the required Cilium version and compatible Kubernetes version.
4. Confirm IPAM pool and per-node mask.
5. Confirm VXLAN tunnel mode and node-to-node transport reachability.
6. Confirm kube-proxy replacement settings and API server reachability.
7. Confirm Hubble, Relay, UI, and metrics settings.
8. Review existing NetworkPolicies and application/database CIDR allow-lists.
9. Back up Kubernetes resources and persistent application data using appropriate methods.
10. Use a tested migration/rollback plan rather than applying the historical Helm attempt directly.

## 13. Key lessons from the Cilium work

1. **A CNI is part of the cluster foundation.** Replacing it changes pod networking, IP allocation, node datapaths, and often Service forwarding.
2. **An eBPF datapath changes where networking work is performed.** Cilium programs the Linux kernel rather than relying on kube-proxy as the Service datapath.
3. **IPAM and routing are separate configuration choices.** This cluster uses cluster-pool IPAM to allocate pod CIDRs and VXLAN to carry traffic between nodes.
4. **kube-proxy replacement must be deliberate.** The old IPVS configuration is historical; the live Cilium release owns Service forwarding.
5. **Observability changes the system under test.** Hubble was disabled during the Cilium benchmark campaign and restored afterward; that condition belongs in the benchmark record.
6. **Backups must be planned before network changes.** VM images and Kubernetes resource exports provide different forms of recovery information; neither alone replaces application data backups.
7. **Keep runtime evidence separate from desired state.** The inventory pins the new Kubespray-managed rebuild configuration. If the previous live Helm release is ever restored or managed directly with Helm, capture its effective values separately instead of treating them as equivalent to the new profile.
8. **Do not infer application health from network health alone.** A forwarded Hubble flow does not prove application logic or database work completed successfully.

## 14. Official references

The following Cilium documentation covers the concepts used in this lab:

- [Cilium introduction and architecture](https://docs.cilium.io/en/stable/overview/intro/)
- [Cilium component overview](https://docs.cilium.io/en/stable/overview/component-overview/)
- [Installation with Helm](https://docs.cilium.io/en/stable/installation/k8s-install-helm/)
- [Cluster-pool IPAM](https://docs.cilium.io/en/stable/network/kubernetes/ipam-cluster-pool/)
- [Kubernetes without kube-proxy](https://docs.cilium.io/en/stable/network/kubernetes/kubeproxy-free/)
- [Hubble setup and observability](https://docs.cilium.io/en/stable/gettingstarted/hubble_setup/)
- [Cilium metrics](https://docs.cilium.io/en/stable/observability/metrics/)
- [Kubespray repository](https://github.com/kubernetes-sigs/kubespray)

The previous captured chart was 1.20.2. The new rebuild target pins Cilium 1.20.6. When operating either environment, select documentation and release notes appropriate to the version actually installed rather than assuming that defaults are identical.
