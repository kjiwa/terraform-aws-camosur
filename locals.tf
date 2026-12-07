locals {
  name = var.name

  # Burstable micro types only: dnf runs out of memory on the 512 MiB nano
  # types. The ASG draws from every type in every zone, each type with its architecture's image.
  instance_types = {
    x86_64 = ["t3a.micro", "t3.micro"]
    arm64  = ["t4g.micro"]
  }
  architectures = toset(keys(local.instance_types))

  type_architectures = merge([
    for architecture, types in local.instance_types : {
      for type in types : type => architecture
    }
  ]...)

  # Literal, not read from the hook: user_data names it.
  lifecycle_hook_name = "launching"

  proxy_functions = merge(
    {
      converse = aws_lambda_function.this.function_name
      weather  = aws_lambda_function.weather.function_name
    },
    var.review != null ? { review = aws_lambda_function.review[0].function_name } : {},
  )

  proxy_failure_alarms = {
    for pair in setproduct(keys(local.proxy_functions), ["Errors", "Throttles"]) :
    "${pair[0]}-${lower(pair[1])}" => {
      function_name = local.proxy_functions[pair[0]]
      metric_name   = pair[1]
    }
  }

  # Shared by the ASG's refresh and the ami-updater's. The group holds one
  # instance and Litestream allows one writer, so a refresh stops the old
  # instance before it starts the new.
  refresh_preferences = {
    min_healthy_percentage = 0
    max_healthy_percentage = 100
    instance_warmup        = 30
  }

  # The brain's chattiness levels, quietest first.
  chattiness_names = ["silent", "shy", "quiet", "normal", "chatty", "lively"]

  # Vendors whose terms require disclosing that the speaker is an AI.
  disclosure_vendors = ["anthropic", "meta"]

  # A model id is [us.|global.|eu.|apac.]<vendor>.<model>; the prefix marks a
  # cross-region inference profile.
  model_parts = {
    for id in distinct(concat(
      [for route in var.routes : route.model_id],
      var.map.enabled && var.map.image_model != "" ? [var.map.image_model] : [],
    )) :
    id => regex("^(?:(?P<prefix>us|global|eu|apac)\\.)?(?P<vendor>[a-z0-9-]+\\.[^.]+)$", id)
  }
  model_vendors = { for id, parts in local.model_parts : id => split(".", parts.vendor)[0] }

  any_ident = anytrue([for net in values(var.networks) : net.ident])

  network_nicks = {
    for name, net in var.networks : name => (net.nicks != null ? net.nicks : var.nicks)
  }

  network_base_realnames = {
    for name, net in var.networks : name => (net.realname != null ? net.realname : var.realname)
  }

  network_owner_masks = {
    for name, net in var.networks : name => (net.owner_masks != null ? net.owner_masks : var.owner_masks)
  }

  network_servers = {
    for name, net in var.networks : name => [
      for server in net.servers : merge(
        { host = server.host },
        server.port != null ? { port = server.port } : {},
        server.tls != null ? { tls = server.tls } : {},
        server.fingerprint != null ? { fingerprint = lower(replace(server.fingerprint, ":", "")) } : {},
      )
    ]
  }

  network_realnames = {
    for name, net in var.networks : name => (
      coalesce(net.disclosure, var.disclosure) == "on" || anytrue([
        for route in values(var.routes) : route.speaks && contains(local.disclosure_vendors, local.model_vendors[route.model_id])
      ])
    ) ? "${local.network_base_realnames[name]} (${coalesce(net.disclosure_note, var.disclosure_note)})" : local.network_base_realnames[name]
  }

  relay_config = jsonencode({
    networks = {
      for name, net in var.networks : name => merge(
        {
          servers  = local.network_servers[name]
          nicks    = local.network_nicks[name]
          realname = local.network_realnames[name]
          family   = var.reverse_dns ? "inet" : "inet6"
          ident    = net.ident
        },
        net.botlist ? { botlist = true } : {},
        net.botlist ? { maintainer = net.maintainer } : {},
        net.botlist && net.description != null ? { description = net.description } : {},
        net.botlist && net.botlist_commands != null ? { botlist_commands = net.botlist_commands } : {},
        net.sasl_username != null ? { sasl_username = net.sasl_username } : {},
        net.sasl_password_env != null ? { sasl_password_env = net.sasl_password_env } : {},
      )
    }
    log_group = aws_cloudwatch_log_group.relay.name
  })

  brain_routes = {
    for name, route in var.routes : name => merge(
      {
        model_id          = route.model_id
        speaks            = route.speaks
        max_output_tokens = route.max_output_tokens
      },
      route.input_usd_per_mtok != null ? { input_usd_per_mtok = route.input_usd_per_mtok } : {},
      route.output_usd_per_mtok != null ? { output_usd_per_mtok = route.output_usd_per_mtok } : {},
      route.max_context_tokens != null ? { max_context_tokens = route.max_context_tokens } : {},
    )
  }

  brain_config = jsonencode(merge({
    timezone           = var.timezone
    owner_handle       = var.owner_handle
    ignore_prefixes    = var.ignore_prefixes
    default_chattiness = lower(trimspace(var.default_chattiness))
    link_titles        = var.link_titles
    calendars          = [for c in var.calendars : upper(trimspace(c))]
    networks = {
      for name, net in var.networks : name => merge(
        {
          nicks          = local.network_nicks[name]
          owner_masks    = local.network_owner_masks[name]
          owner_accounts = net.owner_accounts
        },
        net.ignore_prefixes != null ? { ignore_prefixes = net.ignore_prefixes } : {},
        net.default_chattiness != null ? { default_chattiness = lower(trimspace(net.default_chattiness)) } : {},
        net.link_titles != null ? { link_titles = net.link_titles } : {},
        net.calendars != null ? { calendars = [for c in net.calendars : upper(trimspace(c))] } : {},
      )
    }
    bedrock_region   = data.aws_region.current.region
    bedrock_function = aws_lambda_function.this.function_name
    weather_function = aws_lambda_function.weather.function_name
    log_group        = aws_cloudwatch_log_group.relay.name
    routes           = local.brain_routes
    budget           = var.budget
    catchup          = var.catchup
    slap             = var.slap
    reflection       = var.reflection
    status = {
      url       = "https://${var.domain_name}"
      parameter = local.status_key_parameter
      bucket    = aws_s3_bucket.this.id
    }
    }, length(aws_s3_bucket.map) > 0 ? {
    map = merge(
      {
        url    = "https://${var.domain_name}/map"
        style  = var.map.style
        bucket = aws_s3_bucket.map[0].id
        prefix = "map"
      },
      var.map.style == "generated" ? {
        image_model   = var.map.image_model
        usd_per_image = var.map.usd_per_image
      } : {},
    )
    } : {}, var.review != null ? {
    review = merge(local.review_settings, { bucket = aws_s3_bucket.data.id })
  } : {}))

  database_path = "/var/lib/camosur/camosur.db"

  relay_env = templatefile("${path.module}/files/relay.env.tftpl", {
    region = data.aws_region.current.region
    bucket = aws_s3_bucket.this.id
  })

  relay_unit      = templatefile("${path.module}/files/camosur.service.tftpl", { side = "relay", ident = local.any_ident, db_path = local.database_path })
  brain_unit      = templatefile("${path.module}/files/camosur.service.tftpl", { side = "brain", ident = false, db_path = local.database_path })
  restore_unit    = templatefile("${path.module}/files/camosur-restore.service.tftpl", { db_path = local.database_path })
  litestream_unit = file("${path.module}/files/litestream.service")

  litestream_config = templatefile("${path.module}/files/litestream.yml.tftpl", {
    db_path = local.database_path
    bucket  = aws_s3_bucket.data.id
    region  = data.aws_region.current.region
  })

  # Invoking a cross-region profile needs the profile ARN and the foundation
  # model in every region it routes to, the latter only through that profile.
  bedrock_profile_arns = {
    for id, parts in local.model_parts : id => "arn:${data.aws_partition.current.partition}:bedrock:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:inference-profile/${id}"
    if parts.prefix != null
  }
  bedrock_profiled_model_arns = {
    for id, parts in local.model_parts : id => "arn:${data.aws_partition.current.partition}:bedrock:*::foundation-model/${parts.vendor}"
    if parts.prefix != null
  }
  bedrock_direct_model_arns = {
    for id, parts in local.model_parts : id => "arn:${data.aws_partition.current.partition}:bedrock:${data.aws_region.current.region}::foundation-model/${parts.vendor}"
    if parts.prefix == null
  }

  # camosur loads a full camosur.toml, so the judge's config carries every route
  # and a network stub; only the review route and the [review] table are used.
  review_model_id = try(var.routes["review"].model_id, null)

  # try, not a conditional: `? {} : {...}` would unify the numbers to strings.
  review_settings = try({
    checks_per_day      = var.review.checks_per_day
    trust               = var.review.trust
    max_calls           = var.review.max_calls
    requests_per_minute = var.review.requests_per_minute
    chattiness_floor    = lower(trimspace(var.review.chattiness_floor))
    chattiness_ceiling  = lower(trimspace(var.review.chattiness_ceiling))
  }, {})

  review_config = templatefile("${path.module}/files/review.toml.tftpl", {
    timezone           = var.timezone
    region             = data.aws_region.current.region
    networks           = { for name, net in var.networks : name => [for server in net.servers : server.host] }
    routes             = local.brain_routes
    reflection_enabled = var.reflection.enabled
    review             = local.review_settings
  })

  eip_allocation_id = var.reverse_dns ? aws_eip.this[0].id : ""
}
