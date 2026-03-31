variable "project_name" {
  type = string
}

variable "environment" {
  type = string
}

variable "alert_email" {
  type = string
}

variable "owner_tag" {
  description = "Owner tag value to filter budget by"
  type        = string
}

variable "monthly_budget_limit" {
  description = "Monthly budget cap in USD"
  type        = number
  default     = 40
}

variable "enable_backup" {
  description = "Enable AWS Backup for RDS. Default false — RDS native automated backup is free and sufficient."
  type        = bool
  default     = false
}

variable "backup_retention_days" {
  description = "AWS Backup retention in days (only used when enable_backup = true)"
  type        = number
  default     = 1
}

variable "rds_instance_arn" {
  description = "RDS instance ARN (only used when enable_backup = true)"
  type        = string
  default     = ""
}

variable "tags" {
  type    = map(string)
  default = {}
}
