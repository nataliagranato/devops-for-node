# Proteção de Branches

Este documento registra a configuração de proteção de branches do repositório e como replicá-la.

---

## Estratégia de Branches

```
feature/* ou fix/*
        │
        │  Pull Request obrigatório
        │  (CI deve passar)
        ▼
    staging ──────────────────────► deploy automático para staging
        │
        │  Pull Request obrigatório
        │  (CI deve passar + ≥ 1 aprovação)
        ▼
      main  ──────────────────────► deploy para produção (com aprovação manual no GitHub Environment)
```

**Regras:**
- Nenhum commit direto em `main` ou `staging` é permitido — nem mesmo por admins
- Todo código entra via Pull Request
- Rebase e merge são os métodos permitidos (sem squash automático, para manter histórico legível)
- Branches de feature devem ser apagadas após o merge

---

## Configuração no GitHub

### Branch `main`

| Regra | Configuração |
|---|---|
| Require a pull request before merging | ✓ |
| Required approving reviews | 1 |
| Dismiss stale reviews | ✓ |
| Require review from Code Owners | ✓ (CODEOWNERS) |
| Require status checks to pass | ✓ |
| Status checks obrigatórios | `Lint & Tests`, `Build Docker Image`, `Container Security Scan` |
| Require branches to be up to date | ✓ |
| Require conversation resolution | ✓ |
| Do not allow bypassing | ✓ (bloqueia até admins) |
| Allow force pushes | ✗ |
| Allow deletions | ✗ |

### Branch `staging`

| Regra | Configuração |
|---|---|
| Require a pull request before merging | ✓ |
| Required approving reviews | 0 (auto-merge permitido) |
| Require status checks to pass | ✓ |
| Status checks obrigatórios | `Lint & Tests`, `Build Docker Image`, `Container Security Scan` |
| Do not allow bypassing | ✓ |
| Allow force pushes | ✗ |
| Allow deletions | ✗ |

---

## Configuração via GitHub CLI

```bash
# Proteger branch main
gh api \
  --method PUT \
  -H "Accept: application/vnd.github+json" \
  /repos/{owner}/{repo}/branches/main/protection \
  --field enforce_admins=true \
  --field allow_force_pushes=false \
  --field allow_deletions=false \
  --field required_pull_request_reviews='{"required_approving_review_count":1,"dismiss_stale_reviews":true,"require_code_owner_reviews":true}' \
  --field required_status_checks='{"strict":true,"contexts":["Lint & Tests","Build Docker Image","Container Security Scan"]}' \
  --field restrictions=null

# Proteger branch staging
gh api \
  --method PUT \
  -H "Accept: application/vnd.github+json" \
  /repos/{owner}/{repo}/branches/staging/protection \
  --field enforce_admins=true \
  --field allow_force_pushes=false \
  --field allow_deletions=false \
  --field required_pull_request_reviews='{"required_approving_review_count":0}' \
  --field required_status_checks='{"strict":true,"contexts":["Lint & Tests","Build Docker Image","Container Security Scan"]}' \
  --field restrictions=null
```

---

## Template de Pull Request

Ao abrir um PR, use este checklist:

```markdown
## O que esse PR faz?

<!-- Descreva brevemente a mudança -->

## Checklist

- [ ] Testes passando localmente (`npm test`)
- [ ] Nenhum secret ou credencial no código
- [ ] Dockerfile atualizado se houver nova dependência de sistema
- [ ] Documentação em `/docs` atualizada se necessário
- [ ] Terraform `plan` revisado se houver mudança de infra
```

Salve como `.github/pull_request_template.md` para preencher automaticamente.
