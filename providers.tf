provider "aws" {
  region = var.aws_region

  default_tags {
    tags = local.common_tags
  }
}

provider "aws" {
  alias  = "billing"
  region = var.billing_region

  default_tags {
    tags = local.common_tags
  }
}

