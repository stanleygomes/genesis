#!/bin/sh
# Reads: month [YYYY-MM] · today · report (numbers.json + reading.json -> report.html and report.pdf)
# Downloads: pluggy [days] -> pluggy.json · Writes: sync · statement FILE.csv · categories · payslip FILE.pdf · saved
# The files are read and left in the current folder.
set -eu
umask 077
here=$(cd "$(dirname "$0")" && pwd)
db() { mode=$1; shift; sqlite3 -bail -cmd '.timeout 30000' "file:${SOLOMON_DB:?}?mode=$mode" "$@"; }
media=$(dirname "${SOLOMON_DB:?}")/media
fail() { echo "$1" >&2; exit 2; }

numbers() {  # $1: month or empty
  case $1 in ''|[0-9][0-9][0-9][0-9]-[0-9][0-9]) ;; *) fail "the month is YYYY-MM" ;; esac
  { [ -z "$1" ] || printf ".param set :month \"'%s'\"\n" "$1"; cat "$here/base.sql" "$here/$2.sql"; } | db ro
}

# Where the copy of $1 goes in media/finance/$2 (never over a different file), and the copy itself
place() {
  name=$(basename "$1")
  if [ -e "$media/finance/$2/$name" ] && ! cmp -s "$1" "$media/finance/$2/$name"; then name=$(sha256sum "$1" | cut -c1-8)-$name; fi
  echo "finance/$2/$name"
}
keep() { mkdir -p "$(dirname "$media/$2")"; [ -e "$media/$2" ] || cp "$1" "$media/$2"; }

pluggy() {  # $1: days back (default: since the last sync, minus 10 days; the first time, 90)
  api=https://api.pluggy.ai
  : "${FINANCE_PLUGGY_CLIENT_ID:?}" "${FINANCE_PLUGGY_CLIENT_SECRET:?}" "${FINANCE_PLUGGY_ITEM_IDS:?}"
  case ${1:-} in *[!0-9]*) fail "days is a number" ;; esac
  since=$(db ro "SELECT COALESCE(date('now', 'localtime', '-${1:-x} days'), (SELECT date(substr(value, 1, 10), '-10 days')
    FROM settings WHERE scope = 'finance' AND key = 'pluggy_last_sync'), date('now', 'localtime', '-90 days'))")
  work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
  # The secrets go by stdin and by a private file: never in the arguments, which other users can see
  jq -n '{clientId: env.FINANCE_PLUGGY_CLIENT_ID, clientSecret: env.FINANCE_PLUGGY_CLIENT_SECRET}' |
    curl -sS --fail --max-time 60 -H 'Content-Type: application/json' -d @- "$api/auth" |
    jq -er '"X-API-KEY: " + .apiKey' > "$work/key" || fail "Pluggy did not accept the credentials"
  get() { curl -sS --fail --max-time 60 --retry 2 -H "@$work/key" "$api$1"; }
  for item in $(echo "$FINANCE_PLUGGY_ITEM_IDS" | tr ',' ' '); do
    get "/items/$item" > "$work/item"
    get "/accounts?itemId=$item" > "$work/accounts"
    : > "$work/with_transactions"
    for account in $(jq -r '.results[].id' "$work/accounts"); do
      next="?accountId=$account&dateFrom=$since"; pages=0; : > "$work/pages"
      while [ -n "$next" ]; do
        pages=$((pages + 1)); [ $pages -le 200 ] || fail "too many pages"
        case $next in \?*) ;; *) fail "unexpected cursor" ;; esac
        get "/v2/transactions$next" > "$work/page"
        cat "$work/page" >> "$work/pages"; next=$(jq -r '.next // ""' "$work/page")
      done
      jq -s --arg id "$account" --slurpfile a "$work/accounts" \
        '{account: ($a[0].results[] | select(.id == $id)), transactions: map(.results[]?)}' "$work/pages" >> "$work/with_transactions"
    done
    # Without the investments the rest is still good
    page=1; total=1; : > "$work/investments"
    while [ $page -le "$total" ]; do
      get "/investments?itemId=$item&page=$page&pageSize=500" > "$work/page" || { echo null > "$work/investments"; echo "no investments" >&2; break; }
      cat "$work/page" >> "$work/investments"; total=$(jq -r '.totalPages // 1' "$work/page"); page=$((page + 1))
    done
    jq -n --arg id "$item" --slurpfile i "$work/item" --slurpfile a "$work/with_transactions" --slurpfile v "$work/investments" \
      '{id: $id, item: $i[0], accounts: $a, investments: (if $v == [null] or ($v | last) == null then null else [$v[].results[]?] end)}' >> "$work/all"
  done
  jq -s --arg since "$since" -f "$here/pluggy.jq" "$work/all" > "$work/out"
  mv "$work/out" pluggy.json
  jq -r '"since \(.since)", (.transactions | group_by(.kind)[] | "\(.[0].kind): \(length)"), (.items[] | "item \(.id[:8]): \(.status)")' pluggy.json
}

statement() {
  [ "$(wc -c < "$1")" -le 1000000 ] || fail "refused: more than 1 MB"
  iconv -f UTF-8 -t UTF-8 "$1" > /dev/null 2>&1 || fail "refused: not UTF-8 text"
  [ "$(head -n 1 "$1" | tr -d '\r\357\273\277 ' | tr 'A-Z' 'a-z')" = date,title,amount ] || fail "refused: the first line is not the one of Nubank (date,title,amount)"
  work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
  tail -n +2 "$1" | tr -d '\r' > "$work/lines.csv"
  # Any warning (a line with more or less columns) refuses the file
  sqlite3 -bail :memory: 'CREATE TABLE c (date TEXT, title TEXT, amount TEXT)' '.mode csv' ".import '$work/lines.csv' c" \
    '.mode json' 'SELECT * FROM c ORDER BY rowid' > "$work/raw" 2> "$work/warnings"
  [ ! -s "$work/warnings" ] || fail "refused: $(head -n 1 "$work/warnings" | sed 's/.*lines.csv/line/')"
  [ -s "$work/raw" ] || fail "refused: no lines"
  jq -f "$here/statement.jq" "$work/raw" > "$work/rows" 2> "$work/warnings" || fail "refused: $(sed 's/^jq: error.*): //' "$work/warnings")"
  jq -r '.[].ident' "$work/rows" | while IFS= read -r line; do printf %s "$line" | sha256sum | cut -c1-64; done > "$work/keys"
  path=$(place "$1" statements)
  jq -n --slurpfile r "$work/rows" --rawfile k "$work/keys" --arg name "$(basename "$1")" --arg sha "$(sha256sum "$1" | cut -c1-64)" \
    --arg media "$path" --argjson bytes "$(wc -c < "$1")" '($k | split("\n")) as $k | {sha256: $sha, filename: $name, media: $media, bytes: $bytes,
      rows: [$r[0] | to_entries[] | .value + {key: $k[.key]} | del(.ident)]}' > statement.json
  db rw < "$here/statement.sql"; keep "$1" "$path"
}

payslip() {
  [ "$(head -c 5 "$1")" = %PDF- ] || fail "refused: not a PDF"
  path=$(place "$1" payslips)
  jq --arg name "$(basename "$1")" --arg sha "$(sha256sum "$1" | cut -c1-64)" --arg media "$path" --argjson bytes "$(wc -c < "$1")" \
    '. + {sha256: $sha, filename: $name, media: $media, bytes: $bytes}' payslip.json > payslip.full.json
  db rw < "$here/payslip.sql"; keep "$1" "$path"
}

report() {
  jq -s -f "$here/names.jq" numbers.json reading.json > report.json
  jinja2 --strict "$here/../assets/report.html" report.json > report.html
  weasyprint -q -s "$here/../assets/print.css" report.html report.pdf
  echo "$PWD/report.pdf"
}

cmd=${1:-}; [ $# -eq 0 ] || shift
case $cmd in
  month) numbers "${1:-$(db ro "SELECT MAX(bill) FROM finance_statements")}" month ;;
  today) numbers '' today ;;
  pluggy) pluggy "${1:-}" ;;
  sync) pluggy "${1:-}" > /dev/null; db rw < "$here/sync.sql" ;;
  statement) statement "${1:?which file?}" ;;
  categories) db rw < "$here/categories.sql" ;;
  payslip) payslip "${1:?which file?}" ;;
  report) report ;;
  saved)
    month=$(jq -er .month numbers.json); cp report.pdf "relatorio-fatura-$month.pdf"; mkdir -p "$media/finance/reports"
    mv "relatorio-fatura-$month.pdf" "$media/finance/reports/"; db rw < "$here/saved.sql"; echo "$media/finance/reports/relatorio-fatura-$month.pdf" ;;
  *) sed -n '2,4s/^# //p' "$0"; exit 2 ;;
esac
