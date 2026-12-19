# Format of news.json

```json
{"raw": {
  "day": "2026-11-23",
  "newsletters": [{
    "key": "thenews", "name": "the news", "subject": "...", "date": "2026-11-23T09:09:41+00:00",
    "url": "https://thenewscc.beehiiv.com/p/23-11-2026",
    "items": [{"section": "Mundo", "title": "...", "links": ["https://..."], "sources": ["NPR"]}]}],
  "hacker_news": [{
    "id": "50614249", "title": "...", "url": "https://...", "domain": "ladybird.org",
    "hn_url": "https://news.ycombinator.com/item?id=50614249", "points": 2474, "comments": 748}],
  "markets": [{
    "symbol": "^BVSP", "label": "Ibovespa", "name": "IBOVESPA", "currency": "BRL", "last": 150000.5,
    "previous_close": 149000.1, "change_pct": 0.67, "market_time": "2026-11-23T20:00:00+00:00",
    "series": [{"date": "2026-11-23", "close": 150000.5}]}],
  "indicators": [{"key": "selic", "label": "Selic", "unit": "%", "period": "daily", "value": 13.5, "date": "2026-11-23"}],
  "weather": null},
 "ai": {
  "headline": "One sentence about the day.",
  "highlights": {"thenews": ["..."], "akita": ["..."]},
  "items": {"thenews-2026-11-23-1": "Summary of the first item."},
  "tech": {"hn-50614249": {"comment": "...", "verdict": "vale ler"}}},
 "errors": ["email: ..."]}
```

- `key` is `deschamps`, `thenews` or `akita`. The id of an item is `<key>-<day of its edition>-<position from 1>`.
- `tech` has only the chosen stories, the most important first.
- A source that failed stays as an empty list, with one line in `errors`.
