# ──────────────────────────────────────────────
# EC2 Instance Role
# ──────────────────────────────────────────────
data "aws_iam_policy_document" "ec2_assume_role" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "ec2" {
  name_prefix        = "${var.project_name}-${var.environment}-ec2-role-"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume_role.json

  tags = merge(var.tags, {
    Name = "${var.project_name}-${var.environment}-ec2-role"
  })
}

# ──────────────────────────────────────────────
# ECR — read-only image pulls
# ──────────────────────────────────────────────
resource "aws_iam_role_policy_attachment" "ecr_read" {
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonEC2ContainerRegistryReadOnly"
}

# ──────────────────────────────────────────────
# SSM — Session Manager (no SSH needed)
# ──────────────────────────────────────────────
resource "aws_iam_role_policy_attachment" "ssm" {
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:aws:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

# ──────────────────────────────────────────────
# CloudWatch Agent — memory + disk metrics
# ──────────────────────────────────────────────
resource "aws_iam_role_policy_attachment" "cloudwatch" {
  role       = aws_iam_role.ec2.name
  policy_arn = "arn:aws:iam::aws:policy/CloudWatchAgentServerPolicy"
}

# ──────────────────────────────────────────────
# S3 — scoped to app bucket only
# ──────────────────────────────────────────────
data "aws_iam_policy_document" "s3_app" {
  statement {
    sid    = "AllowS3ObjectOperations"
    effect = "Allow"
    actions = [
      "s3:GetObject",
      "s3:PutObject",
      "s3:DeleteObject",
    ]
    resources = ["${var.s3_bucket_arn}/*"]
  }

  statement {
    sid    = "AllowS3ListBucket"
    effect = "Allow"
    actions = ["s3:ListBucket"]
    resources = [var.s3_bucket_arn]
  }
}

resource "aws_iam_role_policy" "s3_app" {
  name_prefix = "${var.project_name}-${var.environment}-s3-"
  role        = aws_iam_role.ec2.id
  policy      = data.aws_iam_policy_document.s3_app.json
}

# ──────────────────────────────────────────────
# EFS — mount + write for log directory
# ──────────────────────────────────────────────
data "aws_iam_policy_document" "efs_app" {
  statement {
    sid    = "AllowEFSMount"
    effect = "Allow"
    actions = [
      "elasticfilesystem:ClientMount",
      "elasticfilesystem:ClientWrite",
      "elasticfilesystem:DescribeMountTargets",
    ]
    resources = [var.efs_arn]
  }
}

resource "aws_iam_role_policy" "efs_app" {
  name_prefix = "${var.project_name}-${var.environment}-efs-"
  role        = aws_iam_role.ec2.id
  policy      = data.aws_iam_policy_document.efs_app.json
}

# ──────────────────────────────────────────────
# SSM Parameter Store — fetch DB credentials at startup
# COST DECISION: Replaced Secrets Manager ($0.40/month) with SSM Parameter Store (FREE).
# Same security: password stored as SecureString (encrypted with AWS-managed KMS key).
# Scoped to only the 5 DB parameters — principle of least privilege.
# ──────────────────────────────────────────────
data "aws_iam_policy_document" "ssm_params" {
  statement {
    sid    = "AllowGetDBParameters"
    effect = "Allow"
    actions = [
      "ssm:GetParameter",
      "ssm:GetParameters",
    ]
    resources = var.db_ssm_parameter_arns
  }
}

resource "aws_iam_role_policy" "ssm_params" {
  name_prefix = "${var.project_name}-${var.environment}-ssm-params-"
  role        = aws_iam_role.ec2.id
  policy      = data.aws_iam_policy_document.ssm_params.json
}

# ──────────────────────────────────────────────
# Instance Profile
# ──────────────────────────────────────────────
resource "aws_iam_instance_profile" "ec2" {
  name_prefix = "${var.project_name}-${var.environment}-ec2-profile-"
  role        = aws_iam_role.ec2.name

  tags = merge(var.tags, {
    Name = "${var.project_name}-${var.environment}-ec2-profile"
  })
}
