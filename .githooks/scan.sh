#!/usr/bin/env bash
# Roda o gitleaks com as regras do repo (.gitleaks.toml) e, se existir, com as
# regras pessoais de fora do git. Falha fechada: sem gitleaks, bloqueia.
#   scan.sh --staged            # pre-commit
#   scan.sh --log-opts=<range>  # pre-push
set -euo pipefail

root="$(git rev-parse --show-toplevel)"
private="${GENESIS_GITLEAKS_PRIVATE:-$HOME/.config/genesis/gitleaks-private.toml}"
bin="$(command -v gitleaks || echo "$HOME/.local/bin/gitleaks")"

if [[ ! -x $bin ]]; then
  echo "❌ gitleaks não instalado: commit/push bloqueado (rode o genesis, role git)" >&2
  exit 1
fi

"$bin" git "$@" --config "$root/.gitleaks.toml" --redact --no-banner --log-level warn "$root"

if [[ -f $private ]]; then
  "$bin" git "$@" --config "$private" --redact --no-banner --log-level warn "$root"
else
  echo "⚠️  sem $private: termos pessoais não conferidos" >&2
fi
