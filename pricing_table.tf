resource "aws_s3_object" "model_pricing_seed" {
  bucket = aws_s3_bucket.raw_archive.id
  key    = "pricing/model_pricing_seed.json"
  source = "${path.module}/${var.model_pricing_seed_file}"
  etag   = filemd5("${path.module}/${var.model_pricing_seed_file}")

  content_type = "application/json"
}

