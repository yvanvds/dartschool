// Tests for LvsWritePupil.fromEnvironment (support/lvs_write_pupil.dart):
// the test pupil that the live suite may write LVS notes for, as the
// developer names it in DARTSCHOOL_LVS_WRITE_PUPIL and
// DARTSCHOOL_LVS_WRITE_CLASS (#258), with fake values.
//
// This file is not tagged `live`: it runs offline, in every `dart test`.
import 'package:test/test.dart';

import '../support/no_network.dart';
import 'support/lvs_write_pupil.dart';

void main() {
  forbidRealNetwork();

  test('names the test pupil by both variables, trimmed', () {
    final pupil = LvsWritePupil.fromEnvironment({
      lvsWritePupilVariable: '  janssens ',
      lvsWriteClassVariable: ' 900101',
    });

    expect(pupil?.search, 'janssens');
    expect(pupil?.classId, 900101);
  });

  test('names none without either, or with both blank', () {
    expect(LvsWritePupil.fromEnvironment(const {}), isNull);
    expect(
      LvsWritePupil.fromEnvironment({
        lvsWritePupilVariable: ' ',
        lvsWriteClassVariable: '',
      }),
      isNull,
    );
  });

  test('refuses one variable without the other, and a class that is not an '
      'ID, without their values', () {
    for (final environment in [
      {lvsWritePupilVariable: 'janssens'},
      {lvsWriteClassVariable: '900101'},
      {lvsWritePupilVariable: 'janssens', lvsWriteClassVariable: '1A'},
      {lvsWritePupilVariable: 'janssens', lvsWriteClassVariable: '0'},
      {lvsWritePupilVariable: 'janssens', lvsWriteClassVariable: '-900101'},
    ]) {
      expect(
        () => LvsWritePupil.fromEnvironment(environment),
        throwsA(
          isA<StateError>()
              .having((e) => e.message, 'message', contains('DARTSCHOOL_LVS'))
              .having((e) => e.message, 'message', isNot(contains('janssens')))
              .having((e) => e.message, 'message', isNot(contains('9001'))),
        ),
        reason: '${environment.keys}',
      );
    }
  });

  test('prints neither the name nor the class', () {
    const pupil = LvsWritePupil(search: 'janssens', classId: 900101);

    expect('$pupil', isNot(contains('janssens')));
    expect('$pupil', isNot(contains('900101')));
  });
}
