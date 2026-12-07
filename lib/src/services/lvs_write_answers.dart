// The answers of the LVS's XML dispatcher to the writes of a note (#260,
// #261, #262), and of its JSON dispatcher to the check of a note's edit
// lock (#261). Internal: not exported by the library.
//
// A save of a new note (`lvs_pupils/savePupilNotes`, with `bulkEdit` `1`)
// with `refreshPupilNotes` `0` is answered with the action `showStartPage`
// of the subsystem `lvs_views` (seen live on a test pupil, 2026-12-04). An
// edit (`lvs_pupils/editPupilNotes`, #261, with `bulkEdit` `0` and
// `gotoAfterItemSave` `catitems`) is not: it is answered with the notes of
// the note's category, the action `renderPupilNotes` of `lvs_pupil`, in
// the shape of the answer to `lvs_cats/getUserCatItems` (#161; seen live,
// 2026-12-07), which LvsNoteAnswers reads; [LvsWriteAnswers.editedNoteId]
// finds the edited note among them. The shape of `showStartPage`, with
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
//
// A delete (`lvs_items/delItem`, #262) is answered with the action
// `updateDelItems` of the subsystem `lvs` (seen live, 2026-12-04), read by
// name:
//
//   <handler><check>1</check><itemID>{note id}</itemID>
//     <itemType>1</itemType></handler>
//
// `check` 1 comes for an older ID of an edited note too, which the LVS does
// not delete (the note stays, under its current ID): it confirms the
// command, not that the note is gone. A note the LVS does not know is
// answered with the text `geen toegang` instead (LvsWire: a refusal).
import 'package:xml/xml.dart';

import '../exceptions.dart';
import '../models/lvs_models.dart';
import 'lvs_wire.dart';

/// Reads the answers of the LVS to the writes of a note ([LvsWire.writes]).
abstract final class LvsWriteAnswers {
  /// The ID of the note that `showStartPage` [content], the answer to
  /// [write] (a save of a new note, #260), lists for pupil [pupilId] in
  /// category [categoryId]: the note's ID after the write.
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

  /// The ID of the note that an edit ([write], #261) changed, among
  /// [notes], the notes of its category that the LVS answered the edit with
  /// (`renderPupilNotes`): the one titled [title], the title sent (compared
  /// as plain text: the LVS may escape it); of several, the one dated
  /// [date], the Unix time sent as `createDate`; of several still, the one
  /// that is not [previousId], the ID the edit was sent with. The LVS gives
  /// an edited note a new ID, and no longer lists the old one (seen live).
  ///
  /// Throws a [SmartschoolLvsError] (status `200`) when no note or more than
  /// one is left: its message names no value, and says that the edit may
  /// have been made all the same (a note dated outside the period the LVS
  /// lists is not in the answer).
  static int editedNoteId(
    Iterable<LvsNote> notes,
    LvsWrite write, {
    required int previousId,
    required String title,
    required int date,
  }) {
    final wanted = LvsWire.plainText(title);
    var found = [
      for (final note in notes)
        if (LvsWire.plainText(note.title) == wanted) note,
    ];
    if (found.length > 1) {
      found = [
        for (final note in found)
          if (note.date.millisecondsSinceEpoch ~/ 1000 == date) note,
      ];
    }
    if (found.length > 1) {
      found = [
        for (final note in found)
          if (note.id != previousId) note,
      ];
    }
    if (found.isEmpty) {
      throw _unconfirmed(write, 'no note of the category with the title sent');
    }
    if (found.length > 1) {
      throw SmartschoolLvsError(
        'The LVS answered ${write.what} with more than one note of the pupil '
        'in the category with the title and the date sent: the service '
        'cannot tell which one it wrote. The note may have been written: '
        'read the category to check.',
        statusCode: 200,
      );
    }
    return found.single.id;
  }

  /// Checks [content], the `updateDelItems` answer to [write], the delete
  /// of note [noteId] (#262): its `check` is `1`, for that `itemID`, of
  /// `itemType` `1` (a pupil's note).
  ///
  /// `check` 1 confirms the command, not that the note is gone: the LVS
  /// answers it for an older ID of an edited note too, and leaves the note
  /// (seen live, #262).
  ///
  /// Throws a [SmartschoolLvsError] (status `200`) for a `check` that is not
  /// `1`, an answer about another note or another type of item (its message
  /// says that the service cannot tell whether the note was deleted), or one
  /// in a shape it does not recognise. Its message names no value.
  static void deletedNote(
    XmlElement content,
    LvsWrite write, {
    required int noteId,
  }) {
    if (content.name.local != 'handler') {
      throw LvsWire.unknownShape(write, 'no handler');
    }
    final check = content.getElement('check')?.innerText.trim();
    final itemId = LvsWire.tryId(content.getElement('itemID')?.innerText);
    final itemType = content.getElement('itemType')?.innerText.trim();
    if (check == null || itemId == null || itemType == null) {
      throw LvsWire.unknownShape(write, 'no check, itemID or itemType');
    }
    final why = check != '1'
        ? 'its check is not 1'
        : itemId != noteId
        ? 'it names another itemID than the one sent'
        : itemType != '1'
        ? "its itemType is not 1, a pupil's note"
        : null;
    if (why == null) return;
    throw SmartschoolLvsError(
      'The LVS answered ${write.what} without confirming it ($why): the '
      'service cannot tell whether the note was deleted. Read the category '
      'to check.',
      statusCode: 200,
    );
  }

  /// Whether [json], the answer to [write], the check of a note's edit lock
  /// (`checkItemEditor`, #261), says that someone else edits the note: JSON
  /// `{"editorExists": 0}`, or `1` with `editorFoundMsg1` and
  /// `editorFoundMsg2`, the texts of the web client's dialog (seen live,
  /// 2026-12-04), which this reads no further: they name the other user.
  ///
  /// Throws a [SmartschoolLvsError] (status `200`) for an answer without an
  /// `editorExists` it can read, naming no value.
  static bool editorExists(Object? json, LvsWrite write) {
    final value = json is Map ? json['editorExists'] : null;
    final exists = switch (value) {
      bool() => value,
      _ => switch (LvsWire.tryId(value)) {
        null => null,
        final number => number > 0,
      },
    };
    if (exists == null) throw LvsWire.unknownShape(write, 'editorExists');
    return exists;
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
