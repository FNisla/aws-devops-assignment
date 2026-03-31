# ──────────────────────────────────────────────
# ECR Private Repository
# Naming: <project>/<service> — namespaced to avoid conflicts
# ──────────────────────────────────────────────
resource "aws_ecr_repository" "webstore" {
  name                 = "${var.project_name}/webstore"
  image_tag_mutability = "MUTABLE" # allows re-tagging 'latest' on each push

  image_scanning_configuration {
    scan_on_push = true # free security scan on every push
  }

  encryption_configuration {
    encryption_type = "AES256"
  }

  tags = merge(var.tags, {
    Name = "${var.project_name}-webstore-ecr"
  })
}

# ──────────────────────────────────────────────
# Lifecycle Policy
# Keep last 5 tagged images (rollback safety)
# Expire untagged images after 1 day (clean up build debris)
# ──────────────────────────────────────────────
resource "aws_ecr_lifecycle_policy" "webstore" {
  repository = aws_ecr_repository.webstore.name

  policy = jsonencode({
    rules = [
      {
        rulePriority = 1
        description  = "Expire untagged images after 1 day"
        selection = {
          tagStatus   = "untagged"
          countType   = "sinceImagePushed"
          countUnit   = "days"
          countNumber = 1
        }
        action = { type = "expire" }
      },
      {
        rulePriority = 2
        description  = "Keep only the last 5 tagged images"
        selection = {
          tagStatus     = "tagged"
          tagPrefixList = ["v", "latest", "git-"]
          countType     = "imageCountMoreThan"
          countNumber   = 5
        }
        action = { type = "expire" }
      }
    ]
  })
}
