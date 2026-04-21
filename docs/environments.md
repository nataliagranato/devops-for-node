# Setup dos Ambientes

Guia completo para provisionar e configurar os ambientes de staging e produção na AWS.

---

## Pré-requisitos

| Ferramenta | Versão mínima | Verificar |
|---|---|---|
| AWS CLI | 2.x | `aws --version` |
| Terraform | 1.7+ | `terraform -version` |
| Docker | 24+ | `docker --version` |
| Node.js | 20+ | `node --version` |
| GitHub CLI | 2.x | `gh --version` |

### Permissões AWS necessárias

Para rodar o Terraform, o usuário/role precisa de permissões de administrador ou ao menos:
- `ec2:*` (VPC, subnets, security groups)
- `ecs:*`
- `ecr:*`
- `elasticloadbalancing:*`
- `iam:*` (criar roles e policies)
- `logs:*`
- `cloudwatch:*`
- `sns:*`
- `s3:*` (bucket de state)
- `secretsmanager:*`

---

## Estrutura dos Ambientes

```
terraform/
├── environments/
│   ├── staging/          ← Ambiente de staging
│   │   ├── main.tf
│   │   ├── variables.tf
│   │   └── terraform.tfvars
│   └── production/       ← Ambiente de produção
│       ├── main.tf
│       ├── variables.tf
│       └── terraform.tfvars
└── modules/
    ├── vpc/              ← Rede (subnets, NAT, route tables)
    ├── ecr/              ← Registry de imagens Docker
    ├── iam/              ← Roles (GitHub OIDC, ECS tasks)
    ├── alb/              ← Load Balancer + HTTPS
    ├── ecs/              ← Cluster + Service + Task Definition
    └── cloudwatch/       ← Logs + Alarmes + Dashboard
```

---

## Passo a Passo: Primeiro Deploy

### Passo 1 — Criar bucket S3 para Terraform state

```bash
export AWS_REGION=us-east-1
export TF_STATE_BUCKET=devops-for-node-tf-state-$(aws sts get-caller-identity --query Account --output text)

# Criar bucket
aws s3api create-bucket \
  --bucket "$TF_STATE_BUCKET" \
  --region "$AWS_REGION"

# Habilitar versionamento (permite recuperar state anterior)
aws s3api put-bucket-versioning \
  --bucket "$TF_STATE_BUCKET" \
  --versioning-configuration Status=Enabled

# Habilitar criptografia
aws s3api put-bucket-encryption \
  --bucket "$TF_STATE_BUCKET" \
  --server-side-encryption-configuration '{
    "Rules": [{"ApplyServerSideEncryptionByDefault": {"SSEAlgorithm": "AES256"}}]
  }'

echo "Bucket criado: $TF_STATE_BUCKET"
```

### Passo 2 — Configurar OIDC (uma vez por conta AWS)

```bash
./scripts/setup-aws-oidc.sh
```

### Passo 3 — Obter certificado ACM

```bash
# Solicitar certificado (substitua pelo seu domínio)
aws acm request-certificate \
  --domain-name "staging.devops-for-node.example.com" \
  --validation-method DNS \
  --region us-east-1

# Anotar o ARN do certificado — será necessário no terraform.tfvars
```

Complete a validação DNS conforme instruído no console ACM antes de continuar.

### Passo 4 — Editar terraform.tfvars

```bash
cd terraform/environments/staging
```

Edite `terraform.tfvars`:

```hcl
environment        = "staging"
aws_region         = "us-east-1"
vpc_cidr           = "10.10.0.0/16"
availability_zones = ["us-east-1a", "us-east-1b"]
ecs_cpu            = 256
ecs_memory         = 512
ecs_desired_count  = 1
github_org         = "SEU_ORG_GITHUB"     # ← alterar
github_repo        = "devops-for-node"
alerts_email       = "ops@example.com"    # ← alterar
acm_certificate_arn = "arn:aws:acm:us-east-1:ACCOUNT:certificate/ID"  # ← alterar
```

### Passo 5 — Provisionar staging

```bash
cd terraform/environments/staging

terraform init \
  -backend-config="bucket=${TF_STATE_BUCKET}" \
  -backend-config="key=devops-for-node/staging/terraform.tfstate" \
  -backend-config="region=us-east-1"

terraform plan
terraform apply
```

**Anote os outputs:**

```
module.iam.github_deploy_role_arn   = "arn:aws:iam::123:role/devops-for-node-staging-github-deploy"
module.alb.alb_dns_name             = "devops-for-node-staging-1234567890.us-east-1.elb.amazonaws.com"
module.ecr.repository_url           = "123456789.dkr.ecr.us-east-1.amazonaws.com/devops-for-node-staging"
```

### Passo 6 — Provisionar produção

```bash
cd terraform/environments/production

# Editar terraform.tfvars com os valores de produção
terraform init \
  -backend-config="bucket=${TF_STATE_BUCKET}" \
  -backend-config="key=devops-for-node/production/terraform.tfstate" \
  -backend-config="region=us-east-1"

terraform plan
terraform apply
```

### Passo 7 — Configurar GitHub Secrets

```bash
# Usando GitHub CLI
gh secret set AWS_STAGING_DEPLOY_ROLE_ARN \
  --body "arn:aws:iam::123:role/devops-for-node-staging-github-deploy"

gh secret set AWS_PROD_DEPLOY_ROLE_ARN \
  --body "arn:aws:iam::123:role/devops-for-node-production-github-deploy"

gh secret set SLACK_WEBHOOK_URL \
  --body "https://hooks.slack.com/services/..."
```

Variáveis (não secretas):

```bash
gh variable set AWS_REGION --body "us-east-1"
```

### Passo 8 — Configurar proteção de branches

```bash
# Proteger branch main
gh api repos/:owner/:repo/branches/main/protection \
  --method PUT \
  --field required_status_checks='{"strict":true,"contexts":["Lint & Tests","Build Docker Image","Container Security Scan"]}' \
  --field enforce_admins=true \
  --field required_pull_request_reviews='{"required_approving_review_count":1}' \
  --field restrictions=null

# Proteger branch staging
gh api repos/:owner/:repo/branches/staging/protection \
  --method PUT \
  --field required_status_checks='{"strict":true,"contexts":["Lint & Tests","Build Docker Image","Container Security Scan"]}' \
  --field enforce_admins=true \
  --field required_pull_request_reviews='{"required_approving_review_count":0}' \
  --field restrictions=null
```

### Passo 9 — Configurar Environment de produção (aprovação manual)

```bash
# Via GitHub CLI ou interface web
# Settings → Environments → production → Required reviewers
gh api repos/:owner/:repo/environments/production \
  --method PUT \
  --field reviewers='[{"type":"User","id":SEU_USER_ID}]'
```

### Passo 10 — DNS

Crie CNAMEs no seu provedor DNS:

```
staging.devops-for-node.example.com  →  <alb_dns_name_staging>
devops-for-node.example.com          →  <alb_dns_name_production>
```

### Passo 11 — Primeiro push

```bash
git checkout -b staging
git push origin staging
# O workflow deploy-staging.yml será disparado automaticamente
```

---

## Criação de Secrets no AWS Secrets Manager

Para secrets da aplicação em runtime:

```bash
# Criar secret para staging
aws secretsmanager create-secret \
  --name "devops-for-node/staging/example-secret" \
  --secret-string '{"EXAMPLE_KEY":"valor-aqui"}' \
  --region us-east-1

# Criar secret para produção
aws secretsmanager create-secret \
  --name "devops-for-node/production/example-secret" \
  --secret-string '{"EXAMPLE_KEY":"valor-aqui"}' \
  --region us-east-1
```

Referenciar na task definition ECS:

```json
{
  "secrets": [
    {
      "name": "EXAMPLE_KEY",
      "valueFrom": "arn:aws:secretsmanager:us-east-1:ACCOUNT:secret:devops-for-node/production/example-secret:EXAMPLE_KEY::"
    }
  ]
}
```

---

## Rollback

### Opção 1 — Automático (padrão)

O ECS deployment circuit breaker reverte automaticamente se as tasks falharem ao iniciar. O workflow de produção reverte automaticamente se o smoke test falhar.

### Opção 2 — Script manual

```bash
export BASE_URL=https://devops-for-node.example.com
./scripts/rollback.sh production
```

O script:
1. Detecta a revisão atual da task definition
2. Calcula a revisão anterior (N-1)
3. Pede confirmação antes de executar
4. Atualiza o ECS service para a revisão anterior
5. Aguarda estabilização
6. Executa health check via `BASE_URL`

### Opção 3 — Re-deploy via workflow

```bash
# Disparar deploy de uma SHA específica
gh workflow run deploy-production.yml \
  --ref main \
  -f image_tag=<SHA_DO_COMMIT_ESTAVEL>
```

### Opção 4 — Console AWS

1. ECS → Clusters → `devops-for-node-production`
2. Services → `devops-for-node-production` → Update service
3. Selecionar revisão anterior da task definition
4. Habilitar *Force new deployment*

### Listar imagens disponíveis para rollback

```bash
aws ecr describe-images \
  --repository-name devops-for-node-production \
  --region us-east-1 \
  --query 'sort_by(imageDetails, &imagePushedAt)[-10:].{Tag:imageTags[0], Pushed:imagePushedAt}' \
  --output table
```

---

## Diferenças entre Staging e Produção

| Configuração | Staging | Produção |
|---|---|---|
| ECS CPU | 256 (0.25 vCPU) | 512 (0.5 vCPU) |
| ECS Memória | 512 MB | 1024 MB |
| Tasks desejadas | 1 | 2 (multi-AZ) |
| Retenção de logs | 30 dias | 90 dias |
| Proteção de deleção do ALB | Desabilitada | Habilitada |
| Aprovação manual no deploy | Não | Sim |
| Verificação de staging | N/A | Obrigatória |
| VPC CIDR | 10.10.0.0/16 | 10.20.0.0/16 |

---

## Verificação pós-setup

```bash
# Testar staging
./scripts/healthcheck.sh https://staging.devops-for-node.example.com

# Testar produção
./scripts/healthcheck.sh https://devops-for-node.example.com

# Verificar resposta completa
curl -s https://staging.devops-for-node.example.com/status | jq .
```
