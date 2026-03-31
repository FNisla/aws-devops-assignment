output "s3_bucket_name" {
  description = "S3 bucket name for static assets + product images"
  value       = aws_s3_bucket.app.id
}

output "s3_bucket_arn" {
  description = "S3 bucket ARN — used in IAM policy"
  value       = aws_s3_bucket.app.arn
}

output "s3_bucket_regional_domain" {
  description = "S3 regional domain name for app configuration"
  value       = aws_s3_bucket.app.bucket_regional_domain_name
}

output "efs_id" {
  description = "EFS filesystem ID — used in EC2 user data mount command"
  value       = aws_efs_file_system.logs.id
}

output "efs_arn" {
  description = "EFS filesystem ARN — used in IAM policy"
  value       = aws_efs_file_system.logs.arn
}

output "efs_dns_name" {
  description = "EFS DNS name for mount"
  value       = aws_efs_file_system.logs.dns_name
}
