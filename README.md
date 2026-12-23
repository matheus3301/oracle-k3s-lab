# Oracle K3s Lab

This repository holds a single-node K3s lab for Kubernetes administration practice. The Oracle Cloud infrastructure is in [terraform/](terraform/). The [kubernetes/](kubernetes/) directory holds the Helmfile and manifests by namespace.

## Architecture

| Resource | Configuration |
| --- | --- |
| Compute | k3s-lab-01, Ubuntu 24.04 ARM64, Ampere A1 Flex, 2 OCPUs, 12 GB RAM, 50 GB balanced boot volume |
| VCN | k3s-lab-vcn, 10.70.0.0/16, São Paulo |
| Private subnet | k3s-lab-private, `10.70.20.0/24`, with the K3s VM, private NLB, Bastion endpoint, and outbound IPv4 through the NAT Gateway |
| Public subnet | k3s-lab-public, `10.70.10.0/24`, with the public NLB and a route to the Internet Gateway |
| Administration | OCI Bastion for bootstrap. OpenSSH over the existing Tailscale tailnet after enrollment |
| [Public ingress](#add-public-istio-ingress) | Public NLB on TCP 80 and 443, with HTTPS terminated by the Istio `public` Gateway |
| [Private ingress](#add-private-istio-ingress) | Tailscale route `10.70.20.10/32` to the private NLB on TCP 80 and 443. Cloudflare DNS returns the private VIP |

The VM has a private IP, requires IMDSv2, and uses the OCI-managed default boot-volume encryption at rest with paravirtual encryption in transit. The instance security group allows SSH from the Bastion endpoint. The Bastion accepts connections from a single workstation IPv4 address. The Kubernetes API is reached through the tailnet. The public subnet has an empty security list. Enabling an NLB listener adds access only on its public port, with backend rules bound to the NLB security group.

The shape and volume fit the published Always Free allowance in an eligible São Paulo home-region tenancy with sufficient remaining quota. The Oracle API checks physical Ampere capacity when it launches the instance. [Always Free limits](https://docs.oracle.com/en-us/iaas/Content/FreeTier/freetier_topic-Always_Free_Resources.htm#compute)

### VCN and subnet layout

```mermaid
flowchart TB
    Internet["Internet"]
    Workstation["Administrator workstation"]
    Bastion["OCI Bastion service"]

    subgraph VCN["OCI São Paulo · k3s-lab-vcn · 10.70.0.0/16"]
        IGW["Internet Gateway"]
        NAT["NAT Gateway"]

        subgraph Public["Public subnet · 10.70.10.0/24"]
            PublicRoute["Public route table"]
            PublicNLB["Public Network Load Balancer"]
        end

        subgraph Private["Private subnet · 10.70.20.0/24"]
            PrivateRoute["Private route table"]
            PrivateNLB["Private Network Load Balancer · 10.70.20.10"]
            Node["k3s-lab-01 · private VNIC<br/>K3s, Istio, and Tailscale subnet router"]
            Endpoint["Bastion private endpoint"]
        end
    end

    Internet --> IGW --> PublicNLB
    PublicRoute -. "Default route" .-> IGW
    PrivateRoute -. "Default route" .-> NAT
    Node -->|Outbound internet| NAT --> Internet
    Workstation -->|SSH bootstrap| Bastion --> Endpoint -->|TCP 22| Node
    Workstation -->|Tailscale administration| Node
```

### Public and private request paths

Cloudflare proxies the public hostname to the public NLB. The DNS-only private hostname resolves to the private VIP, and clients use the approved Tailscale host route to reach it.

```mermaid
flowchart LR
    Browser["Public browser"]
    DNS["Cloudflare DNS"]
    Proxy["Cloudflare proxy"]
    PublicNLB["Public NLB<br/>TCP 80 and 443"]
    Tailnet["Tailscale client"]
    Router["Subnet router on k3s-lab-01"]
    PrivateNLB["Private NLB<br/>10.70.20.10"]

    subgraph Cluster["K3s on k3s-lab-01"]
        Public["Istio public Gateway<br/>NodePorts 30080 and 30443"]
        Private["Istio private Gateway<br/>NodePorts 31080 and 31443"]
        HelloPublic["hello-public namespace<br/>Nginx"]
        HelloPrivate["hello-private namespace<br/>Nginx"]
    end

    Browser -. "hello-public.javazap.dev" .-> DNS
    Browser -->|HTTP or HTTPS| Proxy --> PublicNLB --> Public
    Public -->|hello-public.javazap.dev| HelloPublic
    Tailnet -. "hello-private.javazap.dev" .-> DNS
    Tailnet -->|Tailnet tunnel| Router -->|10.70.20.10/32| PrivateNLB
    PrivateNLB -->|TCP 80 and 443| Private -->|hello-private.javazap.dev| HelloPrivate
```

## Terraform pull requests with Atlantis

The repository owner can request a real Oracle Terraform plan with `atlantis plan -p oracle-k3s-lab` on a same-repository PR to `main`. Atlantis reads the live state from PostgreSQL and refreshes OCI through a read-only identity. GitHub shows the plan result as a check while the plan details stay in Atlantis. See the [public verification PR](https://github.com/matheus3301/oracle-k3s-lab/pull/7) and the [Atlantis runbook](setup/services/atlantis.md).

## Terraform files

Terraform loads these files from a single root and manages them in the same state.

| File | Resources |
| --- | --- |
| [`vcn.tf`](terraform/vcn.tf) | VCN, Internet Gateway, and NAT Gateway |
| [`subnets.tf`](terraform/subnets.tf) | Public and private subnets |
| [`route_tables.tf`](terraform/route_tables.tf) | Default routes for both subnets |
| [`network_security.tf`](terraform/network_security.tf) | Subnet security lists, network security groups, and their rules |
| [`load_balancers.tf`](terraform/load_balancers.tf) | Both NLBs, TCP listeners, backend sets, and backends |
| [`compute.tf`](terraform/compute.tf) | Ampere VM and its image and availability domain lookups |
| [`bastion.tf`](terraform/bastion.tf) | OCI Bastion for SSH bootstrap |
| [`iam.tf`](terraform/iam.tf) | Optional OCI administrator signing key registration |
| [`moved.tf`](terraform/moved.tf) | State address migrations for the private listeners and security rules |

## Review and deploy

Use Terraform 1.17.x and the locked Oracle provider. The OCI state lives in the dedicated PostgreSQL database `atlantis`, under the `oracle_k3s_lab` schema. PostgreSQL advisory locks serialize operations on this state. Load the workstation's backend settings from its private configuration before running `terraform init`. Keep saved plans on a private, encrypted filesystem. The [Atlantis runbook](setup/services/atlantis.md) covers backend access and the GitHub App setup.

From the repository root, configure a local OCI CLI profile with a short-lived security token. Create `terraform.tfvars` from the example for a new checkout.

```sh
oci session authenticate --region sa-saopaulo-1 --profile-name K3S_LAB
cd terraform
cp terraform.tfvars.example terraform.tfvars
export TF_VAR_ssh_public_key="$(cat ~/.ssh/id_ed25519.pub)"
```

In the local `terraform.tfvars` file, enter the tenancy OCID and the workstation's current public IPv4 address with a `/32` suffix. A preconfigured OCI API key profile also works by setting `oci_auth = "APIKey"` and `oci_profile` to that profile. Keep OCI credentials, SSH private keys, and Tailscale credentials outside Terraform. [OCI provider authentication](https://docs.oracle.com/en-us/iaas/Content/dev/terraform/configuring.htm)

To register an administrative API signing key with Terraform, set `admin_api_signing_key` in the local variables file with the existing administrator's `user_ocid` and the `public_key_path` to its RSA public PEM. Bootstrap the registration with an authenticated administrator session. After the key is registered, configure the local `K3S_LAB_ADMIN` profile with its private key and select that profile for `APIKey` authentication. Terraform tracks the public registration and protects it from accidental removal. The private key belongs in the local OCI directory. [OCI API signing keys](https://docs.oracle.com/en-us/iaas/Content/API/Concepts/apisigningkey.htm)

```sh
terraform init
terraform fmt -check -recursive
terraform validate
terraform test
terraform plan -out=lab.tfplan
terraform show lab.tfplan
```

Review the saved plan and confirm the tenancy, shape, quota, and planned additions before running `terraform apply lab.tfplan`. The tests use a mocked provider. A real plan checks authenticated OCI reads, and a real apply checks provisioning and capacity.

The VM starts from the newest matching Ubuntu 24.04 ARM64 platform image, or from `ubuntu_image_ocid` if supplied. Routine publication of new images does not replace an existing lab. For an intentional rebuild, review a plan with `-replace=oci_core_instance.lab`, then apply the saved plan.

## Daily Ampere retry

The local Codex automation calls `automation/try_ampere.py` using the `K3S_LAB_AUTOMATION` OCI signing profile, Terraform 1.17.2 from mise, and the initialized OCI backend. An active retry job needs the workstation's PostgreSQL environment before running any Terraform commands. The script checks Ampere capacity in São Paulo and the tenancy's compute and storage inventory, then applies a saved plan only if its sole infrastructure change is creation of the approved private VM. After the script verifies that the VM is running, Codex sends a Bark notification and records its delivery locally. Use `automation/try_ampere.py --check` with Python 3 to verify the profile and plan without applying.

## Local checks

Run these checks from the repository root after `terraform -chdir=terraform init`:

```sh
terraform -chdir=terraform fmt -check -recursive
terraform -chdir=terraform validate
terraform -chdir=terraform test
tflint --chdir=terraform
trivy config --exit-code 1 --skip-dirs terraform/.terraform terraform
checkov -d terraform --framework terraform
```

The scoped Checkov exceptions cover empty subnet ingress lists and stateful ingress rules. The empty lists keep subnet-wide ingress closed, and the instance and NLB network security groups define permitted connections. Stateful rules track response traffic. [OCI security rules](https://docs.oracle.com/en-us/iaas/Content/Network/Concepts/securityrules.htm)

## First SSH connection

1. In the OCI Console, open the Bastion identified by the `bastion_ocid` output. Create a 30-minute **SSH port forwarding session** targeting the `instance_private_ip` output on TCP port 22. Supply the public key for the Bastion session and use the Console's generated SSH tunnel command.
2. Through that tunnel, sign in as `ubuntu` with the VM's SSH key. Install Tailscale, run `sudo tailscale up`, and open its authentication link to add the host to the existing tailnet.
3. Verify that OpenSSH from the Mac reaches the host's Tailscale address. Let the temporary Bastion session expire. Update `bastion_client_cidr` in Terraform if the workstation's public IPv4 changes and you need recovery access.

[OCI SSH port forwarding](https://docs.oracle.com/en-us/iaas/Content/Bastion/Tasks/create-session-port-forwarding.htm) · [Install Tailscale on Linux](https://tailscale.com/docs/install/linux)

## Install K3s

Before running the K3s installer, set `tls-san` in `/etc/rancher/k3s/config.yaml` to include the VM's Tailscale DNS name and IP. Copy the versioned [server configuration](setup/k3s/config.yaml) to `/etc/rancher/k3s/config.yaml.d/10-disable-traefik.yaml` on the VM. It disables the packaged Traefik ingress controller. [K3s installer](https://docs.k3s.io/quick-start)

```sh
sudo install -D -m 0600 setup/k3s/config.yaml /etc/rancher/k3s/config.yaml.d/10-disable-traefik.yaml
```

K3s uses bundled containerd. Since K3s v1.37, the bundled Gateway API CRDs are installed independently of Traefik. [K3s configuration files](https://docs.k3s.io/installation/configuration#configuration-file) · [K3s Gateway API](https://docs.k3s.io/networking/networking-services#gateway-api)

## Access the K3s cluster

From a workstation connected to the tailnet, use the `k3s-lab-01` context and a compatible `kubectl` client.

```sh
kubectl --context k3s-lab-01 get nodes
```

To set up another workstation, copy the admin kubeconfig from `/etc/rancher/k3s/k3s.yaml` through SSH, set its server to the VM's Tailscale DNS name on HTTPS port 6443, and import it as the `k3s-lab-01` context. Keep this credential private and refresh the workstation's copy before its client certificate expires. [K3s cluster access](https://docs.k3s.io/cluster-access)

## Add public Istio ingress

The public smoke test serves the [Hello Public application](kubernetes/manifests/hello-public/) at `https://hello-public.javazap.dev/`. Istio terminates TLS and redirects HTTP requests for that hostname to HTTPS. The gateway accepts routes from namespaces labeled `k3s-lab-ingress: public`.

Set `ingress_node_ports` in the local Terraform variables file.

```hcl
ingress_node_ports = {
  http  = 30080
  https = 30443
}
```

Terraform configures one public NLB with TCP listeners on ports 80 and 443 and a TCP health check per backend. Run `terraform output -raw network_load_balancer_public_ip` in `terraform/` and match the result to the target annotation in the [public Gateway](kubernetes/manifests/istio-system/public-Gateway.yaml). Update that annotation if the NLB's public IP changes. [OCI NLB backends](https://docs.oracle.com/en-us/iaas/Content/NetworkLoadBalancer/BackendServers/backend-server-management.htm)

Sync the Cloudflare Secrets and install [ExternalDNS](kubernetes/#externaldns). Once the [shared wildcard certificate](#shared-wildcard-tls) is ready, apply the [gateway ConfigMap](kubernetes/manifests/istio-system/public-gateway-ConfigMap.yaml), the public Gateway, and the Hello Public manifests. ExternalDNS publishes the hostname from the HTTPS route. [Istio secure gateways](https://istio.io/latest/docs/tasks/traffic-management/ingress/secure-ingress/)

To roll back the HTTPS listener, remove the redirect route and review a Terraform plan with only the `http` NodePort mapping. Setting the map back to `{}` removes the NLB and its ingress rules while retaining the VCN, subnets, Bastion, and VM. For a full teardown, review a separate `terraform plan -destroy -out=destroy.tfplan`, including the VM and its boot volume, before applying it. Keep the plan and state private.

## Add private Istio ingress

The private ingress uses `10.70.20.10` in the private OCI subnet. The NLB forwards TCP ports 80 and 443 to Istio NodePorts `31080` and `31443`. Its listeners accept traffic from the VCN security group of the node that runs the Tailscale subnet router. The backend accepts traffic from the private NLB security group. Tailscale uses subnet SNAT, and the NLB uses full NAT for the backend on the same node. Both ingress paths and the subnet router depend on that node. [OCI NLB modes](https://docs.oracle.com/en-us/iaas/Content/NetworkLoadBalancer/introduction.htm) · [Tailscale subnet routers](https://tailscale.com/docs/features/subnet-routers)

1. Set `enable_private_ingress = true` in the local Terraform variables. Review and apply the plan. Run `terraform output -raw private_ingress_route` in `terraform/` to obtain `10.70.20.10/32`.
2. Once the [shared wildcard certificate](#shared-wildcard-tls) reports `Ready`, apply [the private Gateway ConfigMap](kubernetes/manifests/istio-system/private-gateway-ConfigMap.yaml), [the private Gateway](kubernetes/manifests/istio-system/private-Gateway.yaml), and the [Hello Private manifests](kubernetes/manifests/hello-private/). Wait for the Gateway to report `Programmed`.
3. Copy the versioned [IPv4 forwarding config](setup/tailscale/99-k3s-lab-subnet-router.conf) to `/etc/sysctl.d/` on `k3s-lab-01` and load it with `sudo sysctl -p /etc/sysctl.d/99-k3s-lab-subnet-router.conf`. Advertise `10.70.20.10/32` with `sudo tailscale set --advertise-routes=10.70.20.10/32`. If the router has existing route advertisements, include them in the comma-separated value because this flag replaces the route list.
4. Approve the `/32` for `k3s-lab-01` in the Tailscale admin console. Grant the intended clients access to TCP 80 and 443 on the VIP. Clients accept subnet routes to reach the private hostname.
5. When [ExternalDNS](kubernetes/#externaldns) reconciles the HTTPS route, Cloudflare publishes `hello-private.javazap.dev` as a DNS-only `A` record for `10.70.20.10`. The route's `k3s-lab-dns: public` label opts into public DNS publication. The `private` Gateway and its private VIP control the traffic path. [Cloudflare DNS-only records](https://developers.cloudflare.com/dns/proxy-status/) · [Tailscale DNS rebinding protection](https://tailscale.com/docs/reference/faq/dns-rebinding)

For rollback, remove the private route and Gateway manifests, withdraw the private `/32` from the subnet router, and review a Terraform plan with `enable_private_ingress = false`. Remove stale `A` and ownership `TXT` records in Cloudflare because ExternalDNS uses the `upsert-only` policy.

## Shared wildcard TLS

Apply the [Let's Encrypt issuer](kubernetes/manifests/cert-manager/letsencrypt-javazap-ClusterIssuer.yaml) and [wildcard Certificate](kubernetes/manifests/istio-system/javazap-dev-wildcard-Certificate.yaml) using the synced Cloudflare DNS-01 token. cert-manager manages one `*.javazap.dev` certificate in `istio-system/javazap-dev-wildcard-tls`. Both Gateways reference that Secret on their `https` listener. The certificate covers single-label subdomains of `javazap.dev`. [cert-manager DNS-01](https://cert-manager.io/docs/configuration/acme/dns01/) · [Let's Encrypt wildcard challenges](https://letsencrypt.org/docs/challenge-types/#dns-01-challenge)

Label an application's namespace with `k3s-lab-ingress: public` or `k3s-lab-ingress: private`. Set its exact hostname on the `HTTPRoute` and attach it to the corresponding Gateway's `https` section. Label the route `k3s-lab-dns: public` to let ExternalDNS publish its Gateway's address in Cloudflare. Set `external-dns.kubernetes.io/cloudflare-proxied` to `"true"` on public HTTPS routes and `"false"` on private HTTPS routes. The wildcard certificate and DNS records have separate lifecycles. Let's Encrypt logs the wildcard in public Certificate Transparency logs. [ExternalDNS for Gateway API](https://kubernetes-sigs.github.io/external-dns/v0.24.0/docs/sources/gateway-api/) · [Gateway API TLS](https://gateway-api.sigs.k8s.io/guides/tls/) · [Let's Encrypt Certificate Transparency](https://letsencrypt.org/docs/ct-logs/)

## Check both ingress paths

The Nginx pages give each Gateway a distinct response to check.

| Route | Expected heading | Kubernetes manifests |
| --- | --- | --- |
| [Public HTTPS](https://hello-public.javazap.dev/) | Hello Public | [`hello-public`](kubernetes/manifests/hello-public/) |
| [Private HTTPS over Tailscale](https://hello-private.javazap.dev/) | Hello Private | [`hello-private`](kubernetes/manifests/hello-private/) |
| [Private IP diagnostic over Tailscale](http://10.70.20.10/hello-private) | Hello Private | [`hello-private`](kubernetes/manifests/hello-private/) |

Each hostname returns HTTP 200 on its Gateway and HTTP 404 when sent to the other Gateway. Connect to the tailnet and accept subnet routes before opening the private URL.
