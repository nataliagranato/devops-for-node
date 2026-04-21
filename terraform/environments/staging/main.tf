terraform {
  required_version = ">= 1.7.0"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 5.40"
    }
  }
  backend "s3" {
    # Configured per environment via -backend-config
  }
}

provider "aws" {
  region = var.aws_region

  default_tags {
    tags = {
      Project     = "devops-for-node"
      Environment = var.environment
      ManagedBy   = "terraform"
      Repository  = "https://github.com/YOUR_ORG/devops-for-node"
    }
  }
}

# ── VPC ───────────────────────────────────────────────────────────────────────
module "vpc" {
  source = "../../modules/vpc"

  environment  = var.environment
  cidr_block   = var.vpc_cidr
  azs          = var.availability_zones
}

# ── ECR ───────────────────────────────────────────────────────────────────────
module "ecr" {
  source = "../../modules/ecr"

  environment     = var.environment
  repository_name = var.app_name
}

# ── Secrets Manager ───────────────────────────────────────────────────────────
module "secrets" {
  source = "../../modules/secrets"

  environment    = var.environment
  app_name       = var.app_name
  aws_account_id = data.aws_caller_identity.current.account_id
}

# ── IAM ───────────────────────────────────────────────────────────────────────
module "iam" {
  source = "../../modules/iam"

  environment              = var.environment
  app_name                 = var.app_name
  aws_account_id           = data.aws_caller_identity.current.account_id
  github_org               = var.github_org
  github_repo              = var.github_repo
  ecr_repository_arn       = module.ecr.repository_arn
  read_secrets_policy_arn  = module.secrets.read_secrets_policy_arn
}

# ── ALB ───────────────────────────────────────────────────────────────────────
module "alb" {
  source = "../../modules/alb"

  environment    = var.environment
  app_name       = var.app_name
  vpc_id         = module.vpc.vpc_id
  public_subnets = module.vpc.public_subnet_ids
  certificate_arn = var.acm_certificate_arn
}

# ── ECS ───────────────────────────────────────────────────────────────────────
module "ecs" {
  source = "../../modules/ecs"

  environment        = var.environment
  app_name           = var.app_name
  aws_region         = var.aws_region
  vpc_id             = module.vpc.vpc_id
  private_subnets    = module.vpc.private_subnet_ids
  container_image    = "${module.ecr.repository_url}:${var.environment}-latest"
  container_port     = 3000
  cpu                = var.ecs_cpu
  memory             = var.ecs_memory
  desired_count      = var.ecs_desired_count
  alb_target_group_arn = module.alb.target_group_arn
  alb_security_group_id = module.alb.security_group_id
  task_execution_role_arn = module.iam.task_execution_role_arn
  task_role_arn           = module.iam.task_role_arn
  log_group_name     = module.cloudwatch.log_group_name
  secret_arn         = module.secrets.secret_arn
}

# ── CloudWatch ────────────────────────────────────────────────────────────────
module "cloudwatch" {
  source = "../../modules/cloudwatch"

  environment = var.environment
  app_name    = var.app_name
  ecs_cluster = module.ecs.cluster_name
  ecs_service = module.ecs.service_name
  alb_arn_suffix = module.alb.alb_arn_suffix
  sns_alerts_email = var.alerts_email
}

data "aws_caller_identity" "current" {}
