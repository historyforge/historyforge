# Census detail fragment experiment

The benchmark and two committed-change examples opt into nested FileStore entries.
Normal installations keep the full-document cache. The experiment splits out the
generated read-only fields and the Other Family Members table. A household hit
skips loading the peers. The record, linked Person and Building, page metadata,
controls and layout still follow the live render path on an outer miss.

Both sections belong to **one public record**, including its canonical schedule,
installation, URL context, locale, HTML version and publication settings. A
household table omits the current record and peers can have asymmetric household
constraints. The table cannot safely be reused for a different household member.
Signed-in requests, matching suggestions, reviewer controls, Forge embeds and
cold HEAD requests stay outside the fragment cache.

The inner entries keep the captured record, schedule, year and installation
generations. This preserves manual purges, publication withdrawals and protection
against a render completing after an edit. Only the outer key depends on the
shared layout asset digest. Changes to field markup, translations or images used
inside fields still require a Census HTML version bump.

## Local results

Thirty timed serial requests per year per condition, after three warmup rounds,
with a ten-person household, linked Person and reviewed Building in each of ten
Census years. The 2,100 Rails integration requests used PostgreSQL 19 and
FileStore on macOS. Values below pool the ten years equally. Cold refers to this
record's marker and HTML. Settings, code, and the broader generation markers
were warm. The controls run the same views with fragment caching disabled.

| Condition | Median ms | p95 ms | Median thread CPU ms | SQL queries |
| --- | ---: | ---: | ---: | ---: |
| Single document, cold record | 11.05 | 13.31 | 9.81 | 8 |
| Nested, cold record | 12.47 | 15.27 | 11.24 | 8 |
| Single document, warm marker | 10.51 | 12.98 | 9.70 | 7 |
| Nested, warm marker only | 11.82 | 14.23 | 10.99 | 7 |
| Nested, warm transcription | 9.45 | 12.01 | 8.66 | 7 |
| Nested, both fragments warm | 7.65 | 9.41 | 6.95 | 6 |
| Full document hit | 1.79 | 2.26 | 1.64 | 1 |

Median request milliseconds by Census year follow. The control and warm
fragment columns have a warm record marker.

| Year | Single document miss | Nested cold record | Warm transcription | Both warm | Full hit |
| --- | ---: | ---: | ---: | ---: | ---: |
| 1850 | 9.69 | 11.61 | 9.30 | 7.38 | 1.80 |
| 1860 | 9.97 | 11.72 | 9.60 | 7.52 | 1.82 |
| 1870 | 10.24 | 11.76 | 9.08 | 7.56 | 1.82 |
| 1880 | 10.01 | 12.47 | 9.13 | 7.55 | 1.81 |
| 1900 | 10.24 | 12.22 | 9.30 | 7.51 | 1.71 |
| 1910 | 10.82 | 12.81 | 9.50 | 7.80 | 1.78 |
| 1920 | 10.77 | 12.60 | 9.43 | 7.56 | 1.77 |
| 1930 | 10.92 | 13.04 | 9.73 | 7.74 | 1.80 |
| 1940 | 11.17 | 12.95 | 9.40 | 7.59 | 1.78 |
| 1950 | 11.23 | 12.96 | 10.13 | 8.30 | 1.84 |

The two extra files averaged 3,683 serialized bytes per record on top of 7,310
bytes for the document. Filesystem block rounding, directories and cleanup work
are additional. With warm markers, the mean penalty for two cold fragments was
1.42 ms and the mean saving with two hits was 2.88 ms. If outer misses fall
into just those two groups, about 33% need both fragments warm to break even.
A transcription-only hit saved 0.89 ms on average.

The experiment deliberately evicts individual files between requests to isolate
the scenarios. It does not measure production reuse rates. All three entries
currently expire after a week and share data invalidations. A directory reset
removes them together. The main reuse opportunity is a layout-only release.
Measure its frequency and typical household size before considering rollout.

## Reproduction

Use a fresh local database named `hf_nested_census_test` loaded from
`db/structure.sql`. The script commits seed and fixture data so shared settings
can warm normally. Use the matching PostgreSQL client and remove the disposable
database after the run.

```sh
RAILS_ENV=test DATABASE_URL=postgresql:///hf_nested_census_test \
  bin/rails runner --skip-executor script/benchmark_census_fragments.rb
```

Each JSON line contains one year's file sizes and rounds. Each sample contains
wall milliseconds, thread CPU milliseconds, Ruby allocations and SQL count, in
that order. The runner checks the read outcomes, response status, full HTML
equality against the single-document render and the warm-hit query count.
