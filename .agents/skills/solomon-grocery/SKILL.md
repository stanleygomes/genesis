---
name: solomon-grocery
description: Records Brazilian supermarket receipts from a photo and keeps the price history of each product. Use when the user sends a photo of a receipt (cupom, NFC-e), asks whether a shelf price is good compared with what they paid before, or asks about past groceries, stores or spending at the supermarket.
compatibility: Requires the sqlite3 command, SOLOMON_DB pointing to the shared database and, to read photos, an agent that can open images.
---

# Grocery

The rules of the database are in the `solomon-database` skill. Here, `DB` is
`sqlite3 -bail -cmd '.timeout 30000' "file:${SOLOMON_DB:?}?mode=rw"`. Scripts read their JSON from the current
folder: work in a temporary one.

## Record a receipt

1. List the stores and reuse the same spelling: `SELECT DISTINCT store FROM grocery_receipts`.
2. Read the photo. Copy what is printed and never guess a number: if a part is unreadable, ask for another
   photo. The date is day first: `20/11/26` is `2026-11-20`.
3. Copy the photo to `media/grocery/receipts/<date>-<store>.jpg`, next to the database (never over another file), and
   write `receipt.json`:

```json
{"store": "Mercado Exemplo", "date": "2026-11-20", "total": 12.04, "discount": 1.00,
 "photo": "grocery/receipts/2026-11-20-mercado-exemplo.jpg",
 "items": [
  {"name": "PÃO FRANCÊS KG", "search": "pao frances kg", "quantity": 0.216, "unit_price": 28.00, "total": 6.05, "ean": "314000"},
  {"name": "LEITE INT. 1L", "search": "leite int 1l", "quantity": 1, "unit_price": 6.99, "total": 6.99, "ean": null}
 ]}
```

   - `total` of the receipt is what was paid. `discount` is the sum of the discounts, positive.
   - `search` is the name in lowercase, without accents or punctuation.
   - Weighed items keep the 3 decimals, and `unit_price` is the price per kg. `ean` is the printed code.
4. Run `DB < <this skill>/scripts/save.sql`. If the numbers do not add up, it saves nothing and says why: read
   those lines of the photo again. Never change a number only to make the sum match. Add `"accept": true` only
   if the photo really says so, and tell the user what does not match; `"again": true` only if the user confirms
   two equal purchases on the same day.
5. Answer with store, date, total and number of items.

## Compare a price

Receipts abbreviate (`BISC.`, `QJO`): try short parts of the words, in lowercase and without accents.

```sql
SELECT r.date, r.store, i.product_name, i.quantity, i.unit_price_cents / 100.0 AS unit_price
FROM grocery_receipt_items i JOIN grocery_receipts r ON r.id = i.receipt_id
WHERE i.normalized_name LIKE '%cafe%' ORDER BY r.date DESC LIMIT 20;
```

Choose the same product and size. If the size differs, compare per kg or liter and say so. Nothing matches: say
there is no history. Answer with the last price, where and when, and the difference in percent.

For spending, sum `grocery_receipts.total_cents`, not the items. Older receipts may have the same store with
different spellings.
