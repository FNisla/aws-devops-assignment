variable "project_name" {
  type    = string
  default = "aws-assignment"
}

variable "environment" {
  type    = string
  default = "test"
}

variable "region" {
  type    = string
  default = "ap-south-1"
}

variable "owner" {
  type    = string
  default = "fnislar"
}

# ── Network ───────────────────────────────────
variable "vpc_cidr" {
  type    = string
  default = "10.0.0.0/16"
}

variable "public_subnet_cidrs" {
  type    = list(string)
  default = ["10.0.1.0/24", "10.0.2.0/24"]
}

variable "private_subnet_cidrs" {
  type    = list(string)
  default = ["10.0.10.0/24", "10.0.20.0/24"]
}

variable "nat_instance_type" {
  type    = string
  default = "t3.nano"
}

# ── Compute ───────────────────────────────────
variable "instance_type" {
  type    = string
  default = "t3.micro"
}

variable "asg_min" {
  type    = number
  default = 1
}

variable "asg_desired" {
  description = "Default 1 — keeps EC2 fully within free tier (750 hrs/month). Scale to 2 only when testing HA."
  type        = number
  default     = 1
}

variable "asg_max" {
  type    = number
  default = 4
}

# ── Database ──────────────────────────────────
variable "db_name" {
  type    = string
  default = "webstore"
}

variable "db_username" {
  type    = string
  default = "webstore_admin"
}

variable "db_instance_class" {
  type    = string
  default = "db.t3.micro"
}

variable "db_allocated_storage" {
  type    = number
  default = 20
}

variable "backup_retention_days" {
  description = "RDS native automated backup retention — 1 day is free and sufficient"
  type        = number
  default     = 1
}

# ── Notifications ─────────────────────────────
variable "alert_email" {
  type = string
}

# ── Cost ──────────────────────────────────────
variable "monthly_budget_limit" {
  type    = number
  default = 40
}

variable "enable_backup" {
  description = "Enable AWS Backup vault. Default false — RDS native backup is free and sufficient."
  type        = bool
  default     = false
}

variable "enable_alb" {
  description = "Enable Terraform-managed ALB. Set false to destroy ALB while keeping EC2/ASG — saves $0.54/day ($16.43/month)."
  type        = bool
  default     = true
}
