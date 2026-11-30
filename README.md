# kosmos_core (phases 1-6)

Pure-Dart KOSMOS V3 core: domain model, independent intention/condition
states, progress formats, sessions, routines (flexible recurrence),
deterministic engine, event history, undo, durable local storage, and METIS v1
explainable recommendations with a KAIROS context input.
No Flutter, no network.

    dart pub get
    dart test

Try it by hand (data is stored in ./kosmos_data, or --dir / $KOSMOS_DIR):

    dart run bin/demo.dart                      # scripted walk-through of the vision's scenarios
    dart run bin/kosmos.dart help
    dart run bin/kosmos.dart add task "Write tests" --importance 4 --effort 45
    dart run bin/kosmos.dart suggest --minutes 60 --tags laptop
    dart run bin/kosmos.dart repl               # interactive; saves after every change
    dart run bin/kosmos.dart verify             # integrity check of the data and its backups

Libraries:
- package:kosmos_core/kosmos_core.dart     domain + engine + METIS + storage format (no I/O)
- package:kosmos_core/kosmos_core_io.dart  KosmosStore (files, backups, recovery)
- package:kosmos_core/kosmos_cli.dart      KosmosCli (text commands; used by bin/kosmos.dart)

Layout:
- lib/src/domain       state, progress, entities, events, session, routine, decision
- lib/src/engine       KosmosEngine (commands, eligibility, rollup, undo, validate, snapshot)
- lib/src/persistence  format (envelope, CRC32, migrations) and store (atomic files, backups)
- lib/src/metis        Metis.recommend(engine, KairosContext) -> Suggestions
- test/                unit tests

METIS has no public priority score: every suggestion lists separate factors
(urgency, importance, readiness, impact, neglect, effort, risk, momentum,
context fit) each with a level and a reason, plus a list of excluded items and
why. It never modifies the engine; the user's accept/reject/defer decisions are
recorded with `engine.decide(...)`.

Storage: kosmos.json (readable JSON, CRC32-checked, versioned) written
atomically; rolling backups in backups/; damaged files are moved to corrupt/,
never deleted; files from a newer KOSMOS are never overwritten.
