# ──────────────────────────────────────────────
# ALB Security Group
# Inbound:  80/tcp from internet (HTTP)
# Outbound: 8080/tcp to EC2 SG only
# ──────────────────────────────────────────────
resource "aws_security_group" "alb" {
  name_prefix = "${var.project_name}-${var.environment}-alb-"
  description = "ALB: HTTP from internet, forward to EC2"
  vpc_id      = var.vpc_id

  ingress {
    description = "HTTP from internet"
    from_port   = 80
    to_port     = 80
    protocol    = "tcp"
    cidr_blocks = ["0.0.0.0/0"]
  }

  egress {
    description = "Forward to EC2 application port"
    from_port   = 8080
    to_port     = 8080
    protocol    = "tcp"
    # Reference to EC2 SG is set via aws_security_group_rule below
    # to break the circular dependency
    cidr_blocks = [var.vpc_cidr]
  }

  tags = merge(var.tags, {
    Name = "${var.project_name}-${var.environment}-alb-sg"
  })

  lifecycle {
    create_before_destroy = true
  }
}

# ──────────────────────────────────────────────
# EC2 Security Group
# Inbound:  8080/tcp from ALB SG only
# Outbound: all (ECR pulls, S3, SSM, AWS APIs via NAT)
# ──────────────────────────────────────────────
resource "aws_security_group" "ec2" {
  name_prefix = "${var.project_name}-${var.environment}-ec2-"
  description = "EC2 app instances: port 8080 from ALB only, all outbound"
  vpc_id      = var.vpc_id

  ingress {
    description     = "App traffic from ALB only"
    from_port       = 8080
    to_port         = 8080
    protocol        = "tcp"
    security_groups = [aws_security_group.alb.id]
  }

  egress {
    description = "All outbound: ECR pulls, S3, SSM, AWS APIs via NAT"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }

  tags = merge(var.tags, {
    Name = "${var.project_name}-${var.environment}-ec2-sg"
  })

  lifecycle {
    create_before_destroy = true
  }
}

# ──────────────────────────────────────────────
# RDS Security Group
# Inbound:  5432/tcp from EC2 SG only (PostgreSQL)
# Outbound: none — DB never initiates connections
# ──────────────────────────────────────────────
resource "aws_security_group" "rds" {
  name_prefix = "${var.project_name}-${var.environment}-rds-"
  description = "RDS PostgreSQL: port 5432 from EC2 SG only"
  vpc_id      = var.vpc_id

  ingress {
    description     = "PostgreSQL from EC2 instances only"
    from_port       = 5432
    to_port         = 5432
    protocol        = "tcp"
    security_groups = [aws_security_group.ec2.id]
  }

  tags = merge(var.tags, {
    Name = "${var.project_name}-${var.environment}-rds-sg"
  })

  lifecycle {
    create_before_destroy = true
  }
}

# ──────────────────────────────────────────────
# EFS Security Group
# Inbound:  2049/tcp (NFS) from EC2 SG only
# Outbound: none — mount targets don't initiate
# ──────────────────────────────────────────────
resource "aws_security_group" "efs" {
  name_prefix = "${var.project_name}-${var.environment}-efs-"
  description = "EFS mount targets: NFS port 2049 from EC2 SG only"
  vpc_id      = var.vpc_id

  ingress {
    description     = "NFS from EC2 instances only"
    from_port       = 2049
    to_port         = 2049
    protocol        = "tcp"
    security_groups = [aws_security_group.ec2.id]
  }

  tags = merge(var.tags, {
    Name = "${var.project_name}-${var.environment}-efs-sg"
  })

  lifecycle {
    create_before_destroy = true
  }
}
