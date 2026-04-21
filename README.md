# devops-for-node

API Node.js containerizada com pipeline CI/CD completo para AWS ECS Fargate.

## Endpoints

| Método | Rota | Descrição |
|--------|------|-----------|
| GET | `/status` | Status da aplicação (env, versão, uptime) |
| GET | `/health` | Health check para o ALB/ECS |

```bash
# Exemplo de resposta
curl https://devops-for-node.example.com/status

{
  "status": "ok",
  "environment": "production",
  "version": "sha-abc1234",
  "uptime": 3600.5,
  "timestamp": "2026-04-20T12:00:00.000Z"
}
```

## Rodando localmente

```bash
npm install
npm test        # roda os testes
npm run dev     # inicia com nodemon (hot reload)

# Ou via Docker
docker compose up --build
curl http://localhost:3000/status
```

## Documentação

| Documento | Conteúdo |
|---|---|
| [docs/decisions.md](docs/decisions.md) | Decisões técnicas: Git, ECS, OIDC, Secrets Manager, TLS, CloudWatch |
| [docs/pipeline.md](docs/pipeline.md) | Fluxo completo do pipeline CI/CD com diagrama |
| [docs/environments.md](docs/environments.md) | Setup dos ambientes staging e produção + rollback |
| [.github/branch-protection.md](.github/branch-protection.md) | Regras de proteção de branch e política de PR |

## Estrutura do projeto

```
devops-for-node/
├── src/                        # Código da aplicação
│   ├── app.js                  # Express + middlewares (Helmet, CORS)
│   ├── server.js               # Bootstrap + graceful shutdown
│   └── logger.js               # Winston — logs JSON estruturados
├── tests/
│   └── status.test.js          # Jest + Supertest (6 testes)
├── Dockerfile                  # Multi-stage build, usuário não-root
├── docker-compose.yml          # Desenvolvimento local
├── .github/
│   ├── workflows/
│   │   ├── ci.yml              # Build, testes, Trivy scan
│   │   ├── deploy-staging.yml  # Deploy automático para staging
│   │   └── deploy-production.yml  # Deploy com aprovação manual
│   ├── CODEOWNERS              # Revisores obrigatórios por área
│   └── pull_request_template.md
├── terraform/
│   ├── environments/
│   │   ├── staging/            # Configuração do ambiente staging
│   │   └── production/         # Configuração do ambiente produção
│   └── modules/
│       ├── vpc/                # Rede (subnets privadas/públicas, NAT)
│       ├── ecr/                # Registry de imagens
│       ├── iam/                # Roles (OIDC, task execution, runtime)
│       ├── alb/                # Load Balancer + HTTPS/TLS
│       ├── ecs/                # Cluster Fargate + Service
│       ├── secrets/            # AWS Secrets Manager
│       └── cloudwatch/         # Logs, alarmes, dashboard
├── scripts/
│   ├── rollback.sh             # Rollback manual com confirmação
│   ├── healthcheck.sh          # Verificação pós-deploy
│   └── setup-aws-oidc.sh       # Setup inicial OIDC (uma vez)
└── docs/
    ├── decisions.md
    ├── pipeline.md
    └── environments.md
```

## Ambientes

| Ambiente | Branch | URL |
|---|---|---|
| Staging | `staging` | https://staging.devops-for-node.example.com |
| Production | `main` | https://devops-for-node.example.com |

Setup completo em [docs/environments.md](docs/environments.md).

## Segurança

- HTTPS obrigatório (TLS 1.3 via ALB + ACM)
- Container sem root, filesystem somente-leitura
- Secrets via AWS Secrets Manager (nunca em env vars do pipeline)
- GitHub Actions usa OIDC — sem Access Keys armazenadas
- Trivy bloqueia imagens com CVEs CRITICAL/HIGH
- Commit direto em `main` e `staging` bloqueado — PR obrigatório

Checklist completo em [docs/decisions.md](docs/decisions.md).
