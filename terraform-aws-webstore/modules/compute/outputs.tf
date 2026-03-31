output "alb_enabled" {
  description = "Whether the ALB is currently enabled"
  value       = var.enable_alb
}

output "alb_dns_name" {
  description = "ALB DNS name — this is your application URL (empty string when enable_alb=false)"
  value       = var.enable_alb ? aws_lb.app[0].dns_name : ""
}

output "alb_arn" {
  description = "ALB ARN — used in CloudWatch alarms (empty string when enable_alb=false)"
  value       = var.enable_alb ? aws_lb.app[0].arn : ""
}

output "alb_arn_suffix" {
  description = "ALB ARN suffix — used in CloudWatch metric dimensions (empty string when enable_alb=false)"
  value       = var.enable_alb ? aws_lb.app[0].arn_suffix : ""
}

output "target_group_arn_suffix" {
  description = "Target group ARN suffix — used in CloudWatch metric dimensions (empty string when enable_alb=false)"
  value       = var.enable_alb ? aws_lb_target_group.app[0].arn_suffix : ""
}

output "asg_name" {
  description = "Auto Scaling Group name — used in CloudWatch alarms"
  value       = aws_autoscaling_group.app.name
}

output "launch_template_id" {
  description = "Launch Template ID"
  value       = aws_launch_template.app.id
}
