# ──────────────────────────────────────────────
# AWS Budgets — cost monitoring with 5 alert thresholds
# ──────────────────────────────────────────────
resource "aws_budgets_budget" "monthly" {
  name         = "${var.project_name}-${var.environment}-monthly-budget"
  budget_type  = "COST"
  limit_amount = tostring(var.monthly_budget_limit)
  limit_unit   = "USD"
  time_unit    = "MONTHLY"

  # Filter by Owner tag — tracks only this assignment's spend
  cost_filter {
    name   = "TagKeyValue"
    values = [format("user:Owner$%s", var.owner_tag)]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 50
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.alert_email]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 50
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.alert_email]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 75
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.alert_email]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "ACTUAL"
    subscriber_email_addresses = [var.alert_email]
  }

  notification {
    comparison_operator        = "GREATER_THAN"
    threshold                  = 100
    threshold_type             = "PERCENTAGE"
    notification_type          = "FORECASTED"
    subscriber_email_addresses = [var.alert_email]
  }
}

# ──────────────────────────────────────────────
# AWS Backup — OPTIONAL, disabled by default
#
# COST DECISION: RDS has built-in automated backup (backup_retention_period = 1)
# which is completely FREE and meets the assignment requirement.
# AWS Backup adds an extra vault copy that costs $0.05/GB-month (~$1/month for 20GB RDS).
# Enable only if you need cross-region backup or centralized compliance reporting.
#
# To enable: set enable_backup = true in terraform.tfvars
# ──────────────────────────────────────────────
data "aws_iam_policy_document" "backup_assume" {
  count = var.enable_backup ? 1 : 0

  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["backup.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "backup" {
  count = var.enable_backup ? 1 : 0

  name_prefix        = "${var.project_name}-${var.environment}-backup-role-"
  assume_role_policy = data.aws_iam_policy_document.backup_assume[0].json

  tags = merge(var.tags, { Name = "${var.project_name}-${var.environment}-backup-role" })
}

resource "aws_iam_role_policy_attachment" "backup" {
  count = var.enable_backup ? 1 : 0

  role       = aws_iam_role.backup[0].name
  policy_arn = "arn:aws:iam::aws:policy/service-role/AWSBackupServiceRolePolicyForBackup"
}

resource "aws_backup_vault" "main" {
  count = var.enable_backup ? 1 : 0

  name = "${var.project_name}-${var.environment}-backup-vault"
  tags = merge(var.tags, { Name = "${var.project_name}-${var.environment}-backup-vault" })
}

resource "aws_backup_plan" "rds_daily" {
  count = var.enable_backup ? 1 : 0

  name = "${var.project_name}-${var.environment}-rds-daily"

  rule {
    rule_name         = "daily-backup"
    target_vault_name = aws_backup_vault.main[0].name
    schedule          = "cron(0 2 * * ? *)"

    lifecycle {
      delete_after = var.backup_retention_days
    }
  }

  tags = merge(var.tags, { Name = "${var.project_name}-${var.environment}-rds-backup-plan" })
}

resource "aws_backup_selection" "rds" {
  count = var.enable_backup ? 1 : 0

  name         = "${var.project_name}-${var.environment}-rds"
  plan_id      = aws_backup_plan.rds_daily[0].id
  iam_role_arn = aws_iam_role.backup[0].arn
  resources    = [var.rds_instance_arn]
}
