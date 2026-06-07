data "archive_file" "db_bootstrap_lambda" {
  type        = "zip"
  source_dir  = "${path.module}/lambda_src/db_bootstrap"
  output_path = "${path.module}/build/db_bootstrap.zip"
}

resource "aws_lambda_function" "db_bootstrap" {
  function_name = local.db_bootstrap_function_name
  role          = aws_iam_role.db_bootstrap_lambda.arn

  filename         = data.archive_file.db_bootstrap_lambda.output_path
  source_code_hash = data.archive_file.db_bootstrap_lambda.output_base64sha256

  handler = "index.handler"
  runtime = "python3.12"

  memory_size = 256
  timeout     = 300

  environment {
    variables = {
      DB_CLUSTER_ARN   = aws_rds_cluster.ledger.arn
      DB_NAME          = var.ledger_database_name
      DB_SECRET_ARN    = aws_rds_cluster.ledger.master_user_secret[0].secret_arn
      PRICING_BUCKET   = aws_s3_bucket.raw_archive.bucket
      PRICING_KEY      = aws_s3_object.model_pricing_seed.key
      SERVICE_PROVIDER = "aws_bedrock"
    }
  }

  depends_on = [
    aws_cloudwatch_log_group.db_bootstrap,
    aws_iam_role_policy.db_bootstrap_lambda
  ]
}

