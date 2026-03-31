variable "project_name" {
  type = string
}

variable "environment" {
  type = string
}

variable "private_subnet_ids" {
  description = "Private subnet IDs for EFS mount targets (one per AZ)"
  type        = list(string)
}

variable "efs_sg_id" {
  description = "Security group ID for EFS mount targets"
  type        = string
}

variable "tags" {
  type    = map(string)
  default = {}
}
