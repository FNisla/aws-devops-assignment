#!/bin/bash
exec > >(tee /var/log/user-data.log | logger -t user-data) 2>&1

echo "=== Starting EC2 bootstrap ==="

# ──────────────────────────────────────────────
# 1. System packages — fail fast on infra errors
# ──────────────────────────────────────────────
set -euo pipefail

dnf update -y
dnf install -y docker amazon-efs-utils amazon-cloudwatch-agent

systemctl enable docker
systemctl start docker
usermod -aG docker ec2-user

echo "=== Docker installed ==="

# ──────────────────────────────────────────────
# 2. Mount EFS for shared application logs
# ──────────────────────────────────────────────
mkdir -p /var/log/app

for i in $(seq 1 12); do
  if mount -t efs -o tls ${efs_id}:/ /var/log/app 2>/dev/null; then
    echo "=== EFS mounted ==="
    break
  fi
  echo "EFS mount attempt $i failed, retrying in 5s..."
  sleep 5
done

echo "${efs_id}:/ /var/log/app efs _netdev,tls 0 0" >> /etc/fstab

# ──────────────────────────────────────────────
# 3. Fetch DB credentials from SSM — save to /etc/app.env
#    The auto-deploy script reuses this file so env vars
#    are always available without re-fetching SSM.
# ──────────────────────────────────────────────
SSM_PREFIX="${db_ssm_prefix}"
REGION="${region}"

DB_HOST=$(aws ssm get-parameter --name "$SSM_PREFIX/host"     --region "$REGION" --query Parameter.Value --output text)
DB_NAME=$(aws ssm get-parameter --name "$SSM_PREFIX/name"     --region "$REGION" --query Parameter.Value --output text)
DB_USER=$(aws ssm get-parameter --name "$SSM_PREFIX/username" --region "$REGION" --query Parameter.Value --output text)
DB_PASS=$(aws ssm get-parameter --name "$SSM_PREFIX/password" --region "$REGION" --query Parameter.Value --output text --with-decryption)

cat > /etc/app.env << EOF
DB_HOST=$DB_HOST
DB_NAME=$DB_NAME
DB_USER=$DB_USER
DB_PASS=$DB_PASS
EOF
chmod 600 /etc/app.env

echo "=== DB credentials saved to /etc/app.env ==="

# ──────────────────────────────────────────────
# 4. Authenticate Docker to ECR
# ──────────────────────────────────────────────
aws ecr get-login-password --region ${region} \
  | docker login --username AWS --password-stdin ${ecr_registry}

echo "=== ECR authenticated ==="

# ──────────────────────────────────────────────
# App deployment — do NOT use set -e here.
# If the image doesn't exist yet, we fall back to a
# placeholder container so ALB health checks pass
# and the ASG doesn't replace the instance.
# ──────────────────────────────────────────────
set +e

# ──────────────────────────────────────────────
# 5. Try to pull and run the real application image.
#    Falls back to a lightweight placeholder if not yet pushed.
# ──────────────────────────────────────────────
start_real_app() {
  source /etc/app.env

  docker pull ${ecr_image_url}:latest || return 1

  docker stop webstore 2>/dev/null; docker rm webstore 2>/dev/null

  docker run -d \
    --name webstore \
    --restart unless-stopped \
    -p 8080:8080 \
    -v /var/log/app:/app/logs \
    -e NODE_ENV=production \
    -e PORT=8080 \
    -e DB_HOST="$DB_HOST" \
    -e DB_PORT=5432 \
    -e DB_NAME="$DB_NAME" \
    -e DB_USER="$DB_USER" \
    -e DB_PASSWORD="$DB_PASS" \
    -e DB_DIALECT=postgres \
    -e AWS_REGION="${region}" \
    -e S3_BUCKET_NAME="${s3_bucket_name}" \
    -e LOG_DIR="/app/logs" \
    ${ecr_image_url}:latest
}

start_placeholder() {
  echo "=== No ECR image found — starting health placeholder on :8080 ==="
  docker stop webstore 2>/dev/null; docker rm webstore 2>/dev/null

  # Minimal nginx that returns 200 for /health and /
  # Replaced automatically by the auto-deploy timer once you push the real image
  docker run -d \
    --name webstore \
    --restart unless-stopped \
    -p 8080:8080 \
    nginx:alpine \
    sh -c "printf 'server{listen 8080;location /{return 200 \"deploying\";}location /health{return 200 \"healthy\";add_header Content-Type text/plain;}}' \
      > /etc/nginx/conf.d/default.conf && nginx -g 'daemon off;'"
}

if start_real_app; then
  echo "=== Application container started ==="
  touch /var/lib/app-deployed
else
  start_placeholder
fi

# ──────────────────────────────────────────────
# 6. Auto-deploy script — runs every 2 minutes via systemd timer.
#    Detects when the real image is pushed to ECR and replaces the
#    placeholder automatically. No second terraform apply needed.
# ──────────────────────────────────────────────
cat > /usr/local/bin/app-deploy.sh << 'DEPLOY'
#!/bin/bash
exec >> /var/log/app-deploy.log 2>&1

REGION="${region}"
ECR_REGISTRY="${ecr_registry}"
IMAGE="${ecr_image_url}:latest"
REPO_NAME="aws-assignment/webstore"

# Re-authenticate ECR (token expires every 12 hrs)
aws ecr get-login-password --region "$REGION" | \
  docker login --username AWS --password-stdin "$ECR_REGISTRY" 2>/dev/null || exit 0

# Check if image exists in ECR
aws ecr describe-images \
  --repository-name "$REPO_NAME" \
  --image-ids imageTag=latest \
  --region "$REGION" > /dev/null 2>&1 || exit 0  # not pushed yet, skip

# Check if already running the real image
CURRENT=$(docker inspect webstore --format='{{.Config.Image}}' 2>/dev/null || echo "none")
if [ "$CURRENT" = "$IMAGE" ] && docker inspect webstore --format='{{.State.Running}}' 2>/dev/null | grep -q true; then
  exit 0  # already running real image, nothing to do
fi

echo "[$(date)] Real image detected in ECR — deploying..."

source /etc/app.env

docker pull "$IMAGE" || exit 0

docker stop webstore 2>/dev/null
docker rm   webstore 2>/dev/null

docker run -d \
  --name webstore \
  --restart unless-stopped \
  -p 8080:8080 \
  -v /var/log/app:/app/logs \
  -e NODE_ENV=production \
  -e PORT=8080 \
  -e DB_HOST="$DB_HOST" \
  -e DB_PORT=5432 \
  -e DB_NAME="$DB_NAME" \
  -e DB_USER="$DB_USER" \
  -e DB_PASSWORD="$DB_PASS" \
  -e DB_DIALECT=postgres \
  -e AWS_REGION="$REGION" \
  -e S3_BUCKET_NAME="${s3_bucket_name}" \
  -e LOG_DIR="/app/logs" \
  "$IMAGE"

touch /var/lib/app-deployed
echo "[$(date)] Deployment complete"
DEPLOY
chmod +x /usr/local/bin/app-deploy.sh

# ──────────────────────────────────────────────
# 7. Systemd timer — runs app-deploy.sh every 2 minutes
# ──────────────────────────────────────────────
cat > /etc/systemd/system/app-deploy.service << 'SVC'
[Unit]
Description=Deploy webstore application from ECR

[Service]
Type=oneshot
ExecStart=/usr/local/bin/app-deploy.sh
SVC

cat > /etc/systemd/system/app-deploy.timer << 'TIMER'
[Unit]
Description=Check ECR for new webstore image every 2 minutes

[Timer]
OnBootSec=30
OnUnitActiveSec=2min
Unit=app-deploy.service

[Install]
WantedBy=timers.target
TIMER

systemctl daemon-reload
systemctl enable app-deploy.timer
systemctl start  app-deploy.timer

echo "=== Auto-deploy timer started (checks ECR every 2 min) ==="

# ──────────────────────────────────────────────
# 8. CloudWatch Agent — memory + disk metrics
# Non-fatal: CWAgent failure must not prevent bootstrap from completing
# ──────────────────────────────────────────────
cat > /opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json << 'CWCONFIG'
{
  "metrics": {
    "namespace": "CWAgent",
    "metrics_collected": {
      "mem": { "measurement": ["mem_used_percent"] },
      "disk": {
        "measurement": ["disk_used_percent"],
        "resources": ["/", "/var/log/app"]
      }
    },
    "append_dimensions": {
      "InstanceId": "$${aws:InstanceId}",
      "AutoScalingGroupName": "$${aws:AutoScalingGroupName}"
    }
  }
}
CWCONFIG

/opt/aws/amazon-cloudwatch-agent/bin/amazon-cloudwatch-agent-ctl \
  -a fetch-config -m ec2 -s \
  -c file:/opt/aws/amazon-cloudwatch-agent/etc/amazon-cloudwatch-agent.json \
  || echo "WARNING: CloudWatch Agent failed to start — non-fatal, continuing"

echo "=== Bootstrap complete — app will auto-deploy within 2 min of image push ==="
exit 0
