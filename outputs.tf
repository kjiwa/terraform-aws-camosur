output "bucket_name" {
  description = "Bucket holding the relay release, requirements, and rendered configs."
  value       = aws_s3_bucket.this.id
}

output "bucket_arn" {
  description = "ARN of the relay bucket."
  value       = aws_s3_bucket.this.arn
}

output "data_bucket_name" {
  description = "Bucket holding the Litestream SQLite replica."
  value       = aws_s3_bucket.data.id
}

output "data_bucket_arn" {
  description = "ARN of the Litestream data bucket."
  value       = aws_s3_bucket.data.arn
}

output "asg_name" {
  description = "Auto Scaling group running the relay."
  value       = aws_autoscaling_group.this.name
}

output "instance_role_name" {
  description = "IAM role name of the relay instance."
  value       = aws_iam_role.instance.name
}

output "instance_role_arn" {
  description = "IAM role ARN of the relay instance."
  value       = aws_iam_role.instance.arn
}

output "map_bucket_name" {
  description = "Bucket holding published D&D hex maps, when enabled."
  value       = var.map.enabled ? aws_s3_bucket.map[0].id : null
}

output "cloudfront_domain" {
  description = "CloudFront distribution domain name."
  value       = aws_cloudfront_distribution.this.domain_name
}

output "status_url" {
  description = "Public HTTPS URL of the status page."
  value       = "https://${var.domain_name}"
}
