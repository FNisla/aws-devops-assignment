terraform {
  required_providers {
    random = {
      source  = "hashicorp/random"
      version = "~> 3.0"
    }
  }
}

# ──────────────────────────────────────────────
# Random password for RDS — never hardcoded anywhere
# ──────────────────────────────────────────────
resource "random_password" "db" {
  length           = 32
  special          = true
  override_special = "!#$%&()-_=+[]{}|;:,.<>?"
}

# ──────────────────────────────────────────────
# SSM Parameter Store — DB credentials
# COST DECISION: SSM Standard Parameters are FREE.
# Secrets Manager costs $0.40/secret/month — unnecessary for this assignment.
# SecureString uses the AWS-managed SSM KMS key at no extra charge.
# EC2 reads these at startup via instance role (ssm:GetParameter).
# ──────────────────────────────────────────────
resource "aws_ssm_parameter" "db_host" {
  name  = "${var.ssm_prefix}/${var.environment}/db/host"
  type  = "String"
  value = aws_db_instance.main.address

  tags = merge(var.tags, { Name = "${var.project_name}-${var.environment}-db-host" })

  depends_on = [aws_db_instance.main]
}

resource "aws_ssm_parameter" "db_name" {
  name  = "${var.ssm_prefix}/${var.environment}/db/name"
  type  = "String"
  value = var.db_name

  tags = merge(var.tags, { Name = "${var.project_name}-${var.environment}-db-name" })
}

resource "aws_ssm_parameter" "db_username" {
  name  = "${var.ssm_prefix}/${var.environment}/db/username"
  type  = "String"
  value = var.db_username

  tags = merge(var.tags, { Name = "${var.project_name}-${var.environment}-db-username" })
}

resource "aws_ssm_parameter" "db_password" {
  name  = "${var.ssm_prefix}/${var.environment}/db/password"
  type  = "SecureString" # encrypted with AWS-managed SSM key (free)
  value = random_password.db.result

  tags = merge(var.tags, { Name = "${var.project_name}-${var.environment}-db-password" })
}

resource "aws_ssm_parameter" "db_port" {
  name  = "${var.ssm_prefix}/${var.environment}/db/port"
  type  = "String"
  value = "5432"

  tags = merge(var.tags, { Name = "${var.project_name}-${var.environment}-db-port" })
}

# ──────────────────────────────────────────────
# DB Subnet Group — private subnets only
# ──────────────────────────────────────────────
resource "aws_db_subnet_group" "main" {
  name_prefix = "${var.project_name}-${var.environment}-db-"
  description = "RDS subnet group: private subnets across 2 AZs"
  subnet_ids  = var.private_subnet_ids

  tags = merge(var.tags, {
    Name = "${var.project_name}-${var.environment}-db-subnet-group"
  })
}

# ──────────────────────────────────────────────
# DB Parameter Group — PostgreSQL 15
# ──────────────────────────────────────────────
resource "aws_db_parameter_group" "main" {
  name_prefix = "${var.project_name}-${var.environment}-pg15-"
  family      = "postgres15"
  description = "PostgreSQL 15 parameter group for ${var.project_name}"

  parameter {
    name  = "log_connections"
    value = "1"
  }

  tags = merge(var.tags, {
    Name = "${var.project_name}-${var.environment}-pg15-params"
  })

  lifecycle {
    create_before_destroy = true
  }
}

# ──────────────────────────────────────────────
# RDS PostgreSQL Instance
# Engine: PostgreSQL 15
# Instance: db.t3.micro — free tier (750 hrs/month Single-AZ)
# Multi-AZ: NO — free tier only; Single-AZ acceptable for assignment
# Storage: 20 GB gp2 — free tier covers 20 GB + 20 GB backup storage
# Backup: RDS native automated backup (1-day retention) is FREE
#         No need for AWS Backup service — removes $1.00/month cost
# Public access: NO — only reachable from EC2 SG via private subnet
# Encryption: YES
# ──────────────────────────────────────────────
resource "aws_db_instance" "main" {
  identifier_prefix = "${var.project_name}-${var.environment}-"

  engine         = "postgres"
  engine_version = "15.10"
  instance_class = var.db_instance_class

  db_name  = var.db_name
  username = var.db_username
  password = random_password.db.result

  allocated_storage     = var.db_allocated_storage
  max_allocated_storage = 0
  storage_type          = "gp2"
  storage_encrypted     = true

  db_subnet_group_name   = aws_db_subnet_group.main.name
  vpc_security_group_ids = [var.rds_sg_id]
  publicly_accessible    = false

  multi_az = false

  # Native RDS backup — FREE, covers the assignment requirement
  # AWS Backup is not needed and costs extra
  backup_retention_period  = var.backup_retention_days
  backup_window            = "02:00-03:00"
  maintenance_window       = "Mon:04:00-Mon:05:00"
  delete_automated_backups = true

  parameter_group_name = aws_db_parameter_group.main.name

  skip_final_snapshot          = true
  deletion_protection          = false
  performance_insights_enabled = false

  tags = merge(var.tags, {
    Name = "${var.project_name}-${var.environment}-rds"
  })
}
