variable "aws_region" {
  type        = string
  default     = "us-east-1"
  description = "AWS region to deploy the node into."
}

variable "environment" {
  type        = string
  default     = "mainnet"
  description = "Deployment environment label (mainnet, testnet, devnet)."
  validation {
    condition     = contains(["mainnet", "testnet", "devnet"], var.environment)
    error_message = "Must be mainnet, testnet, or devnet."
  }
}

variable "instance_type" {
  type        = string
  default     = "r6i.2xlarge"
  description = <<-EOT
    EC2 instance type. Ethereum mainnet requires ≥ 8 vCPU and 32 GB RAM.
    Recommended: r6i.2xlarge (8 vCPU / 64 GB) for comfort margin.
    For NVMe storage instead of EBS use i3en.2xlarge, but adjust the
    storage variables accordingly.
  EOT
}

variable "vpc_id" {
  type        = string
  description = "ID of the VPC in which to launch the node."
}

variable "subnet_id" {
  type        = string
  description = "ID of the subnet (must have internet access for P2P)."
}

variable "key_name" {
  type        = string
  description = "EC2 key pair name for SSH access."
}

variable "allowed_ssh_cidrs" {
  type        = list(string)
  default     = []
  description = "CIDR blocks allowed to reach port 22. Empty = SSH disabled."
}

variable "allowed_rpc_cidrs" {
  type        = list(string)
  default     = []
  description = "CIDR blocks allowed to reach the execution-layer RPC ports (8545/8546). Empty = RPC not exposed."
}

variable "geth_data_volume_size_gb" {
  type        = number
  default     = 2500
  description = "EBS volume size in GB for Geth chain data. Ethereum mainnet (snap-synced) needs ~1.5 TB today; provision headroom."
  validation {
    condition     = var.geth_data_volume_size_gb >= 1000
    error_message = "Geth mainnet data requires at least 1000 GB."
  }
}

variable "lighthouse_data_volume_size_gb" {
  type        = number
  default     = 300
  description = "EBS volume size in GB for Lighthouse chain data."
}

variable "ami_id" {
  type        = string
  default     = ""
  description = "AMI ID to use. Defaults to the latest Ubuntu 22.04 LTS in the target region."
}

variable "volume_type" {
  type        = string
  default     = "gp3"
  description = "EBS volume type for data disks. gp3 gives 3000 IOPS baseline; use io2 for higher throughput requirements."
}

variable "geth_data_volume_iops" {
  type        = number
  default     = 6000
  description = "Provisioned IOPS for the Geth data volume (gp3 supports up to 16000)."
}

variable "enable_cloudwatch_agent" {
  type        = bool
  default     = true
  description = "Install and configure the CloudWatch agent for disk/memory metrics."
}

variable "create_elastic_ip" {
  type        = bool
  default     = true
  description = "Allocate and associate an Elastic IP so the node keeps the same public IP across reboots."
}
