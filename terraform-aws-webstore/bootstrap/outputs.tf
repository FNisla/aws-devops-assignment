output "tfstate_bucket_name" {
  description = "S3 bucket name for Terraform state — copy this into envs/test/backend.tf"
  value       = aws_s3_bucket.tfstate.id
}

output "tfstate_lock_table" {
  description = "DynamoDB table name for state locking"
  value       = aws_dynamodb_table.tfstate_lock.name
}
