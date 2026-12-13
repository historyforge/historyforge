# HistoryForge

[![Maintainability](https://api.codeclimate.com/v1/badges/ba4431ae9e5100c088e4/maintainability)](https://codeclimate.com/github/historyforge/historyforge/maintainability)

This is HistoryForge. It is a basic Rails application.

## Run a site for your community

You can run the published HistoryForge application without downloading its source
code or building it yourself. Start with these guides:

- [Install a new site](docs/installation.md): arrange hosting and launch your collection.
- [Configure your site](docs/configuration.md): names, email, maps, and public access.
- [Update and maintain your site](docs/operating.md): use published updates without a local checkout.
- [Explore HistoryForge](docs/trying-historyforge.md): choose local setup or a community site.

## Contribute to HistoryForge

To change the application code, start with the development instructions below.
The [build and deployment guide](docs/deployment.md) covers publishing your own
images and deploying to one or several sites. These are also the maintainer's
workflows; contributors do not need a separate deployment approach.

## Development

See the [development guide](.devcontainer/README.md) for the optional Docker/VS Code
container, native setup, and test commands. Both paths use `bin/setup`, followed
by `bin/dev` to start the application.

Bullet is disabled by default. Start with `BULLET=1 bin/dev` to investigate query
performance, or `BULLET=1 bin/check` to log warnings during tests. Set this in the
shell before starting the process; a `.env` setting is too late for gem loading.

Application-specific mail settings live in `config/initializers/historyforge_mailer.rb`.
Settings needed during early boot are grouped under “HistoryForge configuration”
at the bottom of `config/application.rb` and the environment files. Preserve those
sections when running `rails app:update`. 

### Evaluate person matching changes

Use the read-only diagnostic to see whether the current matcher suggests the
person already linked to each sampled census record. From a checkout with the
diagnostic task, save a baseline before editing the matcher:

```sh
mkdir -p tmp
HOUSEHOLD=1 SAMPLE=5000 SEED=42 OUTPUT=tmp/person-matching-baseline.csv bin/rails historyforge:diagnose_matching
```

After changing the matcher, use the same development database and pass the
baseline CSV as the manifest. The task reuses its census year, record ID, and
person ID and writes the new results to a separate file.

```sh
HOUSEHOLD=1 MANIFEST=tmp/person-matching-baseline.csv OUTPUT=tmp/person-matching-after.csv bin/rails historyforge:diagnose_matching
git diff --no-index --word-diff=plain tmp/person-matching-baseline.csv tmp/person-matching-after.csv
```

Use `HOUSEHOLD=1` in both runs when evaluating changes to the unified ranking
shown in the application. The default runs conventional matching alone. The
diagnostic can read all census rows in the local database. Person names and
birth-year estimates may already incorporate the linked census row, so the
results measure retrospective recovery and candidate counts.

Compare the summaries printed by the two runs, then inspect the CSV diff for
individual changes. A newly populated rank means the linked person appeared.
A rank that becomes blank on an evaluated row means the person dropped off the
list. Check rank changes and suggestion counts together. Rows with deleted
records or changed links are flagged and excluded from the ranking totals.

The rarity columns indicate how many distinct people share the source name
and whether a suggestion qualified through the wider age window.
`full_name_frequency` stops at four, which means four or more matches,
and stays blank when an indexed name lookup was unavailable.

Add `REVIEWER_ID` with the reviewer's numeric user ID to the baseline command
to sample their first links to people who already existed before the day of
the link. Use a separate output filename for that sample.

The task queries the current database, where census links may already have
contributed name or birth-year evidence. Use the results to investigate misses
and compare changes on the same records.
