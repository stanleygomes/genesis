#!/usr/bin/env bash
# Managed by genesis (role github_app). Uses GitHub as a GitHub App (name[bot]),
# with tokens that last 1 hour. One script, three jobs:
#   gh <args>                   (link to this file) the real gh, with a token of the App
#   gh-app.sh git-credential    git credential helper for https://github.com
#   gh-app.sh token owner/name  a token for that repository only, for another user
# Needs, in ~/.config/github-app: client-id and key.pem, or only token-user: the
# user that has them and may be asked for tokens with sudo (role ai_user).
# read-only-repos, next to the key: repositories whose "token" cannot write.
set -euo pipefail

config="${GITHUB_APP_CONFIG:-$HOME/.config/github-app}"
real_gh=/usr/bin/gh

b64url() { openssl base64 -A | tr '+/' '-_' | tr -d '='; }

# The token goes through stdin: in the arguments, any user could see it with ps.
api() {  # api METHOD PATH TOKEN [BODY]
  curl -fsS -m 15 -X "$1" -H 'Accept: application/vnd.github+json' -K - ${4:+-d "$4"} \
    "https://api.github.com$2" <<<"header = \"Authorization: Bearer $3\""
}

# app_token [owner/name] [BODY]: token of the installation that has the repository
app_token() {
  local now unsigned jwt id=""
  if [ -f "$config/token-user" ]; then
    local owner
    [ -n "${1:-}" ] || return 1
    owner="$(cat "$config/token-user")"
    sudo -n -u "$owner" "$(getent passwd "$owner" | cut -d: -f6)/.local/bin/gh-app.sh" token "${1:-}"
    return
  fi
  now="$(date +%s)"
  unsigned="$(printf '{"alg":"RS256","typ":"JWT"}' | b64url).$(
    printf '{"iat":%d,"exp":%d,"iss":"%s"}' $((now - 60)) $((now + 540)) \
      "$(tr -d '[:space:]' <"$config/client-id")" | b64url)"
  jwt="$unsigned.$(printf '%s' "$unsigned" | openssl dgst -sha256 -sign "$config/key.pem" -binary | b64url)"
  if [[ "${1:-}" =~ ^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$ ]]; then
    id="$(api GET "/repos/$1/installation" "$jwt" 2>/dev/null | jq -r '.id // empty')" || id=""
  fi
  # No repository, or the App is not in it (a public one): any installation will do
  [ -n "$id" ] || [ -n "${2:-}" ] || id="$(api GET /app/installations "$jwt" | jq -r '.[0].id // empty')"
  [ -n "$id" ] || return 1
  api POST "/app/installations/$id/access_tokens" "$jwt" "${2:-}" | jq -er .token
}

repo_token() {
  local repo="${1,,}" body
  [[ "$repo" =~ ^[a-z0-9_.-]+/[a-z0-9_.-]+$ ]] || { echo "usage: gh-app.sh token owner/name" >&2; exit 1; }
  body="{\"repositories\":[\"${repo#*/}\"]"
  if grep -qixF "$repo" "$config/read-only-repos" 2>/dev/null; then
    body+=',"permissions":{"contents":"read","metadata":"read"}'
  fi
  app_token "$repo" "$body}"
}

git_credential() {
  local key value host="" path="" token
  [ "${1:-}" = get ] || exit 0
  while IFS='=' read -r key value && [ -n "$key" ]; do
    case "$key" in
      host) host="$value" ;;
      path) path="${value%.git}" ;;
    esac
  done
  [ "$host" = github.com ] || exit 0
  token="$(app_token "$path")" || exit 0
  printf 'username=x-access-token\npassword=%s\n' "$token"
}

run_gh() {
  local repo="${GH_REPO:-}" prev="" arg url
  if [ -z "${GH_TOKEN:-}${GITHUB_TOKEN:-}" ]; then
    for arg in "$@"; do
      case "$prev" in -R | --repo) repo="$arg" && break ;; esac
      case "$arg" in
        --repo=*) repo="${arg#*=}" && break ;;
        -R?*) repo="${arg#-R}" && repo="${repo#=}" && break ;;
      esac
      prev="$arg"
    done
    if [ -z "$repo" ]; then
      url="$(git remote get-url origin 2>/dev/null || true)"
      [[ "$url" != *github.com[:/]* ]] || repo="${url#*github.com[:/]}"
    fi
    if GH_TOKEN="$(app_token "${repo%.git}")"; then export GH_TOKEN; else unset GH_TOKEN; fi
  fi
  exec "$real_gh" "$@"
}

case "${1:-}" in
  git-credential) git_credential "${2:-}" ;;
  token) repo_token "${2:-}" ;;
  *) run_gh "$@" ;;
esac
