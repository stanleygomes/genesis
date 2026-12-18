#!/usr/bin/env bash
# Roda o gitleaks com as regras do repo (.gitleaks.toml). Falha fechada: sem
# gitleaks, bloqueia.
#   scan.sh --staged            # pre-commit
#   scan.sh --log-opts=<range>  # pre-push
set -euo pipefail

root="$(git rev-parse --show-toplevel)"
bin="$(command -v gitleaks || echo "$HOME/.local/bin/gitleaks")"

if [[ ! -x $bin ]]; then
  echo "❌ gitleaks não instalado: commit/push bloqueado (rode o genesis, role git)" >&2
  exit 1
fi

exec "$bin" git "$@" --config "$root/.gitleaks.toml" --redact --no-banner --log-level warn "$root"
