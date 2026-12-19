# Rules of the email

- CSS only inline, no `<style>` and no background: Gmail and the iPhone Mail drop the first, and a
  background breaks the dark theme.
- The photo goes **inside** the email (`cid:`): the links of Instagram expire in days.
- Keep the photos light (640 px, baseline JPEG). With 1.5 MB the iPhone Mail showed no photo at all.
- The part with the photos declares `type="text/html"`: without it the iPhone Mail shows only one.
- A photo that could not be downloaded becomes a link to the post, never a hole.
- Only the first photo of each post; the others are counted (`+3 fotos`).

Variables: `meta` and `posts` (`username`, `full_name`, `url`, `type`, `img`, `more`, `ago`,
`text`, `likes`).

After a change, check the result with the offline preview of `SKILL.md`.
