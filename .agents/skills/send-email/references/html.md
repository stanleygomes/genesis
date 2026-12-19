# HTML that works in every email app

- CSS only inline, no `<style>`: Gmail drops it.
- No background color: it breaks the dark theme. Grays and lines in `rgba(120,120,120,…)` work in both.
- One column, up to 580 px wide, system fonts, text of 16 px.
- Always send the plain text version too.
- Escape everything that comes from outside (in Jinja, `autoescape=True`).
- A photo goes inside the email (`cid:`) when its link can expire or needs a login.
- Keep it light: photos up to 640 px wide, JPEG not progressive. The iPhone Mail shows no photo at
  all in an email of 1.5 MB.
- A photo that is missing becomes a link, never a hole.
- Every `<img>` has an `alt`.
