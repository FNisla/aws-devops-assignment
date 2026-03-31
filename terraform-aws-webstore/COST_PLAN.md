# AWS Webstore — Cost Plan (Optimized)
**Region**: ap-south-1 (Mumbai) | **Goal**: Minimum cost, all assignment services covered

---

## What We Changed to Reduce Cost

| Change | Before | After | Saving/Month |
|---|---|---|---|
| Secrets Manager → SSM Parameter Store | $0.40 | $0.00 | **$0.40** |
| AWS Backup removed (RDS native backup = free) | $1.00 | $0.00 | **$1.00** |
| ASG desired=1 (1 EC2 within free tier) | $8.24 | $0.00 | **$8.24** |
| enable_alb flag (ALB toggleable, off overnight) | $19.35 | $4.66 | **up to $14.69** |
| **Total saved (ALB toggled 8hrs/day)** | | | **$24.33/month** |

> The `enable_alb` flag was ported from `terraform-aws-sprout` where `enable_terraform_alb=false`
> keeps the ALB ephemeral (created by Kubernetes LBC on-demand). Same principle applied here.

---

## Per-Service Price Reference (ap-south-1)

| Service | Resource | Price |
|---|---|---|
| EC2 | t3.nano | $0.0059/hr |
| EC2 | t3.micro | $0.0116/hr |
| RDS | db.t3.micro PostgreSQL Single-AZ | $0.016/hr |
| RDS | gp2 storage | $0.115/GB-month |
| ALB | Fixed per-ALB charge | $0.0225/hr |
| ALB | Load Capacity Unit | $0.008/LCU-hr |
| S3 | Standard storage | $0.025/GB-month |
| EFS | Standard | $0.36/GB-month |
| EFS | EFS-IA (after 30 days) | $0.0272/GB-month |
| ECR | Private storage | $0.10/GB-month |
| SSM Parameter Store | Standard + SecureString | **FREE** |
| CloudWatch | Custom metrics (≤10) | **FREE** (free tier) |
| CloudWatch | Alarms (≤10) | **FREE** (free tier) |
| SNS | Email notifications | **FREE** |
| AWS Budgets | First 2 budgets | **FREE** |
| Data Transfer | EC2 → S3 (via VPC endpoint) | **FREE** |
| Data Transfer | Out to internet | $0.1093/GB |

---

## Free Tier Coverage (12 months from account creation)

| Service | Free Allowance | Our Usage | Status |
|---|---|---|---|
| EC2 t3.micro | 750 hrs/month | 730 hrs (1 instance 24/7) | **FULLY FREE** |
| RDS db.t3.micro | 750 hrs/month | 730 hrs | **FULLY FREE** |
| RDS Storage | 20 GB SSD | 20 GB | **FULLY FREE** |
| RDS Backup Storage | 20 GB | ~5 GB | **FULLY FREE** |
| S3 Storage | 5 GB | ~500 MB assets | **FULLY FREE** |
| EFS | 5 GB | ~1 GB logs | **FULLY FREE** |
| ECR | 500 MB | ~200 MB image | **FULLY FREE** |
| CloudWatch Metrics | 10 custom metrics | 6 (2 per instance × 3) | **FULLY FREE** |
| CloudWatch Alarms | 10 alarms | 6 alarms (7 when ALB on) | **FULLY FREE** |
| SNS Email | 1,000/month | <20/month | **FULLY FREE** |
| SSM Parameter Store | Unlimited standard | 5 parameters | **ALWAYS FREE** |
| AWS Budgets | 2 budgets | 1 budget | **ALWAYS FREE** |
| ALB | Not in standard free tier | Toggleable via enable_alb | **PAID when on** |
| NAT Instance t3.nano | Not free tier | Always charged (with EC2) | **PAID** |

---

## Daily Cost Breakdown — Two Modes

### Mode 1: ALB ON (enable_alb=true) — full access

| Service | Calculation | Daily Cost |
|---|---|---|
| EC2 ×1 t3.micro | FREE (730 hrs/month < 750 free tier) | **$0.00** |
| NAT Instance t3.nano | 24 × $0.0059 | **$0.14** |
| RDS db.t3.micro | FREE (730 hrs < 750 free tier) | **$0.00** |
| RDS storage 20 GB | FREE (free tier) | **$0.00** |
| ALB fixed | 24 × $0.0225 | **$0.54** |
| ALB LCU (low traffic) | ~0.5 LCU × 24 × $0.008 | **$0.10** |
| S3, EFS, ECR, SSM | Free tier / always free | **$0.00** |
| CloudWatch, SNS, Budgets | Free tier | **$0.00** |
| Data transfer | ~10 MB/day | **$0.001** |
| **DAILY TOTAL — ALB ON** | | **~$0.78/day** |
| **HOURLY COST** | | **~$0.033/hour** |

### Mode 2: ALB OFF (enable_alb=false) — off-peak / overnight

| Service | Calculation | Daily Cost |
|---|---|---|
| EC2 ×1 t3.micro | FREE (still running, free tier) | **$0.00** |
| NAT Instance t3.nano | 24 × $0.0059 | **$0.14** |
| RDS db.t3.micro | FREE (still running) | **$0.00** |
| ALB fixed | **ALB DESTROYED** | **$0.00** |
| ALB LCU | **ALB DESTROYED** | **$0.00** |
| All others | Free tier / always free | **$0.00** |
| **DAILY TOTAL — ALB OFF** | | **~$0.14/day** |
| **SAVING vs ALB ON** | | **$0.64/day (82%)** |

---

## Monthly Cost — Four Scenarios

### Scenario A: 24/7 Always Running, ALB always on

| Service | Hours | Cost |
|---|---|---|
| EC2 ×1 t3.micro | 730 hrs (FREE — within free tier) | **$0.00** |
| NAT Instance t3.nano | 730 hrs × $0.0059 | **$4.31** |
| RDS db.t3.micro | 730 hrs (FREE — within free tier) | **$0.00** |
| RDS storage + backup | FREE (free tier) | **$0.00** |
| ALB fixed | 730 hrs × $0.0225 | **$16.43** |
| ALB LCU | ~0.5 LCU × 730 × $0.008 | **$2.92** |
| S3, EFS, ECR | FREE | **$0.00** |
| SSM Parameter Store | Always FREE | **$0.00** |
| CloudWatch, SNS | FREE (within free tier) | **$0.00** |
| AWS Budgets | FREE | **$0.00** |
| Data Transfer | ~300 MB | **$0.03** |
| **TOTAL — Scenario A** | | **~$23.69/month** |

---

### Scenario B: 8 hrs/day Weekdays — Full Stack Down Overnight

> Destroy all compute at 18:00, recreate at 08:00 (old pattern — 8 min bootstrap wait)
> 8 hours × 22 working days = 176 hours/month

| Service | Hours | Cost |
|---|---|---|
| EC2 ×1 t3.micro | 176 hrs (FREE — well within 750) | **$0.00** |
| NAT Instance t3.nano | 176 hrs × $0.0059 | **$1.04** |
| RDS db.t3.micro | 176 hrs (FREE) | **$0.00** |
| RDS storage | FREE (free tier) | **$0.00** |
| ALB fixed | 176 hrs × $0.0225 | **$3.96** |
| ALB LCU | ~0.5 × 176 × $0.008 | **$0.70** |
| Everything else | FREE | **$0.00** |
| **TOTAL — Scenario B** | | **~$5.70/month** |

---

### Scenario C: 1 Week Test + Destroy (Optimal for Assignment)

> Run full stack for 1 week (168 hrs), then `terraform destroy`

| Service | Hours | Cost |
|---|---|---|
| EC2 ×1 t3.micro | 168 hrs (FREE) | **$0.00** |
| NAT Instance t3.nano | 168 hrs × $0.0059 | **$0.99** |
| RDS db.t3.micro | 168 hrs (FREE) | **$0.00** |
| RDS storage | FREE (free tier) | **$0.00** |
| ALB fixed | 168 hrs × $0.0225 | **$3.78** |
| ALB LCU | ~$0.35 | **$0.35** |
| All others | FREE | **$0.00** |
| **TOTAL — Scenario C** | | **~$5.12/week** |

---

### Scenario D: enable_alb Flag — EC2 24/7, ALB Only 8 hrs/day ⭐ NEW

> EC2 stays running 24/7 (free tier, no bootstrap wait)
> ALB toggled on at 08:00, off at 18:00 via `terraform apply -var="enable_alb=false"`
> 8 hours × 22 working days = 176 ALB hours/month
> NAT runs 24/7 alongside EC2 = 730 hours/month

| Service | Hours | Cost |
|---|---|---|
| EC2 ×1 t3.micro | 730 hrs (FREE — within free tier) | **$0.00** |
| NAT Instance t3.nano | 730 hrs × $0.0059 (24/7 with EC2) | **$4.31** |
| RDS db.t3.micro | 730 hrs (FREE) | **$0.00** |
| RDS storage | FREE (free tier) | **$0.00** |
| ALB fixed | 176 hrs × $0.0225 | **$3.96** |
| ALB LCU | ~0.5 × 176 × $0.008 | **$0.70** |
| Everything else | FREE | **$0.00** |
| **TOTAL — Scenario D** | | **~$8.97/month** |

> **Advantage over Scenario B**: No 8-minute EC2 bootstrap wait in the morning.
> EC2 is already running with the app up. Only ALB creation takes ~30 seconds.
> Trade-off: NAT runs 24/7 ($4.31) vs 8hrs/day ($1.04) — costs $3.27 more than Scenario B.
> Choose Scenario D when you need fast ALB toggling. Choose Scenario B when NAT cost matters more.

---

## What You Can Now Reduce

```
With the enable_alb flag, the ALB cost is no longer fixed:

  BEFORE (ALB always on, 24/7):
    ALB      $16.43/month  ← fixed whether you use it or not
    NAT       $4.31/month
    FLOOR = $20.74/month

  AFTER (ALB toggleable):
    ALB      $3.96/month   ← 176 hrs (8hrs/day weekdays only)
    NAT       $4.31/month  ← still 24/7 (EC2 needs it)
    FLOOR = $8.27/month    ← 60% cheaper than before

  ABSOLUTE MINIMUM (1-week test, then terraform destroy):
    ALB      $3.78         ← 168 hrs
    NAT      $0.99         ← 168 hrs
    TOTAL =  $4.77/week    ← then $0.00/month after destroy
```

The only cost still irreducible is NAT ($4.31/month 24/7) when EC2 is running.
Eliminating NAT requires placing EC2 in the public subnet — breaks the private subnet architecture.

---

## Cost by Scenario (Visual)

```
SCENARIO A — 24/7, ALB always on ($23.69/month)
ALB         ████████████████████████  $19.35  (82%)
NAT         ████                       $4.31  (18%)
Everything  ░░░░░░░░░░░░░░░░░░░░░░░░   $0.03   (<1%)

SCENARIO B — destroy 8hrs/day ($5.70/month)
ALB         ████████                   $4.66  (82%)
NAT         █                          $1.04  (18%)

SCENARIO C — 1 week + destroy ($5.12)
ALB         ████████                   $4.13  (81%)
NAT         █                          $0.99  (19%)

SCENARIO D — enable_alb toggle, EC2 24/7 ($8.97/month)  ⭐ NEW
NAT         ████                       $4.31  (48%)
ALB         ████                       $4.66  (52%)
```

---

## enable_alb Flag — Daily Workflow Commands

```
RECOMMENDED WORKFLOW (Scenario D — fastest, no bootstrap wait):

  08:00  terraform apply
         → ALB comes up in ~30 sec (EC2 already running)
         → application_url output shows ALB DNS name
         [develop, test, validate features]

  18:00  terraform apply -var="enable_alb=false"
         → ALB destroyed in ~30 sec
         → EC2 + RDS + EFS + SSM continue running ($0.14/day overnight)
         → application_url output: "ALB disabled — run: terraform apply"

  Next morning:
         terraform apply              ← restores ALB in 30s (no EC2 wait)

COMPARE vs old workflow (Scenario B):

  18:00  terraform destroy -target=module.compute -target=module.monitoring
         → Everything including EC2 terminated

  08:00  terraform apply
         → 8 min wait for EC2 bootstrap (dnf install, EFS mount, docker pull)

ALB-ONLY DESTROY (no tfvars change):
  terraform apply -var="enable_alb=false"

FULL DESTROY (end of project):
  terraform destroy        ← $0.00/month after this
```

---

## Budget Alert Alignment

```
$40 cap ─────────────────────────── 100% → destroy resources immediately
$30     ──────────────────────────  75%  → review what is running
$20     ─────────────────────────   50%  → normal checkpoint

Scenario A: $23.69/month → hits 50% alert on day ~25. Safe.
Scenario B: $5.70/month  → never hits any alert. Ideal.
Scenario D: $8.97/month  → never hits any alert. Fast workflow.
```

---

## Day-by-Day Spend Tracker

### Scenario A (24/7, worst case)

| Day | Spend | Budget % | Status |
|---|---|---|---|
| Day 1 | $0.78 | 2% | Safe |
| Day 7 | $5.46 | 14% | Safe |
| Day 14 | $10.92 | 27% | Safe |
| Day 25 | $19.50 | 49% | **50% SNS alert fires** |
| Day 30 | $23.40 | 59% | Safe — well under $40 |

### Scenario D (enable_alb 8hrs/day)

| Day | Spend | Budget % | Status |
|---|---|---|---|
| Day 1 | $0.35 | 1% | Safe |
| Day 7 | $2.45 | 6% | Safe |
| Day 14 | $4.90 | 12% | Safe |
| Day 30 | $8.97 | 22% | Safe — never hits 50% alert |

---

## Post-Free-Tier Costs (After 12 Months)

| Change | Additional Monthly Cost |
|---|---|
| EC2 t3.micro ×1 (730 hrs) | +$8.47 |
| RDS db.t3.micro (730 hrs) | +$11.68 |
| RDS 20 GB storage | +$2.30 |
| **New 24/7 total (Scenario A)** | **~$46.44/month** |
| **New Scenario D total** | **~$31.12/month** |

**Action when free tier expires**: Change `instance_type = "t4g.micro"` (ARM, ~20% cheaper) and reduce `asg_desired = 1`. Or destroy after assignment is graded.

---

## Summary Card

```
┌──────────────────────────────────────────────────────────┐
│           OPTIMIZED COST — aws-assignment                │
│                     ap-south-1                           │
├──────────────────────────────────────────────────────────┤
│  HOURLY (ALB on)          ~$0.033   (free tier)          │
│  HOURLY (ALB off)         ~$0.006   (NAT only)           │
│  DAILY  (ALB on)          ~$0.78                         │
│  DAILY  (ALB off)         ~$0.14    (82% saving)         │
├──────────────────────────────────────────────────────────┤
│  SCENARIO A — 24/7        ~$23.69/month                  │
│  SCENARIO B — 8hrs/day    ~$5.70/month  (destroy EC2)    │
│  SCENARIO C — 1 week      ~$5.12/week   (then destroy)   │
│  SCENARIO D — ALB toggle  ~$8.97/month  (EC2 24/7) ⭐   │
├──────────────────────────────────────────────────────────┤
│  BUDGET CAP               $40/month                      │
│  ALERTS                   $20 / $30 / $40                │
├──────────────────────────────────────────────────────────┤
│  BIGGEST COST             ALB (toggleable with flag)     │
│  SAVINGS vs ORIGINAL      $9.64/month (fixed changes)    │
│  EXTRA SAVING (ALB flag)  up to $14.69/month             │
│  NEW FLOOR (8hrs ALB)     $8.27/month (vs $20.74 before) │
└──────────────────────────────────────────────────────────┘
```

## enable_alb Flag — Quick Reference

```
# Enable ALB (default — required for browser access):
terraform apply

# Disable ALB (off-peak — saves $0.64/day):
terraform apply -var="enable_alb=false"

# Or set permanently in terraform.tfvars:
enable_alb = false   ← commit this overnight, revert in morning

What stays running when ALB is off:
  ✓ EC2 t3.micro    (app still running internally, :8080)
  ✓ RDS PostgreSQL  (data safe)
  ✓ EFS             (logs preserved)
  ✓ NAT Instance    (EC2 needs internet for ECR/SSM/CW)
  ✓ SSM Parameters  (always free)
  ✗ ALB             (destroyed — no internet access to app)
  ✗ Target Group    (destroyed)
  ✗ ALB Listener    (destroyed)
  ✗ ALB CW Alarm    (removed — nothing to monitor)
```
