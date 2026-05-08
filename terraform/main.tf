data "aws_ami" "ubuntu" {
  count       = var.ami_id == "" ? 1 : 0
  most_recent = true
  owners      = ["099720109477"] # Canonical

  filter {
    name   = "name"
    values = ["ubuntu/images/hvm-ssd/ubuntu-jammy-22.04-amd64-server-*"]
  }
  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

locals {
  ami_id = var.ami_id != "" ? var.ami_id : data.aws_ami.ubuntu[0].id
}

# ── IAM ──────────────────────────────────────────────────────────────────────

resource "aws_iam_role" "node" {
  name = "ethereum-node-${var.environment}"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect    = "Allow"
      Principal = { Service = "ec2.amazonaws.com" }
      Action    = "sts:AssumeRole"
    }]
  })
}

resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.node.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_role_policy_attachment" "cloudwatch" {
  count      = var.enable_cloudwatch_agent ? 1 : 0
  role       = aws_iam_role.node.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}

resource "aws_iam_instance_profile" "node" {
  name = "ethereum-node-${var.environment}"
  role = aws_iam_role.node.name
}

# ── Security Group ────────────────────────────────────────────────────────────

resource "aws_security_group" "node" {
  name        = "ethereum-node-${var.environment}"
  description = "Ethereum full node — Geth + Lighthouse"
  vpc_id      = var.vpc_id

  # Geth P2P — TCP + UDP
  ingress {
    description = "Geth P2P TCP"
    from_port   = 30303
    to_port     = 30303
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description = "Geth P2P UDP (discovery)"
    from_port   = 30303
    to_port     = 30303
    protocol    = "udp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # Lighthouse beacon P2P — TCP + UDP
  ingress {
    description = "Lighthouse P2P TCP"
    from_port   = 9000
    to_port     = 9000
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }
  ingress {
    description = "Lighthouse P2P UDP (discovery)"
    from_port   = 9000
    to_port     = 9000
    protocol    = "udp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  # Execution-layer RPC — restricted
  dynamic "ingress" {
    for_each = length(var.allowed_rpc_cidrs) > 0 ? [1] : []
    content {
      description = "Geth HTTP RPC"
      from_port   = 8545
      to_port     = 8545
      protocol    = "tcp"
      cidr_blocks = var.allowed_rpc_cidrs
    }
  }
  dynamic "ingress" {
    for_each = length(var.allowed_rpc_cidrs) > 0 ? [1] : []
    content {
      description = "Geth WebSocket RPC"
      from_port   = 8546
      to_port     = 8546
      protocol    = "tcp"
      cidr_blocks = var.allowed_rpc_cidrs
    }
  }

  # SSH — restricted
  dynamic "ingress" {
    for_each = length(var.allowed_ssh_cidrs) > 0 ? [1] : []
    content {
      description = "SSH"
      from_port   = 22
      to_port     = 22
      protocol    = "tcp"
      cidr_blocks = var.allowed_ssh_cidrs
    }
  }

  # Prometheus metrics — internal only (scraped by monitoring stack in same VPC)
  ingress {
    description = "Geth metrics"
    from_port   = 6060
    to_port     = 6060
    protocol    = "tcp"
    cidr_blocks = [data.aws_vpc.selected.cidr_block]
  }
  ingress {
    description = "Lighthouse metrics"
    from_port   = 5054
    to_port     = 5054
    protocol    = "tcp"
    cidr_blocks = [data.aws_vpc.selected.cidr_block]
  }
  ingress {
    description = "node_exporter metrics"
    from_port   = 9100
    to_port     = 9100
    protocol    = "tcp"
    cidr_blocks = [data.aws_vpc.selected.cidr_block]
  }

  egress {
    description = "Allow all outbound"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  lifecycle {
    create_before_destroy = true
  }
}

data "aws_vpc" "selected" {
  id = var.vpc_id
}

# ── Storage ───────────────────────────────────────────────────────────────────

resource "aws_ebs_volume" "geth_data" {
  availability_zone = data.aws_subnet.selected.availability_zone
  size              = var.geth_data_volume_size_gb
  type              = var.volume_type
  iops              = var.geth_data_volume_iops
  encrypted         = true

  tags = { Name = "ethereum-node-geth-data-${var.environment}" }
}

resource "aws_ebs_volume" "lighthouse_data" {
  availability_zone = data.aws_subnet.selected.availability_zone
  size              = var.lighthouse_data_volume_size_gb
  type              = var.volume_type
  iops              = 3000
  encrypted         = true

  tags = { Name = "ethereum-node-lighthouse-data-${var.environment}" }
}

data "aws_subnet" "selected" {
  id = var.subnet_id
}

# ── EC2 Instance ──────────────────────────────────────────────────────────────

resource "aws_instance" "node" {
  ami                    = local.ami_id
  instance_type          = var.instance_type
  key_name               = var.key_name
  subnet_id              = var.subnet_id
  vpc_security_group_ids = [aws_security_group.node.id]
  iam_instance_profile   = aws_iam_instance_profile.node.name

  # Root volume — OS only
  root_block_device {
    volume_type           = "gp3"
    volume_size           = 50
    encrypted             = true
    delete_on_termination = true
  }

  # Disable accidental termination
  disable_api_termination = true

  # Required for consistent P2P connectivity
  source_dest_check = true

  user_data = base64encode(templatefile("${path.module}/user_data.sh.tftpl", {
    environment = var.environment
  }))

  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required" # IMDSv2
    http_put_response_hop_limit = 1
  }

  tags = { Name = "ethereum-node-${var.environment}" }

  lifecycle {
    ignore_changes = [ami] # Don't reprovision on AMI updates; handle via re-image workflow
  }
}

resource "aws_volume_attachment" "geth_data" {
  device_name  = "/dev/xvdf"
  volume_id    = aws_ebs_volume.geth_data.id
  instance_id  = aws_instance.node.id
  force_detach = false
}

resource "aws_volume_attachment" "lighthouse_data" {
  device_name  = "/dev/xvdg"
  volume_id    = aws_ebs_volume.lighthouse_data.id
  instance_id  = aws_instance.node.id
  force_detach = false
}

# ── Elastic IP ────────────────────────────────────────────────────────────────

resource "aws_eip" "node" {
  count    = var.create_elastic_ip ? 1 : 0
  domain   = "vpc"
  instance = aws_instance.node.id

  tags = { Name = "ethereum-node-${var.environment}" }
}

# ── CloudWatch Alarms ─────────────────────────────────────────────────────────

resource "aws_cloudwatch_metric_alarm" "cpu_high" {
  alarm_name          = "ethereum-node-${var.environment}-cpu-high"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 3
  metric_name         = "CPUUtilization"
  namespace           = "AWS/EC2"
  period              = 300
  statistic           = "Average"
  threshold           = 90
  alarm_description   = "Node CPU sustained >90% for 15 min — possible sync storm or runaway process."

  dimensions = {
    InstanceId = aws_instance.node.id
  }
}

resource "aws_cloudwatch_metric_alarm" "disk_geth_high" {
  alarm_name          = "ethereum-node-${var.environment}-geth-disk-high"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "disk_used_percent"
  namespace           = "CWAgent"
  period              = 300
  statistic           = "Maximum"
  threshold           = 80
  alarm_description   = "Geth data volume >80% full — chain growth will halt on full disk."

  dimensions = {
    InstanceId = aws_instance.node.id
    path       = "/data/geth"
    fstype     = "ext4"
  }
}
