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

## 4. Agentes de IA (playbook `agents`)

**Gmail e Agenda** (`gwscli`), uma vez por máquina:

1. Crie o acesso na configuração pessoal do Google Cloud, com **Desktop app** e **Use this client for an AI-powered agent** marcados, e baixe o JSON:
   `https://console.cloud.google.com/auth/overview/personal?apis=ws,wsmcp,tasksmcp&clientType=desktop&isAgent=true`
2. Registre (responda `Y`) e faça o login no navegador. Ele lê o email, sem enviar nem apagar, e lê e escreve na agenda:

```bash
gwscli auth setup --oauth_client_file=<arquivo.json>
gwscli auth login "gmail search_threads" "gmail get_thread" "gmail get_message" calendar
gwscli auth status      # confere
```

3. Apague o JSON baixado: o `gwscli` já guardou o que precisa. Nunca coloque ele num repositório.

**Memória compartilhada:** adicione a chave pública da máquina só no usuário da IA do servidor e rode uma vez:

```bash
MEMORY_HOST=<host SSH do servidor> genesis update agents
```

## 5. Shell e Histórico

```bash
exec zsh                # recarrega o Zsh com PATH e aliases novos
atuin login && atuin sync   # opcional: sincronizar histórico de comandos
```

## 6. Desktop e Solomon (se aplicável)

- **GNOME (Isle / Vicinae):** faça **logout e login** na sessão gráfica para carregar extensões novas.
- **Docker:** se acabou de instalar, faça logout/login para aplicar o grupo `docker` sem `sudo`.
