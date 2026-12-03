# Bedrock has no IPv6 endpoint and the instance has only IPv6 egress, so the
# brain's Converse calls go through this function. Not in a VPC: a VPC
# attachment would need NAT or an endpoint to reach Bedrock. No
# reserved_concurrent_executions: the account's unreserved concurrency is
# already at AWS's floor of 10.
data "archive_file" "converse" {
  type        = "zip"
  output_path = "${path.module}/converse.zip"

  source {
    content  = file("${path.module}/files/converse.py")
    filename = "bedrock_proxy.py"
  }
}

resource "aws_lambda_function" "this" {
  function_name    = "${local.name}-converse"
  role             = aws_iam_role.converse.arn
  runtime          = "python3.13"
  architectures    = ["arm64"]
  handler          = "bedrock_proxy.handler"
  filename         = data.archive_file.converse.output_path
  source_code_hash = data.archive_file.converse.output_base64sha256
  memory_size      = 128
  timeout          = 120

  depends_on = [aws_cloudwatch_log_group.converse]

  tags = {
    Name = "${local.name}-converse"
  }
}

resource "aws_cloudwatch_log_group" "converse" {
  name              = "/aws/lambda/${local.name}-converse"
  retention_in_days = 14

  tags = {
    Name = "${local.name}-converse"
  }
}
