# Cycle Log: Fast Mutation Engine Switch

Append only. Newest last. Every behavior entry records real red and green command output.

## Baseline

- suite: `dart test -j 2` -> 644 passed, 1 skipped, 0 failed; 43.58 seconds
- focused: `dart test -j 2 test/engine_options_test.dart test/reusable_workflow_test.dart test/measure_command_test.dart` -> 41 passed
- API: `dart run api_summary --check` -> exit 0
- single-test positive: `dart test -j 2 test/engine_options_test.dart --plain-name "the default argv is unchanged"` -> 1 passed
- single-test zero-match: nonexistent name -> `No tests ran.`, exit 79
- commit: `dc053b0`
- recorded: cycle 0, before any implementation change
