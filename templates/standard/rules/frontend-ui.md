---
description: UI/UX preview, control uniformity, screenshot verification, and anti-CLS guidelines for frontend work
trigger: glob
paths:
  - "**/*.tsx"
  - "**/*.jsx"
  - "**/*.vue"
  - "**/*.svelte"
  - "**/*.astro"
  - "**/*.html"
  - "**/*.css"
  - "**/*.scss"
  - "**/*.less"
---

# Frontend UI & UX Rules

- Provide/request screenshots when working on visual issues.
- For non-trivial UI/UX proposals (especially multi-state banners, cards, or
  modals), render interactive/HTML visual previews covering all key states
  (normal, degraded/warning, error/offline; desktop + mobile when applicable)
  before implementing rather than relying on prose-only descriptions.
- Keep action controls visually uniform within the same UI bar or card (e.g.
  all text pill buttons or all icon buttons — avoid mixing icon-only controls
  like `×` with text buttons).
- Avoid refresh/polling layout shift (CLS): keep loaded data mounted
  (stale-while-revalidate) during manual refreshes and background polling
  instead of swapping back to skeletons, and reserve matching `min-height` on
  initial loading skeletons so container heights stay stable on first load.
