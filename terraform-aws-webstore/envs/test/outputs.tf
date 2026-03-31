# ── Application Access ────────────────────────
output "application_url" {
  description = "Application URL via ALB (empty when enable_alb=false)"
  value       = module.compute.alb_enabled ? "http://${module.compute.alb_dns_name}" : "ALB disabled — run: terraform apply (enable_alb defaults to true)"
}

output "alb_dns_name" {
  description = "Raw ALB DNS name (empty when enable_alb=false)"
  value       = module.compute.alb_dns_name
}

# ── ECR ──────────────────────────────────────
output "ecr_repository_url" {
  description = "ECR URL — use for docker tag and docker push commands"
  value       = module.ecr.repository_url
}

output "ecr_login_command" {
  description = "Command to authenticate Docker to ECR"
  value       = "aws ecr get-login-password --region ${var.region} | docker login --username AWS --password-stdin ${module.ecr.repository_url}"
}

# ── Database ─────────────────────────────────
output "db_endpoint" {
  description = "RDS endpoint (for verification only — use Secrets Manager for credentials)"
  value       = module.database.db_endpoint
}

output "db_ssm_prefix" {
  description = "SSM Parameter Store prefix for DB credentials (FREE — replaces Secrets Manager)"
  value       = module.database.db_ssm_prefix
}

# ── Storage ───────────────────────────────────
output "s3_bucket_name" {
  description = "S3 bucket for static assets and product images"
  value       = module.storage.s3_bucket_name
}

output "efs_id" {
  description = "EFS filesystem ID"
  value       = module.storage.efs_id
}

# ── Network ───────────────────────────────────
output "vpc_id" {
  description = "VPC ID"
  value       = module.network.vpc_id
}

output "nat_instance_id" {
  description = "NAT instance ID"
  value       = module.network.nat_instance_id
}

# ── Cost ──────────────────────────────────────
output "estimated_monthly_cost_note" {
  description = "Estimated monthly cost breakdown"
  value       = "EC2 2x t3.micro: ~$0 (free tier) | RDS db.t3.micro: ~$0 (free tier) | ALB: ~$5 | NAT t3.nano: ~$3 | EFS: ~$0 | S3: ~$0 | Total: ~$8-10/month (free tier)"
}
