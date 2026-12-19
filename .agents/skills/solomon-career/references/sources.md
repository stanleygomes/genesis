# Where to look

One page at a time, with 6 to 12 seconds between requests. HTTP 403 or 999 means stop with that site today; 429,
wait 30 seconds and try once. `scrapling` is
`scrapling extract get "<url>" page.md --impersonate chrome`.

- **LinkedIn**, without login, 10 jobs a page (`start=0`, `10`, `20`), from the last 24 hours (`f_TPR=r86400`;
  `r604800` is a week):
  `https://www.linkedin.com/jobs-guest/jobs/api/seeMoreJobPostings/search?keywords=<term>&location=<city, state, country>&f_TPR=r86400&start=0`.
  Remote in Brazil: `geoId=106057199&f_WT=2` in place of `location`. Description:
  `https://www.linkedin.com/jobs-guest/jobs/api/jobPosting/<id>`. Use only a few terms: the volume must stay low.
- **Companies** with a slug in `career_companies`, with `curl -s` and `jq`:
  - `greenhouse_slug`: `https://boards-api.greenhouse.io/v1/boards/<slug>/jobs?content=true`
  - `lever_slug`: `https://api.lever.co/v0/postings/<slug>?mode=json`
  - `gupy_slug`: `https://<slug>.gupy.io/`, with `scrapling`
- **Local board** of Uberlândia: `https://uberlandiainovadora.com.br/vagas`, with `scrapling`.
- **Remotive:** `https://remotive.com/api/remote-jobs?category=software-dev`, at most 4 times a day. Only jobs open to
  Brazil, Latin America or worldwide.

The `key` is `linkedin:<id>`, `greenhouse:<slug>:<id>`, `lever:<slug>:<id>`, `gupy:<slug>:<id>`, `inovadora:<id>` or
`remotive:<id>`.
