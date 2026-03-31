# Infrastructure Issues Log — terraform-aws-webstore

---

## Issue 1: ALB 502 Bad Gateway — Root Cause: NAT iptables used wrong interface

**Status**: Fixed
**Symptom**: `curl http://<alb-dns>/health` returned 502 Bad Gateway immediately after apply.

### Root Cause Chain

```
NAT iptables rule targeted "eth0"
  → AL2023 names the interface "ens5" (not "eth0")
  → MASQUERADE rule silently never matched any traffic
  → Private subnet had zero internet access
  → App instance user_data: `dnf update -y` timed out
  → `set -euo pipefail` exited the script on first failure
  → Docker was never installed
  → Nothing listening on port 8080
  → ALB health check: no response → 502
```

### Fix

**File**: `modules/network/templates/nat_user_data.sh.tpl`

Before (broken):
```bash
iptables -t nat -A POSTROUTING -o eth0 -j MASQUERADE
```

After (detects actual interface dynamically):
```bash
DEFAULT_IFACE=$(ip route | awk '/^default/ {print $5}' | head -1)
echo "NAT interface: $DEFAULT_IFACE"
iptables -t nat -A POSTROUTING -o "$DEFAULT_IFACE" -j MASQUERADE
```

Same change applied inside `setup-nat.sh` (the reboot-persistence script written to `/usr/local/bin/setup-nat.sh`), and the systemd unit now calls that script instead of inline iptables.

---

## Issue 2: App Bootstrap Killed by CWAgent Failure

**Status**: Fixed
**Symptom**: Cloud-init logs showed `Failed to run module scripts-user`. Docker was installed, but the script exited before completing.

### Root Cause

Line 225 in `user_data.sh.tpl` re-enabled `set -e`:
```bash
set -e    # ← added before CloudWatch section
```

If `amazon-cloudwatch-agent-ctl` returned non-zero (common on first boot before agent registers), `set -e` caused the entire user_data script to exit immediately — stopping the auto-deploy timer setup.

### Fix

**File**: `modules/compute/templates/user_data.sh.tpl`

Removed the `set -e` re-enable and made CloudWatch non-fatal:
```bash
# BEFORE
set -e
/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
  -a fetch-config -m ec2 -s \
  -c file:/opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json

# AFTER
/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
  -a fetch-config -m ec2 -s \
  -c file:/opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json \
  || echo "WARNING: CloudWatch Agent failed to start — non-fatal, continuing"

echo "=== Bootstrap complete ==="
exit 0
```

---

## Issue 3: Broken `sed` in user_data Corrupted app-deploy.sh

**Status**: Fixed
**Symptom**: `app-deploy.sh` had garbled variable names — `\ap-south-1` instead of `ap-south-1`, making ECR auth fail silently.

### Root Cause

The template had a `sed` command to "fix" variables inside the `<< 'DEPLOY'` heredoc:
```bash
sed -i "s|\${region}|${region}|g; ..." /usr/local/bin/app-deploy.sh
```

Terraform's `templatefile()` already substitutes `${region}` → `ap-south-1` in the template. The escaped `\${region}` became `\ap-south-1` after substitution. Then `sed` tried to match the pattern `s|\ap-south-1|...|g` — where `\a` is interpreted as a bell character in regex, causing sed to silently fail or mangle the file.

The sed was completely redundant: `templatefile()` substitutes all variables when it renders the template, including inside single-quoted heredocs.

### Fix

**File**: `modules/compute/templates/user_data.sh.tpl`

Removed the entire `sed -i` line. Variables inside `<< 'DEPLOY'` are substituted by Terraform before the script runs, so no runtime fixup is needed.

---

## Issue 4: Terraform Backend 403 — Missing Profile + Wrong Lock Mechanism

**Status**: Fixed
**Symptom**: `terraform apply` failed with `AccessDenied` on S3 PutObject for state lock.

### Root Cause (two separate issues)

**4a — Missing profile**: `backend.tf` had no `profile` argument. Terraform used the default AWS credentials (not `aws-assignment` profile), which didn't have write access to the state bucket.

**4b — `use_lockfile = true` fails in this account**: This flag uses S3 Conditional Writes with the `STREAMING-UNSIGNED-PAYLOAD-TRAILER` signing method (AWS SDK Go v2). This specific signing variant returns 403 in account `150809276423` even when normal S3 PutObject succeeds. Manual `aws s3api put-object --if-none-match "*"` worked because the CLI uses a different signing method.

### Fix

**File**: `envs/test/backend.tf`

```hcl
# BEFORE
terraform {
  backend "s3" {
    bucket       = "aws-assignment-webstore-tfstate-150809276423"
    key          = "aws-assignment/webstore/test/terraform.tfstate"
    region       = "ap-south-1"
    use_lockfile = true
    encrypt      = true
  }
}

# AFTER
terraform {
  backend "s3" {
    bucket         = "aws-assignment-webstore-tfstate-150809276423"
    key            = "aws-assignment/webstore/test/terraform.tfstate"
    region         = "ap-south-1"
    profile        = "aws-assignment"
    dynamodb_table = "aws-assignment-webstore-locks"
    encrypt        = true
  }
}
```

After changing the backend config, run `terraform init -reconfigure` to migrate.

---

## Issue 5: ASG min=0 Causes Instances to Disappear After Apply

**Status**: Fixed
**Symptom**: After running `terraform apply`, ASG scaled to 0, killing all running instances and causing 502 again.

### Root Cause

`terraform.tfvars` had `asg_min = 0` and `asg_desired = 0`. This was intentional for initial setup (deploy.sh was meant to scale up), but once the app is deployed Terraform would reset desired=0 on every apply.

### Fix

**File**: `envs/test/terraform.tfvars`

```hcl
# BEFORE
asg_min     = 0
asg_desired = 0

# AFTER
asg_min     = 1
asg_desired = 1
```

---

## Issue 6: S3 Bucket State Drift After Partial Apply

**Status**: Workaround applied
**Symptom**: `terraform apply` fails with `BucketAlreadyOwnedByYou` even though bucket is already in state.

### Root Cause

A previous interrupted apply left the S3 bucket sub-resources (encryption config, versioning) in a partially-applied state in Terraform's state file. On re-apply, Terraform's refresh detected inconsistency and planned to recreate the bucket, which then fails because the bucket already exists in AWS.

### Fix / Recovery Command

Run a state refresh only (no infrastructure changes):
```bash
export AWS_PROFILE=aws-assignment
cd envs/test
terraform apply -refresh-only -auto-approve
terraform apply
```

If `apply` still shows the bucket as needing recreation:
```bash
terraform state rm module.storage.aws_s3_bucket.app
terraform state rm module.storage.aws_s3_bucket_versioning.app
terraform state rm module.storage.aws_s3_bucket_server_side_encryption_configuration.app
terraform state rm module.storage.aws_s3_bucket_public_access_block.app
terraform import module.storage.aws_s3_bucket.app aws-assignment-test-static-150809276423
terraform apply
```

---

## Summary Table

| # | Issue | Root Cause | File Fixed |
|---|-------|-----------|-----------|
| 1 | ALB 502 | NAT iptables targeted `eth0`, AL2023 uses `ens5` | `modules/network/templates/nat_user_data.sh.tpl` |
| 2 | Bootstrap killed by CWAgent | `set -e` re-enabled, CWAgent failure exited script | `modules/compute/templates/user_data.sh.tpl` |
| 3 | app-deploy.sh corrupted | Redundant sed with bad patterns mangled substituted vars | `modules/compute/templates/user_data.sh.tpl` |
| 4 | Terraform 403 on state lock | Missing `profile`; `use_lockfile` uses unsupported signing | `envs/test/backend.tf` |
| 5 | ASG resets to 0 on apply | `asg_min/desired = 0` in tfvars | `envs/test/terraform.tfvars` |
| 6 | S3 state drift | Interrupted apply left sub-resources inconsistent | Manual state refresh (see above) |
