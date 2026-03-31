variable "project_name" {
  type = string
}

variable "environment" {
  type = string
}

variable "region" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "public_subnet_ids" {
  description = "Public subnet IDs for the ALB"
  type        = list(string)
}

variable "private_subnet_ids" {
  description = "Private subnet IDs for ASG instances"
  type        = list(string)
}

variable "alb_sg_id" {
  description = "Security group ID for the ALB"
  type        = string
}

variable "ec2_sg_id" {
  description = "Security group ID for EC2 instances"
  type        = string
}

variable "ec2_instance_profile_name" {
  description = "IAM instance profile name to attach to EC2 instances"
  type        = string
}

variable "efs_id" {
  description = "EFS filesystem ID to mount for application logs"
  type        = string
}

variable "ecr_registry" {
  description = "ECR registry URL (account_id.dkr.ecr.region.amazonaws.com)"
  type        = string
}

variable "ecr_image_url" {
  description = "Full ECR image URL without tag (registry/repo)"
  type        = string
}

variable "db_ssm_prefix" {
  description = "SSM Parameter Store path prefix for DB credentials (e.g. /aws-assignment/test/db)"
  type        = string
}

variable "s3_bucket_name" {
  description = "S3 bucket name for static assets"
  type        = string
}

variable "instance_type" {
  description = "EC2 instance type — t3.micro is free tier"
  type        = string
  default     = "t3.micro"
}

variable "asg_min" {
  description = "ASG minimum instance count"
  type        = number
  default     = 1
}

variable "asg_desired" {
  description = "ASG desired instance count"
  type        = number
  default     = 2
}

variable "asg_max" {
  description = "ASG maximum instance count"
  type        = number
  default     = 4
}

variable "enable_alb" {
  description = "Enable Terraform-managed ALB. Set false to destroy ALB while keeping EC2/ASG running — saves $0.54/day ($16.43/month) during off-hours."
  type        = bool
  default     = true
}

variable "tags" {
  type    = map(string)
  default = {}
}
