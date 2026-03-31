output "backup_vault_name" {
  description = "AWS Backup vault name (empty string when enable_backup=false)"
  value       = var.enable_backup ? aws_backup_vault.main[0].name : ""
}
