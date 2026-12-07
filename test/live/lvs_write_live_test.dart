// The test pupil of the LVS's live writes (#258), against the live LVS of
// the account of credentials.yml: a pupil search for the text the developer
// names finds that pupil alone, in the class named, and LiveWireGuard takes
// it as the one pupil the run may write notes for. What the writes check
// before they send is read here too (#259): the write rights of the
// categories for the test pupil's class and a template (the school's
// configuration, no pupil; counts and types only). #260 writes one note
// for the test pupil, in a category the account may write for its class
// whose template has fields of several types (picked at run time, never
// named in the code), reads it back and compares it with what it sent, and
// deletes it in a tearDown that also runs when the test failed; then it
// checks that no note of the live suite is left on the test pupil
// (doc/lvs-privacy.md, "Writes"). #261 writes a second note, edits its
// title, its date and one value, checks its new ID and that every other
// field is kept, and deletes it by its current ID the same way. #262: the
// tearDowns delete the run's notes with LvsService.deleteNote, each as the
// category lists it (its current ID, its rights), and read the category
// again to check that they are gone. #263 writes a third note, with one
// attachment (a small text file that says "test", named after the run), in
// a category whose template has an attachment field, and edits it three
// times: keeping the attachment, replacing it by a second file, removing
// it; it reads the note back after each step (counts, and whether the names
// are the run's files: bools), and deletes it the same way.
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

import 'dart:io';

import 'package:flutter_smartschool/flutter_smartschool.dart';
import 'package:flutter_smartschool/src/services/lvs_wire.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/live_client.dart';
import 'support/live_run.dart';
import 'support/live_wire_guard.dart' show liveFilePrefix, liveLvsNotePrefix;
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

      // #259: what the writes check before they send, read-only. The rights
      // and the templates are the school's configuration (no pupil), but
      // their names and labels are the school's own: counts, types and
      // bools only.
      test('the write rights list categories the account may write in for '
          'the test pupil\'s class, and their templates have fields of '
          'known types (#259)', () async {
        final rights = await lvs.getCategoryRights();
        final writable = rights.writableIn(pupil!.classId);

        expect(writable.length, greaterThan(0));
        for (final category in writable) {
          expect(category.canWrite && !category.isDeleted, isTrue);
          expect(
            rights.canWrite(categoryId: category.id, classId: pupil.classId),
            isTrue,
          );
        }
        // The first that is not a folder: its notes go in it.
        final category = writable.firstWhere(
          (c) => !c.isTitle,
          orElse: () => writable.first,
        );
        final template = await lvs.getNoteTemplate(categoryId: category.id);

        expect(template.fields.length, greaterThan(0));
        for (final field in template.fields) {
          expect(field.paramId > 0, isTrue);
          expect(field.type == LvsNoteFieldType.unknown, isFalse);
          if (!field.type.hasOptions) expect(field.options.length, 0);
          expect(field.options.every((o) => o.id > 0), isTrue);
          // Every field has a directory, not only an attachment.
          expect(field.uploadDirectory.isNotEmpty, isTrue);
        }
        expect(run.guard.lvsNotesWritten.length, 0);
        expect(run.guard.violations, isEmpty);
      });

      test('a made-up category: an empty template, as for a category without '
          'fields, and the rights do not list it (#259)', () async {
        final rights = await lvs.getCategoryRights();
        final template = await lvs.getNoteTemplate(categoryId: _madeUpId);

        expect(template.fields.length, 0);
        expect(rights.category(_madeUpId) == null, isTrue);
        expect(
          rights.canWrite(categoryId: _madeUpId, classId: pupil!.classId),
          isFalse,
        );
        expect(run.guard.violations, isEmpty);
      });

      // #260: one note for the test pupil, with a value for every type of
      // its category's template, read back and compared with what was sent
      // (bools and counts only: nothing of the answers is printed), and
      // deleted in a tearDown that runs also when the test fails.
      test('a new note with a value for every type of its template reads '
          'back as it was sent, and is deleted afterwards (#260)', () async {
        final found = await lvs.searchPupils(pupil!.search);
        expect(found.length, 1);
        final pupilId = found.single.pupilId;
        final classId = pupil.classId;
        expect(run.guard.lvsWriteTarget?.pupilId == pupilId, isTrue);

        final (categoryId, template) = await _richestTemplate(lvs, classId);
        final values = _valuesFor(template);
        expect(_typesOf(values, template).length, greaterThan(1));
        // Before the write: whatever happens next, the run's notes go.
        addTearDown(
          () => _deleteRunNotes(
            run,
            lvs,
            pupilId: pupilId,
            classId: classId,
            categoryId: categoryId,
          ),
        );

        final title = '$liveLvsNotePrefix ${run.tag} add';
        final day = _noteDay();
        final ref = await lvs.addNote(
          pupilId: pupilId,
          classId: classId,
          categoryId: categoryId,
          title: title,
          values: {
            for (final MapEntry(:key, :value) in values.entries)
              key: value.value,
          },
          day: day,
          isConfidential: true,
        );

        expect(ref.pupilId == pupilId, isTrue);
        expect(ref.classId == classId, isTrue);
        expect(ref.categoryId == categoryId, isTrue);
        expect(run.guard.lvsNoteSaves, 1);
        expect(run.guard.lvsNotesWritten.contains(ref.noteId), isTrue);

        final notes = await lvs.getNotes(
          pupilId: pupilId,
          classId: classId,
          categoryId: categoryId,
        );
        final written = notes.where((n) => n.id == ref.noteId).toList();
        expect(written.length, 1);
        final note = written.single;
        expect(note.categoryId == categoryId, isTrue);
        expect(note.title == title, isTrue);
        expect(note.isConfidential, isTrue);
        // The LVS keeps the day sent, at the time it saved the note.
        expect(lvsDayOf(note.date) == _isoDay(day), isTrue);
        for (final (i, field) in template.fields.indexed) {
          final read = note.fields.where((f) => f.paramId == field.paramId);
          final sent = values[field.paramId];
          if (sent != null) {
            expect(read.length, 1, reason: 'template.fields[$i]');
            expect(
              sent.matches(read.single),
              isTrue,
              reason: 'template.fields[$i] (type ${field.type.name})',
            );
          } else if (field.type == LvsNoteFieldType.attachment) {
            // Left out: no attachments (#263).
            expect(
              read.every((f) => f.attachments.isEmpty),
              isTrue,
              reason: 'template.fields[$i]',
            );
          }
        }
        expect(run.guard.violations, isEmpty);
      });

      // #261: a note of the run, edited: its title, its date and time, and
      // one value change; it gets a new ID, and every other field is kept
      // (compared with the note as read before the edit, as bools and
      // counts: nothing of the answers is printed). Deleted in a tearDown
      // by its current ID, which also runs when the test fails.
      test('an edit changes the title, the date and one value, gives the '
          'note a new ID, and keeps every other field (#261)', () async {
        final found = await lvs.searchPupils(pupil!.search);
        expect(found.length, 1);
        final pupilId = found.single.pupilId;
        final classId = pupil.classId;
        expect(run.guard.lvsWriteTarget?.pupilId == pupilId, isTrue);

        final (categoryId, template) = await _richestTemplate(lvs, classId);
        final values = _valuesFor(template);
        final change = _changeFor(template);
        expect(change != null, isTrue);
        addTearDown(
          () => _deleteRunNotes(
            run,
            lvs,
            pupilId: pupilId,
            classId: classId,
            categoryId: categoryId,
          ),
        );

        final day = _noteDay();
        final added = await lvs.addNote(
          pupilId: pupilId,
          classId: classId,
          categoryId: categoryId,
          title: '$liveLvsNotePrefix ${run.tag} edit',
          values: {
            for (final MapEntry(:key, :value) in values.entries)
              key: value.value,
          },
          day: day,
        );
        Future<List<LvsNote>> read() => lvs.getNotes(
          pupilId: pupilId,
          classId: classId,
          categoryId: categoryId,
        );
        final before = (await read()).where((n) => n.id == added.noteId);
        expect(before.length, 1);
        final note = before.single;
        expect(note.canEdit, isTrue);

        final title = '$liveLvsNotePrefix ${run.tag} edited';
        // Exact, to the second (#261): a moment of the note's day that is
        // neither noon nor the time the LVS saved the note.
        final date = DateTime(day.year, day.month, day.day, 8, 15, 30);
        final (paramId, sent) = change!;
        final ref = await lvs.editNote(
          pupilId: pupilId,
          classId: classId,
          note: note,
          title: title,
          values: {paramId: sent.value},
          date: date,
        );

        expect(ref.noteId == note.id, isFalse);
        expect(ref.pupilId == pupilId, isTrue);
        expect(ref.classId == classId, isTrue);
        expect(ref.categoryId == categoryId, isTrue);
        expect(run.guard.lvsNoteEdits, 1);
        expect(run.guard.lvsNoteLocks, 1);
        expect(run.guard.lvsNotesWritten.contains(ref.noteId), isTrue);
        expect(run.guard.lvsNotesWritten.contains(note.id), isFalse);

        final notes = await read();
        expect(notes.where((n) => n.id == note.id).length, 0);
        final edited = notes.where((n) => n.id == ref.noteId).toList();
        expect(edited.length, 1);
        final after = edited.single;
        expect(after.title == title, isTrue);
        expect(_seconds(after.date) == _seconds(date), isTrue);
        expect(after.isConfidential == note.isConfidential, isTrue);
        expect(after.canEdit, isTrue);
        for (final (i, field) in template.fields.indexed) {
          final reason = 'template.fields[$i] (type ${field.type.name})';
          final was = note.fields.where((f) => f.paramId == field.paramId);
          final now = after.fields.where((f) => f.paramId == field.paramId);
          if (field.paramId == paramId) {
            expect(now.length, 1, reason: reason);
            expect(sent.matches(now.single), isTrue, reason: reason);
            expect(_sameValue(was.single, now.single), isFalse, reason: reason);
            continue;
          }
          if (field.type == LvsNoteFieldType.heading) continue;
          expect(now.length == was.length, isTrue, reason: reason);
          if (was.isEmpty) continue;
          // Kept: the value as before, and the attachments (none: the new
          // upload directory of the edit added none, #263).
          expect(_sameValue(was.single, now.single), isTrue, reason: reason);
          expect(
            now.single.attachments.length == was.single.attachments.length,
            isTrue,
            reason: reason,
          );
        }
        expect(run.guard.violations, isEmpty);
      });

      // #263: a note of the run with one attachment, then three edits of it:
      // the attachment kept, replaced by a second file, removed. Read back
      // after each step: counts, and whether the IDs and names are those of
      // the run's own files (bools; no name is printed). Deleted in a
      // tearDown by its current ID, which also runs when the test fails.
      test('a note with an attachment; edits keep it, replace it with another '
          'file and remove it (#263)', () async {
        final found = await lvs.searchPupils(pupil!.search);
        expect(found.length, 1);
        final pupilId = found.single.pupilId;
        final classId = pupil.classId;
        expect(run.guard.lvsWriteTarget?.pupilId == pupilId, isTrue);

        final (categoryId, template, paramId) = await _attachmentTemplate(
          lvs,
          classId,
        );
        final values = _valuesFor(template);
        addTearDown(
          () => _deleteRunNotes(
            run,
            lvs,
            pupilId: pupilId,
            classId: classId,
            categoryId: categoryId,
          ),
        );
        // The run's files: small text files that say "test".
        final folder = Directory.systemTemp.createTempSync('dartschool_lvs_');
        addTearDown(() => folder.deleteSync(recursive: true));
        String file(String name) =>
            (File(p.join(folder.path, name))..writeAsStringSync('test')).path;
        final firstName = '$liveFilePrefix${run.tag}.txt';
        final secondName = '$liveFilePrefix${run.tag}-2.txt';
        final first = file(firstName);
        final second = file(secondName);

        final editsBefore = run.guard.lvsNoteEdits;
        final added = await lvs.addNote(
          pupilId: pupilId,
          classId: classId,
          categoryId: categoryId,
          title: '$liveLvsNotePrefix ${run.tag} attachments',
          values: {
            for (final MapEntry(:key, :value) in values.entries)
              key: value.value,
            paramId: LvsFieldValue.files([first]),
          },
          day: _noteDay(),
        );
        Future<LvsNote> read(int id) async {
          final notes = await lvs.getNotes(
            pupilId: pupilId,
            classId: classId,
            categoryId: categoryId,
          );
          final listed = notes.where((n) => n.id == id).toList();
          expect(listed.length, 1);
          return listed.single;
        }

        List<LvsAttachment> filesOf(LvsNote note) => [
          for (final field in note.fields)
            if (field.paramId == paramId) ...field.attachments,
        ];
        Future<LvsNote> edit(LvsNote note, LvsFieldValue files) async {
          final ref = await lvs.editNote(
            pupilId: pupilId,
            classId: classId,
            note: note,
            values: {paramId: files},
          );
          expect(ref.noteId == note.id, isFalse);
          expect(run.guard.lvsNotesWritten.contains(ref.noteId), isTrue);
          return read(ref.noteId);
        }

        // Added: the one file of the run.
        var note = await read(added.noteId);
        var files = filesOf(note);
        expect(files.length, 1);
        expect(files.single.name == firstName, isTrue);
        final firstId = files.single.id;

        // Kept: the same file, by the same ID.
        note = await edit(note, LvsFieldValue.attachments(keep: [firstId]));
        files = filesOf(note);
        expect(files.length, 1);
        expect(files.single.id == firstId, isTrue);
        expect(files.single.name == firstName, isTrue);

        // Replaced: the first removed, the second added.
        note = await edit(note, LvsFieldValue.attachments(add: [second]));
        files = filesOf(note);
        expect(files.length, 1);
        expect(files.single.name == secondName, isTrue);
        expect(files.single.id == firstId, isFalse);

        // Removed: none left.
        note = await edit(note, LvsFieldValue.attachments());
        expect(filesOf(note).length, 0);
        // The other fields as sent with the note.
        for (final (i, field) in template.fields.indexed) {
          final sent = values[field.paramId];
          if (sent == null) continue;
          final now = note.fields.where((f) => f.paramId == field.paramId);
          expect(now.length, 1, reason: 'template.fields[$i]');
          expect(
            sent.matches(now.single),
            isTrue,
            reason: 'template.fields[$i] (type ${field.type.name})',
          );
        }

        expect(run.guard.lvsNoteEdits - editsBefore, 3);
        expect(run.guard.violations, isEmpty);
      });
    },
  );
}

/// A category ID no school has.
const _madeUpId = 999999999;

/// The most templates the live check of #260 reads to pick its category.
const _maxTemplates = 40;

/// The types of field a note of #260 takes a value for.
const _valueTypes = {
  LvsNoteFieldType.text,
  LvsNoteFieldType.richText,
  LvsNoteFieldType.radio,
  LvsNoteFieldType.checkbox,
  LvsNoteFieldType.select,
  LvsNoteFieldType.date,
};

/// The text of a text field: an obvious fake (doc/lvs-privacy.md, "Writes").
const _text = 'Testnotitie.';

/// The HTML of a rich text field, with quotes, a backslash and the end of a
/// CDATA section, which came back unchanged (seen live, #260).
const _html = '<p>Testnotitie. "test" \'test\' \\ ]]></p>';

/// The day of a date field: made up.
final _dateDay = DateTime(2030, 10, 1);

/// A value the live check sends, and whether a field read back holds it.
typedef _Sent = ({LvsFieldValue value, bool Function(LvsNoteField) matches});

/// The category the account may write in for a pupil of [classId] whose
/// template takes values of the most types of [_valueTypes], with no
/// mandatory field the library cannot fill (an attachment, a type it does
/// not know, a choice without options): the first of them, among the first
/// [_maxTemplates] such categories that are neither a folder nor hidden.
/// Its ID and template; the test fails when there is none.
Future<(int, LvsNoteTemplate)> _richestTemplate(
  LvsService lvs,
  int classId,
) async {
  final rights = await lvs.getCategoryRights();
  final candidates = rights
      .writableIn(classId)
      .where((c) => !c.isTitle && !c.isHidden)
      .take(_maxTemplates);
  (int, LvsNoteTemplate)? best;
  var most = 0;
  for (final category in candidates) {
    final template = await lvs.getNoteTemplate(categoryId: category.id);
    if (!_fillable(template)) continue;
    final types = _typesOf(_valuesFor(template), template).length;
    if (types > most) {
      best = (category.id, template);
      most = types;
    }
    if (most == _valueTypes.length) break;
  }
  if (best == null) {
    fail(
      'No category the account may write in for the test pupil\'s class '
      'has a template the live check can fill.',
    );
  }
  return best;
}

/// The category the account may write in for a pupil of [classId] whose
/// template has an attachment field that is not mandatory (#263), with no
/// mandatory field the library cannot fill, as [_richestTemplate] picks:
/// the one whose other fields take values of the most types, among the
/// first [_maxTemplates] such categories that are neither a folder nor
/// hidden. Its ID, its template and the param ID of its first such
/// attachment field; the test fails when there is none.
Future<(int, LvsNoteTemplate, int)> _attachmentTemplate(
  LvsService lvs,
  int classId,
) async {
  final rights = await lvs.getCategoryRights();
  final candidates = rights
      .writableIn(classId)
      .where((c) => !c.isTitle && !c.isHidden)
      .take(_maxTemplates);
  (int, LvsNoteTemplate, int)? best;
  var most = -1;
  for (final category in candidates) {
    final template = await lvs.getNoteTemplate(categoryId: category.id);
    if (!_fillable(template)) continue;
    final attachment = template.fields
        .where((f) => f.type == LvsNoteFieldType.attachment && !f.isMandatory)
        .firstOrNull;
    if (attachment == null) continue;
    final types = _typesOf(_valuesFor(template), template).length;
    if (types > most) {
      best = (category.id, template, attachment.paramId);
      most = types;
    }
    if (most == _valueTypes.length) break;
  }
  if (best == null) {
    fail(
      'No category the account may write in for the test pupil\'s class '
      'has a template with an attachment field that the live check can '
      'fill.',
    );
  }
  return best;
}

/// Whether the library can fill every mandatory field of [template].
bool _fillable(LvsNoteTemplate template) => template.fields.every(
  (field) =>
      !field.isMandatory ||
      field.type == LvsNoteFieldType.heading ||
      (_valueTypes.contains(field.type) &&
          (!field.type.hasOptions || field.options.isNotEmpty)),
);

/// The types of the fields of [template] that [values] holds a value for.
Set<LvsNoteFieldType> _typesOf(
  Map<int, _Sent> values,
  LvsNoteTemplate template,
) => {
  for (final field in template.fields)
    if (values.containsKey(field.paramId)) field.type,
};

/// A value for every field of [template] that takes one: a text, a rich
/// text, the first option of a radio or a select, the first two of check
/// boxes, a made-up day; none for a heading, an attachment (#263) or a type
/// the library does not know.
Map<int, _Sent> _valuesFor(LvsNoteTemplate template) {
  final values = <int, _Sent>{};
  for (final field in template.fields) {
    final options = [for (final option in field.options) option.id];
    final _Sent? sent = switch (field.type) {
      LvsNoteFieldType.text => (
        value: LvsFieldValue.text(_text),
        matches: (f) => f.value == _text,
      ),
      LvsNoteFieldType.richText => (
        value: LvsFieldValue.richText(_html),
        matches: (f) => f.html == _html,
      ),
      LvsNoteFieldType.radio ||
      LvsNoteFieldType.select when options.isNotEmpty => (
        value: LvsFieldValue.option(options.first),
        matches: (f) =>
            f.optionIds.length == 1 && f.optionIds.single == options.first,
      ),
      LvsNoteFieldType.checkbox when options.isNotEmpty => (
        value: LvsFieldValue.options(options.take(2)),
        matches: (f) => _sameIds(f.optionIds, options.take(2)),
      ),
      LvsNoteFieldType.date => (
        value: LvsFieldValue.date(_dateDay),
        matches: (f) =>
            f.date != null && lvsDayOf(f.date!) == _isoDay(_dateDay),
      ),
      _ => null,
    };
    if (sent != null) values[field.paramId] = sent;
  }
  return values;
}

/// A field of [template] for the edit of #261 to change, with a value that
/// differs from the one [_valuesFor] gives it: a text, else a choice with a
/// second option, else check boxes (the first option alone), else a date;
/// `null` when the template has none of them.
(int, _Sent)? _changeFor(LvsNoteTemplate template) {
  const text = 'Testnotitie. Bewerkt.';
  final changes = <LvsNoteFieldType, (int, _Sent)>{};
  for (final field in template.fields) {
    final options = [for (final option in field.options) option.id];
    final (int, _Sent)? change = switch (field.type) {
      LvsNoteFieldType.text => (
        field.paramId,
        (value: LvsFieldValue.text(text), matches: (f) => f.value == text),
      ),
      LvsNoteFieldType.radio ||
      LvsNoteFieldType.select when options.length > 1 => (
        field.paramId,
        (
          value: LvsFieldValue.option(options[1]),
          matches: (f) =>
              f.optionIds.length == 1 && f.optionIds.single == options[1],
        ),
      ),
      LvsNoteFieldType.checkbox when options.length > 1 => (
        field.paramId,
        (
          value: LvsFieldValue.options([options.first]),
          matches: (f) => _sameIds(f.optionIds, [options.first]),
        ),
      ),
      LvsNoteFieldType.date => (
        field.paramId,
        (
          value: LvsFieldValue.date(_changedDay),
          matches: (f) =>
              f.date != null && lvsDayOf(f.date!) == _isoDay(_changedDay),
        ),
      ),
      _ => null,
    };
    if (change != null) changes.putIfAbsent(field.type, () => change);
  }
  return changes[LvsNoteFieldType.text] ??
      changes[LvsNoteFieldType.radio] ??
      changes[LvsNoteFieldType.select] ??
      changes[LvsNoteFieldType.checkbox] ??
      changes[LvsNoteFieldType.date];
}

/// The day a date field gets in the edit of #261: made up, another than
/// [_dateDay].
final _changedDay = DateTime(2030, 10, 2);

/// Whether [a] and [b], the same field of a note before and after an edit,
/// hold the same value: as the LVS stored it, the options in any order.
bool _sameValue(LvsNoteField a, LvsNoteField b) =>
    a.type == b.type &&
    a.value == b.value &&
    a.html == b.html &&
    _sameIds(a.optionIds, b.optionIds) &&
    a.date == b.date;

/// The Unix time of [instant].
int _seconds(DateTime instant) => instant.millisecondsSinceEpoch ~/ 1000;

/// Whether [a] and [b] hold the same IDs, in any order.
bool _sameIds(Iterable<int> a, Iterable<int> b) =>
    (a.toList()..sort()).join(',') == (b.toList()..sort()).join(',');

/// The day of the note: yesterday, when it is of the current school year
/// (a day other than today, which the LVS keeps for a new note); today
/// otherwise.
DateTime _noteDay() {
  final now = DateTime.now();
  final yesterday = DateTime(now.year, now.month, now.day - 1);
  final inYear = LvsSchoolYear.current().includesDay(
    DateTime(yesterday.year, yesterday.month, yesterday.day, 12),
  );
  return inYear ? yesterday : DateTime(now.year, now.month, now.day);
}

/// The calendar day of [day] as `YYYY-MM-DD`.
String _isoDay(DateTime day) =>
    '${day.year.toString().padLeft(4, '0')}-'
    '${day.month.toString().padLeft(2, '0')}-'
    '${day.day.toString().padLeft(2, '0')}';

/// Deletes every note the run wrote for pupil [pupilId] (in category
/// [categoryId], the only one the run writes in), as the guard knows them
/// from the LVS's answers, with LvsService.deleteNote (#262), and checks
/// that they are gone: no note of the run in the category, and no note of
/// any run of the live suite in the test pupil's file. Counts only.
///
/// It reads the category first: deleteNote takes a note as the LVS answered
/// it last, and the guard takes the notes with a title of the run that it
/// lists as the run's, under their current ID. A delete by an older ID of an
/// edited note answers "deleted" but leaves the note (seen live, #261), so
/// a note whose edit answer the guard could not read is deleted by its
/// current ID too.
///
/// A note of the run that the read does not list, or whose rights do not let
/// the account delete it (neither should happen: the run wrote it), is
/// deleted all the same, by the delete of the allowlist of writes
/// (lvs_items/delItem, itemType 1), and the check fails. A delete that fails
/// does not keep the others from going out; the check fails, naming the
/// error's type only.
Future<void> _deleteRunNotes(
  LiveRun run,
  LvsService lvs, {
  required int pupilId,
  required int classId,
  required int categoryId,
}) async {
  final listed = {
    for (final note in await lvs.getNotes(
      pupilId: pupilId,
      classId: classId,
      categoryId: categoryId,
    ))
      note.id: note,
  };
  final written = run.guard.lvsNotesWritten.toList();
  final deletesBefore = run.guard.lvsNoteDeletes;
  final failures = <String>[];
  for (final id in written) {
    final note = listed[id];
    try {
      if (note != null && note.canDelete) {
        await lvs.deleteNote(note: note);
      } else {
        failures.add(
          note == null
              ? 'a note of the run that the category does not list'
              : 'a note of the run without the del right',
        );
        await _deleteByWire(run, id, categoryId);
      }
    } on Object catch (e) {
      failures.add('${e.runtimeType}');
    }
  }
  expect(failures, isEmpty);
  expect(run.guard.lvsNoteDeletes - deletesBefore, written.length);
  expect(run.guard.lvsNotesWritten.length, 0);

  final notes = await lvs.getNotes(
    pupilId: pupilId,
    classId: classId,
    categoryId: categoryId,
  );
  final runTitle = '$liveLvsNotePrefix ${run.tag}';
  expect(notes.where((n) => n.title.startsWith(runTitle)).length, 0);
  expect(notes.where((n) => written.contains(n.id)).length, 0);
  final all = await lvs.getAllNotes(pupilId: pupilId, classId: classId);
  expect(all.where((n) => n.title.startsWith(liveLvsNotePrefix)).length, 0);
  expect(run.guard.violations, isEmpty);
}

/// Deletes note [id] of the run in category [categoryId] by the delete of
/// the allowlist of writes itself (lvs_items/delItem, itemType 1): the way
/// out of [_deleteRunNotes] for a note deleteNote cannot take.
Future<void> _deleteByWire(LiveRun run, int id, int categoryId) async {
  final response = await LvsWire(run.client).dispatchWrite(LvsWire.deleteNote, {
    'itemID': '$id',
    'itemType': '1',
    'catID': '$categoryId',
  });
  LvsWire.dispatcherContent(
    response,
    LvsWire.deleteNote,
    answer: 'updateDelItems',
  );
}
