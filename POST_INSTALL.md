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

**Email** (`resend`), uma vez por máquina que envia:

1. Crie a conta grátis em `https://resend.com` **com o email que vai receber**: sem domínio próprio, o Resend só entrega nele.
2. Em `https://resend.com/api-keys`, crie uma chave com a permissão **Sending access**: ela só envia, não lê nem administra nada.
3. Rode e cole a chave quando ele pedir. Não passe a chave no comando, pra ela não ficar no histórico do terminal:

```bash
resend login
```

**Memória compartilhada:** adicione a chave pública da máquina só no usuário da IA do servidor e rode uma vez:

```bash
MEMORY_HOST=<host SSH do servidor> genesis update agents
```

## 5. Shell e Histórico

```bash
exec zsh                # recarrega o Zsh com PATH e aliases novos
atuin login && atuin sync   # opcional: sincronizar histórico de comandos
```

## 6. Desktop (se aplicável)

- **GNOME (Isle / Vicinae):** faça **logout e login** na sessão gráfica para carregar extensões novas.
- **Docker:** se acabou de instalar, faça logout/login para aplicar o grupo `docker` sem `sudo`.

## 7. Servidor do Solomon (playbook `solomon`, só na VPS)

`vps` é o host SSH com sudo; `vps-ia`, o do usuário das IAs.

**VPS nova, antes do playbook:** restaure do backup o `/etc/genesis/solomon.yml`, o `.env` e as chaves. Sem o primeiro, o playbook não faz nada.

**Google Drive do backup:** rode do seu computador, responda `n` pra Shared Drive e reinicie o serviço:

```bash
ssh -t -L 53682:127.0.0.1:53682 vps sudo -u backrest rclone --config /var/lib/backrest/rclone.conf config reconnect gdrive:
ssh vps sudo systemctl restart backrest
```

**Senha do backup:** guarde uma cópia de `/etc/backrest/repo-password` num gerenciador de senhas. Sem ela não dá pra restaurar.

**IAs do servidor:** o login é só no usuário delas:

```bash
ssh -t vps-ia claude
ssh -t vps-ia agy
```

**Painéis:** abra o túnel e acesse no navegador:

```bash
ssh -N -L 8090:127.0.0.1:8090 vps   # Beszel: http://127.0.0.1:8090 (login em /etc/beszel/hub.env)
ssh -N -L 9898:127.0.0.1:9898 vps   # Backrest: http://127.0.0.1:9898 (admin, senha em /etc/backrest/admin-password)
```

**Logins do app** (WhatsApp, YouTube, Google): no README do repositório do Solomon.
