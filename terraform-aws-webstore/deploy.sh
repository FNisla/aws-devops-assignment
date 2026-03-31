#!/bin/bash
# deploy.sh — Build, push Docker image to ECR, and scale up the ASG
#
# Usage:
#   ./deploy.sh              # deploy from current directory (expects Dockerfile)
#   ./deploy.sh /path/to/app # deploy from a specific directory
#
# Prerequisites:
#   - AWS CLI configured with profile aws-assignment
#   - Docker running
#   - terraform output available (infrastructure must be deployed)
#   - Dockerfile present in the app directory

set -euo pipefail

APP_DIR="${1:-$(pwd)}"
PROFILE="aws-assignment"
REGION="ap-south-1"
INFRA_DIR="$(dirname "$0")/envs/test"

echo "=== Webstore Deploy Script ==="
echo "App directory: $APP_DIR"

# ── 1. Verify prerequisites ───────────────────────────────────────────────────
command -v docker  >/dev/null || { echo "ERROR: docker not found"; exit 1; }
command -v aws     >/dev/null || { echo "ERROR: aws CLI not found"; exit 1; }
command -v terraform >/dev/null || { echo "ERROR: terraform not found"; exit 1; }

if [ ! -f "$APP_DIR/Dockerfile" ]; then
  echo "ERROR: No Dockerfile found in $APP_DIR"
  exit 1
fi

# ── 2. Read outputs from Terraform ───────────────────────────────────────────
echo ""
echo "Reading infrastructure outputs..."
cd "$INFRA_DIR"

ECR_URL=$(terraform output -raw ecr_repository_url 2>/dev/null) || {
  echo "ERROR: Could not read terraform outputs. Run 'terraform apply' first."
  exit 1
}

# Get ASG name
ASG_NAME=$(aws autoscaling describe-auto-scaling-groups \
  --region "$REGION" \
  --profile "$PROFILE" \
  --query "AutoScalingGroups[?contains(AutoScalingGroupName,'aws-assignment-test-asg')].AutoScalingGroupName | [0]" \
  --output text)

if [ -z "$ASG_NAME" ] || [ "$ASG_NAME" = "None" ]; then
  echo "ERROR: ASG not found. Run 'terraform apply' first."
  exit 1
fi

echo "ECR:      $ECR_URL"
echo "ASG:      $ASG_NAME"

# ── 3. Authenticate Docker to ECR ────────────────────────────────────────────
echo ""
echo "Authenticating Docker to ECR..."
aws ecr get-login-password --region "$REGION" --profile "$PROFILE" \
  | docker login --username AWS --password-stdin "$ECR_URL"

# ── 4. Build and push Docker image ───────────────────────────────────────────
echo ""
echo "Building Docker image..."
cd "$APP_DIR"
docker build -t webstore:latest .

echo "Pushing image to ECR..."
docker tag webstore:latest "$ECR_URL:latest"
docker push "$ECR_URL:latest"
echo "Image pushed: $ECR_URL:latest"

# ── 5. Scale ASG up (if currently at 0) ──────────────────────────────────────
echo ""
CURRENT_DESIRED=$(aws autoscaling describe-auto-scaling-groups \
  --auto-scaling-group-names "$ASG_NAME" \
  --region "$REGION" \
  --profile "$PROFILE" \
  --query "AutoScalingGroups[0].DesiredCapacity" \
  --output text)

if [ "$CURRENT_DESIRED" = "0" ]; then
  echo "Scaling ASG from 0 → 1 (launching EC2 instance)..."
  aws autoscaling set-desired-capacity \
    --auto-scaling-group-name "$ASG_NAME" \
    --desired-capacity 1 \
    --region "$REGION" \
    --profile "$PROFILE"
  echo "EC2 instance launching — bootstrap takes ~3-5 min"
  echo "App will be live within ~5 min (systemd timer pulls image automatically)"
else
  echo "ASG already running $CURRENT_DESIRED instance(s)"
  echo "Instances will pull new image within 2 min (auto-deploy timer)"
fi

# ── 6. Show application URL ───────────────────────────────────────────────────
echo ""
cd "$INFRA_DIR"
APP_URL=$(terraform output -raw application_url 2>/dev/null || echo "")
if [ -n "$APP_URL" ] && [ "$APP_URL" != "ALB disabled"* ]; then
  echo "=== Deployment complete ==="
  echo "Application URL: $APP_URL"
  echo ""
  echo "Health check (available in ~5 min):"
  echo "  curl $APP_URL/health"
else
  echo "=== Image pushed and ASG scaled ==="
  echo "Run 'terraform output application_url' for the URL once ALB is enabled."
fi
