# numbers.json and reading.json -> what the template needs, with the names of the bank made readable:
# 'Shopee *Closetinfantil' -> 'Closetinfantil (Shopee)'. Only for showing: the database keeps the original.
def plain: explode | map(if . >= 224 and . <= 229 then 97 elif . == 231 then 99 elif . >= 232 and . <= 235 then 101 elif . >= 236 and . <= 239 then 105
  elif . == 241 then 110 elif . >= 242 and . <= 246 then 111 elif . >= 249 and . <= 252 then 117 else . end) | implode;
def lower: ascii_downcase | explode | map(if . >= 192 and . <= 222 and . != 215 then . + 32 else . end) | implode;
def upper: ascii_upcase | explode | map(if . >= 224 and . <= 254 and . != 247 then . - 32 else . end) | implode;
def fold: lower | plain;
def trim: sub("^\\s+"; "") | sub("\\s+$"; "");
def small: IN("de", "da", "do", "das", "dos", "e", "em", "a", "o", "no", "na");
def gateways: ["mp", "mlp", "pg", "dl", "ifd", "pag", "pagseguro", "ec", "zp", "pp", "sumup"];
def markets: {shopee: "Shopee", mercadolivre: "Mercado Livre", ml: "Mercado Livre"};
def brands: [["metlife", "MetLife"], ["google one", "Google One"], ["google g1ai", "Google One"], ["youtube", "YouTube"], ["ifood", "iFood"],
  ["nupay", "NuPay"], ["nutag", "NuTag"]];
def title: [splits("\\s+") | select(. != "")] | to_entries | map(.key as $i | .value | fold as $low
    | if $i > 0 and ($low | small) then $low
      elif length <= 3 and test("^\\p{L}+$") and (($low | test("[aeiouy]") | not) or (. == upper and ($low | small | not))) then upper
      else split("-") | map((.[:1] | upper) + (.[1:] | lower)) | join("-") end)
  | join(" ") | reduce brands[] as $b (.; gsub("\\b\($b[0])\\b"; $b[1]; "i"));
# The bank cuts at 22 characters: the last word is half a word
def uncut($raw): split(" ") as $w | if ($raw | length) < 22 or ($w | length) < 2 or ($raw | endswith($w[-1]) | not) then .
  elif $w[-2] | fold | small then . + "…" else $w[:-1] | join(" ") end;
def readable:
  ([splits("\\s+") | select(. != "")] | join(" ")) as $raw
  | ($raw | index("*")) as $star | (if $star then [$raw[:$star], $raw[$star + 1:]] | map(trim) else [$raw, ""] end) as [$head, $tail]
  | ($head | fold) as $key | ($tail | fold | gsub(" "; "")) as $t
  | (if $star == null then [$raw, ""] elif $tail == "" then [$head, ""]
     elif gateways | index($key) then [$tail, ""]
     elif markets[$key] then (if ($t | startswith($key)) or ($key | startswith($t)) then [markets[$key], ""] else [$tail, markets[$key]] end)
     else [$head, ""] end) as [$name, $market]
  | $name
  | sub("^google g1ai\\w*$"; "Google One"; "i") | sub("^google youtube mus\\w*$"; "YouTube Music"; "i") | sub("\\s*-\\s*nupay$"; ""; "i")
  | sub("\\s*\\bparc\\.?\\s*\\d{1,2}$"; ""; "i") | sub("[\\s,]+(ltda|s\\.?\\s?/?a|me|eireli)\\.?$"; ""; "i")
  | sub("^yelumseg$"; "Yelum Seguros"; "i")
  | uncut($raw)
  | [splits(" ") | sub("^(?<a>\\w{3,}?)(?<b>varejista|supermercados?|alimentos|comercio|farma)$"; "\(.a) \(.b)"; "i")] | join(" ")
  | (split("-") | map(trim)) as $p | if ($p | length) == 2 and ($p[0] | fold) == ($p[1] | fold) then $p[0] else . end
  | gsub("\\*"; " ") | gsub("^[ -]+|[ -]+$"; "") | title | if . == "" then "?" else . end
  | if $market != "" then "\(.) (\($market))" else . end;
# "Bill · Installment" was written by the user: it is readable already
def clear: if contains(" · ") then . else readable end;
def names: map(.name |= clear);
def product: [splits(" ")] | map((.[:1] | upper) + (.[1:] | lower)) | join(" ");

.[1] as $reading | .[0]
| .reading = ({headline: "", why: "", cut: null} + $reading)
| .extra_incomes |= names | .other_payments |= map(.payees |= names)
| .outlook.installments |= names | .outlook.months |= map(.ending |= names)
| if .outlook.relief then .outlook.relief.freed_by |= map(clear) else . end
| .card_data = .card | del(.card) | if .card_data then .card_data |= (.top |= names | .habits |= names | .plans |= names | .subscriptions |= names | .biggest |= names
    | if .before then .before |= (.rises |= names | .new |= names | .gone |= names) else . end) else . end
| if .grocery then .grocery.stores |= names else . end
| if .grocery.receipts then .grocery.receipts |= (.priciest |= map(.name |= product) | .frequent |= map(.name |= product) | .moves |= map(.name |= product)) else . end
