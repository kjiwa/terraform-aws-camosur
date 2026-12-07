data "aws_cloudfront_cache_policy" "caching_disabled" {
  name = "Managed-CachingDisabled"
}

data "aws_cloudfront_cache_policy" "caching_optimized" {
  name = "Managed-CachingOptimized"
}

locals {
  shell_origin = one([for origin in module.status.origins : origin if !origin.custom_origin])

  signin_script = replace(file("${path.module}/files/signin.js"), "__TOKEN_KEY__", local.status_token_key)
  signin_html   = replace(file("${path.module}/files/signin.html"), "<script></script>", "<script>${local.signin_script}</script>")

  # The inline script is allowed by hash and nothing else loads.
  signin_csp = "default-src 'none'; script-src 'sha256-${base64sha256(local.signin_script)}'"
}

# The default behavior answers every request itself, so nothing outside the
# status behaviors ever reaches an origin: the apex redirects to the page,
# /signin stores the token the status command hands out, and any other path is
# a 404.
resource "aws_cloudfront_function" "edge" {
  name    = "${local.name}-edge"
  runtime = "cloudfront-js-2.0"
  comment = "Apex redirect, sign-in page and 404 for everything else"
  publish = true
  code = templatefile("${path.module}/files/edge.js.tftpl", {
    signin_html = local.signin_html
    signin_csp  = local.signin_csp
  })
}

# override = false lets an origin CSP (e.g. /signin's stricter hash-only policy)
# win. 'unsafe-inline' is required by the remote status module's singlefile
# status.html bundle while still blocking external scripts, eval, and objects.
# HSTS omits includeSubdomains and preload: they bind every subdomain of the
# apex.
resource "aws_cloudfront_response_headers_policy" "this" {
  name    = "${local.name}-security-headers"
  comment = "HSTS, nosniff, referrer policy and CSP for ${var.domain_name}."

  security_headers_config {
    strict_transport_security {
      access_control_max_age_sec = 31536000
      include_subdomains         = false
      preload                    = false
      override                   = true
    }

    content_type_options {
      override = true
    }

    referrer_policy {
      referrer_policy = "strict-origin-when-cross-origin"
      override        = true
    }

    frame_options {
      frame_option = "SAMEORIGIN"
      override     = false
    }

    content_security_policy {
      content_security_policy = "default-src 'self'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; img-src 'self' data:; connect-src 'self'; object-src 'none'; base-uri 'self'; frame-ancestors 'self'"
      override                = false
    }
  }
}

resource "aws_cloudfront_origin_access_control" "map" {
  name                              = "${local.name}-map"
  origin_access_control_origin_type = "s3"
  signing_behavior                  = "always"
  signing_protocol                  = "sigv4"
}

moved {
  from = aws_cloudfront_origin_access_control.map[0]
  to   = aws_cloudfront_origin_access_control.map
}

resource "aws_cloudfront_distribution" "this" {
  enabled         = true
  is_ipv6_enabled = true
  http_version    = "http2and3"
  price_class     = "PriceClass_100"
  comment         = "${local.name} status page (${var.domain_name})"

  aliases = [var.domain_name]

  dynamic "origin" {
    for_each = module.status.origins
    content {
      origin_id                = origin.value.origin_id
      domain_name              = origin.value.domain_name
      origin_access_control_id = origin.value.origin_access_control_id

      dynamic "custom_origin_config" {
        for_each = origin.value.custom_origin ? [1] : []
        content {
          http_port                = 80
          https_port               = 443
          origin_protocol_policy   = "https-only"
          origin_ssl_protocols     = ["TLSv1.2"]
          origin_keepalive_timeout = 5
          origin_read_timeout      = 30
        }
      }
    }
  }

  origin {
    origin_id                = "map-s3"
    domain_name              = aws_s3_bucket.data.bucket_regional_domain_name
    origin_access_control_id = aws_cloudfront_origin_access_control.map.id
  }

  dynamic "origin" {
    for_each = var.review_schedule == null ? [] : [1]
    content {
      origin_id                = "review-page"
      domain_name              = trimsuffix(trimprefix(aws_lambda_function_url.review_page[0].function_url, "https://"), "/")
      origin_access_control_id = aws_cloudfront_origin_access_control.review_page[0].id

      custom_origin_config {
        http_port                = 80
        https_port               = 443
        origin_protocol_policy   = "https-only"
        origin_ssl_protocols     = ["TLSv1.2"]
        origin_keepalive_timeout = 5
        origin_read_timeout      = 30
      }
    }
  }

  default_cache_behavior {
    target_origin_id       = local.shell_origin.origin_id
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD"]
    cached_methods         = ["GET", "HEAD"]
    compress               = true
    cache_policy_id        = data.aws_cloudfront_cache_policy.caching_disabled.id

    response_headers_policy_id = aws_cloudfront_response_headers_policy.this.id

    function_association {
      event_type   = "viewer-request"
      function_arn = aws_cloudfront_function.edge.arn
    }
  }

  dynamic "ordered_cache_behavior" {
    for_each = module.status.behaviors
    content {
      path_pattern             = ordered_cache_behavior.value.path_pattern
      target_origin_id         = ordered_cache_behavior.value.origin_id
      viewer_protocol_policy   = "redirect-to-https"
      allowed_methods          = ["GET", "HEAD", "OPTIONS"]
      cached_methods           = ["GET", "HEAD"]
      compress                 = true
      cache_policy_id          = ordered_cache_behavior.value.cache_policy_id
      origin_request_policy_id = ordered_cache_behavior.value.origin_request_policy_id

      response_headers_policy_id = aws_cloudfront_response_headers_policy.this.id

      dynamic "function_association" {
        for_each = ordered_cache_behavior.value.rewrite ? [ordered_cache_behavior.value.function_arn] : []
        content {
          event_type   = "viewer-request"
          function_arn = function_association.value
        }
      }
    }
  }

  ordered_cache_behavior {
    path_pattern               = "/map/*"
    target_origin_id           = "map-s3"
    viewer_protocol_policy     = "redirect-to-https"
    allowed_methods            = ["GET", "HEAD"]
    cached_methods             = ["GET", "HEAD"]
    compress                   = true
    cache_policy_id            = data.aws_cloudfront_cache_policy.caching_optimized.id
    response_headers_policy_id = aws_cloudfront_response_headers_policy.this.id
  }

  dynamic "ordered_cache_behavior" {
    for_each = var.review_schedule == null ? [] : [1]
    content {
      path_pattern           = "/review/*"
      target_origin_id       = "review-page"
      viewer_protocol_policy = "redirect-to-https"
      # The answer is a POST; CloudFront's only method set that includes POST is all seven.
      allowed_methods            = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
      cached_methods             = ["GET", "HEAD"]
      compress                   = true
      cache_policy_id            = data.aws_cloudfront_cache_policy.caching_disabled.id
      origin_request_policy_id   = aws_cloudfront_origin_request_policy.review_page[0].id
      response_headers_policy_id = aws_cloudfront_response_headers_policy.review_page[0].id
    }
  }

  viewer_certificate {
    acm_certificate_arn      = aws_acm_certificate_validation.this.certificate_arn
    ssl_support_method       = "sni-only"
    minimum_protocol_version = "TLSv1.2_2021"
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  tags = {
    Name = local.name
  }
}
