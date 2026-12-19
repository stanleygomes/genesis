---
name: solomon-grocery
description: Records Brazilian supermarket receipts from a photo and keeps the price history of each product in a SQLite database. Use when the user sends a photo of a receipt (cupom, NFC-e), asks whether a shelf price is good compared with what they paid before, or asks about past groceries, stores or spending at the supermarket.
compatibility: Requires Python 3.11+ and, to read photos, an agent that can open images.
---

# Grocery

You read the photo; the script checks the numbers, saves and searches. Run from the folder of this
skill.

| Variable | For |
| --- | --- |
| `SOLOMON_DB` | The shared SQLite database, also read by other skills; photos go to `media/grocery/receipts/` next to it |

The history lives in one shared database. If `SOLOMON_DB` is missing, this is not the machine that
keeps it: **do not create another one**, tell the user.

## Record a receipt

1. List the stores already saved and reuse the same spelling for the same store:
   `python3 scripts/grocery.py query "SELECT DISTINCT store FROM grocery_receipts"`
2. Read the photo. Copy what is printed and never guess a number: if a part is unreadable, ask for
   another photo.
   - The date is day first: `20/11/26` is `2026-11-20`.
   - Weighed items keep the 3 decimals (`0.216`), and `unit_price` is the price per kg.
   - `total` is what was paid. Discounts, summed and positive, go in `discount`.
   - `ean` is the code printed next to the product, or `null`.
3. Save:

```bash
python3 scripts/grocery.py add <photo> <<'JSON'
{"store": "Mercado Exemplo", "date": "2026-11-20", "total": 12.04, "discount": 1.00,
 "items": [
  {"name": "PAO FRANCES KG", "quantity": 0.216, "unit_price": 28.00, "total": 6.05, "ean": "314000"},
  {"name": "LEITE INTEGRAL 1L", "quantity": 1, "unit_price": 6.99, "total": 6.99, "ean": null}
 ]}
JSON
```

Exit 2: nothing was saved and stderr says why. If the numbers do not add up, read those lines of the
photo again and fix them. Never change a number only to make the sum match. Use `--accept` only if
the photo really says so, and tell the user what does not match. Use `--again` only if the user
confirms two equal purchases on the same day.

Answer with store, date, total and number of items.

## Compare a price

Take the product and, if given, the price (from the text or the photo of the shelf label). Search
words in lowercase, without accents. Receipts abbreviate (`BISC.`, `DET.LIQ.`, `QJO`): try short parts of the words.

```bash
python3 scripts/grocery.py query "SELECT r.date, r.store, i.product_name, i.quantity,
  i.unit_price_cents / 100.0 AS unit_price
  FROM grocery_receipt_items i JOIN grocery_receipts r ON r.id = i.receipt_id
  WHERE i.normalized_name LIKE '%cafe%' ORDER BY r.date DESC LIMIT 20"
```

Choose the same product and size. If the size differs, compare per kg or liter and say so; if
nothing matches, say there is no history. Answer with the last price, where and when, and the
difference in percent.

## Other questions

`query` is read-only, so any question about the two tables is safe:

- `grocery_receipts`: `id`, `store`, `date` (YYYY-MM-DD), `total_cents`, `raw_json`, `image_path`.
- `grocery_receipt_items`: `receipt_id`, `product_name`, `normalized_name`, `quantity`,
  `unit_price_cents`, `total_cents`, `ean_code`.

Money is in cents. For spending, sum `grocery_receipts.total_cents`, not the items. Older receipts
may have the same store with different spellings: group them yourself.
