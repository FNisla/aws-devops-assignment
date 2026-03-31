# Terraform AWS Rules — terraform-aws-webstore

These rules MUST be followed when creating or updating any Terraform file in this project.
They are derived from real errors encountered during `terraform plan` / `terraform apply`.

---

## 1. Security Group Descriptions — No Em Dashes

AWS enforces a strict character set on security group `description` fields (both at the
resource level and inside `ingress`/`egress` blocks):

```
Allowed: ^[0-9A-Za-z_ .:/()#,@\[\]+=&;{}!$*-]*$
```

**NEVER use** `—` (em dash) in any `description` field inside:
- `aws_security_group`
- `ingress {}` blocks
- `egress {}` blocks

**Use `:` or `-` instead.**

```hcl
# WRONG — will fail with: doesn't comply with restrictions
description = "EC2 app instances — port 8080 from ALB only"

# CORRECT
description = "EC2 app instances: port 8080 from ALB only"
```

This restriction does NOT apply to:
- Terraform `variable` / `output` `description` fields (those are local metadata)
- `alarm_description` in `aws_cloudwatch_metric_alarm` (AWS allows free text there)
- `aws_db_subnet_group` description

---

## 2. ASG Target Tracking Policy — Valid Arguments Only

`aws_autoscaling_policy` with `policy_type = "TargetTrackingScaling"` has a specific
schema. The following arguments are **NOT valid** inside `target_tracking_configuration {}`:

```hcl
# WRONG — these do not exist in target_tracking_configuration
scale_in_cooldown  = 300
scale_out_cooldown = 60
estimated_instance_warmup = 120
```

**Correct schema:**

```hcl
resource "aws_autoscaling_policy" "cpu_target" {
  name                   = "..."
  autoscaling_group_name = aws_autoscaling_group.app.name
  policy_type            = "TargetTrackingScaling"

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }
    target_value     = 70.0
    disable_scale_in = false   # only valid optional arg here
  }
}
```

Cooldown values for TargetTracking are controlled at the ASG level
(`default_cooldown`) or via `estimated_instance_warmup` at the policy top level
(not inside the nested block):

```hcl
resource "aws_autoscaling_policy" "cpu_target" {
  name                      = "..."
  autoscaling_group_name    = aws_autoscaling_group.app.name
  policy_type               = "TargetTrackingScaling"
  estimated_instance_warmup = 120   # TOP LEVEL, not inside target_tracking_configuration

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }
    target_value = 70.0
  }
}
```

---

## 3. count Resources in Outputs — Always Use Index

When a resource uses `count`, ALL references to it (in outputs, other resources, locals)
MUST include an index. Bare references will fail with "Missing resource instance key".

```hcl
# WRONG — fails when count is set
value = aws_backup_vault.main.name

# CORRECT
value = var.enable_backup ? aws_backup_vault.main[0].name : ""
```

Pattern for conditional resources (`count = var.flag ? 1 : 0`):

```hcl
output "example" {
  value = var.enable_feature ? aws_some_resource.name[0].attribute : ""
}
```

---

## 4. Backend Config — Always Include profile and Use dynamodb_table

The S3 backend **must** include `profile = "aws-assignment"` otherwise Terraform uses the
default AWS profile for state operations (which may differ from the provider profile and
cause 403 AccessDenied errors on S3 PutObject).

`use_lockfile = true` uses S3 conditional writes (`STREAMING-UNSIGNED-PAYLOAD-TRAILER`)
which fail with 403 in this account. Use `dynamodb_table` instead (bootstrap creates it).

```hcl
# WRONG — no profile, uses default credentials; use_lockfile fails with 403
terraform {
  backend "s3" {
    bucket       = "my-bucket"
    key          = "path/to/state"
    region       = "ap-south-1"
    use_lockfile = true
  }
}

# CORRECT
terraform {
  backend "s3" {
    bucket         = "my-bucket"
    key            = "path/to/state"
    region         = "ap-south-1"
    profile        = "aws-assignment"
    dynamodb_table = "aws-assignment-webstore-locks"
    encrypt        = true
  }
}
```

---

## 5. Resources That Do NOT Support tags

Do not add a `tags` argument to these resource types — they will error:

| Resource | Reason |
|---|---|
| `aws_route_table_association` | Join resource, no tag support |
| `aws_iam_role_policy` | Inline policy, embedded in role |
| `aws_iam_role_policy_attachment` | Attachment resource, no tag support |
| `aws_iam_instance_profile` | Actually supports tags — add them |
| `aws_s3_bucket_versioning` | Sub-config resource |
| `aws_s3_bucket_public_access_block` | Sub-config resource |
| `aws_s3_bucket_policy` | Sub-config resource |
| `aws_s3_bucket_server_side_encryption_configuration` | Sub-config resource |
| `aws_s3_bucket_lifecycle_configuration` | Sub-config resource |
| `aws_s3_bucket_cors_configuration` | Sub-config resource |
| `aws_efs_mount_target` | Sub-resource, no tag support |
| `aws_ecr_lifecycle_policy` | Policy resource, no tag support |
| `aws_sns_topic_subscription` | Subscription resource, no tag support |
| `aws_autoscaling_policy` | No tags argument in provider |
| `aws_budgets_budget` | No tags argument in provider |
| `aws_backup_selection` | No tags argument in provider |

Tag the parent resource (e.g., the S3 bucket, not its sub-configs).

---

## 6. All Taggable Resources Must Use merge(var.tags, { Name = "..." })

Every resource that supports `tags` must include both the module-level tags AND a Name tag:

```hcl
# WRONG — missing Name tag
tags = var.tags

# CORRECT — adds Name on top of all project tags
tags = merge(var.tags, {
  Name = "${var.project_name}-${var.environment}-<purpose>"
})
```

The `default_tags` in `providers.tf` covers the 5 required project tags
(SBU, Environment, Project, Owner, ManagedBy) automatically. The explicit
`tags = merge(var.tags, { Name = "..." })` adds the Name tag for console visibility.

---

## 7. AWS Profile

This project uses the `aws-assignment` profile (account: 150809276423).
Both `envs/test/providers.tf` and `bootstrap/main.tf` have `profile = "aws-assignment"`.

Before running any Terraform or AWS CLI commands:
```bash
export AWS_PROFILE=aws-assignment
aws sts get-caller-identity  # should show account 150809276423
```

---

## 8. Deployment Order

Always run bootstrap before the main environment — it creates the S3 state bucket and lock table.

```bash
# 1. Bootstrap (only once per account)
cd terraform-aws-webstore/bootstrap
terraform init && terraform apply

# 2. Update backend.tf with the bucket name from bootstrap output

# 3. Main environment
cd terraform-aws-webstore/envs/test
terraform init
terraform plan
terraform apply
```

---

## 9. enable_alb Flag — Conditional Resource References

When `enable_alb = false`, ALB/TG/Listener resources don't exist.
Any reference to them outside the compute module must handle the empty string case:

```hcl
# In outputs
value = module.compute.alb_enabled ? "http://${module.compute.alb_dns_name}" : "ALB disabled"

# In monitoring module — alarm uses count
resource "aws_cloudwatch_metric_alarm" "alb_unhealthy_hosts" {
  count = var.enable_alb ? 1 : 0
  ...
}
```

---

## 10. Module Structure Rules

- `envs/test/` contains ONLY module calls — no raw `resource` blocks
- Every module must expose a `tags` variable of type `map(string)`
- Secrets (DB password) use `random_password` — never hardcoded
- SSM Parameter Store for credentials (NOT Secrets Manager — costs $0.40/month)
- `name_prefix` preferred over `name` on resources that may be recreated
  (prevents name collision during `create_before_destroy` lifecycle)

---

## 11. Free Tier Instance Types

`t3.nano` is **NOT** Free Tier eligible. Use `t2.micro` for any instance that must stay within Free Tier:

```hcl
# WRONG — t3.nano not free-tier eligible (RunInstances error)
nat_instance_type = "t3.nano"

# CORRECT
nat_instance_type = "t2.micro"
```

Free Tier eligible types in ap-south-1 for account 150809276423: `t3.micro`, `t4g.micro`, `t3.small`, `t4g.small`.
`t2.micro` and `t3.nano` are **NOT** free-tier eligible in this account.
Use `t3.micro` for NAT instances.

---

## 12. SSM Parameter Names — No /aws Prefix

AWS reserves all SSM parameter paths starting with `/aws` (case-sensitive).
The project name `aws-assignment` starts with `aws`, so `/aws-assignment/...` is blocked.

```hcl
# WRONG — AccessDeniedException: No access to reserved parameter name
name = "/aws-assignment/test/db/host"

# CORRECT — use a non-aws prefix
name = "/webstore/test/db/host"
```

The database module uses `var.ssm_prefix` (default `/webstore`) — never pass `project_name` directly as the SSM path root.

---

## 13. RDS DB Subnet Group Description — Same Character Restriction as SGs

`aws_db_subnet_group` description also rejects non-printable characters and em dashes.

```hcl
# WRONG — "must not contain non-printable control characters"
description = "RDS subnet group — private subnets across 2 AZs"

# CORRECT
description = "RDS subnet group: private subnets across 2 AZs"
```

This applies to ANY AWS resource `description` field — always use `:` or `-` instead of `—`.
