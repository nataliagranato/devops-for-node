# Decisões Técnicas

Este documento registra as decisões de arquitetura e engenharia tomadas no projeto, com contexto, alternativas avaliadas e justificativa.

---

## 1. Versionamento com Git — Estratégia de branches

### Decisão

Adotamos o modelo **trunk-based com promoção via Pull Request**:

```
feature/* ou fix/*
        │
        │  Pull Request (obrigatório)
        ▼
    staging  ──────────────────────────────────► deploy automático para staging
        │
        │  Pull Request (obrigatório + aprovação)
        ▼
      main   ──────────────────────────────────► deploy automático para produção
```

### Regras de proteção de branch

| Branch    | Commit direto | Force push | Delete | PR obrigatório | Aprovações | Status checks |
|-----------|:-------------:|:----------:|:------:|:--------------:|:----------:|:-------------:|
| `main`    | ✗ bloqueado   | ✗ bloqueado | ✗ bloqueado | ✓ obrigatório | ≥ 1       | CI obrigatório |
| `staging` | ✗ bloqueado   | ✗ bloqueado | ✗ bloqueado | ✓ obrigatório | ✗         | CI obrigatório |

**Como configurar no GitHub:**
1. Settings → Branches → Add branch protection rule
2. Branch name pattern: `main`
3. Habilitar: *Require a pull request before merging*, *Require approvals (1)*, *Require status checks to pass*, *Do not allow bypassing the above settings*
4. Repetir para o padrão `staging`

### Alternativas consideradas

| Estratégia | Motivo para não adotar |
|---|---|
| Push direto em `main` | Sem revisão → risco de regressão em produção |
| GitFlow (develop/release) | Overhead desnecessário para o porte do projeto |
| Feature flags sem branches | Aumenta complexidade do código; overkill aqui |

### Convenção de commits

Seguimos [Conventional Commits](https://www.conventionalcommits.org/):

```
feat: adiciona endpoint /payments
fix: corrige validação de CORS em ambiente staging
docs: atualiza guia de setup
chore: atualiza dependências
```

---

## 2. Plataforma de deploy — AWS ECS Fargate

### Decisão

Utilizamos **Amazon ECS com Fargate** como plataforma de execução dos containers.

### Justificativa: resiliência

O ECS Fargate garante resiliência da aplicação de várias formas:

| Mecanismo | Como funciona |
|---|---|
| **Health check nativo** | ECS monitora `GET /health` a cada 30s. Task não saudável é substituída automaticamente. |
| **Deployment circuit breaker** | Se uma nova tarefa falhar ao iniciar, o ECS reverte automaticamente para a revisão anterior. |
| **Desired count** | ECS sempre mantém o número configurado de tasks em execução. Se uma cair, outra sobe. |
| **Multi-AZ** | Tasks distribuídas em subnets privadas em zonas de disponibilidade distintas. |
| **ALB health check** | O ALB remove do pool de tráfego qualquer target que não responda `/health` com 200. |
| **Graceful shutdown** | A aplicação captura `SIGTERM` e encerra conexões abertas antes de parar (10s de timeout). |

```
AZ us-east-1a          AZ us-east-1b
┌──────────────┐        ┌──────────────┐
│  ECS Task 1  │        │  ECS Task 2  │
│  (healthy)   │        │  (healthy)   │
└──────┬───────┘        └──────┬───────┘
       └─────────┬─────────────┘
                 ▼
        ALB Target Group
          (round-robin)
```

### Alternativas consideradas

| Alternativa | Por que não foi escolhida |
|---|---|
| **EC2 + Docker** | Exige gerenciamento de OS, patches, sizing, SSH hardening. Mais surface de ataque. |
| **AWS Lightsail** | Boa para apps simples, mas sem integração nativa com ALB, ECR e IAM roles por task. |
| **Lambda** | Inadequado para uma API com estado persistente de conexão e `uptime` no response. |
| **EKS** | Overhead operacional desproporcional para o porte; Fargate oferece o mesmo isolamento. |

---

## 3. Autenticação CI/CD → AWS — OIDC em vez de Access Keys

### Decisão

O GitHub Actions assume uma IAM Role via **OpenID Connect (OIDC)** — sem chaves de acesso de longa duração armazenadas como secrets.

### Por que OIDC

- Credenciais têm duração máxima de **1 hora**; expiram automaticamente
- Nenhuma rotação manual de segredos necessária
- O escopo de confiança é restrito ao repositório e branch específico (`repo:ORG/REPO:ref:refs/heads/main`)
- Reduz o raio de explosão em caso de vazamento do token do GitHub Actions

---

## 4. Tags de imagem Docker — SHA do commit

### Decisão

Imagens são tagueadas com o SHA do commit (`sha-abc1234`). A tag `latest` nunca é referenciada em task definitions do ECS.

### Justificativa

- SHA é **imutável**: liga diretamente a imagem ao código-fonte
- Facilita rollback (sabe-se exatamente qual código estava em produção)
- Evita ambiguidade: `latest` pode apontar para versões diferentes dependendo de quando foi feito o pull

---

## 5. Gerenciamento de secrets — AWS Secrets Manager

### Decisão

Secrets da aplicação em runtime (ex: chaves de API, tokens) são armazenados no **AWS Secrets Manager** e injetados como variáveis de ambiente nas tasks ECS via `secrets` na task definition.

### Por que não GitHub Secrets / env vars

| Abordagem | Problema |
|---|---|
| Env var em texto claro no container | Visível em `docker inspect`, logs de erro |
| GitHub Secrets em env var no deploy | Exposta no histórico do workflow se logada |
| Secrets Manager | Auditável via CloudTrail, rotação automática, acesso por IAM |

### Fluxo

```
ECS Task inicia
      │
      ▼
ECS Agent chama secretsmanager:GetSecretValue
(usando a Task Execution Role — permissão restrita ao ARN do secret)
      │
      ▼
Secret injetado como env var dentro do container
      │
      ▼
Código acessa via process.env.SECRET_NAME
(nunca logado, nunca exposto em respostas HTTP)
```

---

## 6. TLS/HTTPS — ALB + ACM

### Decisão

TLS é terminado no **Application Load Balancer** usando certificado gerenciado pelo **AWS Certificate Manager (ACM)**.

- Política: `ELBSecurityPolicy-TLS13-1-2-2021-06` (TLS 1.2 mínimo, TLS 1.3 preferencial)
- HTTP na porta 80 redireciona automaticamente para HTTPS 443
- O container recebe tráfego HTTP interno — o canal Internet→ALB é sempre criptografado

---

## 7. Observabilidade — CloudWatch

### Decisão

Utilizamos CloudWatch como stack de observabilidade centralizada.

| Componente | O que monitora |
|---|---|
| **Log Groups** | Logs estruturados JSON da aplicação e do ECS agent |
| **Métricas** | CPU, memória do ECS; request count, latência, 5xx do ALB |
| **Alarmes** | CPU > 80%, memória > 85%, 5xx > 10/min, hosts não saudáveis |
| **Dashboard** | Visão consolidada por ambiente (staging / production) |
| **SNS** | Notificações de alarme via email e Slack |

---

## 8. Infraestrutura como código — Terraform

### Decisão

Toda infraestrutura AWS é provisionada via **Terraform ≥ 1.7**, com:
- State remoto no S3 (com state locking via DynamoDB, recomendado)
- Módulos reutilizáveis por ambiente (`staging` / `production` com tfvars distintos)
- `default_tags` aplicado a todos os recursos (rastreabilidade de custos)

Nenhuma alteração manual via console AWS é feita após o `terraform apply`.
