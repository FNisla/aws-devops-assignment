# Remote state stored in S3 (created by bootstrap/)
# Run bootstrap first: cd ../../bootstrap && terraform init && terraform apply
# Then copy the tfstate_bucket_name output into bucket below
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
