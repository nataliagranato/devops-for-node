variable "environment"  { type = string }
variable "app_name"     { type = string }
variable "aws_account_id" { type = string }

# ── Secrets da aplicação ──────────────────────────────────────────────────────
# Os valores são gerenciados fora do Terraform (via AWS Console ou CLI).
# O Terraform cria os placeholders; os valores reais são inseridos separadamente.

resource "aws_secretsmanager_secret" "app_secrets" {
  name        = "${var.app_name}/${var.environment}/app"
  description = "Secrets de runtime da aplicação ${var.app_name} (${var.environment})"

  recovery_window_in_days = var.environment == "production" ? 30 : 7
}

# Placeholder — substitua pelos valores reais via console ou CLI
resource "aws_secretsmanager_secret_version" "app_secrets" {
  secret_id = aws_secretsmanager_secret.app_secrets.id

  # Não armazenar valores reais aqui. Use:
  #   aws secretsmanager put-secret-value \
  #     --secret-id <arn> \
  #     --secret-string '{"EXAMPLE_KEY":"valor-real"}'
  secret_string = jsonencode({
    EXAMPLE_KEY = "PLACEHOLDER_substitua_via_cli"
  })

  lifecycle {
    # Evitar que o Terraform sobrescreva valores inseridos manualmente
    ignore_changes = [secret_string]
  }
}

# ── Policy para a task execution role ler os secrets ─────────────────────────
resource "aws_iam_policy" "read_app_secrets" {
  name        = "${var.app_name}-${var.environment}-read-secrets"
  description = "Permite que a ECS task execution role leia os secrets da aplicação"

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [
      {
        Sid    = "ReadAppSecrets"
        Effect = "Allow"
        Action = [
          "secretsmanager:GetSecretValue",
          "secretsmanager:DescribeSecret",
        ]
        Resource = aws_secretsmanager_secret.app_secrets.arn
      },
      {
        Sid    = "DecryptSecret"
        Effect = "Allow"
        Action = "kms:Decrypt"
        Resource = "*"
        Condition = {
          StringEquals = {
            "kms:ViaService" = "secretsmanager.${data.aws_region.current.name}.amazonaws.com"
          }
        }
      }
    ]
  })
}

data "aws_region" "current" {}

output "secret_arn"             { value = aws_secretsmanager_secret.app_secrets.arn }
output "read_secrets_policy_arn" { value = aws_iam_policy.read_app_secrets.arn }
