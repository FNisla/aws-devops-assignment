data "aws_availability_zones" "available" {
  state = "available"
}

data "aws_caller_identity" "current" {}

locals {
  ecr_registry = "${data.aws_caller_identity.current.account_id}.dkr.ecr.${var.region}.amazonaws.com"

  common_tags = {
    SBU         = "HMS"
    Environment = var.environment
    Project     = "AWS-Assignment"
    Owner       = var.owner
    ManagedBy   = "terraform"
  }
}

# ── 1. Network ────────────────────────────────
module "network" {
  source = "../../modules/network"

  project_name         = var.project_name
  environment          = var.environment
  region               = var.region
  vpc_cidr             = var.vpc_cidr
  public_subnet_cidrs  = var.public_subnet_cidrs
  private_subnet_cidrs = var.private_subnet_cidrs
  availability_zones   = slice(data.aws_availability_zones.available.names, 0, 2)
  nat_instance_type    = var.nat_instance_type

  tags = local.common_tags
}

# ── 2. Security Groups ────────────────────────
module "security" {
  source = "../../modules/security"

  project_name = var.project_name
  environment  = var.environment
  vpc_id       = module.network.vpc_id
  vpc_cidr     = module.network.vpc_cidr

  tags = local.common_tags

  depends_on = [module.network]
}

# ── 3. ECR ────────────────────────────────────
module "ecr" {
  source = "../../modules/ecr"

  project_name = var.project_name
  environment  = var.environment

  tags = local.common_tags
}

# ── 4. Storage (S3 + EFS) ─────────────────────
module "storage" {
  source = "../../modules/storage"

  project_name       = var.project_name
  environment        = var.environment
  private_subnet_ids = module.network.private_subnet_ids
  efs_sg_id          = module.security.efs_sg_id

  tags = local.common_tags

  depends_on = [module.network, module.security]
}

# ── 5. Database (RDS + SSM params) ───────────
module "database" {
  source = "../../modules/database"

  project_name          = var.project_name
  environment           = var.environment
  private_subnet_ids    = module.network.private_subnet_ids
  rds_sg_id             = module.security.rds_sg_id
  db_name               = var.db_name
  db_username           = var.db_username
  db_instance_class     = var.db_instance_class
  db_allocated_storage  = var.db_allocated_storage
  backup_retention_days = var.backup_retention_days

  tags = local.common_tags

  depends_on = [module.network, module.security]
}

# ── 6. IAM ────────────────────────────────────
module "iam" {
  source = "../../modules/iam"

  project_name          = var.project_name
  environment           = var.environment
  s3_bucket_arn         = module.storage.s3_bucket_arn
  efs_arn               = module.storage.efs_arn
  db_ssm_parameter_arns = module.database.db_ssm_parameter_arns

  tags = local.common_tags

  depends_on = [module.storage, module.database]
}

# ── 7. Compute (ALB + ASG + Launch Template) ──
module "compute" {
  source = "../../modules/compute"

  project_name              = var.project_name
  environment               = var.environment
  region                    = var.region
  vpc_id                    = module.network.vpc_id
  public_subnet_ids         = module.network.public_subnet_ids
  private_subnet_ids        = module.network.private_subnet_ids
  alb_sg_id                 = module.security.alb_sg_id
  ec2_sg_id                 = module.security.ec2_sg_id
  ec2_instance_profile_name = module.iam.ec2_instance_profile_name
  efs_id                    = module.storage.efs_id
  ecr_registry              = local.ecr_registry
  ecr_image_url             = module.ecr.repository_url
  db_ssm_prefix             = module.database.db_ssm_prefix
  s3_bucket_name            = module.storage.s3_bucket_name
  instance_type             = var.instance_type
  asg_min                   = var.asg_min
  asg_desired               = var.asg_desired
  asg_max                   = var.asg_max
  enable_alb                = var.enable_alb

  tags = local.common_tags

  depends_on = [module.network, module.security, module.iam, module.storage, module.database]
}

# ── 8. Monitoring (CloudWatch + SNS) ──────────
module "monitoring" {
  source = "../../modules/monitoring"

  project_name            = var.project_name
  environment             = var.environment
  alert_email             = var.alert_email
  asg_name                = module.compute.asg_name
  db_instance_id          = module.database.db_instance_id
  enable_alb              = module.compute.alb_enabled
  alb_arn_suffix          = module.compute.alb_arn_suffix
  target_group_arn_suffix = module.compute.target_group_arn_suffix

  tags = local.common_tags

  depends_on = [module.compute, module.database]
}

# ── 9. Cost Alerts (Budgets + optional Backup) ─
module "cost_alerts" {
  source = "../../modules/cost-alerts"

  project_name          = var.project_name
  environment           = var.environment
  alert_email           = var.alert_email
  owner_tag             = var.owner
  monthly_budget_limit  = var.monthly_budget_limit
  enable_backup         = var.enable_backup
  backup_retention_days = var.backup_retention_days
  rds_instance_arn      = module.database.db_instance_arn

  tags = local.common_tags

  depends_on = [module.database]
}
