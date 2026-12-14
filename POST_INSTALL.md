# Pós-Instalação — O que configurar manualmente

Checklist do que exige login, chave ou ação manual depois do install/update.

## 1. GitHub (Chave SSH + CLI)

Adicione a chave SSH gerada pelo Genesis (`~/.ssh/id_git.pub`) no GitHub e autentique o `gh`:

```bash
cat ~/.ssh/id_git.pub
# Cole em: https://github.com/settings/ssh/new
ssh -T git@github.com
gh auth login
```

## 2. Rex + Tailscale (acesso no iPhone)

O `genesis` já deixa o `rex.service` habilitado no boot com `--tailscale`. Em uma máquina nova, faça só o login único e pareie o iPhone:

```bash
rex server tailscale login
rex server tailscale pair
```

*(Lembre de ter **HTTPS Certificates** ativado em `https://login.tailscale.com/admin/dns` uma vez na tailnet.)*

## 3. CLIs de IA, Cloud e Tarefas

```bash
claude                  # Claude Code (abre fluxo de login)
agy login               # Antigravity CLI
gcloud auth login       # Google Cloud CLI
td auth login           # Todoist CLI
```

## 4. Shell e Histórico

```bash
exec zsh                # recarrega o Zsh com PATH e aliases novos
atuin login && atuin sync   # opcional: sincronizar histórico de comandos
```

## 5. Desktop e Solomon (se aplicável)

- **GNOME (Isle / Vicinae):** faça **logout e login** na sessão gráfica para carregar extensões novas.
- **Orca:** crie os bots no Orca com os mesmos nomes de `~/projects/solomon/bots/` e rode `genesis update desktop` para vincular os `SOUL.md`.
- **Docker:** se acabou de instalar, faça logout/login para aplicar o grupo `docker` sem `sudo`.
