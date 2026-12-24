# Public census records

Each reviewed transcription in a publicly enabled census has a permanent HTML
URL, such as `/census/us/1940/22807`. Its identity consists of the installation,
census jurisdiction and year, and numeric row ID. Row IDs can repeat across
censuses. An optional suffix such as `/census/us/1940/22807-daisy-drake` renders
the same record with the same unslugged canonical URL. Use the canonical URL
when citing or linking to a transcription. When configured, `BASE_URL`
provides the canonical origin.

## Reading and citing a record

The summary attributes observations to a single census entry and describes
available details such as recorded place, age, birthplace, household role,
work, or immigration. The detailed transcription provides the full record.
The summary favors distinctive answers the schedule actually asked for. It can
include recorded real-estate value in early schedules, time without work and
home tenure in later schedules, or earlier residence and work activity when
those questions appear. Historical classifications and counts that require
the context of the original question remain in the transcription.
Use the reference date and available scope fields to find the source schedule.
The API links to the National Archives research guide for federal censuses.
The guide is a collection-level reference. [National Archives census research guide](https://www.archives.gov/research/census)

The citation panel formats a reference to the HistoryForge page in
[Chicago bibliography](https://www.chicagomanualofstyle.org/turabian/turabian-notes-and-bibliography-citation-quick-guide.html),
[MLA 9](https://style.mla.org/works-cited/citations-by-format/online-works/), and
[APA 7](https://apastyle.apa.org/style-grammar-guidelines/references/missing-information).
The census scope and API source citation identify the underlying schedule,
including recorded geography and available locators such as enumeration
district, sheet, and line. The locality assigned by the installation, the address
stored by HistoryForge, and links to person and building records are research
context. The stored address can come from the census or subsequent research.
HistoryForge's census tables have no per-row address provenance marker.

## Machine-readable representations

The [public census API](public-census-api.md) returns the following data.
Collection items carry the first four rows of this table. Historic records,
their source citations, and research context may have missing data.

| Field | Content |
| --- | --- |
| `id`, `name` | Numeric row ID and the name assembled from fields in the transcription. The name can be null. |
| `census` | Permanent definition `id`, `jurisdiction`, `year`, schedule `name`, and ISO 8601 `reference_date`. |
| `canonical_url`, `detail_url` | HTML and versioned API URLs. |
| `locality` | Installation locality ID and display name, or null. |
| `summary` | The narrative from the public HTML page. |
| `source` | Recorded `geography` and `locator` objects, formatted `citation`, and optional `guide_url`. |
| `fields` | Census-specific stable field keys, each with a `label`, `raw` stored value, decoded `value`, and nullable `guidance` from the transcription form. |
| `research` | Available locality and stored address, plus public `associations` keyed by `person` and `building`. Each association carries the entity ID, canonical URL, and JSON-LD identifier. |
| `attribution` | The installation name and URL and an optional `license_url` for the transcription. |

Check the `census.id` and each field's `label` and `guidance` before comparing
fields across schedules. Applicable blank columns retain their stored null
or empty string. Boolean false, zero, unknown codes and other source codes
retain their original stored values. Decodings available in the form's code
table or choice list are returned separately. Source-specific guidance can
describe historical terminology and transcription practices. A field omitted
from `fields` may be absent from the schedule or inapplicable to the row,
such as a supplemental question on a nonsampled line. Research notes and
private association IDs are omitted from the public API.

The HTML publishes [Schema.org CreativeWork](https://schema.org/CreativeWork)
JSON-LD with the canonical `#census-record` identifier, the citation, available
source geography, selected observations, and a link to the API representation.
A linked public person uses the existing `#person` identifier. A linked
public building uses `#building`. For an unlinked entry the document and its
name can be cited independently. Historical classifications are available as
transcription values and should be interpreted in the context of their source.

`APP_NAME` supplies the publisher name. An installation may configure
`CENSUS_DATA_LICENSE_URL` with the applicable HTTP or HTTPS license page for
its transcriptions. If no license URL is configured the license property is
omitted.

## Access and indexing

Public HTML, API discovery, and census sitemap shards require a census enabled
for public access and a reviewed row. Person references require a publicly
readable Person. Building references require a publicly readable building.
Editors can view authorized private or unreviewed HTML; those responses are
marked noindex, use no-store, and omit public description and JSON-LD. The
versioned census API uses the public corpus for every session. A selected
locality is a filter for discovery; a canonical URL opens an eligible record
regardless of the visitor's selection.

The sitemap index links to `/sitemap-census-:jurisdiction-:year-:shard.xml`.
Each shard covers up to 50,000 numeric IDs and uses the later of the record's
update and review timestamps for `lastmod`. Shards recheck their public rows
when served. The cached sitemap index refreshes its occupied ranges within 24
hours. `DISALLOW_INDEXING=true` disables sitemaps and adds the installation's
noindex directive to readable pages.

## Adding schedules

Register the schedule's permanent ID, jurisdiction, year, reference date,
model, and form configuration in the [census registry](census-registry.md).
The public URLs, API discovery and sitemap generation resolve the definition
through the registry. Existing installation visibility settings use the year.
The public detail representation reads the configured fields and stored
columns. Supply code labels through existing translations or the input's
choice list. Use `record_if` in the form configuration for row-dependent
fields that should also be conditional in public output. A definition can
supply a `source_guide_url` for its archive and source-specific age
interpretation where the schedule uses a special age code.
Use `source_role` where a field has a schedule-specific meaning, such as
distinguishing real-estate value from a field that can also contain rent.
