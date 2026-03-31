# AWS Webstore — System Architecture
**Region**: ap-south-1 (Mumbai) | **Updated**: enable_alb flag added (ported from terraform-aws-sprout)

---

## EC2 Instance — t3.micro Specification

```
┌──────────────────────────────────────────────────────────┐
│                  t3.micro (App Server)                   │
├─────────────────┬────────────────────────────────────────┤
│ vCPUs           │ 2 (burstable, not dedicated)           │
│ Memory          │ 1 GiB RAM                              │
│ Baseline CPU    │ 10% of 2 vCPUs (burst to 100%)        │
│ CPU Credits     │ 12 credits earned/hour                 │
│                 │ 1 credit = 1 vCPU @ 100% for 1 min    │
│ Network         │ Up to 5 Gbps                           │
│ EBS Bandwidth   │ Up to 2,085 Mbps                       │
│ Storage         │ EBS-only (20 GB gp3, encrypted)        │
│ Free Tier       │ 750 hrs/month — 1 instance = FREE      │
│ Cost            │ $0.0116/hr ($8.47/month if not free)   │
└─────────────────┴────────────────────────────────────────┘

Burstable CPU explained:
  - At 10% baseline, earns 12 CPU credits/hour
  - 1 credit lets the instance burst to 100% CPU for 1 minute
  - Node.js idle = ~2-5% CPU → credits accumulate continuously
  - Handles traffic spikes (e.g. page loads, DB queries) by burning credits
  - Unlimited mode (default on t3): never throttled even if credits run out
    (charges for extra usage instead — minimal for this app)

Why t3.micro is sufficient for this Node.js app:
  - App serves HTML pages + JSON API → low CPU per request
  - PostgreSQL queries are offloaded to RDS (no CPU on EC2)
  - S3 serves static files directly to browser (no CPU on EC2)
  - Estimated steady-state: <5% CPU, ~200-300 MB RAM used
  - 1 GiB RAM is the limiting factor — monitor with CloudWatch
```

---

## Why We Use 1 EC2 Instance (Not 2)

```
ORIGINAL DESIGN (2 instances — over-engineered for assignment):
  ┌─────────┐  ┌─────────┐
  │ EC2 AZ-a│  │ EC2 AZ-b│  ← simultaneous, active-active
  └─────────┘  └─────────┘
  Cost: 1,460 hrs/month → 710 hrs paid = $8.24/month extra

CURRENT DESIGN (1 instance — correct for assignment):
  ┌─────────┐
  │ EC2 AZ-a│  ← single running instance
  └─────────┘
  ASG monitors health → replaces in any AZ if it fails
  Cost: 730 hrs/month → fully within 750 free tier = $0.00

HA still achieved via:
  ✓ ASG auto-replaces failed instance in <2 min
  ✓ ALB health check detects failure and stops routing
  ✓ ASG can span both AZs → replacement may land in AZ-b
  ✓ Scale to 2+ with: asg_desired = 2 in terraform.tfvars
```

---

## ALB Toggle Flag — Ported from terraform-aws-sprout

```
PATTERN SOURCE: terraform-aws-sprout/modules/ingress/main.tf
  enable_terraform_alb = false  (default off — ALB managed by K8s LBC)

ADAPTED FOR WEBSTORE: modules/compute/variables.tf
  enable_alb = true             (default on — ALB managed by Terraform)

HOW IT WORKS:
  enable_alb = true  → ALB + Target Group + Listener created
                        ASG registers instances to Target Group
                        health_check_type = "ELB"
                        ALB CloudWatch alarm created

  enable_alb = false → ALB + Target Group + Listener DESTROYED
                        ASG runs without Target Group (no external traffic)
                        health_check_type = "EC2" (fallback)
                        ALB CloudWatch alarm REMOVED
                        EC2 + RDS + NAT + EFS continue running unchanged

COST IMPACT:
  ALB on  → $0.78/day  ($0.54 ALB + $0.10 LCU + $0.14 NAT)
  ALB off → $0.14/day  ($0.14 NAT only)
  Saving  → $0.64/day = 82% cheaper with ALB off

USAGE:
  # Evening (stop paying for ALB):
  terraform apply -var="enable_alb=false"    ← destroys ALB in ~30s

  # Morning (restore ALB, EC2 already running):
  terraform apply                             ← ALB back in ~30s
  # No 8-minute bootstrap wait — EC2 was never stopped

WHY THIS IS FASTER THAN DESTROYING COMPUTE:
  Old pattern: terraform destroy -target=module.compute
               → EC2 terminated → next morning: 8 min bootstrap
  New pattern: terraform apply -var="enable_alb=false"
               → only ALB removed → EC2 stays up, app ready immediately
```

---

## 1. Full System Architecture — ALB Enabled (enable_alb=true)

```
┌──────────────────────────────────────────────────────────────────────────────────────────┐
│                                     INTERNET                                             │
└──────────────────────────────────────┬───────────────────────────────────────────────────┘
                                       │ HTTP :80
                                       ▼
┌──────────────────────────────────────────────────────────────────────────────────────────┐
│  AWS CLOUD — ap-south-1                                                                  │
│                                                                                          │
│  ┌───────────────────────────────────────────────────────────────────────────────────┐   │
│  │  VPC  10.0.0.0/16   (DNS hostnames + resolution enabled)                          │   │
│  │                                                                                   │   │
│  │  ┌───────────────────────────────┐   ┌──────────────────────────────────────────┐ │   │
│  │  │  AZ-a  ap-south-1a            │   │  AZ-b  ap-south-1b                       │ │   │
│  │  │                               │   │                                          │ │   │
│  │  │  PUBLIC  10.0.1.0/24          │   │  PUBLIC  10.0.2.0/24                     │ │   │
│  │  │  ┌───────────────────────┐    │   │  ┌─────────────────────────────────────┐ │ │   │
│  │  │  │  ALB Node [TOGGLE]    │◄───┼───┼─►│  ALB Node [TOGGLE]                  │ │ │   │
│  │  │  │  enable_alb=true      │    │   │  │  enable_alb=true                    │ │ │   │
│  │  │  └───────────────────────┘    │   │  └─────────────────────────────────────┘ │ │   │
│  │  │                               │   │                                          │ │   │
│  │  │  ┌───────────────────────┐    │   │  (NAT only in AZ-a, routes all private)  │ │   │
│  │  │  │  NAT Instance t3.nano │    │   │                                          │ │   │
│  │  │  │  source_dest=false    │    │   │                                          │ │   │
│  │  │  │  IP masquerade        │    │   │                                          │ │   │
│  │  │  └──────────┬────────────┘    │   │                                          │ │   │
│  │  │             │                 │   │                                          │ │   │
│  │  │  PRIVATE  10.0.10.0/24        │   │  PRIVATE  10.0.20.0/24                   │ │   │
│  │  │  ┌───────────────────────┐    │   │  ┌─────────────────────────────────────┐ │ │   │
│  │  │  │  EC2  t3.micro        │    │   │  │  (empty — ASG places instance here  │ │ │   │
│  │  │  │  2 vCPU, 1 GiB RAM   │    │   │  │   if AZ-a instance fails)           │ │ │   │
│  │  │  │  10% baseline CPU     │    │   │  └─────────────────────────────────────┘ │ │   │
│  │  │  │  Docker: webstore:8080│    │   │                                          │ │   │
│  │  │  │  /var/log/app → EFS   │    │   │                                          │ │   │
│  │  │  │  ASG managed          │    │   │                                          │ │   │
│  │  │  └───────────────────────┘    │   │                                          │ │   │
│  │  │                               │   │                                          │ │   │
│  │  │  ┌───────────────────────┐    │   │  ┌─────────────────────────────────────┐ │ │   │
│  │  │  │  RDS PostgreSQL 15    │    │   │  │  (DB subnet group spans both AZs    │ │ │   │
│  │  │  │  db.t3.micro          │    │   │  │   for future Multi-AZ upgrade)      │ │ │   │
│  │  │  │  20 GB gp2, encrypted │    │   │  └─────────────────────────────────────┘ │ │   │
│  │  │  │  Single-AZ            │    │   │                                          │ │   │
│  │  │  └───────────────────────┘    │   │                                          │ │   │
│  │  │                               │   │                                          │ │   │
│  │  │  ┌───────────────────────┐    │   │  ┌─────────────────────────────────────┐ │ │   │
│  │  │  │  EFS Mount Target     │◄───┼───┼─►│  EFS Mount Target                   │ │ │   │
│  │  │  │  NFS :2049            │    │   │  │  NFS :2049                          │ │ │   │
│  │  │  └───────────────────────┘    │   │  └─────────────────────────────────────┘ │ │   │
│  │  └───────────────────────────────┘   └──────────────────────────────────────────┘ │   │
│  └───────────────────────────────────────────────────────────────────────────────────┘   │
│                                                                                          │
│  REGIONAL SERVICES (outside VPC — accessed via NAT or VPC endpoint)                      │
│                                                                                          │
│  ┌──────────────┐  ┌──────────────────┐  ┌──────────────────┐  ┌──────────────────┐    │
│  │  Amazon ECR  │  │    Amazon S3     │  │  SSM Parameter   │  │   CloudWatch     │    │
│  │  Docker image│  │  /static/*       │  │  Store (FREE)    │  │   Metrics +      │    │
│  │  webstore:   │  │  /products/*     │  │  /aws-assignment/│  │   7 Alarms       │    │
│  │  latest      │  │  (public read)   │  │  /test/db/*      │  │   (ALB alarm     │    │
│  │              │  │                  │  │  host,name,user, │  │   conditional on │    │
│  │  pull via NAT│  │  S3 VPC Endpoint │  │  password,port   │  │   enable_alb)    │    │
│  └──────────────┘  └──────────────────┘  └──────────────────┘  └────────┬─────────┘    │
│                          (free gateway)        (replaces $0.40/month                     │
│                                                Secrets Manager)          │               │
│                                                                          ▼               │
│  ┌──────────────┐  ┌──────────────────┐  ┌──────────────────┐  ┌──────────────────┐    │
│  │  AWS Budgets │  │  AWS Systems     │  │  Amazon SNS      │  │  SNS Topic       │    │
│  │  $40 cap     │  │  Manager (SSM)   │  │  → Email alerts  │  │  → Email:        │    │
│  │  50/75/100%  │  │  Session Manager │  │  fnislar@gmail   │  │  fnislar@gmail   │    │
│  │  alerts      │  │  (no SSH/port22) │  │                  │  │                  │    │
│  └──────────────┘  └──────────────────┘  └──────────────────┘  └──────────────────┘    │
│                                                                                          │
└──────────────────────────────────────────────────────────────────────────────────────────┘

NOTE: AWS Backup REMOVED — RDS native automated backup (free) is sufficient
      Secrets Manager REMOVED — SSM Parameter Store used instead (free)
      ALB TOGGLEABLE — enable_alb=false destroys ALB, EC2 stays up
```

---

## 2. Architecture When ALB is Disabled (enable_alb=false)

```
                    ✗ NO INTERNET ACCESS (ALB destroyed)

┌──────────────────────────────────────────────────────────────────────────────────────────┐
│  AWS CLOUD — ap-south-1                                                                  │
│                                                                                          │
│  ┌───────────────────────────────────────────────────────────────────────────────────┐   │
│  │  VPC  10.0.0.0/16                                                                 │   │
│  │                                                                                   │   │
│  │  PUBLIC  10.0.1.0/24        PUBLIC  10.0.2.0/24                                   │   │
│  │  ┌─────────────────┐        ┌─────────────────┐                                  │   │
│  │  │ NAT t3.nano     │        │   (empty)       │                                  │   │
│  │  │ [RUNNING $0.14] │        │                 │                                  │   │
│  │  └────────┬────────┘        └─────────────────┘                                  │   │
│  │           │                                                                       │   │
│  │  PRIVATE  10.0.10.0/24      PRIVATE  10.0.20.0/24                                 │   │
│  │  ┌─────────────────┐        ┌─────────────────┐                                  │   │
│  │  │ EC2 t3.micro    │        │   (empty)       │                                  │   │
│  │  │ [RUNNING $0.00] │        │                 │                                  │   │
│  │  │ App still up    │        └─────────────────┘                                  │   │
│  │  │ :8080 listening │                                                              │   │
│  │  │ health_check=EC2│  ← ASG uses EC2 health when no ALB                         │   │
│  │  └─────────────────┘                                                              │   │
│  │                                                                                   │   │
│  │  ┌─────────────────┐  ┌─────────────────┐                                        │   │
│  │  │ RDS PostgreSQL  │  │ EFS Mount Target │                                        │   │
│  │  │ [RUNNING $0.00] │  │ [RUNNING $0.00] │                                        │   │
│  │  └─────────────────┘  └─────────────────┘                                        │   │
│  └───────────────────────────────────────────────────────────────────────────────────┘   │
└──────────────────────────────────────────────────────────────────────────────────────────┘

TOTAL COST: $0.14/day (NAT only)
RESTORED WITH: terraform apply (30 seconds, no EC2 bootstrap wait)
```

---

## 3. Security Group Flow

```
INTERNET
   │
   │ :80 TCP
   ▼
┌─────────────────────────────────────────┐
│  ALB-SG  [conditional: enable_alb=true] │
│  INBOUND:  TCP :80   ← 0.0.0.0/0       │
│  OUTBOUND: TCP :8080 → EC2-SG (by ref) │
└────────────────────┬────────────────────┘
                     │ :8080
                     ▼
┌─────────────────────────────────────────┐
│  EC2-SG  (t3.micro — 1 instance)        │
│  INBOUND:  TCP :8080 ← ALB-SG ONLY     │
│  OUTBOUND: ALL → 0.0.0.0/0             │
│    (ECR pull, SSM, CloudWatch via NAT) │
└──────────┬──────────────────┬───────────┘
           │ :5432            │ :2049 (NFS)
           ▼                  ▼
┌──────────────────┐  ┌──────────────────┐
│  RDS-SG          │  │  EFS-SG          │
│  IN: :5432       │  │  IN: :2049       │
│  ← EC2-SG ONLY   │  │  ← EC2-SG ONLY  │
│  OUT: none        │  │  OUT: none       │
└──────────────────┘  └──────────────────┘

NAT-SG:
  IN:  ALL ← VPC CIDR 10.0.0.0/16
  OUT: ALL → 0.0.0.0/0

NOTE: ALB-SG still exists even when enable_alb=false (security group is
      created by the security module, not compute module). Only the ALB
      itself, its Target Group, and its Listener are destroyed.
```

---

## 4. IAM Role — EC2 Instance

```
EC2 t3.micro
  └── Instance Profile
        └── IAM Role: aws-assignment-test-ec2-role
              │
              ├── AmazonEC2ContainerRegistryReadOnly (managed)
              │     ecr:GetAuthorizationToken
              │     ecr:BatchGetImage
              │     ecr:GetDownloadUrlForLayer
              │
              ├── AmazonSSMManagedInstanceCore (managed)
              │     ssm:*, ssmmessages:*, ec2messages:*
              │     → Session Manager shell (no SSH key, no port 22)
              │
              ├── CloudWatchAgentServerPolicy (managed)
              │     cloudwatch:PutMetricData
              │     logs:PutLogEvents
              │     → Memory + disk metrics (not in default CW)
              │
              ├── Custom S3 Policy
              │     s3:GetObject, PutObject, DeleteObject
              │       on arn:aws:s3:::aws-assignment-test-static-*/
              │     s3:ListBucket
              │       on arn:aws:s3:::aws-assignment-test-static-*
              │
              ├── Custom EFS Policy
              │     elasticfilesystem:ClientMount
              │     elasticfilesystem:ClientWrite
              │       on efs ARN only
              │
              └── Custom SSM Parameter Policy   ← replaces Secrets Manager
                    ssm:GetParameter
                    ssm:GetParameters
                      on /aws-assignment/test/db/* ARNs only
```

---

## 5. Auto Scaling Group — Single Instance Logic

```
ASG Configuration:
  min_size     = 1   ← always at least 1 instance running
  desired      = 1   ← only 1 instance (free tier, $0.00/month)
  max_size     = 4   ← can scale to 4 under high CPU load

  vpc_zones = [private-subnet-AZ-a, private-subnet-AZ-b]

  health_check_type:
    enable_alb=true  → "ELB"  (ALB /health endpoint drives ASG decisions)
    enable_alb=false → "EC2"  (EC2 instance status check — automatic fallback)

Normal state (enable_alb=true):
  ┌────────────────┐
  │  EC2 t3.micro  │ ← single instance, any AZ
  │  State: InService│
  └────────────────┘

Normal state (enable_alb=false):
  ┌────────────────┐
  │  EC2 t3.micro  │ ← still running, no TG registration
  │  No ALB traffic│   ASG monitors via EC2 health check
  └────────────────┘

Instance failure:
  ┌────────────────┐     ASG detects           ┌────────────────┐
  │  EC2 t3.micro  │ ──  unhealthy instance ──►│  ASG launches  │
  │  State: FAILED │     SNS alarm fires        │  replacement   │
  └────────────────┘     (ALB alarm only when   │  in ~90 sec    │
                          enable_alb=true)       └────────────────┘

CPU spikes (> 70% sustained 2+ periods):
  Target tracking policy adds instance:
  1 → 2 instances (within free tier if < 750 hrs combined)
  Scale-in cooldown: 5 min (prevents thrashing)

To manually test HA:
  aws autoscaling terminate-instance-in-auto-scaling-group \
    --instance-id i-xxxx \
    --no-should-decrement-desired-capacity
  → ASG replaces within 2 minutes
```

---

## 6. Request Flow — Browser to Database

```
Browser
  │
  │  GET http://<alb-dns>/products
  ▼
ALB  (public subnet, both AZs) [only when enable_alb=true]
  │  sticky session cookie (lb_cookie, 1 day)
  │  — not critical with 1 instance, but ready for scale-out
  │
  │  HTTP forward → port 8080
  ▼
EC2 t3.micro  (Docker container: webstore:8080)
  │
  ├── Static request (CSS/JS/images)?
  │     └── redirect/serve from S3
  │           /static/* → public read → browser fetches directly
  │           /products/* → public read → browser fetches directly
  │           (No EC2 CPU used for static content)
  │
  ├── DB query (products, users, cart)?
  │     └── TCP :5432 → RDS PostgreSQL db.t3.micro
  │           Credentials: read from SSM at startup (cached in env var)
  │
  └── Write log entry?
        └── Winston → /app/logs/ → EFS mount (NFS over TLS)
              Shared: if ASG scales to 2+, both instances write to same EFS
```

---

## 7. EC2 Bootstrap Sequence (User Data)

```
ASG launches EC2 t3.micro
         │
         ▼  (~8 min total, only on first launch or after instance replacement)
[ User Data runs as root ]
         │
         ├─ 1. dnf update + install: docker, amazon-efs-utils, amazon-cloudwatch-agent
         │      (jq REMOVED — no longer needed, SSM returns plain text)
         │      Time: ~3-4 min
         │
         ├─ 2. Start Docker, add ec2-user to docker group
         │
         ├─ 3. Mount EFS (NFS with TLS)
         │      mount -t efs -o tls <efs-id>:/ /var/log/app
         │      Retry up to 12× with 5s delay (mount target propagation)
         │      Persist in /etc/fstab
         │
         ├─ 4. ECR Login
         │      aws ecr get-login-password | docker login ...
         │      Uses instance role — no credentials needed
         │
         ├─ 5. Fetch DB credentials from SSM Parameter Store (FREE)
         │      aws ssm get-parameter --name /aws-assignment/test/db/host
         │      aws ssm get-parameter --name /aws-assignment/test/db/password --with-decryption
         │      (Previously: aws secretsmanager get-secret-value + jq = $0.40/month)
         │
         ├─ 6. docker pull <ecr-url>:latest
         │
         ├─ 7. docker run -d --restart unless-stopped
         │          -p 8080:8080
         │          -v /var/log/app:/app/logs
         │          -e DB_HOST, DB_PORT, DB_NAME, DB_USER, DB_PASSWORD
         │          -e AWS_REGION, S3_BUCKET_NAME, NODE_ENV=production
         │
         └─ 8. Start CloudWatch Agent
                Collects: mem_used_percent, disk_used_percent for / and /var/log/app
         │
         ▼
ALB health check: GET /health → 200 OK  [only when enable_alb=true]
         │
         ▼
Instance marked InService → receives traffic
```

---

## 8. Cost Architecture (Updated — with enable_alb flag)

```
Monthly Cost Comparison:

┌─────────────────────────────────────────────────────────────────┐
│ Service         Size        ALB ON        ALB OFF (per day)     │
├─────────────────────────────────────────────────────────────────┤
│ ALB             1 ALB       $16.43/mo     $0.00  ← TOGGLEABLE   │
│ ALB LCU         0.5 avg     $2.92/mo      $0.00  ← TOGGLEABLE   │
│ NAT Instance    t3.nano     $4.31/mo      $4.31/mo (always on)  │
│ EC2             t3.micro×1  $0.00  (free) $0.00  (free)         │
│ RDS             db.t3.micro $0.00  (free) $0.00  (free)         │
│ RDS Storage     20 GB       $0.00  (free) $0.00  (free)         │
│ S3              <5 GB       $0.00  (free) $0.00  (free)         │
│ EFS             <5 GB       $0.00  (free) $0.00  (free)         │
│ ECR             200 MB      $0.00  (free) $0.00  (free)         │
│ SSM, CW, SNS    —           $0.00         $0.00                 │
├─────────────────────────────────────────────────────────────────┤
│ DAILY TOTAL                 $0.78/day     $0.14/day             │
│ SAVINGS                     —             82% cheaper            │
└─────────────────────────────────────────────────────────────────┘

The enable_alb flag makes ALB cost on-demand instead of fixed:
  enable_alb=true  (daytime)  → $0.78/day
  enable_alb=false (off-peak) → $0.14/day
```

---

## 9. Module Dependency Graph

```
[network]     → vpc_id, subnet_ids, nat_instance_id
    │
    ▼
[security]    → alb_sg_id, ec2_sg_id, rds_sg_id, efs_sg_id
    │
    ├───────────────────────┐
    ▼                       ▼
[storage]               [database]
S3 + EFS                RDS PostgreSQL 15
                        SSM Parameter Store (FREE)
                        /aws-assignment/test/db/host
                        /aws-assignment/test/db/password (SecureString)
                        /aws-assignment/test/db/name
                        /aws-assignment/test/db/username
                        /aws-assignment/test/db/port
    │                       │
    └───────────┬───────────┘
                ▼
             [iam]
        EC2 role (ECR + SSM + CW + S3 + EFS + SSM Params)
                │
                ▼
            [compute]
        Launch Template (t3.micro, no key pair, IMDSv2)
        ASG (min=1, desired=1, max=4)
        ALB     ← count = var.enable_alb ? 1 : 0
        TG      ← count = var.enable_alb ? 1 : 0
        Listener← count = var.enable_alb ? 1 : 0
        ASG target_group_arns = enable_alb ? [tg.arn] : []
        ASG health_check_type = enable_alb ? "ELB" : "EC2"
                │
                ▼
          [monitoring]            [ecr]
        EC2/RDS alarms (always)  Private repo
        ALB alarm ← count = var.enable_alb ? 1 : 0
        SNS → email              Lifecycle: keep 5 tags

[cost-alerts] → AWS Budgets ($40 cap, 50/75/100% alerts)
                AWS Backup = DISABLED (flag: enable_backup=false)
```
