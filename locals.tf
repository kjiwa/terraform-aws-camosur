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
    var.review_schedule != null ? { review = aws_lambda_function.review[0].function_name } : {},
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

  # The keys of camosur.json that only the deployment knows.
  module_keys = ["aws", "db", "family", "out", "pages", "persona"]

  camosur_config = jsonencode(merge({ timezone = local.timezone }, var.config, {
    out    = "s3://${aws_s3_bucket.data.id}"
    family = var.reverse_dns ? "inet" : "inet6"
    pages = {
      url = "https://${var.domain_name}"
      key = "ssm:${local.status_key_parameter}"
    }
    aws = {
      region            = data.aws_region.current.region
      converse_function = aws_lambda_function.this.function_name
      weather_function  = aws_lambda_function.weather.function_name
      log_group         = aws_cloudwatch_log_group.relay.name
    }
  }))

  # camosur's budget defaults, for the alarms when config omits them. The
  # timezone is always written: camosur would detect the review Lambda's
  # TZ=:UTC and reject it.
  timezone    = try(var.config.timezone, "UTC")
  usd_per_day = try(var.config.budget.usd_per_day, 1)
  soft_ratio  = try(var.config.budget.soft_ratio, 0.8)

  any_ident = anytrue([for net in values(var.config.networks) : try(net.ident, false)])

  # A route is a model string or a table naming one; a Bedrock id is
  # [bedrock:][us.|global.|eu.|apac.]<vendor>.<model>, the region prefix marking
  # a cross-region inference profile.
  model_parts = {
    for id in distinct([for route in values(var.config.routes) : trimprefix(try(route.model, route), "bedrock:")]) :
    id => regex("^(?:(?P<prefix>us|global|eu|apac)\\.)?(?P<vendor>[a-z0-9-]+\\.[^.]+)$", id)
  }

  database_path = "/var/lib/camosur/camosur.db"

  # Per SASL network, the variable camosur reads its password from and the
  # parameter the operator stores it in. Never a variable: the password stays
  # out of state and user data. coalesce fails on null and on "", as camosur
  # reads both as unset.
  sasl_parameters = {
    for name, net in var.config.networks : name => {
      variable  = try(coalesce(net.sasl_password_env), "CAMOSUR_SASL_PASSWORD_${upper(replace(name, "-", "_"))}")
      parameter = "/${local.name}/sasl/${name}"
    }
    if try(coalesce(net.sasl_username), "") != ""
  }
  sasl_parameter_arns = [
    for sasl in values(local.sasl_parameters) :
    "arn:${data.aws_partition.current.partition}:ssm:${data.aws_region.current.region}:${data.aws_caller_identity.current.account_id}:parameter${sasl.parameter}"
  ]

  relay_env = templatefile("${path.module}/files/relay.env.tftpl", {
    region          = data.aws_region.current.region
    bucket          = aws_s3_bucket.this.id
    namespace       = local.name
    log_group       = aws_cloudwatch_log_group.relay.name
    sasl_parameters = join(" ", [for sasl in values(local.sasl_parameters) : "${sasl.variable}=${sasl.parameter}"])
  })

  relay_wrapper   = length(local.sasl_parameters) > 0 ? "/usr/local/bin/relay-secrets " : ""
  relay_unit      = templatefile("${path.module}/files/camosur.service.tftpl", { side = "relay", ident = local.any_ident, db_path = local.database_path, wrapper = local.relay_wrapper })
  brain_unit      = templatefile("${path.module}/files/camosur.service.tftpl", { side = "brain", ident = false, db_path = local.database_path, wrapper = "" })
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

  eip_allocation_id = var.reverse_dns ? aws_eip.this[0].id : ""

  user_data = join("", [templatefile("${path.module}/files/user_data.sh.tftpl", {
    region              = data.aws_region.current.region
    bucket              = aws_s3_bucket.this.id
    namespace           = local.name
    asg_name            = "${local.name}-relay"
    lifecycle_hook_name = local.lifecycle_hook_name
    relay_env           = base64encode(local.relay_env)
    sync_script         = base64encode(file("${path.module}/files/relay-sync.sh"))
    eip_allocation_id   = local.eip_allocation_id
    relay_unit          = base64encode(local.relay_unit)
    brain_unit          = base64encode(local.brain_unit)
    restore_unit        = base64encode(local.restore_unit)
    litestream_unit     = base64encode(local.litestream_unit)
    litestream_config   = base64encode(local.litestream_config)
    sync_unit           = base64encode(file("${path.module}/files/relay-sync.service"))
    sync_timer          = base64encode(file("${path.module}/files/relay-sync.timer"))
    secrets_script      = base64encode(file("${path.module}/files/relay-secrets.sh"))
    journal_script      = base64encode(file("${path.module}/files/journal-ship.sh"))
    journal_unit        = base64encode(file("${path.module}/files/journal-ship.service"))
    journal_timer       = base64encode(file("${path.module}/files/journal-ship.timer"))
  }), file("${path.module}/files/boot.sh")])
}
