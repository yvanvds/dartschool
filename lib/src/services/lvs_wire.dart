// The requests of the LVS services, by an allowlist (#160). Internal: not
// exported by the library.
//
// The pupil tracking system (LVS, `/?module=LVS`) has writes right next to
// its reads, some on the same URL (`PUT /LVS/Message` next to
// `GET /LVS/Message`, `PUT /LVS/Watch`, `setLastPupil`, the "viewed" flags,
// the edit locks, every `save*`, `update*`, `delete*`, `print*`, `export*`).
// So no LVS service sends a request on its own: each goes through [LvsWire],
// which checks it against [LvsWire.reads] and refuses any other before it is
// sent. The LVS issues that follow (#161 to #164) add their reads to that
// list, next to those of #160.
//
// The writes of a note (#258: add, edit and delete, the commands of #260 to
// #262) are on a list of their own, [LvsWire.writes] ([LvsWrite]), sent by
// methods of their own ([LvsWire.dispatchWrite], [LvsWire.sendWrite]): a
// read is never checked against the writes, nor a write against the reads,
// so a bug in a read can never send a write. A write goes out once (never
// again after logging in: a save would make a second note), for one pupil:
// the list refuses other pupils of the same note (`bulkPupils`) and
// assignees (`fixedData.assignees`, who are notified), and it holds the
// values that keep a write to that one note (`itemID` `0` for a new note,
// `bulkEdit` `0` for an edit, `itemType` `1`, a pupil's note, for a delete).
// The edit lock of a note (#261: `jqDispatcher_item`'s `checkItemEditor`
// and `forceMeAsEditor`, with the note's ID) is on that list too; its
// `deleteEditor`, and every other lock of the LVS, is not.
// The LVS itself checks less than its web client (#258): no write right, no
// mandatory field, no required title; the services check those before they
// send.
//
// The LVS talks to its web client in three ways (#160):
// 1. an XML dispatcher, `POST /?module=LVS&file=dispatcher`;
// 2. `POST /?module=LVS&file=jqDispatcher_<area>&function=<fn>`, answered
//    with JSON as text;
// 3. controller routes, `/LVS/<Controller>/<action>` (GET or POST, JSON).
// An [LvsRead] names the method, the path and the query fields of a request
// (for 1 and 2, the fixed `module`, `file` and `function`), and the form
// fields it may carry; for 1, also the one command its `command` field may
// hold ([LvsCommand]: subsystem, action and param names), since every
// command of the LVS goes to that one URL, its writes too
// (`changeItemViewStatus`, `saveProfile`, ...). #160 reads with 3, and with
// the left tree's `treeBuilder` (2's form, without a `function`); #161 with
// 1, the notes of a pupil; #162 with 3, the GETs of the results app
// (`/LVS/Results/*`, with the app's headers, #175), but not its export
// (`exportgoals`); #163 with 2, the support plans (`jqDispatcher_hp`:
// `getIHP`, `getProfielSchets`) and their periods (`jqDispatcher_settings`:
// `getLVSspecificTitles`), but none of the calls of their edit flow; #164
// with 3, a pupil's absences (`/LVS/Pupilpresences`); #259 with 1, the
// template of a note category (`lvs_cats/getCatParams`), and with 2, the
// write rights of the categories (`jqDispatcher_settings`: `getCategories`),
// what the writes of a note check before they send.
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:html/dom.dart' as html_dom;
import 'package:html/parser.dart' as html_parser;
import 'package:xml/xml.dart';

import '../exceptions.dart';
import '../session.dart';
import '../xml_answer.dart' show isHtmlAnswer;

/// The one command of the LVS's XML dispatcher (`POST
/// /?module=LVS&file=dispatcher`, form field `command`) that an [LvsRequest]
/// may send: its subsystem, its action, and the names of the params it may
/// carry (#161); for a write (#258), also the params it must carry, with a
/// fixed value ([fixedParams]) or a value that passes a check
/// ([checkedParams]).
final class LvsCommand {
  const LvsCommand({
    required this.subsystem,
    required this.action,
    required this.params,
    this.fixedParams = const {},
    this.checkedParams = const {},
  });

  /// The command's `subsystem`, such as `lvs_cats`.
  final String subsystem;

  /// The command's `action`, such as `getUserCatItems`.
  final String action;

  /// The names of the params it may carry: with any value, but those of
  /// [fixedParams] and [checkedParams]. It holds those too.
  final Set<String> params;

  /// The params it must carry, with exactly these values (#258): such as
  /// `bulkPupils` `[]` for a write of a note, whose other pupils would get
  /// the same note.
  final Map<String, String> fixedParams;

  /// The params it must carry, each with a value that its check allows
  /// (#258): such as an ID, or a `fixedData` without assignees.
  final Map<String, bool Function(String value)> checkedParams;

  /// The `command` form field for this command with [values]: a `<request>`
  /// of one `<command>`, each value in a CDATA section (a `]]>` in it split
  /// over two sections, as the web client does).
  String build(Map<String, String> values) {
    final unknown = values.keys.where((name) => !params.contains(name));
    if (unknown.isNotEmpty) {
      throw ArgumentError.value(
        unknown.join(', '),
        'values',
        'not params of $subsystem/$action',
      );
    }
    final buffer = StringBuffer()
      ..write('<request><command>')
      ..write('<subsystem>$subsystem</subsystem>')
      ..write('<action>$action</action>')
      ..write('<params>');
    for (final MapEntry(:key, :value) in values.entries) {
      final cdata = value.replaceAll(']]>', ']]]]><![CDATA[>');
      buffer.write('<param name="$key"><![CDATA[$cdata]]></param>');
    }
    buffer.write('</params></command></request>');
    return buffer.toString();
  }

  /// Whether the `command` form field [xml] is this command: a `<request>`
  /// with one `<command>` of this [subsystem] and [action], whose `<params>`
  /// hold only `<param>`s of [params], each once, and nothing else; with
  /// each of [fixedParams] at its value, and each of [checkedParams] with a
  /// value its check allows.
  bool allows(String? xml) {
    final command = _commandOf(xml);
    if (command == null) return false;
    final (:subsystem, :action, :params) = command;
    if (subsystem != this.subsystem ||
        action != this.action ||
        params == null ||
        !params.keys.every(this.params.contains)) {
      return false;
    }
    for (final MapEntry(:key, :value) in fixedParams.entries) {
      if (params[key] != value) return false;
    }
    for (final MapEntry(:key, value: check) in checkedParams.entries) {
      final value = params[key];
      if (value == null || !check(value)) return false;
    }
    return true;
  }

  /// The subsystem and action of the `command` form field [xml], for a
  /// message, when it is a `<request>` of one command; `null` otherwise.
  static String? describe(String? xml) {
    final command = _commandOf(xml);
    if (command == null) return null;
    return '${command.subsystem}/${command.action}';
  }

  /// The subsystem, the action and the params by name, with their text
  /// (`null` when a param is not a `<param name>` or comes twice), of the
  /// `<request>` [xml] of one `<command>` with `<subsystem>`, `<action>` and
  /// `<params>`, each once and nothing else; `null` for any other text.
  static ({String subsystem, String action, Map<String, String>? params})?
  _commandOf(String? xml) {
    if (xml == null) return null;
    final XmlDocument document;
    try {
      document = XmlDocument.parse(xml);
    } on XmlException {
      return null;
    }
    final roots = document.childElements.toList();
    if (roots.length != 1) return null;
    final request = roots.single;
    if (request.name.qualified != 'request' || !_onlyElements(request)) {
      return null;
    }
    final commands = request.childElements.toList();
    if (commands.length != 1 || commands.single.name.qualified != 'command') {
      return null;
    }
    final command = commands.single;
    if (!_onlyElements(command) || command.attributes.isNotEmpty) return null;
    final parts = command.childElements.toList();
    final names = parts.map((part) => part.name.qualified).toList();
    if (names.length != 3 ||
        names[0] != 'subsystem' ||
        names[1] != 'action' ||
        names[2] != 'params' ||
        parts[0].childElements.isNotEmpty ||
        parts[1].childElements.isNotEmpty ||
        !_onlyElements(parts[2])) {
      return null;
    }
    final params = <String, String>{};
    for (final param in parts[2].childElements) {
      final name = param.getAttribute('name');
      if (param.name.qualified != 'param' ||
          name == null ||
          param.attributes.length != 1 ||
          param.childElements.isNotEmpty ||
          params.containsKey(name)) {
        return (
          subsystem: parts[0].innerText.trim(),
          action: parts[1].innerText.trim(),
          params: null,
        );
      }
      params[name] = param.innerText;
    }
    return (
      subsystem: parts[0].innerText.trim(),
      action: parts[1].innerText.trim(),
      params: params,
    );
  }

  /// Whether [element] holds elements and white space only (no text, no
  /// CDATA, no comments or instructions between them).
  static bool _onlyElements(XmlElement element) => element.children.every(
    (node) =>
        node is XmlElement || (node is XmlText && node.value.trim() == ''),
  );
}

/// A request the LVS services may send: a read of the LVS ([LvsRead], one
/// of [LvsWire.reads]) or a write of a note ([LvsWrite], one of
/// [LvsWire.writes], #258). Each kind is on a list of its own and sent by
/// methods of its own, so a read never goes out as a write, nor a write as a
/// read.
sealed class LvsRequest {
  const LvsRequest({
    required this.method,
    required this.path,
    required this.what,
    this.fixedQuery = const {},
    this.queryFields = const {},
    this.formFields = const {},
    this.checkedForm = const {},
    this.command,
    this.headers = const {},
  });

  /// `GET` or `POST`.
  final String method;

  /// The path: a `String` for exactly that path, a [RegExp] for a path that
  /// matches it as a whole (such as `/LVS/Spotlight/<pupil id>`).
  final Pattern path;

  /// What the read is, for messages: `"the pupil search"`.
  final String what;

  /// The query fields the request must carry with exactly these values
  /// (`module`, `file`, `function` of the dispatchers).
  final Map<String, String> fixedQuery;

  /// The other query fields the request may carry, with any value.
  final Set<String> queryFields;

  /// The form fields a `POST` may carry, with any value but those of
  /// [checkedForm].
  final Set<String> formFields;

  /// The form fields a `POST` must carry, each with a value that its check
  /// allows (#261): the ID of the note of an edit lock. [formFields] holds
  /// them too.
  final Map<String, bool Function(String value)> checkedForm;

  /// For a request of the XML dispatcher: the one command its `command`
  /// form field must hold. `null` for the other reads.
  final LvsCommand? command;

  /// The headers a GET of this read goes out with, besides the client's
  /// own, as the LVS's web client sends them: those of the results app
  /// (#175). None for the other GETs. (A POST goes out as a form with
  /// `X-Requested-With`, see [SmartschoolClient.postFormResponse].)
  final Map<String, String> headers;

  /// Whether a request of [method] to [path] with [query] and [form] is this
  /// request.
  bool allows(
    String method,
    String path,
    Map<String, String> query,
    Map<String, String> form,
  ) {
    if (method.toUpperCase() != this.method) return false;
    final pattern = this.path;
    final pathMatches = pattern is RegExp
        ? pattern.matchAsPrefix(path)?.end == path.length
        : pattern == path;
    if (!pathMatches) return false;
    for (final MapEntry(:key, :value) in fixedQuery.entries) {
      if (query[key] != value) return false;
    }
    for (final key in query.keys) {
      if (!fixedQuery.containsKey(key) && !queryFields.contains(key)) {
        return false;
      }
    }
    if (method.toUpperCase() != 'POST' && form.isNotEmpty) return false;
    if (!form.keys.every(formFields.contains)) return false;
    for (final MapEntry(:key, value: check) in checkedForm.entries) {
      final value = form[key];
      if (value == null || !check(value)) return false;
    }
    final command = this.command;
    return command == null || command.allows(form['command']);
  }
}

/// A read of the LVS: one of [LvsWire.reads].
final class LvsRead extends LvsRequest {
  const LvsRead({
    required super.method,
    required super.path,
    required super.what,
    super.fixedQuery,
    super.queryFields,
    super.formFields,
    super.command,
    super.headers,
  });
}

/// A write of a note (#258): one of [LvsWire.writes], a command of the LVS's
/// XML dispatcher (`POST /?module=LVS&file=dispatcher`, form field `command`
/// alone), sent by [LvsWire.dispatchWrite] once; or a function of one of
/// its JSON dispatchers ([LvsWrite.function], the edit lock of a note,
/// #261), sent by [LvsWire.sendWrite] once.
final class LvsWrite extends LvsRequest {
  const LvsWrite({required super.what, required LvsCommand super.command})
    : super(
        method: 'POST',
        path: '/',
        fixedQuery: LvsWire.dispatcherQuery,
        formFields: const {'command'},
      );

  /// A write to a JSON dispatcher of the LVS (#261): `POST /` with the
  /// [fixedQuery] `module`, `file` and `function`, and the form fields
  /// [formFields], each of [checkedForm] with a value its check allows.
  const LvsWrite.function({
    required super.what,
    required super.fixedQuery,
    required super.formFields,
    required super.checkedForm,
  }) : super(method: 'POST', path: '/');
}

/// Sends the reads of the LVS services, and only those ([reads]), and the
/// writes of a note, and only those ([writes], #258); reads their answers.
final class LvsWire {
  LvsWire(this._client);

  final SmartschoolClient _client;

  /// The pupil search (#160): `GET /LVS/Spotlight?searchVal=<text>`. The
  /// same URL with `classID`, `type` or `catID` picks people for a note:
  /// not on the list.
  static const pupilSearch = LvsRead(
    method: 'GET',
    path: '/LVS/Spotlight',
    what: 'the pupil search',
    queryFields: {'searchVal'},
  );

  /// A pupil's file (#160): `GET /LVS/Spotlight/<pupil id>?classID=<id>`.
  static final pupilFile = LvsRead(
    method: 'GET',
    path: RegExp(r'/LVS/Spotlight/[1-9][0-9]*'),
    what: "the pupil's file",
    queryFields: const {'classID'},
  );

  /// A pupil's attendance today (#160):
  /// `POST /LVS/Pupilxhr/getStatusInfo` with `pupilID`.
  static const todayStatus = LvsRead(
    method: 'POST',
    path: '/LVS/Pupilxhr/getStatusInfo',
    what: "the pupil's status today",
    formFields: {'pupilID'},
  );

  /// A node of the left tree (#160): `POST /?module=LVS&file=treeBuilder`
  /// with `id` (`0` for the root: the classes the account may see). Not
  /// its `adminTree` or `lostAndFound` (a `function`).
  static const tree = LvsRead(
    method: 'POST',
    path: '/',
    what: 'the class tree',
    fixedQuery: {'module': 'LVS', 'file': 'treeBuilder'},
    formFields: {'id'},
  );

  /// The query of the LVS's XML dispatcher: `/?module=LVS&file=dispatcher`.
  static const dispatcherQuery = {'module': 'LVS', 'file': 'dispatcher'};

  /// The notes of a category of a pupil's file (#161): the dispatcher's
  /// `lvs_cats/getUserCatItems` with the params the web client sends
  /// (`catID`, `userID`, `toolbarType`, `syRange`, `groupID`,
  /// `toolbarSide`), answered with the action `renderPupilNotes`. The web
  /// client sends `lvs_pupils/getCatListView` (its saved list layouts) in the
  /// same request: not on the list.
  static const categoryNotes = LvsRead(
    method: 'POST',
    path: '/',
    what: 'the notes of a category',
    fixedQuery: dispatcherQuery,
    formFields: {'command'},
    command: LvsCommand(
      subsystem: 'lvs_cats',
      action: 'getUserCatItems',
      params: {
        'catID',
        'userID',
        'toolbarType',
        'syRange',
        'groupID',
        'toolbarSide',
      },
    ),
  );

  /// All of a pupil's file, the "all items" view (#161): the dispatcher's
  /// `lvs_pupils/getUserData` with `userID`, `toolbarType`, `groupID`,
  /// `syRange`, `viewAllFilter` and `filterData`, answered with the action
  /// `renderPupilAllNotes`.
  static const allNotes = LvsRead(
    method: 'POST',
    path: '/',
    what: "all of a pupil's notes",
    fixedQuery: dispatcherQuery,
    formFields: {'command'},
    command: LvsCommand(
      subsystem: 'lvs_pupils',
      action: 'getUserData',
      params: {
        'userID',
        'toolbarType',
        'groupID',
        'syRange',
        'viewAllFilter',
        'filterData',
      },
    ),
  );

  /// The template of a note category (#259): the dispatcher's
  /// `lvs_cats/getCatParams` with `catID`, answered with the action
  /// `renderCatParamsObject`, as the web client asks for it when it opens the
  /// form of a new note (`oCategory.getCatParams`). School configuration: no
  /// pupil.
  static const noteTemplate = LvsRead(
    method: 'POST',
    path: '/',
    what: 'the template of a category',
    fixedQuery: dispatcherQuery,
    formFields: {'command'},
    command: LvsCommand(
      subsystem: 'lvs_cats',
      action: 'getCatParams',
      params: {'catID'},
    ),
  );

  /// The note categories of the school with the account's write rights
  /// (#259): `POST /?module=LVS&file=jqDispatcher_settings&function=`
  /// `getCategories`, with no fields, answered with JSON as text. School
  /// configuration: no pupil. Not the other functions of that file
  /// (`setLastPupil`, `setUserSetting`, ...).
  static const categoryRights = LvsRead(
    method: 'POST',
    path: '/',
    what: 'the write rights of the categories',
    fixedQuery: {
      'module': 'LVS',
      'file': 'jqDispatcher_settings',
      'function': 'getCategories',
    },
  );

  /// The query fields of the results app's reads (#162): the pupil, its
  /// class (`groupId`) and the school year (`startDate`, `endDate`,
  /// `yyyy-MM-dd`).
  static const _resultsQuery = {'pupilId', 'groupId', 'startDate', 'endDate'};

  /// The headers of the results app's reads (#175): its GETs carry
  /// `X-Requested-With: XMLHttpRequest` and `Content-Type:
  /// application/json` (seen in a browser capture). Without them, the LVS
  /// answered a real pupil's configuration with HTTP 500 and Smartschool's
  /// error page (seen live).
  static const resultsHeaders = {
    kXRequestedWith: 'XMLHttpRequest',
    Headers.contentTypeHeader: Headers.jsonContentType,
  };

  /// What the results app may show the account for a pupil (#162):
  /// `GET /LVS/Results/getConfiguration?pupilId&groupId`, with
  /// [resultsHeaders] (#175), as every read of the results app.
  static const resultsConfiguration = LvsRead(
    method: 'GET',
    path: '/LVS/Results/getConfiguration',
    what: "the configuration of the pupil's results",
    queryFields: {'pupilId', 'groupId'},
    headers: resultsHeaders,
  );

  /// The periods of a pupil's results (#162):
  /// `GET /LVS/Results/getperiods?pupilId&groupId&startDate&endDate`.
  static const resultsPeriods = LvsRead(
    method: 'GET',
    path: '/LVS/Results/getperiods',
    what: "the periods of the pupil's results",
    queryFields: _resultsQuery,
    headers: resultsHeaders,
  );

  /// The courses of a pupil's results (#162):
  /// `GET /LVS/Results/getcourses?pupilId&groupId&startDate&endDate`.
  static const resultsCourses = LvsRead(
    method: 'GET',
    path: '/LVS/Results/getcourses',
    what: "the courses of the pupil's results",
    queryFields: _resultsQuery,
    headers: resultsHeaders,
  );

  /// A page of a pupil's evaluations (#162):
  /// `GET /LVS/Results/getevaluationsofuser?pupilId&groupId&pageNumber&`
  /// `itemsOnPage[&courseIds][&periodIds]&startDate&endDate` (the IDs sorted,
  /// comma-separated, as the results app sends them). Not its
  /// `componentIds`, `doesCount` and `isPublished` filters.
  static const evaluations = LvsRead(
    method: 'GET',
    path: '/LVS/Results/getevaluationsofuser',
    what: "the pupil's evaluations",
    queryFields: {
      ..._resultsQuery,
      'pageNumber',
      'itemsOnPage',
      'courseIds',
      'periodIds',
    },
    headers: resultsHeaders,
  );

  /// The feedback on a pupil's results (#162):
  /// `GET /LVS/Results/getfeedback?pupilId&groupId&startDate&endDate`.
  static const resultsFeedback = LvsRead(
    method: 'GET',
    path: '/LVS/Results/getfeedback',
    what: "the feedback on the pupil's results",
    queryFields: _resultsQuery,
    headers: resultsHeaders,
  );

  /// A pupil's reports (#162):
  /// `GET /LVS/Results/getreports?pupilId&groupId&startDate&endDate`.
  static const reports = LvsRead(
    method: 'GET',
    path: '/LVS/Results/getreports',
    what: "the pupil's reports",
    queryFields: _resultsQuery,
    headers: resultsHeaders,
  );

  /// The periods of the support plans of a pupil's class (#163): the LVS's
  /// period menu, `POST /?module=LVS&file=jqDispatcher_settings&function=`
  /// `getLVSspecificTitles` with `groupID`, `pupilID`, `type`, `activeID`,
  /// `color` and `archiveID`. Not the other functions of that file
  /// (`setLastPupil`, `setUserSetting`, ...).
  static const supportPlanPeriods = LvsRead(
    method: 'POST',
    path: '/',
    what: 'the periods of the support plans',
    fixedQuery: {
      'module': 'LVS',
      'file': 'jqDispatcher_settings',
      'function': 'getLVSspecificTitles',
    },
    formFields: {
      'groupID',
      'pupilID',
      'type',
      'activeID',
      'color',
      'archiveID',
    },
  );

  /// A pupil's support plan in a period (#163): the individual plan,
  /// `POST /?module=LVS&file=jqDispatcher_hp&function=getIHP` with
  /// `groupID`, `pupilID`, `periodID` and `exportID`. Not the reads of its
  /// edit flow (`getIHPondersteuningsnood`, `getIHPhoofddoelen`,
  /// `getIHPWerkdoelen`, `getOD_doelstellingen`, ...), nor any `save*`,
  /// `set*`, `add*`, `copy*`, `create*`, `delete*` or `print*`.
  static const supportPlan = LvsRead(
    method: 'POST',
    path: '/',
    what: "the pupil's support plan",
    fixedQuery: {
      'module': 'LVS',
      'file': 'jqDispatcher_hp',
      'function': 'getIHP',
    },
    formFields: {'groupID', 'pupilID', 'periodID', 'exportID'},
  );

  /// A pupil's profile sketch in a period (#163):
  /// `POST /?module=LVS&file=jqDispatcher_hp&function=getProfielSchets` with
  /// `pupilID`, `classID`, `periodID` and `exportID`. Not its versions or
  /// its save (`getProfielSchetsVersions`, `setProfielSchets`).
  static const profileSketch = LvsRead(
    method: 'POST',
    path: '/',
    what: "the pupil's profile sketch",
    fixedQuery: {
      'module': 'LVS',
      'file': 'jqDispatcher_hp',
      'function': 'getProfielSchets',
    },
    formFields: {'pupilID', 'classID', 'periodID', 'exportID'},
  );

  /// A pupil's absences (#164): `POST /LVS/Pupilpresences` with `pupilID`
  /// and `groupID`, the list the file's absences section shows. Not its
  /// charts (`/LVS/Pupilpresencesgraphs`), the class view
  /// (`/LVS/Classpresences`), nor the older route
  /// (`jqDispatcher_presence`, `getPupilPresences`).
  static const absences = LvsRead(
    method: 'POST',
    path: '/LVS/Pupilpresences',
    what: "the pupil's absences",
    formFields: {'pupilID', 'groupID'},
  );

  /// Every request the LVS services may send. Any other is refused with a
  /// [SmartschoolLvsRequestNotAllowedError] before it is sent.
  static final List<LvsRead> reads = List.unmodifiable([
    pupilSearch,
    pupilFile,
    todayStatus,
    tree,
    categoryNotes,
    allNotes,
    noteTemplate,
    categoryRights,
    resultsConfiguration,
    resultsPeriods,
    resultsCourses,
    evaluations,
    resultsFeedback,
    reports,
    supportPlanPeriods,
    supportPlan,
    profileSketch,
    absences,
  ]);

  /// The read of [reads] that a request of [method] to [path] with [query]
  /// and [form] is, or `null` when it is none.
  static LvsRead? readOf(
    String method,
    String path, {
    Map<String, String> query = const {},
    Map<String, String> form = const {},
  }) {
    for (final read in reads) {
      if (read.allows(method, path, query, form)) return read;
    }
    return null;
  }

  // ---------------------------------------------------------------------------
  // Writes (#258)
  // ---------------------------------------------------------------------------

  /// The params of a save and of an edit of a note (#260, #261): what the
  /// web client (`Datacollector.getDataAndSave`) sends, seen live on a test
  /// pupil (2026-12-04). `fixedData` is JSON `{"title", "assignees"}`,
  /// `variableData` JSON of the values by param ID, `bulkPupils` JSON of
  /// the other pupils who get the same note.
  static const _noteParams = {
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
  };

  /// The save of a new note for one pupil (#260): the dispatcher's
  /// `lvs_pupils/savePupilNotes`, with `itemID` `0` (a new note), no other
  /// pupils (`bulkPupils` `[]`) and no assignees, for a pupil, a class and
  /// a category by their IDs; and no attachments of another note to copy or
  /// delete (`filesToCopy`, `filesToDelete` `{}`, #263: its own files go in
  /// `variableData`, as upload directories).
  static const saveNote = LvsWrite(
    what: 'the save of a new note',
    command: LvsCommand(
      subsystem: 'lvs_pupils',
      action: 'savePupilNotes',
      params: _noteParams,
      fixedParams: {
        'itemID': '0',
        'bulkPupils': '[]',
        'filesToDelete': '{}',
        'filesToCopy': '{}',
      },
      checkedParams: {
        'userID': _isId,
        'groupID': _isId,
        'catID': _isId,
        'fixedData': _withoutAssignees,
      },
    ),
  );

  /// The edit of a note (#261): the dispatcher's `lvs_pupils/editPupilNotes`,
  /// with the params of [saveNote], the note's ID in `itemID`, and `bulkEdit`
  /// `0`, the web client's default: its `1` ("save for every pupil" of a
  /// note written for several) would change the other pupils' notes too.
  /// The attachments it removes are in `filesToDelete`, a JSON object of
  /// file IDs and names (#263); it copies none (`filesToCopy` `{}`).
  static const editNote = LvsWrite(
    what: 'the edit of a note',
    command: LvsCommand(
      subsystem: 'lvs_pupils',
      action: 'editPupilNotes',
      params: _noteParams,
      fixedParams: {'bulkEdit': '0', 'bulkPupils': '[]', 'filesToCopy': '{}'},
      checkedParams: {
        'itemID': _isId,
        'userID': _isId,
        'groupID': _isId,
        'catID': _isId,
        'fixedData': _withoutAssignees,
        'filesToDelete': _isFileList,
      },
    ),
  );

  /// The delete of a pupil's note (#262, `LvsService.deleteNote`): the
  /// dispatcher's `lvs_items/delItem` with `itemID`, `itemType` `1` (a
  /// pupil's note; `2` is a class note) and `catID`, answered with
  /// `updateDelItems`. Final: the LVS has no trash for notes.
  static const deleteNote = LvsWrite(
    what: 'the delete of a note',
    command: LvsCommand(
      subsystem: 'lvs_items',
      action: 'delItem',
      params: {'itemID', 'itemType', 'catID'},
      fixedParams: {'itemType': '1'},
      checkedParams: {'itemID': _isId, 'catID': _isId},
    ),
  );

  /// The check of a note's edit lock before an edit (#261), as the web
  /// client sends it when it opens a note for editing: `POST
  /// /?module=LVS&file=jqDispatcher_item&function=checkItemEditor` with the
  /// note's `itemID`, answered with JSON `{"editorExists": 0}`, or `1` with
  /// texts for its dialog when someone else edits the note (seen live,
  /// 2026-12-04). A write: whether the check also takes the lock for the
  /// account was not captured.
  static const noteEditorCheck = LvsWrite.function(
    what: "the check of a note's edit lock",
    fixedQuery: {
      'module': 'LVS',
      'file': 'jqDispatcher_item',
      'function': 'checkItemEditor',
    },
    formFields: {'itemID'},
    checkedForm: {'itemID': _isId},
  );

  /// The take-over of a note's edit lock (#261), as the web client sends it
  /// when its user goes on with the edit of a note someone else edits:
  /// `POST /?module=LVS&file=jqDispatcher_item&function=forceMeAsEditor`
  /// with the note's `itemID`.
  static const noteEditorForce = LvsWrite.function(
    what: "the take-over of a note's edit lock",
    fixedQuery: {
      'module': 'LVS',
      'file': 'jqDispatcher_item',
      'function': 'forceMeAsEditor',
    },
    formFields: {'itemID'},
    checkedForm: {'itemID': _isId},
  );

  /// Every write the LVS services may send (#258, #261). Any other is
  /// refused with a [SmartschoolLvsRequestNotAllowedError] before it is
  /// sent, and so is a write sent as a read.
  static final List<LvsWrite> writes = List.unmodifiable([
    saveNote,
    editNote,
    deleteNote,
    noteEditorCheck,
    noteEditorForce,
  ]);

  /// The write of [writes] that a request of [method] to [path] with [query]
  /// and [form] is, or `null` when it is none.
  static LvsWrite? writeOf(
    String method,
    String path, {
    Map<String, String> query = const {},
    Map<String, String> form = const {},
  }) {
    for (final write in writes) {
      if (write.allows(method, path, query, form)) return write;
    }
    return null;
  }

  /// Whether [value] is an ID: a positive whole number, in digits.
  static bool _isId(String value) => RegExp(r'^[1-9][0-9]*$').hasMatch(value);

  /// Whether [value], the `fixedData` of a write of a note, is a JSON object
  /// of a `title` (a text) and `assignees`, an empty list: the library
  /// assigns a note to no one (#258), which would notify them.
  static bool _withoutAssignees(String value) {
    final Object? data;
    try {
      data = jsonDecode(value);
    } on FormatException {
      return false;
    }
    if (data is! Map || data.length != 2) return false;
    final assignees = data['assignees'];
    return data['title'] is String && assignees is List && assignees.isEmpty;
  }

  /// Whether [value], the `filesToDelete` of an edit of a note (#263), is a
  /// JSON object of file IDs (positive, in digits) to their names (texts):
  /// `{"<file id>": "<file name>"}`, as the web client sends it; `{}` for
  /// none.
  static bool _isFileList(String value) {
    final Object? data;
    try {
      data = jsonDecode(value);
    } on FormatException {
      return false;
    }
    return data is Map &&
        data.entries.every(
          (file) =>
              file.key is String &&
              _isId(file.key as String) &&
              file.value is String,
        );
  }

  /// Sends a GET of [path] with [query], when it is one of [reads], with the
  /// [LvsRead.headers] of that read.
  Future<Response<String>> get(
    String path, {
    Map<String, String> query = const {},
  }) {
    final read = _checkRead('GET', path, query, const {});
    final headers = read.headers;
    return _guarded(
      read,
      query,
      () => _client.getResponse(
        path,
        query: query.isEmpty ? null : query,
        headers: headers.isEmpty ? null : headers,
      ),
    );
  }

  /// Sends a form POST of [form] to [path] with [query], when it is one of
  /// [reads].
  Future<Response<String>> post(
    String path, {
    Map<String, String> query = const {},
    Map<String, String> form = const {},
  }) {
    final read = _checkRead('POST', path, query, form);
    return _guarded(
      read,
      query,
      () => _client.postFormResponse(
        path,
        form,
        query: query.isEmpty ? null : query,
      ),
    );
  }

  /// Sends the command of [read], a read of the XML dispatcher (one with a
  /// [LvsRead.command]), with the params [params], when it is one of
  /// [reads].
  Future<Response<String>> dispatch(LvsRead read, Map<String, String> params) {
    final command = read.command;
    final path = read.path;
    if (command == null || path is! String) {
      throw StateError('${read.what} is not a read of the XML dispatcher.');
    }
    return post(
      path,
      query: read.fixedQuery,
      form: {'command': command.build(params)},
    );
  }

  /// Sends any request, when it is one of [reads]: for the tests of the
  /// allowlist, which try what the services never send (a `PUT`, a
  /// `setLastPupil`).
  Future<Response<String>> send(
    String method,
    String path, {
    Map<String, String> query = const {},
    Map<String, String> form = const {},
  }) async {
    final upper = method.toUpperCase();
    _checkRead(upper, path, query, form);
    return switch (upper) {
      'GET' => get(path, query: query),
      'POST' => post(path, query: query, form: form),
      _ => throw StateError('The LVS wire sends GET and POST only.'),
    };
  }

  /// Sends the command of [write], one of [writes], with the params
  /// [params] (#258), when the command is as [writes] allows it.
  ///
  /// It goes out once: when Smartschool refuses the session for it, it
  /// fails with a [SmartschoolSessionExpiredError], without logging in and
  /// sending it again (a save would make a second note), and the client's
  /// next request logs in first.
  Future<Response<String>> dispatchWrite(
    LvsWrite write,
    Map<String, String> params,
  ) async {
    final command = write.command;
    if (command == null) {
      throw StateError('${write.what} is not a command of the dispatcher.');
    }
    return sendWrite(
      write.path as String,
      query: write.fixedQuery,
      form: {'command': command.build(params)},
    );
  }

  /// Sends a form POST of [form] to [path] with [query], when it is one of
  /// [writes] (#258), once (see [dispatchWrite]): for [dispatchWrite], and
  /// for the tests of the allowlist, which try what the services never send
  /// (a write for other pupils too, with assignees).
  Future<Response<String>> sendWrite(
    String path, {
    Map<String, String> query = const {},
    Map<String, String> form = const {},
  }) async {
    final write = _checkWrite('POST', path, query, form);
    return _guarded(
      write,
      query,
      () => _client.postFormResponse(
        path,
        form,
        query: query.isEmpty ? null : query,
        retryAfterLogin: false,
      ),
    );
  }

  static LvsRead _checkRead(
    String method,
    String path,
    Map<String, String> query,
    Map<String, String> form,
  ) {
    final read = readOf(method, path, query: query, form: form);
    if (read != null) return read;
    throw _notAllowed(method, path, query, form, 'one of its reads');
  }

  static LvsWrite _checkWrite(
    String method,
    String path,
    Map<String, String> query,
    Map<String, String> form,
  ) {
    final write = writeOf(method, path, query: query, form: form);
    if (write != null) return write;
    throw _notAllowed(
      method,
      path,
      query,
      form,
      'one of its writes as it sends them (one note of one pupil: no other '
      'pupils, no assignees)',
    );
  }

  /// The refusal of a request of [method] to [path] with [query] and [form]
  /// that is not [what]. It names the fields and the dispatcher's command,
  /// by its subsystem and action (the library's own words), never a value.
  static SmartschoolLvsRequestNotAllowedError _notAllowed(
    String method,
    String path,
    Map<String, String> query,
    Map<String, String> form,
    String what,
  ) {
    final upper = method.toUpperCase();
    final fields = [...query.keys, ...form.keys];
    final command = LvsCommand.describe(form['command']);
    return SmartschoolLvsRequestNotAllowedError(
      'The LVS service does not send $upper $path'
      '${fields.isEmpty ? '' : ' (with ${fields.join(', ')})'}'
      '${command == null ? '' : ' with the command $command'}: it is not '
      '$what. Nothing was sent.',
      method: upper,
      path: path,
    );
  }

  /// Runs [send], the request of [read] with [query]. The client's errors
  /// for a refused session or a disposed client name the request's URL;
  /// when the query holds a text (the name a pupil search was for), it is
  /// left out of their message (`doc/lvs-privacy.md`, rule 6).
  static Future<Response<String>> _guarded(
    LvsRequest read,
    Map<String, String> query,
    Future<Response<String>> Function() send,
  ) async {
    try {
      return await send();
    } on SmartschoolSessionExpiredError catch (e, stack) {
      final message = _withoutTexts(e.message, read, query);
      if (message == e.message) rethrow;
      Error.throwWithStackTrace(SmartschoolSessionExpiredError(message), stack);
    } on SmartschoolClientDisposedError catch (e, stack) {
      final message = _withoutTexts(e.message, read, query);
      if (message == e.message) rethrow;
      Error.throwWithStackTrace(SmartschoolClientDisposedError(message), stack);
    }
  }

  /// [message] with the value of each free query field of [query] that holds
  /// a text (not a number) replaced by `<field>` where the message names the
  /// request's URL (`searchVal=<searchVal>`).
  static String _withoutTexts(
    String message,
    LvsRequest read,
    Map<String, String> query,
  ) {
    var result = message;
    for (final MapEntry(:key, :value) in query.entries) {
      if (read.fixedQuery.containsKey(key)) continue;
      if (value.isEmpty || RegExp(r'^\d+$').hasMatch(value)) continue;
      result = result.replaceAll(
        RegExp('(?<=[?&])${RegExp.escape(key)}=[^&#\\s]*'),
        '$key=<$key>',
      );
    }
    return result;
  }

  // ---------------------------------------------------------------------------
  // Answers
  // ---------------------------------------------------------------------------

  /// The JSON of [response], the answer to [read]. Throws a
  /// [SmartschoolLvsAccessDeniedError] for a refusal, and a
  /// [SmartschoolLvsError] for an answer that is not JSON. Never quotes the
  /// answer.
  static Object? json(Response<String> response, LvsRequest read) {
    final what = read.what;
    final status = response.statusCode ?? 0;
    final body = _body(response, read);
    if (body.startsWith('<')) {
      throw SmartschoolLvsError(
        'The LVS answered $what with an HTML page instead of data.',
        statusCode: status,
      );
    }
    try {
      return jsonDecode(body);
    } on FormatException catch (e) {
      throw SmartschoolLvsError(
        'The LVS answered $what with something that is not JSON.',
        statusCode: status,
        cause: e,
      );
    }
  }

  /// Checks [response], the answer to [request] whose content the service
  /// does not read (#261: the take-over of a note's edit lock, whose answer
  /// was not captured). Throws a [SmartschoolLvsAccessDeniedError] for a
  /// refusal (as [json]) and a [SmartschoolLvsError] for another status than
  /// `200`; any answer with `200` is taken, an empty one too. Never quotes
  /// the answer.
  static void accepted(Response<String> response, LvsRequest request) {
    final status = response.statusCode ?? 0;
    final body = (response.data ?? '').trim().toLowerCase();
    if (status == 200 && !_sentToStartPage(response) && body != _noAccess) {
      return;
    }
    _body(response, request);
  }

  /// The data of the action [answer] in [response], the XML dispatcher's
  /// answer to [read] (#161): the one element in its `<data>`, whose
  /// children the web client reads by position.
  ///
  /// The answer is (seen live):
  ///
  /// ```text
  /// <server><response><status>ok</status><actions><action>
  ///   <subsystem>…</subsystem><command>[answer]</command><data>…</data>
  /// </action>…</actions></response></server>
  /// ```
  ///
  /// Throws a
  /// [SmartschoolLvsAccessDeniedError] for a refusal (as [json]), and a
  /// [SmartschoolLvsError] for an answer that is not XML, a `status` other
  /// than `ok` (the answer's `message` in [SmartschoolLvsError.cause]), and
  /// an answer without the action. Never quotes the answer.
  static XmlElement dispatcherContent(
    Response<String> response,
    LvsRequest read, {
    required String answer,
  }) => dispatcherContents(response, read, answer: answer).first;

  /// The data of every action [answer] in [response], in their order, as
  /// [dispatcherContent] reads the first (#259): the dispatcher answers each
  /// command of a request in a `<response>` of its own, so an answer to one
  /// command holds one. Throws as [dispatcherContent]; never empty.
  static List<XmlElement> dispatcherContents(
    Response<String> response,
    LvsRequest read, {
    required String answer,
  }) {
    final what = read.what;
    final status = response.statusCode ?? 0;
    final body = _body(response, read);
    if (isHtmlAnswer(body)) {
      throw SmartschoolLvsError(
        'The LVS answered $what with an HTML page instead of data.',
        statusCode: status,
      );
    }
    final XmlDocument document;
    try {
      document = XmlDocument.parse(body);
    } on XmlException catch (e) {
      throw SmartschoolLvsError(
        'The LVS answered $what with something that is not well-formed XML.',
        statusCode: status,
        cause: e,
      );
    }
    final server = document.childElements.singleOrNull;
    if (server == null || server.name.local != 'server') {
      throw unknownShape(read, 'no <server>');
    }
    final contents = <XmlElement>[];
    for (final reply in server.childElements) {
      if (reply.name.local != 'response') continue;
      final state = reply.getElement('status')?.innerText.trim();
      if (state != 'ok') {
        throw SmartschoolLvsError(
          'The LVS answered $what with an error (its status is not "ok").',
          statusCode: status,
          cause: reply.getElement('message')?.innerText.trim(),
        );
      }
      final actions = reply.getElement('actions')?.childElements ?? const [];
      for (final action in actions) {
        final parts = action.childElements.toList();
        if (parts.length < 3 || parts[1].innerText.trim() != answer) continue;
        final content = parts[2].childElements.toList();
        if (content.length != 1) {
          throw unknownShape(read, 'the data of $answer is not one element');
        }
        contents.add(content.single);
      }
    }
    if (contents.isEmpty) throw unknownShape(read, 'no $answer action');
    return contents;
  }

  /// The body of [response], the answer to [read], trimmed. Throws a
  /// [SmartschoolLvsAccessDeniedError] for a refusal (HTTP `403`, a
  /// redirect to Smartschool's start page, or the text `geen toegang`), and
  /// a [SmartschoolLvsError] for another status than `200` and an empty
  /// answer.
  /// The LVS's whole answer to a read it refuses to a pupil account, as
  /// text (#168).
  static const _noAccess = 'geen toegang';

  static String _body(Response<String> response, LvsRequest read) {
    final what = read.what;
    final status = response.statusCode ?? 0;
    if (status == 403) {
      throw SmartschoolLvsAccessDeniedError(
        'The LVS refused $what to the account (HTTP 403).',
        statusCode: status,
      );
    }
    if (_sentToStartPage(response)) {
      throw SmartschoolLvsAccessDeniedError(
        "The LVS refused $what to the account: it sent the request on to "
        "Smartschool's start page.",
        statusCode: status,
      );
    }
    if (status != 200) {
      throw SmartschoolLvsError(
        'The LVS answered $what with HTTP $status.',
        statusCode: status,
      );
    }
    final body = (response.data ?? '').trim();
    // "No access": the LVS's answer to the support plan reads of a pupil
    // account (getIHP, getProfielSchets), HTTP 200 and this text alone
    // (seen live, #168).
    if (body.toLowerCase() == _noAccess) {
      throw SmartschoolLvsAccessDeniedError(
        'The LVS refused $what to the account: it answered "no access".',
        statusCode: status,
      );
    }
    if (body.isEmpty) {
      throw SmartschoolLvsError(
        'The LVS answered $what with an empty answer.',
        statusCode: status,
      );
    }
    return body;
  }

  /// Whether [response] sends its request on to Smartschool's start page,
  /// `/?module=Homepage` on the same host, as Skore does for an account
  /// without its rights (#91): a GET that the client followed there, or the
  /// redirect itself (the client does not follow one after a POST).
  static bool _sentToStartPage(Response<String> response) {
    final request = response.requestOptions.uri;
    final status = response.statusCode ?? 0;
    final location = Uri.tryParse(
      response.headers.value('location')?.trim() ?? '',
    );
    final Uri target;
    if (status >= 300 && status < 400 && location != null) {
      target = request.resolveUri(location);
    } else if (response.redirects.isNotEmpty) {
      target = request.resolveUri(response.realUri);
    } else {
      return false;
    }
    return target.host == request.host &&
        (target.path == '/' || target.path.isEmpty) &&
        target.queryParameters['module'] == 'Homepage';
  }

  // ---------------------------------------------------------------------------
  // Values
  // ---------------------------------------------------------------------------

  /// The [SmartschoolLvsError] for an answer to [read] in a shape the
  /// service does not recognise; [where] names the field, never its value.
  static SmartschoolLvsError unknownShape(LvsRequest read, String where) =>
      SmartschoolLvsError(
        'The LVS answered ${read.what} in a shape the service does not '
        'recognise: $where.',
        statusCode: 200,
      );

  /// [value] as an ID: an int, or a string of digits; `null` for anything
  /// else.
  static int? tryId(Object? value) => switch (value) {
    int() => value,
    String() when RegExp(r'^\s*-?\d+\s*$').hasMatch(value) => int.parse(
      value.trim(),
    ),
    _ => null,
  };

  /// [value] as a flag: a `bool`, `0`/`1`, or `"0"`/`"1"`/`"true"`/
  /// `"false"`; `null` for anything else.
  static bool? tryFlag(Object? value) => switch (value) {
    bool() => value,
    int() when value == 0 || value == 1 => value == 1,
    String() when const {'0', '1', 'true', 'false'}.contains(value) =>
      value == '1' || value == 'true',
    _ => null,
  };

  /// The plain text of [html], with its lines as the web client shows them
  /// (#171): without its tags, its entities decoded; a line break (`<br>`)
  /// and each block element ([_blocks]: a paragraph, a heading, an item of a
  /// list, a row of a table, ...) start a new line (`\n`), and the cells of
  /// a row are apart; within a line, its white space (line breaks of the
  /// source too, as in HTML) collapsed to single spaces. No empty lines, and
  /// nothing before or after. Inline elements (`<b>`, `<span>`, ...) split
  /// nothing: `<b>Jan</b>ssens` is `Janssens`.
  static String plainText(String html) {
    if (!html.contains('<') && !html.contains('&')) {
      return html.replaceAll(_whiteSpace, ' ').trim();
    }
    final text = StringBuffer();
    void write(html_dom.Node node) {
      for (final child in node.nodes) {
        if (child is html_dom.Text) {
          // Its own line breaks are white space: only the HTML's make lines.
          text.write(child.data.replaceAll(_whiteSpace, ' '));
        } else if (child is html_dom.Element) {
          final name = child.localName;
          if (name == 'br') {
            text.write('\n');
          } else if (_blocks.contains(name)) {
            text.write('\n');
            write(child);
            text.write('\n');
          } else {
            write(child);
            if (name == 'td' || name == 'th') text.write(' ');
          }
        }
      }
    }

    write(html_parser.parseFragment(html));
    return text
        .toString()
        .split('\n')
        .map((line) => line.replaceAll(_whiteSpace, ' ').trim())
        .where((line) => line.isNotEmpty)
        .join('\n');
  }

  static final _whiteSpace = RegExp(r'\s+');

  /// The elements that [plainText] puts on lines of their own: HTML's block
  /// elements.
  static const _blocks = {
    'p', 'div', 'pre', 'blockquote', 'center', 'address', 'hr', // blocks
    'h1', 'h2', 'h3', 'h4', 'h5', 'h6', // headings
    'ul', 'ol', 'li', 'dl', 'dt', 'dd', // lists
    'table', 'caption', 'thead', 'tbody', 'tfoot', 'tr', // tables
    'section', 'article', 'aside', 'nav', 'main', 'header', 'footer', // parts
    'figure', 'figcaption', 'details', 'summary', 'dialog', // more parts
    'form', 'fieldset', 'legend', // forms
  };
}
