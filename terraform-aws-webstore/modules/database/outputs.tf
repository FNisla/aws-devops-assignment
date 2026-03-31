output "db_endpoint" {
  description = "RDS instance endpoint (host:port)"
  value       = aws_db_instance.main.endpoint
}

output "db_address" {
  description = "RDS instance hostname only"
  value       = aws_db_instance.main.address
}

output "db_name" {
  description = "Database name"
  value       = aws_db_instance.main.db_name
}

output "db_instance_id" {
  description = "RDS instance identifier — used in CloudWatch alarms"
  value       = aws_db_instance.main.id
}

output "db_instance_arn" {
  description = "RDS instance ARN"
  value       = aws_db_instance.main.arn
}

# SSM parameter outputs (replaces Secrets Manager ARN)
output "db_ssm_prefix" {
  description = "SSM parameter path prefix — e.g. /webstore/test/db"
  value       = "${var.ssm_prefix}/${var.environment}/db"
}

output "db_ssm_password_arn" {
  description = "SSM SecureString parameter ARN for DB password — used in IAM policy"
  value       = aws_ssm_parameter.db_password.arn
}

output "db_ssm_parameter_arns" {
  description = "All DB SSM parameter ARNs — used in IAM policy"
  value = [
    aws_ssm_parameter.db_host.arn,
    aws_ssm_parameter.db_name.arn,
    aws_ssm_parameter.db_username.arn,
    aws_ssm_parameter.db_password.arn,
    aws_ssm_parameter.db_port.arn,
  ]
}
