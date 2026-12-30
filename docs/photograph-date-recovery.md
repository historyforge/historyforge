# Photograph date recovery

Run `bin/rails photographs:recover_dates` on the target installation. The
default preview reads all photographs, including drafts. It prints counts and
the path to a private JSON Lines report in `tmp/`. Set `REPORT` to choose a
new file on persistent storage. The task refuses to overwrite an existing file.

```sh
REPORT=tmp/preview.jsonl bin/rails photographs:recover_dates
jq 'select(.status == "review")' tmp/preview.jsonl
APPLY=1 REPORT=tmp/applied.jsonl bin/rails photographs:recover_dates
```

Each line identifies a photograph by ID and original label. Keep the report
private since it includes unpublished records and historical values.

* **candidate** gives the proposed date type, boundaries, source and uncertainty.
  Apply recomputes these from current data and reports successful saves as **saved**.
* **review** includes a reason and relevant evidence when available. Check
  the original photograph and edit the selectors by hand. Historical values
  are pre-edit PaperTrail snapshots. A cleared date may be intentional.
* **existing** already has structured dates. **undated** has no usable evidence
  in the fields checked. Both are left alone.

The task preserves the label verbatim. A year or month starts on its first
day and has no end field. Ranges and decades include the full last year.
Question marks, circa and estimated dates use the stated period without
padding. Before and after dates need review. The task checks the standard tax
assessment captions and accepts an explicit 1954 caption for a blank label,
9154 or 1054. It never assumes a collection year from an ID or upload date.

Each save takes a row lock, checks for concurrent edits and runs the normal
model callbacks and validations. A failure stops the task. Earlier saves
remain committed. Resolve the failure and rerun with a new report path.
