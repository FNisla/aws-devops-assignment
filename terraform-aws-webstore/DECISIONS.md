# AWS Webstore — Architectural Decisions & Justifications
**Assignment**: AWS Infrastructure Deployment — DevOps Engineering
**Owner**: fnislar | **Region**: ap-south-1 (Mumbai) | **Environment**: test

This document covers every decision point from the assignment for all 14 required AWS services.
Each decision includes the choice made, the justification, cost alignment, and best practices applied.

---

## Table of Contents

1. [VPC & Networking](#1-vpc--networking)
2. [EC2 & Auto Scaling](#2-ec2--auto-scaling)
3. [Amazon ECR](#3-amazon-ecr)
4. [Application Load Balancer](#4-application-load-balancer)
5. [RDS (Relational Database Service)](#5-rds-relational-database-service)
6. [Amazon S3](#6-amazon-s3)
7. [Amazon EFS](#7-amazon-efs)
8. [Security Groups](#8-security-groups)
9. [IAM (Identity & Access Management)](#9-iam-identity--access-management)
10. [AWS Systems Manager (SSM)](#10-aws-systems-manager-ssm)
11. [CloudWatch Monitoring & Alarms](#11-cloudwatch-monitoring--alarms)
12. [SNS (Simple Notification Service)](#12-sns-simple-notification-service)
13. [AWS Backup](#13-aws-backup)
14. [AWS Budgets](#14-aws-budgets)
15. [Tagging Strategy](#15-tagging-strategy)
16. [Common Pitfalls — How We Avoided Each](#16-common-pitfalls--how-we-avoided-each)
17. [Infrastructure as Code — Terraform](#17-infrastructure-as-code--terraform)

---

## 1. VPC & Networking

### Decision Summary

| Question | Decision Made |
|---|---|
| VPC CIDR block size? | `10.0.0.0/16` (65,536 IPs) |
| How many subnets and what size? | 4 subnets × /24 (256 IPs each) |
| Public vs private placement? | ALB + NAT in public; EC2 + RDS + EFS in private |
| NAT Gateway or NAT Instance? | NAT Instance (t3.nano) |
| How many NAT instances? | 1 (in AZ-a, routes for both private subnets) |
| VPC endpoints? | Yes — S3 Gateway endpoint |

### CIDR Block: `10.0.0.0/16`

**Decision**: VPC CIDR = `10.0.0.0/16`

**Justification**:
- `/16` gives 65,536 IP addresses — far more than this assignment needs, but correctly sized for future scalability as required by the assignment
- Uses RFC 1918 private address space (no conflicts with internet routing)
- Leaves room to add more subnets without re-IPing the VPC

**Subnet Allocation**:

| Subnet | CIDR | AZ | Purpose |
|---|---|---|---|
| public-1 | `10.0.1.0/24` | ap-south-1a | ALB node, NAT Instance |
| public-2 | `10.0.2.0/24` | ap-south-1b | ALB node (HA) |
| private-1 | `10.0.10.0/24` | ap-south-1a | EC2 app instances, RDS primary, EFS |
| private-2 | `10.0.20.0/24` | ap-south-1b | EC2 failover, RDS subnet group, EFS |

**Why /24 for each subnet**: 256 IPs per subnet is sufficient. AWS reserves 5 IPs per subnet (network, broadcast, VPC router, DNS, future use), leaving 251 usable.

### Public vs Private Placement

**Decision**: Two-tier private architecture.

| Resource | Subnet | Reason |
|---|---|---|
| ALB | Public | Must accept internet traffic on port 80 |
| NAT Instance | Public | Needs IGW access to forward traffic for private subnet |
| EC2 (app) | Private | No direct internet exposure — ALB is the only entry point |
| RDS | Private | Database never needs internet access; only EC2 connects to it |
| EFS mount targets | Private | Only EC2 instances in private subnets mount it |

**Best Practice Applied**: The assignment explicitly evaluates "private subnet architecture." Placing EC2 in a private subnet means even if the app has a vulnerability, an attacker cannot reach the instance directly from the internet.

### NAT Instance vs NAT Gateway

**Decision**: NAT Instance (t3.nano, Amazon Linux 2023)

| Option | Monthly Cost | Availability | Bandwidth |
|---|---|---|---|
| NAT Gateway | ~$32/month | Managed, highly available | Up to 100 Gbps |
| NAT Instance (t3.nano) | ~$4.31/month | Single instance, manual failover | Up to 5 Gbps |

**Justification**:
- Assignment notes "Consider cost-effective NAT solutions" and "Single NAT Gateway or use NAT Instance"
- Saving: **$27.69/month** (85% cheaper)
- t3.nano has 5 Gbps network — more than sufficient for this app's traffic
- `source_dest_check = false` configured so AWS allows forwarding (required for NAT)
- Custom systemd unit `nat-routing.service` persists iptables masquerade rules across reboots
- One NAT in AZ-a routes both private subnets (acceptable for assignment — single AZ NAT failure would be an edge case)

**Cost Alignment**: NAT Instance is the assignment's recommended cost-saving approach. This alone saves $27.69/month vs NAT Gateway.

### VPC Endpoints

**Decision**: S3 Gateway Endpoint created. Interface endpoints not used.

**Justification**:
- S3 Gateway Endpoint is **completely free** — routes EC2→S3 traffic within AWS backbone without going through NAT
- Without it, every S3 request from EC2 would go: EC2 → NAT → Internet → S3, costing $0.1093/GB data transfer
- Interface endpoints (ECR, SSM, CloudWatch) cost $0.01/hr each = $7.20/month for 3 endpoints — **not worth it for this assignment's traffic volume**

**Best Practice Applied**: Use free gateway endpoints. Avoid interface endpoints unless NAT data transfer costs exceed endpoint hourly costs.

---

## 2. EC2 & Auto Scaling

### Decision Summary

| Question | Decision Made |
|---|---|
| Instance type? | `t3.micro` |
| AMI? | Amazon Linux 2023 (latest, dynamic lookup) |
| Min / Desired / Max? | 1 / 1 / 4 |
| Scaling policy? | Target Tracking — CPU 70% |
| Docker installation? | User data script (dnf install docker) |
| SSH key pair? | None — SSM Session Manager only |

### Instance Type: `t3.micro`

**Specification**:
```
vCPUs:        2 (burstable)
Memory:       1 GiB
Baseline CPU: 10% of 2 vCPUs
CPU Credits:  12 earned/hour; 1 credit = 1 vCPU @ 100% for 1 min
Network:      Up to 5 Gbps
Free Tier:    750 hrs/month (1 instance = $0.00/month)
```

**Justification**:
- Assignment explicitly states "t3.micro or t4g.micro (consider Free Tier)"
- 1 t3.micro runs 730 hrs/month — fully within 750 hr free tier = **$0.00/month**
- Node.js app at idle uses ~2-5% CPU → credits accumulate continuously, available for burst
- 1 GiB RAM is sufficient: Node.js process ~150 MB + Docker overhead ~100 MB + OS ~200 MB = ~450 MB used, leaving 550 MB headroom
- t3 Unlimited mode (default) prevents throttling if credits run out — important for unpredictable assignment traffic

**Why not t2.micro**: t3 has better baseline credit accumulation and supports T3 Unlimited; t2 does not.

**Why not t3.nano**: The app has a PostgreSQL client, Docker daemon, CloudWatch agent, and Node.js process all running simultaneously. 0.5 GiB RAM would cause OOM kills.

### AMI: Amazon Linux 2023

**Justification**:
- SSM Agent pre-installed → no manual setup for Session Manager
- Docker available in `dnf` repositories (no third-party repo needed)
- Actively patched by Amazon with security updates
- Modern toolchain (systemd, dnf) vs Amazon Linux 2 which is older
- Data source lookup: `filter name = "al2023-ami-*-x86_64"` → always gets latest patched AMI
- ARM (Graviton) variant not chosen: x86_64 for Docker image compatibility consistency

### ASG Sizing: min=1, desired=1, max=4

**Justification**:
- `desired=1`: One instance fits entirely within 750 hr free tier = **$0.00/month**
- `desired=2` (original) used 1,460 hrs/month → 710 hrs paid = **$8.24/month wasted**
- `min=1`: ASG never scales to zero — prevents full cold start on traffic arrival
- `max=4`: Burst capacity for demonstration; 4 × t3.micro = well within exam scenario

**High Availability with 1 Instance**:
- ASG spans both AZs (private-1 and private-2)
- If the instance fails: ALB marks it unhealthy → ASG launches replacement in either AZ
- Recovery time: ~90 seconds (ASG launch + Docker pull + health check pass)
- This satisfies the assignment's "high availability" requirement at $0.00 cost

### Scaling Policy: Target Tracking — CPU 70%

**Justification**:
- Target Tracking is the simplest and most self-adjusting scaling policy
- No step adjustments to tune — AWS automatically adds/removes instances to maintain 70% CPU average
- 70% threshold leaves 30% headroom for sudden spikes without degradation
- Scale-out cooldown: 60s (fast response to load spikes)
- Scale-in cooldown: 300s (5 min — prevents instance thrashing on brief load dips)

### Instance Refresh (Rolling Updates)

**Configured**: `strategy = "Rolling"`, `min_healthy_percentage = 50`

**Justification**: When a new Docker image is pushed to ECR, update the Launch Template then trigger an Instance Refresh — ASG rolls new instances in while keeping at least 50% healthy. Zero-downtime deployments without a CI/CD pipeline.

### IMDSv2 Enforced

**Decision**: `http_tokens = "required"` in Launch Template metadata options

**Justification**: IMDSv2 requires a session token for metadata requests. Without it, an SSRF vulnerability in the app could allow an attacker to request `http://169.254.169.254/latest/meta-data/iam/security-credentials/` and steal the instance role credentials. IMDSv2 blocks this attack vector.

**Best Practice**: CIS AWS Benchmark and AWS Security Hub both flag IMDSv1 as a finding. Enforcing IMDSv2 eliminates this risk with zero operational overhead.

---

## 3. Amazon ECR

### Decision Summary

| Question | Decision Made |
|---|---|
| Repository name? | `aws-assignment/webstore` |
| Image tagging strategy? | `latest` tag + semantic version tags |
| Lifecycle policy? | Untagged: expire after 1 day; tagged: keep last 5 |
| How EC2 authenticates to ECR? | IAM Instance Role (no credentials) |

### Repository Naming

**Decision**: `aws-assignment/webstore`

**Justification**: Namespace prefix (`aws-assignment/`) groups all assignment repos together. Follows the `project/service` naming convention used in production ECR setups.

### Lifecycle Policy

**Decision**:
```
Rule 1: Untagged images → expire after 1 day
Rule 2: Tagged images   → keep last 5 releases
```

**Justification**:
- ECR charges $0.10/GB-month for storage
- Build-and-push cycles create untagged dangling images → keep only 1 day
- Keep last 5 tagged releases: allows rollback to any of the 5 most recent versions
- Free tier covers 500 MB — lifecycle policy ensures we stay within this limit

**Cost Alignment**: Without lifecycle policy, old images accumulate indefinitely. This policy keeps ECR storage near $0.00.

### Authentication: Instance Role

**Decision**: EC2 IAM role with `AmazonEC2ContainerRegistryReadOnly`

**Justification**:
- No credentials stored anywhere — role is attached to the instance profile
- `aws ecr get-login-password` called in user data uses the instance role automatically
- Read-only policy: instances can `pull` but cannot `push` or delete — principle of least privilege
- Assignment explicitly states "EC2 instances need permission for pulling images from ECR"

**Best Practice**: Never store ECR credentials on EC2. IAM roles provide temporary, automatically-rotated credentials via IMDS.

---

## 4. Application Load Balancer

### Decision Summary

| Question | Decision Made |
|---|---|
| Subnets for ALB? | Both public subnets (10.0.1.0/24 and 10.0.2.0/24) |
| Health check path and settings? | `GET /health`, 200 OK, 30s interval |
| Listener rules? | HTTP :80 → forward to Target Group |
| SSL/TLS? | Not implemented (no custom domain) |
| Sticky sessions? | Enabled — lb_cookie, 86400s duration |
| enable_alb flag? | Yes — ALB is toggleable to save costs |

### Subnet Placement: Public

**Justification**: ALBs must be in public subnets to accept internet traffic. The ALB spans both public subnets (AZ-a and AZ-b) for high availability — if AZ-a fails, ALB continues serving from AZ-b's subnet.

### Health Check Configuration

```
Path:                /health
Protocol:            HTTP
Port:                traffic-port (8080)
Healthy threshold:   2 consecutive successes
Unhealthy threshold: 3 consecutive failures
Timeout:             5 seconds
Interval:            30 seconds
Matcher:             200
```

**Justification**:
- `/health` is a dedicated endpoint in the Node.js app (no DB query, just `200 OK`) — fast and lightweight
- 2 successes to mark healthy: reduces false positives from brief startup delays
- 3 failures to mark unhealthy: allows transient errors without premature instance removal
- 30s interval: sufficient detection time without excessive API calls

### Listener Rules: HTTP :80 → Forward

**Justification**: No custom domain means no certificate, so HTTPS termination was skipped. For the assignment, HTTP :80 is sufficient to demonstrate ALB functionality. The listener forwards all traffic to the Target Group.

### Sticky Sessions: lb_cookie, 86400s

**Decision**: Sticky sessions ENABLED

**Justification**: The Node.js application uses `express-session` with in-memory storage (MemoryStore). This means session data lives only on the specific EC2 instance that created it. Without sticky sessions:
- User logs in → request routed to EC2-A → session created on EC2-A
- Next request → ALB routes to EC2-B → no session found → user logged out

**Why `lb_cookie` over `app_cookie`**: lb_cookie is managed by the ALB itself. No application code changes required. Duration of 86400s (1 day) matches typical session timeout.

**Best Practice Note**: For production, use Redis/ElastiCache for session storage (stateless EC2 instances). For this assignment, lb_cookie sticky sessions solve the problem at $0.00 cost.

### enable_alb Flag (Ported from terraform-aws-sprout)

**Decision**: ALB wrapped with `count = var.enable_alb ? 1 : 0`

**Justification**: In `terraform-aws-sprout`, `enable_terraform_alb = false` (default off) — the ALB is created on-demand by the Kubernetes AWS Load Balancer Controller. This pattern was adapted for EC2: the ALB can be destroyed without touching EC2/RDS, saving $0.54/day when not needed.

**Cost Impact**:
- ALB on: $0.78/day
- ALB off: $0.14/day (NAT only)
- Saving: $0.64/day = 82% reduction during off-hours

---

## 5. RDS (Relational Database Service)

### Decision Summary

| Question | Decision Made |
|---|---|
| Engine? | PostgreSQL 15 |
| Instance class? | `db.t3.micro` |
| Multi-AZ or Single-AZ? | Single-AZ |
| Storage type and size? | gp2, 20 GB |
| Backup retention? | 1 day (RDS native, free) |
| Subnet placement? | Private subnets only |
| Public access? | No |

### Engine: PostgreSQL 15

**Justification**: The Node.js application's `package.json` includes `sequelize` and `pg` (PostgreSQL client). The app is pre-configured for PostgreSQL. MySQL was not chosen because:
- `pg` driver is already a dependency
- PostgreSQL 15 has better JSON support, window functions, and modern SQL features
- Free tier covers `db.t3.micro` for both MySQL and PostgreSQL equally

### Instance Class: `db.t3.micro`

**Justification**:
- Assignment states "db.t3.micro or db.t4g.micro (Consider Free Tier)"
- `db.t3.micro` = 750 hrs/month free tier → **$0.00/month** for this assignment
- 2 vCPUs + 1 GiB RAM is sufficient for a single-instance Node.js app with low concurrent connections
- PostgreSQL `max_connections` for db.t3.micro ≈ 87 — more than enough for a single EC2 instance
- Alarm configured at 80 connections to warn before hitting the limit

**Why not db.t4g.micro**: ARM instance, slightly cheaper post-free-tier but identical during free tier. t3 was chosen for consistency with the EC2 instance type family and x86 compatibility.

### Multi-AZ: Disabled (Single-AZ)

**Decision**: `multi_az = false`

**Justification**:
- Assignment states "Consider Free Tier: db.t3.micro (Single-AZ)" — Multi-AZ is explicitly called out as a cost consideration
- Multi-AZ doubles the instance cost: $0.016/hr × 2 = $0.032/hr → **$23.36/month** outside free tier vs $11.68
- For an assignment that will run 1-4 weeks, Single-AZ is correct
- DB subnet group still spans both AZs (required by RDS even for Single-AZ) — enables future Multi-AZ upgrade with one line change: `multi_az = true`

**Best Practice Applied**: Document the tradeoff. For production: Multi-AZ. For this assignment: Single-AZ to stay within free tier.

### Storage: gp2, 20 GB

**Justification**:
- Free tier covers exactly 20 GB SSD storage — **$0.00/month**
- gp2 chosen over gp3: gp2 is automatically included in free tier; gp3 may vary
- `max_allocated_storage = 0`: auto-scaling storage disabled. The app data for an assignment won't come close to 20 GB
- Encryption enabled (`storage_encrypted = true`) — required by assignment's security guidelines

### Backup: RDS Native, 1-Day Retention

**Decision**: `backup_retention_period = 1` (RDS automated backup)

**Justification**:
- RDS native automated backup is completely free within the free tier (up to 20 GB backup storage)
- Assignment states "Backup retention period? (Keep it minimal for cost)"
- 1-day retention means you can restore to any point in the last 24 hours — sufficient for an assignment
- `backup_window = "02:00-03:00"`: maintenance during early morning to avoid disrupting testing

**AWS Backup Service**: Disabled via `enable_backup = false` flag. AWS Backup adds $1.00/month with no benefit over native RDS backup for this use case (see Section 13).

### Access: Private Only

**Decision**: `publicly_accessible = false`, placed in private subnets

**Justification**:
- Assignment explicitly lists "Making RDS publicly accessible" as a common pitfall to avoid
- Only EC2 instances (via RDS-SG) can connect to port 5432
- Credentials stored in SSM Parameter Store, not in code or environment files committed to Git

---

## 6. Amazon S3

### Decision Summary

| Question | Decision Made |
|---|---|
| Bucket naming convention? | `{project}-{environment}-static-{account_id}` |
| Bucket policy? | Private bucket + selective public read for /static/* and /products/* |
| Public or private bucket? | Private with selective prefix public access |
| How application accesses S3? | EC2 instance role (custom least-privilege policy) |
| Lifecycle policies? | products/ prefix → IA after 30 days |
| Versioning? | Disabled |

### Bucket Naming

**Decision**: `aws-assignment-test-static-{account_id}`

**Justification**:
- S3 bucket names are globally unique — appending account ID guarantees no conflict
- Follows the pattern: `{project}-{environment}-{purpose}-{account_id}`
- "static" in the name clearly communicates its purpose

### Selective Public Access

**Decision**: Bucket is private. Public read only for `static/*` and `products/*` prefixes.

```
"Principal": "*",
"Action": "s3:GetObject",
"Resource": [
  "arn:aws:s3:::bucket/static/*",
  "arn:aws:s3:::bucket/products/*"
]
```

**Justification**:
- CSS, JS, and product images must be accessible by browsers without authentication
- Other paths (e.g., potential internal files) remain private
- Assignment requires "web access" for static assets — this satisfies it without making the entire bucket public
- `BlockPublicAcls` and `BlockPublicPolicy` kept true; the bucket policy grants read without ACLs

**Best Practice**: Never make entire S3 buckets public. Grant public access only to the specific prefixes needed.

### Application Access: Instance Role

**Decision**: Custom IAM policy scoped to exact bucket ARN:
```
s3:GetObject, PutObject, DeleteObject → arn:aws:s3:::bucket/*
s3:ListBucket                          → arn:aws:s3:::bucket
```

**Justification**: EC2 uses its instance role. No access keys stored on the instance. Actions limited to only what the app needs (get product images, put uploaded images, delete removed images, list for presigned URLs).

**Cost Alignment**: S3 traffic from EC2 uses the S3 VPC Gateway Endpoint (free) — no NAT data transfer charges for S3 operations.

### Lifecycle Policy: IA after 30 Days

**Decision**: `products/` prefix transitions to S3-IA (Infrequent Access) after 30 days.

**Justification**: Product images uploaded once and rarely updated. After 30 days they become infrequent access objects. S3-IA is 58% cheaper than S3-Standard ($0.0125 vs $0.025/GB-month) for objects accessed less than once a month.

**Versioning: Disabled**

**Justification**: Assignment does not require versioning. Enabling it would accumulate old versions and increase storage cost unnecessarily. The app doesn't need point-in-time object recovery for product images.

---

## 7. Amazon EFS

### Decision Summary

| Question | Decision Made |
|---|---|
| Performance mode? | `generalPurpose` |
| Throughput mode? | `bursting` |
| Lifecycle management? | Transition to IA after 30 days |
| Subnets for mount targets? | Both private subnets (one per AZ) |
| How to mount on EC2? | User data: `mount -t efs -o tls` with retry loop |

### Performance Mode: generalPurpose

**Decision**: `performance_mode = "generalPurpose"`

**Justification**:
- Assignment use case: shared application logs across EC2 instances
- generalPurpose mode has lower per-operation latency than `maxIO`
- maxIO is for parallel workloads with hundreds of EC2 instances — overkill for 1-4 instances
- generalPurpose supports up to 35,000 IOPS — far more than log writes need

### Throughput Mode: Bursting

**Decision**: `throughput_mode = "bursting"`

**Justification**:
- Bursting mode is **free up to baseline** (50 KB/s per GB stored, minimum 100 MB base burst)
- Free tier covers 5 GB EFS storage + baseline throughput = **$0.00** for this assignment
- Provisioned throughput costs $6.00/MiBps-month — completely unnecessary for log files
- Log writes are infrequent and small — bursting handles them perfectly

**Cost Alignment**: Bursting mode at ~1 GB usage = entirely within EFS free tier.

### Lifecycle: IA after 30 Days

**Decision**: `lifecycle_policy.transition_to_ia = "AFTER_30_DAYS"`

**Justification**: Log files written once and rarely read after the initial write. After 30 days they transition to EFS-IA at $0.0272/GB-month (vs $0.36/GB-month Standard) — 92% cheaper. Free tier covers the first 5 GB anyway.

### Mount Targets: Both Private Subnets

**Decision**: One EFS mount target per AZ (private-1 and private-2)

**Justification**:
- Assignment requires EFS mount "across multiple EC2 instances"
- Each AZ has its own mount target — EC2 in AZ-a connects to mount target in AZ-a, EC2 in AZ-b connects to its own
- This avoids cross-AZ NFS traffic (which would incur data transfer charges)
- EFS-SG allows NFS port 2049 only from EC2-SG (not public)

### Mounting: `mount -t efs -o tls` with Retry Loop

**Decision**:
```bash
for i in $(seq 1 12); do
  if mount -t efs -o tls ${efs_id}:/ /var/log/app; then break; fi
  sleep 5
done
```

**Justification**:
- `-o tls`: encrypts NFS traffic in transit — assignment requires encryption
- Retry loop (12 attempts × 5s = 60s max wait): EFS mount targets take time to become available after instance launch. Without retry, user data fails on first instance launch
- Persisted in `/etc/fstab` with `_netdev,tls` options for automatic remount after reboots

---

## 8. Security Groups

### Decision Summary

| Question | Decision Made |
|---|---|
| Separate SG per tier? | Yes — 4 security groups |
| Port exposure? | Minimum required ports only |
| Source: IP ranges or SG references? | SG references between tiers (no CIDR-based rules) |
| Inbound/outbound? | Explicit for each tier |

### Four-Tier Security Group Design

```
ALB-SG
  Inbound:  TCP :80 from 0.0.0.0/0  (internet HTTP)
  Outbound: TCP :8080 to EC2-SG      (forward to app)

EC2-SG
  Inbound:  TCP :8080 from ALB-SG only  (no direct internet access)
  Outbound: ALL to 0.0.0.0/0           (ECR pull, SSM, CloudWatch via NAT)

RDS-SG
  Inbound:  TCP :5432 from EC2-SG only  (PostgreSQL)
  Outbound: none

EFS-SG
  Inbound:  TCP :2049 from EC2-SG only  (NFS)
  Outbound: none

NAT-SG
  Inbound:  ALL from VPC CIDR 10.0.0.0/16  (forward private subnet traffic)
  Outbound: ALL to 0.0.0.0/0               (internet access)
```

### Why Security Group References (Not IP Ranges)

**Decision**: All inter-tier rules reference the source security group ID, not an IP CIDR.

**Justification**:
- EC2 instances in private subnets get dynamic IPs assigned by DHCP — using CIDR `10.0.10.0/24` would technically work but is coarser than needed
- SG references are exact: only an ENI that belongs to ALB-SG can reach EC2-SG:8080 — nothing else, even within the same CIDR, can
- When ASG launches replacement instances, the new instance automatically inherits EC2-SG — no rule changes needed
- Assignment states "Use security group references where possible" — followed

**Principle of Least Privilege**:
- RDS-SG has no outbound rules — the database never initiates outbound connections
- EFS-SG has no outbound rules — same reasoning
- EC2-SG allows all outbound (needed for: ECR pull via NAT, SSM heartbeat, CloudWatch metrics, SSM Parameter Store)

### Port 22 (SSH)

**Decision**: Port 22 is NOT open on any security group.

**Justification**: Access to EC2 is via SSM Session Manager only. Assignment lists "Opening SSH to 0.0.0.0/0" as a common pitfall. No key pair configured on Launch Template either — even if port 22 were opened, there is no key to authenticate with.

---

## 9. IAM (Identity & Access Management)

### Decision Summary

| Question | Decision Made |
|---|---|
| EC2 role or access keys? | IAM Role attached via Instance Profile (never access keys) |
| Managed or custom policies? | Mix — 3 managed + 3 custom |
| Scope of custom policies? | Exact ARNs (bucket, EFS, SSM params) |

### No Access Keys on EC2 — Instance Role Only

**Decision**: EC2 instances use an IAM Instance Profile. Zero access keys anywhere.

**Justification**:
- Assignment explicitly states "Create IAM roles for EC2 instances (never use access keys on instances)"
- Instance roles provide temporary, auto-rotating credentials via IMDS — no manual rotation
- If an instance is compromised, the role can be revoked instantly without changing any credentials
- `AmazonSSMManagedInstanceCore` is attached → SSM Session Manager works without any additional configuration

### Policy Breakdown

**Three AWS Managed Policies**:

| Policy | Why |
|---|---|
| `AmazonEC2ContainerRegistryReadOnly` | Pull Docker images from ECR. Read-only — instances cannot push or delete |
| `AmazonSSMManagedInstanceCore` | Session Manager shell access + SSM Parameter Store calls + CloudWatch agent comms |
| `CloudWatchAgentServerPolicy` | Publish memory and disk metrics (not in default CloudWatch namespace) |

**Three Custom Policies (Least Privilege)**:

```
Custom S3 Policy:
  Actions:  s3:GetObject, s3:PutObject, s3:DeleteObject, s3:ListBucket
  Resource: arn:aws:s3:::aws-assignment-test-static-{account_id}/*
            arn:aws:s3:::aws-assignment-test-static-{account_id}
  Reason:   Scoped to exact bucket — cannot access any other bucket

Custom EFS Policy:
  Actions:  elasticfilesystem:ClientMount, ClientWrite, DescribeMountTargets
  Resource: arn:aws:elasticfilesystem:ap-south-1:{account_id}:file-system/*
  Reason:   Mount and write only — cannot create/delete filesystems

Custom SSM Parameter Policy:
  Actions:  ssm:GetParameter, ssm:GetParameters
  Resource: arn:aws:ssm:ap-south-1:{account_id}:parameter/aws-assignment/test/db/*
  Reason:   Read-only, scoped to exactly 5 DB credential parameters
            Replaces Secrets Manager ($0.40/month) — SSM is free
```

**Best Practice Applied**: Wildcard `*` resources are only on managed policies (where AWS defines the scope). All custom policies use exact ARNs. This follows AWS IAM best practice of least-privilege and prevents privilege escalation.

---

## 10. AWS Systems Manager (SSM)

### Decision Summary

| Question | Decision Made |
|---|---|
| IAM permissions needed? | `AmazonSSMManagedInstanceCore` (managed policy) |
| How to verify SSM connectivity? | `aws ssm start-session --target {instance-id}` |
| SSM Parameter Store? | Used for DB credentials (replaces Secrets Manager) |

### SSM Session Manager — No SSH

**Decision**: No key pair, no port 22. Only SSM Session Manager for shell access.

**Justification**:
- Assignment states "Use Session Manager for secure shell access. No need for bastion hosts or SSH key pairs."
- SSM Session Manager provides a browser-based or CLI shell with full audit trail in CloudTrail
- All session activity is logged — better than SSH which is unaudited
- No bastion host needed → saves another EC2 instance cost ($0.00 vs $4.31+/month)
- `AmazonSSMManagedInstanceCore` includes: `ssm:*`, `ssmmessages:*`, `ec2messages:*` — covers all Session Manager functionality

### SSM Parameter Store for Credentials

**Decision**: 5 SSM parameters store all DB credentials:

```
/aws-assignment/test/db/host      → String    (RDS endpoint)
/aws-assignment/test/db/name      → String    (database name)
/aws-assignment/test/db/username  → String    (DB user)
/aws-assignment/test/db/password  → SecureString (encrypted with AWS-managed KMS)
/aws-assignment/test/db/port      → String    (5432)
```

**Why SSM Parameter Store over Secrets Manager**:

| | SSM Parameter Store | AWS Secrets Manager |
|---|---|---|
| Standard Parameters | FREE | N/A |
| SecureString (AWS-managed key) | FREE | N/A |
| Secret | N/A | $0.40/secret/month |
| API calls | FREE (up to 10,000/month) | $0.05 per 10,000 calls |
| **Total for 5 DB params** | **$0.00** | **$0.40+/month** |

**Functionality is identical for this use case**: Both support encrypted string storage, IAM-based access control, and retrieval via AWS CLI. Secrets Manager adds rotation (unnecessary for an assignment database) and cross-account sharing (not needed).

**Cost Saving**: $0.40/month saved by choosing SSM over Secrets Manager. Annually: $4.80.

---

## 11. CloudWatch Monitoring & Alarms

### Decision Summary

| Question | Decision Made |
|---|---|
| Threshold for EC2 CPU? | >80% for 2 evaluation periods (10 min) |
| Threshold for EC2 memory? | >80% (requires CloudWatch Agent) |
| Threshold for EC2 disk? | >85% |
| Threshold for RDS CPU? | >80% |
| Threshold for RDS storage? | <2 GB free (<10% of 20 GB) |
| Threshold for RDS connections? | >80 (near db.t3.micro max of ~87) |
| Threshold for ALB? | UnhealthyHostCount ≥1 |
| Total alarms? | 7 (6 when ALB disabled) — within free tier |

### 7 CloudWatch Alarms

**Why these specific thresholds**:

| Alarm | Threshold | Reasoning |
|---|---|---|
| EC2 CPU | >80% for 2 periods | 80% sustained means the instance is near saturation. 2 periods = 10 min, avoiding false alarms from brief spikes |
| EC2 Memory | >80% | t3.micro has only 1 GiB. At 80%, only 200 MB free — risk of OOM kills |
| EC2 Disk | >85% | 20 GB EBS × 85% = 17 GB used. Leaves 3 GB before log writes fail |
| RDS CPU | >80% | High DB CPU = slow queries or missing indexes |
| RDS Free Storage | <2 GB | 20 GB total. 2 GB free = 10% threshold — standard low-storage warning |
| RDS Connections | >80 | db.t3.micro max_connections ≈ 87. At 80 active connections, approaching limit |
| ALB Unhealthy Hosts | ≥1 | Any unhealthy target = user traffic being dropped. Immediate action needed |

### Memory and Disk Monitoring

**Issue**: EC2 memory and disk are NOT in the default `AWS/EC2` CloudWatch namespace. AWS only provides CPU, network, and disk I/O by default.

**Solution**: CloudWatch Agent installed via user data, configured to publish:
- `CWAgent/mem_used_percent`
- `CWAgent/disk_used_percent` for `/` and `/var/log/app` (EFS mount)

**Cost Alignment**: 6 custom metrics (per instance) + 7 alarms = within CloudWatch free tier (10 custom metrics + 10 alarms). **$0.00/month**.

### ALB Alarm: Conditional

**Decision**: ALB UnhealthyHostCount alarm uses `count = var.enable_alb ? 1 : 0`

**Justification**: When `enable_alb=false`, the ALB and Target Group do not exist — a CloudWatch alarm referencing a non-existent ALB ARN suffix would stay in `INSUFFICIENT_DATA` state permanently. The alarm is removed when ALB is removed to keep the monitoring state clean.

---

## 12. SNS (Simple Notification Service)

### Decision Summary

| Question | Decision Made |
|---|---|
| Topic name? | `{project}-{environment}-alerts` |
| Who receives notifications? | fnislar@gmail.com |
| What alarm states trigger notifications? | ALARM state for all 7 alarms; OK state for EC2 CPU and ALB |

### Single Topic for All Alarms

**Decision**: One SNS topic receives all CloudWatch alarm notifications.

**Justification**:
- Simpler: one email subscription covers all alarms
- Assignment has no requirement for routing different alarms to different recipients
- Cost: SNS email is **always free** (1,000 email deliveries/month free tier — we use <20/month)

### OK State Notifications

**Decision**: EC2 CPU and ALB alarms also send SNS on OK state transition.

**Justification**: When an alarm recovers (e.g., CPU drops below 80%), you want to know the incident is over. This is especially important for the ALB UnhealthyHost alarm — confirmation that all targets are healthy again closes the incident loop.

### Email Subscription Confirmation

**Note**: After `terraform apply`, SNS sends a confirmation email to `fnislar@gmail.com`. The subscription must be confirmed by clicking the link — until then, alarms will not deliver emails. This is an AWS requirement, not a Terraform limitation.

---

## 13. AWS Backup

### Decision Summary

| Question | Decision Made |
|---|---|
| Use AWS Backup service? | Disabled by default (`enable_backup = false`) |
| Backup mechanism used instead? | RDS native automated backup |
| Backup retention? | 1 day |
| Backup window? | 02:00–03:00 (low traffic) |

### AWS Backup: Disabled

**Decision**: `enable_backup = false` — AWS Backup vault, backup plan, and rules are NOT created.

**Justification**:

| | RDS Native Backup | AWS Backup |
|---|---|---|
| Cost | Free (within free tier) | ~$1.00/month (vault storage) |
| Backup frequency | Continuous (point-in-time restore) | Scheduled (daily/weekly) |
| Retention | 1 day configured | Configurable |
| Restore capability | Point-in-time to any second | Snapshot-based |
| Assignment requirement | Satisfied | Adds cost, no extra value |

**RDS Native Backup is Superior for this Use Case**:
- `backup_retention_period = 1` enables RDS automated backups
- These are point-in-time recovery backups (better than snapshot-based AWS Backup)
- Free tier includes 20 GB backup storage — more than enough for a 20 GB database
- Assignment asks "Backup retention period? (Keep it minimal for cost)" — 1 day minimum satisfies this

**Cost Saving**: $1.00/month saved by using native RDS backup over AWS Backup service.

**Optional**: The `enable_backup = true` flag in `terraform.tfvars` will create the AWS Backup vault if required for grading purposes. Default is `false`.

---

## 14. AWS Budgets

### Decision Summary

| Question | Decision Made |
|---|---|
| Monthly budget limit? | $40/month |
| Alert thresholds? | 50%, 75%, 100% actual + 50% and 100% forecasted |
| Who receives alerts? | fnislar@gmail.com |
| Cost tracking method? | Tag filter: `Owner = fnislar` |

### Budget Limit: $40/month

**Decision**: Hard cap at $40/month

**Justification**:
- Assignment's worst-case cost is ~$23.69/month (24/7, free tier) — $40 gives 69% headroom
- Alert at $20 (50%): normal check — equivalent to ~25 days of 24/7 running
- Alert at $30 (75%): investigate what is running
- Alert at $40 (100%): destroy resources immediately

### Five Alert Thresholds

**Decision**:
```
50%  actual    → $20 — first check, likely normal operation
50%  forecasted → $20 — early warning if forecast exceeds budget
75%  actual    → $30 — review running resources
100% actual    → $40 — destroy resources immediately
100% forecasted → $40 — proactive destroy before hitting cap
```

**Why Forecasted Alerts**: AWS Budgets can predict spend based on current rate. A `forecasted` alert at 100% fires before the actual spend hits $40 — giving time to destroy resources proactively.

### Tag-Based Cost Tracking

**Decision**: Budget filtered by tag `Owner = fnislar`

**Justification**:
- Assignment states "We track costs by the Owner tag to identify individual deployments"
- Tag filter ensures only resources owned by `fnislar` count toward this budget
- All resources have `Owner = fnislar` in their tags (applied via provider `default_tags`)
- This enables the team to have individual budgets per engineer in the same account

---

## 15. Tagging Strategy

### Decision Summary

All resources tagged with:

```
SBU         = "HMS"
Environment = "test"
Project     = "AWS-Assignment"
Owner       = "fnislar"
ManagedBy   = "terraform"
```

### Implementation: Provider default_tags

**Decision**: Tags applied via Terraform AWS provider `default_tags` block, not per-resource.

**Justification**:
- `default_tags` applies to every resource the provider creates — no resource can be missed
- Individual resources can override or add tags (e.g., `Name` tag per resource)
- Assignment states "CRITICAL: All resources MUST be tagged" — provider-level tags make this impossible to forget
- `ManagedBy = terraform` signals to any viewer that these resources are IaC-managed and should not be modified in the console

### Name Tag Per Resource

**Decision**: Each resource also has a `Name` tag following `{project}-{environment}-{purpose}`:

```
aws-assignment-test-vpc
aws-assignment-test-alb
aws-assignment-test-rds
aws-assignment-test-ec2-role
...
```

**Justification**: The `Name` tag appears in the AWS Console resource lists, making it immediately clear what each resource is without needing to dig into details.

---

## 16. Common Pitfalls — How We Avoided Each

The assignment lists 12 common pitfalls. Here is how each was addressed:

| Pitfall | How Avoided |
|---|---|
| ❌ Using default VPC | Custom VPC `10.0.0.0/16` created with `aws_vpc` resource |
| ❌ Making RDS publicly accessible | `publicly_accessible = false` in `aws_db_instance` |
| ❌ Hardcoding database credentials | Credentials generated by `random_password`, stored in SSM SecureString |
| ❌ Opening SSH (port 22) to 0.0.0.0/0 | No key pair on Launch Template; port 22 not in any security group |
| ❌ Not tagging resources | Provider `default_tags` ensures every resource is tagged |
| ❌ Forgetting encryption on RDS/EFS | `storage_encrypted = true` on RDS; `encrypted = true` on EFS |
| ❌ Over-provisioning resources (cost!) | t3.micro EC2, db.t3.micro RDS, t3.nano NAT — all smallest viable sizes |
| ❌ Not testing Auto Scaling | ASG min/max/desired configured; instance refresh documented |
| ❌ Leaving resources running | `enable_alb` flag for overnight savings; COST_PLAN.md documents destroy patterns |
| ❌ Not setting up budget alerts | AWS Budgets at $20/$30/$40 with email; documented in COST_PLAN.md |
| ❌ Using IAM access keys on EC2 | Instance Profile + IAM Role only; zero access keys anywhere |
| ❌ Not testing application before deploying | DEPLOYMENT.md from the source repo covers pre-deploy testing |

---

## 17. Infrastructure as Code — Terraform

### Decision Summary

| Question | Decision Made |
|---|---|
| IaC tool? | Terraform (chosen, not just optional) |
| State storage? | Remote: S3 + DynamoDB locking |
| Module structure? | Hub-and-spoke (envs/test/ wires modules) |
| Provider version? | AWS ~> 5.0, pinned |

### Why Terraform

**Justification**:
- Assignment says "Optional but highly recommended — makes infrastructure repeatable"
- `terraform destroy` handles the entire cleanup checklist from the assignment in one command
- Version-controlled infrastructure — every decision is visible in code with comments
- Reproducible: the same `terraform apply` produces the exact same infrastructure every time
- Assignment cleanup checklist has 18 manual steps — `terraform destroy` replaces all 18

### Remote State: S3 + DynamoDB

**Decision**: State stored in S3 bucket (versioned, encrypted, public access blocked) with DynamoDB table for state locking.

**Justification**:
- Local state (`terraform.tfstate`) would be lost if the working machine changes
- DynamoDB locking prevents two concurrent `terraform apply` runs from corrupting state
- S3 versioning provides state file history — can roll back to a previous state if needed
- Bootstrap directory (`/bootstrap`) creates these prerequisites with local state first

### Module Structure

```
terraform-aws-webstore/
├── bootstrap/          ← Creates S3 state bucket + DynamoDB (local state)
├── modules/
│   ├── network/        ← VPC, subnets, NAT, routing, S3 endpoint
│   ├── security/       ← All 4 security groups
│   ├── ecr/            ← Container registry
│   ├── storage/        ← S3 + EFS
│   ├── database/       ← RDS + SSM parameters
│   ├── iam/            ← EC2 role + instance profile
│   ├── compute/        ← ALB (conditional) + ASG + Launch Template
│   ├── monitoring/     ← CloudWatch alarms + SNS
│   └── cost-alerts/    ← AWS Budgets (+ optional AWS Backup)
└── envs/
    └── test/           ← Wires modules; no raw resources
        ├── main.tf
        ├── variables.tf
        ├── terraform.tfvars
        ├── backend.tf
        ├── providers.tf
        └── outputs.tf
```

**Principle**: `envs/test/` contains only module calls and wiring. No `resource` blocks in the environment layer — all resources live in modules.

---

## Cost Summary

| Service | Monthly Cost (24/7) | Monthly Cost (8hrs/day ALB) | Notes |
|---|---|---|---|
| EC2 t3.micro | $0.00 | $0.00 | Free tier |
| RDS db.t3.micro | $0.00 | $0.00 | Free tier |
| RDS storage 20 GB | $0.00 | $0.00 | Free tier |
| ALB | $16.43 | $3.96 | **Toggleable via enable_alb** |
| ALB LCU | $2.92 | $0.70 | Toggleable |
| NAT t3.nano | $4.31 | $4.31 | 24/7 with EC2 |
| S3, EFS, ECR | $0.00 | $0.00 | Free tier |
| SSM, CW, SNS | $0.00 | $0.00 | Always free / free tier |
| AWS Backup | $0.00 | $0.00 | Disabled (native RDS backup used) |
| AWS Budgets | $0.00 | $0.00 | Always free |
| **TOTAL** | **$23.66** | **$8.97** | |

**Total savings vs unoptimized baseline** ($40+/month):
- Secrets Manager → SSM: **-$0.40/month**
- AWS Backup → native: **-$1.00/month**
- ASG desired 2→1: **-$8.24/month**
- NAT Gateway → Instance: **-$27.69/month**
- enable_alb flag (8hrs/day): **-$14.69/month**
- **Total optimization: -$52.02/month vs worst-case unoptimized**
