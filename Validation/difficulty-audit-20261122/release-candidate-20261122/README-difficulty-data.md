# Difficulty data stage, audit cohort B114

This directory supplies proposed **difficulty metadata only**. It does not install,
sign, publish, change packages or test application screens. The sealed B114
desktop audit contains 1,870 physically distinct native-visible rows; 301 are
marked development-only in that inventory. This is a local audit of the pinned
cohort, not an external-publication allowlist.

- `difficulty-overlay.json` version 1: baseline `build`, `sourceHashes`,
  all 15 `packages` pins (`namespace`, integer `version`, lowercase `sha256`),
  and rows keyed by uppercase package UUID plus colon plus positive local integer.
  Each of the 1,795 rows has **only** `id`, `effectiveContentHash`,
  `orderedContentHash`, `level`. Counts: L1 904, L2 810, L3 69, L4 12, L5 0.
- `difficulty-holds.audit-only.json`: 75 separate HOLD rows with reason,
  basis (string or string list, as sealed) and prior grade; none belong to the
  overlay. HOLD preserves the baseline value; this is not a prescription to
  hide a question or change its content.
- `difficulty-data-manifest.json`: source + output hashes, 20 sealed tranche
  hashes, and an ordered content projection hash for reproducibility. The
  projected native fields exclude difficulty but include exact option order,
  both answer fields, reasoning, and scoring points. No question payload was
  copied into the overlay or is to be written back by an overlay consumer.
- `python3 validate-difficulty-data.py --self-test`: read-only byte comparison
  against deterministically generated JSON, with schema, set, SHA, and
  answer/option-order mutation checks. `--write` recreates the three JSON
  artifacts in this staging directory, never the app or packages. The
  corrections SHA must match the canonical signed baseline resource on this Mac.

## Ordered identity digest v1

Use lowercase SHA-256 of the concatenated tokens below. Each token is encoded
as unnormalized UTF-8 with a prefix: ASCII decimal byte length, literal colon,
then the token bytes. Integers use canonical decimal ASCII with minus only for
negative values, no padding. Repeated elements retain their input order.

1. Literal `medcore.difficulty.ordered.v1`; raw question kind, or empty when
   absent; exact prompt.
2. Options count followed by each exact option.
3. Scalar answer (including minus one when applicable); answer-indices count
   followed by indices in order. Absent array has count `-1` and no entries;
   empty array has count `0` and no entries.
4. Answer text and explanation, consecutively. Each uses a separate presence
   token of `0` for absent, otherwise `1` followed by the exact text.
   Present-but-empty retains presence `1`.
5. Scoring-points count using the same absent/empty rules as answer indices;
   followed by each raw scoring-points string.

`effectiveContentHash` is the existing B114 ExchangeQuestion normalized
kind/prompt/sorted-options fingerprint; it is retained for audit identity, but
cannot by itself detect option reordering or an amended answer. Runtime use
of any row must be gated by both its exact identity and full ordered hash,
applicable package pin, and corrections resource SHA. The builder confirms
baseline vectors and emits no UI/integration result.
