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
  description = "SNS topic ARN that receives AMI updater, spend-cap, brain/reflection error and proxy Lambda alarms."
  type        = string

  validation {
    condition     = trimspace(var.alarm_topic_arn) != ""
    error_message = "alarm_topic_arn must not be empty."
  }
}

variable "requirements" {
  description = "Hash-locked pip requirements text (camosur[bedrock] and litestream-bin) installed on the instance."
  type        = string

  validation {
    condition     = trimspace(var.requirements) != ""
    error_message = "requirements must not be empty."
  }
}

variable "persona" {
  description = "TOML text of the persona.toml configuration uploaded to the relay bucket."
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

variable "owner_handle" {
  description = "Handle of the owner the brain trusts across all networks."
  type        = string

  validation {
    condition     = can(regex("^[a-z0-9][a-z0-9_-]{0,31}$", var.owner_handle))
    error_message = "owner_handle must be 1-32 lowercase letters, digits, underscores or hyphens."
  }
}

variable "nicks" {
  description = "Default ordered IRC nicknames across networks unless overridden per network."
  type        = list(string)
  default     = []
}

variable "realname" {
  description = "Default IRC realname across networks unless overridden per network."
  type        = string
  default     = ""
}

variable "owner_masks" {
  description = "Default owner hostmasks across networks unless overridden per network."
  type        = list(string)
  default     = []
}

variable "default_chattiness" {
  description = "Default chattiness level (0-5 or silent..lively) for newly joined or unset channels."
  type        = string
  default     = "normal"

  validation {
    condition     = contains(["0", "1", "2", "3", "4", "5", "silent", "shy", "quiet", "normal", "chatty", "lively"], lower(trimspace(var.default_chattiness)))
    error_message = "default_chattiness must be 0-5 or one of silent, shy, quiet, normal, chatty, lively."
  }
}

variable "networks" {
  description = "IRC networks the relay connects to, keyed by network name; each carries servers and optional nick, realname, owner, ident, botlist, and disclosure overrides."
  type = map(object({
    servers = list(object({
      host        = string
      port        = optional(number)
      tls         = optional(bool)
      fingerprint = optional(string)
    }))
    nicks              = optional(list(string))
    realname           = optional(string)
    ident              = optional(bool, false)
    disclosure         = optional(string)
    disclosure_note    = optional(string)
    owner_masks        = optional(list(string))
    owner_accounts     = optional(list(string), [])
    sasl_username      = optional(string)
    sasl_password_env  = optional(string)
    botlist            = optional(bool, false)
    maintainer         = optional(string)
    description        = optional(string)
    botlist_commands   = optional(list(string))
    ignore_prefixes    = optional(list(string))
    default_chattiness = optional(string)
    link_titles        = optional(bool)
    calendars          = optional(list(string))
  }))

  validation {
    condition     = length(var.networks) > 0
    error_message = "networks must not be empty."
  }

  validation {
    condition     = alltrue([for name in keys(var.networks) : can(regex("^[a-z0-9-]+$", name))])
    error_message = "Each network name must be lowercase letters, digits and hyphens, because it is part of every stored key."
  }

  validation {
    condition     = alltrue([for net in values(var.networks) : length(net.servers) > 0])
    error_message = "Every network must name at least one server."
  }

  validation {
    condition     = alltrue(flatten([for net in values(var.networks) : [for server in net.servers : server.port == null || (server.port >= 1 && server.port <= 65535 && floor(server.port) == server.port)]]))
    error_message = "Server port must be an integer between 1 and 65535."
  }

  validation {
    condition     = alltrue(flatten([for net in values(var.networks) : [for server in net.servers : server.fingerprint == null || can(regex("^[0-9a-fA-F]{64}$", replace(server.fingerprint, ":", "")))]]))
    error_message = "fingerprint must be 64 hex characters (SHA-256 of the DER leaf certificate, optional colons)."
  }

  validation {
    condition     = alltrue([for net in values(var.networks) : length(net.nicks != null ? net.nicks : var.nicks) > 0])
    error_message = "Every network must name at least one nick (directly or via var.nicks)."
  }

  validation {
    condition     = alltrue([for net in values(var.networks) : net.realname != null ? trimspace(net.realname) != "" : trimspace(var.realname) != ""])
    error_message = "Every network must set a non-empty realname (directly or via var.realname)."
  }

  validation {
    condition     = alltrue([for net in values(var.networks) : length(net.owner_masks != null ? net.owner_masks : var.owner_masks) > 0 || length(net.owner_accounts) > 0])
    error_message = "Every network must name at least one owner mask or owner account."
  }

  validation {
    condition     = alltrue([for net in values(var.networks) : net.default_chattiness == null || contains(["0", "1", "2", "3", "4", "5", "silent", "shy", "quiet", "normal", "chatty", "lively"], lower(trimspace(net.default_chattiness)))])
    error_message = "Per-network default_chattiness must be 0-5 or one of silent, shy, quiet, normal, chatty, lively."
  }

  validation {
    condition     = alltrue([for net in values(var.networks) : net.sasl_password_env == null || (net.sasl_username != null && trimspace(net.sasl_username) != "" && can(regex("^[A-Z_][A-Z0-9_]*$", net.sasl_password_env)))])
    error_message = "sasl_password_env requires sasl_username and must be an uppercase environment variable name."
  }

  validation {
    condition     = alltrue([for net in values(var.networks) : net.disclosure == null || contains(["auto", "on"], net.disclosure)])
    error_message = "Per-network disclosure must be auto or on when set."
  }

  validation {
    condition     = alltrue([for net in values(var.networks) : !net.botlist || (net.maintainer != null && trimspace(net.maintainer) != "")])
    error_message = "Every network with botlist enabled must set a non-empty maintainer."
  }

  validation {
    condition     = alltrue([for net in values(var.networks) : net.ignore_prefixes == null || alltrue([for p in net.ignore_prefixes : trimspace(p) != ""])])
    error_message = "Every network ignore_prefixes entry must be a non-empty string."
  }

  validation {
    condition     = alltrue([for net in values(var.networks) : net.calendars == null || alltrue([for c in net.calendars : contains(["US", "CA", "GB", "AU", "INTL"], upper(trimspace(c)))])])
    error_message = "Every network calendars entry must be one of US, CA, GB, AU, or INTL."
  }
}

variable "ignore_prefixes" {
  description = "Literal command prefixes ignored by chat when unclaimed by any activity."
  type        = list(string)
  default     = ["!", "."]

  validation {
    condition     = alltrue([for p in var.ignore_prefixes : trimspace(p) != ""])
    error_message = "Every ignore_prefixes entry must be a non-empty string."
  }
}

variable "link_titles" {
  description = "Whether chat fetches titles for HTTPS links in lines it replies to."
  type        = bool
  default     = true
}

variable "calendars" {
  description = "Default cultural observance calendars across networks (US, CA, GB, AU, INTL)."
  type        = list(string)
  default     = []

  validation {
    condition     = alltrue([for c in var.calendars : contains(["US", "CA", "GB", "AU", "INTL"], upper(trimspace(c)))])
    error_message = "Every calendars entry must be one of US, CA, GB, AU, or INTL."
  }
}

variable "timezone" {
  description = "IANA timezone that the brain schedule and daily spend are kept in."
  type        = string
}

variable "disclosure" {
  description = "Default disclosure mode across networks: `auto` appends disclosure_note when a speaking route's model vendor requires disclosure, and `on` always appends it."
  type        = string

  validation {
    condition     = contains(["auto", "on"], var.disclosure)
    error_message = "disclosure must be auto or on."
  }
}

variable "disclosure_note" {
  description = "Default text appended to the realname in parentheses when disclosure applies."
  type        = string
}

variable "reflection" {
  description = "Nightly reflection schedule and lookback limits."
  type = object({
    enabled        = optional(bool, true)
    at             = optional(string, "04:30")
    lookback_hours = optional(number, 26)
    max_events     = optional(number, 1500)
  })
  default = {}

  validation {
    condition     = can(regex("^([01]\\d|2[0-3]):([0-5]\\d)$", var.reflection.at))
    error_message = "reflection.at must be HH:MM in 24-hour time."
  }

  validation {
    condition     = var.reflection.lookback_hours > 0
    error_message = "reflection.lookback_hours must be above 0."
  }

  validation {
    condition     = var.reflection.max_events > 0 && floor(var.reflection.max_events) == var.reflection.max_events
    error_message = "reflection.max_events must be a positive integer."
  }
}

variable "routes" {
  description = "Brain model routes by name; banter and guard (plus reflection when enabled) are required, west_marches opens the West Marches table, and prices default via genai-prices when omitted."
  type = map(object({
    model_id            = string
    speaks              = bool
    max_output_tokens   = number
    input_usd_per_mtok  = optional(number)
    output_usd_per_mtok = optional(number)
    max_context_tokens  = optional(number)
  }))

  validation {
    condition     = alltrue([for route in values(var.routes) : can(regex("^(?:(?:us|global|eu|apac)\\.)?[a-z0-9-]+\\.[^.]+$", route.model_id))])
    error_message = "each route model_id must be a model id or system inference profile id: [us.|global.|eu.|apac.]<vendor>.<model>."
  }

  validation {
    condition     = alltrue([for name in(var.reflection.enabled ? ["banter", "guard", "reflection"] : ["banter", "guard"]) : contains(keys(var.routes), name)])
    error_message = "routes must contain banter, guard, and reflection (when reflection.enabled is true)."
  }

  validation {
    condition     = alltrue([for route in values(var.routes) : (route.input_usd_per_mtok == null || route.input_usd_per_mtok > 0) && (route.output_usd_per_mtok == null || route.output_usd_per_mtok > 0)])
    error_message = "Route prices must be above 0 when set."
  }

  validation {
    condition     = alltrue([for route in values(var.routes) : route.max_context_tokens == null || (route.max_context_tokens > 0 && floor(route.max_context_tokens) == route.max_context_tokens)])
    error_message = "route.max_context_tokens must be a positive integer when set."
  }
}

variable "budget" {
  description = "Brain spend caps in USD and the hourly line limit; the soft alarm fires at usd_per_day * soft_ratio."
  type = object({
    usd_per_day    = number
    usd_per_month  = number
    soft_ratio     = number
    lines_per_hour = number
  })

  validation {
    condition     = var.budget.usd_per_day <= var.budget.usd_per_month
    error_message = "usd_per_day must not exceed usd_per_month."
  }

  validation {
    condition     = var.budget.soft_ratio > 0 && var.budget.soft_ratio < 1
    error_message = "soft_ratio must be between 0 and 1, exclusive."
  }

  validation {
    condition     = var.budget.lines_per_hour > 0
    error_message = "lines_per_hour must be above 0."
  }
}

variable "catchup" {
  description = "Half-lives for the catch-up remark score: age in hours and later lines in the room."
  type = object({
    age_half_life_hours = optional(number, 12)
    lines_half_life     = optional(number, 14)
  })
  default = {}

  validation {
    condition     = var.catchup.age_half_life_hours > 0
    error_message = "age_half_life_hours must be above 0."
  }

  validation {
    condition     = var.catchup.lines_half_life > 0
    error_message = "lines_half_life must be above 0."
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

variable "slap" {
  description = "Settings for the !slap activity: random classic trout probability and per-channel cooldown in seconds."
  type = object({
    trout_chance     = optional(number, 0.15)
    cooldown_seconds = optional(number, 15)
  })
  default = {}

  validation {
    condition     = var.slap.trout_chance >= 0 && var.slap.trout_chance <= 1
    error_message = "slap.trout_chance must be between 0 and 1, inclusive."
  }

  validation {
    condition     = var.slap.cooldown_seconds >= 0 && floor(var.slap.cooldown_seconds) == var.slap.cooldown_seconds
    error_message = "slap.cooldown_seconds must be a non-negative integer."
  }
}

variable "map" {
  description = "Settings for publishing the D&D hex map to S3 and CloudFront under /map/*."
  type = object({
    enabled       = optional(bool, false)
    style         = optional(string, "plain")
    image_model   = optional(string, "")
    usd_per_image = optional(number, 0.04)
  })
  default = {}

  validation {
    condition     = contains(["plain", "generated"], var.map.style)
    error_message = "map.style must be \"plain\" or \"generated\"."
  }

  validation {
    condition     = var.map.style != "generated" || length(trimspace(var.map.image_model)) > 0
    error_message = "map.image_model must be set when map.style is \"generated\"."
  }

  validation {
    condition     = var.map.usd_per_image > 0
    error_message = "map.usd_per_image must be positive."
  }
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

variable "review" {
  description = "Daily review job that measures the room, judges candidate slips and tunes chattiness; null creates nothing. The judge runs when routes has a review route."
  type = object({
    schedule            = optional(string, "cron(45 4 * * ? *)")
    checks_per_day      = optional(number, 3)
    trust               = optional(number, 0.9)
    max_calls           = optional(number, 30)
    requests_per_minute = optional(number, 10)
    chattiness_floor    = optional(string, "quiet")
    chattiness_ceiling  = optional(string, "lively")
  })
  default = null

  validation {
    condition     = var.review == null ? true : can(regex("^(cron|rate)\\(.+\\)$", var.review.schedule))
    error_message = "review.schedule must be an EventBridge Scheduler cron(...) or rate(...) expression, evaluated in the timezone variable's zone."
  }

  validation {
    condition     = var.review == null ? true : (var.review.checks_per_day >= 0 && floor(var.review.checks_per_day) == var.review.checks_per_day)
    error_message = "review.checks_per_day must be a non-negative integer."
  }

  validation {
    condition     = var.review == null ? true : (var.review.trust > 0 && var.review.trust <= 1)
    error_message = "review.trust must be above 0 and at most 1."
  }

  validation {
    condition     = var.review == null ? true : (var.review.max_calls > 0 && floor(var.review.max_calls) == var.review.max_calls && var.review.requests_per_minute > 0 && floor(var.review.requests_per_minute) == var.review.requests_per_minute)
    error_message = "review.max_calls and review.requests_per_minute must be positive integers."
  }

  validation {
    condition     = var.review == null ? true : alltrue([for level in [var.review.chattiness_floor, var.review.chattiness_ceiling] : contains(local.chattiness_names, lower(trimspace(level)))])
    error_message = "review.chattiness_floor and review.chattiness_ceiling must be one of silent, shy, quiet, normal, chatty, lively."
  }

  validation {
    condition     = var.review == null ? true : try(index(local.chattiness_names, lower(trimspace(var.review.chattiness_floor))) <= index(local.chattiness_names, lower(trimspace(var.review.chattiness_ceiling))), false)
    error_message = "review.chattiness_floor must not be above review.chattiness_ceiling."
  }
}
