variable "project_name" {
  type = string
}

variable "environment" {
  type = string
}

variable "vpc_id" {
  description = "VPC ID to create security groups in"
  type        = string
}

variable "vpc_cidr" {
  description = "VPC CIDR block (used in ALB egress rule)"
  type        = string
}

variable "tags" {
  type    = map(string)
  default = {}
}
