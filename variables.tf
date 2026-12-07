variable "name" {
  description = "Name prefix for the deployment's AWS resources, CloudWatch namespace, and log group."
  type        = string
  default     = "camosur"

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9-]{0,31}$", var.name))
    error_message = "name must be 1-32 lowercase letters, digits or hyphens, starting with a letter or digit."
  }
}

variable "alarm_topic_arn" {
  description = "SNS topic ARN that receives AMI updater, spend-cap, rejected-release, brain/reflection error and Lambda alarms."
  type        = string

  validation {
    condition     = trimspace(var.alarm_topic_arn) != ""
    error_message = "alarm_topic_arn must not be empty."
  }
}

variable "requirements" {
  description = "Hash-locked pip requirements text (camosur[bedrock] 0.13.0 or later and litestream-bin) installed on the instance and by the review job."
  type        = string

  validation {
    condition     = trimspace(var.requirements) != ""
    error_message = "requirements must not be empty."
  }
}

variable "persona" {
  description = "TOML text of the persona.toml uploaded beside camosur.json."
  type        = string

  validation {
    condition     = trimspace(var.persona) != ""
    error_message = "persona must not be empty."
  }
}

variable "alert_email" {
  description = "Email address that receives audit, cost and relay-connection alerts."
  type        = string
}

variable "config" {
  description = "camosur configuration, in the keys of camosur.example.toml, rendered as camosur.json: networks and routes.banter are required, every route names a Bedrock model, and the module sets out, db, persona, family, pages and aws."
  type        = any

  validation {
    condition     = can(keys(var.config))
    error_message = "config must be an object."
  }

  validation {
    condition     = try(length(setintersection(keys(var.config), local.module_keys)) == 0, false)
    error_message = "config must not set out, db, persona, family, pages or aws, because the module sets them."
  }

  validation {
    condition     = try(alltrue([for net in values(var.config.networks) : !can(net.family)]), true)
    error_message = "A network must not set family, because reverse_dns decides the address family the instance can connect over."
  }

  validation {
    condition     = try(length(var.config.networks) > 0, false)
    error_message = "config.networks must name at least one network, because the relay does not start without one."
  }

  validation {
    condition     = can(var.config.routes.banter)
    error_message = "config.routes.banter is required, because the instance would otherwise detect a model its roles cannot invoke."
  }

  validation {
    condition     = try(alltrue([for route in values(var.config.routes) : can(regex("^(?:bedrock:)?(?:(?:us|global|eu|apac)\\.)?[a-z0-9-]+\\.[^.]+$", try(route.model, route)))]), true)
    error_message = "Every config.routes model must be a Bedrock model or inference profile id, because the instance reaches models only through the Converse proxy."
  }
}

variable "domain_name" {
  description = "Apex domain delegated to the Route 53 zone."
  type        = string
}

variable "reverse_dns" {
  description = "Whether the relay connects over a public IPv4 Elastic IP whose PTR is camosur.<domain_name>, which costs a public IPv4 address."
  type        = bool
  default     = false
}

variable "status_key_version" {
  description = "Version of the status page signing key. Raise it to write a fresh key, which invalidates every issued status link."
  type        = number
  default     = 1

  validation {
    condition     = var.status_key_version >= 1 && floor(var.status_key_version) == var.status_key_version
    error_message = "status_key_version must be a whole number of at least 1."
  }
}

variable "review_schedule" {
  description = "EventBridge Scheduler cron(...) or rate(...) expression for the daily review job and its page, evaluated in config.timezone (default UTC); null creates neither."
  type        = string
  default     = null

  validation {
    condition     = var.review_schedule == null ? true : can(regex("^(cron|rate)\\(.+\\)$", var.review_schedule))
    error_message = "review_schedule must be an EventBridge Scheduler cron(...) or rate(...) expression."
  }
}
