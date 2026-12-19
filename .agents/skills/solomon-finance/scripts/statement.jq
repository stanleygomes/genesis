# Lines of the CSV of Nubank -> rows, or an error that says which line is wrong. Cents: positive = spent.
def refuse($i; $what): error("line \($i + 2): \($what)");
def cents: gsub("R\\$|\\s| "; "") | (test("^[-−]")) as $minus | sub("^[-−+]"; "")
  | if test(",") then gsub("\\."; "") | sub(","; ".") else . end
  | if test("^\\d+(\\.\\d{1,2})?$") then (tonumber * 100 | round) * (if $minus then -1 else 1 end) else null end;
if length > 5000 then error("more than 5000 lines") else . end
| [to_entries[] | .key as $i | .value | map_values((. // "") | gsub("^\\s+|\\s+$"; ""))
  | select(.date + .title + .amount != "")
  | if (.date | test("^\\d{4}-\\d\\d-\\d\\d$") and (try ((strptime("%Y-%m-%d") | mktime | todate[:10]) == .) catch false)) then .
    else refuse($i; "invalid date") end
  | if (.title | length) < 1 or (.title | length) > 200 or (.title | test("[\\n\\r]")) then refuse($i; "invalid title") else . end
  | (.amount | cents) as $cents | if $cents == null then refuse($i; "invalid amount") else . end
  | ([.title | capture("\\s*-\\s*Parcela\\s+(?<n>\\d+)\\s*/\\s*(?<of>\\d+)\\s*$"; "i")] | first) as $parcel
  | { date, title, merchant: (.title as $t | $t | sub("\\s*-\\s*Parcela\\s+\\d+\\s*/\\s*\\d+\\s*$"; ""; "i") | if . == "" then $t else . end), amount: $cents,
      kind: (if $cents < 0 then (if .title | ascii_downcase | startswith("pagamento") then "payment" else "credit" end)
        elif $parcel then "installment" elif .title | test("\\b(iof|juros|multa|encargos?|anuidade|tarifa)\\b"; "i") then "fee" else "purchase" end) }
    + (if $cents >= 0 and $parcel then {n: ($parcel.n | tonumber), of: ($parcel.of | tonumber)} else {n: null, of: null} end)
  | .ident = "nubank|\(.date)|\(.title)|\(.amount)" ]
| if any(.kind != "payment") then . else error("no spending in the file") end
# Two equal coffees on the same day are two purchases: the key has the number of the repetition
| reduce .[] as $r ({seen: {}, rows: []}; .seen[$r.ident] += 1 | .rows += [$r + {ident: "\($r.ident)|\(.seen[$r.ident])"}])
| .rows
