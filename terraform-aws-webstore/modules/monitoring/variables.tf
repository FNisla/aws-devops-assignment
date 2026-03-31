variable "project_name" {
  type = string
}

variable "environment" {
  type = string
}

variable "alert_email" {
  description = "Email address to receive CloudWatch alarm notifications"
  type        = string
}

variable "asg_name" {
  description = "Auto Scaling Group name for EC2 metric dimensions"
  type        = string
}

variable "db_instance_id" {
  description = "RDS instance identifier for metric dimensions"
  type        = string
}

variable "enable_alb" {
  description = "Whether the ALB is enabled — controls creation of ALB CloudWatch alarm"
  type        = bool
  default     = true
}

variable "alb_arn_suffix" {
  description = "ALB ARN suffix for metric dimensions (ignored when enable_alb=false)"
  type        = string
  default     = ""
}

variable "target_group_arn_suffix" {
  description = "Target group ARN suffix for metric dimensions (ignored when enable_alb=false)"
  type        = string
  default     = ""
}

variable "tags" {
  type    = map(string)
  default = {}
}
