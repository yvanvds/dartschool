// Tests for issue #261: the edit of a note in a pupil's file, as the
// logged-in teacher, through LvsService.editNote: the checks before anything
// is sent (the note's rights, the write right and the template of #259, the
// values and the note against the template), the merge (an edit replaces the
// whole note, so every field goes out: the changes, and the note's values
// as read), a new upload directory for each attachment field (an empty
// value would drop the attachments), the note's edit lock, the one write
// (lvs_pupils/editPupilNotes), and its answer: not the short answer of a
// save (showStartPage), but the notes of the category (renderPupilNotes,
// seen live), where the note is listed under its new ID. And its
// attachments (#263): kept by an empty upload directory, files added by an
// upload into it, removed by filesToDelete; the checks before any upload.
//
// The answers are the hand-written fixtures of test/fixtures/lvs/
// (doc/lvs-privacy.md: never trimmed from a live answer): notes/
// category_edit.xml (a note with a value in every field of templates/
// template.xml; with the title and date sent and a new ID, the answer to an
// edit), categories/categories.json (the write rights), in the shapes the
// research of #259 to #261 wrote down. The answers of the edit lock are
// written here, in the shape of #261: {"editorExists": 0}, or 1 with the
// dialog's texts.
//
// The fake Smartschool fails the test on any request that is not one of
// those of #259 to #261 or the upload of a file (#263): a login above all.
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_smartschool/flutter_smartschool.dart';
import 'package:flutter_smartschool/src/services/lvs_wire.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';
import 'package:xml/xml.dart';

import 'support/no_network.dart';
import 'support/temp_cache_dir.dart';

const _host = 'school.smartschool.be';

class _Credentials extends Credentials {
  @override
  String get username => 'user';
  @override
  String get password => 'pass';
  @override
  String get mainUrl => _host;
  @override
  String? get mfa => 'JBSWY3DPEHPK3PXP';
}

String _fixture(String name) =>
    File('test/fixtures/lvs/$name').readAsStringSync();

ResponseBody _answer(
  String body, {
  int status = 200,
  String contentType = 'application/xml; charset=UTF-8',
}) => ResponseBody.fromString(
  body,
  status,
  headers: {
    Headers.contentTypeHeader: [contentType],
  },
);

/// The answer of the dispatcher of [body], XML.
ResponseBody Function() _xml(String body) =>
    () => _answer(body);

/// The answer of a JSON dispatcher of [body], JSON sent as `text/html`, as
/// the LVS sends it.
ResponseBody Function() _json(String body) =>
    () => _answer(body, contentType: 'text/html; charset=UTF-8');

/// The pupil, its class, and the category of the note (categories.json:
/// 900411, write 1, classes 900101 and 900102).
const _pupil = 900001;
const _class = 900101;
const _category = 900411;

/// The note of notes/category_edit.xml, and the ID the edit gives it.
const _noteId = 900321;
const _newId = 900322;

/// The fields of templates/template.xml, by type.
const _heading = 900601;
const _text = 900602;
const _richText = 900603; // mandatory
const _radio = 900604; // options 900611, 900612
const _checkbox = 900605; // options 900613, 900614
const _select = 900606; // mandatory; option 900615
const _attachment = 900607;
const _date = 900608;
const _unknown = 900609;

/// The note's date (category_edit.xml), and that of its date field.
const _noteDate = 1917073800;
const _dateField = 1917080130;

/// The note with a value in every field (notes/category_edit.xml).
final _notes = _fixture('notes/category_edit.xml');

/// The template of every type (templates/template.xml).
final _template = _fixture('templates/template.xml');

/// The categories with their write rights (categories/categories.json).
final _categories = _fixture('categories/categories.json');

/// The LVS's answer to an edit with [params] (#261, seen live): not the
/// short answer of a save (showStartPage), but the notes of the category
/// (renderPupilNotes, as getUserCatItems answers): notes/category_edit.xml,
/// with the edited note under the ID [id], with the title and the date
/// sent.
String _edited(Map<String, String> params, {int id = _newId}) {
  final title = (jsonDecode(params['fixedData']!) as Map)['title'];
  return _notes
      .replaceAll('<itemID>$_noteId</itemID>', '<itemID>$id</itemID>')
      .replaceFirst(
        '<title><![CDATA[Testnotitie over de les.]]></title>',
        '<title><![CDATA[$title]]></title>',
      )
      .replaceFirst(
        '<date>$_noteDate</date>',
        '<date>${params['createDate']}</date>',
      );
}

/// [answer], a renderPupilNotes answer, with another note after its first:
/// a copy of it under the ID [id], titled [title] and dated [date] (a Unix
/// time) when given.
String _withNote(String answer, {required int id, String? title, int? date}) {
  final first = RegExp(r'<item>.*?</item>', dotAll: true).firstMatch(answer)!;
  var copy = first
      .group(0)!
      .replaceAll(RegExp(r'<itemID>\d+</itemID>'), '<itemID>$id</itemID>');
  if (title != null) {
    copy = copy.replaceFirst(
      RegExp(r'<title><!\[CDATA\[.*?\]\]></title>'),
      '<title><![CDATA[$title]]></title>',
    );
  }
  if (date != null) {
    copy = copy.replaceFirst(RegExp(r'<date>\d+</date>'), '<date>$date</date>');
  }
  return answer.replaceRange(first.end, first.end, '\n$copy');
}

/// The answer of the edit lock when nobody else edits the note.
const _free = '{"editorExists":0}';

/// The answer of the edit lock when someone else edits the note: the texts
/// of the web client's dialog, which name the other user (fakes).
const _locked =
    '{"editorExists":1,"editorFoundMsg1":"Piet Peeters is deze notitie aan '
    'het bewerken (test).","editorFoundMsg2":"Toch doorgaan? (test)"}';

/// The upload directory Smartschool hands out the [n]th time: 30 hex
/// characters.
String _directory(int n) => '${'0' * 24}9009${n.toString().padLeft(2, '0')}';

/// A command the fake Smartschool received from the XML dispatcher.
typedef _Command = ({
  String subsystem,
  String action,
  Map<String, String> params,
});

/// A file the fake Smartschool took through its upload step (#263): the
/// upload directory and the file's name.
typedef _Uploaded = ({String directory, String name});

/// A Smartschool whose LVS answers the requests of #259 to #261 and #263
/// with [answers], by request: `notes` (getUserCatItems), `rights`
/// (getCategories), `template` (getCatParams), `directory` (a new upload
/// directory), `upload` (the upload of a file, `true` unless [answers]
/// gives one), `check` (checkItemEditor), `force` (forceMeAsEditor) and
/// `edit` (editPupilNotes). Any other request fails the test.
class _Lvs implements HttpClientAdapter {
  _Lvs(this.answers);

  final Map<String, ResponseBody Function()> answers;

  /// Every request that reached it, by its name.
  final requests = <String>[];

  /// The dispatcher commands among them.
  final commands = <_Command>[];

  /// The `command` form field of each edit, as it was sent.
  final editCommands = <String>[];

  /// The answer to an edit with its params, when [answers] gives none: the
  /// LVS's (see [_edited]).
  String Function(Map<String, String> params) editAnswer = _edited;

  /// The forms of the edit lock's requests, in their order.
  final lockForms = <Map<String, String>>[];

  /// How many upload directories it handed out.
  var directories = 0;

  /// The files uploaded, in their order (#263).
  final uploaded = <_Uploaded>[];

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    final uri = options.uri;
    final data = options.data;
    final form = data is Map ? data.cast<String, String>() : <String, String>{};
    final query = uri.queryParameters;
    final isPost = options.method == 'POST' && uri.path == '/';
    final isLvs = isPost && query['module'] == 'LVS';
    String? request;
    if (isLvs && query.length == 2 && query['file'] == 'dispatcher') {
      final command = XmlDocument.parse(form['command']!);
      final received = (
        subsystem: command.findAllElements('subsystem').single.innerText,
        action: command.findAllElements('action').single.innerText,
        params: {
          for (final param in command.findAllElements('param'))
            param.getAttribute('name')!: param.innerText,
        },
      );
      commands.add(received);
      request = switch ((received.subsystem, received.action)) {
        ('lvs_cats', 'getUserCatItems') => 'notes',
        ('lvs_cats', 'getCatParams') => 'template',
        ('lvs_pupils', 'editPupilNotes') => 'edit',
        _ => null,
      };
      if (request == 'edit') {
        editCommands.add(form['command']!);
        if (!answers.containsKey('edit')) {
          requests.add('edit');
          return _answer(editAnswer(received.params));
        }
      }
    } else if (isLvs && query.length == 3) {
      request = switch ((query['file'], query['function'])) {
        ('jqDispatcher_settings', 'getCategories') => 'rights',
        ('jqDispatcher_item', 'checkItemEditor') => 'check',
        ('jqDispatcher_item', 'forceMeAsEditor') => 'force',
        _ => null,
      };
      if (request == 'check' || request == 'force') lockForms.add(form);
    } else if (options.method == 'GET' &&
        uri.path == '/upload/api/v1/get-upload-directory') {
      request = 'directory';
    } else if (options.method == 'POST' &&
        uri.path == '/Upload/Upload/Index' &&
        data is FormData) {
      request = 'upload';
      uploaded.add((
        directory: data.fields.singleWhere((f) => f.key == 'uploadDir').value,
        name: data.files.single.value.filename!,
      ));
    }
    if (request == null) {
      fail('Not a request of #259 to #261 or #263: ${options.method} $uri');
    }
    requests.add(request);
    if (request == 'directory' && !answers.containsKey('directory')) {
      return _answer(
        jsonEncode({'uploadDir': _directory(++directories)}),
        contentType: 'application/json',
      );
    }
    if (request == 'upload' && !answers.containsKey('upload')) {
      return _answer('true', contentType: 'text/plain; charset=UTF-8');
    }
    final answer = answers[request];
    if (answer == null) fail('The test gave no answer to the $request');
    return answer();
  }

  @override
  void close({bool force = false}) {}
}

/// A fake LVS with [answers] over the default ones (the note, the rights,
/// the template of every type, a free edit lock, the answer to an edit that
/// gives the note ID 900322), and the note as getNotes reads it from it. The
/// read of the note is not among the requests the server keeps.
Future<(_Lvs, LvsService, LvsNote)> _serve([
  Map<String, ResponseBody Function()> answers = const {},
]) async {
  final server = _Lvs({
    'notes': _xml(_notes),
    'rights': _json(_categories),
    'template': _xml(_template),
    'check': _json(_free),
    'force': _json('[]'),
    ...answers,
  });
  final client = await SmartschoolClient.create(
    _Credentials(),
    cacheDir: tempCacheDir(),
  );
  addTearDown(client.dispose);
  client.dio.httpClientAdapter = server;
  final lvs = LvsService(client);
  final notes = await lvs.getNotes(
    pupilId: _pupil,
    classId: _class,
    categoryId: _category,
    schoolYear: LvsSchoolYear.starting(2030),
  );
  server.requests.clear();
  server.commands.clear();
  return (server, lvs, notes.single);
}

/// The note of [answer], a renderPupilNotes answer, as getNotes reads it
/// from [server] (which keeps none of its requests).
Future<LvsNote> _read(_Lvs server, LvsService lvs, String answer) async {
  server.answers['notes'] = _xml(answer);
  final notes = await lvs.getNotes(
    pupilId: _pupil,
    classId: _class,
    categoryId: _category,
    schoolYear: LvsSchoolYear.starting(2030),
  );
  server.requests.clear();
  server.commands.clear();
  return notes.single;
}

/// Edits [note] of the pupil in its class, with what is given.
Future<LvsNoteRef> _edit(
  LvsService lvs,
  LvsNote note, {
  int pupilId = _pupil,
  int classId = _class,
  String? title,
  Map<int, LvsFieldValue> values = const {},
  DateTime? date,
  bool? isConfidential,
  bool force = false,
}) => lvs.editNote(
  pupilId: pupilId,
  classId: classId,
  note: note,
  title: title,
  values: values,
  date: date,
  isConfidential: isConfidential,
  force: force,
);

/// The params of the one edit [server] received.
Map<String, String> _editParams(_Lvs server) =>
    server.commands.singleWhere((c) => c.action == 'editPupilNotes').params;

/// The `variableData` of the one edit [server] received, decoded.
Map<String, Object?> _variableData(_Lvs server) =>
    (jsonDecode(_editParams(server)['variableData']!) as Map)
        .cast<String, Object?>();

/// The Unix time of [instant].
int _seconds(DateTime instant) => instant.millisecondsSinceEpoch ~/ 1000;

/// The IDs and texts of the fixtures and of the values sent: an error
/// message and a model's `toString()` hold none of them.
const _answerValues = [
  '9000',
  '9001',
  '9003',
  '9004',
  '9006',
  'Test',
  'test',
  'Peeters',
];

/// A text that quotes nothing of the answers or of the values sent.
Matcher get _quotesNothing =>
    allOf([for (final value in _answerValues) isNot(contains(value))]);

/// An [ArgumentError] of the argument [name] whose message and `toString()`
/// quote no value, and whose message holds [text] when given.
Matcher _argumentError(String name, [String? text]) => isA<ArgumentError>()
    .having((e) => e.name, 'name', name)
    .having((e) => '${e.message}', 'message', _quotesNothing)
    .having((e) => '${e.message}', 'message', contains(text ?? ''))
    .having((e) => '$e', 'toString()', _quotesNothing);

/// The requests of an edit that went out, with the one upload directory of
/// the template's attachment field.
const _editRequests = ['rights', 'template', 'directory', 'check', 'edit'];

/// A file [name] that says "test", in a temporary folder of its own (so two
/// files can have one name), deleted after the test (#263). Its path.
String _file(String name) {
  final dir = Directory.systemTemp.createTempSync('lvs_edit_note_');
  addTearDown(() => dir.deleteSync(recursive: true));
  return (File(p.join(dir.path, name))..writeAsStringSync('test')).path;
}

/// The attachment of the note's attachment field (category_edit.xml), and
/// the one [_withSecondFile] adds.
const _ownFile = 900801;
const _ownFileName = 'testverslag.pdf';
const _secondFile = 900802;
const _secondFileName = 'testbijlage.txt';

/// The note's attachment field (category_edit.xml) as the LVS holds it.
const _ownFiles =
    '{"$_ownFile":{"fileName":"$_ownFileName","fileMime":"application/pdf",'
    '"fileHash":""}}';

/// The second attachment, as the LVS holds it.
const _secondFiles =
    '{"$_secondFile":{"fileName":"$_secondFileName","fileMime":"text/plain",'
    '"fileHash":""}}';

/// [notes], a renderPupilNotes answer, with a second attachment in the
/// note's attachment field.
String _withSecondFile(String notes) {
  final both = notes.replaceFirst(
    _ownFiles,
    '${_ownFiles.substring(0, _ownFiles.length - 1)},'
    '${_secondFiles.substring(1)}',
  );
  expect(both, isNot(notes));
  return both;
}

/// The template with its field of a type the library does not know (900609)
/// made a second attachment field.
final _twoAttachmentFields = _template.replaceFirst(
  '<paramID>$_unknown</paramID>\n              <name>Testveld</name>\n'
      '              <type>9</type>',
  '<paramID>$_unknown</paramID>\n              <name>Testveld</name>\n'
      '              <type>6</type>',
);

/// The note with its field of a type the library does not know made a
/// second attachment field, which holds the second attachment.
final _twoAttachmentNotes = _notes.replaceFirst(
  '<paramID>$_unknown</paramID>\n'
      '                    <type>9</type>\n'
      '                    <val></val>\n'
      '                    <title><![CDATA[Testveld]]></title>\n'
      '                    <optionValue></optionValue>',
  '<paramID>$_unknown</paramID>\n'
      '                    <type>6</type>\n'
      '                    <val></val>\n'
      '                    <title><![CDATA[Testveld]]></title>\n'
      '                    <optionValue><![CDATA[$_secondFiles]]></optionValue>',
);

/// The template with its attachment field made mandatory.
final _mandatoryAttachment = _template.replaceFirst(
  '<randomDir>zzzzzzzzzzzzzzzzzzz900607</randomDir>\n'
      '              <tooltip></tooltip>\n'
      '              <mandatory>0</mandatory>',
  '<randomDir>zzzzzzzzzzzzzzzzzzz900607</randomDir>\n'
      '              <tooltip></tooltip>\n'
      '              <mandatory>1</mandatory>',
);

/// Whether the one edit [server] received is the edit of the allowlist of
/// writes.
bool _isAllowedEdit(_Lvs server) =>
    LvsWire.writeOf(
      'POST',
      '/',
      query: LvsWire.dispatcherQuery,
      form: {'command': server.editCommands.single},
    ) ==
    LvsWire.editNote;

void main() {
  forbidRealNetwork();

  group('editNote: the write', () {
    test('the rights, the template, an upload directory, the edit lock, '
        'then one editPupilNotes, by the allowlist of writes', () async {
      final (server, lvs, note) = await _serve();

      await _edit(lvs, note);

      expect(server.requests, _editRequests);
      expect(server.commands.first.params, {'catID': '$_category'});
      expect(server.lockForms, [
        {'itemID': '$_noteId'},
      ]);
      expect(
        LvsWire.writeOf(
          'POST',
          '/',
          query: LvsWire.dispatcherQuery,
          form: {'command': server.editCommands.single},
        ),
        same(LvsWire.editNote),
      );
    });

    test("the web client's params, in its order: the note's ID, one pupil, "
        'no assignees, bulkEdit 0, the short answer', () async {
      final (server, lvs, note) = await _serve();

      await _edit(lvs, note);

      final params = _editParams(server);
      expect(params.keys, [
        'groupID',
        'fixedData',
        'variableData',
        'itemID',
        'userID',
        'catID',
        'private',
        'filesToDelete',
        'createDate',
        'toolbarSide',
        'bulkEdit',
        'bulkPupils',
        'gotoAfterItemSave',
        'refreshPupilNotes',
        'filesToCopy',
        'referenceId',
      ]);
      expect(params['groupID'], '$_class');
      expect(params['itemID'], '$_noteId');
      expect(params['userID'], '$_pupil');
      expect(params['catID'], '$_category');
      expect(params['filesToDelete'], '{}');
      expect(params['toolbarSide'], 'left');
      expect(params['bulkEdit'], '0');
      expect(params['bulkPupils'], '[]');
      expect(params['gotoAfterItemSave'], 'catitems');
      expect(params['refreshPupilNotes'], '0');
      expect(params['filesToCopy'], '{}');
      expect(params['referenceId'], 'undefined');
    });

    test("nothing changed: every field as the note holds it, in the "
        "template's order; its title, date and confidentiality", () async {
      final (server, lvs, note) = await _serve();

      await _edit(lvs, note);

      final params = _editParams(server);
      expect(jsonDecode(params['fixedData']!), {
        'title': 'Testnotitie over de les.',
        'assignees': <Object>[],
      });
      expect(params['createDate'], '$_noteDate');
      expect(params['private'], '1');
      final data = _variableData(server);
      // No heading, and no field of a type the library does not know (it
      // holds nothing); the attachment field gets a new upload directory.
      expect(data, {
        // As read: the spaces around a text kept.
        '$_text': ' Testtekst over het gedrag. ',
        '$_richText': '<p>Testverslag met <b>nadruk</b>.</p>',
        '$_radio': '900612',
        // Read as "<id>,<id>", sent as the web client sends check boxes.
        '$_checkbox': '900613/900614/',
        '$_select': '900615',
        '$_attachment': _directory(1),
        // The moment as read, not the start of its day.
        '$_date': '$_dateField',
      });
      expect(data.keys.toList(), [
        '$_text',
        '$_richText',
        '$_radio',
        '$_checkbox',
        '$_select',
        '$_attachment',
        '$_date',
      ]);
      expect(data.containsKey('$_heading'), isFalse);
      expect(data.containsKey('$_unknown'), isFalse);
    });

    test('the changes merged in: a new title, values, an exact date and '
        'time, not confidential; the other fields as read', () async {
      final (server, lvs, note) = await _serve();
      final date = DateTime.utc(2030, 10, 2, 9, 30, 15);

      await _edit(
        lvs,
        note,
        title: '  Nieuwe testtitel  ',
        values: {
          _radio: LvsFieldValue.option(900611),
          _checkbox: LvsFieldValue.options([900614]),
          _date: LvsFieldValue.date(DateTime(2030, 10, 3)),
        },
        date: date,
        isConfidential: false,
      );

      final params = _editParams(server);
      expect(jsonDecode(params['fixedData']!), {
        'title': 'Nieuwe testtitel',
        'assignees': <Object>[],
      });
      // Exact: the moment given, not noon of its day as for a new note.
      expect(params['createDate'], '${_seconds(date)}');
      expect(params['private'], '0');
      final data = _variableData(server);
      expect(data['$_radio'], '900611');
      expect(data['$_checkbox'], '900614/');
      // A date field as for a new note: the start of its day in Belgian
      // time (summer time, UTC+2).
      expect(data['$_date'], '${_seconds(DateTime.utc(2030, 10, 2, 22))}');
      expect(data['$_text'], ' Testtekst over het gedrag. ');
      expect(data['$_richText'], '<p>Testverslag met <b>nadruk</b>.</p>');
      expect(data['$_select'], '900615');
      expect(data['$_attachment'], _directory(1));
    });

    test('a date in any time zone: its moment', () async {
      final (server, lvs, note) = await _serve();
      final date = DateTime(2030, 10, 2, 9, 30);

      await _edit(lvs, note, date: date);

      expect(_editParams(server)['createDate'], '${_seconds(date)}');
    });

    test('a field emptied: a text and check boxes sent empty', () async {
      final (server, lvs, note) = await _serve();

      await _edit(
        lvs,
        note,
        values: {
          _text: LvsFieldValue.text(''),
          _checkbox: LvsFieldValue.options(const []),
        },
      );

      final data = _variableData(server);
      expect(data['$_text'], '');
      expect(data['$_checkbox'], '');
    });

    test(
      'a field the note holds nothing in is left out: it stays empty',
      () async {
        final (server, lvs, _) = await _serve();
        final empty = _notes
            .replaceFirst(
              '<val><![CDATA[ Testtekst over het gedrag. ]]></val>',
              '<val></val>',
            )
            .replaceFirst('<val>900612</val>', '<val></val>')
            .replaceFirst('<val>900613,900614</val>', '<val></val>')
            .replaceFirst('<val>$_dateField</val>', '<val></val>');
        final note = await _read(server, lvs, empty);

        await _edit(lvs, note);

        expect(_variableData(server).keys, [
          '$_richText',
          '$_select',
          '$_attachment',
        ]);
      },
    );

    test('every attachment field gets a new upload directory of its own, '
        'never an empty value', () async {
      // The field of a type the library does not know made a second
      // attachment field.
      final template = _template.replaceFirst(
        '<paramID>$_unknown</paramID>\n              <name>Testveld</name>\n'
            '              <type>9</type>',
        '<paramID>$_unknown</paramID>\n              <name>Testveld</name>\n'
            '              <type>6</type>',
      );
      expect(template, isNot(_template));
      final (server, lvs, _) = await _serve({'template': _xml(template)});
      final note = await _read(
        server,
        lvs,
        _notes.replaceFirst(
          '<paramID>$_unknown</paramID>\n                    <type>9</type>',
          '<paramID>$_unknown</paramID>\n                    <type>6</type>',
        ),
      );

      await _edit(lvs, note);

      expect(server.requests, [
        'rights',
        'template',
        'directory',
        'directory',
        'check',
        'edit',
      ]);
      final data = _variableData(server);
      expect(data['$_attachment'], _directory(1));
      expect(data['$_unknown'], _directory(2));
    });

    test('returns the new ID the short answer gives the note, with the '
        'pupil, the class and its category', () async {
      final (_, lvs, note) = await _serve();

      final ref = await _edit(lvs, note);

      expect(
        ref,
        const LvsNoteRef(
          noteId: _newId,
          pupilId: _pupil,
          classId: _class,
          categoryId: _category,
        ),
      );
    });

    test('an edit that Smartschool refuses the session for is not sent '
        'again: no login, no second edit', () async {
      final (server, lvs, note) = await _serve({
        'edit': () => _answer('', status: 401),
      });

      await expectLater(
        _edit(lvs, note),
        throwsA(isA<SmartschoolSessionExpiredError>()),
      );

      expect(server.requests, _editRequests);
    });
  });

  group('editNote: the edit lock', () {
    test('nobody else edits the note: the check, then the edit; no '
        'take-over', () async {
      final (server, lvs, note) = await _serve();

      await _edit(lvs, note);

      expect(server.requests, _editRequests);
      expect(server.requests, isNot(contains('force')));
    });

    test('someone else edits it: a SmartschoolLvsNoteLockedError, without '
        "the dialog's texts; the edit is not sent", () async {
      final (server, lvs, note) = await _serve({'check': _json(_locked)});

      await expectLater(
        _edit(lvs, note),
        throwsA(
          isA<SmartschoolLvsNoteLockedError>()
              .having((e) => e.noteId, 'noteId', _noteId)
              .having((e) => e.message, 'message', contains('force: true'))
              .having((e) => e.message, 'message', _quotesNothing)
              .having((e) => '$e', 'toString()', _quotesNothing),
        ),
      );

      expect(server.requests, ['rights', 'template', 'directory', 'check']);
    });

    test('someone else edits it, with force: the lock taken over, then the '
        'edit', () async {
      final (server, lvs, note) = await _serve({'check': _json(_locked)});

      final ref = await _edit(lvs, note, force: true);

      expect(ref.noteId, _newId);
      expect(server.requests, [
        'rights',
        'template',
        'directory',
        'check',
        'force',
        'edit',
      ]);
      expect(server.lockForms, [
        {'itemID': '$_noteId'},
        {'itemID': '$_noteId'},
      ]);
    });

    test('force with nobody else editing: no take-over', () async {
      final (server, lvs, note) = await _serve();

      await _edit(lvs, note, force: true);

      expect(server.requests, _editRequests);
    });

    test('an answer to the check without editorExists, or not JSON: a '
        'SmartschoolLvsError; the edit is not sent', () async {
      for (final answer in ['{}', '{"editorExists":"ja"}', '[]', '<html/>']) {
        final (server, lvs, note) = await _serve({'check': _json(answer)});

        await expectLater(
          _edit(lvs, note),
          throwsA(
            isA<SmartschoolLvsError>().having(
              (e) => e.message,
              'message',
              _quotesNothing,
            ),
          ),
          reason: answer,
        );
        expect(server.requests.last, 'check', reason: answer);
      }
    });

    test('editorExists as a text or a bool is read too', () async {
      for (final (answer, locked) in [
        ('{"editorExists":"0"}', false),
        ('{"editorExists":"1"}', true),
        ('{"editorExists":false}', false),
        ('{"editorExists":true}', true),
      ]) {
        final (server, lvs, note) = await _serve({'check': _json(answer)});

        await _edit(lvs, note, force: true);

        expect(server.requests.contains('force'), locked, reason: answer);
      }
    });

    test('a refused check or take-over: a SmartschoolLvsAccessDeniedError; '
        'the edit is not sent', () async {
      ResponseBody refusal() => _answer('', status: 403);
      for (final answers in [
        {'check': refusal},
        {'check': _json(_locked), 'force': refusal},
      ]) {
        final (server, lvs, note) = await _serve(answers);

        await expectLater(
          _edit(lvs, note, force: true),
          throwsA(isA<SmartschoolLvsAccessDeniedError>()),
        );
        expect(server.requests, isNot(contains('edit')));
      }
    });
  });

  group('editNote: the checks, before the edit is sent', () {
    test("the note's rights do not let the account edit it: a "
        'SmartschoolLvsNoWriteRightError, before any request', () async {
      for (final rights in [
        '{"edit":0,"del":1}',
        '{"edit":-1}',
        '{"del":1}',
        'not json',
      ]) {
        final (server, lvs, _) = await _serve();
        final note = await _read(
          server,
          lvs,
          _notes.replaceFirst(
            RegExp(r'<rights>.*?</rights>'),
            '<rights><![CDATA[$rights]]></rights>',
          ),
        );
        expect(note.canEdit, isFalse, reason: rights);

        await expectLater(
          _edit(lvs, note),
          throwsA(
            isA<SmartschoolLvsNoWriteRightError>()
                .having((e) => e.categoryId, 'categoryId', _category)
                .having((e) => e.classId, 'classId', _class)
                .having((e) => e.message, 'message', contains('edit right'))
                .having((e) => e.message, 'message', _quotesNothing),
          ),
          reason: rights,
        );
        expect(server.requests, isEmpty, reason: rights);
      }
    });

    test('a blank title, a note without a title and none given, an ID that '
        'is not positive, a date before 1970: an ArgumentError, before any '
        'request', () async {
      final (server, lvs, note) = await _serve();
      final untitled = await _read(
        server,
        lvs,
        _notes.replaceFirst('Testnotitie over de les.', ' '),
      );

      await expectLater(
        _edit(lvs, note, title: '  '),
        throwsA(_argumentError('title', 'blank')),
      );
      await expectLater(
        _edit(lvs, untitled),
        throwsA(_argumentError('title', 'give a title')),
      );
      // A title given for it is fine (see the next tests); these are not.
      await expectLater(
        _edit(lvs, note, pupilId: 0),
        throwsA(isA<ArgumentError>()),
      );
      await expectLater(
        _edit(lvs, note, classId: -1),
        throwsA(isA<ArgumentError>()),
      );
      await expectLater(
        _edit(lvs, note, date: DateTime.utc(1969, 12, 31)),
        throwsA(_argumentError('date')),
      );

      expect(server.requests, isEmpty);
    });

    test('a note without a title, given one: edited', () async {
      final (server, lvs, _) = await _serve();
      final untitled = await _read(
        server,
        lvs,
        _notes.replaceFirst('Testnotitie over de les.', ''),
      );

      await _edit(lvs, untitled, title: 'Testtitel');

      expect(
        (jsonDecode(_editParams(server)['fixedData']!) as Map)['title'],
        'Testtitel',
      );
    });

    test(
      'a category the account may not write in for the class, or one the '
      'LVS does not list: refused after the rights, before the template',
      () async {
        for (final (classId, categories, error) in [
          // categories.json: 900411 lets write for 900101 and 900102 only.
          (900103, _categories, isA<SmartschoolLvsNoWriteRightError>()),
          (
            _class,
            _categories.replaceAll('900411', '900499'),
            isA<SmartschoolLvsCategoryNotFoundError>().having(
              (e) => e.categoryId,
              'categoryId',
              _category,
            ),
          ),
        ]) {
          final (server, lvs, note) = await _serve({
            'rights': _json(categories),
          });

          await expectLater(
            _edit(lvs, note, classId: classId),
            throwsA(
              allOf(
                error,
                isA<SmartschoolLvsError>().having(
                  (e) => e.message,
                  'message',
                  _quotesNothing,
                ),
              ),
            ),
          );
          expect(server.requests, ['rights']);
        }
      },
    );

    test('a value that does not fit the template: an ArgumentError that '
        'names the field by its place; nothing written', () async {
      final cases = <(String, Map<int, LvsFieldValue>, String)>[
        (
          'an unknown param ID',
          {900699: LvsFieldValue.text('Testtekst.')},
          'not a field',
        ),
        (
          'a value of another type',
          {_radio: LvsFieldValue.text('Testtekst.')},
          'template.fields[3] (type radio) does not take',
        ),
        (
          'an option of another field',
          {_radio: LvsFieldValue.option(900613)},
          'not one of its options',
        ),
        (
          'a heading',
          {_heading: LvsFieldValue.text('Testtekst.')},
          'template.fields[0] (type heading) is a heading',
        ),
        (
          'a text for an attachment field',
          {_attachment: LvsFieldValue.text('Testbijlage.pdf')},
          'template.fields[6] (type attachment) does not take an '
              'LvsFieldValue.text',
        ),
        (
          'attachments for a text (#263)',
          {_text: LvsFieldValue.attachments()},
          'template.fields[1] (type text) does not take an '
              'LvsFieldValue.attachments',
        ),
        (
          'a blank mandatory rich text',
          {_richText: LvsFieldValue.richText('<p> </p>')},
          'template.fields[2] (type richText) is mandatory',
        ),
      ];
      for (final (why, values, text) in cases) {
        final (server, lvs, note) = await _serve();

        await expectLater(
          _edit(lvs, note, values: values),
          throwsA(_argumentError('values', text)),
          reason: why,
        );
        expect(server.requests, ['rights', 'template'], reason: why);
      }
    });

    test('a note that cannot be sent back as read: a mandatory field it '
        'holds nothing in, a value of a type the library does not know, a '
        'field of another type than its template', () async {
      final cases = <(String, String, String, String)>[
        (
          'a mandatory rich text it holds nothing in',
          _notes.replaceFirst(
            '<val><![CDATA[<p>Testverslag met <b>nadruk</b>.</p>]]></val>',
            '<val></val>',
          ),
          'values',
          'template.fields[2] (type richText) is mandatory and the note holds',
        ),
        (
          'a mandatory select it holds nothing in',
          _notes.replaceFirst('<val>900615</val>', '<val></val>'),
          'values',
          'template.fields[5] (type select) is mandatory',
        ),
        (
          'a value of an unknown type',
          _notes.replaceFirst(
            '<type>9</type>\n                    <val></val>',
            '<type>9</type>\n                    <val>Testwaarde</val>',
          ),
          'note',
          'template.fields[8] (type unknown) holds a value',
        ),
        (
          'a field of another type than its template',
          _notes.replaceFirst(
            '<type>3</type>\n                    <val>900612</val>',
            '<type>5</type>\n                    <val>900612</val>',
          ),
          'note',
          'template.fields[3] (type radio): the note holds it as another type',
        ),
      ];
      for (final (why, answer, name, text) in cases) {
        expect(answer, isNot(_notes), reason: why);
        final (server, lvs, _) = await _serve();
        final note = await _read(server, lvs, answer);

        await expectLater(
          _edit(lvs, note),
          throwsA(_argumentError(name, text)),
          reason: why,
        );
        expect(server.requests, ['rights', 'template'], reason: why);
      }
    });

    test('a mandatory field the note holds nothing in, given a value: '
        'edited', () async {
      final (server, lvs, _) = await _serve();
      final note = await _read(
        server,
        lvs,
        _notes.replaceFirst('<val>900615</val>', '<val></val>'),
      );

      await _edit(lvs, note, values: {_select: LvsFieldValue.option(900615)});

      expect(_variableData(server)['$_select'], '900615');
    });

    test('a mandatory attachment field: kept when the note has attachments '
        'there, refused when it has none', () async {
      final template = _template.replaceFirst(
        '<type>6</type>\n              <default></default>\n'
            '              <randomDir>zzzzzzzzzzzzzzzzzzz900607</randomDir>\n'
            '              <tooltip></tooltip>\n'
            '              <mandatory>0</mandatory>',
        '<type>6</type>\n              <default></default>\n'
            '              <randomDir>zzzzzzzzzzzzzzzzzzz900607</randomDir>\n'
            '              <tooltip></tooltip>\n'
            '              <mandatory>1</mandatory>',
      );
      expect(template, isNot(_template));
      final (server, lvs, note) = await _serve({'template': _xml(template)});

      await _edit(lvs, note);
      expect(_variableData(server)['$_attachment'], _directory(1));

      final bare = await _read(
        server,
        lvs,
        _notes.replaceFirst(
          RegExp(r'<optionValue><!\[CDATA\[\{"900801".*?\]\]></optionValue>'),
          '<optionValue></optionValue>',
        ),
      );
      expect(bare.fields[6].attachments, isEmpty);
      await expectLater(
        _edit(lvs, bare),
        throwsA(
          _argumentError(
            'values',
            'template.fields[6] (type attachment) is mandatory',
          ),
        ),
      );
      expect(server.requests, ['rights', 'template']);
    });

    test('no upload directory: a SmartschoolAttachmentUploadError, before the '
        'lock and the edit', () async {
      final (server, lvs, note) = await _serve({
        'directory': () => _answer('{}', contentType: 'application/json'),
      });

      await expectLater(
        _edit(lvs, note),
        throwsA(isA<SmartschoolAttachmentUploadError>()),
      );

      expect(server.requests, ['rights', 'template', 'directory']);
    });
  });

  group('editNote: attachments (#263)', () {
    test('left out, or all kept: a new, empty upload directory, nothing '
        'uploaded and nothing in filesToDelete: the note keeps its '
        'attachments', () async {
      for (final values in <Map<int, LvsFieldValue>>[
        const {},
        {
          _attachment: LvsFieldValue.attachments(keep: [_ownFile]),
        },
      ]) {
        final (server, lvs, note) = await _serve();

        await _edit(lvs, note, values: values);

        expect(server.requests, _editRequests);
        expect(server.uploaded, isEmpty);
        expect(_variableData(server)['$_attachment'], _directory(1));
        final params = _editParams(server);
        expect(params['filesToDelete'], '{}');
        expect(params['filesToCopy'], '{}');
      }
    });

    test("a file added, the attachment kept: uploaded into the field's new "
        'directory before the lock, nothing deleted; by the allowlist of '
        'writes', () async {
      final (server, lvs, note) = await _serve();

      await _edit(
        lvs,
        note,
        values: {
          _attachment: LvsFieldValue.attachments(
            keep: [_ownFile],
            add: [_file('bijlage.txt')],
          ),
        },
      );

      expect(server.requests, [
        'rights',
        'template',
        'directory',
        'upload',
        'check',
        'edit',
      ]);
      expect(server.uploaded, [
        (directory: _directory(1), name: 'bijlage.txt'),
      ]);
      expect(_variableData(server)['$_attachment'], _directory(1));
      expect(_editParams(server)['filesToDelete'], '{}');
      expect(_isAllowedEdit(server), isTrue);
    });

    test('an attachment removed: in filesToDelete by its ID, with its name as '
        'the note holds it; the one kept is not; by the allowlist of '
        'writes', () async {
      final (server, lvs, _) = await _serve();
      final note = await _read(server, lvs, _withSecondFile(_notes));
      expect(note.fields[6].attachments.map((a) => a.id), [
        _ownFile,
        _secondFile,
      ]);

      await _edit(
        lvs,
        note,
        values: {
          _attachment: LvsFieldValue.attachments(keep: [_secondFile]),
        },
      );

      expect(server.uploaded, isEmpty);
      expect(_variableData(server)['$_attachment'], _directory(1));
      final params = _editParams(server);
      expect(jsonDecode(params['filesToDelete']!), {'$_ownFile': _ownFileName});
      expect(params['filesToCopy'], '{}');
      expect(_isAllowedEdit(server), isTrue);
    });

    test('all removed, or replaced by files: every attachment of the field in '
        'filesToDelete, the new files uploaded', () async {
      for (final (value, uploaded) in <(LvsFieldValue, List<String>)>[
        (LvsFieldValue.attachments(), const []),
        (LvsFieldValue.files(const []), const []),
        (LvsFieldValue.files([_file('bijlage.txt')]), const ['bijlage.txt']),
      ]) {
        final (server, lvs, _) = await _serve();
        final note = await _read(server, lvs, _withSecondFile(_notes));

        await _edit(lvs, note, values: {_attachment: value});

        expect(server.uploaded.map((u) => u.name), uploaded);
        expect(_variableData(server)['$_attachment'], _directory(1));
        expect(jsonDecode(_editParams(server)['filesToDelete']!), {
          '$_ownFile': _ownFileName,
          '$_secondFile': _secondFileName,
        });
      }
    });

    test('two attachment fields: each its own directory and files, and the '
        'removals of both in one filesToDelete', () async {
      expect(_twoAttachmentFields, isNot(_template));
      expect(_twoAttachmentNotes, isNot(_notes));
      final (server, lvs, _) = await _serve({
        'template': _xml(_twoAttachmentFields),
      });
      final note = await _read(server, lvs, _twoAttachmentNotes);

      await _edit(
        lvs,
        note,
        values: {
          _attachment: LvsFieldValue.files([_file('verslag.pdf')]),
          _unknown: LvsFieldValue.attachments(),
        },
      );

      expect(server.requests, [
        'rights',
        'template',
        'directory',
        'upload',
        'directory',
        'check',
        'edit',
      ]);
      expect(server.uploaded, [
        (directory: _directory(1), name: 'verslag.pdf'),
      ]);
      final data = _variableData(server);
      expect(data['$_attachment'], _directory(1));
      expect(data['$_unknown'], _directory(2));
      expect(jsonDecode(_editParams(server)['filesToDelete']!), {
        '$_ownFile': _ownFileName,
        '$_secondFile': _secondFileName,
      });
    });

    test("an attachment to keep that is not the note's in that field, a file "
        'name Smartschool does not allow, two files of one name: an '
        'ArgumentError, before any upload', () async {
      final file = _file('bijlage.txt');
      const where = 'template.fields[6] (type attachment)';
      const notOwn =
          "values holds an attachment to keep for $where that is not one of "
          "the note's attachments there";
      final cases = <(String, String, String, Map<int, LvsFieldValue>, String)>[
        (
          "another field's attachment",
          _twoAttachmentFields,
          _twoAttachmentNotes,
          {
            _attachment: LvsFieldValue.attachments(keep: [_secondFile]),
          },
          notOwn,
        ),
        (
          'an ID the note has no attachment of',
          _template,
          _notes,
          {
            _attachment: LvsFieldValue.attachments(keep: [900899]),
          },
          notOwn,
        ),
        (
          'a name that starts with a dot',
          _template,
          _notes,
          {
            _attachment: LvsFieldValue.attachments(
              keep: [_ownFile],
              add: [p.join(p.dirname(file), '.bijlage.txt')],
            ),
          },
          'File 0 of the value for $where has a name Smartschool does not '
              'allow',
        ),
        (
          'a path that names no file',
          _template,
          _notes,
          {
            _attachment: LvsFieldValue.files([
              file,
              p.join(p.dirname(file), 'verslag.pdf'),
            ]),
          },
          'File 1 of the value for $where names no file',
        ),
        (
          'two files of one name',
          _template,
          _notes,
          {
            _attachment: LvsFieldValue.files([file, _file('bijlage.txt')]),
          },
          'File 1 of the value for $where has the name of an earlier file',
        ),
      ];
      for (final (why, template, notes, values, text) in cases) {
        final (server, lvs, _) = await _serve({'template': _xml(template)});
        final note = await _read(server, lvs, notes);

        await expectLater(
          _edit(lvs, note, values: values),
          throwsA(_argumentError('values', text)),
          reason: why,
        );
        expect(server.requests, ['rights', 'template'], reason: why);
        expect(server.uploaded, isEmpty, reason: why);
      }
    });

    test('a mandatory attachment field: all removed with none added is '
        'refused; one kept, or one added, is edited', () async {
      expect(_mandatoryAttachment, isNot(_template));
      final (server, lvs, note) = await _serve({
        'template': _xml(_mandatoryAttachment),
      });

      await expectLater(
        _edit(lvs, note, values: {_attachment: LvsFieldValue.attachments()}),
        throwsA(
          _argumentError(
            'values',
            'template.fields[6] (type attachment) is mandatory and its value '
                'holds no file',
          ),
        ),
      );
      expect(server.requests, ['rights', 'template']);

      for (final value in [
        LvsFieldValue.attachments(keep: [_ownFile]),
        LvsFieldValue.files([_file('bijlage.txt')]),
      ]) {
        final (other, lvs2, note2) = await _serve({
          'template': _xml(_mandatoryAttachment),
        });
        await _edit(lvs2, note2, values: {_attachment: value});
        expect(other.requests.last, 'edit');
      }
    });

    test('an upload Smartschool does not take stops the edit: a '
        'SmartschoolAttachmentUploadError that names the file by its place, '
        'before the lock and the edit', () async {
      final (server, lvs, note) = await _serve({
        'upload': () =>
            _answer('false', contentType: 'text/plain; charset=UTF-8'),
      });

      await expectLater(
        _edit(
          lvs,
          note,
          values: {
            _attachment: LvsFieldValue.attachments(
              keep: [_ownFile],
              add: [_file('bijlage.txt')],
            ),
          },
        ),
        throwsA(
          isA<SmartschoolAttachmentUploadError>()
              .having(
                (e) => e.message,
                'message',
                allOf(
                  contains(
                    'did not take file 0 of the value for '
                    'template.fields[6] (type attachment)',
                  ),
                  contains('the note was not edited'),
                  _quotesNothing,
                  isNot(contains('bijlage')),
                ),
              )
              .having((e) => e.fileName, 'fileName', 'bijlage.txt'),
        ),
      );

      expect(server.requests, ['rights', 'template', 'directory', 'upload']);
    });
  });

  group('editNote: the answer', () {
    test(
      'without the note of the pupil in its category, or unconfirmed: a '
      'SmartschoolLvsError that says the note may have been written',
      () async {
        for (final answer in <String Function(Map<String, String>)>[
          // The note is not listed (a note dated outside the LVS's period),
          // or under another title.
          (p) => _notes.replaceFirst(
            '<hasData>1</hasData>',
            '<hasData>0</hasData>',
          ),
          (p) => _edited(p).replaceFirst(
            RegExp(r'<title><!\[CDATA\[.*?\]\]></title>'),
            '<title><![CDATA[Andere testtitel]]></title>',
          ),
          // Two notes with the title and the date sent, neither the old ID.
          (p) => _withNote(_edited(p), id: 900323),
        ]) {
          final (server, lvs, note) = await _serve();
          server.editAnswer = answer;

          await expectLater(
            _edit(lvs, note),
            throwsA(
              isA<SmartschoolLvsError>()
                  .having(
                    (e) => e.message,
                    'message',
                    contains('may have been written'),
                  )
                  .having((e) => e.message, 'message', _quotesNothing),
            ),
          );
          expect(server.requests, _editRequests);
        }
      },
    );

    test('the edited note among the notes of its category: by the title '
        'sent; of several with that title, by the date sent', () async {
      for (final (why, answer)
          in <(String, String Function(Map<String, String>))>[
            (
              'another note beside it, of another title',
              (p) => _withNote(
                _edited(p),
                id: 900331,
                title: 'Testnotitie van een collega.',
              ),
            ),
            (
              'another note of the same title, of another date',
              (p) => _withNote(_edited(p), id: 900331, date: _noteDate + 60),
            ),
          ]) {
        final (server, lvs, note) = await _serve();
        server.editAnswer = answer;

        final ref = await _edit(
          lvs,
          note,
          title: 'Testtitel',
          date: DateTime.utc(2030, 10, 2, 9, 30),
        );

        expect(ref.noteId, _newId, reason: why);
      }
    });

    test('a title the LVS sends escaped is found as plain text', () async {
      final (server, lvs, note) = await _serve();
      server.editAnswer = (p) =>
          _edited(p).replaceFirst('Testtitel & meer', 'Testtitel &amp; meer');

      final ref = await _edit(lvs, note, title: 'Testtitel & meer');

      expect(ref.noteId, _newId);
    });

    test("the short answer of a save, or the notes of another category or "
        "pupil: a SmartschoolLvsError, the request named", () async {
      for (final answer in [
        _fixture('notewrites/saved.xml'),
        _notes.replaceAll('900411', '900499'),
        _notes.replaceFirst(
          '<pupilID>900001</pupilID>',
          '<pupilID>900002</pupilID>',
        ),
      ]) {
        final (_, lvs, note) = await _serve({'edit': _xml(answer)});

        await expectLater(
          _edit(lvs, note),
          throwsA(
            isA<SmartschoolLvsError>()
                .having((e) => e.message, 'message', contains('edit'))
                .having((e) => e.message, 'message', _quotesNothing),
          ),
        );
      }
    });

    test('a redirect to the start page: the LVS refused the edit', () async {
      final (_, lvs, note) = await _serve({
        'edit': () => ResponseBody.fromString(
          '',
          302,
          headers: {
            'location': ['/?module=Homepage'],
          },
        ),
      });

      await expectLater(
        _edit(lvs, note),
        throwsA(isA<SmartschoolLvsAccessDeniedError>()),
      );
    });
  });

  test('the error of the lock prints no value', () {
    const error = SmartschoolLvsNoteLockedError(
      'Someone else edits the note.',
      noteId: _noteId,
    );

    expect('$error', isNot(contains('$_noteId')));
  });
}
