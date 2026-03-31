# ──────────────────────────────────────────────
# Latest Amazon Linux 2023 AMI
# Decision: AL2023 — SSM agent pre-installed, actively patched,
# Docker available in dnf repos. No SSH key pair configured.
# ──────────────────────────────────────────────
data "aws_ami" "amazon_linux_2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-*-x86_64"]
  }

  filter {
    name   = "virtualization-type"
    values = ["hvm"]
  }
}

# ──────────────────────────────────────────────
# Launch Template
# No key_name set — SSM Session Manager is the only shell access method
# IMDSv2 enforced — prevents SSRF attacks from reading instance metadata
# ──────────────────────────────────────────────
resource "aws_launch_template" "app" {
  name_prefix   = "${var.project_name}-${var.environment}-app-"
  image_id      = data.aws_ami.amazon_linux_2023.id
  instance_type = var.instance_type

  # No key_name — access only via SSM Session Manager
  # This closes port 22 entirely

  iam_instance_profile {
    name = var.ec2_instance_profile_name
  }

  network_interfaces {
    associate_public_ip_address = false # instances stay in private subnet
    security_groups             = [var.ec2_sg_id]
    delete_on_termination       = true
  }

  # IMDSv2 enforced — requires token in metadata requests
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required" # IMDSv2 only
    http_put_response_hop_limit = 1
  }

  user_data = base64encode(templatefile("${path.module}/templates/user_data.sh.tpl", {
    region         = var.region
    efs_id         = var.efs_id
    ecr_registry   = var.ecr_registry
    ecr_image_url  = var.ecr_image_url
    db_ssm_prefix  = var.db_ssm_prefix
    s3_bucket_name = var.s3_bucket_name
  }))

  block_device_mappings {
    device_name = "/dev/xvda"
    ebs {
      volume_size           = 20
      volume_type           = "gp3"
      encrypted             = true
      delete_on_termination = true
    }
  }

  tag_specifications {
    resource_type = "instance"
    tags = merge(var.tags, {
      Name = "${var.project_name}-${var.environment}-app"
      Role = "application"
    })
  }

  tag_specifications {
    resource_type = "volume"
    tags = merge(var.tags, {
      Name = "${var.project_name}-${var.environment}-app-volume"
    })
  }

  tags = merge(var.tags, {
    Name = "${var.project_name}-${var.environment}-launch-template"
  })

  lifecycle {
    create_before_destroy = true
  }
}

# ──────────────────────────────────────────────
# Application Load Balancer (conditional)
# Follows terraform-aws-sprout pattern: enable_alb flag controls whether
# Terraform owns the ALB. Set false to destroy ALB while EC2/ASG stays up.
# Saves $0.54/day ($16.43/month) during off-hours with a single variable change.
# ──────────────────────────────────────────────
resource "aws_lb" "app" {
  count = var.enable_alb ? 1 : 0

  name               = "${var.project_name}-${var.environment}-alb"
  internal           = false
  load_balancer_type = "application"
  security_groups    = [var.alb_sg_id]
  subnets            = var.public_subnet_ids

  enable_deletion_protection = false # allow easy cleanup for assignment

  tags = merge(var.tags, {
    Name = "${var.project_name}-${var.environment}-alb"
  })
}

# ──────────────────────────────────────────────
# Target Group (conditional — created only when ALB is enabled)
# Protocol: HTTP, port 8080 (matches Dockerfile EXPOSE)
# Health check: /health — app has dedicated endpoint
# Sticky sessions: ENABLED — express-session is in-memory; without
# stickiness a user logged in on instance A would be logged out when
# ALB routes their next request to instance B
# ──────────────────────────────────────────────
resource "aws_lb_target_group" "app" {
  count = var.enable_alb ? 1 : 0

  name        = "${var.project_name}-${var.environment}-tg"
  port        = 8080
  protocol    = "HTTP"
  vpc_id      = var.vpc_id

  health_check {
    enabled             = true
    path                = "/health"
    port                = "traffic-port"
    protocol            = "HTTP"
    healthy_threshold   = 2   # 2 consecutive successes = healthy
    unhealthy_threshold = 3   # 3 consecutive failures = unhealthy
    timeout             = 5
    interval            = 30
    matcher             = "200"
  }

  stickiness {
    type            = "lb_cookie"
    cookie_duration = 86400 # 1 day — matches express-session default
    enabled         = true
  }

  tags = merge(var.tags, {
    Name = "${var.project_name}-${var.environment}-tg"
  })

  lifecycle {
    create_before_destroy = true
  }
}

# ──────────────────────────────────────────────
# ALB Listener — HTTP:80 (conditional)
# SSL/TLS skipped: no custom domain for this assignment
# ──────────────────────────────────────────────
resource "aws_lb_listener" "http" {
  count = var.enable_alb ? 1 : 0

  load_balancer_arn = aws_lb.app[0].arn
  port              = 80
  protocol          = "HTTP"

  default_action {
    type             = "forward"
    target_group_arn = aws_lb_target_group.app[0].arn
  }

  tags = merge(var.tags, {
    Name = "${var.project_name}-${var.environment}-listener-http"
  })
}

# ──────────────────────────────────────────────
# Auto Scaling Group
# min=1 (never fully down), desired=1 (free tier), max=4 (burst cap)
# Distributes instances across both private subnets (one per AZ)
# When enable_alb=false: health_check_type switches to EC2 (no TG to check)
# ──────────────────────────────────────────────
resource "aws_autoscaling_group" "app" {
  name_prefix         = "${var.project_name}-${var.environment}-asg-"
  desired_capacity    = var.asg_desired
  min_size            = var.asg_min
  max_size            = var.asg_max
  vpc_zone_identifier = var.private_subnet_ids

  target_group_arns = var.enable_alb ? [aws_lb_target_group.app[0].arn] : []

  # ELB health check when ALB exists; fall back to EC2 health check when ALB is off
  health_check_type         = var.enable_alb ? "ELB" : "EC2"
  health_check_grace_period = 300 # 5 min: covers dnf update + Docker install + EFS mount + placeholder start

  launch_template {
    id      = aws_launch_template.app.id
    version = "$Latest"
  }

  # Instance refresh for rolling deployments (update launch template → refresh)
  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage = 50 # keep at least 1 instance running during refresh
    }
  }

  tag {
    key                 = "Name"
    value               = "${var.project_name}-${var.environment}-app"
    propagate_at_launch = true
  }

  dynamic "tag" {
    for_each = var.tags
    content {
      key                 = tag.key
      value               = tag.value
      propagate_at_launch = true
    }
  }

  lifecycle {
    create_before_destroy = true
  }
}

# ──────────────────────────────────────────────
# Auto Scaling Policy — Target Tracking (CPU 70%)
# Simple and self-adjusting: adds instances when CPU > 70%, removes when lower
# ──────────────────────────────────────────────
resource "aws_autoscaling_policy" "cpu_target" {
  name                   = "${var.project_name}-${var.environment}-cpu-target"
  autoscaling_group_name = aws_autoscaling_group.app.name
  policy_type            = "TargetTrackingScaling"

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }
    target_value     = 70.0
    disable_scale_in = false
  }
}
