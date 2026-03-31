variable "project_name" {
  type = string
}

variable "environment" {
  type = string
}

variable "s3_bucket_arn" {
  description = "ARN of the S3 bucket EC2 instances access"
  type        = string
}

variable "efs_arn" {
  description = "ARN of the EFS filesystem for logs"
  type        = string
}

variable "db_ssm_parameter_arns" {
  description = "List of SSM parameter ARNs for DB credentials — replaces Secrets Manager (free vs $0.40/month)"
  type        = list(string)
}

variable "tags" {
  type    = map(string)
  default = {}
}
