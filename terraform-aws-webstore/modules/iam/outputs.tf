output "ec2_instance_profile_name" {
  description = "EC2 instance profile name — referenced in Launch Template"
  value       = aws_iam_instance_profile.ec2.name
}

output "ec2_role_arn" {
  description = "EC2 IAM role ARN"
  value       = aws_iam_role.ec2.arn
}
