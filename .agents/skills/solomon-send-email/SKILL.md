---
name: solomon-send-email
description: Sends an email to the user with the Resend CLI, with a key that can only send. Use when the user asks to receive something by email, or when another skill or script needs to send one.
compatibility: Requires the Resend CLI (resend), logged in with a sending key.
---

# Send an email

```bash
resend emails send --json --dry-run \
  --from "Name <onboarding@resend.dev>" --to <address> \
  --subject "Subject" --html-file page.html --text-file page.txt
```

1. Run with `--dry-run`, then without it.
2. The result is `{"id": ...}`. Only then say that it was sent.

- **Recipient:** only the user, at the address they give or the one in `EMAIL_TO`. From
  `onboarding@resend.dev` Resend delivers only to the owner of the account; another recipient needs a
  verified domain and an explicit request.
- **Never** print the key, read `~/.config/resend/` or pass `--api-key`. Not logged in? Ask the user
  to run `resend login` (POST_INSTALL.md of genesis).
- The free plan has 100 emails a day, and Resend keeps what was sent for 30 days: no passwords,
  documents or bank data in an email, unless the user asked for that
  email knowing it.
- Photo inside the body: `--attachment "photo.jpg;cid=photo"` and `<img src="cid:photo">`. Many
  photos, or a script: `--attachments-file`, a JSON list of `filename`, `content` (base64),
  `content_type` and `content_id`.

Writing HTML? Read [references/html.md](references/html.md) first. For domains, templates and
everything else of the CLI, use the `resend-cli` skill.
