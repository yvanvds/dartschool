# Notes for coding agents

The conventions of this repository, and what never to do with the live
Smartschool, are in `.github/copilot-instructions.md`: they hold for every
agent, not only Copilot.

## LVS (leerlingvolgsysteem): read the privacy rules first

Before any work on the pupil tracking system (`/?module=LVS`): research,
captures, fixtures, tests, examples, issues, PRs, commit messages: read
[`doc/lvs-privacy.md`](doc/lvs-privacy.md). In short:

- No value from a live LVS answer goes into the repository, a commit
  message, an issue, a PR or a test log: no names, ids, dates or texts of a
  note, no category names of a school, no base64. Describe answers by their
  shape, with placeholders.
- Raw captures go to a temp folder outside the repository, never to
  `dev_dumps/`. Do not open a pupil's data yourself: that capture is the
  developer's step.
- LVS fixtures (`test/fixtures/lvs/`) are written by hand, never trimmed
  from a live answer, with the fakes of `test/fixtures/lvs/FAKES.md` and ids
  in 900000-999999; a new kind of fixture is registered in
  `lvsFixtureKinds`. `test/lvs_fixtures_guard_test.dart` checks them.

## Workflow

Read by the global `/work-issues` skill and its per-issue workers.

- Integration branch: `main`.
- Gates, as CI runs them: `dart format --output=none --set-exit-if-changed .`,
  `dart analyze`, `dart test` (skips the `live` suite).
- A worker never runs the live suite (`dart test -P live ...`): it sends real
  messages from the real account. That run is the developer's step.

### Parallel

- max-lanes: 3
- Setup (new lane, and every batch): `dart pub get`. Nothing is copied into a
  lane: the unit suite runs on hand-written fixtures, and `credentials.yml`
  stays in the main checkout on purpose.
- Isolation: no network, credentials or shared ports in the default suite.
