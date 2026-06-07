resource "aws_iam_role" "parser_lambda" {
  name = "${local.name_prefix}-parser-lambda"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Service = "lambda.amazonaws.com"
        }
        Action = "sts:AssumeRole"
      }
    ]
  })
}

resource "aws_iam_role_policy" "parser_lambda" {
  name = "${local.name_prefix}-parser-lambda"
  role = aws_iam_role.parser_lambda.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "WriteOwnLogs"
        Effect = "Allow"
        Action = [
          "logs:CreateLogStream",
          "logs:PutLogEvents"
        ]
        Resource = "${aws_cloudwatch_log_group.parser.arn}:*"
      },
      {
        Sid    = "PublishCostMetricsOnly"
        Effect = "Allow"
        Action = [
          "cloudwatch:PutMetricData"
        ]
        Resource = "*"
        Condition = {
          StringEquals = {
            "cloudwatch:namespace" = var.metric_namespace
          }
        }
      },
      {
        Sid    = "WriteLedgerUsingDataApi"
        Effect = "Allow"
        Action = [
          "rds-data:ExecuteStatement"
        ]
        Resource = aws_rds_cluster.ledger.arn
      },
      {
        Sid    = "ReadLedgerSecret"
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue"
        ]
        Resource = aws_rds_cluster.ledger.master_user_secret[0].secret_arn
      },
      {
        Sid    = "UseRequiredKmsKeys"
        Effect = "Allow"
        Action = [
          "kms:Decrypt",
          "kms:DescribeKey",
          "kms:Encrypt",
          "kms:GenerateDataKey*"
        ]
        Resource = [
          aws_kms_key.rds.arn,
          aws_kms_key.raw_archive.arn
        ]
      },
      {
        Sid    = "WriteNormalizedAndFailureEvents"
        Effect = "Allow"
        Action = [
          "s3:PutObject"
        ]
        Resource = [
          "${aws_s3_bucket.raw_archive.arn}/${var.normalized_event_prefix}/*",
          "${aws_s3_bucket.raw_archive.arn}/${var.parser_failure_prefix}/*"
        ]
      }
    ]
  })
}

resource "aws_iam_role" "burn_rate_lambda" {
  name = "${local.name_prefix}-burn-rate-lambda"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Service = "lambda.amazonaws.com"
        }
        Action = "sts:AssumeRole"
      }
    ]
  })
}

resource "aws_iam_role_policy" "burn_rate_lambda" {
  name = "${local.name_prefix}-burn-rate-lambda"
  role = aws_iam_role.burn_rate_lambda.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "WriteOwnLogs"
        Effect = "Allow"
        Action = [
          "logs:CreateLogStream",
          "logs:PutLogEvents"
        ]
        Resource = "${aws_cloudwatch_log_group.burn_rate.arn}:*"
      },
      {
        Sid    = "ReadAndPublishCostMetrics"
        Effect = "Allow"
        Action = [
          "cloudwatch:GetMetricData",
          "cloudwatch:ListMetrics",
          "cloudwatch:PutMetricData"
        ]
        Resource = "*"
      }
    ]
  })
}

resource "aws_iam_role" "db_bootstrap_lambda" {
  name = "${local.name_prefix}-db-bootstrap-lambda"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Service = "lambda.amazonaws.com"
        }
        Action = "sts:AssumeRole"
      }
    ]
  })
}

resource "aws_iam_role_policy" "db_bootstrap_lambda" {
  name = "${local.name_prefix}-db-bootstrap-lambda"
  role = aws_iam_role.db_bootstrap_lambda.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "WriteOwnLogs"
        Effect = "Allow"
        Action = [
          "logs:CreateLogStream",
          "logs:PutLogEvents"
        ]
        Resource = "${aws_cloudwatch_log_group.db_bootstrap.arn}:*"
      },
      {
        Sid    = "UseLedgerDataApi"
        Effect = "Allow"
        Action = [
          "rds-data:ExecuteStatement"
        ]
        Resource = aws_rds_cluster.ledger.arn
      },
      {
        Sid    = "ReadLedgerSecret"
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue"
        ]
        Resource = aws_rds_cluster.ledger.master_user_secret[0].secret_arn
      },
      {
        Sid    = "ReadPricingSeed"
        Effect = "Allow"
        Action = [
          "s3:GetObject"
        ]
        Resource = aws_s3_object.model_pricing_seed.arn
      },
      {
        Sid    = "UseRequiredKmsKeys"
        Effect = "Allow"
        Action = [
          "kms:Decrypt",
          "kms:DescribeKey"
        ]
        Resource = [
          aws_kms_key.rds.arn,
          aws_kms_key.raw_archive.arn
        ]
      }
    ]
  })
}

resource "aws_iam_role" "pricing_sync_lambda" {
  name = "${local.name_prefix}-pricing-sync-lambda"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Service = "lambda.amazonaws.com"
        }
        Action = "sts:AssumeRole"
      }
    ]
  })
}

resource "aws_iam_role_policy" "pricing_sync_lambda" {
  name = "${local.name_prefix}-pricing-sync-lambda"
  role = aws_iam_role.pricing_sync_lambda.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "WriteOwnLogs"
        Effect = "Allow"
        Action = [
          "logs:CreateLogStream",
          "logs:PutLogEvents"
        ]
        Resource = "${aws_cloudwatch_log_group.pricing_sync.arn}:*"
      },
      {
        Sid    = "ReadAwsPricingAndBedrockModels"
        Effect = "Allow"
        Action = [
          "pricing:DescribeServices",
          "pricing:GetAttributeValues",
          "pricing:GetProducts",
          "pricing:GetPriceListFileUrl",
          "pricing:ListPriceLists",
          "bedrock:ListFoundationModels"
        ]
        Resource = "*"
      },
      {
        Sid    = "PublishPricingSyncMetrics"
        Effect = "Allow"
        Action = [
          "cloudwatch:PutMetricData"
        ]
        Resource = "*"
        Condition = {
          StringEquals = {
            "cloudwatch:namespace" = var.metric_namespace
          }
        }
      },
      {
        Sid    = "UseLedgerDataApi"
        Effect = "Allow"
        Action = [
          "rds-data:ExecuteStatement"
        ]
        Resource = aws_rds_cluster.ledger.arn
      },
      {
        Sid    = "ReadLedgerSecret"
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue"
        ]
        Resource = aws_rds_cluster.ledger.master_user_secret[0].secret_arn
      },
      {
        Sid    = "UseRequiredKmsKeys"
        Effect = "Allow"
        Action = [
          "kms:Decrypt",
          "kms:DescribeKey",
          "kms:Encrypt",
          "kms:GenerateDataKey*"
        ]
        Resource = [
          aws_kms_key.rds.arn,
          aws_kms_key.raw_archive.arn
        ]
      },
      {
        Sid    = "WritePricingSyncSnapshots"
        Effect = "Allow"
        Action = [
          "s3:PutObject"
        ]
        Resource = "${aws_s3_bucket.raw_archive.arn}/${var.pricing_sync_prefix}/*"
      }
    ]
  })
}

resource "aws_iam_role" "replay_lambda" {
  name = "${local.name_prefix}-replay-lambda"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Service = "lambda.amazonaws.com"
        }
        Action = "sts:AssumeRole"
      }
    ]
  })
}

resource "aws_iam_role_policy" "replay_lambda" {
  name = "${local.name_prefix}-replay-lambda"
  role = aws_iam_role.replay_lambda.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "WriteOwnLogs"
        Effect = "Allow"
        Action = [
          "logs:CreateLogStream",
          "logs:PutLogEvents"
        ]
        Resource = "${aws_cloudwatch_log_group.replay.arn}:*"
      },
      {
        Sid    = "ReadParserFailures"
        Effect = "Allow"
        Action = [
          "s3:ListBucket"
        ]
        Resource = aws_s3_bucket.raw_archive.arn
        Condition = {
          StringLike = {
            "s3:prefix" = [
              var.parser_failure_prefix,
              "${var.parser_failure_prefix}/*"
            ]
          }
        }
      },
      {
        Sid    = "ReadParserFailureObjects"
        Effect = "Allow"
        Action = [
          "s3:GetObject"
        ]
        Resource = "${aws_s3_bucket.raw_archive.arn}/${var.parser_failure_prefix}/*"
      },
      {
        Sid    = "InvokeParser"
        Effect = "Allow"
        Action = [
          "lambda:InvokeFunction"
        ]
        Resource = aws_lambda_function.parser.arn
      },
      {
        Sid    = "UseRawArchiveKey"
        Effect = "Allow"
        Action = [
          "kms:Decrypt",
          "kms:DescribeKey"
        ]
        Resource = aws_kms_key.raw_archive.arn
      }
    ]
  })
}

resource "aws_iam_role" "reconciliation_lambda" {
  count = var.enable_cur_reconciliation ? 1 : 0
  name  = "${local.name_prefix}-reconciliation-lambda"

  assume_role_policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Effect = "Allow"
        Principal = {
          Service = "lambda.amazonaws.com"
        }
        Action = "sts:AssumeRole"
      }
    ]
  })
}

resource "aws_iam_role_policy" "reconciliation_lambda" {
  count = var.enable_cur_reconciliation ? 1 : 0
  name  = "${local.name_prefix}-reconciliation-lambda"
  role  = aws_iam_role.reconciliation_lambda[0].id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "WriteOwnLogs"
        Effect = "Allow"
        Action = [
          "logs:CreateLogStream",
          "logs:PutLogEvents"
        ]
        Resource = "${aws_cloudwatch_log_group.reconciliation.arn}:*"
      },
      {
        Sid    = "QueryAthena"
        Effect = "Allow"
        Action = [
          "athena:GetQueryExecution",
          "athena:GetQueryResults",
          "athena:StartQueryExecution"
        ]
        Resource = [
          aws_athena_workgroup.reconciliation.arn
        ]
      },
      {
        Sid    = "ReadGlueCatalog"
        Effect = "Allow"
        Action = [
          "glue:GetDatabase",
          "glue:GetDatabases",
          "glue:GetTable",
          "glue:GetTables",
          "glue:GetPartition",
          "glue:GetPartitions"
        ]
        Resource = "*"
      },
      {
        Sid    = "UseLedgerDataApi"
        Effect = "Allow"
        Action = [
          "rds-data:BeginTransaction",
          "rds-data:CommitTransaction",
          "rds-data:ExecuteStatement",
          "rds-data:RollbackTransaction"
        ]
        Resource = aws_rds_cluster.ledger.arn
      },
      {
        Sid    = "ReadLedgerSecret"
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue"
        ]
        Resource = aws_rds_cluster.ledger.master_user_secret[0].secret_arn
      },
      {
        Sid    = "ReadCurAndWriteAthenaResults"
        Effect = "Allow"
        Action = [
          "s3:GetBucketLocation",
          "s3:GetObject",
          "s3:ListBucket",
          "s3:PutObject"
        ]
        Resource = [
          aws_s3_bucket.cur_archive.arn,
          "${aws_s3_bucket.cur_archive.arn}/*"
        ]
      },
      {
        Sid    = "UseRequiredKmsKeys"
        Effect = "Allow"
        Action = [
          "kms:Decrypt",
          "kms:DescribeKey",
          "kms:Encrypt",
          "kms:GenerateDataKey*"
        ]
        Resource = [
          aws_kms_key.rds.arn,
          aws_kms_key.cur_archive.arn
        ]
      }
    ]
  })
}
