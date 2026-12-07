// Tests for issue #260: a new note in a pupil's file, written as the
// logged-in teacher through LvsService.addNote: the checks before anything
// is sent (the title, the write right of #259, the values against the
// category's template), the one write the web client sends
// (lvs_pupils/savePupilNotes, with a value of every type), and its short
// answer (showStartPage), from which the note's ID is read. And its files
// (#263): the checks of the files before any upload, a new upload directory
// per attachment field with files, each file uploaded into it, the
// directory as the field's value, and an upload that fails stopping the
// write.
//
// The answers are the hand-written fixtures of test/fixtures/lvs/
// (doc/lvs-privacy.md: never trimmed from a live answer): templates/
// template.xml (a field of every type), categories/categories.json (the
// write rights) and notewrites/saved.xml (the answer to a save), in the
// shapes the research of #259 and #260 wrote down (seen live, 2026-12-04).
// Smaller variants (another category, a field made mandatory, an answer
// without the pupil) are made from them below.
//
// The fake Smartschool fails the test on any request that is not one of
// the two reads of #259, the upload step of #263 (a new upload directory,
// answered as #128 saw it, and the upload of a file, answered `true`) or the
// save of a note: a login above all.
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
  Map<String, List<String>> headers = const {},
}) => ResponseBody.fromString(
  body,
  status,
  headers: {
    Headers.contentTypeHeader: [contentType],
    ...headers,
  },
);

/// The answer of the dispatcher of [body], XML.
ResponseBody Function() _xml(String body) =>
    () => _answer(body);

/// The pupil, its class and a category the account may write in for that
/// class (categories.json: 900411, write 1, classes 900101 and 900102).
const _pupil = 900001;
const _class = 900101;
const _category = 900411;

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

/// The template of every type (templates/template.xml).
final _template = _fixture('templates/template.xml');

/// The template without mandatory fields.
final _optionalTemplate = _template.replaceAll(
  '<mandatory>1</mandatory>',
  '<mandatory>0</mandatory>',
);

/// The categories with their write rights (categories/categories.json).
final _categories = _fixture('categories/categories.json');

/// The answer to the save of a new note for the pupil (notewrites/
/// saved.xml: note 900321), in category [category].
String _saved({int category = _category}) => _fixture(
  'notewrites/saved.xml',
).replaceAll('<catID>900401</catID>', '<catID>$category</catID>');

/// The values of the two mandatory fields of the template.
final _mandatory = {
  _richText: LvsFieldValue.richText('<p>Testverslag.</p>'),
  _select: LvsFieldValue.option(900615),
};

/// A command the fake Smartschool received from the XML dispatcher.
typedef _Command = ({
  String subsystem,
  String action,
  Map<String, String> params,
});

/// The upload directory Smartschool hands out the [n]th time: 30 hex
/// characters.
String _directory(int n) => '${'0' * 24}9009${n.toString().padLeft(2, '0')}';

/// A file the fake Smartschool took through its upload step (#263): the
/// upload directory and the file's name.
typedef _Uploaded = ({String directory, String name});

/// A Smartschool whose LVS answers the two reads of #259 and the save of a
/// note with [answers], by request: `rights` (getCategories), `template`
/// (getCatParams) and `save` (savePupilNotes); and, for the files of #263,
/// `directory` (a new upload directory: `_directory(n)` unless [answers]
/// gives one) and `upload` (the upload of a file: `true` unless [answers]
/// gives one). Any other request fails the test.
class _Lvs implements HttpClientAdapter {
  _Lvs(this.answers);

  final Map<String, ResponseBody Function()> answers;

  /// Every request that reached it, by its name (`rights`, `template`,
  /// `directory`, `upload`, `save`).
  final requests = <String>[];

  /// The dispatcher commands among them.
  final commands = <_Command>[];

  /// The `command` form field of each save, as it was sent.
  final saveCommands = <String>[];

  /// The files uploaded, in their order (#263).
  final uploaded = <_Uploaded>[];

  /// How many upload directories it handed out.
  var directories = 0;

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
    String? request;
    if (isPost &&
        query.length == 2 &&
        query['module'] == 'LVS' &&
        query['file'] == 'dispatcher') {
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
        ('lvs_cats', 'getCatParams') => 'template',
        ('lvs_pupils', 'savePupilNotes') => 'save',
        _ => null,
      };
      if (request == 'save') saveCommands.add(form['command']!);
    } else if (isPost &&
        query.length == 3 &&
        query['module'] == 'LVS' &&
        query['file'] == 'jqDispatcher_settings' &&
        query['function'] == 'getCategories') {
      request = 'rights';
    } else if (options.method == 'GET' &&
        uri.path == '/upload/api/v1/get-upload-directory') {
      request = 'directory';
    } else if (options.method == 'POST' &&
        uri.path == '/Upload/Upload/Index' &&
        data is FormData) {
      request = 'upload';
      final file = data.files.single;
      uploaded.add((
        directory: data.fields.singleWhere((f) => f.key == 'uploadDir').value,
        name: file.value.filename!,
      ));
    }
    if (request == null) {
      fail('Not a request of #259, #260 or #263: ${options.method} $uri');
    }
    requests.add(request);
    if (!answers.containsKey(request)) {
      if (request == 'directory') {
        return _answer(
          jsonEncode({'uploadDir': _directory(++directories)}),
          contentType: 'application/json',
        );
      }
      if (request == 'upload') {
        return _answer('true', contentType: 'text/plain; charset=UTF-8');
      }
    }
    final answer = answers[request];
    if (answer == null) fail('The test gave no answer to the $request');
    return answer();
  }

  @override
  void close({bool force = false}) {}
}

/// A fake LVS with [answers] over the default ones (the rights, the
/// template of every type, the answer to a save of note 900321).
Future<(_Lvs, LvsService)> _serve([
  Map<String, ResponseBody Function()> answers = const {},
]) async {
  final server = _Lvs({
    'rights': () =>
        _answer(_categories, contentType: 'text/html; charset=UTF-8'),
    'template': _xml(_template),
    'save': _xml(_saved()),
    ...answers,
  });
  final client = await SmartschoolClient.create(
    _Credentials(),
    cacheDir: tempCacheDir(),
  );
  addTearDown(client.dispose);
  client.dio.httpClientAdapter = server;
  return (server, LvsService(client));
}

/// Adds a note for the pupil in its class and [categoryId], titled [title],
/// with [values] (the mandatory ones when not given).
Future<LvsNoteRef> _add(
  LvsService lvs, {
  int pupilId = _pupil,
  int classId = _class,
  int categoryId = _category,
  String title = 'Testnotitie',
  Map<int, LvsFieldValue>? values,
  DateTime? day,
  bool isConfidential = false,
}) => lvs.addNote(
  pupilId: pupilId,
  classId: classId,
  categoryId: categoryId,
  title: title,
  values: values ?? _mandatory,
  day: day,
  isConfidential: isConfidential,
);

/// The params of the one save [server] received.
Map<String, String> _saveParams(_Lvs server) =>
    server.commands.singleWhere((c) => c.action == 'savePupilNotes').params;

/// The `variableData` of the one save [server] received, decoded.
Map<String, Object?> _variableData(_Lvs server) =>
    (jsonDecode(_saveParams(server)['variableData']!) as Map)
        .cast<String, Object?>();

/// The Unix time of [utc].
int _seconds(DateTime utc) => utc.millisecondsSinceEpoch ~/ 1000;

/// The IDs and texts of the fixtures and of the values sent: an error
/// message and a model's `toString()` hold none of them.
const _answerValues = ['9000', '9001', '9003', '9004', '9006', 'Test', 'test'];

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

/// A file [name] that says "test", in a temporary folder of its own (so two
/// files can have one name), deleted after the test (#263). Its path.
String _file(String name) {
  final dir = Directory.systemTemp.createTempSync('lvs_add_note_');
  addTearDown(() => dir.deleteSync(recursive: true));
  return (File(p.join(dir.path, name))..writeAsStringSync('test')).path;
}

/// The template with its attachment field made mandatory.
final _mandatoryAttachment = _template.replaceFirst(
  '<randomDir>zzzzzzzzzzzzzzzzzzz900607</randomDir>\n'
      '              <tooltip></tooltip>\n'
      '              <mandatory>0</mandatory>',
  '<randomDir>zzzzzzzzzzzzzzzzzzz900607</randomDir>\n'
      '              <tooltip></tooltip>\n'
      '              <mandatory>1</mandatory>',
);

/// The template with the field of a type the library does not know (900609)
/// made a second attachment field.
final _twoAttachmentFields = _template.replaceFirst(
  '<paramID>$_unknown</paramID>\n              <name>Testveld</name>\n'
      '              <type>9</type>',
  '<paramID>$_unknown</paramID>\n              <name>Testveld</name>\n'
      '              <type>6</type>',
);

/// The names of the files of the tests of #263: no message quotes them.
const _fileNames = ['verslag', 'bijlage'];

/// A text that quotes no value and no file name.
Matcher get _quotesNoFile => allOf([
  _quotesNothing,
  for (final name in _fileNames) isNot(contains(name)),
]);

/// A plain [SmartschoolLvsError] for an answer to the save that the service
/// cannot use: the note may have been written.
Matcher get _unconfirmed => allOf(
  isNot(isA<SmartschoolLvsAccessDeniedError>()),
  isA<SmartschoolLvsError>()
      .having((e) => e.message, 'message', contains('may have been written'))
      .having((e) => e.message, 'message', _quotesNothing)
      .having((e) => e.statusCode, 'statusCode', 200),
);

void main() {
  forbidRealNetwork();

  group('addNote: the write', () {
    test('the rights and the template first, then one savePupilNotes, by '
        'the allowlist of writes', () async {
      final (server, lvs) = await _serve();

      await _add(lvs);

      expect(server.requests, ['rights', 'template', 'save']);
      expect(server.commands.first.params, {'catID': '$_category'});
      expect(
        LvsWire.writeOf(
          'POST',
          '/',
          query: LvsWire.dispatcherQuery,
          form: {'command': server.saveCommands.single},
        ),
        same(LvsWire.saveNote),
      );
    });

    test("the web client's params, in its order: one pupil, no assignees, "
        'itemID 0, the short answer', () async {
      final (server, lvs) = await _serve();

      await _add(lvs, day: DateTime(2030, 10, 2));

      final params = _saveParams(server);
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
      expect(jsonDecode(params['fixedData']!), {
        'title': 'Testnotitie',
        'assignees': <Object>[],
      });
      expect(params['itemID'], '0');
      expect(params['userID'], '$_pupil');
      expect(params['catID'], '$_category');
      expect(params['private'], '0');
      expect(params['filesToDelete'], '{}');
      expect(params['toolbarSide'], 'left');
      expect(params['bulkEdit'], '1');
      expect(params['bulkPupils'], '[]');
      expect(params['gotoAfterItemSave'], 'catitems');
      expect(params['refreshPupilNotes'], '0');
      expect(params['filesToCopy'], '{}');
      expect(params['referenceId'], 'undefined');
    });

    test('a value of every type a note takes, by param ID in the '
        "template's order, as the web client sends them", () async {
      final (server, lvs) = await _serve();
      // Quotes, a backslash and the end of a CDATA section came back
      // unchanged in a rich text (seen live, #260).
      const html = '<p>Testverslag "test" \'test\' \\ ]]> &amp;</p>';

      await _add(
        lvs,
        values: {
          _date: LvsFieldValue.date(DateTime(2030, 10, 1)),
          _select: LvsFieldValue.option(900615),
          _checkbox: LvsFieldValue.options([900614, 900613]),
          _radio: LvsFieldValue.option(900612),
          _richText: LvsFieldValue.richText(html),
          _text: LvsFieldValue.text('Testtekst "met" \\ aanhalingstekens.'),
        },
      );

      final data = _variableData(server);
      expect(data.keys, [
        '$_text',
        '$_richText',
        '$_radio',
        '$_checkbox',
        '$_select',
        '$_date',
      ]);
      expect(data['$_text'], 'Testtekst "met" \\ aanhalingstekens.');
      expect(data['$_richText'], html);
      expect(data['$_radio'], '900612');
      // Each option followed by a "/", in the order given.
      expect(data['$_checkbox'], '900614/900613/');
      expect(data['$_select'], '900615');
      // The start of the day in Belgian time: summer time (UTC+2) on
      // 1 October.
      expect(data['$_date'], '${_seconds(DateTime.utc(2030, 9, 30, 22))}');
      // Plain JSON: what jsonEncode makes of the values.
      expect(
        _saveParams(server)['variableData'],
        jsonEncode({
          for (final MapEntry(:key, :value) in data.entries) key: value,
        }),
      );
    });

    test('a field left out is not sent: no defaults, no heading, no '
        'attachment', () async {
      final (server, lvs) = await _serve({'template': _xml(_optionalTemplate)});

      await _add(lvs, values: {});

      expect(_saveParams(server)['variableData'], '{}');
    });

    test(
      'check boxes: each once, in the order given; none ticked is empty',
      () async {
        final (server, lvs) = await _serve({
          'template': _xml(_optionalTemplate),
        });

        await _add(
          lvs,
          values: {
            _checkbox: LvsFieldValue.options([900614, 900613, 900614]),
          },
        );
        expect(_variableData(server)['$_checkbox'], '900614/900613/');

        final (other, lvs2) = await _serve({
          'template': _xml(_optionalTemplate),
        });
        await _add(lvs2, values: {_checkbox: LvsFieldValue.options([])});
        expect(_variableData(other)['$_checkbox'], '');
      },
    );

    test("the title, trimmed, in fixedData as JSON; the note's day as noon "
        'of that day in Belgian time', () async {
      final (server, lvs) = await _serve();

      await _add(
        lvs,
        title: '  Testnotitie "test" \\ ]]>  ',
        day: DateTime(2030, 10, 2, 23, 59),
      );

      final params = _saveParams(server);
      expect(jsonDecode(params['fixedData']!), {
        'title': 'Testnotitie "test" \\ ]]>',
        'assignees': <Object>[],
      });
      // Noon in summer time (UTC+2); the time of the day given is not used.
      expect(
        params['createDate'],
        '${_seconds(DateTime.utc(2030, 10, 2, 10))}',
      );
    });

    test('a day in winter time: noon is 11:00 UTC, and a date field the '
        'start of its day, 23:00 UTC the day before', () async {
      final (server, lvs) = await _serve();

      await _add(
        lvs,
        values: {
          ..._mandatory,
          _date: LvsFieldValue.date(DateTime(2031, 1, 15)),
        },
        day: DateTime.utc(2031, 1, 15),
      );

      final params = _saveParams(server);
      expect(
        params['createDate'],
        '${_seconds(DateTime.utc(2031, 1, 15, 11))}',
      );
      expect(
        _variableData(server)['$_date'],
        '${_seconds(DateTime.utc(2031, 1, 14, 23))}',
      );
    });

    test('without a day: the moment of the call', () async {
      final (server, lvs) = await _serve();
      final before = _seconds(DateTime.now());

      await _add(lvs);

      final after = _seconds(DateTime.now());
      final sent = int.parse(_saveParams(server)['createDate']!);
      expect(sent, inInclusiveRange(before, after));
    });

    test('a confidential note: private 1', () async {
      final (server, lvs) = await _serve();

      await _add(lvs, isConfidential: true);

      expect(_saveParams(server)['private'], '1');
    });

    test('returns the ID that the short answer gives the note, with the '
        'pupil, the class and the category', () async {
      final (_, lvs) = await _serve();

      final ref = await _add(lvs);

      expect(
        ref,
        const LvsNoteRef(
          noteId: 900321,
          pupilId: _pupil,
          classId: _class,
          categoryId: _category,
        ),
      );
    });

    test('a write that Smartschool refuses the session for is not sent '
        'again: no login, no second note', () async {
      final (server, lvs) = await _serve({
        'save': () => _answer('', status: 401),
      });

      await expectLater(
        _add(lvs),
        throwsA(isA<SmartschoolSessionExpiredError>()),
      );

      expect(server.requests, ['rights', 'template', 'save']);
    });
  });

  group('addNote: the checks, before the write is sent', () {
    test('a blank title: an ArgumentError, before any request', () async {
      final (server, lvs) = await _serve();

      for (final title in ['', '   ', '\n\t']) {
        await expectLater(
          _add(lvs, title: title),
          throwsA(_argumentError('title')),
        );
      }

      expect(server.requests, isEmpty);
    });

    test('an ID that is not positive, or a day before 1970: an '
        'ArgumentError, before any request', () async {
      final (server, lvs) = await _serve();

      await expectLater(_add(lvs, pupilId: 0), throwsArgumentError);
      await expectLater(_add(lvs, classId: -1), throwsArgumentError);
      await expectLater(_add(lvs, categoryId: 0), throwsArgumentError);
      await expectLater(
        _add(lvs, day: DateTime(1969, 12, 31)),
        throwsA(_argumentError('day')),
      );

      expect(server.requests, isEmpty);
    });

    test('a value that cannot be one: an option ID that is not positive, a '
        'date before 1970', () {
      expect(
        () => LvsFieldValue.option(0),
        throwsA(_argumentError('optionId')),
      );
      expect(
        () => LvsFieldValue.options([900613, -1]),
        throwsA(_argumentError('optionIds')),
      );
      expect(
        () => LvsFieldValue.date(DateTime(1970, 1, 1)),
        throwsA(_argumentError('day')),
      );
      expect(LvsFieldValue.date(DateTime(1970, 1, 2)), isA<LvsFieldValue>());
      // An attachment to keep (#263).
      expect(
        () => LvsFieldValue.attachments(keep: [900801, 0]),
        throwsA(_argumentError('keep')),
      );
    });

    test('a category the LVS does not list: a '
        'SmartschoolLvsCategoryNotFoundError with the IDs, after the rights '
        'only', () async {
      final (server, lvs) = await _serve();

      await expectLater(
        _add(lvs, categoryId: 900499),
        throwsA(
          isA<SmartschoolLvsCategoryNotFoundError>()
              .having((e) => e.pupilId, 'pupilId', _pupil)
              .having((e) => e.classId, 'classId', _class)
              .having((e) => e.categoryId, 'categoryId', 900499)
              .having((e) => e.message, 'message', _quotesNothing),
        ),
      );

      expect(server.requests, ['rights']);
    });

    for (final (why, category) in [
      ('without the write right', 900401),
      ('with the write right for other classes', 900412),
      ('deleted, with the write right for the class', 900403),
    ]) {
      test('a category $why: a SmartschoolLvsNoWriteRightError, a refusal, '
          'after the rights only', () async {
        final (server, lvs) = await _serve();

        await expectLater(
          _add(lvs, categoryId: category),
          throwsA(
            isA<SmartschoolLvsNoWriteRightError>()
                .having(
                  (e) => e,
                  'error',
                  isA<SmartschoolLvsAccessDeniedError>(),
                )
                .having((e) => e.categoryId, 'categoryId', category)
                .having((e) => e.classId, 'classId', _class)
                .having((e) => e.statusCode, 'statusCode', isNull)
                .having(
                  (e) => e.message,
                  'message',
                  contains('Nothing was sent'),
                )
                .having((e) => e.message, 'message', _quotesNothing),
          ),
        );

        expect(server.requests, ['rights']);
      });
    }

    test('the same category for a class it lets the account write for: '
        'written', () async {
      final (server, lvs) = await _serve();

      await _add(lvs, classId: 900102);

      expect(server.requests, ['rights', 'template', 'save']);
    });

    for (final (why, values, text)
        in <(String, Map<int, LvsFieldValue>, String)>[
          (
            'a param ID that is not a field of the template',
            {..._mandatory, 900699: LvsFieldValue.text('Testtekst.')},
            'not a field',
          ),
          (
            'a text for a radio',
            {..._mandatory, _radio: LvsFieldValue.text('Testtekst.')},
            'template.fields[3] (type radio) does not take an '
                'LvsFieldValue.text',
          ),
          (
            'a rich text for a text',
            {..._mandatory, _text: LvsFieldValue.richText('<p>Testtekst.</p>')},
            'template.fields[1] (type text)',
          ),
          (
            'an option for check boxes',
            {..._mandatory, _checkbox: LvsFieldValue.option(900613)},
            'template.fields[4] (type checkbox)',
          ),
          (
            'options for a radio',
            {
              ..._mandatory,
              _radio: LvsFieldValue.options([900611]),
            },
            'template.fields[3] (type radio)',
          ),
          (
            'options for a select',
            {
              _richText: _mandatory[_richText]!,
              _select: LvsFieldValue.options([900615]),
            },
            'template.fields[5] (type select)',
          ),
          (
            'a text for a date',
            {..._mandatory, _date: LvsFieldValue.text('2030-10-01')},
            'template.fields[7] (type date)',
          ),
          (
            'a date for a text',
            {..._mandatory, _text: LvsFieldValue.date(DateTime(2030, 10, 1))},
            'template.fields[1] (type text)',
          ),
          (
            "an option of another field",
            {..._mandatory, _radio: LvsFieldValue.option(900613)},
            'not one of its options',
          ),
          (
            'check boxes with an option of another field',
            {
              ..._mandatory,
              _checkbox: LvsFieldValue.options([900613, 900611]),
            },
            'not one of its options',
          ),
          (
            'a value for a heading',
            {..._mandatory, _heading: LvsFieldValue.text('Testtekst.')},
            'a heading: it takes no value',
          ),
          (
            'a text for an attachment field',
            {..._mandatory, _attachment: LvsFieldValue.text('Testbijlage.pdf')},
            'template.fields[6] (type attachment) does not take an '
                'LvsFieldValue.text',
          ),
          (
            'files for a text (#263)',
            {
              ..._mandatory,
              _text: LvsFieldValue.files(const ['Testbijlage.pdf']),
            },
            'template.fields[1] (type text) does not take an '
                'LvsFieldValue.files',
          ),
          (
            'a value for a field of a type the library does not know',
            {..._mandatory, _unknown: LvsFieldValue.text('Testtekst.')},
            'a type the library does not know',
          ),
          (
            'no value for a mandatory rich text',
            {_select: _mandatory[_select]!},
            'template.fields[2] (type richText) is mandatory and has no value',
          ),
          (
            'no value for a mandatory select',
            {_richText: _mandatory[_richText]!},
            'template.fields[5] (type select) is mandatory and has no value',
          ),
          (
            'a mandatory rich text without text',
            {
              ..._mandatory,
              _richText: LvsFieldValue.richText('<p> &nbsp;</p><br>'),
            },
            'template.fields[2] (type richText) is mandatory and its value is '
                'blank',
          ),
        ]) {
      test('$why: an ArgumentError that names the field by its place, '
          'quoting no value, and no write', () async {
        final (server, lvs) = await _serve();

        await expectLater(
          _add(lvs, values: values),
          throwsA(_argumentError('values', text)),
        );

        expect(server.requests, ['rights', 'template']);
      });
    }

    test('a mandatory text or check boxes that are blank, and a mandatory '
        'attachment field: refused', () async {
      final mandatory = _template.replaceAll(
        '<mandatory>0</mandatory>',
        '<mandatory>1</mandatory>',
      );
      final everything = {
        ..._mandatory,
        _text: LvsFieldValue.text('Testtekst.'),
        _radio: LvsFieldValue.option(900611),
        _checkbox: LvsFieldValue.options([900613]),
        _date: LvsFieldValue.date(DateTime(2030, 10, 1)),
      };
      for (final (values, text) in <(Map<int, LvsFieldValue>, String)>[
        (
          {...everything, _text: LvsFieldValue.text('  ')},
          'template.fields[1] (type text) is mandatory and its value is blank',
        ),
        (
          {...everything, _checkbox: LvsFieldValue.options([])},
          'template.fields[4] (type checkbox) is mandatory and its value is '
              'blank',
        ),
        (
          everything,
          'template.fields[6] (type attachment) is mandatory and has no '
              'value: give files',
        ),
        (
          {...everything, _attachment: LvsFieldValue.files(const [])},
          'template.fields[6] (type attachment) is mandatory and its value '
              'holds no file',
        ),
      ]) {
        final (server, lvs) = await _serve({'template': _xml(mandatory)});

        await expectLater(
          _add(lvs, values: values),
          throwsA(_argumentError('values', text)),
        );

        expect(server.requests, ['rights', 'template']);
      }
    });

    test('a mandatory rich text with a picture only is not blank', () async {
      final (server, lvs) = await _serve();

      await _add(
        lvs,
        values: {
          ..._mandatory,
          _richText: LvsFieldValue.richText('<p><img src="/test.png"></p>'),
        },
      );

      expect(server.requests, ['rights', 'template', 'save']);
    });
  });

  group('addNote: the answer', () {
    for (final (why, answer) in [
      (
        'without a note for the pupil',
        _saved().replaceAll(
          '<userID>900001</userID>',
          '<userID>900002</userID>',
        ),
      ),
      ('without a note in the category written', _saved(category: 900401)),
      (
        'with an empty list of notes',
        _saved().replaceAll(
          RegExp(r'<notes>.*</notes>', dotAll: true),
          '<notes></notes>',
        ),
      ),
      ('without its check', _saved().replaceAll('<check>1</check>', '')),
      (
        'with a check of 0',
        _saved().replaceAll('<check>1</check>', '<check>0</check>'),
      ),
      (
        'without its pupilnotes',
        _saved().replaceAll(
          RegExp(r'<pupilnotes>.*</pupilnotes>', dotAll: true),
          '<pupilnotes/>',
        ),
      ),
    ]) {
      test('$why: a SmartschoolLvsError that says the note may have been '
          'written, quoting nothing', () async {
        final (server, lvs) = await _serve({'save': _xml(answer)});

        await expectLater(_add(lvs), throwsA(_unconfirmed));

        expect(server.requests, ['rights', 'template', 'save']);
      });
    }

    test('with two notes of the pupil in the category: a SmartschoolLvsError, '
        'not one of them', () async {
      final note = RegExp(
        r'<note>.*</note>',
        dotAll: true,
      ).firstMatch(_saved())!.group(0)!;
      final (_, lvs) = await _serve({
        'save': _xml(
          _saved().replaceFirst(
            note,
            '$note${note.replaceAll('900321', '900322')}',
          ),
        ),
      });

      await expectLater(
        _add(lvs),
        throwsA(
          isA<SmartschoolLvsError>()
              .having((e) => e.message, 'message', contains('more than one'))
              .having((e) => e.message, 'message', _quotesNothing),
        ),
      );
    });

    test('a note of the pupil in another category beside the new one is '
        'not taken for it', () async {
      final note = RegExp(
        r'<note>.*</note>',
        dotAll: true,
      ).firstMatch(_saved())!.group(0)!;
      final other = note
          .replaceAll('900321', '900322')
          .replaceAll('<catID>$_category</catID>', '<catID>900401</catID>');
      final (_, lvs) = await _serve({
        'save': _xml(_saved().replaceFirst(note, '$other$note')),
      });

      final ref = await _add(lvs);

      expect(ref.noteId, 900321);
    });

    test('a note without its ID: an unknown shape', () async {
      final (_, lvs) = await _serve({
        'save': _xml(
          _saved().replaceAll('<itemID>900321</itemID>', '<itemID></itemID>'),
        ),
      });

      await expectLater(
        _add(lvs),
        throwsA(
          isA<SmartschoolLvsError>()
              .having((e) => e.message, 'message', contains('shape'))
              .having((e) => e.message, 'message', _quotesNothing),
        ),
      );
    });

    test('an answer of another action, an HTML page, or a status that is '
        'not ok: a SmartschoolLvsError', () async {
      for (final answer in [
        _saved().replaceAll('showStartPage', 'renderPupilNotes'),
        '<!DOCTYPE html><html><body>Testpagina</body></html>',
        _saved().replaceFirst('<status>ok</status>', '<status>error</status>'),
      ]) {
        final (_, lvs) = await _serve({'save': _xml(answer)});

        await expectLater(
          _add(lvs),
          throwsA(
            allOf(
              isNot(isA<SmartschoolLvsAccessDeniedError>()),
              isA<SmartschoolLvsError>().having(
                (e) => e.message,
                'message',
                _quotesNothing,
              ),
            ),
          ),
        );
      }
    });

    test('a redirect to the start page: the LVS refused the save', () async {
      final (_, lvs) = await _serve({
        'save': () => _answer(
          '',
          status: 302,
          contentType: 'text/html',
          headers: {
            'location': ['/?module=Homepage'],
          },
        ),
      });

      await expectLater(
        _add(lvs),
        throwsA(
          isA<SmartschoolLvsAccessDeniedError>().having(
            (e) => e.message,
            'message',
            contains('refused the save of a new note'),
          ),
        ),
      );
    });
  });

  group('addNote: attachments (#263)', () {
    test("the files of an attachment field: a new upload directory, each "
        "file uploaded into it, then the directory as the field's value; one "
        'save, by the allowlist of writes', () async {
      final (server, lvs) = await _serve();
      final first = _file('verslag.pdf');
      final second = _file('bijlage.txt');

      await _add(
        lvs,
        values: {
          ..._mandatory,
          _attachment: LvsFieldValue.files([first, second]),
        },
      );

      expect(server.requests, [
        'rights',
        'template',
        'directory',
        'upload',
        'upload',
        'save',
      ]);
      expect(server.uploaded, [
        (directory: _directory(1), name: 'verslag.pdf'),
        (directory: _directory(1), name: 'bijlage.txt'),
      ]);
      final data = _variableData(server);
      expect(data['$_attachment'], _directory(1));
      // In the template's order.
      expect(data.keys, ['$_richText', '$_select', '$_attachment']);
      // The note's own files go in variableData; it copies and deletes no
      // attachments of another note.
      final params = _saveParams(server);
      expect(params['filesToDelete'], '{}');
      expect(params['filesToCopy'], '{}');
      expect(
        LvsWire.writeOf(
          'POST',
          '/',
          query: LvsWire.dispatcherQuery,
          form: {'command': server.saveCommands.single},
        ),
        same(LvsWire.saveNote),
      );
    });

    test('LvsFieldValue.attachments with files to add is the same', () async {
      final (server, lvs) = await _serve();

      await _add(
        lvs,
        values: {
          ..._mandatory,
          _attachment: LvsFieldValue.attachments(add: [_file('verslag.pdf')]),
        },
      );

      expect(server.uploaded, [
        (directory: _directory(1), name: 'verslag.pdf'),
      ]);
      expect(_variableData(server)['$_attachment'], _directory(1));
    });

    test('no files, or the field left out: no upload directory, and the '
        'field is not sent', () async {
      for (final values in [
        _mandatory,
        {..._mandatory, _attachment: LvsFieldValue.files(const [])},
        {..._mandatory, _attachment: LvsFieldValue.attachments()},
      ]) {
        final (server, lvs) = await _serve();

        await _add(lvs, values: values);

        expect(server.requests, ['rights', 'template', 'save']);
        expect(_variableData(server).containsKey('$_attachment'), isFalse);
      }
    });

    test('two attachment fields: each its own upload directory, only for '
        'the one with files', () async {
      expect(_twoAttachmentFields, isNot(_template));
      final (server, lvs) = await _serve({
        'template': _xml(_twoAttachmentFields),
      });

      await _add(
        lvs,
        values: {
          ..._mandatory,
          _attachment: LvsFieldValue.files([_file('verslag.pdf')]),
          _unknown: LvsFieldValue.files([_file('bijlage.txt')]),
        },
      );

      expect(server.uploaded, [
        (directory: _directory(1), name: 'verslag.pdf'),
        (directory: _directory(2), name: 'bijlage.txt'),
      ]);
      final data = _variableData(server);
      expect(data['$_attachment'], _directory(1));
      expect(data['$_unknown'], _directory(2));

      final (other, lvs2) = await _serve({
        'template': _xml(_twoAttachmentFields),
      });
      await _add(
        lvs2,
        values: {
          ..._mandatory,
          _unknown: LvsFieldValue.files([_file('bijlage.txt')]),
        },
      );
      expect(other.requests, [
        'rights',
        'template',
        'directory',
        'upload',
        'save',
      ]);
      expect(_variableData(other).keys, [
        '$_richText',
        '$_select',
        '$_unknown',
      ]);
    });

    test('a mandatory attachment field with a file: saved', () async {
      final (server, lvs) = await _serve({
        'template': _xml(_mandatoryAttachment),
      });

      await _add(
        lvs,
        values: {
          ..._mandatory,
          _attachment: LvsFieldValue.files([_file('verslag.pdf')]),
        },
      );

      expect(_variableData(server)['$_attachment'], _directory(1));
    });

    test('a file name Smartschool does not allow, a path that names no '
        'file, two files of one name, attachments to keep: an ArgumentError '
        'that names the file by its place, before any upload', () async {
      final file = _file('verslag.pdf');
      final folder = p.dirname(file);
      const where = 'template.fields[6] (type attachment)';
      final cases = <(String, LvsFieldValue, String)>[
        (
          'a name that starts with a dot',
          LvsFieldValue.files([p.join(folder, '.verslag.txt')]),
          'File 0 of the value for $where has a name Smartschool does not '
              'allow',
        ),
        (
          'a dot at the end of the name before its extension',
          LvsFieldValue.files([file, p.join(folder, 'verslag..txt')]),
          'File 1 of the value for $where has a name Smartschool does not '
              'allow',
        ),
        (
          // On Windows, not a path at all; elsewhere, a name Smartschool
          // does not allow.
          'a colon in the name',
          LvsFieldValue.files([p.join(folder, 'verslag:1.txt')]),
          'File 0 of the value for $where',
        ),
        (
          'a path that names no file',
          LvsFieldValue.files([file, p.join(folder, 'bijlage.txt')]),
          'File 1 of the value for $where names no file',
        ),
        (
          'a folder',
          LvsFieldValue.files([folder]),
          'File 0 of the value for $where names no file',
        ),
        (
          'an empty path',
          LvsFieldValue.files(const ['']),
          'File 0 of the value for $where names no file',
        ),
        (
          'two files of one name',
          LvsFieldValue.files([file, _file('verslag.pdf')]),
          'File 1 of the value for $where has the name of an earlier file',
        ),
        (
          'attachments to keep',
          LvsFieldValue.attachments(keep: [900801], add: [file]),
          '$where: a new note has no attachments to keep',
        ),
      ];
      for (final (why, value, text) in cases) {
        final (server, lvs) = await _serve();

        await expectLater(
          _add(lvs, values: {..._mandatory, _attachment: value}),
          throwsA(
            allOf(
              _argumentError('values', text),
              isA<ArgumentError>()
                  .having((e) => '${e.message}', 'message', _quotesNoFile)
                  .having((e) => '$e', 'toString()', _quotesNoFile),
            ),
          ),
          reason: why,
        );
        expect(server.requests, ['rights', 'template'], reason: why);
        expect(server.uploaded, isEmpty, reason: why);
      }
    });

    test('an upload Smartschool refuses stops the write: a '
        'SmartschoolAttachmentUploadError that names the file by its place, '
        'and no save', () async {
      final (server, lvs) = await _serve({
        'upload': () => _answer(
          'De karakters zijn niet toegestaan.',
          status: 400,
          contentType: 'text/plain; charset=UTF-8',
        ),
      });

      await expectLater(
        _add(
          lvs,
          values: {
            ..._mandatory,
            _attachment: LvsFieldValue.files([_file('verslag.pdf')]),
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
                    'template.fields[6] (type attachment) (HTTP 400): no '
                    'note was written',
                  ),
                  _quotesNoFile,
                ),
              )
              .having((e) => e.fileName, 'fileName', 'verslag.pdf')
              .having((e) => e.statusCode, 'statusCode', 400)
              .having(
                (e) => e.serverMessage,
                'serverMessage',
                'De karakters zijn niet toegestaan.',
              ),
        ),
      );

      expect(server.requests, ['rights', 'template', 'directory', 'upload']);
    });

    test('no upload directory: a SmartschoolAttachmentUploadError, no upload '
        'and no save', () async {
      final (server, lvs) = await _serve({
        'directory': () => _answer('{}', contentType: 'application/json'),
      });

      await expectLater(
        _add(
          lvs,
          values: {
            ..._mandatory,
            _attachment: LvsFieldValue.files([_file('verslag.pdf')]),
          },
        ),
        throwsA(isA<SmartschoolAttachmentUploadError>()),
      );

      expect(server.requests, ['rights', 'template', 'directory']);
    });
  });

  group('the models print no value', () {
    test('LvsFieldValue shows its kind only', () {
      expect(
        '${LvsFieldValue.text('Testtekst.')}',
        'LvsFieldValue.text(<value hidden>)',
      );
      expect(
        '${LvsFieldValue.richText('<p>Testverslag.</p>')}',
        'LvsFieldValue.richText(<value hidden>)',
      );
      expect(
        '${LvsFieldValue.option(900611)}',
        'LvsFieldValue.option(<value hidden>)',
      );
      expect(
        '${LvsFieldValue.options([900613])}',
        'LvsFieldValue.options(<value hidden>)',
      );
      expect(
        '${LvsFieldValue.date(DateTime(2030, 10, 1))}',
        'LvsFieldValue.date(<value hidden>)',
      );
      // #263: no path, no file name, no ID.
      expect(
        '${LvsFieldValue.files(['C:/tmp/verslag.pdf'])}',
        'LvsFieldValue.files(<value hidden>)',
      );
      expect(
        '${LvsFieldValue.attachments(keep: [900801], add: ['C:/tmp/verslag.pdf'])}',
        'LvsFieldValue.attachments(<value hidden>)',
      );
    });

    test('LvsNoteRef shows no ID, and is equal by its IDs', () {
      const ref = LvsNoteRef(
        noteId: 900321,
        pupilId: _pupil,
        classId: _class,
        categoryId: _category,
      );

      expect('$ref', 'LvsNoteRef(<values hidden>)');
      expect(
        ref,
        const LvsNoteRef(
          noteId: 900321,
          pupilId: _pupil,
          classId: _class,
          categoryId: _category,
        ),
      );
      expect(
        ref ==
            const LvsNoteRef(
              noteId: 900322,
              pupilId: _pupil,
              classId: _class,
              categoryId: _category,
            ),
        isFalse,
      );
    });
  });
}
