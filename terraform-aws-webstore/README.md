# terraform-aws-webstore

Production-ready AWS infrastructure for a containerised Node.js webstore, built with Terraform.
Deploys an EC2-based Docker application behind an Application Load Balancer with a PostgreSQL
RDS database, EFS shared storage, S3 static assets, full CloudWatch monitoring, and cost alerts —
all within the AWS Free Tier where possible.

---

## Table of Contents

- [Architecture Overview](#architecture-overview)
- [Deployment Model](#deployment-model)
- [AWS Services Used](#aws-services-used)
- [Project Structure](#project-structure)
- [Prerequisites](#prerequisites)
- [AWS Profile Setup](#aws-profile-setup)
- [Fresh Deployment — Step by Step](#fresh-deployment--step-by-step)
- [Day-to-Day Operations](#day-to-day-operations)
- [Cost Control](#cost-control)
- [Destroying the Infrastructure](#destroying-the-infrastructure)
- [Configuration Reference](#configuration-reference)
- [Tagging Strategy](#tagging-strategy)
- [Known Constraints](#known-constraints)

---

## Architecture Overview

```
Internet
    │
    ▼
[ALB] ── public subnets (10.0.1.0/24, 10.0.2.0/24)
    │
    ▼
[EC2 / ASG] ── private subnets (10.0.10.0/24, 10.0.20.0/24)
    │               │
    │           [EFS]  ← shared log volume across all instances
    │
    ├──▶ [RDS PostgreSQL] ── private subnet
    ├──▶ [S3]              ── static assets + product images
    ├──▶ [ECR]             ← Docker image registry
    └──▶ [SSM Param Store] ← DB credentials (free — replaces Secrets Manager)

[NAT Instance] ── public subnet → allows EC2 to reach ECR, SSM, internet
[SSM Session Manager] ← sole shell access method (no SSH keys, no bastion)
```

**Key design decisions:**

| Decision | Reason |
|---|---|
| ASG starts at 0 instances | No EC2 cost until app image is ready to deploy |
| Auto-deploy timer on EC2 | Instances self-update when new image is pushed — no second `terraform apply` |
| NAT Instance (t3.micro) instead of NAT Gateway | Saves ~$29/month |
| SSM Session Manager instead of SSH | No key management, full audit trail |
| SSM Parameter Store instead of Secrets Manager | Saves $0.40/month per secret |
| EFS Bursting mode | Free up to baseline throughput |
| ALB toggleable via `enable_alb` flag | Saves $0.54/day when not needed |
| `db.t3.micro` + 20 GB RDS | 100% within Free Tier limits |

---

## Deployment Model

Infrastructure and application deployment are **fully separated** — similar to the EKS pattern
where cluster nodes exist independently of application pods.

```
terraform apply          →  VPC, ALB, RDS, EFS, IAM, ASG (0 instances)
                                      ↓
./deploy.sh /path/to/app →  build image → push to ECR → scale ASG 0 → 1
                                      ↓
EC2 launches             →  bootstrap (~3 min) → auto-deploy timer pulls image → app live
```

**After the first deploy**, pushing a new image is all that is needed. The systemd timer
running on every EC2 instance polls ECR every 2 minutes and automatically replaces the
running container with the new image — no `terraform apply` required.

```
docker build && docker push   →  timer detects new image → hot-swaps container (~2 min)
```

---

## AWS Services Used

| Service | Purpose | Free Tier |
|---|---|---|
| **EC2 (t3.micro)** | Runs Docker container (app) | 750 hrs/month |
| **EC2 (t3.micro)** | NAT Instance — private subnet internet routing | 750 hrs/month |
| **Auto Scaling Group** | Scales EC2 between min=0, max=4 based on CPU | Free |
| **Application Load Balancer** | HTTP:80 → EC2:8080, sticky sessions | ~$16/month |
| **RDS PostgreSQL 15 (db.t3.micro)** | Relational database for webstore | 750 hrs + 20 GB free |
| **S3** | Static assets (images, CSS, JS), product photos | 5 GB free |
| **EFS** | Shared log volume mounted across all EC2 instances | Free up to baseline |
| **ECR** | Private Docker image registry | 500 MB free |
| **IAM** | EC2 instance role (ECR pull, SSM, S3, EFS, SSM Params) | Free |
| **SSM Parameter Store** | DB credentials (host, port, name, user, password) | Free |
| **SSM Session Manager** | Shell access to EC2 — replaces SSH | Free |
| **CloudWatch** | CPU, memory, disk, RDS alarms (7 alarms) | 10 alarms free |
| **SNS** | Email notifications for all alarms | 1000 emails/month free |
| **AWS Budgets** | Cost alerts at 50%, 75%, 100% of monthly limit | 2 budgets free |
| **VPC** | Isolated network with public + private subnets | Free |
| **S3 VPC Endpoint** | S3 traffic stays inside AWS (avoids NAT data cost) | Free |

---

## Project Structure

```
terraform-aws-webstore/
├── deploy.sh               # App deploy script: build → push ECR → scale ASG
├── bootstrap/              # One-time setup: creates S3 state bucket
│   ├── main.tf
│   ├── outputs.tf
│   └── variables.tf
│
├── envs/
│   └── test/               # Environment entry point — only module calls, no raw resources
│       ├── backend.tf      # S3 remote state configuration
│       ├── providers.tf    # AWS provider + default_tags
│       ├── main.tf         # Module wiring
│       ├── variables.tf    # Input variable declarations
│       ├── outputs.tf      # Exported values (ALB URL, ECR URL, RDS endpoint, etc.)
│       └── terraform.tfvars # Environment values — edit this to configure the stack
│
└── modules/
    ├── network/            # VPC, subnets, IGW, NAT instance, route tables, S3 endpoint
    ├── security/           # Security groups for ALB, EC2, RDS, EFS
    ├── iam/                # EC2 instance role, policies for ECR/SSM/S3/EFS
    ├── storage/            # S3 bucket (static assets), EFS filesystem + mount targets
    ├── database/           # RDS PostgreSQL, parameter group, subnet group, SSM params
    ├── compute/            # Launch template, ALB (conditional), ASG, scaling policy
    │   └── templates/
    │       └── user_data.sh.tpl  # EC2 bootstrap + auto-deploy timer
    ├── ecr/                # ECR private repository + lifecycle policy
    ├── monitoring/         # SNS topic, CloudWatch alarms (EC2 + RDS)
    └── cost-alerts/        # AWS Budgets, optional AWS Backup vault
```

Each module contains: `main.tf`, `variables.tf`, `outputs.tf`.

---

## Prerequisites

### Required tools

| Tool | Minimum version | Install |
|---|---|---|
| Terraform | >= 1.0 | [terraform.io/downloads](https://developer.hashicorp.com/terraform/install) |
| AWS CLI | >= 2.0 | [aws.amazon.com/cli](https://aws.amazon.com/cli/) |
| Docker | any | [docker.com](https://www.docker.com/) |

Verify:

```bash
terraform --version   # Terraform v1.x.x
aws --version         # aws-cli/2.x.x
docker --version      # Docker version x.x.x
```

### AWS account requirements

- AWS account with an **IAM user** (AdministratorAccess) — do not use the root user
- Access key ID and secret access key for that IAM user
- Region: **ap-south-1** (Mumbai)

---

## AWS Profile Setup

This project uses a dedicated AWS CLI profile named `aws-assignment` pointing to
account **150809276423**.

### Configure the profile

```bash
aws configure --profile aws-assignment
```

Enter when prompted:

```
AWS Access Key ID:     <your IAM user access key>
AWS Secret Access Key: <your IAM user secret key>
Default region name:   ap-south-1
Default output format: json
```

### Verify the profile

```bash
aws sts get-caller-identity --profile aws-assignment
```

Expected output:

```json
{
    "UserId": "AIDA...",
    "Account": "150809276423",
    "Arn": "arn:aws:iam::150809276423:user/<your-iam-user>"
}
```

> `providers.tf` has `profile = "aws-assignment"` hardcoded — Terraform always uses this
> profile regardless of the `AWS_PROFILE` environment variable.

---

## Fresh Deployment — Step by Step

### Step 1 — Bootstrap (run once per account)

Creates the S3 bucket and lock file used to store Terraform remote state.

```bash
cd terraform-aws-webstore/bootstrap
export AWS_PROFILE=aws-assignment
terraform init
terraform apply
```

Note the output bucket name:

```
tfstate_bucket_name = "aws-assignment-webstore-tfstate-150809276423"
```

> If you are using a different AWS account, update `bucket` in `envs/test/backend.tf`
> to match your account ID before proceeding.

### Step 2 — Configure your settings

Open `envs/test/terraform.tfvars` and set at minimum:

```hcl
alert_email          = "your-email@example.com"  # receives all alarm + budget notifications
monthly_budget_limit = 40                         # USD — alert threshold
```

### Step 3 — Deploy infrastructure

```bash
cd terraform-aws-webstore/envs/test
terraform init
terraform apply
```

Takes **~10–15 minutes**. RDS takes the longest (~5–8 min).

What gets created — everything **except EC2 app instances**:

- VPC, subnets, NAT instance, route tables
- ALB, target group, listener
- RDS PostgreSQL (available and running)
- EFS filesystem + mount targets
- S3 bucket
- ECR repository
- IAM roles and policies
- CloudWatch alarms, SNS topic, Budget

> ASG is created with `desired = 0` — no app EC2 instances launch yet.
> This avoids health check failures and wasted compute before the image exists.

### Step 4 — Confirm SNS email subscription

AWS sends a confirmation email to your `alert_email` address.
Click **Confirm subscription** to activate alarm notifications.

### Step 5 — Deploy the application

Run the deploy script from the repo root, passing the path to your Node.js app:

```bash
cd terraform-aws-webstore
./deploy.sh /path/to/your/nodejs/app
```

The script does the following automatically:

1. Reads ECR URL and ASG name from Terraform outputs
2. Authenticates Docker to ECR
3. Builds the Docker image from your app's `Dockerfile`
4. Pushes the image to ECR
5. Scales the ASG from 0 → 1 (launches one EC2 instance)

EC2 bootstrap takes ~3–5 minutes (OS packages, EFS mount, ECR auth).
The app is live within ~5 minutes of the instance starting.

### Step 6 — Get the application URL

```bash
cd terraform-aws-webstore/envs/test
terraform output application_url
```

Test it:

```bash
curl http://<alb-dns-name>/health
```

---

## Day-to-Day Operations

### Redeploy after a code change

No `terraform apply` needed — just push a new image:

```bash
cd terraform-aws-webstore
./deploy.sh /path/to/your/nodejs/app
```

The systemd timer running on each EC2 instance checks ECR every 2 minutes.
When it detects a new image it pulls and hot-swaps the container automatically.

### View infrastructure outputs

```bash
cd terraform-aws-webstore/envs/test
terraform output                    # all outputs
terraform output application_url    # ALB URL
terraform output ecr_repository_url
terraform output db_endpoint
terraform output db_ssm_prefix      # SSM path prefix for DB credentials
```

### Shell access to EC2 (no SSH needed)

```bash
# Find the running instance ID
INSTANCE_ID=$(aws ec2 describe-instances \
  --filters "Name=tag:Name,Values=aws-assignment-test-app" \
            "Name=instance-state-name,Values=running" \
  --query "Reservations[0].Instances[0].InstanceId" \
  --output text --profile aws-assignment)

# Open a shell via SSM Session Manager
aws ssm start-session --target $INSTANCE_ID --profile aws-assignment
```

Useful paths inside the instance:

| Path | Contents |
|---|---|
| `/var/log/user-data.log` | Full EC2 bootstrap log |
| `/var/log/app-deploy.log` | Auto-deploy timer log |
| `/var/log/app/` | Application logs (EFS-backed, shared across instances) |
| `/etc/app.env` | DB credentials fetched from SSM (root-only, mode 600) |

### Scale instances manually (without terraform apply)

```bash
# Scale up to 2 for HA testing
aws autoscaling set-desired-capacity \
  --auto-scaling-group-name <asg-name> \
  --desired-capacity 2 \
  --profile aws-assignment

# Scale back to 1
aws autoscaling set-desired-capacity \
  --auto-scaling-group-name <asg-name> \
  --desired-capacity 1 \
  --profile aws-assignment
```

### Validate and format Terraform code

```bash
cd terraform-aws-webstore/envs/test
terraform validate
terraform fmt -recursive
```

---

## Cost Control

### Toggle the ALB off to save $0.54/day

When not actively testing HTTP traffic, destroy only the ALB while keeping EC2 and RDS running:

```bash
# Destroy ALB only
terraform apply -var="enable_alb=false"

# Restore ALB
terraform apply
```

### Scale EC2 to zero when not needed

```bash
aws autoscaling set-desired-capacity \
  --auto-scaling-group-name <asg-name> \
  --desired-capacity 0 \
  --profile aws-assignment
```

Re-deploy when ready with `./deploy.sh`.

### Estimated monthly costs

| Scenario | EC2 | ALB | RDS | NAT | Total |
|---|---|---|---|---|---|
| Full deployment 24/7 | ~$0 free tier | ~$16 | ~$0 free tier | ~$7 | **~$23/month** |
| ALB on 8 hrs/day | ~$0 | ~$4 | ~$0 | ~$7 | **~$11/month** |
| EC2 scaled to 0 | $0 | ~$16 | ~$0 | ~$7 | **~$23/month** |
| Everything destroyed | $0 | $0 | $0 | $0 | **$0** |

> Free Tier: 750 hrs/month for t3.micro EC2 and 750 hrs/month for db.t3.micro RDS.
> With `asg_desired = 1` and a single NAT instance you stay within Free Tier.

---

## Destroying the Infrastructure

> **Always destroy `envs/test` before `bootstrap`.**
> Destroying bootstrap first deletes the state bucket, leaving all resources running
> with no Terraform state — requiring manual AWS Console/CLI cleanup.

### Step 1 — Destroy main environment

```bash
cd terraform-aws-webstore/envs/test
export AWS_PROFILE=aws-assignment
terraform destroy
```

Type `yes` when prompted. Takes ~10 minutes (RDS deletion is the slowest).

### Step 2 — Destroy bootstrap

```bash
cd terraform-aws-webstore/bootstrap
terraform destroy
```

The S3 bucket has `force_destroy = true` — Terraform automatically deletes all
versioned state files before removing the bucket. No manual cleanup needed.

---

## Configuration Reference

All configurable values live in `envs/test/terraform.tfvars`:

| Variable | Default | Description |
|---|---|---|
| `project_name` | `aws-assignment` | Prefix for all resource names |
| `environment` | `test` | Environment label |
| `region` | `ap-south-1` | AWS region |
| `owner` | `fnislar` | Owner tag value (used in budget filter) |
| `vpc_cidr` | `10.0.0.0/16` | VPC CIDR block |
| `public_subnet_cidrs` | `[10.0.1.0/24, 10.0.2.0/24]` | Two public subnets (ALB, NAT) |
| `private_subnet_cidrs` | `[10.0.10.0/24, 10.0.20.0/24]` | Two private subnets (EC2, RDS) |
| `nat_instance_type` | `t3.micro` | NAT instance — must be free-tier eligible |
| `instance_type` | `t3.micro` | App EC2 instance type |
| `asg_min` | `0` | ASG minimum — 0 means infra exists but no EC2 until deploy |
| `asg_desired` | `0` | ASG desired — set by `deploy.sh`, not terraform |
| `asg_max` | `4` | ASG maximum instances |
| `db_name` | `webstore` | PostgreSQL database name |
| `db_username` | `webstore_admin` | PostgreSQL master username |
| `db_instance_class` | `db.t3.micro` | RDS instance class |
| `db_allocated_storage` | `20` | RDS storage in GB (20 = free tier max) |
| `backup_retention_days` | `1` | RDS automated backup retention |
| `alert_email` | *(required)* | Email for CloudWatch + budget alerts |
| `monthly_budget_limit` | `40` | Budget alert threshold in USD |
| `enable_backup` | `false` | AWS Backup vault — adds ~$1/month, leave false |
| `enable_alb` | `true` | Toggle ALB on/off for cost savings |

---

## Tagging Strategy

All resources carry the following tags, applied automatically via `default_tags` in `providers.tf`:

| Tag | Value | Purpose |
|---|---|---|
| `SBU` | `HMS` | Business unit for cost allocation |
| `Environment` | `test` | Environment separation |
| `Project` | `AWS-Assignment` | Project cost grouping |
| `Owner` | `fnislar` | Individual ownership (used by budget filter) |
| `ManagedBy` | `terraform` | Identifies IaC-managed resources |
| `Name` | *(per resource)* | Console visibility — set on every resource |

The AWS Budget filters on the `Owner` tag to track only this project's spend.

---

## Known Constraints

| Constraint | Detail |
|---|---|
| **SSM paths cannot start with `/aws`** | AWS reserves all paths starting with `/aws*`. DB credential paths use `/webstore/test/db/` instead of `/aws-assignment/test/db/`. |
| **ALB name max 32 characters** | Uses `name` (fixed) instead of `name_prefix` for ALB and Target Group to stay within the AWS limit. |
| **Free Tier instance types (ap-south-1, account 150809276423)** | `t3.micro` is free-tier eligible. `t3.nano` and `t2.micro` are NOT in this account. |
| **Security group descriptions** | AWS enforces `^[0-9A-Za-z_ .:/()#,@\[\]+=&;{}!$*-]*$` — em dashes (`—`) are rejected. Use `:` instead. |
| **No SSH access** | EC2 instances have no key pair configured. Use SSM Session Manager for shell access. |
| **Bootstrap before envs/test** | The S3 state bucket is created by bootstrap. Always run bootstrap first. |
| **RDS subnet group description** | Same character restriction as security groups — no em dashes. |
