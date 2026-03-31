variable "project_name" {
  type = string
}

variable "environment" {
  type = string
}

variable "private_subnet_ids" {
  description = "Private subnet IDs for the DB subnet group"
  type        = list(string)
}

variable "rds_sg_id" {
  description = "Security group ID to attach to RDS instance"
  type        = string
}

variable "db_name" {
  description = "Initial database name"
  type        = string
  default     = "webstore"
}

variable "db_username" {
  description = "Master database username"
  type        = string
  default     = "webstore_admin"
}

variable "db_instance_class" {
  description = "RDS instance class — db.t3.micro is free tier"
  type        = string
  default     = "db.t3.micro"
}

variable "db_allocated_storage" {
  description = "Allocated storage in GB — 20 GB is free tier maximum"
  type        = number
  default     = 20
}

variable "backup_retention_days" {
  description = "RDS backup retention in days — keep minimal for cost"
  type        = number
  default     = 1
}

variable "ssm_prefix" {
  description = "SSM parameter path prefix. Must NOT start with /aws (reserved by AWS). Example: /webstore"
  type        = string
  default     = "/webstore"
}

variable "tags" {
  type    = map(string)
  default = {}
}
