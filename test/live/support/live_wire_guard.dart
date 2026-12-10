// The wire-level guard of the live suite (#57).
//
// The live suite sends real messages, so it may send them to the own account
// only: the account of credentials.yml, in To, CC or BCC, never a group. The
// tests ask for nothing else, but a bug in the library or in a test could
// still register another recipient on a compose form (a reply form comes
// with its recipients registered on it already, #26, #42). So the live
// client gets this Dio interceptor, the last one, which sees every request as
// it goes out and every answer as it comes in, and refuses what the live
// suite may not do before it is sent:
// - a request to another host than the one of credentials.yml;
// - registering anyone but the own account on a compose form
//   (`addUserToSelected`), or an answer that registers anyone else;
// - a recipient search (`searchUsers` without a `function`,
//   MessagesService.searchRecipientsForCompose, #97) on a compose form that
//   was not loaded through the guard, or with another selection (`xml`)
//   than the empty one the library sends. A search only reads: it registers
//   no one on the form;
// - any GET to the recipient search (`searchUsers`) but the switch of the
//   account's setting "Toon personen van andere scholen" (`changesgr`, with
//   `val` `0` or `1` and no other field), which
//   MessagesService.searchRecipientsForCompose sends with
//   `includeOtherSchools` and sets back after its searches (#238). Of every
//   other GET the guard checks the host only: the switch changes the
//   account, the other GETs of the live suite read;
// - submitting a compose form that has anyone but the own account
//   registered, that stores the message in the LVS or schedules it, whose
//   subject lacks the run's tag, or that replies to a message the run did not
//   send to the own account only;
// - a `quick delete` (MessagesService.moveToTrash), of any ID, 0 included:
//   it names no box, Smartschool acts on whichever copy of the ID its own
//   session state points to, and one of a copy in the trash deletes it for
//   good (#19). Smartschool once answered a `quick delete` of ID 0, which
//   names no message, as one in the trash (#61);
// - moving a copy of a message to the trash with `quickmove messages`
//   (MessagesService.moveToTrashFrom, which names the box of the copy, #60)
//   unless it is a copy of a message this run sent: one that Smartschool
//   listed in that box, or in the archive folder of the inbox
//   (`message list`), with the run's subject, and that the run checked
//   there; a second move of a copy, whichever folder it is in; and a move
//   out of another box than the inbox or the sent box, out of a folder other
//   than the archive folder that Smartschool's folder tree (`requestmovelist`,
//   #141) or Messages page names (#64), or to another box than the trash. So
//   the run moves no ID it did not send, 0 included (#61);
// - moving a message to the archive (MessagesService.moveToArchive) unless
//   it is the inbox copy of a message this run sent, listed in the inbox
//   with the run's subject and checked there, one per request; a second
//   archive move of a message, and one of a copy the run moved to the trash
//   (#64);
// - changing the read state or the flag of a message (`mark message read`,
//   `mark message unread`, `save msglabel`: MessagesService.markRead,
//   markUnread, setLabel) unless it is the inbox copy of a message this run
//   sent, listed in the inbox or in its archive folder with the run's subject
//   and checked there, and not moved to the trash; and one in a folder of the
//   inbox other than the archive folder (#94);
// - any POST to the pupil tracking system (LVS, `/LVS/` and
//   `/?module=LVS`) but the reads that LvsService sends: a pupil's
//   attendance today (`/LVS/Pupilxhr/getStatusInfo` with `pupilID`) and the
//   root of the left tree (`file=treeBuilder`, without a `function`, with
//   `id` 0: the classes, no pupil) (#160); and, to its XML dispatcher
//   (`file=dispatcher`), a request of one command, the notes of a category
//   (`lvs_cats/getUserCatItems`) or all of a pupil's file
//   (`lvs_pupils/getUserData`), with the params LvsService sends and no
//   other (#161), or the template of a category (`lvs_cats/getCatParams`
//   with `catID`) (#259); and, to its JSON dispatchers, the support plan
//   reads (`jqDispatcher_hp` `getIHP` and `getProfielSchets`, and
//   `jqDispatcher_settings` `getLVSspecificTitles`), with their own form
//   fields and no other, but none of the plans' edit flow
//   (`getIHPondersteuningsnood`, `getOD_doelstellingen`,
//   `/LVS/Handelingsplannen/checkSyntheseEditor`, every `save*`, `set*`)
//   (#163), and the write rights of the categories (`jqDispatcher_settings`
//   `getCategories`, with no fields) (#259); and a pupil's absences
//   (`/LVS/Pupilpresences` with `pupilID` and `groupID`), but not their
//   charts (`Pupilpresencesgraphs`) (#164).
//   The LVS has writes next to its reads (`setLastPupil`, the
//   "viewed" flags, `changeItemViewStatus` on the same dispatcher,
//   `saveKeyword`, ...), and the live suite changes nothing there but the
//   notes of the test pupil (below); its GETs
//   (the pupil search, a pupil's file, and the results app's reads,
//   `/LVS/Results/*`, #162) went out already, and it sends no PUT
//   (`PUT /LVS/Message`, `PUT /LVS/Watch`) anywhere;
// - any write of an LVS note (#258) but those of the run on the test pupil
//   that the developer names in the environment (lvsWritePupil,
//   support/lvs_write_pupil.dart; doc/lvs-privacy.md, "Writes"), and only
//   once a pupil search for its text, through the guard, answered that one
//   pupil and no other, in its class, as every search for it in the run did.
//   To the XML dispatcher, as a request of one command: the save of a new
//   note (`lvs_pupils/savePupilNotes`) for that pupil and class (`userID`,
//   `groupID`), with `itemID` `0`, no other pupils (`bulkPupils` `[]`), no
//   assignees (`fixedData` `{"title", "assignees": []}`), a title that
//   starts with "dartschool test <run tag>", no attachments of another note
//   (`filesToCopy`, `filesToDelete` `{}`) and `refreshPupilNotes` `0`, whose
//   short answer (`showStartPage`) names the new note, at most
//   maxLvsNoteSaves of them; the edit of a note the run wrote
//   (`lvs_pupils/editPupilNotes`), as a save but with the note's ID, its
//   category and `bulkEdit` `0`, copying no attachments (`filesToCopy`
//   `{}`) and removing only files the live suite made (`filesToDelete`
//   `{"<file id>": "<file name>"}`, each name starting with liveFilePrefix,
//   #263); a save and an edit carry an upload directory in `variableData`
//   (the files of an attachment field, #263) only when it was handed out
//   through the guard and not yet taken, and take it (no upload into it
//   after the write, and no other write with it: a second time adds its
//   files again); and the delete of one (`lvs_items/delItem`,
//   `itemType` `1`, its category); and, to the LVS's `jqDispatcher_item`,
//   the check and the take-over of the edit lock of a note the run wrote
//   (`checkItemEditor`, `forceMeAsEditor`, with its `itemID` alone, #261),
//   but not its release (`deleteEditor`). The notes the run wrote are those
//   the LVS answered its saves and edits with (an edit gives a note a new ID,
//   #261: the old one goes), and, once a save went out, those that a read
//   of the test pupil's notes of a category (`getUserCatItems`) lists with a
//   title after the run: a note whose edit the guard could not read, so
//   that the run can still delete it. A delete the LVS answered (`check` 1)
//   takes the note off. Never a write of another pupil's note, of a note of
//   the test pupil that the run did not write, nor any other write of the
//   LVS;
// - any request to the Presence module but its three POSTs that only read,
//   `getConfig`, `getAllCodes` and `getClass` (PresenceService.getConfig,
//   getAllCodes and getClassPupils, #104, #105): the live suite changes no
//   presence, so a save of presences (`savePupilsPresences`: setLate,
//   setPresent) never goes out;
// - any POST to the Skore module but its RPC reads: `getTeachers` of
//   `owners.php` and `getCourses` of `rapportbeheer/rpc/data.php`
//   (SkoreService.getTeachers, getGradebookShares and checkAccess, #91),
//   and `getNavigation`, `init`, `getGradebookContext`, `getEvaluations`,
//   `getNewEvalDialogBox`, `getPosComponents`, `accessableList` and
//   `getReportsResults` of `gradebook/rpc.php` (SkoreGradebookService, the
//   teacher's own gradebooks, #148, #149, those shared with them, #191, a
//   report period, #195, and the reads of createEvaluation, #150, of
//   saveGrade and saveGrades, #151, and of saveReportComment, #195, and
//   clearReportComment, #203, whose saves `saveEvaluation`, `saveGrade` and
//   `saveType` never go out); and
//   any POST to Skore's REST API (`/skore/`,
//   whose GET of a pupil's feedback SkoreGradebookService.getFeedback sends,
//   #149, and whose POSTs write feedback, as saveFeedback does, #152): the
//   live suite changes nothing in Skore, which drives the school's grading
//   and has no test instance, and these services also hold methods that
//   write, delete, lock or publish (saveOwner, saveShared, deleteTeacher,
//   saveEvaluation, saveGrade, deleteEvaluation, setPublicProp, ...);
// - any POST to the planner but its lookup of a calendar by ID
//   (`quick-search/planner/start`, PlannerService.getCalendar, #127) and
//   its list of planned lesson clusters (`planned-lesson-clusters/list`,
//   PlannerService.getPlannedLessonClusters, #230), which only read; and,
//   for the opt-in live test of #230, the plan of a lesson cluster the run
//   made (`planned-lesson-clusters/`, PlannerService.planLessonCluster) for
//   groups, over at most a week of whole days that starts at least
//   minPlanAheadDays from today, not across courses, without users, at most
//   maxPlannedLessonClusters of them, and the move to the trash of a
//   planned cluster the run made (`planned-lesson-clusters/{platformId}/
//   {id}/trash`), until Smartschool answered it; and, for the opt-in live
//   test of #266, the create of a private appointment named after the run
//   (`planned-meetings/`, PlannerService.planMeeting) in the own calendar
//   only, without participants, organisers, courses, reservations, weblinks
//   or repeats, with no locations but a text location after the run and a
//   room the run checked was free (allowMeetingRoom, #268), over at most a
//   week that starts at least minPlanAheadDays from today, at most
//   maxPlannedMeetings of them, and the rename (to a name after the run),
//   the change of the public info, the reschedule (as far ahead), the change
//   of the locations (to such locations, #268) and the move to the trash of
//   an appointment the run made (`planned-meetings/{platformId}/{id}/
//   rename`, `change-public-info`, `reschedule`, `change-locations`,
//   `trash`), until Smartschool answered its trash; and, for the opt-in live test of #267, the create
//   of an own to-do named after the run (`planned-to-dos/`,
//   PlannerService.addToDo), without organisers, participants, courses,
//   reservations or weblinks, over at most a week that starts at least
//   minPlanAheadDays from today, at most maxPlannedToDos of them, and the
//   mark as done and not done (no body), the rename (to a name after the
//   run), the change of the public info and the move to the trash of a
//   to-do the run made (`planned-to-dos/{platformId}/{id}/resolve`,
//   `unresolve`, `rename`, `change-public-info`, `trash`), until Smartschool
//   answered its trash: never its pin, its colour or the user's to-do
//   settings (`change-user-color`, `user-settings/save/todo`). The live
//   suite changes nothing else in the planner, whose POSTs also fill and
//   clear lesson hours, add assignments, invite participants to an
//   appointment and move a whole period to the trash;
// - any POST to the goal selector (`/goal/`) but its naming of a selection
//   of goals (`goal/selector/api/v1/leerplannen/{location}/{date}` with
//   `"isView": true`, GoalService.resolve, #222), which only reads: never a
//   curriculum marked as a favourite or the selector's settings saved;
// - any POST to Smartschool's user picker (`/?module=Userselect&file=
//   dispatcher`) but the read of the selection of an own group's members
//   (`userSelect` / `get Items Selected`, with only a `usc` of
//   `mygroups_{id}`, MyGroupsService.members, #251), and, for the opt-in
//   live test of #253, the new selection of the members of the run's own
//   group (`confirm Selection`, with only its `usc` and an `xml` of no
//   item or one: the own account, type `U`, with its platform). Never a
//   `confirm Selection` of another group, nor one that names anyone but the
//   own account; and of the member writes of #253 besides, only those of
//   the run's own group: the post of its members form
//   (`function=users&mID={id}`, `_csrf_token`, `store` `1` and an empty
//   `mID` only), which saves the selection, and the removal of the own
//   account from it (`/Profile/Mygroups/deleteUser`, `userID` and
//   `groupID` only), while the last list of own groups has the group (see
//   below). So the run's group never has another member than the own
//   account. And any request
//   to "Mijn groepen" (`/?module=Profile&file=mygroups`) but the list of
//   own groups, a group's members page (`function=users`), and, for the
//   opt-in live test of #252, the writes of MyGroupsService on the run's
//   own group: the form for a new group (`function=addedit`) and its save
//   (a POST of `_csrf_token`, `store` `1`, `name` and `desc` only), named
//   after the run ("dartschool test <run tag>"), while the run may still
//   create one (maxMyGroupCreates); and, of a group the run made (one that
//   a list of own groups Smartschool answered names after the run, once a
//   create went out) and that the last list Smartschool answered still
//   has, its edit form (`function=addedit&mID={id}`), its save (as the
//   create, a name after the run) and its delete (`function=delete&mID=
//   {id}`, a GET that deletes the group). Never a write of another own
//   group, and no delete of a group that the last list no longer has;
// - any Intradesk POST but the writes of IntradeskService that the live
//   suite tries (#128), and those only in the Intradesk folder it may write
//   in: "tests" in "2. SMA" at the root, as Smartschool's listings name it
//   and the run allows it (allowIntradeskFolder), or a folder the run made
//   there. So: the create of a folder (not a confidential one) or a weblink
//   in such a folder, named after the run ("dartschool test <run tag>");
//   taking an upload directory into such a folder (`files/upload`), once
//   per directory (a second time adds its files again), and only a
//   directory Smartschool handed out through the guard
//   (`get-upload-directory`); and the move to the trash of an item the run
//   made, of its kind, until Smartschool answered one for it. To see how
//   Intradesk answers an ID it has no such item for (#133), also the move
//   to the trash of an item the run made as another kind, once, when the
//   run allows it (allowIntradeskTrashAs) and before it moved the item to
//   the trash; and that of a made-up ID that the guard made up itself
//   (newMadeUpIntradeskId), a random UUID that names no item, once per
//   kind. Never a rename, move, copy or restore, and never a DELETE
//   (deleted for good);
// - any request to the Lesfiches module (`/lesson-content/`) that writes,
//   but those of LessonContentService that the live suite tries (#129), and
//   those only for lesfiches the run made itself, in the own library (a
//   create makes a lesfiche there; nothing else does): the create of a
//   lesson or an assignment named after the run ("[dartschool test] <run
//   tag> ..."), without partner weblinks, deeplinks, mini-DB items or a
//   lesfiche it continues, with labels only as the library sends them
//   (#228: each `{identifier, id, type, text, color, isVisible}` with the
//   `userId` of an own label, the label's ID, or the `platformId` of a
//   school one), with learning goals only as the library
//   sends them (#223: `{id, goalId, leerplanId, type}`, `goalId` the same as
//   the UUID `id`), with at most one upload directory
//   handed out through the guard and not yet taken; on a lesfiche the run
//   made (as Smartschool answered its create) and did not move to the
//   trash: a rename to a name after the run, a change of its icon, info,
//   courses or visibility, a change of its goals (`change-goals`, #223,
//   goals as in the create) or of its labels (`change-labels`, #228, labels
//   as in the create), the add or change of a weblink, the take of an
//   upload directory as above, the change of an attachment's visibility,
//   and the DELETE of one of its weblinks or attachments (the only DELETE
//   the live suite sends); the duplicate (`lesson-content/duplicate/bulk`,
//   #227) of such lesfiches, each copy counted as a create, whose copies
//   (as Smartschool answered) count as made by the run; the move to the
//   trash (`lesson-content/trash/bulk`) of lesfiches the run made, of their
//   kind, until Smartschool answered one for them; and the restore
//   (`lesson-content/restore/bulk`, #227) of lesfiches the run made and
//   moved to the trash, after which they may be written again. Never a
//   share, a merge or conversion, and never `lesson-content/delete/bulk`
//   (deleted for good). Of the year plans (`teaching-assignments`, #229):
//   the create of a teaching assignment named after the run, with the
//   content filter `all` or `none` and no labels, courses, assignment
//   types, collaborators or publication, at most
//   maxTeachingAssignmentCreates of them; in a teaching assignment the run
//   made (as Smartschool answered its create) and did not delete, the
//   create of a lesson cluster named after the run, at most
//   maxLessonClusterCreates; in a cluster the run made, the add of a title
//   named after the run, of lesfiches the run made and did not move to the
//   trash (`lesson-content-from-teaching-assignment`), and a change of its
//   goals (goals as in the create of a lesfiche); and the DELETE of a
//   teaching assignment the run made, once. Never a share, an export or
//   import, a rename, reorder or removal in it;
// - any request to the labels module (`/labels/`) that writes, but the
//   create of an own label (`POST /labels/api/v1/user-labels/{userId}`,
//   #228, `{text, color, isVisible}` only) whose text starts with the run's
//   tag ("[dartschool test] <run tag>"), at most maxLabelCreates of them,
//   and the DELETE (`/labels/api/v1/user/{id}`) of a label the run made, as
//   Smartschool answered its create, once. Never a change of a label, nor
//   the create or removal of any other;
// - an upload (`/Upload/Upload/Index`) into another directory than the one
//   of a compose form loaded through the guard or one handed out through it
//   and not yet taken into Intradesk, a lesfiche or an LVS note, or of a
//   file the live suite did not make;
// - any other request that changes something, and a second login.
//
// A refused request fails the test that sent it, as forbidRealNetwork() does
// (test/support/no_network.dart), whatever the library makes of the error.
//
// It also keeps every answer to an XML command that is not XML, such as the
// HTML page that Smartschool answered a `message list` with once (#106), and
// prints what the page is when the test fails: its status, whether it is the
// login page, its title and main heading, and the start of its text, without
// its scripts and forms (SmartschoolUnexpectedPageError.fromPage). It lets
// such an answer through: the library reports it.
import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter_smartschool/flutter_smartschool.dart';
import 'package:flutter_smartschool/src/xml_interface.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:test/test.dart';
import 'package:xml/xml.dart';

import 'lvs_write_pupil.dart';

/// The start of the subject of every message the live suite sends, before
/// the run's tag (a reply's subject starts with `Re: ` before it).
const liveSubjectPrefix = '[dartschool test]';

/// The start of the name of every file the live suite attaches or uploads.
const liveFilePrefix = 'dartschool-test-';

/// The start of the name of every folder and weblink the live suite adds to
/// Intradesk (#128), before the run's tag.
const liveIntradeskPrefix = 'dartschool test';

/// The Intradesk folder the live suite may write in (#128): `tests`, in the
/// folder `2. SMA` at the root, as (parent, folder).
const liveIntradeskFolder = ('2. SMA', 'tests');

/// The start of the name of every lesfiche the live suite makes (#129),
/// before the run's tag: the same as the subject of its messages.
const liveLessonContentPrefix = liveSubjectPrefix;

/// The start of the name of the own mail group the live suite makes (#252),
/// before the run's tag.
const liveMyGroupPrefix = 'dartschool test';

/// The start of the title of every LVS note the live suite writes for the
/// test pupil (#258), before the run's tag.
const liveLvsNotePrefix = 'dartschool test';

/// A request that [LiveWireGuard] did not let out, or an answer it did not
/// let through.
class LiveGuardViolation implements Exception {
  LiveGuardViolation(this.message);

  final String message;

  @override
  String toString() => 'LiveGuardViolation: $message';
}

/// Lets out only what the live suite may send (see the top of this file).
///
/// Add it to the live client's `dio` as its last interceptor, before the
/// first request, and set [own] before the first send. Until then, it
/// refuses every request that registers a recipient or sends a message.
class LiveWireGuard extends Interceptor {
  LiveWireGuard({
    required this.host,
    required this.runTag,
    // One per message of messages_live_test.dart: seven sends, and the
    // read-receipt one, which throws before any request (#43).
    this.maxSubmits = 8,
    // The creates of intradesk_write_live_test.dart: two folders, a weblink
    // and an upload (#128).
    this.maxIntradeskCreates = 6,
    // The creates of lesson_content_write_live_test.dart: a lesson and an
    // assignment (#129); of lesson_content_reuse_live_test.dart, a lesson
    // and its copy (#227).
    this.maxLessonContentCreates = 2,
    // The own label of lesson_content_labels_live_test.dart (#228).
    this.maxLabelCreates = 1,
    // The teaching assignment and its cluster of
    // teaching_assignment_live_test.dart (#229).
    this.maxTeachingAssignmentCreates = 1,
    this.maxLessonClusterCreates = 1,
    // The planned cluster of planner_lesson_cluster_live_test.dart (#230).
    this.maxPlannedLessonClusters = 1,
    this.minPlanAheadDays = 28,
    // The own appointment of planner_meeting_live_test.dart (#266).
    this.maxPlannedMeetings = 1,
    // The own to-do of planner_todo_live_test.dart (#267).
    this.maxPlannedToDos = 1,
    // The own mail group of my_groups_write_live_test.dart (#252).
    this.maxMyGroupCreates = 1,
    // The test pupil of the LVS writes, as the developer names it in the
    // environment (LiveRun.start, #258): without it, no LVS write goes out.
    this.lvsWritePupil,
    // The notes the LVS write tests save (#260, #263; #258 saves none).
    this.maxLvsNoteSaves = 3,
    void Function(LiveGuardViolation violation)? onViolation,
  }) : _onViolation = onViolation ?? _failTest;

  /// The host of credentials.yml: the only one requests may go to.
  final String host;

  /// The tag of this run, which every subject carries.
  final String runTag;

  /// How many messages the run may send at most.
  final int maxSubmits;

  /// How many Intradesk creates (a folder, a weblink, an upload) the run may
  /// send at most (#128).
  final int maxIntradeskCreates;

  /// How many lesfiches the run may make at most (#129).
  final int maxLessonContentCreates;

  /// How many own labels the run may make at most (#228).
  final int maxLabelCreates;

  /// How many teaching assignments the run may make at most (#229).
  final int maxTeachingAssignmentCreates;

  /// How many lesson clusters the run may make at most (#229).
  final int maxLessonClusterCreates;

  /// How many lesson clusters the run may plan at most (#230).
  final int maxPlannedLessonClusters;

  /// How many days from today a planned lesson cluster must start at least
  /// (#230): pupils see the moments of a planned cluster, so the run plans
  /// in a week far ahead. An own appointment (#266) and an own to-do (#267)
  /// of the run start as far ahead.
  final int minPlanAheadDays;

  /// How many own appointments the run may plan at most (#266).
  final int maxPlannedMeetings;

  /// How many own to-do's the run may add at most (#267).
  final int maxPlannedToDos;

  /// How many own mail groups the run may make at most (#252).
  final int maxMyGroupCreates;

  /// The test pupil the run may write LVS notes for, as the developer named
  /// it in the environment (#258); `null`: no LVS write goes out.
  final LvsWritePupil? lvsWritePupil;

  /// How many new LVS notes the run may save at most (#258).
  final int maxLvsNoteSaves;

  final void Function(LiveGuardViolation violation) _onViolation;

  /// Fails the test that runs, also when the code under test catches the
  /// error the request fails with.
  static void _failTest(LiveGuardViolation violation) =>
      registerException(violation, StackTrace.current);

  /// Every violation so far, in order.
  final List<LiveGuardViolation> violations = [];

  /// How many requests the guard let out.
  int requestsSent = 0;

  /// How many messages (submits of a compose form) it let out.
  int submits = 0;

  /// How many recipient searches it let out (#97).
  int searches = 0;

  /// How many switches of the setting "Toon personen van andere scholen"
  /// (`changesgr`) it let out (#238).
  int otherSchoolsSwitches = 0;

  /// What the last answer to a recipient search said of the setting "Toon
  /// personen van andere scholen" (#238): `true` when its `<dosgrsearch>`
  /// was `1`, `false` for `0`, `null` before the first search or when the
  /// answer said neither. The setting is the account's: a live test reads
  /// it here to check that a search left it as it was found.
  bool? otherSchoolsOn;

  /// How many Intradesk creates it let out (#128).
  int intradeskCreates = 0;

  /// How many lesfiche creates it let out (#129).
  int lessonContentCreates = 0;

  /// How many creates of an own label it let out (#228).
  int labelCreates = 0;

  /// How many creates of a teaching assignment it let out (#229).
  int teachingAssignmentCreates = 0;

  /// How many creates of a lesson cluster it let out (#229).
  int lessonClusterCreates = 0;

  /// How many plans of a lesson cluster it let out (#230).
  int plannedLessonClusters = 0;

  /// How many creates of an own appointment it let out (#266).
  int plannedMeetings = 0;

  /// How many creates of an own to-do it let out (#267).
  int plannedToDos = 0;

  /// How many creates of an own mail group it let out (#252).
  int myGroupCreates = 0;

  /// How many new selections of the members of the run's own group (the
  /// member picker's `confirm Selection`) it let out (#253).
  int myGroupSelections = 0;

  /// How many posts of the members form of the run's own group, which save
  /// the selection, it let out (#253).
  int myGroupMemberSaves = 0;

  /// How many removals of a member from the run's own group it let out
  /// (#253).
  int myGroupMemberRemovals = 0;

  /// The own mail groups of the last list of own groups that Smartschool
  /// answered through the guard, by ID, with their names (#252): the list,
  /// the list after a save, and the answer to a delete.
  final Map<int, String> _myGroupsListed = {};

  /// The own mail groups the run made (#252): those that a list of own
  /// groups names after the run, once a create went out. The run's tag is
  /// new for every run, so no other group has such a name.
  final Set<int> _runMyGroups = {};

  /// How many saves of a new LVS note it let out (#258).
  int lvsNoteSaves = 0;

  /// How many edits of an LVS note it let out (#258).
  int lvsNoteEdits = 0;

  /// How many deletes of an LVS note it let out (#258).
  int lvsNoteDeletes = 0;

  /// How many checks and take-overs of the edit lock of an LVS note it let
  /// out (#261).
  int lvsNoteLocks = 0;

  /// What the LVS's pupil searches for the text of [lvsWritePupil] answered
  /// through the guard (#258): the one pupil of each answer, as (pupil ID,
  /// class ID), or `null` for an answer that named no pupil, several, or
  /// none the guard could read.
  final Set<(int, int)?> _lvsWriteSearches = {};

  /// The test pupil the run may write LVS notes for (#258): the one pupil
  /// that every pupil search for the text of [lvsWritePupil] answered
  /// through the guard, when it is in the class of [lvsWritePupil]; `null`
  /// before such an answer, and when the answers named no pupil, several,
  /// one of another class, or different pupils.
  ({int pupilId, int classId})? get lvsWriteTarget {
    final pupil = lvsWritePupil;
    if (pupil == null || _lvsWriteSearches.length != 1) return null;
    final only = _lvsWriteSearches.single;
    if (only == null || only.$2 != pupil.classId) return null;
    return (pupilId: only.$1, classId: only.$2);
  }

  /// The LVS notes the run wrote for the test pupil and did not delete
  /// (#258), their category by their ID: as the LVS answered the run's saves
  /// and edits (an edit gives a note a new ID, #261, and the old one goes),
  /// and as a read of the test pupil's notes listed them with a title after
  /// the run, once a save went out.
  final Map<int, int> _lvsNotes = {};

  /// The IDs of the LVS notes the run wrote and did not delete (#258).
  Set<int> get lvsNotesWritten => Set.unmodifiable(_lvsNotes.keys);

  /// The start of the title of every LVS note of the run (#258).
  String get _lvsTitleStart => '$liveLvsNotePrefix $runTag';

  /// Whether a step of a login (the password, the 2FA code, the account
  /// verification answer) came through the guard in this run (#134). The
  /// run logs in at most once, so a test that makes the client log in on
  /// purpose needs a run that has not.
  bool get loggedIn => _loginSteps.isNotEmpty;

  /// The own account: the only recipient a message may have.
  MessageSearchUser? get own => _own;
  MessageSearchUser? _own;
  set own(MessageSearchUser user) {
    final current = _own;
    if (current != null && _key(current) != _key(user)) {
      throw StateError('the own account of the run is set already');
    }
    _own = user;
  }

  /// The compose forms loaded through the guard, by their `uniqueUsc`.
  final Map<String, _Form> _forms = {};

  /// The messages the run sent to the own account only: the only ones it may
  /// reply to.
  final Set<int> _replyTargets = {};

  /// The copies of the run's messages that Smartschool listed, as (ID, box,
  /// folder): the headers with the run's subject in its answers to a
  /// `message list` of the inbox or the sent box, by the folder listed (`0`
  /// for the box itself). A move to the trash takes only the box itself or
  /// the archive folder of the inbox.
  final Set<(int, String, int)> _listed = {};

  /// The copies of messages the run may move to the trash out of their box
  /// (`quickmove messages`, MessagesService.moveToTrashFrom), as (ID, box,
  /// folder): those it sent and checked there.
  final Set<(int, String, int)> _movable = {};

  /// The copies the run asked to move to the trash, as (ID, box), whichever
  /// folder of the box they were in: a copy goes once.
  final Set<(int, String)> _moveRequested = {};

  /// The messages whose inbox copy the run may move to the archive: those it
  /// sent and checked in the inbox.
  final Set<int> _archivable = {};

  /// The messages whose inbox copy the run asked to move to the archive.
  final Set<int> _archiveRequested = {};

  /// The messages whose inbox copy the run may mark read or unread and flag
  /// (#94): those it sent and checked in the inbox or its archive folder.
  final Set<int> _markable = {};

  /// The archive folders that Smartschool's Messages page (#64) and its
  /// folder tree (`requestmovelist`, #141) named: one, unless their answers
  /// named different ones.
  final Set<int> _archiveFolders = {};

  /// How often each step of a login went out.
  final Map<String, int> _loginSteps = {};

  /// The Intradesk folders Smartschool listed as `2. SMA` at the root.
  final Set<String> _intradeskParents = {};

  /// The Intradesk folders Smartschool listed as `tests` in a folder of
  /// [_intradeskParents].
  final Set<String> _intradeskTestFolders = {};

  /// The test folders the run allowed writes in ([allowIntradeskFolder]).
  final Set<String> _intradeskAllowed = {};

  /// What the run made in Intradesk, as Smartschool answered its creates: the
  /// kind (`folders`, `weblinks`, `files`) by ID.
  final Map<String, String> _intradeskMade = {};

  /// The items the run made that Smartschool answered a move to the trash
  /// for.
  final Set<String> _intradeskTrashed = {};

  /// The moves to the trash of an item the run made as another kind that the
  /// run allowed ([allowIntradeskTrashAs]) and did not send yet, as (kind,
  /// ID) (#133).
  final Set<(String, String)> _intradeskTrashAs = {};

  /// The made-up Intradesk IDs the guard handed out
  /// ([newMadeUpIntradeskId], #133).
  final Set<String> _intradeskMadeUp = {};

  /// The moves to the trash of a made-up ID that went out, as (kind, ID).
  final Set<(String, String)> _intradeskMadeUpTrashes = {};

  /// The upload directories Smartschool handed out through the guard
  /// (`get-upload-directory`, #128).
  final Set<String> _uploadDirs = {};

  /// The upload directories the run had Intradesk (`files/upload`), the
  /// Lesfiches module (a create, `attachments`, #129) or the LVS (the save
  /// or the edit of a note, #263) take.
  final Set<String> _uploadDirsTaken = {};

  /// The lesfiches the run made, as Smartschool answered their creates and
  /// duplicates (#227): the kind (`lessons`, `assignments`) by ID (#129).
  final Map<String, String> _lessonContentMade = {};

  /// The lesfiches the run made that Smartschool answered a move to the
  /// trash for, and not a restore after it (#227).
  final Set<String> _lessonContentTrashed = {};

  /// The IDs of the lesfiches the run made, as Smartschool answered their
  /// creates (#129).
  Set<String> get lessonContentMade =>
      Set.unmodifiable(_lessonContentMade.keys);

  /// The own labels the run made, as Smartschool answered their creates, and
  /// did not remove yet (#228): their IDs.
  final Set<String> _labelsMade = {};

  /// The IDs of the own labels the run made and did not remove (#228).
  Set<String> get labelsMade => Set.unmodifiable(_labelsMade);

  /// The teaching assignments the run made, as Smartschool answered their
  /// creates, and did not delete (#229): their IDs, in lower case.
  final Set<String> _teachingAssignmentsMade = {};

  /// The IDs of the teaching assignments the run made and did not delete.
  Set<String> get teachingAssignmentsMade =>
      Set.unmodifiable(_teachingAssignmentsMade);

  /// The lesson clusters the run made, as Smartschool answered their
  /// creates (#229): the ID of their teaching assignment by their ID, both
  /// in lower case.
  final Map<String, String> _lessonClustersMade = {};

  /// The lesson clusters the run planned, as Smartschool answered their
  /// plans, and did not move to the trash yet (#230): their IDs, in lower
  /// case.
  final Set<String> _plannedLessonClustersMade = {};

  /// The IDs of the planned lesson clusters the run made and did not move
  /// to the trash (#230).
  Set<String> get plannedLessonClustersMade =>
      Set.unmodifiable(_plannedLessonClustersMade);

  /// The own appointments the run made, as Smartschool answered their
  /// creates, and did not move to the trash yet (#266): their IDs, in lower
  /// case.
  final Set<String> _plannedMeetingsMade = {};

  /// The IDs of the own appointments the run made and did not move to the
  /// trash (#266).
  Set<String> get plannedMeetingsMade => Set.unmodifiable(_plannedMeetingsMade);

  /// The rooms the run's own appointment may have (#268): their IDs, in
  /// lower case, as [allowMeetingRoom] added them.
  final Set<String> _meetingRooms = {};

  /// Lets the run's own appointment have the room with the ID [roomId]
  /// (#268): a room of the school that the live test found free in the
  /// period it writes in (the room's calendar lists nothing there), so that
  /// the appointment shows in no calendar of a room that others use then.
  void allowMeetingRoom(String roomId) =>
      _meetingRooms.add(roomId.trim().toLowerCase());

  /// The rooms [allowMeetingRoom] added, in lower case (#268).
  Set<String> get meetingRooms => Set.unmodifiable(_meetingRooms);

  /// The own to-do's the run made, as Smartschool answered their creates,
  /// and did not move to the trash yet (#267): their IDs, in lower case.
  final Set<String> _plannedToDosMade = {};

  /// The IDs of the own to-do's the run made and did not move to the trash
  /// (#267).
  Set<String> get plannedToDosMade => Set.unmodifiable(_plannedToDosMade);

  /// Smartschool's answers to the moves to the trash out of a box, by
  /// (message ID, box), as they came in.
  final Map<(int, String), String> trashMoveAnswers = {};

  /// Smartschool's answers to the moves to the archive, by message ID, as
  /// they came in.
  final Map<int, String> archiveAnswers = {};

  /// Smartschool's answers to the changes of the read state and the flag of
  /// a message (#94), in order, with the command and the message ID.
  final List<({String action, int id, String answer})> markAnswers = [];

  /// The answers to an XML command that were not XML (#106), in order, each
  /// as the line that the test that got it prints when it fails: the
  /// command, the status and content type of the answer, and what the page
  /// is. An empty answer is not one of them: Smartschool answers some
  /// commands that change nothing that way (#59).
  final List<String> unexpectedAnswers = [];

  /// The archive folder of the inbox, as Smartschool names it: its folder
  /// tree (`quickactions` / `requestmovelist`, MessagesService.getFolders,
  /// which MessagesService.getArchiveBoxId reads since #141) as the folder of
  /// the inbox with the archive's description, or its Messages page (which
  /// getArchiveBoxId loads when the tree names none, #64). `null` while no
  /// answer named one, or when answers named different ones: then the guard
  /// lets no move out of a folder go out.
  int? get archiveBoxId =>
      _archiveFolders.length == 1 ? _archiveFolders.single : null;

  /// Lets the run reply to message [msgId] of the inbox: a message it sent
  /// to the own account only.
  void allowReplyTo(int msgId) => _replyTargets.add(msgId);

  /// Lets the run move the copy of message [msgId] in [box] (the inbox or
  /// the sent box), or in its folder [boxId] (the archive folder of the
  /// inbox, #64), to the trash, once: a message it sent and checked there.
  ///
  /// The guard lets the move out only for a copy that Smartschool listed
  /// there with the run's subject too, whatever this allows (#61), and only
  /// out of the box itself or the archive folder that Smartschool names
  /// ([archiveBoxId]).
  void allowTrashFrom(int msgId, BoxType box, {int boxId = 0}) =>
      _movable.add((msgId, box.value, boxId));

  /// Lets the run move the inbox copy of message [msgId] to the archive,
  /// once: a message it sent and checked in the inbox (#64).
  ///
  /// The guard lets the move out only for a copy that Smartschool listed in
  /// the inbox with the run's subject too, whatever this allows.
  void allowArchive(int msgId) => _archivable.add(msgId);

  /// Lets the run mark the inbox copy of message [msgId] read or unread and
  /// set its flag, in the inbox or in its archive folder: a message it sent
  /// and checked there (#94).
  ///
  /// The guard lets such a change out only for a copy that Smartschool
  /// listed there with the run's subject too, whatever this allows, and that
  /// the run did not move to the trash.
  void allowMark(int msgId) => _markable.add(msgId);

  /// Lets the run write in the Intradesk folder [folderId] (#128): the test
  /// folder, `tests` in `2. SMA` at the root.
  ///
  /// The guard lets a write in it out only when Smartschool listed it so
  /// too (the root listing and that of `2. SMA`, read through the guard),
  /// whatever this allows; and in the folders the run made in it.
  void allowIntradeskFolder(String folderId) =>
      _intradeskAllowed.add(folderId.toLowerCase());

  /// Lets the run move the Intradesk item [id] that it made to the trash as
  /// one of the [kind] (`folders`, `weblinks` or `files`) other than its
  /// own, once: to see how Intradesk answers the ID of an item of another
  /// kind (#133; seen live, 2026-10-07: `404`, and nothing moved).
  ///
  /// The guard lets it out only for an item the run made (as Smartschool
  /// answered its create) and did not move to the trash, whatever this
  /// allows: if Intradesk ever took the ID for the item it names, it would
  /// move one of the run's own items.
  void allowIntradeskTrashAs(String id, String kind) =>
      _intradeskTrashAs.add((kind, id.toLowerCase()));

  /// A new made-up Intradesk ID, a random UUID (version 4) that names no
  /// item, which the run may send to the trash once per kind: to see how
  /// Intradesk answers an ID it does not know (#133; seen live, 2026-10-07:
  /// `404`). The guard lets out no other write of it.
  String newMadeUpIntradeskId() {
    final random = Random.secure();
    final bytes = [for (var i = 0; i < 16; i++) random.nextInt(256)];
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    final id = [
      hex.substring(0, 8),
      hex.substring(8, 12),
      hex.substring(12, 16),
      hex.substring(16, 20),
      hex.substring(20),
    ].join('-');
    _intradeskMadeUp.add(id);
    return id;
  }

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final refusal = _guarded(() => _requestRefusal(options));
    if (refusal != null) {
      handler.reject(
        DioException(
          requestOptions: options,
          error: _violation('${_describe(options)} was not sent: $refusal'),
        ),
        true,
      );
      return;
    }
    requestsSent++;
    handler.next(options);
  }

  @override
  void onResponse(
    Response<dynamic> response,
    ResponseInterceptorHandler handler,
  ) {
    final refusal = _guarded(() => _answerRefusal(response));
    if (refusal != null) {
      final options = response.requestOptions;
      handler.reject(
        DioException(
          requestOptions: options,
          response: response,
          error: _violation('the answer to ${_describe(options)}: $refusal'),
        ),
        true,
      );
      return;
    }
    handler.next(response);
  }

  /// What [check] returns, or why the guard could not check: a request or an
  /// answer it cannot read is refused.
  static String? _guarded(String? Function() check) {
    try {
      return check();
    } on Object catch (e) {
      return 'the guard could not check it ($e)';
    }
  }

  LiveGuardViolation _violation(String message) {
    final violation = LiveGuardViolation(message);
    violations.add(violation);
    _onViolation(violation);
    return violation;
  }

  /// The method and the URL of a request, without its host. Neither ever
  /// holds a credential: the password, the 2FA code and the cookies are in
  /// the body and the headers, which this never shows.
  static String _describe(RequestOptions options) {
    final uri = options.uri;
    return '${options.method} ${uri.path}${uri.hasQuery ? '?${uri.query}' : ''}';
  }

  // -------------------------------------------------------------------------
  // Requests
  // -------------------------------------------------------------------------

  /// Why [options] may not go out, or `null` when it may.
  String? _requestRefusal(RequestOptions options) {
    final uri = options.uri;
    if (uri.scheme != 'https' || uri.host != host) {
      return 'it goes to another host than the one of credentials.yml';
    }
    final method = options.method.toUpperCase();
    if (method == 'GET' &&
        uri.path == '/' &&
        uri.queryParameters['module'] == 'Messages' &&
        uri.queryParameters['file'] == 'searchUsers') {
      return _otherSchoolsSwitchRefusal(uri);
    }
    if (method == 'GET' &&
        uri.path == '/' &&
        uri.queryParameters['module'] == 'Profile' &&
        uri.queryParameters['file'] == 'mygroups') {
      return _myGroupsGetRefusal(uri);
    }
    if (method == 'GET') return null;
    if (method == 'DELETE' && uri.path.startsWith(_lessonContentApi)) {
      return _lessonContentDeleteRefusal(uri.path);
    }
    if (method == 'DELETE' && uri.path.startsWith(_labelsApi)) {
      return _labelDeleteRefusal(uri.path);
    }
    if (method != 'POST') return 'the live suite sends no $method';

    final path = uri.path;
    if (path.endsWith('/login')) return _loginStep('password');
    if (path.startsWith('/2fa/')) return _loginStep('2FA code');
    if (path.endsWith('/account-verification')) {
      return _loginStep('account verification');
    }
    if (path == '/Upload/Upload/Index') return _uploadRefusal(options.data);
    if (path == _archivePath) return _archiveRefusal(options.data);
    if (path.startsWith('/Presence/')) return _presenceRefusal(path);
    if (path.startsWith('/modules/Skore/') || path.startsWith('/skore/')) {
      return _skoreRefusal(path, options.data);
    }
    if (path.startsWith('/planner/')) {
      return _plannerRefusal(path, options.data);
    }
    if (path.startsWith('/goal/')) return _goalRefusal(path, options.data);
    if (path.startsWith('/intradesk/')) {
      return _intradeskRefusal(path, options.data);
    }
    if (path.startsWith('/lesson-content/')) {
      return _lessonContentRefusal(path, options.data);
    }
    if (path.startsWith('/labels/')) return _labelRefusal(path, options.data);
    if (path.startsWith('/LVS/') ||
        (path == '/' && uri.queryParameters['module'] == 'LVS')) {
      return _lvsRefusal(uri, options.data);
    }

    final query = uri.queryParameters;
    if (path == '/' &&
        query['module'] == 'Userselect' &&
        query['file'] == 'dispatcher') {
      return _userselectRefusal(uri, options.data);
    }
    if (path == '/' &&
        query['module'] == 'Profile' &&
        query['file'] == 'mygroups' &&
        query['function'] == 'addedit') {
      return _myGroupSaveRefusal(uri, options.data);
    }
    if (path == '/' &&
        query['module'] == 'Profile' &&
        query['file'] == 'mygroups' &&
        query['function'] == 'users') {
      return _myGroupMembersSaveRefusal(uri, options.data);
    }
    if (path == _myGroupRemovePath) {
      return _myGroupRemoveRefusal(uri, options.data);
    }
    if (path == '/' && query['module'] == 'Messages') {
      switch ((query['file'], query['function'])) {
        case ('dispatcher', _):
          return _commandRefusal(options.data);
        case ('searchUsers', null):
          return _searchRefusal(options.data);
        case ('searchUsers', 'addUserToSelected'):
          return _addRefusal(options.data);
        case ('searchUsers', 'deleteUsersFromSelected'):
          return _removeRefusal(options.data);
        case ('composeMessage', _):
          return _submitRefusal(uri, options.data);
      }
    }
    return 'it is not a request the live suite sends';
  }

  /// Counts a POST of the login chain; refuses the second of a kind: the run
  /// logs in at most once.
  String? _loginStep(String step) {
    final count = (_loginSteps[step] ?? 0) + 1;
    _loginSteps[step] = count;
    if (count == 1) return null;
    return 'it would log in a second time in this run (its $step); the live '
        'suite logs in at most once per run';
  }

  /// The Presence module's POSTs that only read: its config and the pupils
  /// of a class on a day (#104), and the codes of a school structure (#105).
  static const _presenceReads = {
    '/Presence/Main/getConfig',
    '/Presence/Code/getAllCodes',
    '/Presence/Class/getClass',
  };

  /// Why the Presence request to [path] may not go out, or `null`: only the
  /// reads go out, never a save of presences.
  String? _presenceRefusal(String path) {
    if (_presenceReads.contains(path)) return null;
    return 'the live suite changes no presence: it sends no Presence request '
        'but the reads getConfig, getAllCodes and getClass (#104, #105)';
  }

  /// The Skore RPC POSTs that only read, by path: the methods of each
  /// service the live suite calls (#91, #148, #149, #150, #151, #191, #195).
  /// Skore's REST API (`/skore/`) has none: its reads are GETs. Not
  /// `saveEvaluation`, `saveGrade` nor `saveType`: the live suite tries
  /// createEvaluation, saveGrade, saveReportComment and clearReportComment
  /// only where their checks refuse them (or, for clearReportComment, where
  /// the comment is empty already, and nothing is sent).
  static const _skoreReads = {
    '/modules/Skore/backend/models/owners.php': {'getTeachers'},
    '/modules/Skore/modules/rapportbeheer/rpc/data.php': {'getCourses'},
    '/modules/Skore/backend/gradebook/rpc.php': {
      'getNavigation',
      'init',
      'getGradebookContext',
      'getEvaluations',
      'getNewEvalDialogBox',
      'getPosComponents',
      'accessableList', // #191: the gradebooks shared with the user
      'getReportsResults', // #195: a report period of a gradebook
    },
  };

  /// Why the Skore POST to [path] with [data] may not go out, or `null`:
  /// only the reads go out, never a save.
  String? _skoreRefusal(String path, Object? data) {
    final method = data is Map ? data['rpc_method'] : null;
    if (method != null && (_skoreReads[path]?.contains(method) ?? false)) {
      return null;
    }
    return 'the live suite changes nothing in Skore: it sends no Skore POST '
        'but the reads getTeachers (owners.php), getCourses '
        '(rapportbeheer/rpc/data.php) (#91), and getNavigation, init, '
        'getGradebookContext, getEvaluations, getNewEvalDialogBox, '
        'getPosComponents, accessableList and getReportsResults '
        '(gradebook/rpc.php, #148-#151, #191, #195); no saveEvaluation, '
        'saveGrade or saveType, and none to its REST API (/skore/)';
  }

  /// The LVS POSTs that only read and that the live suite sends, by path,
  /// with the form fields they carry: a pupil's attendance today
  /// (LvsService.getPupilFile, #160) and a pupil's absences
  /// (LvsService.getAbsences, #164).
  static const _lvsReads = {
    '/LVS/Pupilxhr/getStatusInfo': {'pupilID'},
    '/LVS/Pupilpresences': {'pupilID', 'groupID'},
  };

  /// The functions of the LVS's JSON dispatchers that only read and that the
  /// live suite sends (`/?module=LVS&file=<file>&function=<function>`), by
  /// file and function, with the form fields they carry: the support plans
  /// (LvsService.getSupportPlanPeriods, getSupportPlan, getProfileSketch,
  /// #163), and the write rights of the note categories, with no fields
  /// (LvsService.getCategoryRights, #259).
  static const _lvsJsonReads = {
    ('jqDispatcher_settings', 'getCategories'): <String>{},
    ('jqDispatcher_settings', 'getLVSspecificTitles'): {
      'groupID',
      'pupilID',
      'type',
      'activeID',
      'color',
      'archiveID',
    },
    ('jqDispatcher_hp', 'getIHP'): {
      'groupID',
      'pupilID',
      'periodID',
      'exportID',
    },
    ('jqDispatcher_hp', 'getProfielSchets'): {
      'pupilID',
      'classID',
      'periodID',
      'exportID',
    },
  };

  /// The commands of the LVS's XML dispatcher that only read and that the
  /// live suite sends, by subsystem and action, with the params they carry:
  /// the notes of a category and all of a pupil's file
  /// (LvsService.getNotes, getAllNotes, #161), and the template of a note
  /// category (LvsService.getNoteTemplate, #259).
  static const _lvsCommands = {
    ('lvs_cats', 'getCatParams'): {'catID'},
    ('lvs_cats', 'getUserCatItems'): {
      'catID',
      'userID',
      'toolbarType',
      'syRange',
      'groupID',
      'toolbarSide',
    },
    ('lvs_pupils', 'getUserData'): {
      'userID',
      'toolbarType',
      'groupID',
      'syRange',
      'viewAllFilter',
      'filterData',
    },
  };

  /// Why the LVS POST to [uri] with [data] may not go out, or `null`: only
  /// the reads of LvsService (#160, #161, #163, #164, #259) go out, and the
  /// writes of the run's notes of the test pupil (#258).
  String? _lvsRefusal(Uri uri, Object? data) {
    final form = data is Map ? data : const {};
    final query = uri.queryParameters;
    final fields = _lvsReads[uri.path];
    if (fields != null && query.isEmpty && form.keys.every(fields.contains)) {
      return null;
    }
    final isTreeRoot =
        uri.path == '/' &&
        query.length == 2 &&
        query['module'] == 'LVS' &&
        query['file'] == 'treeBuilder' &&
        form.length == 1 &&
        form['id'] == '0';
    if (isTreeRoot) return null;
    final jsonRead = uri.path == '/' && query.length == 3
        ? _lvsJsonReads[(query['file'], query['function'])]
        : null;
    if (jsonRead != null &&
        query['module'] == 'LVS' &&
        form.keys.every(jsonRead.contains)) {
      return null;
    }
    final isDispatcher =
        uri.path == '/' &&
        query.length == 2 &&
        query['module'] == 'LVS' &&
        query['file'] == 'dispatcher' &&
        form.length == 1;
    if (isDispatcher && _isLvsReadCommand(form['command'])) return null;
    if (isDispatcher) {
      final one = _singleCommand(form['command']);
      if (one != null && _lvsNoteWrites.contains((one.subsystem, one.action))) {
        return _lvsWriteRefusal(one.action, one.params);
      }
    }
    final lock =
        uri.path == '/' &&
            query.length == 3 &&
            query['module'] == 'LVS' &&
            query['file'] == 'jqDispatcher_item'
        ? query['function']
        : null;
    if (lock != null && _lvsNoteLocks.contains(lock)) {
      return _lvsLockRefusal(lock, form);
    }
    return 'the live suite changes nothing in the LVS: it sends no LVS POST '
        'but the reads getStatusInfo (with pupilID) and the root of the class '
        'tree (treeBuilder, id 0) (#160), and the dispatcher\'s '
        'getUserCatItems and getUserData alone, with their params (#161), '
        'and the support plan reads getLVSspecificTitles, getIHP and '
        'getProfielSchets, with their fields (#163), and the absences '
        '(Pupilpresences, with pupilID and groupID) (#164), and a '
        'category\'s template (getCatParams, with catID) and the write '
        'rights (getCategories, with no fields) (#259); and no write but '
        'those of the run\'s notes of the test pupil, each as the one command '
        'of its request (#258), and the check and take-over of their edit '
        'lock (#261)';
  }

  /// The functions of the edit lock of an LVS note that an edit sends
  /// (`jqDispatcher_item`, #261): its check, and its take-over. Not its
  /// release (`deleteEditor`), which the library does not send.
  static const _lvsNoteLocks = {'checkItemEditor', 'forceMeAsEditor'};

  /// Why the edit lock [function] of an LVS note with the form [form] may
  /// not go out, or `null` (#261): only for a note the run wrote, by the ID
  /// the LVS answered last, with that `itemID` alone, in a run with a test
  /// pupil. Its reasons name fields, never their values.
  String? _lvsLockRefusal(String function, Map<dynamic, dynamic> form) {
    if (lvsWritePupil == null || lvsWriteTarget == null) {
      return 'the live suite locks no LVS note for an edit in this run: it '
          'writes no LVS note (no test pupil, or no search answered it)';
    }
    if (form.length != 1 || !form.containsKey('itemID')) {
      return 'the edit lock of an LVS note ($function) carries its itemID '
          'alone';
    }
    final id = int.tryParse('${form['itemID']}');
    if (id == null || !_lvsNotes.containsKey(id)) {
      return 'it locks an LVS note that the run did not write, or that it '
          'deleted, or whose ID the LVS changed with an edit';
    }
    lvsNoteLocks++;
    return null;
  }

  /// The writes of an LVS note (#258), by subsystem and action, of the XML
  /// dispatcher: a save (#260), an edit (#261), a delete (#262).
  static const _lvsNoteWrites = {
    ('lvs_pupils', 'savePupilNotes'),
    ('lvs_pupils', 'editPupilNotes'),
    ('lvs_items', 'delItem'),
  };

  /// The params of a save and an edit of an LVS note, as the web client
  /// sends them (#260, #261).
  static const _lvsNoteParams = {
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

  /// The params of a delete of an LVS note (#262).
  static const _lvsDeleteParams = {'itemID', 'itemType', 'catID'};

  /// Why the write [action] of an LVS note with [params] may not go out, or
  /// `null` (#258): see the top of this file. Its reasons name params,
  /// never their values (a test log is easily pasted in an issue).
  String? _lvsWriteRefusal(String action, Map<String, String> params) {
    if (lvsWritePupil == null) {
      return 'the live suite writes no LVS note in this run: it names no test '
          'pupil ($lvsWritePupilVariable and $lvsWriteClassVariable; '
          'doc/lvs-privacy.md, "Writes")';
    }
    final target = lvsWriteTarget;
    if (target == null) {
      return 'the live suite writes LVS notes only for the test pupil that a '
          'pupil search for $lvsWritePupilVariable, through the guard, '
          'answered as its one pupil, in $lvsWriteClassVariable, as every '
          'search for it in the run did; this run has no such answer';
    }
    final allowed = action == 'delItem' ? _lvsDeleteParams : _lvsNoteParams;
    if (!params.keys.every(allowed.contains)) {
      return 'it carries a param that $action does not take';
    }
    switch (action) {
      case 'savePupilNotes':
        final refusal = _lvsNoteRefusal(params, target);
        if (refusal != null) return refusal;
        if (params['itemID'] != '0') {
          return 'a save of a new LVS note has itemID 0: another ID names a '
              'note there is already';
        }
        for (final files in ['filesToCopy', 'filesToDelete']) {
          if ((params[files] ?? '{}') != '{}') {
            return 'a save of a new LVS note copies or deletes no attachments '
                '($files {})';
          }
        }
        final uploads = _lvsUploadDirs(params);
        if (uploads.refusal != null) return uploads.refusal;
        if (lvsNoteSaves >= maxLvsNoteSaves) {
          return 'the run saves at most $maxLvsNoteSaves LVS notes';
        }
        lvsNoteSaves++;
        _uploadDirsTaken.addAll(uploads.dirs);
        return null;
      case 'editPupilNotes':
        final refusal =
            _lvsNoteRefusal(params, target) ??
            _lvsRunNoteRefusal(params) ??
            _lvsEditFilesRefusal(params);
        if (refusal != null) return refusal;
        if (params['bulkEdit'] != '0') {
          return 'an edit of an LVS note has bulkEdit 0: 1 changes the same '
              'note of other pupils too';
        }
        final uploads = _lvsUploadDirs(params);
        if (uploads.refusal != null) return uploads.refusal;
        lvsNoteEdits++;
        _uploadDirsTaken.addAll(uploads.dirs);
        return null;
      default:
        final refusal = _lvsRunNoteRefusal(params);
        if (refusal != null) return refusal;
        if (params['itemType'] != '1') {
          return 'a delete of an LVS note has itemType 1, a pupil\'s note';
        }
        lvsNoteDeletes++;
        return null;
    }
  }

  /// An upload directory as Smartschool hands one out
  /// (`get-upload-directory`): 30 hexadecimal characters (#128).
  static final _uploadDirectoryName = RegExp(r'^[0-9a-fA-F]{30}$');

  /// The upload directories in the `variableData` of the save or the edit
  /// of an LVS note with [params] (#263): the values of its attachment
  /// fields, which the write takes. Or why the write may not go out: a
  /// `variableData` that is not a JSON object of texts, a value that looks
  /// like an upload directory and was not handed out through the guard, a
  /// directory taken already (by Intradesk, a lesfiche or another write of a
  /// note: a second time adds its files again), or one directory twice. Its
  /// reasons name no value.
  ({String? refusal, Set<String> dirs}) _lvsUploadDirs(
    Map<String, String> params,
  ) {
    Object? data;
    try {
      data = jsonDecode(params['variableData'] ?? '');
    } on FormatException {
      data = null;
    }
    if (data is! Map || !data.values.every((value) => value is String)) {
      return (
        refusal: 'its variableData is not a JSON object of texts',
        dirs: const {},
      );
    }
    final dirs = <String>{};
    for (final value in data.values.cast<String>()) {
      final handedOut = _uploadDirs.contains(value);
      if (!handedOut && !_uploadDirectoryName.hasMatch(value)) continue;
      if (!handedOut) {
        return (
          refusal:
              'it carries an upload directory in its variableData that was '
              'not handed out through the guard',
          dirs: const {},
        );
      }
      if (_uploadDirsTaken.contains(value) || !dirs.add(value)) {
        return (
          refusal:
              'it carries an upload directory in its variableData that was '
              'taken already: a second time adds its files again',
          dirs: const {},
        );
      }
    }
    return (refusal: null, dirs: dirs);
  }

  /// Why the edit of an LVS note with [params] may not go out for its
  /// attachments, or `null` (#263): it copies none (`filesToCopy` `{}`), and
  /// removes only files the live suite made (`filesToDelete`
  /// `{"<file id>": "<file name>"}`, each name starting with
  /// [liveFilePrefix]). Its reasons name no value.
  String? _lvsEditFilesRefusal(Map<String, String> params) {
    if (params['filesToCopy'] != '{}') {
      return 'an edit of an LVS note copies no attachments (filesToCopy {})';
    }
    Object? files;
    try {
      files = jsonDecode(params['filesToDelete'] ?? '');
    } on FormatException {
      files = null;
    }
    if (files is! Map ||
        !files.entries.every(
          (file) =>
              RegExp(r'^[1-9][0-9]*$').hasMatch('${file.key}') &&
              file.value is String,
        )) {
      return 'its filesToDelete is not {"<file id>": "<file name>"}';
    }
    if (!files.values.every(
      (name) => (name as String).startsWith(liveFilePrefix),
    )) {
      return 'it removes an attachment that the live suite did not make '
          '(filesToDelete: a name that does not start with "$liveFilePrefix")';
    }
    return null;
  }

  /// Why a save or an edit of an LVS note with [params] may not go out for
  /// [target], the test pupil, or `null`: what both must carry.
  String? _lvsNoteRefusal(
    Map<String, String> params,
    ({int pupilId, int classId}) target,
  ) {
    if (params['userID'] != '${target.pupilId}' ||
        params['groupID'] != '${target.classId}') {
      return 'it writes an LVS note for another pupil or class than the '
          'run\'s test pupil';
    }
    if (params['bulkPupils'] != '[]') {
      return 'it writes the LVS note for other pupils too (bulkPupils is '
          'not [])';
    }
    final Object? fixed;
    try {
      fixed = jsonDecode(params['fixedData'] ?? '');
    } on FormatException {
      return 'its fixedData is not JSON';
    }
    if (fixed is! Map ||
        fixed.length != 2 ||
        fixed['assignees'] is! List ||
        (fixed['assignees'] as List).isNotEmpty) {
      return 'it assigns the LVS note to someone, who is notified (its '
          'fixedData is not {"title", "assignees": []})';
    }
    final title = fixed['title'];
    if (title is! String || !title.startsWith(_lvsTitleStart)) {
      return 'the title of the LVS note does not start with '
          '"$liveLvsNotePrefix" and the run\'s tag';
    }
    if (params['refreshPupilNotes'] != '0') {
      return 'it asks for the long answer (refreshPupilNotes is not 0), '
          'where the guard cannot tell the note of the run';
    }
    return null;
  }

  /// Why an edit or a delete of the LVS note with [params] may not go out,
  /// or `null`: only of a note the run wrote, in its category.
  String? _lvsRunNoteRefusal(Map<String, String> params) {
    final id = int.tryParse(params['itemID'] ?? '');
    final category = id == null ? null : _lvsNotes[id];
    if (category == null) {
      return 'it changes an LVS note that the run did not write, or that it '
          'deleted, or whose ID the LVS changed with an edit';
    }
    if (params['catID'] != '$category') {
      return 'it names another category than the one of the LVS note';
    }
    return null;
  }

  /// Whether [command], the form field of the LVS's XML dispatcher, is a
  /// `<request>` of one `<command>` of [_lvsCommands] (its `<subsystem>`,
  /// `<action>` and `<params>`, nothing else), whose params are its own,
  /// each once.
  static bool _isLvsReadCommand(Object? command) {
    final one = _singleCommand(command);
    if (one == null) return false;
    final allowed = _lvsCommands[(one.subsystem, one.action)];
    return allowed != null && one.params.keys.every(allowed.contains);
  }

  /// [command], the form field `command` of an XML dispatcher, when it is a
  /// `<request>` of one `<command>` (its `<subsystem>`, `<action>` and
  /// `<params>`, nothing else) whose params each have a name, once, and
  /// text only: its subsystem, action and params by name. `null` for
  /// anything else.
  static ({String subsystem, String action, Map<String, String> params})?
  _singleCommand(Object? command) {
    if (command is! String) return null;
    final XmlDocument xml;
    try {
      xml = XmlDocument.parse(command);
    } on XmlException {
      return null;
    }
    bool onlyElements(XmlElement element) => element.children.every(
      (node) =>
          node is XmlElement || (node is XmlText && node.value.trim() == ''),
    );
    final roots = xml.childElements.toList();
    if (roots.length != 1 || roots.single.name.qualified != 'request') {
      return null;
    }
    final request = roots.single;
    final commands = request.childElements.toList();
    if (!onlyElements(request) ||
        commands.length != 1 ||
        commands.single.name.qualified != 'command' ||
        !onlyElements(commands.single)) {
      return null;
    }
    final parts = commands.single.childElements.toList();
    if (parts.map((part) => part.name.qualified).join(',') !=
            'subsystem,action,params' ||
        !onlyElements(parts[2])) {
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
        return null;
      }
      params[name] = param.innerText;
    }
    return (
      subsystem: parts[0].innerText.trim(),
      action: parts[1].innerText.trim(),
      params: params,
    );
  }

  /// The `usc` of the member picker for the members of an own group
  /// (`mygroups_{id}`, #251).
  static final _myGroupUsc = RegExp(r'^mygroups_\d+$');

  /// Why the POST to the dispatcher of Smartschool's user picker
  /// (`/?module=Userselect&file=dispatcher`) with [data] may not go out, or
  /// `null`: the read of the selection of an own group's members
  /// (`userSelect` / `get Items Selected`, with only a `usc` of
  /// `mygroups_{id}`, MyGroupsService.members, #251), which the form holds
  /// alone; and the new selection of the members of the run's own group
  /// (`confirm Selection`, with only its `usc` and an `xml` of the own
  /// account or no one, #253), while the last list has the group. Never
  /// another `confirm Selection`, which replaces a group's members, nor a
  /// search or another picker's selection.
  String? _userselectRefusal(Uri uri, Object? data) {
    final form = data is Map ? data : const {};
    final one = uri.queryParameters.length == 2 && form.length == 1
        ? _singleCommand(form['command'])
        : null;
    if (one != null &&
        one.subsystem == 'userSelect' &&
        one.action == 'get Items Selected' &&
        one.params.length == 1 &&
        _myGroupUsc.hasMatch(one.params['usc'] ?? '')) {
      return null;
    }
    const nothingElse =
        "the live suite changes no own group's members but those of the "
        'group the run makes: it sends the user picker no command but the '
        'read of the selection of an own group (userSelect / get Items '
        'Selected, with only a usc of mygroups_{id}, #251), and the new '
        "selection of the members of the run's own group (confirm "
        'Selection, with only its usc and xml, #253)';
    if (one == null ||
        one.subsystem != 'userSelect' ||
        one.action != 'confirm Selection' ||
        one.params.length != 2 ||
        !one.params.containsKey('xml')) {
      return nothingElse;
    }
    final usc = RegExp(
      r'^mygroups_([1-9]\d*)$',
    ).firstMatch(one.params['usc'] ?? '');
    final refusal = _runMyGroupRefusal(
      usc == null ? null : int.parse(usc.group(1)!),
      'change of its members',
    );
    if (refusal != null) return '$nothingElse; $refusal';
    final selection = _ownOnlySelectionRefusal(one.params['xml']!);
    if (selection != null) return selection;
    myGroupSelections++;
    return null;
  }

  /// Why [xml], the new selection of a `confirm Selection` of the run's own
  /// group, may not go out, or `null`: an `<items>` of no `<item>` or one,
  /// the own account (`type` `U`, its `ssId` and `id`, nothing else), so
  /// that the group never has another member (#253).
  String? _ownOnlySelectionRefusal(String xml) {
    const refusal =
        "the new selection of the members of the run's own group names no "
        'one but the own account (an <items> of no <item> or one, type U, '
        'with its ssId and id only, #253)';
    final own = _own;
    if (own == null) return '$refusal; the own account is not known yet';
    final XmlDocument doc;
    try {
      doc = XmlDocument.parse(xml);
    } on XmlException {
      return refusal;
    }
    bool blank(XmlNode node) => node is XmlText && node.value.trim().isEmpty;
    final roots = doc.childElements.toList();
    if (roots.length != 1 ||
        roots.single.name.qualified != 'items' ||
        roots.single.attributes.isNotEmpty ||
        roots.single.children.any(
          (node) =>
              !blank(node) &&
              !(node is XmlElement && node.name.qualified == 'item'),
        )) {
      return refusal;
    }
    final items = roots.single.childElements.toList();
    if (items.length > 1) return refusal;
    for (final item in items) {
      final fields = <String, String>{};
      for (final node in item.children) {
        if (blank(node)) continue;
        if (node is! XmlElement ||
            node.attributes.isNotEmpty ||
            node.childElements.isNotEmpty ||
            fields.containsKey(node.name.qualified)) {
          return refusal;
        }
        fields[node.name.qualified] = node.innerText;
      }
      if (item.attributes.isNotEmpty ||
          fields.length != 3 ||
          fields['type'] != 'U' ||
          fields['ssId'] != '${own.ssId}' ||
          fields['id'] != '${own.userId}') {
        return refusal;
      }
    }
    return null;
  }

  /// The removal of one member from an own group (#253).
  static const _myGroupRemovePath = '/Profile/Mygroups/deleteUser';

  /// Why the post of the members form of an own mail group (a POST to
  /// `/?module=Profile&file=mygroups&function=users&mID={id}`) with [data]
  /// may not go out, or `null` (#253): only the fields of the form
  /// (`_csrf_token`, `store` `1`, an empty `mID`), of the run's own group
  /// while the last list has it. It saves the picker's selection, which
  /// only a `confirm Selection` the guard let out or the group's members
  /// page (its current members) set.
  String? _myGroupMembersSaveRefusal(Uri uri, Object? data) {
    final form = data is Map ? data : const {};
    final fields = {for (final key in form.keys) '$key'};
    if (fields.length != 3 ||
        !fields.containsAll(const {'_csrf_token', 'store', 'mID'}) ||
        '${form['store']}' != '1' ||
        '${form['mID']}' != '' ||
        '${form['_csrf_token']}'.isEmpty) {
      return 'the save of the members of an own group sends the fields of '
          'its form alone: _csrf_token, store 1 and an empty mID (#253)';
    }
    final refusal = _runMyGroupRefusal(
      _myGroupOf(uri, 'users'),
      'change of its members',
    );
    if (refusal != null) {
      return "the live suite changes no own group's members but those of the "
          'group the run makes; $refusal';
    }
    myGroupMemberSaves++;
    return null;
  }

  /// Why the removal of a member from an own group (a POST to
  /// `/Profile/Mygroups/deleteUser`) with [data] may not go out, or `null`
  /// (#253): only `userID` and `groupID`, the own account from the run's own
  /// group while the last list has it.
  String? _myGroupRemoveRefusal(Uri uri, Object? data) {
    final form = data is Map ? data : const {};
    final fields = {for (final key in form.keys) '$key'};
    final own = _own;
    if (uri.hasQuery ||
        fields.length != 2 ||
        !fields.containsAll(const {'userID', 'groupID'}) ||
        own == null ||
        '${form['userID']}' != '${own.userId}') {
      return 'the live suite removes no one from an own group but the own '
          'account, with userID and groupID alone (#253)';
    }
    final groupId = '${form['groupID']}';
    final refusal = _runMyGroupRefusal(
      RegExp(r'^[1-9]\d*$').hasMatch(groupId) ? int.parse(groupId) : null,
      'removal of a member',
    );
    if (refusal != null) {
      return "the live suite changes no own group's members but those of the "
          'group the run makes; $refusal';
    }
    myGroupMemberRemovals++;
    return null;
  }

  /// The name of the own mail group of the run (#252): every name it saves
  /// starts with this.
  String get _myGroupTagged => '$liveMyGroupPrefix $runTag';

  /// The ID of the own mail group of [uri]'s `mID`, when [uri] has the query
  /// of "Mijn groepen" with [function] and that ID and nothing else; `null`
  /// otherwise.
  static int? _myGroupOf(Uri uri, String function) {
    final query = uri.queryParameters;
    if (query.length != 4 || query['function'] != function) return null;
    final id = query['mID'] ?? '';
    return RegExp(r'^[1-9]\d*$').hasMatch(id) ? int.parse(id) : null;
  }

  /// Why a write to own group [groupId] may not go out, or `null`: only to
  /// a group the run made, that the last list of own groups still has
  /// (#252).
  String? _runMyGroupRefusal(int? groupId, String write) {
    if (groupId == null) {
      return 'the live suite sends "Mijn groepen" no $write but of one own '
          'group, by its mID alone (#252)';
    }
    if (!_runMyGroups.contains(groupId)) {
      return 'own group $groupId is not one the run made: the live suite '
          'changes no other own group (#252)';
    }
    if (!_myGroupsListed.containsKey(groupId)) {
      return 'own group $groupId of the run is not in the last list of own '
          'groups Smartschool answered: deleted already, or not read again '
          '(#252)';
    }
    return null;
  }

  /// Why the GET of "Mijn groepen" (`/?module=Profile&file=mygroups`) to
  /// [uri] may not go out, or `null`: the list of own groups and a group's
  /// members page (`function=users`), which MyGroupsService reads (#251);
  /// and the writes of the run's own group (#252): the form for a new group
  /// while the run may still make one, and the edit form and the delete
  /// (`function=delete`, a GET that deletes the group) of a group the run
  /// made, that the last list still has. Nothing else.
  String? _myGroupsGetRefusal(Uri uri) {
    final query = uri.queryParameters;
    final function = query['function'];
    if (function == null || function == 'main' || function == 'users') {
      return null;
    }
    const nothingElse =
        'the live suite changes no own group but the one the run makes '
        '(#252): it sends "Mijn groepen" no GET but the list, a group\'s '
        'members page (function=users, #251), the form for a new group, and '
        'the edit form and the delete (function=delete, a GET that deletes '
        'the group) of the run\'s own group';
    if (function == 'addedit' && query.length == 3) {
      if (myGroupCreates < maxMyGroupCreates) return null;
      return 'the run made $maxMyGroupCreates own groups already, the most '
          'it may (#252): no form for a new one';
    }
    if (function == 'addedit') {
      final refusal = _runMyGroupRefusal(_myGroupOf(uri, function), 'edit');
      return refusal == null ? null : '$nothingElse; $refusal';
    }
    if (function == 'delete') {
      final refusal = _runMyGroupRefusal(_myGroupOf(uri, function), 'delete');
      return refusal == null ? null : '$nothingElse; $refusal';
    }
    return nothingElse;
  }

  /// Why the save of the form of an own mail group (a POST to
  /// `/?module=Profile&file=mygroups&function=addedit`, with `&mID={id}` for
  /// an existing group) with [data] may not go out, or `null` (#252): only
  /// the fields of the form (`_csrf_token`, `store` `1`, `name`, `desc`), a
  /// name after the run; a create while the run may still make a group, an
  /// edit of a group the run made that the last list still has.
  String? _myGroupSaveRefusal(Uri uri, Object? data) {
    final form = data is Map ? data : const {};
    final fields = {for (final key in form.keys) '$key'};
    if (fields.length != 4 ||
        !fields.containsAll(const {'_csrf_token', 'store', 'name', 'desc'}) ||
        '${form['store']}' != '1' ||
        '${form['_csrf_token']}'.isEmpty) {
      return 'the save of an own group sends the fields of its form alone: '
          '_csrf_token, store 1, name and desc (#252)';
    }
    final name = '${form['name']}';
    if (!name.startsWith(_myGroupTagged)) {
      return 'the name of an own group the run saves starts with '
          '"$_myGroupTagged" (#252)';
    }
    if (uri.queryParameters.length == 3) {
      if (myGroupCreates >= maxMyGroupCreates) {
        return 'the run made $maxMyGroupCreates own groups already, the most '
            'it may (#252)';
      }
      myGroupCreates++;
      return null;
    }
    final refusal = _runMyGroupRefusal(_myGroupOf(uri, 'addedit'), 'save');
    return refusal == null
        ? null
        : 'the live suite saves no own group but the one the run makes; '
              '$refusal';
  }

  /// Keeps the groups of [body], Smartschool's answer to a GET of "Mijn
  /// groepen", when it is a list of own groups (#252): as the last list,
  /// and those named after the run, once a create went out, as made by the
  /// run. Another page is left alone.
  void _recordMyGroupsAnswer(int status, String body) {
    if (status != 200) return;
    final table = html_parser.parse(body).querySelector('div.mygroup-table');
    if (table == null) return;
    final listed = <int, String>{};
    for (final row in table.querySelectorAll('div.smsc-table__row')) {
      final name = row.querySelector('div.mygroup-name')?.text.trim();
      final ids = {
        for (final link in row.querySelectorAll('a'))
          for (final url in [
            link.attributes['href'],
            link.attributes['onclick'],
          ])
            for (final match in RegExp(r'[?&]mID=(\d+)').allMatches(url ?? ''))
              int.parse(match.group(1)!),
      };
      if (name == null || ids.length != 1) continue;
      listed[ids.single] = name;
    }
    _myGroupsListed
      ..clear()
      ..addAll(listed);
    if (myGroupCreates == 0) return;
    for (final MapEntry(key: id, value: name) in listed.entries) {
      if (name.startsWith(_myGroupTagged)) _runMyGroups.add(id);
    }
  }

  /// The planner's POSTs that the live suite sends, which only read: the
  /// lookup of a calendar by ID (PlannerService.getCalendar, #127).
  static const _plannerReads = {'/planner/api/v1/quick-search/planner/start'};

  /// The planned lesson clusters of the planner (#230).
  static const _plannedClusters = '/planner/api/v1/planned-lesson-clusters/';

  /// The move to the trash of a planned lesson cluster: `{platformId}/{id}/
  /// trash` after [_plannedClusters].
  static final _plannedClusterTrash = RegExp(r'^\d+/([^/]+)/trash$');

  /// A day as the planner takes a whole-day period: `yyyy-MM-dd`.
  static final _plannerDay = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$');

  /// The own appointments of the planner (#266).
  static const _plannedMeetings = '/planner/api/v1/planned-meetings/';

  /// A change of an own appointment: `{platformId}/{id}/{action}` after
  /// [_plannedMeetings], for the changes the live suite sends (#266, #268).
  static final _plannedMeetingChange = RegExp(
    r'^\d+/([^/]+)/(rename|change-public-info|reschedule|change-locations|'
    r'trash)$',
  );

  /// The keys of the create of an own appointment, as
  /// PlannerService.planMeeting sends it (#266).
  static const _planMeetingKeys = {
    'organisers',
    'participants',
    'courses',
    'period',
    'repeatOptions',
    'name',
    'publicInfo',
    'icon',
    'weblinks',
    'locations',
    'reservations',
    'calendars',
    'extraParticipants',
    'privacy',
  };

  /// The start of the name of the run's own appointment (#266) and of its
  /// own to-do (#267).
  String get _meetingTagged => '$liveSubjectPrefix $runTag';

  /// The own to-do's of the planner (#267).
  static const _plannedToDos = '/planner/api/v1/planned-to-dos/';

  /// A change of an own to-do: `{platformId}/{id}/{action}` after
  /// [_plannedToDos], for the changes the live suite sends (#267).
  static final _plannedToDoChange = RegExp(
    r'^\d+/([^/]+)/(resolve|unresolve|rename|change-public-info|trash)$',
  );

  /// The keys of the create of an own to-do, as PlannerService.addToDo
  /// sends it (#267).
  static const _addToDoKeys = {
    'organisers',
    'participants',
    'courses',
    'period',
    'name',
    'publicInfo',
    'icon',
    'color',
    'weblinks',
    'reservations',
  };

  /// Why the planner POST to [path] with the JSON body [data] may not go
  /// out, or `null`: the lookup, the list of planned lesson clusters, the
  /// plan and trash of a planned lesson cluster of the run (#230), the
  /// create, changes and trash of the run's own appointment (#266), and
  /// those of its own to-do (#267).
  String? _plannerRefusal(String path, Object? data) {
    if (_plannerReads.contains(path)) return null;
    if (path.startsWith(_plannedMeetings)) {
      return _meetingRefusal(
        path.substring(_plannedMeetings.length),
        data is String ? _decoded(data) : data,
      );
    }
    if (path.startsWith(_plannedToDos)) {
      return _toDoRefusal(
        path.substring(_plannedToDos.length),
        data is String ? _decoded(data) : data,
      );
    }
    if (path.startsWith(_plannedClusters)) {
      final rest = path.substring(_plannedClusters.length);
      if (rest == 'list') {
        if (data is! Map ||
            data['type'] != 'user' ||
            !data.keys.every(const {'id', 'type', 'period'}.contains)) {
          return 'it lists planned lesson clusters of another calendar than '
              'a user\'s';
        }
        return null;
      }
      if (rest.isEmpty) return _planClusterRefusal(data);
      final trash = _plannedClusterTrash.firstMatch(rest);
      if (trash != null) {
        if (data is Map && data.isNotEmpty) return 'it carries a body';
        return _plannedLessonClustersMade.contains(
              trash.group(1)!.toLowerCase(),
            )
            ? null
            : 'it moves planned lesson cluster ${trash.group(1)} to the '
                  'trash, which this run did not plan (or trashed already)';
      }
    }
    return 'the live suite changes nothing in the planner: it sends no '
        'planner POST but the lookup of a calendar by ID, '
        'quick-search/planner/start (#127), the list, plan and trash of '
        'a planned lesson cluster of the run (#230), and the create, '
        'changes and trash of its own appointment (#266) and of its own '
        'to-do (#267)';
  }

  /// Why the POST to `planned-meetings/{rest}` with the JSON body [data]
  /// may not go out, or `null` (#266): the create of the run's appointment,
  /// and its rename, public info, reschedule, locations (#268) and trash.
  String? _meetingRefusal(String rest, Object? data) {
    if (rest.isEmpty) return _planMeetingRefusal(data);
    final change = _plannedMeetingChange.firstMatch(rest);
    if (change == null) {
      return 'it sends planned-meetings/$rest: the live suite changes an '
          'appointment only by its rename, public info, reschedule, locations '
          'and trash (never its privacy, participants or calendars)';
    }
    final id = change.group(1)!;
    if (!_plannedMeetingsMade.contains(id.toLowerCase())) {
      return 'it changes appointment $id, which this run did not make (or '
          'trashed already)';
    }
    Object? only(String key) =>
        data is Map && data.length == 1 ? data[key] : null;
    switch (change.group(2)) {
      case 'trash':
        return data is Map && data.isNotEmpty ? 'it carries a body' : null;
      case 'rename':
        final name = only('newName');
        return name is String && name.startsWith(_meetingTagged)
            ? null
            : 'it renames the run\'s appointment to a name that does not '
                  'start with "$_meetingTagged"';
      case 'change-public-info':
        return only('newInfo') is String
            ? null
            : 'it changes the public info of the run\'s appointment with '
                  'more than a new info';
      case 'change-locations':
        final locations = only('locations');
        return locations is List
            ? _meetingLocationsRefusal(locations)
            : 'it changes the locations of the run\'s appointment with more '
                  'than its locations';
      default:
        return _meetingPeriodRefusal(only('period'));
    }
  }

  /// Why the [locations] of the run's own appointment, in a create or in a
  /// change of its locations, may not go out, or `null` (#268): each must
  /// be a text location whose text starts with the run's tag, or a room
  /// that [allowMeetingRoom] added, as PlannerService sends them.
  String? _meetingLocationsRefusal(Object? locations) {
    if (locations == null) return null;
    if (locations is! List) return 'it sends locations that are not a list';
    for (final location in locations) {
      final ok = switch (location) {
        {'type': 'text', 'text': final String text} =>
          location.length == 2 && text.startsWith(_meetingTagged),
        {'type': 'mini-db-item', 'id': final String id} =>
          location.keys.every(
                const {'id', 'platformId', 'platformlName', 'type'}.contains,
              ) &&
              _meetingRooms.contains(id.trim().toLowerCase()),
        _ => false,
      };
      if (!ok) {
        return 'it gives the run\'s appointment a location that is neither '
            'a text location that starts with "$_meetingTagged" nor a room '
            'the run found free (allowMeetingRoom)';
      }
    }
    return null;
  }

  /// Why the create of an own appointment with the JSON body [data] may not
  /// go out, or `null` (#266).
  String? _planMeetingRefusal(Object? data) {
    if (data is! Map) return 'it carries no JSON body';
    if (!data.keys.every(_planMeetingKeys.contains)) {
      return 'it plans an appointment with more than PlannerService.'
          'planMeeting sends';
    }
    final name = data['name'];
    if (name is! String || !name.startsWith(_meetingTagged)) {
      return 'it plans an appointment whose name does not start with '
          '"$_meetingTagged"';
    }
    final own = _own;
    if (own == null) {
      return 'it plans an appointment before the own account of the run is '
          'known';
    }
    final calendars = data['calendars'];
    final calendar = calendars is List && calendars.length == 1
        ? calendars.single
        : null;
    if (calendar is! Map ||
        calendar.length != 2 ||
        calendar['type'] != 'user' ||
        calendar['userId'] != '${own.ssId}_${own.userId}_0') {
      return 'it plans an appointment in another calendar than the own one '
          'only';
    }
    bool empty(Object? part) => switch (part) {
      null => true,
      List() => part.isEmpty,
      Map() => part.values.every(empty),
      _ => false,
    };
    if (![
      'organisers',
      'participants',
      'courses',
      'extraParticipants',
      'reservations',
      'weblinks',
    ].every((key) => empty(data[key]))) {
      return 'it plans an appointment that reaches others than the own '
          'account (participants, organisers, courses, reservations or '
          'weblinks)';
    }
    final locations = _meetingLocationsRefusal(data['locations']);
    if (locations != null) return locations;
    if (!empty(data['repeatOptions'])) {
      return 'it plans an appointment that repeats';
    }
    if (data['privacy'] != 'private') {
      return 'it plans an appointment that is not private';
    }
    final period = _meetingPeriodRefusal(data['period']);
    if (period != null) return period;
    if (plannedMeetings >= maxPlannedMeetings) {
      return 'the run planned $maxPlannedMeetings appointments already, its '
          'maximum';
    }
    plannedMeetings++;
    return null;
  }

  /// Why [period], of the run's own appointment (#266) or, as [kind] says,
  /// to-do (#267), may not go out, or `null`: it starts at least
  /// minPlanAheadDays from today and lasts at most a week.
  String? _meetingPeriodRefusal(Object? period, {String kind = 'appointment'}) {
    DateTime? moment(Object? text) =>
        text is String ? DateTime.tryParse(text)?.toLocal() : null;
    final from = period is Map ? moment(period['dateTimeFrom']) : null;
    final to = period is Map ? moment(period['dateTimeTo']) : null;
    if (period is! Map ||
        period['wholeDay'] is! bool ||
        from == null ||
        to == null ||
        to.isBefore(from) ||
        to.difference(from) > const Duration(days: 7)) {
      return 'it puts the run\'s $kind in another period than at most a '
          'week';
    }
    final now = DateTime.now();
    final earliest = DateTime(now.year, now.month, now.day + minPlanAheadDays);
    if (from.isBefore(earliest)) {
      return 'it puts the run\'s $kind sooner than $minPlanAheadDays days '
          'from today';
    }
    return null;
  }

  /// Why the POST to `planned-to-dos/{rest}` with the JSON body [data] may
  /// not go out, or `null` (#267): the create of the run's to-do, and its
  /// mark as done and not done, rename, public info and trash.
  String? _toDoRefusal(String rest, Object? data) {
    if (rest.isEmpty) return _addToDoRefusal(data);
    final change = _plannedToDoChange.firstMatch(rest);
    if (change == null) {
      return 'it sends planned-to-dos/$rest: the live suite changes a to-do '
          'only by its mark as done and not done, rename, public info and '
          'trash (never its pin, its colour or the user\'s to-do settings)';
    }
    final id = change.group(1)!;
    if (!_plannedToDosMade.contains(id.toLowerCase())) {
      return 'it changes to-do $id, which this run did not make (or trashed '
          'already)';
    }
    Object? only(String key) =>
        data is Map && data.length == 1 ? data[key] : null;
    switch (change.group(2)) {
      case 'rename':
        final name = only('newName');
        return name is String && name.startsWith(_meetingTagged)
            ? null
            : 'it renames the run\'s to-do to a name that does not start '
                  'with "$_meetingTagged"';
      case 'change-public-info':
        return only('newInfo') is String
            ? null
            : 'it changes the public info of the run\'s to-do with more than '
                  'a new info';
      default:
        // resolve, unresolve and trash.
        return data is Map && data.isNotEmpty ? 'it carries a body' : null;
    }
  }

  /// Why the create of an own to-do with the JSON body [data] may not go
  /// out, or `null` (#267).
  String? _addToDoRefusal(Object? data) {
    if (data is! Map) return 'it carries no JSON body';
    if (!data.keys.every(_addToDoKeys.contains)) {
      return 'it adds a to-do with more than PlannerService.addToDo sends';
    }
    final name = data['name'];
    if (name is! String || !name.startsWith(_meetingTagged)) {
      return 'it adds a to-do whose name does not start with '
          '"$_meetingTagged"';
    }
    bool empty(Object? part) => switch (part) {
      null => true,
      List() => part.isEmpty,
      Map() => part.values.every(empty),
      _ => false,
    };
    if (![
      'organisers',
      'participants',
      'courses',
      'reservations',
      'weblinks',
    ].every((key) => empty(data[key]))) {
      return 'it adds a to-do that names others than the own account '
          '(organisers, participants, courses, reservations or weblinks)';
    }
    final period = _meetingPeriodRefusal(data['period'], kind: 'to-do');
    if (period != null) return period;
    if (plannedToDos >= maxPlannedToDos) {
      return 'the run added $maxPlannedToDos to-do\'s already, its maximum';
    }
    plannedToDos++;
    return null;
  }

  /// Why the plan of a lesson cluster with the JSON body [data] may not go
  /// out, or `null` (#230).
  String? _planClusterRefusal(Object? data) {
    if (data is! Map) return 'it carries no JSON body';
    const keys = {
      'lessonClusterId',
      'lessonClusterPlatformId',
      'period',
      'participants',
      'courses',
      'isCrossCurricular',
    };
    if (!data.keys.every(keys.contains)) {
      return 'it plans a lesson cluster with more than its cluster, period, '
          'participants and courses';
    }
    final cluster = data['lessonClusterId'];
    if (cluster is! String ||
        !_lessonClustersMade.containsKey(cluster.toLowerCase())) {
      return 'it plans lesson cluster $cluster, which this run did not make';
    }
    if (data['isCrossCurricular'] != false) {
      return 'it plans a lesson cluster across courses';
    }
    final participants = data['participants'];
    final filters = participants is Map ? participants['groupFilters'] : null;
    final groups = participants is Map ? participants['groups'] : null;
    if (participants is! Map ||
        !participants.keys.every(
          const {'users', 'groups', 'groupFilters', 'excludedUsers'}.contains,
        ) ||
        [
          participants['users'],
          participants['excludedUsers'],
          if (filters is Map) ...[
            filters['additionalUsers'],
            filters['filters'],
          ] else
            null,
        ].any((list) => list is! List || list.isNotEmpty) ||
        groups is! List ||
        groups.isEmpty ||
        groups.any((group) => group is! String)) {
      return 'it plans a lesson cluster for others than groups';
    }
    final courses = data['courses'];
    if (courses is! List || courses.isEmpty) {
      return 'it plans a lesson cluster without courses';
    }
    final period = data['period'];
    DateTime? day(Object? text) {
      final match = text is String ? _plannerDay.firstMatch(text) : null;
      if (match == null) return null;
      return DateTime(
        int.parse(match.group(1)!),
        int.parse(match.group(2)!),
        int.parse(match.group(3)!),
      );
    }

    final from = period is Map ? day(period['dateTimeFrom']) : null;
    final to = period is Map ? day(period['dateTimeTo']) : null;
    if (period is! Map ||
        period['wholeDay'] != true ||
        from == null ||
        to == null ||
        to.isBefore(from) ||
        to.difference(from).inDays > 6) {
      return 'it plans a lesson cluster over another period than at most a '
          'week of whole days';
    }
    final now = DateTime.now();
    final earliest = DateTime(now.year, now.month, now.day + minPlanAheadDays);
    if (from.isBefore(earliest)) {
      return 'it plans a lesson cluster sooner than $minPlanAheadDays days '
          'from today';
    }
    if (plannedLessonClusters >= maxPlannedLessonClusters) {
      return 'the run planned $maxPlannedLessonClusters lesson clusters '
          'already, its maximum';
    }
    plannedLessonClusters++;
    return null;
  }

  /// Keeps what Smartschool's answer [body], with [status], to the planner
  /// request [options] says (#230): the planned lesson cluster a plan made
  /// (the `id` of its answer), and the one a trash moved to the trash; and
  /// the same of the run's own appointment (#266) and to-do (#267).
  void _recordPlannerAnswer(RequestOptions options, int status, String body) {
    if (status < 200 || status >= 300) return;
    if (options.method.toUpperCase() != 'POST') return;
    final path = options.uri.path;
    final Set<String> made;
    final String rest;
    final RegExpMatch? trash;
    if (path.startsWith(_plannedClusters)) {
      made = _plannedLessonClustersMade;
      rest = path.substring(_plannedClusters.length);
      trash = _plannedClusterTrash.firstMatch(rest);
    } else if (path.startsWith(_plannedMeetings)) {
      made = _plannedMeetingsMade;
      rest = path.substring(_plannedMeetings.length);
      final change = _plannedMeetingChange.firstMatch(rest);
      trash = change?.group(2) == 'trash' ? change : null;
    } else if (path.startsWith(_plannedToDos)) {
      made = _plannedToDosMade;
      rest = path.substring(_plannedToDos.length);
      final change = _plannedToDoChange.firstMatch(rest);
      trash = change?.group(2) == 'trash' ? change : null;
    } else {
      return;
    }
    if (trash != null) {
      made.remove(trash.group(1)!.toLowerCase());
      return;
    }
    if (rest.isNotEmpty) return;
    final answer = _decoded(body);
    final id = answer is Map ? answer['id'] : null;
    if (id is String && id.isNotEmpty) made.add(id.toLowerCase());
  }

  /// The goal selector's naming of a selection of goals (#222):
  /// `leerplannen/{location}/{date}`.
  static final _goalResolve = RegExp(
    r'^/goal/selector/api/v1/leerplannen/[a-z-]+/\d{4}-\d{2}-\d{2}$',
  );

  /// Why the goal selector POST to [path] with the JSON body [data] may not
  /// go out, or `null`: only the naming of a selection of goals goes out,
  /// with `"isView": true` (GoalService.resolve, #222).
  String? _goalRefusal(String path, Object? data) {
    final body = data is String ? _decoded(data) : data;
    if (_goalResolve.hasMatch(path) &&
        body is Map &&
        body['isView'] == true &&
        body['selection'] is List) {
      return null;
    }
    return 'the live suite changes nothing in the goal selector: it sends '
        'no goal selector POST but the naming of a selection of goals '
        '(leerplannen/{location}/{date} with "isView": true, #222)';
  }

  static Object? _decoded(String data) {
    try {
      return jsonDecode(data);
    } on FormatException {
      return null;
    }
  }

  /// An Intradesk API path: the platform and the rest.
  static final _intradeskPath = RegExp(r'^/intradesk/api/v1/(\d+)/(.+)$');

  /// A move to the trash of an Intradesk item: its kind and its ID.
  static final _intradeskTrash = RegExp(
    r'^(folders|weblinks|files)/([^/]+)/trash$',
  );

  /// The start of the name of every folder and weblink of the run.
  String get _intradeskTagged => '$liveIntradeskPrefix $runTag';

  /// Why the Intradesk POST to [path] with the JSON body [data] may not go
  /// out, or `null` (#128).
  String? _intradeskRefusal(String path, Object? data) {
    final rest = _intradeskPath.firstMatch(path)?.group(2);
    switch (rest) {
      case 'folders/':
        return _intradeskCreateRefusal('a folder', data);
      case 'weblinks/':
        return _intradeskCreateRefusal('a weblink', data);
      case 'files/upload':
        return _intradeskTakeRefusal(data);
    }
    final trash = rest == null ? null : _intradeskTrash.firstMatch(rest);
    if (trash != null) {
      return _intradeskTrashRefusal(trash.group(1)!, trash.group(2)!);
    }
    return 'the live suite sends no Intradesk POST but the creates of a '
        'folder (not a confidential one) and a weblink, the take of an upload '
        '(files/upload) and moves to the trash of what it made (#128)';
  }

  /// Whether the run may add to the Intradesk folder [folderId]: the test
  /// folder, as Smartschool listed it and the run allowed it, or a folder
  /// the run made (in it) and did not move to the trash.
  bool _mayWriteIn(String folderId) {
    final id = folderId.toLowerCase();
    if (_intradeskTestFolders.contains(id) && _intradeskAllowed.contains(id)) {
      return true;
    }
    return _intradeskMade[id] == 'folders' && !_intradeskTrashed.contains(id);
  }

  /// Why the parent folder of the Intradesk write [data] may not be written
  /// in, or `null`.
  String? _intradeskParentRefusal(Map<dynamic, dynamic> data) {
    final parent = data['parentFolderId'];
    if (parent is String && _mayWriteIn(parent)) return null;
    return 'it adds to Intradesk folder "$parent", which is neither the test '
        'folder ("${liveIntradeskFolder.$1}" > "${liveIntradeskFolder.$2}", '
        'as Smartschool listed it and the run allowed it) nor a folder the '
        'run made there';
  }

  /// Why the create of [item] with the JSON body [data] may not go out, or
  /// `null`.
  String? _intradeskCreateRefusal(String item, Object? data) {
    if (data is! Map) return 'it carries no JSON body';
    final parent = _intradeskParentRefusal(data);
    if (parent != null) return parent;
    final name = data['name'];
    if (name is! String || !name.startsWith(_intradeskTagged)) {
      return 'the name of $item does not start with "$_intradeskTagged"';
    }
    return _countIntradeskCreate();
  }

  /// Why the take of an upload directory into Intradesk (`files/upload`)
  /// with the JSON body [data] may not go out, or `null`.
  String? _intradeskTakeRefusal(Object? data) {
    if (data is! Map) return 'it carries no JSON body';
    final parent = _intradeskParentRefusal(data);
    if (parent != null) return parent;
    final dir = data['uploadDir'];
    if (dir is! String || !_uploadDirs.contains(dir)) {
      return 'its upload directory was not handed out through the guard';
    }
    if (_uploadDirsTaken.contains(dir)) {
      return 'its upload directory was taken into Intradesk already: a '
          'second time adds its files again';
    }
    final count = _countIntradeskCreate();
    if (count != null) return count;
    _uploadDirsTaken.add(dir);
    return null;
  }

  /// Counts an Intradesk create; refuses one more than
  /// [maxIntradeskCreates].
  String? _countIntradeskCreate() {
    if (intradeskCreates >= maxIntradeskCreates) {
      return 'the run sent $maxIntradeskCreates Intradesk creates already, '
          'its maximum';
    }
    intradeskCreates++;
    return null;
  }

  /// Why the move of the Intradesk item [id] of the kind [kind] to the
  /// trash may not go out, or `null`: only an item the run made, of that
  /// kind (or of another kind, once, when the run allowed it, #133), until
  /// Smartschool answered a move to the trash for it; or a made-up ID the
  /// guard handed out, once per kind (#133).
  String? _intradeskTrashRefusal(String kind, String id) {
    final key = id.toLowerCase();
    if (_intradeskMadeUp.contains(key)) {
      if (!_intradeskMadeUpTrashes.add((kind, key))) {
        return 'it moves made-up Intradesk ID $id to the trash as one of the '
            '$kind a second time';
      }
      return null;
    }
    final made = _intradeskMade[key];
    if (made == null) {
      return 'it moves Intradesk item $id to the trash, which this run did '
          'not make';
    }
    if (_intradeskTrashed.contains(key)) {
      return 'Intradesk item $id was moved to the trash already in this run';
    }
    if (made != kind && !_intradeskTrashAs.remove((kind, key))) {
      return 'it moves Intradesk item $id to the trash as one of the $kind, '
          'but the run made it as one of the $made';
    }
    return null;
  }

  /// The Lesfiches module's JSON API (#129).
  static const _lessonContentApi = '/lesson-content/api/v1/';

  /// A write on one lesfiche: its kind, its ID and the action.
  static final _lessonContentAction = RegExp(
    r'^(lessons|assignments)/([^/]+)/(.+)$',
  );

  /// The actions on a lesfiche of the run that the live suite sends (#129),
  /// but those on one weblink or attachment, and those that take a body to
  /// check (`rename`, `attachments`).
  static const _lessonContentEdits = {
    'change-icon',
    'change-public-info',
    'change-private-info',
    'change-courses',
    'mark-as-visible',
    'mark-as-invisible',
    'weblinks',
  };

  /// A change of a weblink or of the visibility of an attachment.
  static final _lessonContentSubEdit = RegExp(
    r'^(weblinks/[^/]+|attachments/[^/]+/change-visibility)$',
  );

  /// The removal of a weblink or an attachment.
  static final _lessonContentRemoval = RegExp(
    r'^(weblinks|attachments)/[^/]+$',
  );

  /// The start of the name of every lesfiche of the run.
  String get _lessonContentTagged => '$liveLessonContentPrefix $runTag';

  /// Why the Lesfiches POST to [path] with the JSON body [data] may not go
  /// out, or `null` (#129).
  String? _lessonContentRefusal(String path, Object? data) {
    final rest = path.startsWith(_lessonContentApi)
        ? path.substring(_lessonContentApi.length)
        : null;
    if (rest != null && rest.startsWith(_teachingAssignments)) {
      return _teachingAssignmentRefusal(
        rest.substring(_teachingAssignments.length),
        data,
      );
    }
    switch (rest) {
      case 'lessons/' || 'assignments/':
        return _lessonContentCreateRefusal(data);
      case 'lesson-content/trash/bulk':
        return _lessonContentTrashRefusal(data);
      case 'lesson-content/restore/bulk':
        return _lessonContentRestoreRefusal(data);
      case 'lesson-content/duplicate/bulk':
        return _lessonContentDuplicateRefusal(data);
    }
    final action = rest == null ? null : _lessonContentAction.firstMatch(rest);
    if (action == null) {
      return 'the live suite sends no Lesfiches POST but the creates, edits, '
          'weblinks, attachments, duplicates, moves to the trash and '
          'restores of lesfiches it made (#129, #227)';
    }
    final kind = action.group(1)!;
    final id = action.group(2)!;
    final what = action.group(3)!;
    final made = _madeLessonContentRefusal(kind, id);
    if (made != null) return made;
    if (data is! Map) return 'it carries no JSON body';
    if (what == 'rename') {
      final name = data['newName'];
      if (name is! String || !name.startsWith(_lessonContentTagged)) {
        return 'it renames lesfiche $id to a name that does not start with '
            '"$_lessonContentTagged"';
      }
      return null;
    }
    if (what == 'attachments') return _lessonContentTakeRefusal(data);
    if (what == 'change-goals') {
      return _lessonContentGoalsRefusal(data['newGoals']);
    }
    if (what == 'change-labels') {
      return _lessonContentLabelsRefusal(data['newLabels']);
    }
    if (_lessonContentEdits.contains(what) ||
        _lessonContentSubEdit.hasMatch(what)) {
      return null;
    }
    return 'the live suite sends no "$what" to a lesfiche: only renames, '
        'changes of the icon, info, courses, goals, labels and visibility, '
        'and its weblinks and attachments; never deeplinks or partner '
        'weblinks (#129)';
  }

  /// The keys of a label as the library sends it (#228).
  static const _labelKeys = {
    'identifier',
    'id',
    'type',
    'text',
    'color',
    'isVisible',
    'userId',
    'platformId',
  };

  /// Why the labels [labels] of a create or a `change-labels` may not go
  /// out, or `null` (#228): only a list of labels as the library sends them
  /// (LessonContentLabel.toWire): no other keys, `identifier` the same as a
  /// non-empty `id`, the kind `platform` or `user`, and an own label with
  /// the `userId` its ID starts with.
  static String? _lessonContentLabelsRefusal(Object? labels) {
    if (labels is! List) return 'its labels are not a list';
    for (final label in labels) {
      final id = label is Map ? label['id'] : null;
      final type = label is Map ? label['type'] : null;
      final userId = label is Map ? label['userId'] : null;
      if (label is! Map ||
          !label.keys.every(_labelKeys.contains) ||
          id is! String ||
          id.isEmpty ||
          label['identifier'] != id ||
          (type != 'platform' && type != 'user') ||
          (type == 'user' &&
              (userId is! String ||
                  userId.isEmpty ||
                  !id.startsWith('${userId}_')))) {
        return 'it sends a label that is not as the library sends one '
            '({identifier, id, type, text, color, isVisible} with the userId '
            'of an own label): $label';
      }
    }
    return null;
  }

  /// A goal's ID (#223): a UUID.
  static final _goalId = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-'
    r'[0-9a-fA-F]{12}$',
  );

  /// Why the learning goals [goals] of a create or a `change-goals` may not
  /// go out, or `null` (#223): only a list of goals as the library sends
  /// them, `{id, goalId, leerplanId, type}` and nothing else, with `goalId`
  /// the same as `id`, a UUID, and a non-empty `leerplanId` and `type`.
  static String? _lessonContentGoalsRefusal(Object? goals) {
    if (goals is! List) return 'its goals are not a list';
    for (final goal in goals) {
      if (goal is! Map ||
          goal.length != 4 ||
          goal['id'] is! String ||
          !_goalId.hasMatch(goal['id'] as String) ||
          goal['goalId'] != goal['id'] ||
          goal['leerplanId'] is! String ||
          (goal['leerplanId'] as String).isEmpty ||
          goal['type'] is! String ||
          (goal['type'] as String).isEmpty) {
        return 'it sends a goal that is not as the library sends one '
            '({id, goalId, leerplanId, type}, goalId the same as the UUID '
            'id): $goal';
      }
    }
    return null;
  }

  /// Why the create of a lesfiche with the JSON body [data] may not go out,
  /// or `null`.
  String? _lessonContentCreateRefusal(Object? data) {
    if (data is! Map) return 'it carries no JSON body';
    final name = data['name'];
    if (name is! String || !name.startsWith(_lessonContentTagged)) {
      return 'the name of the lesfiche does not start with '
          '"$_lessonContentTagged"';
    }
    final goals = _lessonContentGoalsRefusal(data['goals']);
    if (goals != null) return 'it makes a lesfiche with goals: $goals';
    final labels = _lessonContentLabelsRefusal(data['labels']);
    if (labels != null) return 'it makes a lesfiche with labels: $labels';
    for (final key in const ['partnerWeblinks', 'deeplinks', 'miniDBItems']) {
      final value = data[key];
      if (value is! List || value.isNotEmpty) {
        return 'it makes a lesfiche with $key: the live suite sends none';
      }
    }
    if (data['previousLessonContent'] != null) {
      return 'it makes a lesfiche that continues another one';
    }
    if (lessonContentCreates >= maxLessonContentCreates) {
      return 'the run made $maxLessonContentCreates lesfiches already, its '
          'maximum';
    }
    if (data['randomDir'] != null) {
      final take = _lessonContentTakeRefusal(data);
      if (take != null) return take;
    }
    lessonContentCreates++;
    return null;
  }

  /// Why the take of the upload directory in the JSON body [data] (its
  /// `randomDir`) into a lesfiche may not go out, or `null`: only a
  /// directory handed out through the guard, once.
  String? _lessonContentTakeRefusal(Map<dynamic, dynamic> data) {
    final dir = data['randomDir'];
    if (dir is! String || !_uploadDirs.contains(dir)) {
      return 'its upload directory (randomDir) was not handed out through '
          'the guard';
    }
    if (!_uploadDirsTaken.add(dir)) {
      return 'its upload directory was taken already: a second time adds '
          'its files again';
    }
    return null;
  }

  /// Why a write on the lesfiche [id] of the kind [kind] may not go out, or
  /// `null`: only a lesfiche the run made, of that kind, that it did not move
  /// to the trash.
  String? _madeLessonContentRefusal(String kind, String id) {
    final made = _lessonContentMade[id.toLowerCase()];
    if (made == null) {
      return 'it writes to lesfiche $id, which this run did not make';
    }
    if (made != kind) {
      return 'it writes to lesfiche $id as one of the $kind, but the run '
          'made it as one of the $made';
    }
    if (_lessonContentTrashed.contains(id.toLowerCase())) {
      return 'lesfiche $id was moved to the trash already in this run';
    }
    return null;
  }

  /// Why the move to the trash with the JSON body [data] may not go out, or
  /// `null`: only lesfiches the run made, of their kind, not yet in the
  /// trash.
  String? _lessonContentTrashRefusal(Object? data) {
    final list = data is Map ? data['lessonContent'] : null;
    if (list is! List || list.isEmpty) {
      return 'it moves no lesfiche to the trash';
    }
    for (final entry in list) {
      if (entry is! Map || entry['id'] is! String || entry['type'] is! String) {
        return 'it moves a lesfiche to the trash that it does not name';
      }
      final made = _madeLessonContentRefusal(
        entry['type'] as String,
        entry['id'] as String,
      );
      if (made != null) return made;
    }
    return null;
  }

  /// The lesfiches named in the JSON body [data] of a bulk write, as (kind,
  /// ID), or `null` when it names none, or one it does not name as the
  /// library does.
  static List<(String, String)>? _bulkLessonContent(Object? data) {
    final list = data is Map ? data['lessonContent'] : null;
    if (list is! List || list.isEmpty) return null;
    final refs = <(String, String)>[];
    for (final entry in list) {
      if (entry is! Map || entry['id'] is! String || entry['type'] is! String) {
        return null;
      }
      refs.add((entry['type'] as String, entry['id'] as String));
    }
    return refs;
  }

  /// Why the restore with the JSON body [data] may not go out, or `null`
  /// (#227): only lesfiches the run made, of their kind, that it moved to
  /// the trash (as Smartschool answered).
  String? _lessonContentRestoreRefusal(Object? data) {
    final refs = _bulkLessonContent(data);
    if (refs == null) return 'it restores no lesfiche that it names';
    for (final (kind, id) in refs) {
      final made = _lessonContentMade[id.toLowerCase()];
      if (made == null) {
        return 'it restores lesfiche $id, which this run did not make';
      }
      if (made != kind) {
        return 'it restores lesfiche $id as one of the $kind, but the run '
            'made it as one of the $made';
      }
      if (!_lessonContentTrashed.contains(id.toLowerCase())) {
        return 'it restores lesfiche $id, which this run did not move to '
            'the trash';
      }
    }
    return null;
  }

  /// Why the duplicate with the JSON body [data] may not go out, or `null`
  /// (#227): only lesfiches the run made, of their kind, not in the trash,
  /// each copy counted as a create.
  String? _lessonContentDuplicateRefusal(Object? data) {
    final refs = _bulkLessonContent(data);
    if (refs == null) return 'it duplicates no lesfiche that it names';
    for (final (kind, id) in refs) {
      final made = _madeLessonContentRefusal(kind, id);
      if (made != null) return made;
    }
    if (lessonContentCreates + refs.length > maxLessonContentCreates) {
      return 'its copies would make more than the run\'s maximum of '
          '$maxLessonContentCreates lesfiches';
    }
    lessonContentCreates += refs.length;
    return null;
  }

  /// Why the DELETE of [path] may not go out, or `null`: only of a weblink
  /// or an attachment of a lesfiche the run made (#129). Never a lesfiche
  /// itself.
  String? _lessonContentDeleteRefusal(String path) {
    final rest = path.substring(_lessonContentApi.length);
    if (rest.startsWith(_teachingAssignments)) {
      return _teachingAssignmentDeleteRefusal(
        rest.substring(_teachingAssignments.length),
      );
    }
    final action = _lessonContentAction.firstMatch(rest);
    if (action == null || !_lessonContentRemoval.hasMatch(action.group(3)!)) {
      return 'the live suite sends no DELETE but of a weblink or an '
          'attachment of a lesfiche it made (#129)';
    }
    return _madeLessonContentRefusal(action.group(1)!, action.group(2)!);
  }

  /// The year plans of the Lesfiches module (#229).
  static const _teachingAssignments = 'teaching-assignments/';

  /// The create of a teaching assignment: `{userId}`.
  static final _taCreate = RegExp(r'^\d+_\d+_\d+$');

  /// The create of a lesson cluster: `{userId}/{platformId}/{id}/
  /// lesson-clusters`.
  static final _clusterCreate = RegExp(
    r'^\d+_\d+_\d+/\d+/([^/]+)/lesson-clusters$',
  );

  /// A write in a lesson cluster: `{taPlatformId}/{taId}/lesson-clusters/
  /// {platformId}/{id}/{action}`.
  static final _clusterAction = RegExp(
    r'^\d+/([^/]+)/lesson-clusters/\d+/([^/]+)/([^/]+)$',
  );

  /// A teaching assignment itself: `{platformId}/{id}`.
  static final _taItself = RegExp(r'^\d+/([^/]+)$');

  /// Why the POST to the teaching assignments' [rest] with the JSON body
  /// [data] may not go out, or `null` (#229).
  String? _teachingAssignmentRefusal(String rest, Object? data) {
    if (data is! Map) return 'it carries no JSON body';
    if (_taCreate.hasMatch(rest)) return _taCreateRefusal(data);
    final cluster = _clusterCreate.firstMatch(rest);
    if (cluster != null) {
      final made = _madeTeachingAssignmentRefusal(cluster.group(1)!);
      if (made != null) return made;
      if (!data.keys.every(const {'name', 'icon', 'isVisible'}.contains)) {
        return 'it makes a lesson cluster with more than its name, icon and '
            'visibility';
      }
      final name = data['name'];
      if (name is! String || !name.startsWith(_lessonContentTagged)) {
        return 'the name of the lesson cluster does not start with '
            '"$_lessonContentTagged"';
      }
      if (lessonClusterCreates >= maxLessonClusterCreates) {
        return 'the run made $maxLessonClusterCreates lesson clusters '
            'already, its maximum';
      }
      lessonClusterCreates++;
      return null;
    }
    final action = _clusterAction.firstMatch(rest);
    if (action == null) {
      return 'the live suite sends no teaching assignments POST but the '
          'creates of a teaching assignment and a lesson cluster, and the '
          'adds and goals of a cluster it made (#229)';
    }
    final made = _madeTeachingAssignmentRefusal(action.group(1)!);
    if (made != null) return made;
    final clusterId = action.group(2)!.toLowerCase();
    if (_lessonClustersMade[clusterId] != action.group(1)!.toLowerCase()) {
      return 'it writes to lesson cluster $clusterId, which this run did not '
          'make in that teaching assignment';
    }
    switch (action.group(3)) {
      case 'titles':
        final text = data['text'];
        if (data.length != 1 ||
            text is! String ||
            !text.startsWith(_lessonContentTagged)) {
          return 'it adds a title that is not only a text starting with '
              '"$_lessonContentTagged"';
        }
        return null;
      case 'change-goals':
        if (data.length != 1) return 'it changes more than the goals';
        return _lessonContentGoalsRefusal(data['newGoals']);
      case 'lesson-content-from-teaching-assignment':
        final list = data['lessonContentIdentifiers'];
        if (data.length != 1 || list is! List || list.isEmpty) {
          return 'it adds no lesfiches that it names';
        }
        for (final entry in list) {
          if (entry is! Map ||
              entry['id'] is! String ||
              entry['type'] is! String) {
            return 'it adds a lesfiche that it does not name';
          }
          final fiche = _madeLessonContentRefusal(
            entry['type'] as String,
            entry['id'] as String,
          );
          if (fiche != null) return fiche;
        }
        return null;
    }
    return 'the live suite sends no "${action.group(3)}" to a lesson cluster: '
        'only titles, lesfiches and goals (#229)';
  }

  /// Why the create of a teaching assignment with the JSON body [data] may
  /// not go out, or `null` (#229).
  String? _taCreateRefusal(Map<dynamic, dynamic> data) {
    final name = data['name'];
    if (name is! String || !name.startsWith(_lessonContentTagged)) {
      return 'the name of the teaching assignment does not start with '
          '"$_lessonContentTagged"';
    }
    final filter = data['contentFilter'];
    if (filter is! Map ||
        (filter['type'] != 'all' && filter['type'] != 'none') ||
        [
          filter['labels'],
          filter['courses'],
          filter['assignmentTypes'],
        ].any((list) => list is! List || list.isNotEmpty)) {
      return 'it makes a teaching assignment with another content filter '
          'than all or none, without labels, courses and assignment types';
    }
    final collaborators = data['collaborators'];
    if (collaborators is! Map ||
        collaborators.values.any((list) => list is! List || list.isNotEmpty) ||
        data['publication'] != null) {
      return 'it shares the teaching assignment (collaborators or a '
          'publication)';
    }
    if (teachingAssignmentCreates >= maxTeachingAssignmentCreates) {
      return 'the run made $maxTeachingAssignmentCreates teaching '
          'assignments already, its maximum';
    }
    teachingAssignmentCreates++;
    return null;
  }

  /// Why a write in the teaching assignment [id] may not go out, or `null`:
  /// only one the run made and did not delete (#229).
  String? _madeTeachingAssignmentRefusal(String id) =>
      _teachingAssignmentsMade.contains(id.toLowerCase())
      ? null
      : 'it writes to teaching assignment $id, which this run did not make '
            '(or deleted already)';

  /// Why the DELETE of the teaching assignments' [rest] may not go out, or
  /// `null` (#229): only of a teaching assignment the run made, once.
  String? _teachingAssignmentDeleteRefusal(String rest) {
    final match = _taItself.firstMatch(rest);
    if (match == null) {
      return 'the live suite sends no teaching assignments DELETE but of a '
          'teaching assignment it made (#229)';
    }
    return _madeTeachingAssignmentRefusal(match.group(1)!);
  }

  /// Keeps what Smartschool's answer [body] to the teaching assignments
  /// request [method] of [rest] (a `2xx`) says (#229): the teaching
  /// assignment or cluster a create made (the `id` of its answer), and the
  /// teaching assignment a DELETE deleted.
  void _recordTeachingAssignmentAnswer(
    String method,
    String rest,
    String body,
  ) {
    if (method == 'DELETE') {
      final match = _taItself.firstMatch(rest);
      if (match != null) {
        _teachingAssignmentsMade.remove(match.group(1)!.toLowerCase());
      }
      return;
    }
    if (method != 'POST') return;
    final cluster = _clusterCreate.firstMatch(rest);
    if (!_taCreate.hasMatch(rest) && cluster == null) return;
    Object? answer;
    try {
      answer = jsonDecode(body);
    } on FormatException {
      return;
    }
    final id = answer is Map ? answer['id'] : null;
    if (id is! String || id.isEmpty) return;
    if (cluster == null) {
      _teachingAssignmentsMade.add(id.toLowerCase());
    } else {
      _lessonClustersMade[id.toLowerCase()] = cluster.group(1)!.toLowerCase();
    }
  }

  /// Smartschool's labels module (#228).
  static const _labelsApi = '/labels/api/v1/';

  /// The create of an own label: `user-labels/{userId}`.
  static final _labelCreate = RegExp(r'^user-labels/(\d+_\d+_\d+)$');

  /// Why the labels POST to [path] with the JSON body [data] may not go
  /// out, or `null` (#228): only the create of an own label named after the
  /// run, `{text, color, isVisible}`, up to [maxLabelCreates].
  String? _labelRefusal(String path, Object? data) {
    final rest = path.startsWith(_labelsApi)
        ? path.substring(_labelsApi.length)
        : null;
    if (rest == null || !_labelCreate.hasMatch(rest)) {
      return 'the live suite sends no labels POST but the create of an own '
          'label named after the run (#228)';
    }
    if (data is! Map) return 'it carries no JSON body';
    if (!data.keys.every(const {'text', 'color', 'isVisible'}.contains)) {
      return 'it makes a label with more than its text, colour and '
          'visibility';
    }
    final text = data['text'];
    if (text is! String || !text.startsWith(_lessonContentTagged)) {
      return 'it makes a label whose text does not start with '
          '"$_lessonContentTagged"';
    }
    if (labelCreates >= maxLabelCreates) {
      return 'the run made $maxLabelCreates labels already, its maximum';
    }
    labelCreates++;
    return null;
  }

  /// Why the labels DELETE of [path] may not go out, or `null` (#228): only
  /// the removal (`user/{id}`) of an own label the run made, once.
  String? _labelDeleteRefusal(String path) {
    final rest = path.substring(_labelsApi.length);
    if (!rest.startsWith('user/')) {
      return 'the live suite sends no labels DELETE but of an own label it '
          'made (#228)';
    }
    final id = rest.substring('user/'.length);
    if (!_labelsMade.contains(id)) {
      return 'it removes label $id, which this run did not make (or removed '
          'already)';
    }
    return null;
  }

  /// Keeps what Smartschool's answer [body], with [status], to the labels
  /// request [options] says (#228): the own label a create made (the `id`
  /// of its answer), and the one a DELETE removed (a `2xx`).
  void _recordLabelAnswer(RequestOptions options, int status, String body) {
    if (status < 200 || status >= 300) return;
    final method = options.method.toUpperCase();
    final rest = options.uri.path.substring(_labelsApi.length);
    if (method == 'DELETE' && rest.startsWith('user/')) {
      _labelsMade.remove(rest.substring('user/'.length));
      return;
    }
    if (method != 'POST' || !_labelCreate.hasMatch(rest)) return;
    try {
      final answer = jsonDecode(body);
      final id = answer is Map ? answer['id'] : null;
      if (id is String && id.isNotEmpty) _labelsMade.add(id);
    } on FormatException {
      return;
    }
  }

  /// The XML commands that only read.
  static const _readActions = {
    'message list',
    'continue_messages',
    'show message',
    'attachment list',
  };

  String? _commandRefusal(Object? data) {
    final command = data is Map ? data['command'] : null;
    if (command is! String) return 'it carries no XML command';
    final xml = XmlDocument.parse(command);
    final subsystem = _text(xml, 'subsystem');
    final action = _text(xml, 'action');
    // The folder tree of the web client's "move messages" dialog
    // (MessagesService.getFolders, #136): it only reads. The dialog's moves
    // are `postboxes` commands, refused below.
    if (subsystem == 'quickactions' && action == 'requestmovelist') {
      return null;
    }
    if (subsystem != 'postboxes') {
      return 'the live suite sends no "$subsystem" command'
          '${subsystem == 'quickactions' ? ' but requestmovelist' : ''}';
    }
    if (_readActions.contains(action)) return null;
    if (action == 'quickmove messages') return _moveRefusal(xml);
    if (_markActions.contains(action)) return _markRefusal(action, xml);
    if (action == 'quick delete') {
      return 'the live suite sends no quick delete (moveToTrash), of any '
          'ID: it names no box, Smartschool acts on whichever copy of the ID '
          'its session state points to, and one of a copy in the trash '
          'deletes it for good (#19, #61)';
    }
    return 'the live suite sends no "$action" command';
  }

  /// Why the `quickmove messages` command [xml] may not go out, or `null`.
  ///
  /// It moves one copy of a message, the one in the box (and folder) it
  /// names, as the web client does when a message is dragged onto the trash
  /// (#60). The live suite sends it only to move the inbox or sent-box copy
  /// of a message it sent to the trash, once per copy: a copy that
  /// Smartschool listed in that box, or in the archive folder of the inbox
  /// (#64), with the run's subject, and that the run checked there. It may
  /// do so while the other copy is in the trash: that the move takes the
  /// copy of the box it names, and leaves the other one alone, was seen live.
  String? _moveRefusal(XmlDocument xml) {
    final id = int.tryParse(_param(xml, 'msgID') ?? '');
    if (id == null) return 'its move names no message';
    if (id <= 0) {
      return 'it moves message $id, which names no message: the live suite '
          'moves only messages it sent (#61)';
    }
    if (_param(xml, 'toBoxType') != BoxType.trash.value ||
        _param(xml, 'toBoxID') != '0') {
      return 'it moves message $id elsewhere than to the trash';
    }
    final box = _param(xml, 'boxType') ?? '';
    if (box != BoxType.inbox.value && box != BoxType.sent.value) {
      return 'it moves message $id out of the "$box": the live suite moves '
          'only copies in the inbox or the sent box to the trash';
    }
    final archive = archiveBoxId;
    final int folder;
    switch (_param(xml, 'boxID')) {
      case '0':
        folder = 0;
      case final named?
          when archive != null &&
              box == BoxType.inbox.value &&
              named == '$archive':
        folder = archive;
      default:
        return 'it moves message $id out of a folder of the $box that is not '
            'the archive folder of the inbox, as Smartschool named it (its '
            'folder tree or Messages page)';
    }
    final where = folder == 0
        ? 'the $box'
        : 'the archive folder ($folder) of the inbox';
    if (!_listed.contains((id, box, folder))) {
      return 'Smartschool did not list message $id in $where with the '
          "run's subject: it is not a message this run sent (#61)";
    }
    if (!_movable.contains((id, box, folder))) {
      return 'the $box copy of message $id is not one this run sent and '
          'checked in $where';
    }
    if (!_moveRequested.add((id, box))) {
      return 'the $box copy of message $id was moved to the trash already in '
          'this run';
    }
    return null;
  }

  /// The XML commands that change the read state (`mark message read`,
  /// `mark message unread`) or the flag (`save msglabel`) of a message.
  static const _markActions = {
    'mark message read',
    'mark message unread',
    'save msglabel',
  };

  /// Why the [action] command [xml], which changes the read state or the
  /// flag of a message, may not go out, or `null` (#94).
  ///
  /// The live suite sends it only for the inbox copy of a message it sent,
  /// in the inbox or in its archive folder: a copy that Smartschool listed
  /// there with the run's subject, that the run checked there, and that it
  /// did not move to the trash. `mark message unread` names the folder of
  /// the copy (`boxID`), as the web client sends it; `mark message read` and
  /// `save msglabel` name none, as the web client sends them for a message
  /// in a folder too, so the copy may then be in the inbox or in its archive
  /// folder.
  String? _markRefusal(String action, XmlDocument xml) {
    final id = int.tryParse(_param(xml, 'msgID') ?? '');
    if (id == null) return 'its $action names no message';
    if (id <= 0) {
      return 'it changes message $id, which names no message: the live suite '
          'changes only messages it sent (#61)';
    }
    final box = _param(xml, 'boxType') ?? '';
    if (box != BoxType.inbox.value) {
      return 'it changes the $box copy of message $id: the live suite changes '
          'the read state and the flag of inbox copies only';
    }
    final archive = archiveBoxId;
    final List<int> folders;
    switch (_param(xml, 'boxID')) {
      case null:
        folders = [0, ?archive];
      case '0':
        folders = [0];
      case final named when archive != null && named == '$archive':
        folders = [archive];
      default:
        return 'it changes message $id in a folder of the inbox that is not '
            'the archive folder, as Smartschool named it (its folder tree or '
            'Messages page)';
    }
    if (!folders.any((folder) => _listed.contains((id, box, folder)))) {
      final where = switch (folders) {
        [0] => 'the inbox',
        [final folder] => 'the archive folder ($folder) of the inbox',
        _ => 'the inbox or its archive folder (${folders.last})',
      };
      return "Smartschool did not list message $id in $where with the run's "
          'subject: it is not a message this run sent (#61)';
    }
    if (!_markable.contains(id)) {
      return 'message $id is not one this run sent and checked to change its '
          'read state and flag';
    }
    if (_moveRequested.contains((id, box))) {
      return 'the inbox copy of message $id was moved to the trash already in '
          'this run';
    }
    return null;
  }

  /// The path of MessagesService.moveToArchive's request.
  static const _archivePath = '/Messages/Xhr/archivemessages';

  /// Why the move to the archive with the form body [data] may not go out,
  /// or `null` (#64).
  ///
  /// It names the messages only (`msgIDs[]`), not a box: the archive is a
  /// folder of the inbox, and the live suite sends it only to move the inbox
  /// copy of a message it sent there, one message per request, once: a copy
  /// that Smartschool listed in the inbox with the run's subject, and that
  /// the run checked there. The inbox no longer lists it then, so a move to
  /// the trash out of the inbox needs a new listing there.
  String? _archiveRefusal(Object? data) {
    if (data is! String) return 'it carries no form body';
    final fields = [
      for (final pair in data.split('&'))
        if (pair.isNotEmpty) pair.split('='),
    ];
    if (fields.length != 1) {
      return 'it archives ${fields.length} messages at once: the live suite '
          'archives one message per request';
    }
    final field = fields.single;
    final id =
        field.length == 2 && Uri.decodeQueryComponent(field[0]) == 'msgIDs[]'
        ? int.tryParse(Uri.decodeQueryComponent(field[1]))
        : null;
    if (id == null) return 'its move to the archive names no message';
    if (id <= 0) {
      return 'it archives message $id, which names no message: the live '
          'suite archives only messages it sent (#61)';
    }
    if (_archiveRequested.contains(id)) {
      return 'message $id was moved to the archive already in this run';
    }
    final inbox = BoxType.inbox.value;
    if (_moveRequested.contains((id, inbox))) {
      return 'the inbox copy of message $id was moved to the trash already in '
          'this run';
    }
    if (!_listed.contains((id, inbox, 0))) {
      return 'Smartschool did not list message $id in the inbox with the '
          "run's subject: it is not a message this run sent (#61)";
    }
    if (!_archivable.contains(id)) {
      return 'message $id is not one this run sent and checked in the inbox '
          'to archive';
    }
    _archiveRequested.add(id);
    _listed.remove((id, inbox, 0));
    return null;
  }

  /// The fields of the switch of the setting "Toon personen van andere
  /// scholen" (#238): those of its URL, and no other.
  static const _otherSchoolsSwitchFields = {
    'module',
    'file',
    'function',
    'val',
  };

  /// Why the GET [uri] to the recipient search (`file=searchUsers`) may not
  /// go out, or `null` (#238): only the switch of the account's setting
  /// "Toon personen van andere scholen" (`function=changesgr`) goes out,
  /// with `val` `0` or `1`, each field once, and no other field (no
  /// `uniqueUsc`: it changes the account, not a compose form), as
  /// MessagesService sends it for `includeOtherSchools`.
  String? _otherSchoolsSwitchRefusal(Uri uri) {
    final fields = uri.queryParametersAll;
    if (uri.queryParameters['function'] != 'changesgr') {
      return 'the live suite sends no GET to searchUsers but the switch of '
          '"Toon personen van andere scholen" (changesgr, #238)';
    }
    final value = uri.queryParameters['val'];
    if (value != '0' && value != '1') {
      return 'its val is not 0 or 1: the switch of "Toon personen van andere '
          'scholen" sets it on or off, nothing else (#238)';
    }
    if (!fields.keys.toSet().containsAll(_otherSchoolsSwitchFields) ||
        fields.keys.any((key) => !_otherSchoolsSwitchFields.contains(key)) ||
        fields.values.any((values) => values.length != 1)) {
      return 'it has other fields than ${_otherSchoolsSwitchFields.join(', ')}, '
          'each once, as MessagesService sends the switch of "Toon personen '
          'van andere scholen" (#238)';
    }
    otherSchoolsSwitches++;
    return null;
  }

  /// Keeps what Smartschool's answer [body] to a recipient search says of
  /// the setting "Toon personen van andere scholen" in [otherSchoolsOn]
  /// (#238). An answer the guard cannot read says nothing: the library
  /// reports it.
  void _recordSearchAnswer(String body) {
    String? value;
    try {
      final details = XmlInterface.parseResponse(body, './/results/sgrdetails');
      if (details.isNotEmpty) value = '${details.first['dosgrsearch']}'.trim();
    } on FormatException {
      value = null;
    }
    otherSchoolsOn = switch (value) {
      '1' => true,
      '0' => false,
      _ => null,
    };
  }

  /// The selection that MessagesService.searchRecipientsForCompose sends
  /// with a search: none.
  static const _emptySelection = '<results></results>';

  /// Why the recipient search with the fields [data] may not go out, or
  /// `null` (#97): only on a compose form loaded through the guard, and with
  /// the empty selection the library sends.
  String? _searchRefusal(Object? data) {
    if (data is! Map) return 'it carries no form fields';
    final form = _formRefusal(data['uniqueUsc']);
    if (form != null) return form;
    if (data['xml'] != _emptySelection) {
      return 'its selection (xml) is not the empty one the library sends '
          '($_emptySelection)';
    }
    searches++;
    return null;
  }

  String? _addRefusal(Object? data) {
    final own = _own;
    if (own == null) return 'the own account of the run is not known yet';
    if (data is! Map) return 'it carries no form fields';
    final formRefusal = _formRefusal(data['uniqueUsc']);
    if (formRefusal != null) return formRefusal;
    if (data['typeId'] != 'users') {
      return 'it registers a group; the live suite sends to the own account '
          'only';
    }
    if (!const {'0', '2', '3'}.contains(data['type'])) {
      return 'it registers a recipient in another field than To, CC or BCC';
    }
    if (data['id'] != '${own.userId}' ||
        data['ssid'] != '${own.ssId}' ||
        data['userlt'] != '${own.userLt}') {
      return 'it registers someone other than the own account';
    }
    return null;
  }

  String? _removeRefusal(Object? data) {
    if (data is! Map) return 'it carries no form fields';
    return _formRefusal(data['uniqueUsc']);
  }

  String? _uploadRefusal(Object? data) {
    if (data is! FormData) return 'it is not a multipart upload';
    final folder = _field(data, 'uploadDir');
    final handedOut =
        _uploadDirs.contains(folder) && !_uploadDirsTaken.contains(folder);
    if (folder == null ||
        !(handedOut || _forms.values.any((f) => f.randomDir == folder))) {
      return 'it uploads to a folder that is neither the one of a compose '
          'form loaded through the guard nor an upload directory handed out '
          'through it and not yet taken into Intradesk, a lesfiche or an LVS '
          'note (#128, #129, #263)';
    }
    if (data.files.isEmpty) return 'it uploads no file';
    for (final file in data.files) {
      final name = file.value.filename ?? '';
      if (!name.startsWith(liveFilePrefix)) {
        return 'it uploads a file that the live suite did not make';
      }
    }
    return null;
  }

  String? _submitRefusal(Uri uri, Object? data) {
    final own = _own;
    if (own == null) return 'the own account of the run is not known yet';
    if (data is! FormData) return 'it is not a multipart submit';
    if (data.files.isNotEmpty) {
      return 'a compose form is submitted without files';
    }
    final fields = {for (final field in data.fields) field.key: field.value};
    if (fields['send'] != 'send') return 'it is not a send';
    final formRefusal = _formRefusal(fields['uniqueUsc']);
    if (formRefusal != null) return formRefusal;
    final form = _forms[fields['uniqueUsc']]!;

    final query = uri.queryParameters;
    if (!_sameQuery(form.url.queryParameters, query)) {
      return 'it goes to another URL than its compose form was loaded from';
    }
    for (final name in const ['boxType', 'composeType', 'msgID']) {
      if (fields[name] != query[name]) {
        return 'its $name does not match its URL';
      }
    }
    switch (query['composeType']) {
      case '0':
        break;
      case '1' || '2':
        final target = int.tryParse(query['msgID'] ?? '');
        if (query['boxType'] != BoxType.inbox.value ||
            target == null ||
            !_replyTargets.contains(target)) {
          return 'it replies to a message that this run did not send to the '
              'own account only';
        }
      default:
        return 'it is neither a new message nor a reply';
    }

    if (form.recipients.isEmpty) return 'its compose form has no recipient';
    if (!form.recipients.values.every((r) => r.isOwn(own))) {
      return 'its compose form has someone other than the own account '
          'registered';
    }
    if (fields['copyToLVS'] != LvsCopy.none.value) {
      return 'it stores the message in the LVS';
    }
    if ((fields['sendDate'] ?? '').isNotEmpty) {
      return 'it schedules the message for later';
    }
    if (!_isRunSubject(fields['subject'] ?? '')) {
      return 'its subject does not start with "$_tagged"';
    }
    if (submits >= maxSubmits) {
      return 'the run sent $maxSubmits messages already, its maximum';
    }
    submits++;
    return null;
  }

  /// Why the compose form with [uniqueUsc] may not be used, or `null`.
  String? _formRefusal(Object? uniqueUsc) {
    final form = _forms[uniqueUsc];
    if (form == null) {
      return 'its compose form was not loaded through the guard';
    }
    final unusable = form.unusable;
    if (unusable != null) return 'its compose form is unusable: $unusable';
    return null;
  }

  // -------------------------------------------------------------------------
  // Answers
  // -------------------------------------------------------------------------

  /// Why [response] may not reach the library, or `null` when it may; keeps
  /// track of the compose forms and what is registered on them.
  String? _answerRefusal(Response<dynamic> response) {
    final options = response.requestOptions;
    final uri = options.uri;
    final query = uri.queryParameters;
    final body = response.data is String ? response.data as String : '';
    if (uri.path == _archivePath) {
      _recordArchiveAnswer(options.data, body);
      return null;
    }
    if (uri.path.startsWith('/intradesk/') ||
        uri.path == _uploadDirectoryPath) {
      _recordIntradeskAnswer(options, response.statusCode ?? 0, body);
      return null;
    }
    if (uri.path.startsWith(_lessonContentApi)) {
      _recordLessonContentAnswer(options, response.statusCode ?? 0, body);
      return null;
    }
    if (uri.path.startsWith(_labelsApi)) {
      _recordLabelAnswer(options, response.statusCode ?? 0, body);
      return null;
    }
    if (uri.path.startsWith('/planner/')) {
      _recordPlannerAnswer(options, response.statusCode ?? 0, body);
      return null;
    }
    if (options.method.toUpperCase() == 'GET' &&
        uri.path == '/' &&
        query['module'] == 'Profile' &&
        query['file'] == 'mygroups') {
      _recordMyGroupsAnswer(response.statusCode ?? 0, body);
      return null;
    }
    if (uri.path.startsWith('/LVS/') ||
        (uri.path == '/' && query['module'] == 'LVS')) {
      _recordLvsAnswer(options, body);
      return null;
    }
    if (uri.path != '/' || query['module'] != 'Messages') return null;
    switch ((options.method.toUpperCase(), query['file'], query['function'])) {
      case ('GET', 'index', 'main'):
        final folder = MessagesService.parseArchiveBoxIdFromMessagesHtml(body);
        if (folder != null && folder > 0) _archiveFolders.add(folder);
      case ('GET', 'composeMessage', _):
        _recordForm(uri, body);
      case ('POST', 'searchUsers', null):
        _recordSearchAnswer(body);
      case ('POST', 'searchUsers', 'addUserToSelected'):
        return _addedRefusal(options.data, body);
      case ('POST', 'searchUsers', 'deleteUsersFromSelected'):
        _recordRemoved(options.data, body);
      case ('POST', 'dispatcher', _):
        _noteUnexpectedAnswer(options.data, response, body);
        _recordCommandAnswer(options.data, body);
    }
    return null;
  }

  /// Records what the LVS's answer [body] to [options] says of the run's
  /// writes (#258): the test pupil, from an answer to a pupil search for the
  /// text of [lvsWritePupil]; the run's notes, from the answers to its saves
  /// (`showStartPage`) and edits (`renderPupilNotes`, #261), to its deletes
  /// (`updateDelItems`), and,
  /// once a save went out, to a read of the test pupil's notes of a category
  /// (`renderPupilNotes`). An answer it cannot read records nothing.
  void _recordLvsAnswer(RequestOptions options, String body) {
    final uri = options.uri;
    final method = options.method.toUpperCase();
    final pupil = lvsWritePupil;
    if (pupil == null) return;
    if (method == 'GET' && uri.path == '/LVS/Spotlight') {
      if (uri.queryParameters['searchVal']?.trim() == pupil.search) {
        _lvsWriteSearches.add(_onlyLvsPupil(body));
      }
      return;
    }
    final query = uri.queryParameters;
    if (method != 'POST' ||
        uri.path != '/' ||
        query['file'] != 'dispatcher' ||
        query.containsKey('function')) {
      return;
    }
    final data = options.data;
    final one = _singleCommand(data is Map ? data['command'] : null);
    final target = lvsWriteTarget;
    if (one == null || target == null) return;
    final params = one.params;
    final itemId = int.tryParse(params['itemID'] ?? '');
    final categoryId = int.tryParse(params['catID'] ?? '');
    switch ((one.subsystem, one.action)) {
      case ('lvs_pupils', 'savePupilNotes'):
        for (final (id, category) in _lvsStartPageNotes(body, target.pupilId)) {
          if (category == categoryId) _lvsNotes[id] = category;
        }
      case ('lvs_pupils', 'editPupilNotes'):
        // The LVS answers an edit with the notes of the category
        // (renderPupilNotes, seen live, #261), where the old ID is gone;
        // the short answer of a save is read too.
        final notes = [
          for (final note in [
            ..._lvsStartPageNotes(body, target.pupilId),
            ..._lvsCategoryRunNotes(body, target.pupilId),
          ])
            if (note.$2 == categoryId) note,
        ];
        if (notes.isEmpty) return;
        _lvsNotes.remove(itemId);
        for (final (id, category) in notes) {
          _lvsNotes[id] = category;
        }
      case ('lvs_items', 'delItem'):
        for (final handler in _lvsActionData(body, 'updateDelItems')) {
          if (handler.getElement('check')?.innerText.trim() == '1' &&
              int.tryParse(
                    handler.getElement('itemID')?.innerText.trim() ?? '',
                  ) ==
                  itemId) {
            _lvsNotes.remove(itemId);
          }
        }
      case ('lvs_cats', 'getUserCatItems')
          when lvsNoteSaves > 0 && params['userID'] == '${target.pupilId}':
        for (final (id, category) in _lvsCategoryRunNotes(
          body,
          target.pupilId,
        )) {
          _lvsNotes[id] = category;
        }
    }
  }

  /// The notes of the run in [body], an answer with the notes of a category
  /// of the pupil [pupilId] (`renderPupilNotes`, #161: a `content` whose
  /// child [3] is the pupil's ID and [10] the notes): the answer to a read
  /// of the category, and to an edit (#261), as (ID, category).
  Iterable<(int, int)> _lvsCategoryRunNotes(String body, int pupilId) => [
    for (final content in _lvsActionData(body, 'renderPupilNotes'))
      if (content.childElements.toList() case final parts
          when parts.length > 10 && parts[3].innerText.trim() == '$pupilId')
        for (final note in parts[10].childElements) ?_lvsRunNote(note, pupilId),
  ];

  /// The one pupil of [body], the LVS's answer to a pupil search (`{"pupils":
  /// [{"userID", "classID", ...}], ...}`, #160), as (pupil ID, class ID), or
  /// `null` when it names none, several, or none the guard can read.
  static (int, int)? _onlyLvsPupil(String body) {
    final Object? answer;
    try {
      answer = jsonDecode(body);
    } on FormatException {
      return null;
    }
    final pupils = answer is Map ? answer['pupils'] : null;
    if (pupils is! List || pupils.length != 1) return null;
    final only = pupils.single;
    if (only is! Map) return null;
    final id = int.tryParse('${only['userID']}');
    final classId = int.tryParse('${only['classID']}');
    if (id == null || classId == null || id <= 0 || classId <= 0) return null;
    return (id, classId);
  }

  /// The data of each action named [command] in [body], an answer of the
  /// LVS's XML dispatcher (`<action><subsystem/><command/><data>`): the one
  /// element of its `<data>`. None for an answer that is not XML.
  static Iterable<XmlElement> _lvsActionData(String body, String command) {
    final XmlDocument document;
    try {
      document = XmlDocument.parse(body);
    } on XmlException {
      return const [];
    }
    return [
      for (final action in document.findAllElements('action'))
        if (action.childElements.toList() case [_, final name, final data, ...]
            when name.innerText.trim() == command &&
                data.childElements.length == 1)
          data.childElements.single,
    ];
  }

  /// The notes of the run in [body], the short answer to a save or an edit
  /// of an LVS note (`showStartPage`, #260: a `content` with `check` 1 and
  /// `pupilnotes`, one `pupilnote` per pupil with its `userID` and `notes`),
  /// of the pupil [pupilId], as (ID, category).
  Iterable<(int, int)> _lvsStartPageNotes(String body, int pupilId) => [
    for (final content in _lvsActionData(body, 'showStartPage'))
      if (content.getElement('check')?.innerText.trim() == '1')
        for (final pupilNote
            in content.getElement('pupilnotes')?.childElements ??
                const <XmlElement>[])
          if (pupilNote.getElement('userID')?.innerText.trim() == '$pupilId')
            for (final note
                in pupilNote.getElement('notes')?.childElements ??
                    const <XmlElement>[])
              ?_lvsRunNote(note, pupilId),
  ];

  /// The LVS note [note] as (ID, category), when it is a note of the pupil
  /// [pupilId] with a title after the run; `null` otherwise. A note's
  /// children are known by position (#161: [0] itemID, [2] pupilID, [3]
  /// catID, [4] title).
  (int, int)? _lvsRunNote(XmlElement note, int pupilId) {
    final parts = note.childElements.toList();
    if (parts.length < 5) return null;
    final id = int.tryParse(parts[0].innerText.trim());
    final category = int.tryParse(parts[3].innerText.trim());
    if (id == null ||
        id <= 0 ||
        category == null ||
        category <= 0 ||
        parts[2].innerText.trim() != '$pupilId' ||
        !parts[4].innerText.trim().startsWith(_lvsTitleStart)) {
      return null;
    }
    return (id, category);
  }

  /// Keeps Smartschool's answer [body] to the XML command with the fields
  /// [data] in [unexpectedAnswers] when it is not XML, and prints it when the
  /// test fails (#106).
  void _noteUnexpectedAnswer(
    Object? data,
    Response<dynamic> response,
    String body,
  ) {
    final trimmed = body.trim();
    if (trimmed.isEmpty || _isXml(trimmed)) return;
    final command = data is Map ? data['command'] : null;
    final action = command is String
        ? _text(XmlDocument.parse(command), 'action')
        : '(no command)';
    final page = SmartschoolUnexpectedPageError.fromPage(
      body,
      action: action,
      statusCode: response.statusCode,
      contentType: response.headers.value(Headers.contentTypeHeader),
    );
    final line = [
      'Smartschool answered "$action" with something that is not XML '
          '(#106): status ${response.statusCode}',
      page.contentType ?? 'no content type',
      page.isLoginPage ? 'its login page' : 'not its login page',
      if (page.title != null) 'title "${page.title}"',
      if (page.heading != null) 'heading "${page.heading}"',
      'text "${page.excerpt ?? ''}"',
    ].join(', ');
    unexpectedAnswers.add(line);
    try {
      printOnFailure(line);
    } on StateError {
      // Not in a test: the line is in unexpectedAnswers.
    }
  }

  /// Whether [body], a trimmed answer, is an XML document, and not an HTML
  /// page (which can be one too).
  static bool _isXml(String body) {
    if (_htmlStart.hasMatch(body)) return false;
    try {
      XmlDocument.parse(body);
      return true;
    } on XmlException {
      return false;
    }
  }

  static final _htmlStart = RegExp(
    r'^<(!doctype\s+html|html)\b',
    caseSensitive: false,
  );

  /// Keeps the compose form of [html], loaded from [url], with the
  /// recipients it names: a reply form has them registered already.
  void _recordForm(Uri url, String html) {
    final hidden = MessagesService.parseHiddenFields(html);
    final uniqueUsc = hidden['uniqueUsc'] ?? '';
    if (uniqueUsc.isEmpty) return;
    final form = _Form(url, hidden['randomDir'] ?? '');
    final page = html_parser.parse(html);
    for (final span in page.querySelectorAll('div.receiverSpan')) {
      final a = span.attributes;
      final recipient = _Recipient(
        type: a['typeatt'] ?? '0',
        id: a['idatt'] ?? '',
        ssId: a['ssidatt'] ?? '',
        userLt: a['userltatt'] ?? '0',
        realUserId: a['realuserid'] ?? '',
        isUser: a['typeidatt'] == 'users',
      );
      form.recipients[recipient.key] = recipient;
    }
    _forms[uniqueUsc] = form;
  }

  /// Checks that Smartschool's answer [body] to `addUserToSelected` with the
  /// fields [data] registered the own account only, and keeps what it
  /// registered. An answer the guard cannot read makes the form unusable.
  String? _addedRefusal(Object? data, String body) {
    final form = _forms[(data as Map)['uniqueUsc']]!;
    if (body.trim().isEmpty) return null; // Nothing registered.
    final Iterable<XmlElement> users;
    try {
      users = XmlDocument.parse(body).findAllElements('user');
    } on XmlException {
      form.unusable = 'an answer to addUserToSelected was not XML';
      return form.unusable;
    }
    for (final user in users) {
      final recipient = _Recipient(
        type: _text(user, 'type'),
        id: _text(user, 'userID'),
        ssId: _text(user, 'ssID'),
        userLt: _text(user, 'userLT'),
        realUserId: _text(user, 'realUserId'),
        isUser: _text(user, 'typeId') == 'users',
      );
      form.recipients[recipient.key] = recipient;
      if (!recipient.isOwn(_own!)) {
        form.unusable =
            'Smartschool registered someone other than the own '
            'account on it';
        return form.unusable;
      }
    }
    return null;
  }

  /// Drops the recipients that Smartschool's answer [body] to
  /// `deleteUsersFromSelected` lists as taken off the form. An answer the
  /// guard cannot read takes nothing off.
  void _recordRemoved(Object? data, String body) {
    final form = _forms[(data as Map)['uniqueUsc']];
    if (form == null || body.trim().isEmpty) return;
    try {
      for (final user in XmlDocument.parse(body).findAllElements('user')) {
        form.recipients.remove(
          _Recipient.keyOf(
            _text(user, 'type'),
            _text(user, 'userID'),
            _text(user, 'ssID'),
            _text(user, 'userLT'),
          ),
        );
      }
    } on XmlException {
      return;
    }
  }

  void _recordCommandAnswer(Object? data, String body) {
    final command = data is Map ? data['command'] : null;
    if (command is! String) return;
    final xml = XmlDocument.parse(command);
    switch (_text(xml, 'action')) {
      case 'requestmovelist' when _text(xml, 'subsystem') == 'quickactions':
        _recordFolderTree(body);
      case 'message list':
        _recordListed(xml, body);
      case 'quickmove messages':
        final id = int.tryParse(_param(xml, 'msgID') ?? '');
        if (id == null) return;
        trashMoveAnswers[(id, _param(xml, 'boxType') ?? '')] = body;
      case final action when _markActions.contains(action):
        final id = int.tryParse(_param(xml, 'msgID') ?? '');
        if (id == null) return;
        markAnswers.add((action: action, id: id, answer: body));
    }
  }

  /// Keeps the archive folder that Smartschool's answer [body] to
  /// `requestmovelist` names (#141): the folder of the inbox with the
  /// archive's description, read as MessagesService.getFolders reads the
  /// tree (MessagesService.parseFolders). MessagesService.getArchiveBoxId
  /// reads the archive there first, so the guard must know it from there
  /// too, or it refuses the run's moves out of the archive. An answer the
  /// guard cannot read names none; one that names several archives makes
  /// the guard trust none ([archiveBoxId]).
  void _recordFolderTree(String body) {
    final List<MessageFolder> folders;
    try {
      folders = [
        for (final action in XmlInterface.parseResponse(
          body,
          './/actions/action',
        ))
          if (action['command'] == _folderTreeCommand &&
              action['data'] is String)
            ...MessagesService.parseFolders(action['data'] as String),
      ];
    } on Object {
      return; // The library reports what it cannot read itself.
    }
    for (final folder in MessageFolder.flatten(folders)) {
      if (folder.isArchive && folder.boxType == BoxType.inbox) {
        _archiveFolders.add(folder.id);
      }
    }
  }

  /// The command of the action that holds the folder tree in Smartschool's
  /// answer to `requestmovelist`.
  static const _folderTreeCommand = 'moveToPostboxFinnishTreeRequest';

  /// The path that hands out an upload directory (#128).
  static const _uploadDirectoryPath = '/upload/api/v1/get-upload-directory';

  /// Keeps what Smartschool's answer [body], with [status], to the Intradesk
  /// request [options] (or to a request for an upload directory) says the
  /// run may write in or to (#128): the upload directory it hands out, the
  /// test folder its listings name, the items the run made, and those it
  /// moved to the trash. An answer the guard cannot read says nothing.
  void _recordIntradeskAnswer(RequestOptions options, int status, String body) {
    final path = options.uri.path;
    final method = options.method.toUpperCase();
    Object? json() {
      try {
        return jsonDecode(body);
      } on FormatException {
        return null;
      }
    }

    if (path == _uploadDirectoryPath) {
      final answer = json();
      final dir = answer is Map ? answer['uploadDir'] : null;
      if (status == 200 && dir is String && dir.isNotEmpty) {
        _uploadDirs.add(dir);
      }
      return;
    }
    final rest = _intradeskPath.firstMatch(path)?.group(2);
    if (rest == null) return;
    if (method == 'GET') {
      _recordIntradeskListing(rest, status, json());
      return;
    }
    if (status < 200 || status >= 300) return;
    if (rest == 'folders/' || rest == 'weblinks/') {
      final answer = json();
      final id = answer is Map ? answer['id'] : null;
      if (id is String && id.isNotEmpty) {
        _intradeskMade[id.toLowerCase()] = rest.substring(0, rest.length - 1);
      }
      return;
    }
    if (rest == 'files/upload') {
      final answer = json();
      final files = answer is Map ? answer['files'] : null;
      if (files is Map) {
        for (final id in files.keys) {
          _intradeskMade['$id'.toLowerCase()] = 'files';
        }
      }
      return;
    }
    final trash = _intradeskTrash.firstMatch(rest);
    if (trash != null) _intradeskTrashed.add(trash.group(2)!.toLowerCase());
  }

  /// Keeps what Smartschool's answer [body], with [status], to the Lesfiches
  /// request [options] says the run may write to (#129): the lesfiches it
  /// made (the `id` of a create's answer), and those it moved to the trash
  /// (an answer with no `exceptions`). An answer the guard cannot read says
  /// nothing.
  void _recordLessonContentAnswer(
    RequestOptions options,
    int status,
    String body,
  ) {
    if (status < 200 || status >= 300) return;
    final rest = options.uri.path.substring(_lessonContentApi.length);
    if (rest.startsWith(_teachingAssignments)) {
      _recordTeachingAssignmentAnswer(
        options.method.toUpperCase(),
        rest.substring(_teachingAssignments.length),
        body,
      );
      return;
    }
    if (options.method.toUpperCase() != 'POST') return;
    Object? answer;
    try {
      answer = jsonDecode(body);
    } on FormatException {
      return;
    }
    if (rest == 'lessons/' || rest == 'assignments/') {
      final id = answer is Map ? answer['id'] : null;
      if (id is String && id.isNotEmpty) {
        _lessonContentMade[id.toLowerCase()] = rest.substring(
          0,
          rest.length - 1,
        );
      }
      return;
    }
    if (rest == 'lesson-content/trash/bulk' ||
        rest == 'lesson-content/restore/bulk') {
      final exceptions = answer is Map ? answer['exceptions'] : null;
      final data = options.data;
      final list = data is Map ? data['lessonContent'] : null;
      if (exceptions is! List || exceptions.isNotEmpty || list is! List) {
        return;
      }
      for (final entry in list) {
        if (entry is Map && entry['id'] is String) {
          final id = (entry['id'] as String).toLowerCase();
          if (rest == 'lesson-content/trash/bulk') {
            _lessonContentTrashed.add(id);
          } else {
            _lessonContentTrashed.remove(id);
          }
        }
      }
      return;
    }
    if (rest == 'lesson-content/duplicate/bulk') {
      // The copies, keyed by the lesfiche they copy (#227).
      final copies = answer is Map ? answer['lessonContent'] : null;
      if (copies is! Map) return;
      for (final copy in copies.values) {
        if (copy is Map &&
            copy['id'] is String &&
            (copy['type'] == 'lessons' || copy['type'] == 'assignments')) {
          _lessonContentMade[(copy['id'] as String).toLowerCase()] =
              copy['type'] as String;
        }
      }
    }
  }

  /// Keeps the test folder that the Intradesk listing [answer] of [rest]
  /// (`directory-listing/forTreeOnlyFolders[/<id>]`) names: `2. SMA` at the
  /// root, and `tests` in it.
  void _recordIntradeskListing(String rest, int status, Object? answer) {
    const listing = 'directory-listing/forTreeOnlyFolders';
    if (status != 200 || answer is! Map) return;
    final folders = answer['folders'];
    if (folders is! List) return;
    final String listed;
    if (rest == listing) {
      listed = '';
    } else if (rest.startsWith('$listing/')) {
      listed = rest.substring(listing.length + 1).toLowerCase();
    } else {
      return;
    }
    final (parentName, folderName) = liveIntradeskFolder;
    for (final folder in folders.whereType<Map<dynamic, dynamic>>()) {
      final id = folder['id'];
      final parent = '${folder['parentFolderId'] ?? ''}'.toLowerCase();
      if (id is! String || parent != listed) continue;
      if (listed.isEmpty && folder['name'] == parentName) {
        _intradeskParents.add(id.toLowerCase());
      } else if (_intradeskParents.contains(listed) &&
          folder['name'] == folderName) {
        _intradeskTestFolders.add(id.toLowerCase());
      }
    }
  }

  /// Keeps Smartschool's answer [body] to the move to the archive with the
  /// form body [data], which the guard let out with one message ID.
  void _recordArchiveAnswer(Object? data, String body) {
    if (data is! String) return;
    final id = int.tryParse(Uri.decodeQueryComponent(data.split('=').last));
    if (id != null) archiveAnswers[id] = body;
  }

  /// Keeps the copies of the run's messages that Smartschool's answer [body]
  /// to the `message list` [command] lists: the headers with the run's
  /// subject, read as MessagesService.getHeaders reads them, when the list
  /// is of the inbox or the sent box, by the folder listed (`0` for the box
  /// itself). An answer the guard cannot read lists none, so no move of what
  /// it lists goes out.
  void _recordListed(XmlDocument command, String body) {
    final box = _param(command, 'boxType') ?? '';
    if (box != BoxType.inbox.value && box != BoxType.sent.value) return;
    final folder = int.tryParse(_param(command, 'boxID') ?? '');
    if (folder == null || folder < 0) return;
    final List<ShortMessage> headers;
    try {
      headers = XmlInterface.parseResponse(
        body,
        './/messages/message',
      ).map(ShortMessage.fromXml).toList();
    } on Object {
      return; // The library reports what it cannot read itself.
    }
    for (final header in headers) {
      if (_isRunSubject(header.subject)) _listed.add((header.id, box, folder));
    }
  }

  // -------------------------------------------------------------------------
  // Helpers
  // -------------------------------------------------------------------------

  /// The start of the subject of every message of the run, after `Re: ` for
  /// a reply.
  String get _tagged => '$liveSubjectPrefix $runTag ';

  /// Whether [subject] is the subject of a message of the run.
  bool _isRunSubject(String subject) =>
      subject.startsWith(_tagged) || subject.startsWith('Re: $_tagged');

  static String _key(MessageSearchUser user) =>
      '${user.userId}|${user.ssId}|${user.userLt}';

  static String _text(XmlNode node, String name) =>
      node.findAllElements(name).firstOrNull?.innerText.trim() ?? '';

  static String? _param(XmlNode command, String name) => command
      .findAllElements('param')
      .where((param) => param.getAttribute('name') == name)
      .firstOrNull
      ?.innerText
      .trim();

  static String? _field(FormData data, String name) =>
      data.fields.where((field) => field.key == name).firstOrNull?.value;

  static bool _sameQuery(Map<String, String> a, Map<String, String> b) =>
      a.length == b.length && a.entries.every((e) => b[e.key] == e.value);
}

/// A compose form that was loaded through the guard.
class _Form {
  _Form(this.url, this.randomDir);

  /// The URL it was loaded from, which its submit goes to.
  final Uri url;

  /// Its upload folder.
  final String randomDir;

  /// What is registered on it, by [_Recipient.key].
  final Map<String, _Recipient> recipients = {};

  /// Why it may not be used anymore, or `null`.
  String? unusable;
}

/// A recipient registered on a compose form, as its entry on the form
/// (`div.receiverSpan`) and Smartschool's answers to `addUserToSelected` and
/// `deleteUsersFromSelected` name it.
class _Recipient {
  _Recipient({
    required this.type,
    required this.id,
    required this.ssId,
    required this.userLt,
    required this.realUserId,
    required this.isUser,
  });

  /// The field: `0` To, `2` CC, `3` BCC (`1`, `4`, `5` co-account fields).
  final String type;

  /// The ID with Smartschool's prefix (`U` for a user), as `idatt`/`userID`.
  final String id;
  final String ssId;
  final String userLt;
  final String realUserId;
  final bool isUser;

  String get key => keyOf(type, id, ssId, userLt);

  static String keyOf(String type, String id, String ssId, String userLt) =>
      '$type|$id|$ssId|$userLt';

  bool isOwn(MessageSearchUser own) =>
      isUser &&
      realUserId == '${own.userId}' &&
      id == 'U${own.userId}' &&
      ssId == '${own.ssId}' &&
      userLt == '${own.userLt}';
}
