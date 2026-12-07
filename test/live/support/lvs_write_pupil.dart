// The test pupil the live suite may write LVS notes for (#258), as the
// developer names it in the environment, never in the code.
//
// A write changes a pupil's file in the pupil tracking system (LVS), the
// most sensitive data of Smartschool, and a delete is final (#262). So the
// live suite writes notes only for a **test pupil**: a test account the
// developer points out, never a real pupil (doc/lvs-privacy.md, "Writes").
// Two variables name it, and must agree:
//
//   DARTSCHOOL_LVS_WRITE_PUPIL=<part of the test pupil's name>
//   DARTSCHOOL_LVS_WRITE_CLASS=<the ID of its class>
//
// The first is the text of a pupil search, as DARTSCHOOL_LVS_PUPIL names the
// pupil that the read-only live test reads (lvs_live_test.dart). LiveWireGuard
// (live_wire_guard.dart) lets an LVS write out only for the pupil that the
// LVS's pupil search for exactly that text, sent through the guard, answered
// as its one and only pupil, in that class. A text that finds no pupil,
// several, or one in another class lets no write out; nor do searches for it
// that answered different pupils. A typo in either variable so finds no
// pupil to write for, rather than another one.
import 'dart:io';

/// The variable with part of the test pupil's name: a pupil search for it
/// finds the test pupil, and no one else.
const lvsWritePupilVariable = 'DARTSCHOOL_LVS_WRITE_PUPIL';

/// The variable with the ID of the test pupil's class.
const lvsWriteClassVariable = 'DARTSCHOOL_LVS_WRITE_CLASS';

/// The test pupil the developer named for the live writes of the LVS
/// (#258).
class LvsWritePupil {
  const LvsWritePupil({required this.search, required this.classId});

  /// Part of the test pupil's name: the text of the pupil search that finds
  /// it, and it alone.
  final String search;

  /// The ID of the test pupil's class.
  final int classId;

  /// The test pupil of [environment] (the process's when not given), or
  /// `null` when it names none: neither [lvsWritePupilVariable] nor
  /// [lvsWriteClassVariable] is set, or both are blank.
  ///
  /// Throws a [StateError] when only one of them is set, or when the class
  /// is not an ID: a run that means to write never goes on without its test
  /// pupil. The error names the variables, never their values.
  static LvsWritePupil? fromEnvironment([Map<String, String>? environment]) {
    final variables = environment ?? Platform.environment;
    final search = variables[lvsWritePupilVariable]?.trim() ?? '';
    final classText = variables[lvsWriteClassVariable]?.trim() ?? '';
    if (search.isEmpty && classText.isEmpty) return null;
    if (search.isEmpty || classText.isEmpty) {
      throw StateError(
        'The test pupil of the LVS writes needs both $lvsWritePupilVariable '
        'and $lvsWriteClassVariable; only one is set.',
      );
    }
    if (!RegExp(r'^[1-9][0-9]*$').hasMatch(classText)) {
      throw StateError(
        '$lvsWriteClassVariable must be the ID of the test pupil\'s class: a '
        'positive whole number.',
      );
    }
    return LvsWritePupil(search: search, classId: int.parse(classText));
  }

  /// Prints neither the name nor the class: a test log is easily pasted in
  /// an issue (doc/lvs-privacy.md, rule 4).
  @override
  String toString() => 'LvsWritePupil(<search>, <class>)';
}
