resource "aws_s3_bucket" "cur_archive" {
  bucket        = local.cur_archive_bucket_name
  force_destroy = var.force_destroy_buckets

  tags = {
    Name = local.cur_archive_bucket_name
  }
}

resource "aws_s3_bucket_public_access_block" "cur_archive" {
  bucket = aws_s3_bucket.cur_archive.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "cur_archive" {
  bucket = aws_s3_bucket.cur_archive.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

resource "aws_s3_bucket_versioning" "cur_archive" {
  bucket = aws_s3_bucket.cur_archive.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "cur_archive" {
  bucket = aws_s3_bucket.cur_archive.id

  rule {
    apply_server_side_encryption_by_default {
      kms_master_key_id = aws_kms_key.cur_archive.arn
      sse_algorithm     = "aws:kms"
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "cur_archive" {
  bucket = aws_s3_bucket.cur_archive.id

  rule {
    id     = "expire-cur-archive"
    status = "Enabled"

    filter {}

    expiration {
      days = var.cur_archive_retention_days
    }

    noncurrent_version_expiration {
      noncurrent_days = 90
    }
  }
}

resource "aws_s3_bucket_policy" "cur_archive" {
  bucket = aws_s3_bucket.cur_archive.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid       = "DenyInsecureTransport"
        Effect    = "Deny"
        Principal = "*"
        Action    = "s3:*"
        Resource = [
          aws_s3_bucket.cur_archive.arn,
          "${aws_s3_bucket.cur_archive.arn}/*"
        ]
        Condition = {
          Bool = {
            "aws:SecureTransport" = "false"
          }
        }
      },
      {
        Sid    = "AllowBcmDataExportsDelivery"
        Effect = "Allow"
        Principal = {
          Service = "bcm-data-exports.amazonaws.com"
        }
        Action   = "s3:PutObject"
        Resource = "${aws_s3_bucket.cur_archive.arn}/cur/*"
        Condition = {
          StringEquals = {
            "aws:SourceAccount" = data.aws_caller_identity.current.account_id
          }
          ArnLike = {
            "aws:SourceArn" = "arn:${data.aws_partition.current.partition}:bcm-data-exports:${var.billing_region}:${data.aws_caller_identity.current.account_id}:export/*"
          }
        }
      }
    ]
  })
}

resource "aws_bcmdataexports_export" "cur_bedrock" {
  count    = var.enable_cur_export ? 1 : 0
  provider = aws.billing

  export {
    name        = "${local.name_prefix}-bedrock-cur"
    description = "CUR 2.0 export filtered to Amazon Bedrock line items for AI cost reconciliation"

    data_query {
      query_statement = var.cur_query_statement

      table_configurations = {
        COST_AND_USAGE_REPORT = {
          TIME_GRANULARITY                      = "HOURLY"
          INCLUDE_RESOURCES                     = "TRUE"
          INCLUDE_MANUAL_DISCOUNT_COMPATIBILITY = "FALSE"
          INCLUDE_SPLIT_COST_ALLOCATION_DATA    = "FALSE"
        }
      }
    }

    destination_configurations {
      s3_destination {
        s3_bucket = aws_s3_bucket.cur_archive.bucket
        s3_prefix = "cur"
        s3_region = var.aws_region

        s3_output_configurations {
          compression = "PARQUET"
          format      = "PARQUET"
          output_type = "CUSTOM"
          overwrite   = "OVERWRITE_REPORT"
        }
      }
    }

    refresh_cadence {
      frequency = "SYNCHRONOUS"
    }
  }

  depends_on = [
    aws_s3_bucket_policy.cur_archive
  ]
}

