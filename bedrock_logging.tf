resource "aws_bedrock_model_invocation_logging_configuration" "this" {
  count = var.enable_bedrock_logging ? 1 : 0

  logging_config {
    cloudwatch_config {
      log_group_name = aws_cloudwatch_log_group.bedrock_invocations.name
      role_arn       = aws_iam_role.bedrock_logging.arn

      large_data_delivery_s3_config {
        bucket_name = aws_s3_bucket.raw_archive.bucket
        key_prefix  = "${var.bedrock_raw_log_prefix}/large"
      }
    }

    s3_config {
      bucket_name = aws_s3_bucket.raw_archive.bucket
      key_prefix  = var.bedrock_raw_log_prefix
    }

    embedding_data_delivery_enabled = var.bedrock_embedding_data_delivery_enabled
    image_data_delivery_enabled     = var.bedrock_image_data_delivery_enabled
    text_data_delivery_enabled      = var.bedrock_text_data_delivery_enabled
    video_data_delivery_enabled     = var.bedrock_video_data_delivery_enabled
  }

  depends_on = [
    aws_iam_role_policy.bedrock_logging,
    aws_s3_bucket_policy.raw_archive
  ]
}

