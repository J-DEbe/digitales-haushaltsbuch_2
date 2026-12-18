#  feature commit that includes the VERSION bump

## Step 0 — Preconditions

- Runner: `~/actions-runner` 
- **Keep the Mac on and logged in, don't close the lid** while the release runs (~2–3 min based on earlier runs)

## Step 1 — Bump the version (same commit as the feature, per repo pattern)

New feature → minor bump, matching your 1.5.0/1.6.0 pattern:

```bash
printf '1.7.0' > VERSION
```

(`printf` not `echo`, because your VERSION file intentionally has no trailing newline.)

## Step 2 — Stage and commit everything

```bash
git add -A
git commit -m "Budgets je Jahr bewusst auswählen: Jahresansicht zeigt nur Kategorien mit Budgetzeilen (Kategorie hinzufügen / Entfernen je Jahr), „Ohne Budget" zugeklappt; Jahreswahl enthält Buchungs-Jahre plus jedes Jahr 1900–9999 per Kalender-Button, historische Budgets nachtragbar; neue Kategorien erben die Beträge des Vorjahres"
```

Expected contents: `Sources/HBCore/{BudgetService,Repositories}.swift`, `Sources/HBStore/SQLiteBudgetRepository.swift`, `Sources/App/Features/Budgets/{BudgetsView,BudgetCategoryPicker}.swift`, both test files, `Docs/{App,DATABASE,HBCore}.md`, `README.md`, `VERSION`.

## Step 3 — Push main and the tag together

The tag must sit on the commit whose `VERSION` matches (the workflow enforces this):

```bash
git tag -a v1.7.0 -m "Version 1.7.0"
git push origin main v1.7.0
```

## Step 4 — Watch the release run on your local runner

```bash
gh run list --limit 2        # should show CI (main) and Release (v1.7.0)
gh run watch                 # follows the selected/latest run until it finishes
```

It runs locally: version check → `swift test` → `scripts/make-app.sh` (build on your Mac) → appcast signing with your Sparkle key → GitHub Release with zip + deltas → Pages appcast publish.

## Step 5 — Verify, then let Sparkle deliver

```bash
# Appcast updated and signed?
curl -fsSL https://j-debe.github.io/digitales-haushaltsbuch_2/appcast.xml | head -20
```

Then in the installed app: menu **„Digitales Haushaltsbuch ▸ Nach Updates suchen …"** (or wait for the 24 h auto-check) → "Installieren".

**One caveat:** the final Pages job uses a hosted runner. If it ever sits queued (hosted congestion), the release zip and tag are already live from your local runner — the appcast on Pages just lags. Check with the `curl` above; if only Pages is missing, that job can be re-run later without redoing anything.

Want me to also mention in the plan that `dist/` stays ignored (your local zips there won't be committed), or shall I adjust the commit message? Otherwise this is ready to run — say the word and I'll execute it if you switch out of plan mode.
