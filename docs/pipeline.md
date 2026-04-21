# Pipeline CI/CD

Documentação do pipeline de integração e entrega contínua.

---

## Visão Geral

O pipeline é composto por três workflows do GitHub Actions que cobrem todo o ciclo: do commit ao deploy em produção.

```
┌────────────────────────────────────────────────────────────────────────────┐
│                         ci.yml  (todo push / PR)                           │
│                                                                            │
│  ┌──────────┐   ┌─────────────────────┐   ┌───────────────────────────┐   │
│  │  Testes  │──►│  Build Docker Image  │──►│  Trivy — Security Scan    │   │
│  │  Jest    │   │  multi-stage build  │   │  CRITICAL/HIGH → bloqueia │   │
│  └──────────┘   └─────────────────────┘   └───────────────────────────┘   │
└────────────────────────────────────────────────────────────────────────────┘
         │ sucesso no branch staging
         ▼
┌────────────────────────────────────────────────────────────────────────────┐
│                     deploy-staging.yml                                     │
│                                                                            │
│  ┌────────────┐   ┌──────────────┐   ┌─────────────┐   ┌──────────────┐  │
│  │  ECR Login │──►│  Build &     │──►│  Deploy ECS │──►│  Smoke Test  │  │
│  │  (OIDC)   │   │  Push Image  │   │  Task Def   │   │  /health     │  │
│  └────────────┘   └──────────────┘   └─────────────┘   └──────────────┘  │
└────────────────────────────────────────────────────────────────────────────┘
         │ sucesso + aprovação manual
         ▼
┌────────────────────────────────────────────────────────────────────────────┐
│                    deploy-production.yml                                   │
│                                                                            │
│  ┌──────────────┐  ┌──────────────┐  ┌───────────────┐  ┌─────────────┐  │
│  │ Pré-check    │─►│  Aprovação   │─►│  Promove      │─►│  Deploy ECS │  │
│  │ staging OK?  │  │  manual      │  │  imagem ECR   │  │ + rollback  │  │
│  └──────────────┘  └──────────────┘  └───────────────┘  │  automático │  │
│                                                           └─────────────┘  │
└────────────────────────────────────────────────────────────────────────────┘
```

---

## Jobs em Detalhe

### Job 1 — Build da Imagem Docker

**Pré-requisito:** O repositório ECR precisa existir na AWS antes do primeiro deploy.

```bash
# Provisionar ECR com Terraform (uma vez)
cd terraform/environments/staging
terraform apply -target=module.ecr
```

O job realiza:
1. Checkout do código
2. Configura Docker Buildx (build multi-plataforma, cache de camadas)
3. Constrói a imagem usando o `Dockerfile` multi-stage
4. Tag: `sha-<github.sha>` (imutável) + `staging-latest` (conveniência)
5. Smoke test local: sobe o container e chama `GET /health` antes de fazer push

```yaml
- name: Smoke-test container
  run: |
    docker run -d --name smoke-test -p 3000:3000 $IMAGE
    sleep 5
    curl -f http://localhost:3000/health || (docker logs smoke-test && exit 1)
```

---

### Job 2 — Pré-requisito: ECR Registry

O Amazon ECR (Elastic Container Registry) é o registry privado de imagens.

**Por que ECR:**
- Integrado ao IAM — permissões por repositório, sem credenciais separadas
- Scan automático de vulnerabilidades em cada push (`scan_on_push = true`)
- Lifecycle policy para controle de custo (remove imagens não tagueadas após 1 dia)
- Latência mínima para pulls do ECS (mesma região)

**Autenticação via OIDC (sem Access Keys):**

```yaml
- name: Configure AWS credentials
  uses: aws-actions/configure-aws-credentials@v4
  with:
    role-to-assume: ${{ secrets.AWS_STAGING_DEPLOY_ROLE_ARN }}
    aws-region: us-east-1

- name: Login to Amazon ECR
  uses: aws-actions/amazon-ecr-login@v2
```

---

### Job 3 — Trivy Security Scan

Scan de vulnerabilidades na imagem Docker **antes** de qualquer deploy.

```yaml
- name: Run Trivy vulnerability scan
  uses: aquasecurity/trivy-action@master
  with:
    image-ref: ${{ env.IMAGE_NAME }}:scan
    severity: CRITICAL,HIGH
    exit-code: "1"         # falha o pipeline se encontrar
    ignore-unfixed: true   # ignora CVEs sem patch disponível
    format: sarif
    output: trivy-results.sarif
```

O resultado SARIF é enviado ao GitHub Security tab, visível em cada PR.

**O deploy não ocorre se o Trivy encontrar CVEs CRITICAL ou HIGH com patch disponível.**

---

### Job 4 — Deploy no ECS

Sequência do deploy:

```
1. Download da task definition atual (aws ecs describe-task-definition)
2. Substituição da imagem na task definition (amazon-ecs-render-task-definition)
3. Registro da nova task definition revision
4. Atualização do ECS Service (aws ecs update-service)
5. Aguarda estabilização (aws ecs wait services-stable)
```

**ECS Deployment Circuit Breaker** — ativado na configuração do serviço:

```hcl
deployment_circuit_breaker {
  enable   = true
  rollback = true   # reverte automaticamente se tasks falharem ao iniciar
}
```

---

### Job 5 — AWS Secrets Manager

Secrets de runtime são injetados pelo ECS Agent diretamente no container, via `secrets` na task definition. O código acessa via `process.env`.

**Nenhum secret transita pelo pipeline ou fica em variáveis de ambiente do workflow.**

```json
{
  "secrets": [
    {
      "name": "ASAAS_API_KEY",
      "valueFrom": "arn:aws:secretsmanager:us-east-1:ACCOUNT:secret:devops-for-node/production/asaas-api-key"
    }
  ]
}
```

A task execution role tem permissão restrita ao ARN exato do secret:

```json
{
  "Effect": "Allow",
  "Action": "secretsmanager:GetSecretValue",
  "Resource": "arn:aws:secretsmanager:*:ACCOUNT:secret:devops-for-node/*"
}
```

---

### Job 6 — TLS / HTTPS

TLS é gerenciado pelo ALB com certificado ACM.

```
Browser/Client
      │  HTTPS 443 (TLS 1.3)
      ▼
Application Load Balancer  ──── ACM Certificate (renovação automática)
      │  HTTP 3000 (interno, VPC)
      ▼
  ECS Task (container)
```

- Política SSL: `ELBSecurityPolicy-TLS13-1-2-2021-06`
- TLS 1.0 e 1.1 **desabilitados**
- Requisição HTTP na porta 80 → redirect 301 para HTTPS

---

### Job 7 — Load Balancer

O ALB distribui tráfego entre as tasks ECS e realiza health checks independentes.

```
ALB Listener :443
      │
      ▼
Target Group (devops-for-node-<env>)
      │
      ├── Health check: GET /health → 200 (a cada 30s)
      │   Unhealthy threshold: 3 falhas → remove do pool
      │   Healthy threshold:   2 sucessos → adiciona ao pool
      │
      ├── ECS Task (AZ us-east-1a) :3000
      └── ECS Task (AZ us-east-1b) :3000
```

Durante um deploy rolling, o ALB continua enviando tráfego para a task antiga até a nova estar saudável no target group.

---

### Job 8 — IAM Role com acesso às dependências

Uma IAM Role dedicada por ambiente e por função (deploy, task execution, task runtime).

| Role | Quem usa | Permissões |
|---|---|---|
| `github-deploy` | GitHub Actions (OIDC) | ECR push, ECS update-service, iam:PassRole |
| `ecs-task-execution` | ECS Agent | ECR pull, CloudWatch Logs, Secrets Manager read |
| `ecs-task` | Aplicação em runtime | CloudWatch Logs (apenas o log group do ambiente) |

Princípio do menor privilégio: cada role tem **apenas** as permissões necessárias para sua função. A role de runtime não pode, por exemplo, fazer push no ECR ou atualizar serviços ECS.

---

### Job 9 — CloudWatch (métricas, logs e alertas)

**Logs:**

```
/ecs/devops-for-node-staging     → retenção 30 dias
/ecs/devops-for-node-production  → retenção 90 dias
```

Formato JSON estruturado (Winston) → facilita filtragem por campo:

```bash
aws logs filter-log-events \
  --log-group-name /ecs/devops-for-node-production \
  --filter-pattern '{ $.level = "error" }'
```

**Métricas e Alarmes:**

| Alarme | Threshold | Ação |
|---|---|---|
| CPU alta | > 80% por 2min | SNS → email + Slack |
| Memória alta | > 85% por 2min | SNS → email + Slack |
| Erros 5xx | > 10 em 60s | SNS → email + Slack |
| Host não saudável | ≥ 1 | SNS → email + Slack |

**Dashboard CloudWatch:** `devops-for-node-<env>` criado automaticamente pelo Terraform.

---

## Notificações Slack

Todas as etapas críticas notificam o canal `#deployments`:

| Evento | Mensagem |
|---|---|
| Deploy staging OK | ✅ Staging deployed `sha-abc123` |
| Deploy staging falhou | 🔴 Staging deploy FAILED → link para o run |
| Deploy produção OK | 🚀 Production deployed `sha-abc123` |
| Deploy produção falhou + rollback | 🔥 Production deploy FAILED (auto-rollback triggered) |

---

## Rollback

Ver [../docs/environments.md#rollback](environments.md#rollback) para o procedimento completo.

**Resumo rápido:**

```bash
# Rollback automático: ativado via ECS circuit breaker e smoke test pós-deploy

# Rollback manual:
./scripts/rollback.sh production

# Rollback para SHA específico via GitHub Actions:
gh workflow run deploy-production.yml -f image_tag=abc1234 --ref main
```
