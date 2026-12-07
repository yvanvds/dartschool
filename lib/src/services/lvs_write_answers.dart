// The answers of the LVS's XML dispatcher to the writes of a note (#260).
// Internal: not exported by the library.
//
// A save of a new note (`lvs_pupils/savePupilNotes`) with
// `refreshPupilNotes` `0` is answered with the action `showStartPage` of the
// subsystem `lvs_views` (seen live on a test pupil, 2026-12-04), an edit
// (`lvs_pupils/editPupilNotes`, #261) the same way. The shape, with
// placeholders only (doc/lvs-privacy.md):
//
//   <content>
//     <check>1</check>
//     <pupilnotes>
//       <pupilnote>
//         <sfID>{int}</sfID> <userID>{pupil id}</userID>
//         <userName>{name}</userName> <groupName>{class}</groupName>
//         <notes><note>{as in renderPupilNotes, #161: its children by
//           position, [0] itemID [2] pupilID [3] catID; its params
//           empty}</note></notes>
//         <showNoteSchoolyears>0</showNoteSchoolyears> <sex>{m|v}</sex>
//       </pupilnote>
//     </pupilnotes>
//     <classnotes/>
//     <source>bulksave</source>
//   </content>
//
// One `pupilnote` per pupil written: the library writes for one pupil
// (`bulkPupils` `[]`), so it reads the note of that pupil, in the category
// written. The envelope is read by name, as LiveWireGuard reads it; the note
// by position, as LvsNoteAnswers reads a note.
import 'package:xml/xml.dart';

import '../exceptions.dart';
import 'lvs_wire.dart';

/// Reads the answers of the LVS to the writes of a note ([LvsWire.writes]).
abstract final class LvsWriteAnswers {
  /// The ID of the note that `showStartPage` [content], the answer to
  /// [write] (a save, or an edit), lists for pupil [pupilId] in category
  /// [categoryId]: the note's ID after the write.
  ///
  /// Throws a [SmartschoolLvsError] (status `200`) for an answer whose
  /// `check` is not `1`, without a note of that pupil in that category, with
  /// more than one, or in a shape it does not recognise. Its message names
  /// no value, and says that the write may have been made all the same.
  static int writtenNoteId(
    XmlElement content,
    LvsWrite write, {
    required int pupilId,
    required int categoryId,
  }) {
    final what = write.what;
    if (content.getElement('check')?.innerText.trim() != '1') {
      throw _unconfirmed(write, 'its check is not 1');
    }
    final pupilNotes = content.getElement('pupilnotes');
    if (pupilNotes == null) throw _unconfirmed(write, 'no pupilnotes');
    final ids = <int>[];
    var pupilFound = false;
    for (final pupilNote in pupilNotes.childElements) {
      if (pupilNote.name.local != 'pupilnote') continue;
      final userId = LvsWire.tryId(
        pupilNote.getElement('userID')?.innerText.trim(),
      );
      if (userId != pupilId) continue;
      pupilFound = true;
      final notes = pupilNote.getElement('notes')?.childElements ?? const [];
      for (final note in notes) {
        final parts = note.childElements.toList();
        if (parts.length < 4) {
          throw LvsWire.unknownShape(write, 'a note with fewer than 4 parts');
        }
        final id = LvsWire.tryId(parts[0].innerText.trim());
        if (id == null || id <= 0) {
          throw LvsWire.unknownShape(write, 'a note without its itemID');
        }
        if (LvsWire.tryId(parts[2].innerText.trim()) == pupilId &&
            LvsWire.tryId(parts[3].innerText.trim()) == categoryId) {
          ids.add(id);
        }
      }
    }
    if (!pupilFound) {
      throw _unconfirmed(write, 'no note for the pupil written');
    }
    if (ids.isEmpty) {
      throw _unconfirmed(write, 'no note of the category written');
    }
    if (ids.length > 1) {
      throw SmartschoolLvsError(
        'The LVS answered $what with more than one note of the pupil in the '
        'category: the service cannot tell which one it wrote.',
        statusCode: 200,
      );
    }
    return ids.single;
  }

  /// The [SmartschoolLvsError] for an answer to [write] that does not
  /// confirm it: [why] names a field, never a value.
  static SmartschoolLvsError _unconfirmed(LvsWrite write, String why) =>
      SmartschoolLvsError(
        'The LVS answered ${write.what} without confirming it ($why): the '
        'service cannot tell the note\'s ID. The note may have been written '
        'all the same: read the category to check.',
        statusCode: 200,
      );
}
