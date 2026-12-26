# Person names, cross-references, and census evidence

HistoryForge uses names for three purposes.

| Purpose | Name fields | Where they appear |
| --- | --- | --- |
| Preferred Person name | Prefix, first name, middle name, last name, and suffix | The Person editor, the heading on the Person page, and the preferred name in search and the public API |
| Person cross-reference | First and last name | The editable variants, Person page, People grid's **See** references, autocomplete labels, and public API `alternate_names` |
| Census observation | The full name recorded for that appearance, including any middle name, prefix, or suffix | The census record and the public API's readable `census_observations` |

The preferred name is an editorial choice stored on the Person. A cross-reference
leads a researcher from a different first or last name to that Person. For
example, a Person named Blanche I Stillwell can have a cross-reference for
Blanche Turk. Census spellings that share the preferred first and last name
do not create cross-references. Multiple spellings for the same alternate
first and last name produce one cross-reference.

`PersonName` rows support matching. They can retain all five fields from a
census transcription or the preferred Person name. Middle names and initials
give the matcher evidence to distinguish people with the same given name and
surname. For example, indexing Robert H Treman with the middle initial helps
match an appearance recorded under that name. A search row can contribute
matching evidence without supplying a separate label in the editor, People
grid, autocomplete, or public API. The census observation remains the way to
see the full name for a particular appearance.

## Searching with and without a middle name

Both `Blanche Stillwell` and `Blanche I Stillwell` find Blanche I Stillwell
without creating a second name row. The People **fuzzy matches** filter
checks first and last names for short queries. With three or more terms,
it also checks middle-name prefixes on the same spelling. A shortened
index row can use the Person's middle name only when its first and last
names match the preferred pair.

The public People API searches for a literal substring in both the full
and two-part spellings. The grid's **contains exactly** filter still
requires a contiguous match in the preferred name.

## History

- The Person Record index added cross-references for maiden names,
  misspellings, and other alternate names.
  [#125](https://github.com/historyforge/historyforge/issues/125)
- The January 2024 audit copied missing middle names, prefixes, and suffixes
  into preferred Person names. It shortened the corresponding search rows to
  first and last name and removed other rows with the same pair.
  [January 2024 audit migration](https://github.com/historyforge/historyforge/commit/242d503e5d7a73d1f1c23785a6087b920bdb858a)
- Subsequent work called for preserving first- and middle-name evidence in
  matching and ending automatic promotion of middle names, prefixes, and
  suffixes into the preferred name. It also called for capturing genuine
  alternate spellings, such as Kenady and Kennedy, when linking census records.
  [#316](https://github.com/historyforge/historyforge/issues/316)
  [#336](https://github.com/historyforge/historyforge/issues/336)
- In August 2024, comparing full indexed names produced phantom **See**
  references when a difference was confined to middle names or other name
  fields. A given name and initial transcribed together in one field could
  also produce a phantom variant. The People grid returned to comparing
  first and last name, and flags supported manual review.
  [#364](https://github.com/historyforge/historyforge/issues/364)
  [#377](https://github.com/historyforge/historyforge/issues/377)
  [August 2024 correction](https://github.com/historyforge/historyforge/commit/179a00d6ac570f6e90f388a8311f99b25e4d30d6)
- [#830](https://github.com/historyforge/historyforge/pull/830) preserved full
  names through Person creation, merges, and census indexing. It also used
  full-name comparisons to decide which variants to display, which exposed
  indexed spellings as cross-references. For example, a shortened row left
  from the audit could make Blanche Stillwell appear as a variant of Blanche I
  Stillwell. [30c87dea](https://github.com/historyforge/historyforge/commit/30c87dea56c6927aedb5a75d2bf71109d36cd90e)
  [4e2c8f86](https://github.com/historyforge/historyforge/commit/4e2c8f86ffff239b7bf49553845fe1847d34ee88)
- [#835](https://github.com/historyforge/historyforge/issues/835) restores
  two-part cross-references while retaining full names for indexing and
  matching. Existing search rows and census observations remain usable without
  a data migration.
