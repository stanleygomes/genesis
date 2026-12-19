# The answers of Pluggy -> the rows that sync.sql records. Cents: positive = spent, negative = received.
def clean: [splits("\\s+") | select(. != "")] | join(" ");
def cents: if . == null then null else (tonumber * 100 | round) end;
def has($re): test($re; "i");
def fee: has("\\b(iof|juros|multa|encargos?|anuidade|tarifa)\\b");
def refund: has("estorno|devolu[cç][aã]o|reembolso|refund|chargeback");
# Leaves the account without being spent: paying the card, own accounts, investing
def not_spend: has("credit card payment|same person|same ownership|mesma titularidade|investment|investimento|pagamento de fatura|pagto fatura|pag(amento)? fatura|fatura (do )?cart|aplica[cç][aã]o|resgate|poupan[cç]a|cdb|tesouro");
def parcel_re: "\\s*[-–]?\\s*(?:(?:parcela|parc\\.?)\\s*)?(?<n>\\d{1,2})\\s*/\\s*(?<of>\\d{1,2})\\s*$";
# The day in Brasilia: UTC-3, without summer time
def local_day: if endswith("Z") then sub("\\.\\d+Z$"; "Z") | fromdate - 10800 | todate[:10]
  elif test("[+-]\\d\\d:?\\d\\d$") then error("date in an unexpected time zone") else .[:10] end;
def nubank_card: .type == "CREDIT" and ([.name, .marketingName, .owner, .bankData.transferNumber | . // ""] | join(" ")
  | has("\\bnu\\s?bank\\b|\\bnu pagamentos\\b|ultravio"));

def parcel($title; $card):
  (.creditCardMetadata // {}) as $m
  | if ($m.installmentNumber | type) == "number" and ($m.totalInstallments | type) == "number" and $m.totalInstallments > 1
    then [$m.installmentNumber, $m.totalInstallments]
    elif $card then ([$title | capture(parcel_re; "i") | [(.n | tonumber), (.of | tonumber)]
      | select(.[0] >= 1 and .[0] <= .[1] and .[1] > 1)] | first) // [null, null]
    else [null, null] end;

def row($account):
  ($account.type == "CREDIT") as $card | (.status // "POSTED") as $status
  # Nubank leaves the open statement PENDING until it closes; in the account, pending stays out
  | select($status == "POSTED" or ($card and $status == "PENDING"))
  | select(.id and .date and .amount != null and (.amount | cents) != 0)
  | (.description // .descriptionRaw // "" | clean | .[:200] | if . == "" then "?" else . end) as $title
  | "\($title) \(.category // "")" as $text | parcel($title; $card) as $parcel
  | (.merchant.name // "" | if . == "" then $title else . end | sub(parcel_re; ""; "i") | clean
    | if . == "" then $title else .[:200] end) as $merchant
  | (if $card then .amount > 0 else .amount < 0 end) as $out
  | { pluggy_id: .id, account_id: $account.id, date: (.date | local_day), title: $title, merchant: $merchant,
      amount: ((.amount | cents | fabs) * (if $out then 1 else -1 end)), n: $parcel[0], of: $parcel[1],
      pending: (if $status == "POSTED" then 0 else 1 end),
      kind: (if $card and $out then (if $parcel[0] then "installment" elif ($title | fee) then "fee" else "purchase" end)
        elif $card then (if ($text | has("pagamento|payment|pagto")) and ($text | refund | not) then "payment" else "credit" end)
        elif $out then (if ($text | not_spend) then "transfer" elif ($title | fee) then "fee" else "purchase" end)
        elif ($text | refund) then "credit" else "income" end) };

{ since: $since,
  items: [.[] | {id, status: (.item.status // "?"), consent: (.item.consentExpiresAt // null | if . then .[:10] else null end),
    investments_ok: (.investments != null)}],
  accounts: [.[] | .id as $item | .accounts[].account | { id, item_id: $item,
    name: (.marketingName // .name // "conta" | .[:80]), type: (.type // ""), subtype: (.subtype // ""),
    number: (.number // "" | tostring | .[-4:]), nubank_card: (if nubank_card then 1 else 0 end), balance: (.balance | cents),
    credit_limit: (.creditData.creditLimit | cents), available: (.creditData.availableCreditLimit | cents) }],
  transactions: [.[].accounts[] | .account as $a | .transactions[] | row($a)],
  investments: [.[] | .id as $item | .investments // [] | .[] | select(.id and ((.balance | cents) // 0) > 0) | {
    id, item_id: $item, name: ([.name, .code, "Investimento"] | map(select(. // "" | . != "")) | first | .[:120]), code: (.code // "" | .[:40] | if . == "" then null else . end),
    type: (.type // "OTHER" | .[:40]), subtype: .subtype, balance: (.balance | cents), quantity,
    unit: (.value | cents), profit: (.profit | cents), status }] }
