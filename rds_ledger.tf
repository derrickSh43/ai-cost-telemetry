resource "aws_rds_cluster" "ledger" {
  cluster_identifier = local.db_cluster_identifier

  engine         = "aurora-postgresql"
  engine_version = var.aurora_postgresql_engine_version
  engine_mode    = "provisioned"

  database_name   = var.ledger_database_name
  master_username = var.ledger_master_username

  manage_master_user_password   = true
  master_user_secret_kms_key_id = aws_kms_key.rds.arn

  db_subnet_group_name   = aws_db_subnet_group.ledger.name
  vpc_security_group_ids = [aws_security_group.rds_ledger.id]

  storage_encrypted = true
  kms_key_id        = aws_kms_key.rds.arn

  backup_retention_period = var.rds_backup_retention_days
  deletion_protection     = var.enable_deletion_protection
  skip_final_snapshot     = var.skip_final_snapshot
  final_snapshot_identifier = var.skip_final_snapshot ? null : substr(
    "${local.db_cluster_identifier}-final-${formatdate("YYYYMMDDhhmmss", timestamp())}",
    0,
    63
  )

  enable_http_endpoint = true

  serverlessv2_scaling_configuration {
    min_capacity = var.serverless_min_capacity
    max_capacity = var.serverless_max_capacity
  }

  lifecycle {
    ignore_changes = [final_snapshot_identifier]
  }
}

resource "aws_rds_cluster_instance" "ledger" {
  identifier         = "${local.db_cluster_identifier}-1"
  cluster_identifier = aws_rds_cluster.ledger.id

  engine         = aws_rds_cluster.ledger.engine
  engine_version = aws_rds_cluster.ledger.engine_version
  instance_class = "db.serverless"

  publicly_accessible = false
}

