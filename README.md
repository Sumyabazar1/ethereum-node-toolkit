# ethereum-node-toolkit

Terraform + Ansible toolkit for provisioning a production-grade Ethereum full node (Geth execution client + Lighthouse consensus client) on AWS bare-metal.

## Architecture

```
                  ┌─────────────────────────────────────────────┐
                  │  AWS  (us-east-1 or your chosen region)     │
                  │                                             │
                  │  ┌──────────────────────────────────────┐  │
                  │  │  EC2 r6i.2xlarge  (Ubuntu 22.04)     │  │
                  │  │                                       │  │
                  │  │  ┌─────────────┐  ┌───────────────┐  │  │
                  │  │  │    Geth     │  │  Lighthouse   │  │  │
                  │  │  │ (execution) │  │  (consensus)  │  │  │
                  │  │  │  :30303 P2P │  │  :9000 P2P    │  │  │
                  │  │  │  :8545 RPC  │  │  :5052 HTTP   │  │  │
                  │  │  │  :6060 prom │  │  :5054 prom   │  │  │
                  │  │  └──────┬──────┘  └──────┬────────┘  │  │
                  │  │         │  Engine API     │           │  │
                  │  │         └──── :8551 ──────┘           │  │
                  │  │              JWT secret                │  │
                  │  │                                       │  │
                  │  │  ┌─────────────┐  ┌───────────────┐  │  │
                  │  │  │  EBS gp3    │  │  EBS gp3      │  │  │
                  │  │  │  /data/geth │  │  /data/lh     │  │  │
                  │  │  │  2.5 TB     │  │  300 GB       │  │  │
                  │  │  └─────────────┘  └───────────────┘  │  │
                  │  └──────────────────────────────────────┘  │
                  │                                             │
                  │  Security Group                             │
                  │  ✓ 30303 TCP/UDP  (Geth P2P)               │
                  │  ✓ 9000/9001 TCP/UDP (Lighthouse P2P)      │
                  │  ✗ 8545/8546 (RPC — localhost only)        │
                  │  ✗ 8551 (Engine API — localhost only)      │
                  │  ~ 6060/5054/9100 (metrics — VPC only)     │
                  └─────────────────────────────────────────────┘
```

## Prerequisites

| Tool | Version | Purpose |
|------|---------|---------|
| Terraform | ≥ 1.6 | Infrastructure provisioning |
| Ansible | ≥ 2.15 | Node configuration |
| AWS CLI | ≥ 2.x | Authentication |
| Python | ≥ 3.10 | Ansible runtime |

```bash
pip install ansible-core ansible-lint
ansible-galaxy collection install community.general
```

## Quick Start

### 1 — Provision infrastructure

```bash
cd terraform/

# Copy and edit the example tfvars
cp terraform.tfvars.example terraform.tfvars
# Fill in: vpc_id, subnet_id, key_name, allowed_ssh_cidrs

terraform init
terraform plan -out tfplan
terraform apply tfplan
```

Terraform outputs the node's public IP. Use it in the next step.

### 2 — Configure the node with Ansible

```bash
cd ../ansible/

# Build the inventory from Terraform output
terraform -chdir=../terraform output -raw ansible_inventory_entry > inventory.ini

# Dry run
ansible-playbook -i inventory.ini playbook.yml --check

# Apply
ansible-playbook -i inventory.ini playbook.yml
```

The playbook will:
1. Harden the firewall (UFW + fail2ban)
2. Generate a JWT secret shared between Geth and Lighthouse
3. Install and configure Geth as a `snap`-sync node
4. Install and configure Lighthouse with checkpoint sync (fast start)
5. Install `node_exporter` and a health-check timer

### 3 — Monitor sync progress

```bash
# SSH into the node
ssh -i ~/.ssh/your-key.pem ubuntu@<NODE_IP>

# Check Geth sync
sudo journalctl -u geth -f

# Check Lighthouse sync
sudo journalctl -u lighthouse-bn -f

# Health check
sudo /usr/local/bin/eth-health-check && cat /run/eth-health/status.json
```

## Configuration Reference

### Terraform variables

| Variable | Default | Description |
|----------|---------|-------------|
| `instance_type` | `r6i.2xlarge` | EC2 instance type. Needs ≥ 32 GB RAM for mainnet. |
| `geth_data_volume_size_gb` | `2500` | EBS size for Geth. Mainnet snap-synced = ~1.5 TB today. |
| `lighthouse_data_volume_size_gb` | `300` | EBS size for Lighthouse. |
| `allowed_ssh_cidrs` | `[]` | CIDRs for SSH. Empty = SSH blocked (use SSM instead). |
| `create_elastic_ip` | `true` | Stable public IP across reboots (important for P2P). |

### Ansible variables (playbook.yml)

| Variable | Default | Description |
|----------|---------|-------------|
| `geth_version` | `1.14.5` | Geth release to install. |
| `lighthouse_version` | `5.3.0` | Lighthouse release to install. |
| `geth_network` | `mainnet` | `mainnet`, `sepolia`, or `holesky`. |
| `geth_max_peers` | `50` | Max Geth P2P peers. |
| `lighthouse_checkpoint_sync_url` | `https://beaconstate.ethstaker.cc` | Checkpoint sync URL for fast start. |

## Network requirements

| Port | Protocol | Direction | Purpose |
|------|----------|-----------|---------|
| 30303 | TCP + UDP | Inbound | Geth P2P discovery |
| 9000 | TCP + UDP | Inbound | Lighthouse P2P |
| 9001 | UDP | Inbound | Lighthouse QUIC |

Without these ports open, peers cannot reach your node and sync will be severely degraded.

## Security design

- **IMDSv2 enforced** on the EC2 instance (prevents SSRF → metadata attacks)
- **Encrypted EBS volumes** (AES-256, AWS-managed key)
- **No public RPC exposure** — Geth HTTP binds to `127.0.0.1` only
- **JWT Engine API** — Geth↔Lighthouse communication uses a shared secret
- **UFW default-deny** with explicit allow-listing
- **fail2ban** blocking SSH brute-force
- **Separate system users** for Geth and Lighthouse; both can read the JWT via group membership
- **systemd hardening** — `NoNewPrivileges`, `PrivateTmp`, `ProtectSystem=strict`, read-only paths

## Estimated costs (AWS us-east-1)

| Resource | Spec | Monthly estimate |
|----------|------|------------------|
| EC2 r6i.2xlarge | On-demand | ~$370 |
| EBS gp3 2.5 TB | 6000 IOPS | ~$195 |
| EBS gp3 300 GB | 3000 IOPS | ~$25 |
| Elastic IP | 1 x EIP | ~$4 |
| **Total** | | **~$594/mo** |

Use Reserved Instances (1-year, no upfront) to cut EC2 cost by ~40%.

## Upgrading clients

```bash
# Upgrade Geth only
ansible-playbook -i inventory.ini playbook.yml \
  --tags geth --extra-vars "geth_version=1.14.6"

# Upgrade Lighthouse only
ansible-playbook -i inventory.ini playbook.yml \
  --tags lighthouse --extra-vars "lighthouse_version=5.4.0"
```

Always snapshot the EBS volumes before a major client upgrade:
```bash
terraform apply -target=aws_ebs_snapshot.geth_pre_upgrade
```

## License

MIT
