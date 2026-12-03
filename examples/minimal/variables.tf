variable "region" {
  description = "AWS region for the workload."
  type        = string
  default     = "us-west-2"
}

variable "domain_name" {
  description = "Apex domain delegated to the Route 53 hosted zone."
  type        = string
}

variable "alert_email" {
  description = "Email address for audit, finops, and availability alerts."
  type        = string
}

variable "irc_server" {
  description = "IRC server hostname."
  type        = string
  default     = "irc.example.org"
}

variable "owner_mask" {
  description = "Owner IRC hostmask."
  type        = string
  default     = "alice!*@example.com"
}
