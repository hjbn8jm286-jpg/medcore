# Reviewed question localization candidate (2026-11-21)

Staged only. Does not replace the shipped JSON, change Mac MedCore, modify a public question, or write a database.

- Chapter 0, TCM sixth edition 9787524703235, IDs 573/575: English, French, Japanese, and Traditional Chinese. Both are definition prompts, with reviewed localized reference answers and explanations; original textbook references point to electronic p. 11. Terminology citations are not substitute textbook references.
- Urinary anatomy sixth edition 9787524700302, IDs 242/243/245: Arabic, five options in original order and textbook-based supplemental explanations explicitly labeled as such. Original Chinese records have no explanation. Exact existing anchor pages: 99, 100, 103. Four other Arabic drafts stay outside the candidate; proposed Chinese/English explanations are not applied.
- Previous 35 reviewed entries are unchanged by value and order. Candidate adds 11 rows, totaling 46. Original answer indices and source links remain unchanged.
- The isolated Swift check compiles the production resolver and native question/source hash code against exact public-row fixtures. It uses an extracted existing anchor table for the three legacy anatomy IDs. It passes 45 field lookups and refuses wrong edition, wrong key, duplicate and Simplified Chinese overlays. It is not a signed-bundle or GUI test.
- For a later deployment, recheck installed/source baseline, update the source quiz SHA and packaging pin in a single candidate, run integrated signed-bundle checks including answerText, and verify the original jump/action in an isolated profile. Do not ship the separate Arabic draft or fixture files.
