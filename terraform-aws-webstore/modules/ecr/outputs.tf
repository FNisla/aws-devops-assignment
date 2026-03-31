output "repository_url" {
  description = "ECR repository URL — used in docker push and EC2 user data"
  value       = aws_ecr_repository.webstore.repository_url
}

output "repository_arn" {
  description = "ECR repository ARN"
  value       = aws_ecr_repository.webstore.arn
}

output "registry_id" {
  description = "ECR registry ID (AWS account ID)"
  value       = aws_ecr_repository.webstore.registry_id
}
