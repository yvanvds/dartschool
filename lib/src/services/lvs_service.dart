import 'dart:convert';
import 'dart:io';

import '../exceptions.dart';
import '../models/lvs_absence_models.dart';
import '../models/lvs_models.dart';
import '../models/lvs_plan_models.dart';
import '../models/lvs_results_models.dart';
import '../models/lvs_template_models.dart';
import '../models/lvs_write_models.dart';
import '../session.dart';
import 'lvs_absence_answers.dart';
import 'lvs_note_answers.dart';
import 'lvs_plan_answers.dart';
import 'lvs_result_answers.dart';
import 'lvs_template_answers.dart';
import 'lvs_wire.dart';
import 'lvs_write_answers.dart';
import 'smartschool_uploader.dart';

export '../models/lvs_absence_models.dart';
export '../models/lvs_models.dart';
export '../models/lvs_plan_models.dart';
export '../models/lvs_results_models.dart';
export '../models/lvs_template_models.dart';
export '../models/lvs_time.dart' show lvsDayOf;
export '../models/lvs_write_models.dart' show LvsFieldValue, LvsNoteRef;

/// Reads Smartschool's pupil tracking system (LVS, "leerlingvolgsysteem",
/// `/?module=LVS`) **as the logged-in teacher** (#160): finds a pupil by
/// name ([searchPupils]) and reads the overview of the pupil's file
/// ([getPupilFile]): who, which class, today's attendance, and which
/// sections of the file hold something; the pupil's notes, per category
/// ([getNotes]) or all of them ([getAllNotes], #161); and the pupil's
/// results ([getEvaluations], [getAllEvaluations], [getFeedback],
/// [getReports], #162); and the pupil's support plan ([getSupportPlan],
/// [getSupportPlanPeriods], [getProfileSketch], #163); and the pupil's
/// absences ([getAbsences], #164). [checkAccess] tells whether the account
/// may use the LVS, and [checkAccessDetails] how many classes it may see
/// there (#184). [getNoteTemplate] reads the fields of a note category, and
/// [getCategoryRights] where the account may write (#259): the school's
/// configuration, no pupil. [addNote] writes a new note in a pupil's file
/// (#260), after it checked both, [editNote] changes one (#261), and
/// [deleteNote] deletes one, for good (#262).
///
/// ```dart
/// final lvs = LvsService(client);
///
/// final found = await lvs.searchPupils('janssens'); // several can match
/// final pupil = found.first;
/// final file = await lvs.getPupilFile(
///   pupilId: pupil.pupilId,
///   classId: pupil.classId,
///   withTodayStatus: false, // the categories only: no attendance (#186)
/// );
/// // Each category on its own: a category's notes are not its sub-categories'.
/// final categories = [
///   for (final c in file.noteCategories) ...[c, ...c.descendants],
/// ];
/// for (final category in categories.where((c) => c.hasNotes)) {
///   final notes = await lvs.getNotes(
///     pupilId: pupil.pupilId,
///     classId: pupil.classId,
///     categoryId: category.id,
///   );
///   print('${notes.length} notes'); // the notes are about the pupil
/// }
/// ```
///
/// **Reads, and the writes of a note, by allowlists.** The LVS has writes
/// right next to its reads, some on the same URL (`PUT /LVS/Message`,
/// `PUT /LVS/Watch`, `setLastPupil`, which the web client sends for every
/// pupil it shows, the "viewed" flags, the edit locks). The service sends
/// only its reads, each on an explicit list (method, path, query and form
/// fields), and the writes of a note on a list of their own ([addNote],
/// [editNote], [deleteNote], #258), and refuses any other request before
/// it is sent ([SmartschoolLvsRequestNotAllowedError]). It never sends what
/// the web client sends "on the side" either: reading a pupil's file here
/// does not make it the last pupil the account viewed, and marks nothing as
/// seen.
///
/// The requests (read from the LVS's own JavaScript, and tried live without
/// a pupil, 2026-10-21):
/// - [searchPupils]: `GET /LVS/Spotlight?searchVal=<text>`, answered with
///   `{search, classes, pupils, teachers, groups, groupUsers}` (lists);
/// - [getPupilFile]: `GET /LVS/Spotlight/<pupil id>?classID=<class id>`,
///   answered with `{categories, pupil}`, then (unless `withTodayStatus` is
///   `false`, #186) `POST /LVS/Pupilxhr/getStatusInfo` with `pupilID`,
///   answered with a list of `{partOfDay, code: {name, code, color}}`;
/// - [checkAccess] and [checkAccessDetails]:
///   `POST /?module=LVS&file=treeBuilder` with `id` `0`, the root of the LVS's
///   left tree: the classes the account may see, no pupil;
/// - [getNotes]: the LVS's XML dispatcher, `POST /?module=LVS&file=dispatcher`
///   with the command `lvs_cats/getUserCatItems`, answered with the action
///   `renderPupilNotes` (#161);
/// - [getAllNotes]: the same dispatcher with `lvs_pupils/getUserData`,
///   answered with `renderPupilAllNotes` (#161);
/// - [getNoteTemplate]: the same dispatcher with `lvs_cats/getCatParams`,
///   answered with `renderCatParamsObject`, and [getCategoryRights]:
///   `POST /?module=LVS&file=jqDispatcher_settings&function=getCategories`,
///   answered with JSON as text (#259);
/// - [addNote]: those two reads, the upload of its files, if any (#263:
///   `GET /upload/api/v1/get-upload-directory` for each attachment field with
///   files, and `POST /Upload/Upload/Index` for each file), then the same
///   dispatcher with `lvs_pupils/savePupilNotes`, answered with
///   `showStartPage` (#260);
/// - [editNote]: those two reads, `GET /upload/api/v1/get-upload-directory`
///   for each attachment field and the upload of its new files, if any
///   (#263), the check of the note's edit lock
///   (`jqDispatcher_item`: `checkItemEditor`, and `forceMeAsEditor` when
///   forced), then the dispatcher with `lvs_pupils/editPupilNotes`, answered
///   with the notes of the category, `renderPupilNotes` (#261);
/// - [deleteNote]: the dispatcher with `lvs_items/delItem`, answered with
///   `updateDelItems` (#262);
/// - the results (#162): the GETs of the results app that the file's
///   "Resultaten" section shows, `/LVS/Results/getConfiguration`,
///   `getperiods`, `getcourses`, `getevaluationsofuser`, `getfeedback` and
///   `getreports`, each with `pupilId` and `groupId` (the class) and, but
///   the first, the school year (`startDate`, `endDate`), and, as the
///   results app sends them, the headers `X-Requested-With: XMLHttpRequest`
///   and `Content-Type: application/json` (#175), answered with JSON;
/// - the support plans (#163): the LVS's JSON dispatchers,
///   `POST /?module=LVS&file=jqDispatcher_hp&function=getIHP` (the plan) and
///   `getProfielSchets` (the profile sketch), and
///   `jqDispatcher_settings&function=getLVSspecificTitles` (the periods),
///   form-encoded, answered with JSON as text;
/// - [getAbsences] (#164): `POST /LVS/Pupilpresences` with `pupilID` and
///   `groupID`, answered with JSON: per school year, a list of days (#176);
///   on HTTP 500, the read of the pupil's file without today's status, to
///   tell a pupil the LVS does not know (#190).
///
/// They answer straight after a login: the LVS page (some 300 KB) does not
/// have to be loaded first (seen live).
///
/// ### Plain text
/// The LVS sends most texts as HTML. A text the models hold "as plain text"
/// is that HTML without its tags, its entities decoded, with its lines as
/// the web client shows them (#171): a line break (`<br>`) and each block
/// (a paragraph, a heading, an item of a list, a row of a table, ...) start
/// a new line (`\n`); within a line, white space comes as single spaces; no
/// empty lines, nothing before or after. The rich texts keep their HTML
/// too ([LvsNoteField.html], [LvsPlanItem.approachCommentHtml],
/// [LvsPlanItem.startSituationHtml], [LvsProfileSketch.html],
/// [LvsAbsence.motivationHtml], [LvsFeedback.html]).
///
/// ### Privacy
/// What this service returns is about pupils: see `doc/lvs-privacy.md`. Its
/// models print counts only (`toString()`), and its errors never carry a
/// name, a text or an ID of an answer in their message; a refused session
/// that names a search's URL has the search text left out.
///
/// ### Errors
/// - [SmartschoolLvsAccessDeniedError] (a [SmartschoolLvsError]): the LVS
///   refused the read to the account (HTTP `403`, or a redirect to
///   Smartschool's start page). What the LVS answers a teacher without LVS
///   rights and a pupil account was not captured. For the results, a `403`
///   is what the results app takes for "no access" (#162): with
///   [checkAccess] `true`, the account may use the LVS but not see the
///   pupil's results. [deleteNote] gets the text `geen toegang` for a note
///   the LVS does not know, as for a refusal (#262).
/// - [SmartschoolLvsNoWriteRightError] (a
///   [SmartschoolLvsAccessDeniedError]): [addNote] or [editNote] found that
///   the account may not write a note in the category for a pupil of the
///   class, [editNote] that the note's rights do not let it edit the
///   note ([LvsNote.canEdit]), or [deleteNote] that they do not let it
///   delete the note ([LvsNote.canDelete]). Nothing was sent.
/// - [SmartschoolLvsNoteLockedError] (a [SmartschoolLvsError]): [editNote]
///   found that someone else edits the note (the LVS's edit lock). The edit
///   was not sent.
/// - [SmartschoolLvsPupilNotFoundError] (a [SmartschoolLvsError]):
///   [getPupilFile] or [getNotes] got the LVS's placeholder pupil: it knows
///   no pupil of that ID in that class that the account may see; and
///   [getAbsences], when the LVS answered the absences with HTTP 500 and the
///   pupil's file with that placeholder (#190).
/// - [SmartschoolLvsCategoryNotFoundError] (a [SmartschoolLvsError]):
///   [getNotes] got no category: the LVS knows no category of notes of that
///   ID; [addNote]: the LVS's categories list none of that ID.
/// - [SmartschoolLvsRequestNotAllowedError] (a [SmartschoolLvsError]): the
///   service refused to send a request that is not one of its reads (a bug
///   of the library). Nothing was sent.
/// - [SmartschoolAttachmentUploadError]: [addNote] or [editNote] could not
///   upload the files of an attachment field (#263): Smartschool gave no
///   upload directory, or did not take a file. The note was not written.
/// - [SmartschoolLvsError] itself: the LVS answered with something the
///   service cannot use (another HTTP status than `200`, an HTML page,
///   invalid JSON, an unknown shape). Never an empty result.
/// - [SmartschoolSessionExpiredError]: Smartschool did not accept the
///   session, also after the client logged in again and retried once; for
///   the writes of [addNote], [editNote] and [deleteNote], at once: a write
///   is never sent again.
/// - Another [SmartschoolAuthenticationError]: logging in again failed.
/// - [SmartschoolConnectionError]: Smartschool could not be reached.
/// - [ArgumentError]: a blank search text, an ID that is not positive, a
///   school year that ends before it starts, or a page number, page size or
///   cap that is not positive, before anything is sent; for [addNote] and
///   [editNote], a blank title, a value that does not fit the category's
///   template, or a file that does not exist or has a name Smartschool does
///   not allow (#263), before the note is sent and before any upload.
class LvsService {
  final LvsWire _wire;

  /// Hands out the upload directories that a write sends for the
  /// attachment fields of a note (#261), and uploads their files into them
  /// (#263).
  final SmartschoolUploader _uploader;

  LvsService(SmartschoolClient client)
    : _wire = LvsWire(client),
      _uploader = SmartschoolUploader(client);

  // ---------------------------------------------------------------------------
  // Reads
  // ---------------------------------------------------------------------------

  /// Whether the account may use the LVS: `true` when the LVS answers the
  /// root of its left tree (the classes the account may see), `false` when
  /// it refuses it to the account ([SmartschoolLvsAccessDeniedError]). Reads
  /// no pupil; for a status check, before the other reads.
  ///
  /// `true` also for a root that lists no class: [checkAccessDetails] tells
  /// how many it lists. `true` for a pupil account too, whose root lists the
  /// pupil's own class (seen live, #168): a pupil may read their own notes
  /// and absences, and the LVS refuses them the rest
  /// ([SmartschoolLvsAccessDeniedError]).
  ///
  /// Any other failure is thrown: an answer the service cannot read (a
  /// plain [SmartschoolLvsError]) is not taken for missing rights.
  Future<bool> checkAccess() async => (await checkAccessDetails()).granted;

  /// Whether the account may use the LVS, as [checkAccess], with the number
  /// of classes the root of the LVS's left tree lists (#184): its nodes of
  /// type `class` (`attributes.rel`), not the LVS's other nodes there. One
  /// read, the same as [checkAccess]'s; no pupil.
  ///
  /// [LvsAccess.granted] with a [LvsAccess.classCount] of `0`: the LVS
  /// answers the account, but lists no class, so the account sees no pupil.
  /// A refusal ([SmartschoolLvsAccessDeniedError]) is [LvsAccess.denied].
  /// The result holds counts only: no class name and no ID.
  ///
  /// Any other failure is thrown, as for [checkAccess].
  Future<LvsAccess> checkAccessDetails() async {
    const read = LvsWire.tree;
    try {
      final response = await _wire.post(
        '/',
        query: read.fixedQuery,
        form: const {'id': '0'},
      );
      final classCount = _parseTreeRoot(LvsWire.json(response, read));
      return LvsAccess(granted: true, classCount: classCount);
    } on SmartschoolLvsAccessDeniedError {
      return const LvsAccess.denied();
    }
  }

  /// The pupils whose name matches [text], each with their class, in the
  /// LVS's order. Empty when no pupil matches. The classes the search also
  /// finds are left out.
  ///
  /// Several pupils can match. [LvsPupilMatch.name] is plain text: the
  /// LVS's markup that highlights the match is left out.
  ///
  /// A blank [text] is an [ArgumentError], before anything is sent.
  Future<List<LvsPupilMatch>> searchPupils(String text) async {
    final search = text.trim();
    if (search.isEmpty) {
      throw ArgumentError.value(text, 'text', 'must not be blank');
    }
    const read = LvsWire.pupilSearch;
    final response = await _wire.get(
      '/LVS/Spotlight',
      query: {'searchVal': search},
    );
    return _parseSearch(LvsWire.json(response, read));
  }

  /// The overview of the file of pupil [pupilId] in class [classId] (an
  /// [LvsPupilMatch] of [searchPupils] has both): who, which class, the
  /// sections of the file with whether each holds something, and the
  /// pupil's attendance today.
  ///
  /// Two reads: the file, then today's status. The LVS answers a pupil it
  /// does not know in that class with a placeholder pupil, which is a
  /// [SmartschoolLvsPupilNotFoundError] (today's status is then not read).
  ///
  /// With [withTodayStatus] `false`, one read: the file only, for an app
  /// that needs its sections or its [LvsPupilFile.noteCategories] and not
  /// the pupil's attendance today (#186). [LvsPupilFile.todayStatus] is then
  /// [LvsTodayStatus.none]: not read, not "no code today". The placeholder
  /// pupil is a [SmartschoolLvsPupilNotFoundError] all the same.
  ///
  /// An ID that is not positive is an [ArgumentError], before anything is
  /// sent.
  Future<LvsPupilFile> getPupilFile({
    required int pupilId,
    required int classId,
    bool withTodayStatus = true,
  }) async {
    if (pupilId <= 0) {
      throw ArgumentError.value(pupilId, 'pupilId', 'must be positive');
    }
    if (classId <= 0) {
      throw ArgumentError.value(classId, 'classId', 'must be positive');
    }
    final fileRead = LvsWire.pupilFile;
    final fileResponse = await _wire.get(
      '/LVS/Spotlight/$pupilId',
      query: {'classID': '$classId'},
    );
    final file = _parseFile(
      LvsWire.json(fileResponse, fileRead),
      pupilId: pupilId,
      classId: classId,
    );
    if (!withTodayStatus) return file;

    const statusRead = LvsWire.todayStatus;
    final statusResponse = await _wire.post(
      '/LVS/Pupilxhr/getStatusInfo',
      form: {'pupilID': '$pupilId'},
    );
    final status = _parseStatus(LvsWire.json(statusResponse, statusRead));
    return LvsPupilFile(
      pupilId: file.pupilId,
      classId: file.classId,
      name: file.name,
      className: file.className,
      classDescription: file.classDescription,
      teachers: file.teachers,
      sections: file.sections,
      todayStatus: status,
    );
  }

  /// The notes of category [categoryId] of the file of pupil [pupilId] in
  /// class [classId] in [schoolYear], in the LVS's order (#161). Empty when
  /// the category holds no notes of its own in [schoolYear].
  ///
  /// A category's own notes only, never those of its sub-categories (seen
  /// live, #180: the LVS answers a parent without the notes of its
  /// sub-categories, and each sub-category with its own). Read each of
  /// [LvsCategory.descendants] for those. [LvsPupilFile.noteCategories] lists
  /// the categories (the school's own: "gedrag", "zorg", ...).
  ///
  /// [schoolYear] is the period of the notes: the current school year
  /// (1 September to 31 August, Belgian time) when not given. Only the notes
  /// of that period are returned ([LvsSchoolYear.includesNote]: of a school
  /// year, those its label names, by their date when they have no label;
  /// of another range of days, by their date): the LVS is sent the period,
  /// as the web client sends it, but does not apply it reliably (seen live,
  /// #180: it answered notes of other school years, in this read and in
  /// [getAllNotes]). Confidential notes come with [LvsNote.isConfidential]
  /// `true`: the LVS decides which ones the account receives, the library
  /// does not leave them out.
  ///
  /// One request: the dispatcher's `lvs_cats/getUserCatItems` with `catID`,
  /// `userID`, `toolbarType` `main`, `syRange` (`{"from", "until"}`),
  /// `groupID` and `toolbarSide` `left`, as the web client opens a category
  /// (without its list layouts, `getCatListView`). The library sends nothing
  /// else: no "viewed" flag, no edit lock. Whether the LVS itself takes the
  /// notes as seen by the account on this read (their [LvsNote.isNew]) was
  /// not captured (#168).
  ///
  /// The LVS answers a pupil it does not know in that class with its
  /// placeholder pupil, a [SmartschoolLvsPupilNotFoundError], and a category
  /// it does not know without the category, a
  /// [SmartschoolLvsCategoryNotFoundError] (both seen live for made-up IDs),
  /// never an empty list. A pupil account that asks for another user's notes
  /// gets its own from the LVS, under its own ID: a
  /// [SmartschoolLvsAccessDeniedError] (seen live, #168). An ID that is not
  /// positive, or a [schoolYear] that ends before it starts, is an
  /// [ArgumentError], before anything is sent.
  Future<List<LvsNote>> getNotes({
    required int pupilId,
    required int classId,
    required int categoryId,
    LvsSchoolYear? schoolYear,
  }) async {
    _checkId(pupilId, 'pupilId');
    _checkId(classId, 'classId');
    _checkId(categoryId, 'categoryId');
    final period = _schoolYear(schoolYear);
    const read = LvsWire.categoryNotes;
    final response = await _wire.dispatch(read, {
      'catID': '$categoryId',
      'userID': '$pupilId',
      'toolbarType': 'main',
      'syRange': _range(period),
      'groupID': '$classId',
      'toolbarSide': 'left',
    });
    final content = LvsWire.dispatcherContent(
      response,
      read,
      answer: 'renderPupilNotes',
    );
    return _notesOf(
      period,
      LvsNoteAnswers.categoryNotes(
        content,
        pupilId: pupilId,
        classId: classId,
        categoryId: categoryId,
      ),
    );
  }

  /// All notes of the file of pupil [pupilId] in class [classId] in
  /// [schoolYear], of every category, in the order of the LVS's "all items"
  /// view of the file (its `dates`) (#161). Empty when the file holds no
  /// notes in [schoolYear].
  ///
  /// [schoolYear] is as for [getNotes]: only the notes of that period are
  /// returned ([LvsSchoolYear.includesNote]). The LVS answers this read with
  /// the notes of other school years too (seen live, #180: most of the
  /// view's notes were of other school years). One request: the dispatcher's
  /// `lvs_pupils/getUserData` with `userID`, `toolbarType` `main`, `groupID`,
  /// `syRange`, `viewAllFilter` `[]` and `filterData` `0`, as the web client
  /// opens the view, before it shows its filter buttons. Its
  /// answer holds the file's reports, absences, evaluations, messages and
  /// signals too: only the notes are read.
  ///
  /// The LVS answers a pupil it does not know with no data at all (seen live
  /// for a made-up ID): an empty list, as for a pupil without notes.
  /// [getPupilFile] tells the two apart. A pupil account that asks for
  /// another user's notes gets its own from the LVS, under its own ID: a
  /// [SmartschoolLvsAccessDeniedError] (seen live, #168), never an empty
  /// list. An ID that is not positive, or a [schoolYear] that ends before it
  /// starts, is an [ArgumentError], before anything is sent.
  Future<List<LvsNote>> getAllNotes({
    required int pupilId,
    required int classId,
    LvsSchoolYear? schoolYear,
  }) async {
    _checkId(pupilId, 'pupilId');
    _checkId(classId, 'classId');
    final period = _schoolYear(schoolYear);
    const read = LvsWire.allNotes;
    final response = await _wire.dispatch(read, {
      'userID': '$pupilId',
      'toolbarType': 'main',
      'groupID': '$classId',
      'syRange': _range(period),
      'viewAllFilter': '[]',
      'filterData': '0',
    });
    final content = LvsWire.dispatcherContent(
      response,
      read,
      answer: 'renderPupilAllNotes',
    );
    return _notesOf(period, LvsNoteAnswers.allNotes(content, pupilId: pupilId));
  }

  /// The notes of [notes] that are of [period], in their order (#180).
  static List<LvsNote> _notesOf(LvsSchoolYear period, List<LvsNote> notes) => [
    for (final note in notes)
      if (period.includesNote(note)) note,
  ];

  // ---------------------------------------------------------------------------
  // Templates and write rights (#259)
  // ---------------------------------------------------------------------------
  //
  // What the writes of a note (#260 to #263) check before they send, since
  // the LVS itself does not (#258): the fields of a category's template and
  // where the account may write. Both are the school's configuration, the
  // same for every pupil: neither read names a pupil.

  /// The template of note category [categoryId] (#259): the fields a note of
  /// it holds, in the LVS's order, each with its type, label, options,
  /// tooltip, mandatory flag and default ([LvsTemplateField]). Empty for a
  /// category without fields: a top category whose notes go in its
  /// sub-categories answered so (seen live).
  ///
  /// One request: the dispatcher's `lvs_cats/getCatParams` with `catID`,
  /// answered with the action `renderCatParamsObject`, as the web client
  /// asks for it when it opens the form of a new note. It reads no pupil.
  ///
  /// A category the LVS does not know comes back as an empty template too
  /// (seen live for a made-up ID): the answer does not tell it from one
  /// without fields. [getCategoryRights] lists the school's categories
  /// ([LvsCategoryRights.category]). An answer of more than one template
  /// (the dispatcher answers each command of a request apart) is a
  /// [SmartschoolLvsError]: the service sends one, and cannot tell which is
  /// the category's. An ID that is not positive is an [ArgumentError],
  /// before anything is sent.
  Future<LvsNoteTemplate> getNoteTemplate({required int categoryId}) async {
    _checkId(categoryId, 'categoryId');
    const read = LvsWire.noteTemplate;
    final response = await _wire.dispatch(read, {'catID': '$categoryId'});
    final contents = LvsWire.dispatcherContents(
      response,
      read,
      answer: 'renderCatParamsObject',
    );
    if (contents.length != 1) {
      throw LvsWire.unknownShape(read, 'more than one template');
    }
    return LvsTemplateAnswers.template(contents.single, categoryId: categoryId);
  }

  /// The school's note categories with the account's write rights (#259):
  /// every category, deleted ones included, each with its parent, whether it
  /// is a folder, hidden or deleted, and whether the account may write in it
  /// and for which classes ([LvsCategoryRight]).
  /// [LvsCategoryRights.canWrite] tells whether the account may write a note
  /// in a category for a pupil of a class, as the web client decides it: the
  /// category's write right, with the pupil's class among its classes; never
  /// in a deleted category.
  ///
  /// One request: `POST /?module=LVS&file=jqDispatcher_settings&function=`
  /// `getCategories`, with no fields, answered with JSON as text. It reads no
  /// pupil.
  Future<LvsCategoryRights> getCategoryRights() async {
    const read = LvsWire.categoryRights;
    final response = await _wire.post(
      read.path as String,
      query: read.fixedQuery,
    );
    return LvsTemplateAnswers.rights(LvsWire.json(response, read));
  }

  // ---------------------------------------------------------------------------
  // Writes of a note (#260, #261, #262)
  // ---------------------------------------------------------------------------
  //
  // The LVS checks less than its web client (#258): it saved a note without
  // a title, without its mandatory fields, and in a category without the
  // write right. So the library checks them, with the two reads above,
  // before it sends the write. The write goes out once, by the allowlist of
  // writes (LvsWire.writes): for one pupil, assigned to no one.

  /// Writes a new note in category [categoryId] of the file of pupil
  /// [pupilId] in class [classId] (#260), titled [title], with [values] for
  /// the fields of the category's template by their [LvsTemplateField.paramId],
  /// on [day] (today when not given), confidential when [isConfidential].
  /// Returns the note's ID as the LVS answered it ([LvsNoteRef]).
  ///
  /// ```dart
  /// final template = await lvs.getNoteTemplate(categoryId: categoryId);
  /// final ref = await lvs.addNote(
  ///   pupilId: pupil.pupilId,
  ///   classId: pupil.classId,
  ///   categoryId: categoryId,
  ///   title: 'Gesprek',
  ///   values: {
  ///     901: LvsFieldValue.text('...'),
  ///     902: LvsFieldValue.richText('<p>...</p>'),
  ///     903: LvsFieldValue.option(911), // a radio or a select
  ///     904: LvsFieldValue.options([912, 913]), // check boxes
  ///     905: LvsFieldValue.date(DateTime(2030, 10, 1)),
  ///     906: LvsFieldValue.files(['C:/tmp/verslag.pdf']), // attachments
  ///   },
  /// );
  /// ```
  ///
  /// **Checks first.** The LVS itself checks none of these (#258), so the
  /// library does, and sends nothing when one fails:
  /// - every ID is positive, and the [title] is not blank: the library
  ///   always asks for a title, whether the school requires one or not (its
  ///   setting is only in the LVS page, some 300 KB); an [ArgumentError],
  ///   before any request;
  /// - the account may write a note in the category for a pupil of the class
  ///   ([getCategoryRights], [LvsCategoryRights.canWrite]): a
  ///   [SmartschoolLvsNoWriteRightError] when not, a
  ///   [SmartschoolLvsCategoryNotFoundError] when the LVS lists no category
  ///   of that ID;
  /// - every key of [values] is a field of the category's template
  ///   ([getNoteTemplate]), each value fits its field's type (see
  ///   [LvsFieldValue]), an option is one of its field's, a heading and a
  ///   field of a type the library does not know get no value, every file
  ///   exists and has a name Smartschool allows ([LvsFieldValue.files]:
  ///   the name is checked before the upload), no attachments to keep
  ///   ([LvsFieldValue.attachments]: a new note has none), and every
  ///   mandatory field has a value (a text or a rich text that is not blank,
  ///   at least one check box, at least one file): an [ArgumentError]. Its
  ///   message names the field by its place in the template
  ///   (`template.fields[2]`) and its type, and a file by its place in the
  ///   value, never a value, a label, a file name or an ID.
  ///
  /// [classId] is the pupil's class, as [searchPupils] or [getPupilFile]
  /// give it: the write right is checked for it. The library does not check
  /// that the pupil is in it.
  ///
  /// **The fields.** A field left out of [values] is stored empty: the
  /// library does not fill in the template's defaults, as the web client's
  /// form does ([LvsTemplateField.defaultValue]). An attachment field left
  /// out, or given no files, is left out of the write: the note has no
  /// attachments there.
  ///
  /// **Attachments** (#263). After the checks and the two reads, and before
  /// the write, the files of each attachment field ([LvsFieldValue.files])
  /// are uploaded through Smartschool's upload step, as Intradesk and the
  /// Lesfiches upload theirs: a new upload directory per field
  /// (`GET /upload/api/v1/get-upload-directory`), each file into it
  /// (`POST /Upload/Upload/Index`), and the directory as the field's value
  /// in `variableData`, as the web client sends it (seen live, 2026-12-04).
  /// An upload that fails stops the write: a
  /// [SmartschoolAttachmentUploadError] that names the file by its place
  /// (its `fileName`, `statusCode` and `serverMessage` carry the rest), and
  /// nothing is saved; the files uploaded before it stay in a directory that
  /// no note takes. The note reads back with the files as
  /// [LvsNoteField.attachments], metadata only.
  ///
  /// **The day.** The note's day is the year, month and day of [day], as
  /// `DateTime(2030, 10, 1)` gives them (its time and time zone are not
  /// used), sent as noon of that day in Belgian time; today when `null`,
  /// sent as the moment of the call. The LVS keeps the day of a new note
  /// and sets its time to the moment it saves it (seen live, #260):
  /// [LvsNote.date] reads back as that day, at that time. Whether a teacher
  /// may date a note other than today is the school's setting, which the
  /// web client follows and the LVS did not (it saved a past day for a full
  /// admin account).
  ///
  /// **One write, once.** After the two reads, one request: the dispatcher's
  /// `lvs_pupils/savePupilNotes`, as the web client saves a new note
  /// (`groupID`, `fixedData` `{"title", "assignees": []}`, `variableData`
  /// with the values by param ID, `itemID` `0`, `userID`, `catID`, `private`,
  /// `filesToDelete` `{}`, `createDate`, `toolbarSide` `left`, `bulkEdit`
  /// `1`, `bulkPupils` `[]`, `gotoAfterItemSave` `catitems`,
  /// `refreshPupilNotes` `0`, `filesToCopy` `{}`, `referenceId` `undefined`,
  /// as the web client sends it). The note is for that one pupil (no other
  /// pupils get it) and assigned to no one (who would be notified). The
  /// write goes out once: when Smartschool refuses the session for it, a
  /// [SmartschoolSessionExpiredError], without logging in and sending it
  /// again (a second note); the client's next request logs in first.
  /// Whether the LVS notifies anyone of a new note (the pupil's followers,
  /// the class's teachers) was not captured.
  ///
  /// **The answer.** The LVS answers with a short list of the notes it
  /// wrote, one per pupil (`showStartPage`), from which the note's ID is
  /// read. An answer without the note of that pupil in that category, with
  /// more than one, or that does not confirm the save, is a
  /// [SmartschoolLvsError]: the note may have been saved all the same, so
  /// read the category ([getNotes]) before writing it again. A refusal of
  /// the LVS (`403`, a redirect to the start page) is a
  /// [SmartschoolLvsAccessDeniedError].
  Future<LvsNoteRef> addNote({
    required int pupilId,
    required int classId,
    required int categoryId,
    required String title,
    Map<int, LvsFieldValue> values = const {},
    DateTime? day,
    bool isConfidential = false,
  }) async {
    _checkId(pupilId, 'pupilId');
    _checkId(classId, 'classId');
    _checkId(categoryId, 'categoryId');
    final noteTitle = title.trim();
    if (noteTitle.isEmpty) {
      throw ArgumentError('The title of a note must not be blank.', 'title');
    }
    final createDate = day == null
        ? DateTime.now().millisecondsSinceEpoch ~/ 1000
        : lvsUnixSecondsOfDay(day, hour: 12);
    if (createDate <= 0) {
      throw ArgumentError('The day must be after 1 January 1970.', 'day');
    }

    final rights = await getCategoryRights();
    if (rights.category(categoryId) == null) {
      throw SmartschoolLvsCategoryNotFoundError(
        'The LVS lists no note category of that ID: no note was written.',
        pupilId: pupilId,
        classId: classId,
        categoryId: categoryId,
      );
    }
    if (!rights.canWrite(categoryId: categoryId, classId: classId)) {
      throw SmartschoolLvsNoWriteRightError(
        'The account may not write a note in that category for a pupil of '
        'that class (the LVS lists no write right for it, or the category is '
        'deleted). Nothing was sent.',
        categoryId: categoryId,
        classId: classId,
      );
    }
    final template = await getNoteTemplate(categoryId: categoryId);
    final noteData = _noteData(template, values);
    final variableData = noteData.variableData;
    await _upload(noteData.uploads, variableData, 'no note was written');

    const write = LvsWire.saveNote;
    final response = await _wire.dispatchWrite(write, {
      'groupID': '$classId',
      'fixedData': jsonEncode({'title': noteTitle, 'assignees': <Object>[]}),
      'variableData': jsonEncode(variableData),
      'itemID': '0',
      'userID': '$pupilId',
      'catID': '$categoryId',
      'private': isConfidential ? '1' : '0',
      'filesToDelete': '{}',
      'createDate': '$createDate',
      'toolbarSide': 'left',
      'bulkEdit': '1',
      'bulkPupils': '[]',
      'gotoAfterItemSave': 'catitems',
      'refreshPupilNotes': '0',
      'filesToCopy': '{}',
      // The web client's unset value, sent as text; what it is for was not
      // found (#260).
      'referenceId': 'undefined',
    });
    final content = LvsWire.dispatcherContent(
      response,
      write,
      answer: 'showStartPage',
    );
    final noteId = LvsWriteAnswers.writtenNoteId(
      content,
      write,
      pupilId: pupilId,
      categoryId: categoryId,
    );
    return LvsNoteRef(
      noteId: noteId,
      pupilId: pupilId,
      classId: classId,
      categoryId: categoryId,
    );
  }

  /// Changes note [note] of the file of pupil [pupilId] in class [classId]
  /// (#261): its title to [title], the fields of [values] (by their
  /// [LvsTemplateField.paramId], as [addNote] takes them), its date to
  /// [date], its confidentiality to [isConfidential]; what is `null` or left
  /// out of [values] stays as [note] holds it. Returns the note's **new** ID
  /// ([LvsNoteRef.noteId]).
  ///
  /// ```dart
  /// final notes = await lvs.getNotes(
  ///   pupilId: pupil.pupilId,
  ///   classId: pupil.classId,
  ///   categoryId: categoryId,
  /// );
  /// final ref = await lvs.editNote(
  ///   pupilId: pupil.pupilId,
  ///   classId: pupil.classId,
  ///   note: notes.first, // as getNotes read it: its values are kept
  ///   title: 'Gesprek (aangevuld)', // null: unchanged
  ///   values: {
  ///     903: LvsFieldValue.option(914), // only the fields that change
  ///     // Keep one attachment, add a file; the field's others are removed.
  ///     906: LvsFieldValue.attachments(keep: [921], add: ['C:/tmp/b.pdf']),
  ///   },
  ///   date: DateTime(2030, 10, 1, 9, 30), // null: unchanged
  /// );
  /// // ref.noteId is the note's ID from now on.
  /// ```
  ///
  /// **An edit replaces the whole note.** The LVS empties a field the edit
  /// leaves out (seen live, #261), so the library sends every field of the
  /// category's template, as the web client sends its whole form: the
  /// values of [values], and [note]'s values for the others, as read (check
  /// boxes read as `"<id>,<id>"` go out as `"<id>/<id>/"`, a date at its
  /// moment as read). So give [note] as the LVS answered it last
  /// ([getNotes], [getAllNotes]): a change made since by someone else is
  /// undone by this edit. A field [note] holds nothing in stays empty.
  ///
  /// **Every edit gives the note a new ID** (seen live, #261): the answer
  /// lists the note under a new ID, and the old one is no longer listed. An
  /// edit by an older ID still changed the current note, but keep the ID
  /// this returns.
  ///
  /// **Checks first**, and nothing is sent when one fails:
  /// - every ID is positive, the title is not blank (the note's own when
  ///   [title] is `null`: a note without a title needs one), and [date] is
  ///   after 1970: an [ArgumentError], before any request;
  /// - [note]'s own rights let the account edit it ([LvsNote.canEdit], its
  ///   `edit` right, as the web client shows its edit button): a
  ///   [SmartschoolLvsNoWriteRightError] when not, before any request;
  /// - the account may write a note in [note]'s category for a pupil of the
  ///   class, as for [addNote] ([getCategoryRights]): a
  ///   [SmartschoolLvsNoWriteRightError], or a
  ///   [SmartschoolLvsCategoryNotFoundError] when the LVS lists no such
  ///   category;
  /// - every value fits the category's template ([getNoteTemplate]) as for
  ///   [addNote], and so does the note: every mandatory field holds a value
  ///   after the edit, and no field of a type the library does not know
  ///   holds one ([LvsNoteFieldType.unknown]: the library cannot send it
  ///   back, and the edit would empty it), every attachment to keep is one
  ///   of [note]'s in that field, and a mandatory attachment field keeps or
  ///   gets a file. An [ArgumentError] that names the field by its place in
  ///   the template, never a value.
  ///
  /// **Attachments** (#263). Every attachment field of the template gets a
  /// new upload directory (`GET /upload/api/v1/get-upload-directory`, as the
  /// web client's form has one), whatever [values] holds for it: an empty
  /// value would drop the note's attachments (seen live, #261, #263), and is
  /// never sent. The directory itself adds nothing: the note's attachments
  /// stay, with their IDs (seen live). So, per attachment field:
  /// - left out of [values]: the note's attachments are kept;
  /// - [LvsFieldValue.attachments]: those of `keep` are kept, the files of
  ///   `add` are uploaded into the directory (`POST /Upload/Upload/Index`,
  ///   as for [addNote]), and the note's others of the field are removed:
  ///   sent in `filesToDelete`, `{"<file id>": "<file name>"}` as the note
  ///   holds them ([LvsAttachment.id], [LvsAttachment.name]), as the web
  ///   client removes them (seen live);
  /// - [LvsFieldValue.files]: the files replace the note's attachments of
  ///   the field (none kept).
  ///
  /// `filesToCopy` is sent as `{}`: the web client sends the note's
  /// attachments there, which made no difference to an edit (seen live); it
  /// copies the attachments of a note to another one. The uploads go before
  /// the edit lock and the edit: one that fails stops the edit, with a
  /// [SmartschoolAttachmentUploadError], as for [addNote].
  ///
  /// **The date.** [date] sets the note's date **and time** exactly, unlike
  /// [addNote]'s day: the moment of [date] (in any time zone), sent as its
  /// Unix time. It changes the "created" date of the note's history too
  /// (seen live). `null`: the note's [LvsNote.date], unchanged.
  ///
  /// **The edit lock.** Right before the edit, the library checks the
  /// note's edit lock, as the web client does when it opens a note for
  /// editing (`checkItemEditor`). When someone else edits the note, the
  /// edit is refused with a [SmartschoolLvsNoteLockedError], unless [force]:
  /// then the library takes the lock over first (`forceMeAsEditor`), as the
  /// web client's "continue" does, and the other user's open form saves
  /// over this edit later. The library does not release the lock: the web
  /// client releases it (`deleteEditor`) only when its form closes without
  /// saving, and the library always saves right after the check. Whether
  /// the check takes the lock for the account was not captured; the own
  /// account, from a second session too, never found itself as another
  /// editor (seen live).
  ///
  /// **One write, once.** Then one request: the dispatcher's
  /// `lvs_pupils/editPupilNotes`, with the params of [addNote]'s save (the
  /// note's ID in `itemID`), for that one pupil, assigned to no one, with
  /// `bulkEdit` `0` (the web client's `1`, "for every pupil" of a note
  /// written for several, would change the other pupils' notes too) and
  /// `refreshPupilNotes` `0`. It goes out once: when Smartschool refuses the
  /// session for it, a [SmartschoolSessionExpiredError], without sending it
  /// again. Whether the LVS notifies anyone of an edit was not captured.
  ///
  /// **The answer** is not [addNote]'s: the LVS answers an edit with the
  /// notes of the note's category (`renderPupilNotes`, as [getNotes] reads
  /// them; seen live, #261), where the edited note is listed under its new
  /// ID. The library takes the note with the title sent (of several, the
  /// one with the date sent). An answer without it, with more than one, or
  /// in another shape, is a [SmartschoolLvsError]: the note may have been
  /// changed all the same (under a new ID), so read the category
  /// ([getNotes]) before trying again. The LVS lists the notes of a period
  /// of its own: a note dated outside it may not be in the answer. A refusal
  /// of the LVS (`403`, a redirect to the start page) is a
  /// [SmartschoolLvsAccessDeniedError].
  Future<LvsNoteRef> editNote({
    required int pupilId,
    required int classId,
    required LvsNote note,
    String? title,
    Map<int, LvsFieldValue> values = const {},
    DateTime? date,
    bool? isConfidential,
    bool force = false,
  }) async {
    _checkId(pupilId, 'pupilId');
    _checkId(classId, 'classId');
    _checkId(note.id, 'note.id');
    _checkId(note.categoryId, 'note.categoryId');
    final categoryId = note.categoryId;
    if (title != null && title.trim().isEmpty) {
      throw ArgumentError('The title of a note must not be blank.', 'title');
    }
    final noteTitle = (title ?? note.title).trim();
    if (noteTitle.isEmpty) {
      throw ArgumentError(
        'The note has no title, and every note the library writes needs one: '
            'give a title.',
        'title',
      );
    }
    final createDate = (date ?? note.date).millisecondsSinceEpoch ~/ 1000;
    if (createDate <= 0) {
      throw ArgumentError('The date must be after 1 January 1970.', 'date');
    }
    if (!note.canEdit) {
      throw SmartschoolLvsNoWriteRightError(
        "The note's rights do not let the account edit it (its edit right is "
        'not above 0). Nothing was sent.',
        categoryId: categoryId,
        classId: classId,
      );
    }

    final rights = await getCategoryRights();
    if (rights.category(categoryId) == null) {
      throw SmartschoolLvsCategoryNotFoundError(
        "The LVS lists no note category of the note's: it was not edited.",
        pupilId: pupilId,
        classId: classId,
        categoryId: categoryId,
      );
    }
    if (!rights.canWrite(categoryId: categoryId, classId: classId)) {
      throw SmartschoolLvsNoWriteRightError(
        "The account may not write a note in the note's category for a "
        'pupil of that class (the LVS lists no write right for it, or the '
        'category is deleted). Nothing was sent.',
        categoryId: categoryId,
        classId: classId,
      );
    }
    final template = await getNoteTemplate(categoryId: categoryId);
    final noteData = _noteData(template, values, note: note);
    final variableData = noteData.variableData;
    // An empty value of an attachment field drops the note's attachments
    // (seen live, #261): every one gets a new upload directory, empty when
    // no file is added (#263).
    await _upload(noteData.uploads, variableData, 'the note was not edited');

    await _takeEditLock(note.id, force: force);
    const write = LvsWire.editNote;
    final response = await _wire.dispatchWrite(write, {
      'groupID': '$classId',
      'fixedData': jsonEncode({'title': noteTitle, 'assignees': <Object>[]}),
      'variableData': jsonEncode(variableData),
      'itemID': '${note.id}',
      'userID': '$pupilId',
      'catID': '$categoryId',
      'private': (isConfidential ?? note.isConfidential) ? '1' : '0',
      'filesToDelete': jsonEncode(noteData.filesToDelete),
      'createDate': '$createDate',
      'toolbarSide': 'left',
      'bulkEdit': '0',
      'bulkPupils': '[]',
      'gotoAfterItemSave': 'catitems',
      'refreshPupilNotes': '0',
      'filesToCopy': '{}',
      'referenceId': 'undefined',
    });
    // Not showStartPage, as for a new note: the notes of the category, as
    // getNotes reads them (seen live, #261).
    final content = LvsWire.dispatcherContent(
      response,
      write,
      answer: 'renderPupilNotes',
    );
    final noteId = LvsWriteAnswers.editedNoteId(
      LvsNoteAnswers.categoryNotes(
        content,
        pupilId: pupilId,
        classId: classId,
        categoryId: categoryId,
        request: write,
      ),
      write,
      previousId: note.id,
      title: noteTitle,
      date: createDate,
    );
    return LvsNoteRef(
      noteId: noteId,
      pupilId: pupilId,
      classId: classId,
      categoryId: categoryId,
    );
  }

  /// Deletes note [note] of a pupil's file (#262). **Final**: the LVS has no
  /// trash for notes, and the web client no restore (its "lost and found"
  /// is the archive of a school year).
  ///
  /// ```dart
  /// final notes = await lvs.getNotes(
  ///   pupilId: pupil.pupilId,
  ///   classId: pupil.classId,
  ///   categoryId: categoryId,
  /// );
  /// final note = notes.first; // as the LVS answered it last
  /// if (note.canDelete) await lvs.deleteNote(note: note);
  /// ```
  ///
  /// **The note's current ID.** Every edit gives a note a new ID (#261), and
  /// the LVS answers a delete by an older ID as done (`check` 1) but leaves
  /// the note, under its current ID (seen live). So give [note] as the LVS
  /// answered it last ([getNotes], [getAllNotes]); after an [editNote], read
  /// the category again for the note under the ID that the edit returned
  /// ([LvsNoteRef.noteId]). The answer confirms the command, not that the
  /// note is gone: to be sure, read the category after the delete.
  ///
  /// **Checks first**, and nothing is sent when one fails:
  /// - the note's IDs are positive: an [ArgumentError];
  /// - [note]'s own rights let the account delete it ([LvsNote.canDelete],
  ///   its `del` right, as the web client shows its delete button): a
  ///   [SmartschoolLvsNoWriteRightError] (its `classId` `null`) when not.
  ///
  /// **One write, once.** Then one request: the dispatcher's
  /// `lvs_items/delItem` with `itemID` (the note's ID), `itemType` `1` (a
  /// pupil's note) and `catID` (its category), as the web client sends it
  /// after its "are you sure". It goes out once: when Smartschool refuses
  /// the session for it, a [SmartschoolSessionExpiredError], without
  /// logging in and sending it again; the client's next request logs in
  /// first. Whether the LVS notifies anyone of a delete was not captured.
  ///
  /// **The answer** (`updateDelItems`): `check` `1` for the note's ID. Any
  /// other is a [SmartschoolLvsError]: the note may have been deleted all
  /// the same, so read the category before trying again. The LVS answers a
  /// note it does not know (one deleted already, a made-up ID) with the
  /// text `geen toegang` ("no access"), as it answers a refusal: a
  /// [SmartschoolLvsAccessDeniedError] either way (seen live; what it
  /// answers a teacher without the `del` right was not captured), as is a
  /// `403` or a redirect to the start page.
  Future<void> deleteNote({required LvsNote note}) async {
    _checkId(note.id, 'note.id');
    _checkId(note.categoryId, 'note.categoryId');
    if (!note.canDelete) {
      throw SmartschoolLvsNoWriteRightError(
        "The note's rights do not let the account delete it (its del right "
        'is not above 0). Nothing was sent.',
        categoryId: note.categoryId,
        classId: null,
      );
    }

    const write = LvsWire.deleteNote;
    final response = await _wire.dispatchWrite(write, {
      'itemID': '${note.id}',
      'itemType': '1',
      'catID': '${note.categoryId}',
    });
    final answers = LvsWire.dispatcherContents(
      response,
      write,
      answer: 'updateDelItems',
    );
    if (answers.length != 1) {
      throw LvsWire.unknownShape(write, 'more than one updateDelItems');
    }
    LvsWriteAnswers.deletedNote(answers.single, write, noteId: note.id);
  }

  /// Checks the edit lock of note [noteId] before an edit (#261), as the
  /// web client does when it opens a note for editing: throws a
  /// [SmartschoolLvsNoteLockedError] when someone else edits it, unless
  /// [force], which takes the lock over, as the web client's "continue"
  /// does. Each request is a write ([LvsWire.writes]), sent once.
  Future<void> _takeEditLock(int noteId, {required bool force}) async {
    const check = LvsWire.noteEditorCheck;
    final form = {'itemID': '$noteId'};
    final answer = await _wire.sendWrite(
      check.path as String,
      query: check.fixedQuery,
      form: form,
    );
    if (!LvsWriteAnswers.editorExists(LvsWire.json(answer, check), check)) {
      return;
    }
    if (!force) {
      throw SmartschoolLvsNoteLockedError(
        'Someone else edits the note in the LVS (its edit lock): the edit was '
        'not sent. Read the note again later, or pass force: true to take '
        'the lock over.',
        noteId: noteId,
        statusCode: answer.statusCode,
      );
    }
    const take = LvsWire.noteEditorForce;
    LvsWire.accepted(
      await _wire.sendWrite(
        take.path as String,
        query: take.fixedQuery,
        form: form,
      ),
      take,
    );
  }

  /// What a write of a note sends for its fields, after the checks: the
  /// `variableData` of a new note of [template] with [values] (#260), or of
  /// an edit of [note] (#261), with the value of each field as the LVS takes
  /// it, by its param ID, in the template's order; the attachment fields to
  /// upload files for (#263), whose value is `""` here until [_upload] puts
  /// their upload directory in; and, for an edit, the note's attachments to
  /// remove (`filesToDelete`, `{"<file id>": "<file name>"}`).
  ///
  /// For a new note, the fields without a value are left out (the LVS
  /// stores them empty), an attachment field without files too. For an
  /// edit, which replaces the whole note, a field without a value keeps the
  /// note's ([_keptValue]); every attachment field gets an upload directory
  /// (an empty value would drop the attachments), which keeps the note's
  /// attachments but those removed ([_attachmentFiles]).
  ///
  /// Throws an [ArgumentError] for [values] that do not fit [template], or a
  /// [note] whose values cannot be sent back (see [addNote], [editNote]).
  /// Its message names a field by its place in the template and its type,
  /// and a file by its place in the value, never a value, a label, a file
  /// name or an ID.
  static ({
    Map<String, String> variableData,
    List<_Upload> uploads,
    Map<String, String> filesToDelete,
  })
  _noteData(
    LvsNoteTemplate template,
    Map<int, LvsFieldValue> values, {
    LvsNote? note,
  }) {
    final fields = template.fields;
    final known = {for (final field in fields) field.paramId};
    if (!values.keys.every(known.contains)) {
      throw ArgumentError(
        "values holds a param ID that is not a field of the category's "
            'template.',
        'values',
      );
    }
    final data = <String, String>{};
    final uploads = <_Upload>[];
    final filesToDelete = <String, String>{};
    for (final (i, field) in fields.indexed) {
      final where = 'template.fields[$i] (type ${field.type.name})';
      final value = values[field.paramId];
      if (field.type == LvsNoteFieldType.attachment) {
        final files = _attachmentFiles(
          field,
          value,
          note,
          where,
          filesToDelete,
        );
        if (files != null) {
          // The upload directory, which _upload asks for.
          data['${field.paramId}'] = '';
          uploads.add((
            paramId: '${field.paramId}',
            where: where,
            files: files,
          ));
        }
        continue;
      }
      if (value == null && note != null) {
        final kept = _keptValue(field, note, where);
        if (kept != null) data['${field.paramId}'] = kept;
        continue;
      }
      if (value == null) {
        if (field.isMandatory && field.type != LvsNoteFieldType.heading) {
          throw ArgumentError(
            '$where is mandatory and has no value.',
            'values',
          );
        }
        continue;
      }
      switch (field.type) {
        case LvsNoteFieldType.heading:
          throw ArgumentError(
            '$where is a heading: it takes no value.',
            'values',
          );
        case LvsNoteFieldType.unknown:
          throw ArgumentError(
            '$where is of a type the library does not know: it takes no '
                'value.',
            'values',
          );
        // An attachment field was taken above (_attachmentFiles).
        case LvsNoteFieldType.attachment ||
            LvsNoteFieldType.text ||
            LvsNoteFieldType.richText ||
            LvsNoteFieldType.radio ||
            LvsNoteFieldType.checkbox ||
            LvsNoteFieldType.select ||
            LvsNoteFieldType.date:
          break;
      }
      final parts = _partsFor(field, value, where);
      final options = {for (final option in field.options) option.id};
      if (!parts.optionIds.every(options.contains)) {
        throw ArgumentError(
          'values holds an option for $where that is not one of its options.',
          'values',
        );
      }
      if (field.isMandatory && _isBlank(parts.text, parts.optionIds, field)) {
        throw ArgumentError(
          '$where is mandatory and its value is blank.',
          'values',
        );
      }
      data['${field.paramId}'] = parts.wire;
    }
    return (variableData: data, uploads: uploads, filesToDelete: filesToDelete);
  }

  /// The parts of [value] ([lvsFieldValueParts]), when it is for [field]'s
  /// type; an [ArgumentError] when not. [where] names the field.
  static ({
    String kind,
    Set<LvsNoteFieldType> types,
    String wire,
    String? text,
    List<int> optionIds,
    List<int> keep,
    List<String> files,
  })
  _partsFor(LvsTemplateField field, LvsFieldValue value, String where) {
    final parts = lvsFieldValueParts(value);
    if (!parts.types.contains(field.type)) {
      throw ArgumentError(
        '$where does not take an LvsFieldValue.${parts.kind}.',
        'values',
      );
    }
    return parts;
  }

  /// The files to upload into the upload directory of [field], an
  /// attachment field, for [value] (#263), or `null` when the write leaves
  /// the field out: on a new note ([note] `null`), when it gets no files.
  /// On an edit of [note], every attachment field gets a directory, so the
  /// list is empty when nothing is added; the note's attachments of the
  /// field that [value] does not keep go into [filesToDelete], by their ID
  /// and with their name, as the web client removes them (#263, seen live).
  /// Left out of the values ([value] `null`), the field keeps the note's
  /// attachments. [where] names the field for messages.
  ///
  /// Throws an [ArgumentError], whose message names no value and no file
  /// name, for a value of another kind, attachments to keep on a new note or
  /// that are not the note's in that field, a file that does not exist, has
  /// a name Smartschool does not allow ([SmartschoolUploader.isAllowedName],
  /// checked before the upload) or the name of another file of the field,
  /// and a mandatory field that would hold no file after the write.
  static List<String>? _attachmentFiles(
    LvsTemplateField field,
    LvsFieldValue? value,
    LvsNote? note,
    String where,
    Map<String, String> filesToDelete,
  ) {
    final own = note == null
        ? const <LvsAttachment>[]
        : note.fields
                  .where((f) => f.paramId == field.paramId)
                  .firstOrNull
                  ?.attachments ??
              const <LvsAttachment>[];
    if (value == null) {
      if (field.isMandatory && own.isEmpty) {
        throw ArgumentError(
          note == null
              ? '$where is mandatory and has no value: give files '
                    '(LvsFieldValue.files).'
              : '$where is mandatory and the note has no attachments there: '
                    'give files (LvsFieldValue.files).',
          'values',
        );
      }
      // A new note: no attachments there. An edit: the note's own, kept by
      // a new, empty upload directory.
      return note == null ? null : const [];
    }
    final parts = _partsFor(field, value, where);
    if (note == null && parts.keep.isNotEmpty) {
      throw ArgumentError(
        '$where: a new note has no attachments to keep (keep is not empty).',
        'values',
      );
    }
    final ownIds = {for (final attachment in own) attachment.id};
    if (!parts.keep.every(ownIds.contains)) {
      throw ArgumentError(
        "values holds an attachment to keep for $where that is not one of the "
            "note's attachments there.",
        'values',
      );
    }
    _checkFiles(parts.files, where);
    if (field.isMandatory && parts.keep.isEmpty && parts.files.isEmpty) {
      throw ArgumentError(
        '$where is mandatory and its value holds no file.',
        'values',
      );
    }
    for (final attachment in own) {
      if (!parts.keep.contains(attachment.id)) {
        filesToDelete['${attachment.id}'] = attachment.name;
      }
    }
    if (note == null && parts.files.isEmpty) return null;
    return parts.files;
  }

  /// Checks the files at [paths], of the field [where], before anything is
  /// uploaded (#263): each exists, has a name Smartschool allows
  /// ([SmartschoolUploader.isAllowedName], the name it is uploaded under:
  /// the last segment of its path), and a name no other of [paths] has (one
  /// upload directory takes them). An [ArgumentError] that names a file by
  /// its place, never its path or name.
  static void _checkFiles(List<String> paths, String where) {
    final names = <String>{};
    for (final (i, path) in paths.indexed) {
      final what = 'File $i of the value for $where';
      final file = File(path);
      if (path.trim().isEmpty) {
        throw ArgumentError('$what names no file.', 'values');
      }
      // The name it is uploaded under, as SmartschoolUploader.uploadFile
      // takes it. A path that is no file URI (on Windows, one with a
      // character Windows does not allow) is refused with an error that
      // quotes it: not passed on.
      final String name;
      try {
        name = file.uri.pathSegments.lastOrNull ?? '';
      } on ArgumentError {
        throw ArgumentError(
          '$what is not a path the library can upload a file from (a '
              'character the system does not allow in a file name?).',
          'values',
        );
      }
      if (name.trim().isEmpty || !SmartschoolUploader.isAllowedName(name)) {
        throw ArgumentError(
          '$what has a name Smartschool does not allow: no / : * ? " \\ < > '
              '|, and no dot at its start or end.',
          'values',
        );
      }
      if (!file.existsSync()) {
        throw ArgumentError('$what names no file.', 'values');
      }
      if (!names.add(name)) {
        throw ArgumentError(
          '$what has the name of an earlier file of the value: upload files '
              'with the same name in separate fields or writes.',
          'values',
        );
      }
    }
  }

  /// Uploads the files of [uploads] (#263), each attachment field's into a
  /// new upload directory of its own, which goes into [variableData] as the
  /// field's value; an attachment field without files gets an empty one.
  /// [notWritten] says, in an error, what became of the write: none was
  /// sent.
  ///
  /// Throws a [SmartschoolAttachmentUploadError] when Smartschool gives no
  /// directory or does not take a file: for a file, one whose message names
  /// it by its place in the field, never by its name (rule 6 of
  /// `doc/lvs-privacy.md`: a file name can name a pupil); its
  /// [SmartschoolAttachmentUploadError.fileName], `statusCode` and
  /// `serverMessage` are those of the uploader's.
  Future<void> _upload(
    List<_Upload> uploads,
    Map<String, String> variableData,
    String notWritten,
  ) async {
    for (final upload in uploads) {
      final directory = await _uploader.newDirectory();
      for (final (i, path) in upload.files.indexed) {
        try {
          await _uploader.uploadFile(directory, path);
        } on SmartschoolAttachmentUploadError catch (e) {
          final status = e.statusCode == null ? '' : ' (HTTP ${e.statusCode})';
          throw SmartschoolAttachmentUploadError(
            'Smartschool did not take file $i of the value for '
            '${upload.where}$status: $notWritten.',
            fileName: e.fileName,
            statusCode: e.statusCode,
            serverMessage: e.serverMessage,
          );
        }
      }
      variableData[upload.paramId] = directory;
    }
  }

  /// The value of [field] that an edit of [note] sends when it is given no
  /// new one (#261): the note's value as read, as `variableData` takes it
  /// back ([lvsWireValueOfField]: check boxes read as `"<id>,<id>"` go out
  /// as `"<id>/<id>/"`); `null` for a field to leave out (a heading, a field
  /// the note holds nothing in). An attachment field is not kept this way
  /// ([_attachmentFiles]). [where] names the field for messages.
  ///
  /// Throws an [ArgumentError] when the note cannot be sent back as read: a
  /// mandatory field it holds nothing in, a field of a type the library does
  /// not know that holds a value (the edit would empty it), a field the note
  /// holds as another type than its template. Its message names no value.
  static String? _keptValue(
    LvsTemplateField field,
    LvsNote note,
    String where,
  ) {
    final current = note.fields
        .where((f) => f.paramId == field.paramId)
        .firstOrNull;
    switch (field.type) {
      // An attachment field is kept by an upload directory
      // (_attachmentFiles).
      case LvsNoteFieldType.heading || LvsNoteFieldType.attachment:
        return null;
      case LvsNoteFieldType.unknown:
        if (current != null && current.rawValue.trim().isNotEmpty) {
          throw ArgumentError(
            '$where holds a value of a type the library does not know: an '
                'edit would empty it.',
            'note',
          );
        }
        return null;
      case LvsNoteFieldType.text ||
          LvsNoteFieldType.richText ||
          LvsNoteFieldType.radio ||
          LvsNoteFieldType.checkbox ||
          LvsNoteFieldType.select ||
          LvsNoteFieldType.date:
        break;
    }
    if (current != null && current.type != field.type) {
      throw ArgumentError(
        '$where: the note holds it as another type than its template; give '
            'it a value.',
        'note',
      );
    }
    final wire = current == null ? null : lvsWireValueOfField(current);
    if (field.isMandatory &&
        (wire == null ||
            _isBlank(
              current?.html ?? current?.rawValue,
              current?.optionIds ?? const [],
              field,
            ))) {
      throw ArgumentError(
        '$where is mandatory and the note holds no value there: give one.',
        'values',
      );
    }
    return wire;
  }

  /// Whether the value of [field], with [text] (of a text or a rich text)
  /// and [optionIds] (of check boxes), holds nothing, as a mandatory field
  /// may not: a blank text, a rich text without text or a picture, no check
  /// box ticked. An option and a date always hold something.
  static bool _isBlank(
    String? text,
    List<int> optionIds,
    LvsTemplateField field,
  ) => switch (field.type) {
    LvsNoteFieldType.text => (text ?? '').trim().isEmpty,
    LvsNoteFieldType.richText =>
      LvsWire.plainText(text ?? '').isEmpty &&
          !(text ?? '').toLowerCase().contains('<img'),
    LvsNoteFieldType.checkbox => optionIds.isEmpty,
    _ => false,
  };

  // ---------------------------------------------------------------------------
  // Results (#162)
  // ---------------------------------------------------------------------------
  //
  // The "Resultaten" section of a pupil's file ([LvsSectionType.results]):
  // the results app pupils and parents see, embedded in the LVS for one
  // pupil, so that a teacher sees the pupil's results in every course, not
  // only in their own gradebooks. A school whose file shows the older
  // [LvsSectionType.skore] section instead is not covered.
  //
  // Each read is one GET, with the results app's headers
  // (`X-Requested-With: XMLHttpRequest`, `Content-Type: application/json`,
  // [LvsWire.resultsHeaders], #175). Without them, the LVS answered every one
  // of them with HTTP 500 and Smartschool's error page, for a made-up pupil
  // ID in a made-up class (seen live, 2026-10-21) and for a real pupil
  // (#168): a plain SmartschoolLvsError. With them, it answers every one of
  // them for a made-up pupil, the configuration and an empty list or page
  // for the others, none with HTTP 500 (seen live, 2026-10-25); a real
  // pupil's answers match the parser's shapes (a browser capture, #175).

  /// What the results app may show the account for pupil [pupilId] in class
  /// [classId] (#162): `GET /LVS/Results/getConfiguration?pupilId&groupId`,
  /// answered with `{capabilities: {canUserSeeAll, canUserSeeSchoolyear}}`.
  ///
  /// Like every read of the results app, it goes out with the app's headers,
  /// `X-Requested-With: XMLHttpRequest` and `Content-Type: application/json`
  /// (#175): without them, the LVS answered a real pupil with HTTP 500.
  ///
  /// An ID that is not positive is an [ArgumentError], before anything is
  /// sent.
  Future<LvsResultsConfiguration> getResultsConfiguration({
    required int pupilId,
    required int classId,
  }) async {
    _checkId(pupilId, 'pupilId');
    _checkId(classId, 'classId');
    const read = LvsWire.resultsConfiguration;
    final response = await _wire.get(
      read.path as String,
      query: {'pupilId': '$pupilId', 'groupId': '$classId'},
    );
    return LvsResultAnswers.configuration(LvsWire.json(response, read));
  }

  /// The periods of the results of pupil [pupilId] in class [classId] in
  /// [schoolYear] (the current school year when not given), in the LVS's
  /// order (#162): `GET /LVS/Results/getperiods`, with the results app's
  /// headers (see [getResultsConfiguration]). Their IDs are what
  /// [getEvaluations] takes in `periodIds`.
  ///
  /// An ID that is not positive, or a school year that ends before it
  /// starts, is an [ArgumentError], before anything is sent.
  Future<List<LvsResultsPeriod>> getResultsPeriods({
    required int pupilId,
    required int classId,
    LvsSchoolYear? schoolYear,
  }) async {
    const read = LvsWire.resultsPeriods;
    final json = await _readResults(read, pupilId, classId, schoolYear);
    return LvsResultAnswers.periods(json);
  }

  /// The courses of the results of pupil [pupilId] in class [classId] in
  /// [schoolYear] (the current school year when not given), in the LVS's
  /// order (#162): `GET /LVS/Results/getcourses`, with the results app's
  /// headers (see [getResultsConfiguration]). Their IDs are what
  /// [getEvaluations] takes in `courseIds`.
  ///
  /// An ID that is not positive, or a school year that ends before it
  /// starts, is an [ArgumentError], before anything is sent.
  Future<List<LvsResultsCourse>> getResultsCourses({
    required int pupilId,
    required int classId,
    LvsSchoolYear? schoolYear,
  }) async {
    const read = LvsWire.resultsCourses;
    final json = await _readResults(read, pupilId, classId, schoolYear);
    return LvsResultAnswers.courses(json);
  }

  /// Page [pageNumber] (from 1) of the evaluations of pupil [pupilId] in
  /// class [classId] in [schoolYear] (the current school year when not
  /// given), [itemsOnPage] per page, in the LVS's order (#162). Only those
  /// of the courses [courseIds] and the periods [periodIds] when given; all
  /// of them when empty, as the results app asks for them.
  ///
  /// One request: `GET /LVS/Results/getevaluationsofuser` with `pupilId`,
  /// `groupId`, `pageNumber`, `itemsOnPage`, `courseIds` and `periodIds`
  /// (sorted, comma-separated, left out when empty) and the school year
  /// (`startDate`, `endDate`), with the results app's headers (see
  /// [getResultsConfiguration]). The answer is a list: [LvsEvaluationPage]
  /// tells whether a next page may hold more ([LvsEvaluationPage.mayHaveMore]);
  /// [getAllEvaluations] reads them all. The results app itself asks for one
  /// page of 9999; whether the LVS pages a real pupil's list was not
  /// captured (#168).
  ///
  /// An ID that is not positive, a [pageNumber] or [itemsOnPage] that is not
  /// positive, or a school year that ends before it starts, is an
  /// [ArgumentError], before anything is sent.
  Future<LvsEvaluationPage> getEvaluations({
    required int pupilId,
    required int classId,
    Iterable<int> courseIds = const [],
    Iterable<int> periodIds = const [],
    int pageNumber = 1,
    int itemsOnPage = 100,
    LvsSchoolYear? schoolYear,
  }) async {
    _checkId(pupilId, 'pupilId');
    _checkId(classId, 'classId');
    _checkCount(pageNumber, 'pageNumber');
    _checkCount(itemsOnPage, 'itemsOnPage');
    final courses = _idList(courseIds, 'courseIds');
    final periods = _idList(periodIds, 'periodIds');
    final period = _schoolYear(schoolYear);
    const read = LvsWire.evaluations;
    final response = await _wire.get(
      read.path as String,
      query: {
        'pupilId': '$pupilId',
        'groupId': '$classId',
        'pageNumber': '$pageNumber',
        'itemsOnPage': '$itemsOnPage',
        if (courses.isNotEmpty) 'courseIds': courses,
        if (periods.isNotEmpty) 'periodIds': periods,
        'startDate': period.firstDay,
        'endDate': period.lastDay,
      },
    );
    return LvsEvaluationPage(
      pageNumber: pageNumber,
      itemsOnPage: itemsOnPage,
      evaluations: LvsResultAnswers.evaluations(LvsWire.json(response, read)),
    );
  }

  /// The evaluations of pupil [pupilId] in class [classId], read page by
  /// page with [getEvaluations] ([itemsOnPage] per page, the filters as
  /// there) until a page is not full, or [maxPages] pages were read (#162).
  ///
  /// [LvsEvaluationList.isComplete] is `false` when the cap stopped the
  /// reading with a full page: there may be more. An evaluation that comes
  /// again on a later page (the list changed while it was read) is kept
  /// once. A page that holds only evaluations of the pages before it means
  /// that the LVS does not page the list: a [SmartschoolLvsError], not a
  /// list that looks complete. A page with more than [itemsOnPage]
  /// evaluations means it sent all of them at once: the list is complete.
  ///
  /// A [maxPages] that is not positive is an [ArgumentError], as are the
  /// arguments [getEvaluations] refuses, before anything is sent.
  Future<LvsEvaluationList> getAllEvaluations({
    required int pupilId,
    required int classId,
    Iterable<int> courseIds = const [],
    Iterable<int> periodIds = const [],
    int itemsOnPage = 100,
    int maxPages = 10,
    LvsSchoolYear? schoolYear,
  }) async {
    _checkCount(maxPages, 'maxPages');
    final courses = courseIds.toList();
    final periods = periodIds.toList();
    final year = schoolYear ?? LvsSchoolYear.current();
    final evaluations = <LvsEvaluation>[];
    final seen = <String>{};
    for (var number = 1; number <= maxPages; number++) {
      final page = await getEvaluations(
        pupilId: pupilId,
        classId: classId,
        courseIds: courses,
        periodIds: periods,
        pageNumber: number,
        itemsOnPage: itemsOnPage,
        schoolYear: year,
      );
      final fresh = [
        for (final evaluation in page.evaluations)
          if (seen.add(evaluation.identifier)) evaluation,
      ];
      if (number > 1 && page.evaluations.isNotEmpty && fresh.isEmpty) {
        throw SmartschoolLvsError(
          "The LVS answered page $number of the pupil's evaluations with the "
          'evaluations of the pages before it: it does not page the list, so '
          'the evaluations read are not all of them.',
          statusCode: 200,
        );
      }
      evaluations.addAll(fresh);
      if (!page.mayHaveMore) {
        return LvsEvaluationList(
          evaluations: evaluations,
          isComplete: true,
          pagesRead: number,
        );
      }
    }
    return LvsEvaluationList(
      evaluations: evaluations,
      isComplete: false,
      pagesRead: maxPages,
    );
  }

  /// The feedback on the results of pupil [pupilId] in class [classId] in
  /// [schoolYear] (the current school year when not given), in the LVS's
  /// order (#162): `GET /LVS/Results/getfeedback`, with the results app's
  /// headers (see [getResultsConfiguration]). Remarks on reports (of
  /// the class council, or per course) and teachers' feedback on
  /// evaluations, with their attachments as metadata ([LvsFeedback.kind]).
  /// Their text is plain text with its lines, as the notes' rich text, and
  /// the HTML the LVS gives is kept beside it ([LvsFeedback.html], #187).
  ///
  /// An ID that is not positive, or a school year that ends before it
  /// starts, is an [ArgumentError], before anything is sent.
  Future<List<LvsFeedback>> getFeedback({
    required int pupilId,
    required int classId,
    LvsSchoolYear? schoolYear,
  }) async {
    const read = LvsWire.resultsFeedback;
    final json = await _readResults(read, pupilId, classId, schoolYear);
    return LvsResultAnswers.feedback(json);
  }

  /// The reports of pupil [pupilId] in class [classId] in [schoolYear] (the
  /// current school year when not given), in the LVS's order (#162):
  /// `GET /LVS/Results/getreports`, with the results app's headers (see
  /// [getResultsConfiguration]). Metadata only: the library does not
  /// download a report ([LvsReport.downloadUrl] is kept).
  ///
  /// An ID that is not positive, or a school year that ends before it
  /// starts, is an [ArgumentError], before anything is sent.
  Future<List<LvsReport>> getReports({
    required int pupilId,
    required int classId,
    LvsSchoolYear? schoolYear,
  }) async {
    const read = LvsWire.reports;
    final json = await _readResults(read, pupilId, classId, schoolYear);
    return LvsResultAnswers.reports(json);
  }

  /// Sends [read], a GET of the results app with `pupilId`, `groupId` and
  /// the school year (and the app's headers, [LvsRead.headers]), and returns
  /// the JSON of its answer.
  Future<Object?> _readResults(
    LvsRead read,
    int pupilId,
    int classId,
    LvsSchoolYear? schoolYear,
  ) async {
    _checkId(pupilId, 'pupilId');
    _checkId(classId, 'classId');
    final period = _schoolYear(schoolYear);
    final response = await _wire.get(
      read.path as String,
      query: {
        'pupilId': '$pupilId',
        'groupId': '$classId',
        'startDate': period.firstDay,
        'endDate': period.lastDay,
      },
    );
    return LvsWire.json(response, read);
  }

  // ---------------------------------------------------------------------------
  // Support plans (#163)
  // ---------------------------------------------------------------------------
  //
  // The sections of type `handelingsplannen` of a pupil's file
  // ([LvsPupilFile.supportPlanSections]): the individual plan ("IHP") of the
  // pupil, per period of the school's structure of support plans, and the
  // profile sketch. Only the live plan is read (`exportID` 0): not an
  // archived export, nor the versions of an item. The evaluation of the plan
  // and its report are not read either (#170). Every read is one form POST of the
  // LVS's JSON dispatchers, as the web client opens a view; none of the calls
  // of its edit flow (`getIHPondersteuningsnood`, `getOD_doelstellingen`,
  // `/LVS/Handelingsplannen/checkSyntheseEditor`, ...) is on the allowlist.

  /// The left tree's colour that the web client sends with the period menu.
  static const _menuColor = '#418b09';

  /// The periods of the support plans of pupil [pupilId] in class [classId]
  /// (#163), in the LVS's order: what [getSupportPlan] and [getProfileSketch]
  /// take as `periodId`. Empty when the LVS gives no period menu, as for a
  /// class without a structure of support plans (seen live for a made-up
  /// class).
  ///
  /// One request: `POST /?module=LVS&file=jqDispatcher_settings&function=`
  /// `getLVSspecificTitles` with `groupID`, `pupilID`, `type` `hp_ihp`,
  /// `activeID` `0`, `color` and `archiveID` `0`, the menu the web client
  /// shows above the plan.
  ///
  /// An ID that is not positive is an [ArgumentError], before anything is
  /// sent.
  Future<List<LvsPlanPeriod>> getSupportPlanPeriods({
    required int pupilId,
    required int classId,
  }) async {
    _checkId(pupilId, 'pupilId');
    _checkId(classId, 'classId');
    const read = LvsWire.supportPlanPeriods;
    final response = await _wire.post(
      '/',
      query: read.fixedQuery,
      form: {
        'groupID': '$classId',
        'pupilID': '$pupilId',
        'type': 'hp_ihp',
        'activeID': '0',
        'color': _menuColor,
        'archiveID': '0',
      },
    );
    return LvsPlanAnswers.periods(LvsWire.json(response, read));
  }

  /// The support plan of pupil [pupilId] in class [classId] in period
  /// [periodId] (one of [getSupportPlanPeriods]; the current period when not
  /// given) (#163): the individual plan ("IHP") with its items, each with the
  /// support needs, goals and approach of its last version.
  ///
  /// [LvsSupportPlan.status] tells the outcomes apart: a plan, no plan for
  /// the pupil in the period, or no period (the LVS answered a made-up class
  /// so, seen live: a class without a structure of support plans). A school
  /// that does not use support plans has no section of their type in the
  /// pupil's file ([LvsPupilFile.supportPlanSections]). The LVS's answer for
  /// a pupil it does not know in a class it knows was not captured (#168):
  /// [getPupilFile] tells it apart.
  ///
  /// One request: `POST /?module=LVS&file=jqDispatcher_hp&function=getIHP`
  /// with `groupID`, `pupilID`, `periodID` (`0` for the current one) and
  /// `exportID` `0` (the live plan, not an archived export). The item filters
  /// the web client saves for the account are not applied.
  ///
  /// The web client filters the items by teacher and by course itself; the
  /// IDs it filters by are kept (#189): an item's author
  /// ([LvsPlanItem.authorId], a Smartschool user ID: compared with
  /// `SmartschoolClient.getCurrentUser()`, the account's own items), the
  /// courses it is planned in ([LvsPlanItem.courseIds]), and the kind and ID
  /// of each entry of a goal's planning ([LvsPlanGoal.moments]), with the
  /// plan's courses that name them ([LvsSupportPlan.courses]). Which courses
  /// the account teaches is not read yet (#196).
  ///
  /// An ID that is not positive is an [ArgumentError], before anything is
  /// sent.
  Future<LvsSupportPlan> getSupportPlan({
    required int pupilId,
    required int classId,
    int? periodId,
  }) async {
    _checkId(pupilId, 'pupilId');
    _checkId(classId, 'classId');
    if (periodId != null) _checkId(periodId, 'periodId');
    const read = LvsWire.supportPlan;
    final response = await _wire.post(
      '/',
      query: read.fixedQuery,
      form: {
        'groupID': '$classId',
        'pupilID': '$pupilId',
        'periodID': '${periodId ?? 0}',
        'exportID': '0',
      },
    );
    return LvsPlanAnswers.plan(LvsWire.json(response, read));
  }

  /// The profile sketch ("profielschets") of pupil [pupilId] in class
  /// [classId] in period [periodId] (the current period when not given)
  /// (#163). [LvsProfileSketch.hasSketch] is `false` when there is none: the
  /// LVS's own message in its place is left out.
  ///
  /// One request: `POST /?module=LVS&file=jqDispatcher_hp&function=`
  /// `getProfielSchets` with `pupilID`, `classID`, `periodID` (`0` for the
  /// current one) and `exportID` `0`. The pupil's name, birth date and age
  /// in its answer are not read.
  ///
  /// An ID that is not positive is an [ArgumentError], before anything is
  /// sent.
  Future<LvsProfileSketch> getProfileSketch({
    required int pupilId,
    required int classId,
    int? periodId,
  }) async {
    _checkId(pupilId, 'pupilId');
    _checkId(classId, 'classId');
    if (periodId != null) _checkId(periodId, 'periodId');
    const read = LvsWire.profileSketch;
    final response = await _wire.post(
      '/',
      query: read.fixedQuery,
      form: {
        'pupilID': '$pupilId',
        'classID': '$classId',
        'periodID': '${periodId ?? 0}',
        'exportID': '0',
      },
    );
    return LvsPlanAnswers.profileSketch(LvsWire.json(response, read));
  }

  // ---------------------------------------------------------------------------
  // Absences (#164)
  // ---------------------------------------------------------------------------

  /// The absences of pupil [pupilId] in class [classId] (#164): the
  /// half-days with an absence code, grouped by school year (the periods,
  /// several), each with its day, its code, the code's key, description and
  /// colour, and the motivation (plain text or HTML);
  /// [LvsAbsences.totalsByCode] counts them per code. What the file's
  /// absences section ([LvsSectionType.absences]) shows a teacher; the
  /// Presence module's own reads (`PresenceService`) are for absence
  /// administrators.
  ///
  /// One request: `POST /LVS/Pupilpresences` with `pupilID` and `groupID`
  /// (the class), as the web client opens the section. It sends no school
  /// year: the LVS picks the school years it answers with
  /// ([LvsAbsences.yearLabel] names one), and the library cannot ask for
  /// another. The section's charts (`/LVS/Pupilpresencesgraphs`) are not
  /// read. A motivation can hold health information: the library returns
  /// it, the app decides whether to show it.
  ///
  /// The days of a school year come as a list, dated only by the day the
  /// LVS shows (`formattedDate`, `vr 23 oktober 2030`): [LvsAbsence.date]
  /// is read from that text, and is `null` when it does not parse (#176).
  /// That shape is a real pupil's answer, as the developer captured it in a
  /// browser (shapes only).
  ///
  /// A pupil the LVS does not know in that class has no answer of its own
  /// here: the LVS answered a made-up pupil ID in a made-up class with
  /// HTTP 500 and Smartschool's error page (seen live, 2026-10-21), as it
  /// can answer any read it fails. So on a `500`, the service reads the
  /// pupil's file, as [getPupilFile] with `withTodayStatus` `false` (one
  /// `GET /LVS/Spotlight/<pupil id>?classID=<class id>`, no today's status)
  /// (#190): when the LVS answers that with its placeholder pupil, the
  /// absences throw a [SmartschoolLvsPupilNotFoundError] (with [pupilId] and
  /// [classId]), as [getPupilFile] does. Otherwise (the file of a pupil it
  /// knows, or a failure of that read) the `500` stands: a plain
  /// [SmartschoolLvsError] with its status, never an empty list. Another
  /// answer the service cannot use reads no file.
  ///
  /// An ID that is not positive is an [ArgumentError], before anything is
  /// sent.
  Future<LvsAbsences> getAbsences({
    required int pupilId,
    required int classId,
  }) async {
    _checkId(pupilId, 'pupilId');
    _checkId(classId, 'classId');
    const read = LvsWire.absences;
    final Object? json;
    try {
      final response = await _wire.post(
        read.path as String,
        form: {'pupilID': '$pupilId', 'groupID': '$classId'},
      );
      json = LvsWire.json(response, read);
    } on SmartschoolLvsError catch (e) {
      if (e.statusCode != 500 || e is SmartschoolLvsAccessDeniedError) rethrow;
      await _throwIfNoSuchPupil(pupilId, classId, failedRead: read);
      rethrow;
    }
    return LvsAbsenceAnswers.absences(json);
  }

  /// After [failedRead] for pupil [pupilId] in class [classId] got HTTP 500
  /// (#190): reads the pupil's file without today's status, and throws a
  /// [SmartschoolLvsPupilNotFoundError] when the LVS answers it with its
  /// placeholder pupil. Returns for any other outcome of that read, its
  /// failures too: the caller's error stands.
  Future<void> _throwIfNoSuchPupil(
    int pupilId,
    int classId, {
    required LvsRead failedRead,
  }) async {
    try {
      await getPupilFile(
        pupilId: pupilId,
        classId: classId,
        withTodayStatus: false,
      );
    } on SmartschoolLvsPupilNotFoundError {
      throw SmartschoolLvsPupilNotFoundError(
        'The LVS knows no such pupil in that class that the account may see: '
        "it answered ${failedRead.what} with HTTP 500, and the pupil's file "
        'with its placeholder pupil.',
        pupilId: pupilId,
        classId: classId,
      );
    } on Exception {
      // The file tells nothing about the pupil: the caller's error stands.
    }
  }

  /// Throws an [ArgumentError] for a [count] (a page number, a page size, a
  /// cap) that is not positive.
  static void _checkCount(int count, String name) {
    if (count <= 0) throw ArgumentError.value(count, name, 'must be positive');
  }

  /// [ids] sorted, each once, comma-separated, as the results app sends
  /// them; `''` for none. Throws an [ArgumentError] for an ID that is not
  /// positive.
  static String _idList(Iterable<int> ids, String name) {
    final sorted = ids.toSet().toList()..sort();
    for (final id in sorted) {
      if (id <= 0) throw ArgumentError.value(id, name, 'must be positive');
    }
    return sorted.join(',');
  }

  /// Throws an [ArgumentError] for an [id] that is not positive.
  static void _checkId(int id, String name) {
    if (id <= 0) throw ArgumentError.value(id, name, 'must be positive');
  }

  /// The `syRange` of [period]:
  /// `{"from":"YYYY-MM-DD","until":"YYYY-MM-DD"}`, as the LVS page sends it.
  static String _range(LvsSchoolYear period) =>
      jsonEncode({'from': period.firstDay, 'until': period.lastDay});

  /// [schoolYear], the current school year when `null`. Throws an
  /// [ArgumentError] for one that ends before it starts.
  static LvsSchoolYear _schoolYear(LvsSchoolYear? schoolYear) {
    final period = schoolYear ?? LvsSchoolYear.current();
    if (period.isEmpty) {
      throw ArgumentError.value(
        period,
        'schoolYear',
        'must not end before it starts',
      );
    }
    return period;
  }

  // ---------------------------------------------------------------------------
  // Answers
  // ---------------------------------------------------------------------------

  /// The number of classes of the root of the left tree: a list whose first
  /// node is the LVS's root (`attributes.rel` `lvs`) with a list of
  /// `children` (objects), of which the classes have `attributes.rel`
  /// `class`. No `children` is no class.
  static int _parseTreeRoot(Object? json) {
    const read = LvsWire.tree;
    if (json is! List || json.isEmpty || json.first is! Map) {
      throw LvsWire.unknownShape(read, 'not a list of tree nodes');
    }
    final root = json.first as Map;
    final attributes = root['attributes'];
    if (attributes is! Map || attributes['rel'] != 'lvs') {
      throw LvsWire.unknownShape(read, 'no root node (attributes.rel "lvs")');
    }
    final children = root['children'];
    if (children == null) return 0;
    if (children is! List) {
      throw LvsWire.unknownShape(read, 'children is not a list');
    }
    var classes = 0;
    for (final (i, child) in children.indexed) {
      if (child is! Map) {
        throw LvsWire.unknownShape(read, 'children[$i]: no object');
      }
      final childAttributes = child['attributes'];
      if (childAttributes is Map && childAttributes['rel'] == 'class') {
        classes++;
      }
    }
    return classes;
  }

  /// The pupils of a search answer: `{pupils: [{userID, classID, className,
  /// foundName, ...}], ...}`.
  static List<LvsPupilMatch> _parseSearch(Object? json) {
    const read = LvsWire.pupilSearch;
    if (json is! Map) throw LvsWire.unknownShape(read, 'not an object');
    final pupils = json['pupils'];
    if (pupils is! List) {
      throw LvsWire.unknownShape(read, 'no list of pupils');
    }
    return [
      for (final (i, pupil) in pupils.indexed) _parseMatch(pupil, 'pupils[$i]'),
    ];
  }

  static LvsPupilMatch _parseMatch(Object? pupil, String where) {
    const read = LvsWire.pupilSearch;
    if (pupil is! Map) throw LvsWire.unknownShape(read, '$where: no object');
    final pupilId = LvsWire.tryId(pupil['userID']);
    final classId = LvsWire.tryId(pupil['classID']);
    final foundName = pupil['foundName'];
    final className = pupil['className'];
    if (pupilId == null || pupilId <= 0) {
      throw LvsWire.unknownShape(read, '$where: no userID');
    }
    if (classId == null || classId <= 0) {
      throw LvsWire.unknownShape(read, '$where: no classID');
    }
    if (foundName is! String) {
      throw LvsWire.unknownShape(read, '$where: no foundName');
    }
    if (className != null && className is! String) {
      throw LvsWire.unknownShape(read, '$where: className is not a text');
    }
    return LvsPupilMatch(
      pupilId: pupilId,
      classId: classId,
      name: LvsWire.plainText(foundName),
      className: (className as String?)?.trim() ?? '',
    );
  }

  /// A pupil's file without today's status: `{categories: [...], pupil:
  /// {pupilID, name, class, classDesc, classID, teachers, ...}}`.
  static LvsPupilFile _parseFile(
    Object? json, {
    required int pupilId,
    required int classId,
  }) {
    final read = LvsWire.pupilFile;
    if (json is! Map) throw LvsWire.unknownShape(read, 'not an object');
    final pupil = json['pupil'];
    final categories = json['categories'];
    if (pupil is! Map) throw LvsWire.unknownShape(read, 'no pupil');
    if (categories is! List) {
      throw LvsWire.unknownShape(read, 'no list of categories');
    }
    if (LvsWire.tryId(pupil['pupilID']) != pupilId) {
      throw LvsWire.unknownShape(read, 'the pupil is not the one asked for');
    }
    // The LVS's placeholder for a pupil it does not know in that class: a
    // class of `null` (seen live, with a "not available" name).
    final answerClassId = pupil['classID'];
    if (answerClassId == null) {
      throw SmartschoolLvsPupilNotFoundError(
        'The LVS knows no such pupil in that class that the account may see '
        '(it answered with its placeholder pupil).',
        pupilId: pupilId,
        classId: classId,
      );
    }
    final fileClassId = LvsWire.tryId(answerClassId);
    if (fileClassId == null || fileClassId <= 0) {
      throw LvsWire.unknownShape(read, 'pupil.classID is not an ID');
    }
    final name = pupil['name'];
    if (name is! String) throw LvsWire.unknownShape(read, 'no pupil.name');
    return LvsPupilFile(
      pupilId: pupilId,
      classId: fileClassId,
      name: name.trim(),
      className: _text(pupil['class'], 'pupil.class'),
      classDescription: _text(pupil['classDesc'], 'pupil.classDesc'),
      teachers: _parseTeachers(pupil['teachers']),
      sections: [
        for (final (i, node) in categories.indexed)
          _parseSection(node, 'categories[$i]'),
      ],
      todayStatus: LvsTodayStatus.none,
    );
  }

  /// [value] as a text of the file: a string, trimmed, or `''` for none.
  static String _text(Object? value, String where) {
    if (value == null) return '';
    if (value is! String) {
      throw LvsWire.unknownShape(LvsWire.pupilFile, '$where is not a text');
    }
    return value.trim();
  }

  /// The class teachers: `{"<teacher id>": "<name>"}`, or `[]` for none (PHP
  /// sends an empty map as a list; seen live).
  static List<LvsTeacher> _parseTeachers(Object? teachers) {
    final read = LvsWire.pupilFile;
    if (teachers == null || (teachers is List && teachers.isEmpty)) {
      return const [];
    }
    if (teachers is! Map) {
      throw LvsWire.unknownShape(read, 'pupil.teachers is not a map');
    }
    final result = <LvsTeacher>[];
    for (final MapEntry(:key, :value) in teachers.entries) {
      final id = LvsWire.tryId(key);
      if (id == null || id <= 0 || value is! String) {
        throw LvsWire.unknownShape(
          read,
          'pupil.teachers: not an ID and a name',
        );
      }
      result.add(LvsTeacher(id: id, name: value.trim()));
    }
    return result;
  }

  /// A node of `categories`: `{id, type, name, isTitle, hasItems,
  /// hasNewItems, hasChildren, children, ...}`.
  static LvsSection _parseSection(Object? node, String where) {
    final read = LvsWire.pupilFile;
    if (node is! Map) throw LvsWire.unknownShape(read, '$where: no object');
    final id = LvsWire.tryId(node['id']);
    final type = node['type'];
    final name = node['name'];
    if (id == null || id < 0) {
      throw LvsWire.unknownShape(read, '$where: no id');
    }
    if (type is! String || type.trim().isEmpty) {
      throw LvsWire.unknownShape(read, '$where: no type');
    }
    if (name is! String) throw LvsWire.unknownShape(read, '$where: no name');
    bool flag(String key) {
      final value = node[key];
      if (value == null) return false;
      return LvsWire.tryFlag(value) ??
          (throw LvsWire.unknownShape(read, '$where: $key is not a flag'));
    }

    final children = node['children'];
    if (children != null && children is! List) {
      throw LvsWire.unknownShape(read, '$where: children is not a list');
    }
    return LvsSection(
      id: id,
      type: type.trim(),
      name: name.trim(),
      isTitle: flag('isTitle'),
      hasItems: flag('hasItems'),
      hasNewItems: flag('hasNewItems'),
      children: [
        for (final (i, child) in ((children as List?) ?? const []).indexed)
          _parseSection(child, '$where.children[$i]'),
      ],
    );
  }

  /// Today's status: `[{partOfDay, code: {name, code, color}}]`, `[]` for
  /// none.
  static LvsTodayStatus _parseStatus(Object? json) {
    const read = LvsWire.todayStatus;
    final List<Object?> halfDays;
    if (json is List) {
      halfDays = json;
    } else if (json is Map) {
      // PHP sends a list with gaps in its keys as a map.
      halfDays = json.values.toList();
    } else {
      throw LvsWire.unknownShape(read, 'not a list');
    }
    return LvsTodayStatus([
      for (final (i, halfDay) in halfDays.indexed)
        _parseHalfDay(halfDay, '[$i]'),
    ]);
  }

  static LvsHalfDayStatus _parseHalfDay(Object? halfDay, String where) {
    const read = LvsWire.todayStatus;
    if (halfDay is! Map) throw LvsWire.unknownShape(read, '$where: no object');
    final partOfDay = halfDay['partOfDay'];
    final code = halfDay['code'];
    if (partOfDay is! String || partOfDay.trim().isEmpty) {
      throw LvsWire.unknownShape(read, '$where: no partOfDay');
    }
    if (code is! Map) throw LvsWire.unknownShape(read, '$where: no code');
    String? text(String key) => switch (code[key]) {
      final String value => value.trim(),
      final num value => '$value',
      _ => null,
    };
    final short = text('code');
    final name = text('name');
    if (short == null) {
      throw LvsWire.unknownShape(read, '$where: no code.code');
    }
    if (name == null) {
      throw LvsWire.unknownShape(read, '$where: no code.name');
    }
    final color = text('color');
    return LvsHalfDayStatus(
      partOfDay: partOfDay.trim(),
      code: short,
      name: name,
      color: color == null || color.isEmpty ? null : color,
    );
  }
}

/// An attachment field of a write of a note (#263): its param ID, as
/// `variableData` keys it; where it is in the template, for messages; and
/// the paths of the files to upload into its upload directory (none: an
/// empty directory, which keeps an edited note's attachments).
typedef _Upload = ({String paramId, String where, List<String> files});
