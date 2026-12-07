// The test pupil of the LVS's live writes (#258), against the live LVS of
// the account of credentials.yml: a pupil search for the text the developer
// names finds that pupil alone, in the class named, and LiveWireGuard takes
// it as the one pupil the run may write notes for. This file writes no note:
// the writes of #260 to #263 add their checks here, each with a tearDown
// that deletes every note the run wrote, also when a test failed
// (doc/lvs-privacy.md, "Writes").
//
// **Opt-in twice**: local and on demand only, as messages_live_test.dart
// (see there and dart_test.yaml), and only with the test pupil named in the
// environment (support/lvs_write_pupil.dart): a test account the developer
// points out, never a real pupil.
//
//   DARTSCHOOL_LVS_WRITE_PUPIL=<part of the test pupil's name> \
//   DARTSCHOOL_LVS_WRITE_CLASS=<the ID of its class> \
//     dart test -P live test/live/lvs_write_live_test.dart
//
// Without a credentials.yml in the package root, or without those
// variables, it skips. The name and the class come from the environment,
// never from the code; the tests compare IDs as bools and counts, and print
// none of them (doc/lvs-privacy.md, rule 4).
//
// It does not call forbidRealNetwork(): it talks to the live Smartschool on
// purpose (see network_guard_test.dart).
@Tags(['live'])
library;

import 'package:flutter_smartschool/flutter_smartschool.dart';
import 'package:test/test.dart';

import 'support/live_client.dart';
import 'support/live_run.dart';
import 'support/lvs_write_pupil.dart';

void main() {
  final credentials = liveCredentialsFile();
  final pupil = LvsWritePupil.fromEnvironment();

  group(
    'live, the test pupil of the LVS writes (#258):',
    skip: credentials == null
        ? 'no credentials.yml in the package root; the live suite needs one '
              '(#57)'
        : pupil == null
        ? 'writes LVS notes for a test pupil; set $lvsWritePupilVariable and '
              '$lvsWriteClassVariable to run it'
        : null,
    timeout: const Timeout(Duration(minutes: 2)),
    () {
      LiveRun? started;
      late LiveRun run;
      late LvsService lvs;

      setUpAll(() async {
        run = started = await LiveRun.start(credentials!);
        lvs = LvsService(run.client);
      });

      tearDownAll(() async {
        await started?.close();
      });

      test('a search for its text finds it alone, in its class, and the guard '
          'takes it as the run\'s one write pupil', () async {
        final found = await lvs.searchPupils(pupil!.search);

        expect(found.length, 1);
        expect(found.single.classId == pupil.classId, isTrue);
        final target = run.guard.lvsWriteTarget;
        expect(target != null, isTrue);
        expect(target?.pupilId == found.single.pupilId, isTrue);
        expect(target?.classId == pupil.classId, isTrue);
        expect(run.guard.lvsNotesWritten.length, 0);
        expect(run.guard.violations, isEmpty);
      });
    },
  );
}
