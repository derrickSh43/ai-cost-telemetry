data "archive_file" "replay_lambda" {
  type        = "zip"
  source_dir  = "${path.module}/lambda_src/replay"
  output_path = "${path.module}/build/replay.zip"
}

resource "aws_lambda_function" "replay" {
  function_name = local.replay_function_name
  role          = aws_iam_role.replay_lambda.arn

  filename         = data.archive_file.replay_lambda.output_path
  source_code_hash = data.archive_file.replay_lambda.output_base64sha256

  handler = "index.handler"
  runtime = "python3.12"

  memory_size = 256
  timeout     = 300

  environment {
    variables = {
      FAILURE_BUCKET = aws_s3_bucket.raw_archive.bucket
      FAILURE_PREFIX = var.parser_failure_prefix
      PARSER_NAME    = aws_lambda_function.parser.function_name
    }
  }

  depends_on = [
    aws_cloudwatch_log_group.replay,
    aws_iam_role_policy.replay_lambda
  ]
}

