resource "aws_glue_catalog_database" "cur" {
  name        = replace("${local.name_prefix}_cur", "-", "_")
  description = "Catalog database for Bedrock CUR 2.0 reconciliation"
}

resource "aws_athena_workgroup" "reconciliation" {
  name = replace("${local.name_prefix}-reconciliation", "-", "_")

  configuration {
    enforce_workgroup_configuration    = true
    publish_cloudwatch_metrics_enabled = true

    result_configuration {
      output_location = "s3://${aws_s3_bucket.cur_archive.bucket}/athena-results/"

      encryption_configuration {
        encryption_option = "SSE_KMS"
        kms_key_arn       = aws_kms_key.cur_archive.arn
      }
    }
  }
}

