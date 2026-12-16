# A small, self-contained stack in the style of the lab: network, encryption, Aurora PostgreSQL,
# DynamoDB, S3, a write-only secret and a log group. It runs against AWS Emulator only:
# `source ./env.sh` first, which sets the endpoint, the emulator's credentials and its CA.

terraform {
  required_version = ">= 1.11" # write-only arguments (secret_string_wo)
  required_providers {
    aws    = { source = "hashicorp/aws", version = "~> 6.73" }
    random = { source = "hashicorp/random", version = "~> 3.7" }
  }
}

variable "name" {
  type    = string
  default = "try"
}

variable "vpc_cidr" {
  description = "Changing this replaces the VPC and everything in it: the policy gate refuses that."
  type        = string
  default     = "10.30.0.0/16"
}

variable "log_retention_days" {
  type    = number
  default = 30
}

provider "aws" {
  region            = "us-west-2"
  s3_use_path_style = true
  default_tags { tags = { ManagedBy = "terraform", Project = var.name } }
}

# Buckets only. Provider >= 6.23 reads bucket tags through S3 Control, whose account-ID host
# prefix cannot reach a local endpoint (aws/aws-emulator#56). Without an account ID the provider
# falls back to GetBucketTagging; both flags are needed to keep it from looking one up.
provider "aws" {
  alias                       = "s3_local"
  region                      = "us-west-2"
  s3_use_path_style           = true
  skip_requesting_account_id  = true
  skip_credentials_validation = true
  default_tags { tags = { ManagedBy = "terraform", Project = var.name } }
}

data "aws_availability_zones" "here" {}

# --- Network -------------------------------------------------------------------------------
resource "aws_vpc" "main" {
  cidr_block           = var.vpc_cidr
  enable_dns_hostnames = true
  tags                 = { Name = "${var.name}-vpc" }
}

resource "aws_subnet" "private" {
  count             = 2
  vpc_id            = aws_vpc.main.id
  cidr_block        = cidrsubnet(var.vpc_cidr, 8, count.index)
  availability_zone = data.aws_availability_zones.here.names[count.index]
  tags              = { Name = "${var.name}-private-${count.index}" }
}

# --- Encryption ----------------------------------------------------------------------------
resource "aws_kms_key" "data" {
  description         = "${var.name} data key"
  enable_key_rotation = true
}

# --- Aurora PostgreSQL (RDS generates the master password and keeps it in Secrets Manager) --
resource "aws_db_subnet_group" "db" {
  name       = "${var.name}-db"
  subnet_ids = aws_subnet.private[*].id
}

resource "aws_security_group" "db" {
  name        = "${var.name}-db"
  description = "Postgres from inside the VPC only"
  vpc_id      = aws_vpc.main.id
}

resource "aws_vpc_security_group_ingress_rule" "postgres" {
  security_group_id = aws_security_group.db.id
  ip_protocol       = "tcp"
  from_port         = 5432
  to_port           = 5432
  cidr_ipv4         = var.vpc_cidr
}

resource "aws_rds_cluster" "db" {
  cluster_identifier            = "${var.name}-aurora"
  engine                        = "aurora-postgresql"
  master_username               = "app"
  manage_master_user_password   = true
  master_user_secret_kms_key_id = aws_kms_key.data.arn
  storage_encrypted             = true
  kms_key_id                    = aws_kms_key.data.arn
  db_subnet_group_name          = aws_db_subnet_group.db.name
  vpc_security_group_ids        = [aws_security_group.db.id]
  skip_final_snapshot           = true
}

resource "aws_rds_cluster_instance" "db" {
  identifier         = "${var.name}-aurora-1"
  cluster_identifier = aws_rds_cluster.db.id
  engine             = aws_rds_cluster.db.engine
  instance_class     = "db.t4g.medium"
}

# --- DynamoDB ------------------------------------------------------------------------------
resource "aws_dynamodb_table" "items" {
  name         = "${var.name}-items"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "pk"
  attribute {
    name = "pk"
    type = "S"
  }
  server_side_encryption {
    enabled     = true
    kms_key_arn = aws_kms_key.data.arn
  }
  point_in_time_recovery { enabled = true }
}

# --- S3 ------------------------------------------------------------------------------------
resource "aws_s3_bucket" "data" {
  provider      = aws.s3_local
  bucket        = "${var.name}-data-bucket"
  force_destroy = true
}

resource "aws_s3_bucket_versioning" "data" {
  provider = aws.s3_local
  bucket   = aws_s3_bucket.data.id
  versioning_configuration { status = "Enabled" }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "data" {
  provider = aws.s3_local
  bucket   = aws_s3_bucket.data.id
  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm     = "aws:kms"
      kms_master_key_id = aws_kms_key.data.arn
    }
    bucket_key_enabled       = true
    blocked_encryption_types = ["SSE-C"] # S3's new-bucket default; without it every plan shows a change
  }
}

resource "aws_s3_bucket_public_access_block" "data" {
  provider                = aws.s3_local
  bucket                  = aws_s3_bucket.data.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# --- A secret whose value never reaches plan or state (write-only, Terraform >= 1.11) ---------
ephemeral "random_password" "app" {
  length = 32
}

resource "aws_secretsmanager_secret" "app" {
  name                    = "${var.name}/app"
  kms_key_id              = aws_kms_key.data.arn
  recovery_window_in_days = 0 # lets a destroy and re-apply reuse the name
}

resource "aws_secretsmanager_secret_version" "app" {
  secret_id                = aws_secretsmanager_secret.app.id
  secret_string_wo         = ephemeral.random_password.app.result
  secret_string_wo_version = 1
}

# --- Logs ----------------------------------------------------------------------------------
resource "aws_cloudwatch_log_group" "app" {
  name              = "/${var.name}/app"
  retention_in_days = var.log_retention_days
}

output "aurora_writer" { value = "${aws_rds_cluster.db.endpoint}:${aws_rds_cluster.db.port}" }
output "table" { value = aws_dynamodb_table.items.name }
output "bucket" { value = aws_s3_bucket.data.id }
output "secret_arn" { value = aws_secretsmanager_secret.app.arn }
output "log_group" { value = aws_cloudwatch_log_group.app.name }
