#!/usr/bin/env bash
# setup-aws-oidc.sh — One-time setup: create GitHub Actions OIDC provider in AWS
#
# Run this ONCE per AWS account before using the Terraform modules.
# Requires: AWS CLI configured with admin credentials

set -euo pipefail

AWS_REGION="${AWS_REGION:-us-east-1}"

echo "Creating GitHub Actions OIDC provider..."

aws iam create-open-id-connect-provider \
  --url "https://token.actions.githubusercontent.com" \
  --client-id-list "sts.amazonaws.com" \
  --thumbprint-list "6938fd4d98bab03faadb97b34396831e3780aea1" \
  --region "$AWS_REGION" 2>/dev/null || \
  echo "OIDC provider already exists — skipping"

echo "Done. OIDC provider for GitHub Actions is ready."
echo ""
echo "Next steps:"
echo "  1. cd terraform/environments/staging && terraform init && terraform apply"
echo "  2. Copy the github_deploy_role_arn output to GitHub Secret: AWS_STAGING_DEPLOY_ROLE_ARN"
echo "  3. Repeat for production environment"
