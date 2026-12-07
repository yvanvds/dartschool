/// Models of the writes of a note in the LVS (#260, #261): the value of a
/// field of a new or an edited note ([LvsFieldValue]) and what the LVS
/// answered a write with ([LvsNoteRef]).
///
/// What a note says is about a pupil: these models print no value in
/// `toString()`, as the other LVS models do (`doc/lvs-privacy.md`, rule 6).
///
/// `LvsService` exports [LvsFieldValue] and [LvsNoteRef] only: the
/// functions at the end of this file are the library's own.
library;

import 'lvs_models.dart';
import 'lvs_template_models.dart';
import 'lvs_time.dart';

/// The value of a field of a note that the library writes
/// (`LvsService.addNote`, #260, and `LvsService.editNote`, #261), by the
/// field's type
/// ([LvsTemplateField.type] of the category's template):
///
/// - [LvsFieldValue.text]: a text ([LvsNoteFieldType.text]);
/// - [LvsFieldValue.richText]: HTML ([LvsNoteFieldType.richText]);
/// - [LvsFieldValue.option]: one option ([LvsNoteFieldType.radio],
///   [LvsNoteFieldType.select]), by its [LvsFieldOption.id];
/// - [LvsFieldValue.options]: options ([LvsNoteFieldType.checkbox]);
/// - [LvsFieldValue.date]: a day ([LvsNoteFieldType.date]);
/// - [LvsFieldValue.files]: files to attach ([LvsNoteFieldType.attachment],
///   #263);
/// - [LvsFieldValue.attachments]: the attachments of an edited note to keep,
///   and files to add ([LvsNoteFieldType.attachment], #263).
///
/// A heading ([LvsNoteFieldType.heading]) takes no value, nor does a type the
/// library does not know. An attachment field left out holds no attachments
/// on a new note, and keeps the note's own on an edit.
///
/// `LvsService.addNote` and `editNote` check each value against its field
/// before they send anything: the type, that an option is one of the
/// field's, and that the files exist, under names Smartschool allows, and
/// that the attachments to keep are the note's.
final class LvsFieldValue {
  const LvsFieldValue._(
    this._kind,
    this._types,
    this._wire, {
    String? text,
    List<int> optionIds = const [],
    List<int> keep = const [],
    List<String> files = const [],
  }) : _text = text,
       _optionIds = optionIds,
       _keep = keep,
       _files = files;

  /// A text, for a field of type [LvsNoteFieldType.text]: sent as it is.
  factory LvsFieldValue.text(String text) =>
      LvsFieldValue._('text', const {LvsNoteFieldType.text}, text, text: text);

  /// A rich text, for a field of type [LvsNoteFieldType.richText]: its
  /// [html], sent as it is, as the web client's editor sends it.
  factory LvsFieldValue.richText(String html) => LvsFieldValue._(
    'richText',
    const {LvsNoteFieldType.richText},
    html,
    text: html,
  );

  /// One option, for a field of type [LvsNoteFieldType.radio] or
  /// [LvsNoteFieldType.select]: the [LvsFieldOption.id] of one of the
  /// field's [LvsTemplateField.options]. Sent as the ID.
  ///
  /// An ID that is not positive is an [ArgumentError].
  factory LvsFieldValue.option(int optionId) {
    _checkOptionId(optionId, 'optionId');
    return LvsFieldValue._(
      'option',
      const {LvsNoteFieldType.radio, LvsNoteFieldType.select},
      '$optionId',
      optionIds: [optionId],
    );
  }

  /// Options, for a field of type [LvsNoteFieldType.checkbox]: the
  /// [LvsFieldOption.id]s of the field's options to tick, each once (a
  /// second time is left out), in their order. Empty: none ticked.
  ///
  /// Sent as the web client sends them: each ID followed by a `/`
  /// (`"<id>/<id>/"`, `""` for none). The LVS stores and answers them as
  /// `"<id>,<id>"` ([LvsNoteField.optionIds]).
  ///
  /// An ID that is not positive is an [ArgumentError].
  factory LvsFieldValue.options(Iterable<int> optionIds) {
    final ids = <int>[];
    for (final id in optionIds) {
      _checkOptionId(id, 'optionIds');
      if (!ids.contains(id)) ids.add(id);
    }
    return LvsFieldValue._(
      'options',
      const {LvsNoteFieldType.checkbox},
      ids.map((id) => '$id/').join(),
      optionIds: List.unmodifiable(ids),
    );
  }

  /// A day, for a field of type [LvsNoteFieldType.date]: the year, month and
  /// day of [day], as `DateTime(2030, 10, 1)` gives them; its time and its
  /// time zone are not used.
  ///
  /// Sent as the Unix time of the start of that day in Belgian time, the
  /// LVS's: the field reads back with that day as its
  /// [LvsNoteField.value] (`lvsDayOf` of its [LvsNoteField.date]). To keep
  /// the day of a field read before, give `DateTime.parse(field.value)`.
  ///
  /// A day before 2 January 1970 is an [ArgumentError].
  factory LvsFieldValue.date(DateTime day) {
    final seconds = lvsUnixSecondsOfDay(day, hour: 0);
    if (seconds <= 0) {
      throw ArgumentError('The day must be after 1 January 1970.', 'day');
    }
    return LvsFieldValue._('date', const {LvsNoteFieldType.date}, '$seconds');
  }

  /// Files, for a field of type [LvsNoteFieldType.attachment] (#263): the
  /// files at [paths], in their order, each uploaded under the last segment
  /// of its path as its name. After the write, the field holds these files,
  /// and only these:
  ///
  /// - on a new note (`LvsService.addNote`): its attachments there;
  /// - on an edit (`LvsService.editNote`): they replace the note's own
  ///   attachments of the field, which are removed. To keep some, give
  ///   [LvsFieldValue.attachments]; to keep them all, leave the field out.
  ///
  /// The same as `LvsFieldValue.attachments(add: paths)`. Empty: no files
  /// (on an edit, the field's attachments removed).
  ///
  /// The library uploads them into a new upload directory of Smartschool
  /// (`SmartschoolUploader`, as Intradesk and the Lesfiches do), one per
  /// field per write, and sends that directory as the field's value. Before
  /// anything is sent, `addNote` and `editNote` check that each file exists
  /// and has a name Smartschool allows (not one of `/ : * ? " \ < > |`, no
  /// dot at its start or end), and that no two files of the field have the
  /// same name: an [ArgumentError].
  factory LvsFieldValue.files(Iterable<String> paths) =>
      LvsFieldValue._attachments('files', const [], paths);

  /// The attachments of a field of type [LvsNoteFieldType.attachment] after
  /// an edit (`LvsService.editNote`, #263): the note's own of [keep], by
  /// their [LvsAttachment.id] (each once), and the files at [add], uploaded
  /// as [LvsFieldValue.files] uploads them. **The note's attachments of the
  /// field that [keep] leaves out are removed** (sent in the edit's
  /// `filesToDelete`). `LvsFieldValue.attachments()`: none, every attachment
  /// of the field removed.
  ///
  /// Every ID of [keep] must be an attachment of the note in that field
  /// (`LvsNoteField.attachments` of the note given to `editNote`): an
  /// [ArgumentError] otherwise, before anything is sent. A new note has no
  /// attachments to keep: `addNote` refuses a [keep] that is not empty.
  ///
  /// An ID that is not positive is an [ArgumentError].
  factory LvsFieldValue.attachments({
    Iterable<int> keep = const [],
    Iterable<String> add = const [],
  }) => LvsFieldValue._attachments('attachments', keep, add);

  /// The value of [LvsFieldValue.files] and [LvsFieldValue.attachments],
  /// made by the constructor [kind]. Its `variableData` value is the upload
  /// directory, which `LvsService` asks for when it writes.
  factory LvsFieldValue._attachments(
    String kind,
    Iterable<int> keep,
    Iterable<String> add,
  ) {
    final ids = <int>[];
    for (final id in keep) {
      if (id <= 0) {
        throw ArgumentError('An attachment ID must be positive.', 'keep');
      }
      if (!ids.contains(id)) ids.add(id);
    }
    return LvsFieldValue._(
      kind,
      const {LvsNoteFieldType.attachment},
      '',
      keep: List.unmodifiable(ids),
      files: List.unmodifiable(add),
    );
  }

  /// The constructor's name, for messages: `text`, `richText`, `option`,
  /// `options`, `date`, `files` or `attachments`.
  final String _kind;

  /// The types of field it is for.
  final Set<LvsNoteFieldType> _types;

  /// The value as the LVS takes it in `variableData`; `""` for files and
  /// attachments, whose value is the upload directory of the write.
  final String _wire;

  /// The text or the HTML of a text or a rich text; `null` for the others.
  final String? _text;

  /// The option IDs of an option or options; empty for the others.
  final List<int> _optionIds;

  /// The IDs of the attachments to keep of attachments; empty for the
  /// others.
  final List<int> _keep;

  /// The paths of the files to upload of files and attachments; empty for
  /// the others.
  final List<String> _files;

  static void _checkOptionId(int id, String name) {
    if (id <= 0) throw ArgumentError('An option ID must be positive.', name);
  }

  /// Shows the kind of value only: the value is about a pupil.
  @override
  String toString() => 'LvsFieldValue.$_kind(<value hidden>)';
}

/// A note the library wrote (#260): its ID, as the LVS answered the write,
/// with the pupil, the class and the category it is in.
///
/// The ID is the note's current one: an edit gives a note a new ID (#261),
/// and an older ID can still reach it. Keep the latest: a delete by an
/// older ID leaves the note (#262).
class LvsNoteRef {
  /// The note's ID (`itemID`), as the LVS answered the write.
  final int noteId;

  /// The pupil whose note it is (`userID`).
  final int pupilId;

  /// The pupil's class the note was written for (`groupID`).
  final int classId;

  /// The note's category (`catID`).
  final int categoryId;

  const LvsNoteRef({
    required this.noteId,
    required this.pupilId,
    required this.classId,
    required this.categoryId,
  });

  @override
  bool operator ==(Object other) =>
      other is LvsNoteRef &&
      other.noteId == noteId &&
      other.pupilId == pupilId &&
      other.classId == classId &&
      other.categoryId == categoryId;

  @override
  int get hashCode => Object.hash(noteId, pupilId, classId, categoryId);

  /// Shows no ID: they name a pupil and their note.
  @override
  String toString() => 'LvsNoteRef(<values hidden>)';
}

// -----------------------------------------------------------------------------
// The library's own: not exported (`LvsService` exports the two classes
// above only).
// -----------------------------------------------------------------------------

/// The parts of [value] that `LvsService` checks and sends: the name of its
/// constructor (`kind`, for messages), the field types it is for, the value
/// as `variableData` holds it (`wire`), the text or HTML of a text or a
/// rich text, the option IDs of an option or options, and the attachments
/// to keep (`keep`, by ID) and the paths of the files to upload (`files`)
/// of files and attachments (#263).
({
  String kind,
  Set<LvsNoteFieldType> types,
  String wire,
  String? text,
  List<int> optionIds,
  List<int> keep,
  List<String> files,
})
lvsFieldValueParts(LvsFieldValue value) => (
  kind: value._kind,
  types: value._types,
  wire: value._wire,
  text: value._text,
  optionIds: value._optionIds,
  keep: value._keep,
  files: value._files,
);

/// The value of [field], a field of a note as the LVS answered it (#161),
/// as `variableData` takes it back on an edit (#261), which sends every
/// field: an edit replaces the whole note, and a field left out is emptied.
/// `null` for a field that holds nothing to send (an empty text, no option,
/// no day), which an edit leaves out: it stays empty.
///
/// - a text and a rich text: as read ([LvsNoteField.rawValue], the HTML of a
///   rich text), not trimmed;
/// - a radio and a select: the option's ID ([LvsNoteField.optionIds]);
/// - check boxes, read as `"<id>,<id>"`: sent as `"<id>/<id>/"`, as
///   [LvsFieldValue.options] sends them;
/// - a date: its moment as read, a Unix time ([LvsNoteField.date]); a value
///   that is not a time (the LVS's `current`) as read.
///
/// Throws a [StateError] for a heading, an attachment field and a type the
/// library does not know: they are not sent this way (`LvsService.editNote`
/// leaves a heading out, sends a new upload directory for an attachment
/// field, which keeps its attachments, #263, and refuses a value of an
/// unknown type).
String? lvsWireValueOfField(LvsNoteField field) {
  String? orNull(String value) => value.isEmpty ? null : value;
  switch (field.type) {
    case LvsNoteFieldType.text:
      return orNull(field.rawValue);
    case LvsNoteFieldType.richText:
      return orNull(field.html ?? field.rawValue);
    case LvsNoteFieldType.radio || LvsNoteFieldType.select:
      return orNull(field.optionIds.join(','));
    case LvsNoteFieldType.checkbox:
      return orNull(field.optionIds.map((id) => '$id/').join());
    case LvsNoteFieldType.date:
      final date = field.date;
      if (date != null) return '${date.millisecondsSinceEpoch ~/ 1000}';
      return orNull(field.rawValue.trim());
    case LvsNoteFieldType.heading ||
        LvsNoteFieldType.attachment ||
        LvsNoteFieldType.unknown:
      throw StateError(
        'A field of type ${field.type.name} is not sent back as it was read.',
      );
  }
}

/// The Unix time (seconds) of [hour] o'clock in Belgian time on the day of
/// [day]: its year, month and day fields, its time and time zone not used.
int lvsUnixSecondsOfDay(DateTime day, {required int hour}) =>
    brusselsTimeToUtc(
      day.year,
      day.month,
      day.day,
      hour,
    ).millisecondsSinceEpoch ~/
    1000;
