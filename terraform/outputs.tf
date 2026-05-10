output "instance_id" {
  value       = aws_instance.node.id
  description = "EC2 instance ID."
}

output "public_ip" {
  value       = var.create_elastic_ip ? aws_eip.node[0].public_ip : aws_instance.node.public_ip
  description = "Public IP address of the node (Elastic IP if enabled)."
}

output "private_ip" {
  value       = aws_instance.node.private_ip
  description = "Private IP — use this for intra-VPC Prometheus scrape targets."
}

output "security_group_id" {
  value       = aws_security_group.node.id
  description = "Security group ID — reference from monitoring stack SG if needed."
}

output "geth_data_volume_id" {
  value       = aws_ebs_volume.geth_data.id
  description = "EBS volume ID for Geth chain data. Snapshot before upgrades."
}

output "lighthouse_data_volume_id" {
  value       = aws_ebs_volume.lighthouse_data.id
  description = "EBS volume ID for Lighthouse chain data."
}

output "ansible_inventory_entry" {
  value       = <<-EOT
    [ethereum_nodes]
    ${var.create_elastic_ip ? aws_eip.node[0].public_ip : aws_instance.node.public_ip} ansible_user=ubuntu ansible_ssh_private_key_file=~/.ssh/id_rsa
  EOT
  description = "Drop this into ansible/inventory.ini to target this node."
}
