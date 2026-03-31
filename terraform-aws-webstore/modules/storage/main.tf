data "aws_caller_identity" "current" {}

# ══════════════════════════════════════════════
# S3 — Static assets + product images
# ══════════════════════════════════════════════

# ──────────────────────────────────────────────
# Bucket
# Decision: Private bucket + selective public-read policy on
# /static/* and /products/* only. The rest (uploads, config) stays private.
# ──────────────────────────────────────────────
resource "aws_s3_bucket" "app" {
  bucket = "${var.project_name}-${var.environment}-static-${data.aws_caller_identity.current.account_id}"

  tags = merge(var.tags, {
    Name = "${var.project_name}-${var.environment}-static"
  })
}

resource "aws_s3_bucket_server_side_encryption_configuration" "app" {
  bucket = aws_s3_bucket.app.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# Versioning: disabled — static assets don't need version history for assignment
# (would double storage cost for product images)
resource "aws_s3_bucket_versioning" "app" {
  bucket = aws_s3_bucket.app.id
  versioning_configuration {
    status = "Disabled"
  }
}

# Public access block at bucket level — we selectively allow via bucket policy
resource "aws_s3_bucket_public_access_block" "app" {
  bucket = aws_s3_bucket.app.id

  block_public_acls       = true
  block_public_policy     = false # must be false to allow the bucket policy below
  ignore_public_acls      = true
  restrict_public_buckets = false # must be false to allow public reads via policy
}

# ──────────────────────────────────────────────
# Bucket Policy
# Public read allowed ONLY on /static/* and /products/*
# All other paths require authenticated access via IAM role
# ──────────────────────────────────────────────
resource "aws_s3_bucket_policy" "app" {
  bucket = aws_s3_bucket.app.id

  depends_on = [aws_s3_bucket_public_access_block.app]

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "PublicReadStaticAssets"
        Effect    = "Allow"
        Principal = "*"
        Action    = "s3:GetObject"
        Resource = [
          "${aws_s3_bucket.app.arn}/static/*",
          "${aws_s3_bucket.app.arn}/products/*",
        ]
      }
    ]
  })
}

# ──────────────────────────────────────────────
# Lifecycle — transition product images to S3-IA after 30 days
# Product images are uploaded once and rarely accessed after initial browse
# S3-IA is ~40% cheaper than S3 Standard for infrequent access
# ──────────────────────────────────────────────
resource "aws_s3_bucket_lifecycle_configuration" "app" {
  bucket = aws_s3_bucket.app.id

  rule {
    id     = "transition-products-to-ia"
    status = "Enabled"

    filter {
      prefix = "products/"
    }

    transition {
      days          = 30
      storage_class = "STANDARD_IA"
    }
  }
}

# CORS — required so the browser can fetch static assets from S3 directly
resource "aws_s3_bucket_cors_configuration" "app" {
  bucket = aws_s3_bucket.app.id

  cors_rule {
    allowed_headers = ["*"]
    allowed_methods = ["GET", "HEAD"]
    allowed_origins = ["*"]
    max_age_seconds = 3600
  }
}

# ══════════════════════════════════════════════
# EFS — Shared application logs across all EC2 instances
# ══════════════════════════════════════════════

# ──────────────────────────────────────────────
# EFS Filesystem
# Performance mode: General Purpose — lowest latency for sequential log writes
# Throughput mode: Bursting — free up to 5GB, sufficient for app logs
# Encryption: at rest (AES-256) and in transit (TLS mount option)
# ──────────────────────────────────────────────
resource "aws_efs_file_system" "logs" {
  creation_token   = "${var.project_name}-${var.environment}-logs"
  performance_mode = "generalPurpose"
  throughput_mode  = "bursting"
  encrypted        = true

  # Lifecycle: move files untouched for 30 days to EFS-IA (~$0.025/GB vs ~$0.30/GB)
  lifecycle_policy {
    transition_to_ia = "AFTER_30_DAYS"
  }

  tags = merge(var.tags, {
    Name = "${var.project_name}-${var.environment}-logs-efs"
  })
}

# ──────────────────────────────────────────────
# Mount Targets — one per private subnet (one per AZ)
# EC2 instances mount from their local AZ mount target for lower latency
# ──────────────────────────────────────────────
resource "aws_efs_mount_target" "logs" {
  count           = length(var.private_subnet_ids)
  file_system_id  = aws_efs_file_system.logs.id
  subnet_id       = var.private_subnet_ids[count.index]
  security_groups = [var.efs_sg_id]
}
