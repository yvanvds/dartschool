# Planner

The reference of `PlannerService`, moved here from the README as pub.dev limits `README.md` to 256 KB (#199). The README keeps its overview, with a short example: [`PlannerService`](../README.md#plannerservice).

## `PlannerService`

### Calendars

| Calendar | ID | Example |
|---|---|---|
| `PlannerCalendar.user(id)` | the whole user ID `{platformId}_{userId}_{coaccount}` | `4069_146_0` |
| `PlannerCalendar.group(id)` | a class, `{platformId}_{groupId}` | `4069_2001` |
| `PlannerCalendar.location(id)` | a location, `{platformId}_{itemId}` | `4069_<item UUID>` |

`ownCalendar()` gives the planner of the authenticated user (from `authenticatedUser.id`; note that `getCurrentUser().id` is only the middle part of that ID). The users, classes and locations an element names give their own calendar: `element.organiserUsers.first.calendar`, `element.participantGroups.first.calendar`, `element.locations.first.calendar` (a location's calendar ID joins its platform ID and its item ID; the planner answers the bare item ID with `400`). The constructors check the form of the ID and throw an `ArgumentError` for another one.

### Finding a calendar by name

`searchCalendars(text)` does what the planner's search field ("Zoek een planner") does: it finds the users, classes and locations whose name holds the text (`6A` finds `6A1` and `6A2`, `Janssens` every Janssens, `101` the room), each with its `calendar`:

| Hit (`kind`) | Planner type (`typeName`) | `calendar` |
|---|---|---|
| `PlannerSearchResultKind.user` | `user` | `PlannerCalendar.user(id)` |
| `PlannerSearchResultKind.group` | `group` | `PlannerCalendar.group(id)` |
| `PlannerSearchResultKind.location` | an item of the location module (`location` in `origin.modules`), `mini-db-2` on the live site | `PlannerCalendar.location(id)` |
| `PlannerSearchResultKind.other` | anything else | `null` |

**Users are not told apart**: teachers, pupils and co-accounts come with the same fields, and no field says which is which. A co-account has an ID of its own (ending in its number, such as `_1`) and a `description` such as `Interimaris van ...`; the `title` of the pupils seen live ended in their class, but that is display text, which the library does not rely on. To keep teachers only, compare the user ID (the middle part of the calendar ID) with `SkoreService.getTeachers()`. The search is a `POST quick-search/planner/search` with `{"searchString": text, "searchOptions": []}`, as the web client sends it; it only reads. The planner's `include-deleted` option is not sent, and the favourites of the search (which the planner keeps per user) are not touched.

### Naming a calendar by its ID

`getCalendar(calendar)` names a calendar by its ID, as the planner's search names it (a `PlannerSearchResult` whose `calendar` is the one asked for: `name`, `title`, `description`, `isDeleted`, ...), or returns `null` when the planner does not know the ID (#127). This tells a calendar ID that names no planner from a planner with nothing planned, which `getPlannedElements` does not: the planner does not check the ID whose elements it lists (seen live, 2026-10-05):

| Calendar ID | `getPlannedElements` | `getCalendar` |
|---|---|---|
| a user, class or room with nothing planned | `[]` | the user, class or room |
| a room the planner does not have | `[]` | `null` |
| a user or class the planner does not have (a made-up ID, a co-account number the user does not have, an ID of another platform) | `SmartschoolPlannerError` with `statusCode` `500` | `null` |
| a group the planner's search does not find either (seen live: groups with the icon `star_green`, whose planner page `/planner/main/group/{id}` does name them) | `[]` | `null` |

- A **deleted user** is named, with `isDeleted` set (the search leaves deleted users out).
- The **own calendar** is named after the authenticated user (`authenticatedUser.name`): the planner itself names it `%quicksearch.me%` (`Mezelf` in the web client).
- The lookup is a `POST quick-search/planner/start` with `{"users": [], "groups": [], "miniDbItems": []}` and the calendar ID in the list of its kind (a location in `miniDbItems`): the request with which the planner's web client opens its search field, whose `selection` names the calendars it is given. It only reads; the search's suggestions and the user's favourites in its answer are not returned.
- A `SmartschoolPlannerError` when the planner answers with another status (`500` for a class ID whose part after the platform ID is not a number, such as `4069_abc`), or names another calendar than the one asked for (it reads the parts of a user or class ID as numbers, and answered `4069_04256` as `4069_4256`).
- Whether the planner names other users' calendars for an account that may not see other planners was not tried.

### Assignment types and workload

What a caller needs to answer "when is a good moment for a test in class X": the school's assignment types, the assignments of the class in a period (of all its teachers, with their type), and the workload figures the planner itself uses, per day or for one moment. The library returns these facts as the planner gives them; choosing the moment (no other test that day, not right before an exam, ...) is up to the caller.

```dart
final types = await planner.getAssignmentTypes();  // List<PlannerAssignmentType>: GO, GT, KO, ...

final assignments = await planner.getAssignmentsOfGroups(
  groupIds: [klas.id],                             // '4069_2001'; several classes in one request
  from: DateTime(2026, 10, 5),
  to: DateTime(2026, 10, 9, 23, 59, 59),
);                                                 // List<PlannedElement>
for (final a in assignments) {
  print('${a.period.from} ${a.assignmentType?.abbreviation} ${a.name} '
      '(${a.organiserUsers.first.name})');
}

final load = await planner.getWorkloadSchedule(
  groupIds: [klas.id],
  from: DateTime(2026, 10, 5),
  to: DateTime(2026, 10, 9, 23, 59, 59),
);                                                 // Map<DateTime, List<PlannerGroupWorkload>>
for (final MapEntry(key: day, value: groups) in load.entries) {
  for (final g in groups) {
    print('$day ${g.group.name}: weight ${g.weight}, ${g.setting?.name}');
  }
}

// The check the planner runs before it saves an assignment.
final now = await planner.calculateWorkload(
  groupIds: [klas.id],
  from: DateTime(2026, 10, 6, 8, 30),
  to: DateTime(2026, 10, 6, 9, 20),
);                                                 // List<PlannerGroupWorkload>
```

- `groupIds` are class IDs `{platformId}_{groupId}`: the `id` of a class's `PlannerCalendar` (from `searchCalendars`) or of a `PlannerGroup` an element names. Each goes out once. No class, an ID in another form, or `to` before `from` throws an `ArgumentError` before anything is sent. `from` and `to` go out as for `getPlannedElements`.
- `getAssignmentsOfGroups` returns the assignments as the planner's workload view lists them, in the planner's order (not by date). An assignment of several classes comes once, with all its classes in `participantGroups`, also those that were not asked for. The same assignments are in each class calendar (`getPlannedElements` with `PlannedElementType.assignment`), one request per class.
- `getWorkloadSchedule` returns, per day the planner names (a local `DateTime` at midnight, in date order), a `PlannerGroupWorkload` per class: the planner's `weight` and `concurrentWeight` and the class's workload `setting` (name, `limit`, allowed assignment types). An empty schedule is an empty map.
- **The figures are returned as they are**: what `weight` and `concurrentWeight` add up was not checked. At the school seen live every assignment type had weight `0` and every class the setting `Geen limiet` (limit `-1` per `day`, `soft`), so the weights stayed `0`, also on days with tests: there, the assignments per day (with their type and teacher) are what says something.
- The workload calls are POSTs that only read, as the planner's web client sends them (checked in its code, and called live): `workload/planned-elements?from=&to=` with `{"users": [], "groups": [...], "courses": []}`, `workload/schedule?from=&to=` with `{"groups": [...]}`, and `workload/calculate` with the period and `{"users": [], "groups": [...], "groupFilters": {}}`; `calculate` saves nothing. The assignment types come from `GET /lesson-content/api/v1/assignments/applicable-assignment-types`.

### Lessons in the own planner

> **Warning:** these calls change the live planner. Pupils of the hour's classes see a lesson's name and public info as soon as it is planned.

```dart
final me = await planner.ownCalendar();
final slot = (await planner.getPlannedElements(
  me,
  from: DateTime(2026, 11, 20, 11, 10),
  to: DateTime(2026, 11, 20, 12),
  types: {PlannedElementType.placeholder},
)).single;                                         // an empty lesson hour

final lesson = await planner.planLesson(
  placeholder: slot,
  name: 'Lussen: for en while',
  publicInfo: '<p>Breng je laptop mee.</p>',       // HTML, what pupils see
  privateInfo: '<p>Oefening 3 overslaan.</p>',     // HTML, what pupils do not see
);                                                 // PlannedElementDetail, a new ID

await planner.renameElement(lesson, 'Lussen: for, while en break');
await planner.changePublicInfo(lesson, '<p>Breng je laptop <strong>opgeladen</strong> mee.</p>');
await planner.changePrivateInfo(lesson, '<p>Oefening 3 en 4 overslaan.</p>');
// Its learning goals (#226): `goal` a SelectableGoal of GoalService.getCurriculum.
await planner.changeGoals(lesson, [...?lesson.goals, goal.ref]);

final emptyAgain = await planner.clearLesson(lesson); // the slot again, with a new ID

// A lesfiche of the Lesfiches library into the same hour.
final fiche = (await LessonContentService(client).getItems())
    .firstWhere((item) => item.type == LessonContentType.lesson);
final planned = await planner.planLessonContent(
  placeholder: emptyAgain,
  lessonContentId: fiche.id,
);                                                 // named after the lesfiche
await planner.clearLesson(planned);

// A lesson that is already filled (typed in by hand, say), replaced by the
// lesfiche: a new lesson with a new ID, the old one is gone.
final replaced = await planner.replaceWithLessonContent(
  lesson: typedLesson,
  lessonContentId: fiche.id,
);

// One lesfiche into several hours at once, empty or filled.
final result = await planner.planLessonContentInto(
  lessonContentId: fiche.id,
  targets: [replaced, anotherEmptyHour],
);
for (final outcome in result.outcomes) {
  print(outcome.isPlanned
      ? '${outcome.target.period.from}: ${outcome.lesson!.id}'
      : '${outcome.target.period.from}: not planned (${outcome.exception})');
}

// The other way: a lesson typed in by hand, saved as a new lesfiche in the
// Lesfiches library ("Opslaan in Lesfiches"); the lesson stays as it is.
final saved = await planner.saveAsLessonContent(typedLesson); // LessonContentDetail
await LessonContentService(client).trash([saved]);             // to the module's trash
```

> **`privateInfo` is not private to the teacher.** It is the info that pupils do not see; colleagues who can read the lesson (in the calendar of one of its classes, for instance) see it too.

| Method | Request (to `/planner/api/v1/`) | Sent |
|---|---|---|
| `planLesson({placeholder, name, publicInfo, privateInfo, icon})` | `POST planned-placeholders/{platformId}/{id}/replace/planned-lessons/blanco` with the slot's organisers, classes, course, period and rooms, and the lesson's `name`, `publicInfo`, `privateInfo` and `icon` (default `PlannerService.defaultLessonIcon`, `document_observation`) | once |
| `planLessonContent({placeholder, lessonContentId})` | `POST planned-placeholders/{platformId}/{id}/replace/planned-lessons` (without `/blanco`) with the slot's organisers, classes, course, period and rooms, the lesfiche's ID as `sourceId` and its icon (`defaultLessonIcon` when it has none), and no name or info: the planner names the lesson after the lesfiche | once |
| `replaceWithLessonContent({lesson, lessonContentId})` | `POST planned-lessons/replace/planned-lessons/{platformId}/{id}` with the lesson's organisers, classes, course, period and rooms, the lesfiche's ID as `sourceId` and its icon (the body of `planLessonContent`); answered `201` with the new lesson, a new ID | once |
| `planLessonContentInto({lessonContentId, targets})` | `POST planned-elements/replace-with-lesson-content?waitForRefresh=true` with `{"platformId", "sourceId", "sourceType": "lesson", "courses", "visibility": [], "plannedElements": [{"plannedElementId", "platformId", "plannedElementType"}]}`: the lesfiche's platform, ID and courses, the planner's own type of a lesson lesfiche (`lesson`; the Lesfiches module's `lessons` is answered `400`), the copy dialog's "publish now", and the targets; then a `GET` of each new lesson | once |
| `saveAsLessonContent(lesson, {name})` | `POST planned-lessons/{platformId}/{id}/save-in-source-module` with `{"newName"}` (the lesson's name when `name` is `null`), answered `200` with `{}`; the lesfiches are read before and after, and the one new lesson lesfiche of that name is the answer (its detail, read with `LessonContentService`) | once |
| `renameElement(element, newName)` | `POST {plannedElementType}/{platformId}/{id}/rename` with `{"newName"}` | retried once after logging in again |
| `changePublicInfo(element, newInfo)` | `POST .../change-public-info` with `{"newInfo"}` (HTML as given) | retried once after logging in again |
| `changePrivateInfo(element, newInfo)` | `POST .../change-private-info` with `{"newInfo"}`; `info` follows | retried once after logging in again |
| `changeGoals(lesson, goals)` | `POST planned-lessons/{platformId}/{id}/change-goals` with `{"goals": [{id, goalId, leerplanId, type}]}` (the key `goals`, not the Lesfiches module's `newGoals`); answered `200` with the whole lesson | retried once after logging in again |
| `clearLesson(lesson)` | `POST planned-elements/clear` with `{"type": "planned-lessons", "elementId", "elementPlatformId"}`; returns the slot, with a new ID | once |

Each call reads the element again first (its detail, which is up to date at once, unlike the list) and refuses with a `SmartschoolPlannerWriteRefusedError`, sending nothing:

- an element that is **not organised by the authenticated user**: a class calendar also shows colleagues' slots, lessons and assignments, and the planner may even let a user change some of them; the service never does;
- an element whose capabilities do not allow the change: `canUserReplace` to fill a slot; `canUserSaveInSourceModule` to save a lesson as a lesfiche; `canUserEdit` with `canUserRename`, `canUserChangePublicInfo`, `canUserChangePrivateInfo` or `canUserChangeGoals` to edit; `canUserEdit` to clear (as the web client requires);
- for `planLesson` and `planLessonContent`, a slot that is no longer in the period it was read with, or that has participant roles or group filters (never seen on a timetable slot); so for the lesson of `replaceWithLessonContent` and each target of `planLessonContentInto` (also one that is another kind of element now);
- for `planLessonContentInto`, the first target that fails a check refuses the whole call: nothing is sent for the others either;
- for `planLessonContent`, `replaceWithLessonContent` and `planLessonContentInto`, a lesfiche that is not among the user's lesfiches (`LessonContentService.getItems`, read again first), or that is not a lesson lesfiche (`LessonContentType.lesson`): an assignment lesfiche would be planned as an assignment, which the service does not do;
- for `clearLesson`, a lesson that the planner lets the user trash or delete (`canUserTrash`, `canUserDelete`): the lessons in a timetable hour seen live allowed neither, clearing being the planner's way to remove them, and the clear of any other lesson was not tried.

An element that is gone throws a `SmartschoolPlannedElementNotFoundError`, also before anything is sent: a slot that was filled since it was read is gone under its ID. The fill body is built from the slot as read again, not from the listed element. `planLesson` and `planLessonContent` refuse an element that is not a slot, and the calls refuse an empty name, icon or lesfiche ID, with an `ArgumentError` before any request. When `planLessonContent` cannot read the lesfiches, it throws the `SmartschoolLessonContentError` of `LessonContentService`, also before anything is sent. An edit to the value the element has already sends nothing. An info is compared as HTML, there and in the planner's answer (#155): the planner keeps an info in its own form, which need not be the HTML sent character for character (it answers `&quot;`, `&#39;` and `&eacute;` as `"`, `'` and `é`, and keeps `&amp;`, `&lt;` and `&gt;`; seen live, 2026-10-27), so the same text and markup, with its character references decoded, is the same value (`&quot;` and `"`, `&#233;` and `é`, `<BR/>` and `<br>`), and the element returned holds the info in the planner's form. That comparison is public, `PlannerService.sameInfo(a, b)` (#250): the edit returns the element both when it sent the info and when the element had it already, so an app that tells its user "changed" or "already had that info" compares with it (`!PlannerService.sameInfo(detail.publicInfo, newInfo)`), not with `==`, which takes `<br>` and `<br />` for different infos. A name is compared as it is.

**Why a write was refused.** The error says which check refused as a value, so that an app can tell its user why in its own words instead of passing on the library's message (a sentence for a log, which names the method and the element by its type and ID, and ends with "Nothing was sent."):

```dart
try {
  await planner.planLesson(placeholder: slot, name: 'Lussen');
} on SmartschoolPlannerWriteRefusedError catch (e) {
  final hour = e.element;                          // the slot as read again (null when none was read)
  final why = switch (e.reason) {
    PlannerWriteRefusalReason.notOwn =>
      'that hour belongs to ${hour!.organiserUsers.map((u) => u.name).join(', ')}',
    PlannerWriteRefusalReason.notAllowed =>
      'Smartschool does not allow it (${e.capabilityFlags.join(', ')} not set)',
    PlannerWriteRefusalReason.periodChanged =>
      'the hour is at ${hour!.period.from} now',
    _ => e.message,
  };
  print('Not planned: $why.');                     // nothing was sent
}
```

| `reason` (`PlannerWriteRefusalReason`) | From | Adds |
|---|---|---|
| `notOwn` — not organised by the authenticated user | every write that changes an element, and `saveAsLessonContent` | `element` (with its `organiserUsers`) |
| `notAllowed` — the capabilities do not allow the change | every write that changes an element, and `saveAsLessonContent` | `element`; `capabilityFlags`: the flags the write needs that are not set |
| `noLongerASlot` — the slot to fill (or the lesson to replace) is another kind of element now | `planLesson`, `planLessonContent`, `replaceWithLessonContent`, `planLessonContentInto` | `element` |
| `periodChanged` — the slot or lesson is no longer in the period it was read with | `planLesson`, `planLessonContent`, `replaceWithLessonContent`, `planLessonContentInto` | `element`, in the period it has now |
| `participantRoles` — the slot or lesson has participant roles or group filters | `planLesson`, `planLessonContent`, `replaceWithLessonContent`, `planLessonContentInto` | `element` |
| `trashable` — the planner lets the user trash or delete the lesson | `clearLesson` | `element`; `capabilityFlags`: those set of `canUserTrash`, `canUserDelete` |
| `unknownLessonContent` — the lesfiche is not among the user's lesfiches | `planLessonContent`, `replaceWithLessonContent`, `planLessonContentInto` | — |
| `notALessonLessonContent` — the lesfiche is not a lesson one | `planLessonContent`, `replaceWithLessonContent`, `planLessonContentInto` | `lessonContent`: the lesfiche (`LessonContentItem`) |
| `unknownAssignmentType` — the type is not one of the school's | `planAssignment` | `assignmentTypes`: the school's types (`PlannerAssignmentType`) as the check read them (#119) |
| `linkedEvaluation` — the assignment has a linked Skore evaluation | `trashAssignment` | `element` |
| `unknownLessonCluster` — the Lesfiches module answered the read of the lesson cluster with `404` (#230) | `planLessonCluster` | — |
| `sharedMeeting` — the appointment reaches others than the user: extra participants or invite statuses, other organisers, or another calendar than the own (#266); its rooms do not count (#268) | `renameElement`, `changePublicInfo`, `rescheduleMeeting`, `changeMeetingLocations`, `trashMeeting` of an appointment | `element` |
| `recurring` — the appointment repeats (#266) | `renameElement`, `changePublicInfo`, `rescheduleMeeting`, `changeMeetingLocations`, `trashMeeting` of an appointment | `element` |

`element` is the element as the write read it again (its detail, a `PlannedElementDetail`), so its name, period (a `DateTime`), classes, course and organisers are at hand; it is `null` when the check refused before an element was read (a lesfiche, a new assignment's type). `assignmentTypes` is empty for every other reason; for `unknownAssignmentType` it lists the school's types in the planner's order, so that an app can name them to its user, or pick the one it meant (a type the school replaced by one of the same name has a new ID), without reading them again with `getAssignmentTypes`, a read that could differ from the one the check refused on. `reason` is `null` only for an error made without it (its constructor takes the new fields as optional ones).

The fill and the clear are sent **once**: never again after logging in again (a second fill could plan a second lesson). The edits set a value, so they are retried once after logging in again, as a read is. When the planner's answer does not confirm a write (a lesson with the name asked for, or the lesfiche's name, in the slot's period; the element with the new value; a slot of the own planner in the lesson's period), or no usable answer comes in, the call throws a `SmartschoolPlannerSaveUnconfirmedError`: the change may or may not have been made, so read the element again (`getDetail`; it answers `404` for a slot that was filled or a lesson that was cleared) before trying again. Calling the method again is safe in itself: it reads the element first.

Of the planner's trash, the service only uses the move of one own element: an assignment (`trashAssignment`, see *Assignments in the own planner*), a planned lesson cluster (`trashPlannedLessonCluster`), an appointment (`trashMeeting`, see *Appointments in the own planner*) or a to-do (`trashToDo`, see *To-do's in the own planner*). It never uses the planner's `DELETE` of an element (which deletes it for good), the restore from the trash, or its bulk endpoints but `planned-elements/replace-with-lesson-content` (`planLessonContentInto`): not `planned-elements/trash`, `planned-elements/delete`, `planned-elements/bulk/...`, the other `planned-elements/replace-with-...` (a planned lesson, a blank lesson), nor `planned-elements/{calendarType}/{calendarId}/trash?from=&to=`, which moves everything in a period to the trash. Attachments, weblinks, labels, the icon of an existing lesson, rescheduling and lessons outside the timetable are not covered.

**Planning a lesfiche.** The planner makes the lesson from the lesfiche: it takes the lesfiche's name, icon, labels, public and private info and goals, and its attachments and weblinks with their visibility (tried live, #88 and #224). Planning **copies** the lesfiche: a planned lesson has no field that points back to it, and a later change to the lesfiche does not reach the lessons planned from it (tried live, #224). So "linking" a lesson to a lesfiche means replacing its content: `replaceWithLessonContent` replaces one lesson (its name, info and goals are gone, the new lesson has a new ID), and `planLessonContentInto` plans the lesfiche into several hours at once, empty or filled, as the planner's copy dialog does. Planning did not change the lesfiche (the whole list was the same afterwards), and a hidden lesfiche (`isVisible` `false`) was planned like any other. The planner's `update-in-source-module` of a lesson answered `404` on a lesson planned from a lesfiche (tried live): it is not for lesfiches, and the service does not send it.

**Saving a lesson as a lesfiche** (#225). `saveAsLessonContent` is the planner's "Opslaan in Lesfiches": it adds a lesson lesfiche (`LessonContentType.lesson`) to the teacher's own library, with the lesson's icon, public and private info and goals (tried live, 2026-11-01; whether attachments, weblinks and labels are copied was not seen), named after the lesson or `name`. The lesson stays as it is (its name, info, goals, attachments, weblinks, labels and icon were the same afterwards) and keeps no link to the lesfiche; the lesfiche can then be planned into other hours like any other. The module keeps two lesfiches of one name, so a name that is taken makes a second lesfiche of that name. The planner answers `{}`, which does not name the new lesfiche: the call reads the lesfiches before and after the save and takes the one new lesson lesfiche of that name. A save that went out but that the list does not confirm (no such new lesfiche, or more than one, or a list or detail that cannot be read) throws a `SmartschoolPlannerSaveUnconfirmedError`: **look in the lesfiches** (`LessonContentService.getItems`) before trying again, since a second save makes a second lesfiche. It is sent once, never again after logging in again. Only a lesson is saved (an `ArgumentError` for another element): the save of an assignment, a `sourceId`, and the planner's `update-in-source-module` were not tried.

**Learning goals** (#226). `PlannedElementDetail.goals` reads the goals of a lesson (`List<LearningGoalRef>`: `id`, `leerplanId`, `type`, as the planner stores them, without the `goalId` it is sent with; `null` when the planner gives none, as for a timetable slot); `GoalService.resolve` names them (see [`doc/goals.md`](goals.md)). A lesson planned from a lesfiche gets the lesfiche's goals; `changeGoals(lesson, goals)` sets those of an own lesson, one filled in by hand above all. The list **replaces** the goals, as in the planner's web client, which sends its whole selection: to add one, send the lesson's `goals` with it (`[...?lesson.goals, goal]`); empty clears them. It checks the goals as `LessonContentService.changeGoals` does (an `ArgumentError` before anything is sent for a goal ID that is not a UUID, an empty `leerplanId` or `type`, two different goals with one ID; a goal given twice is sent once), refuses an element that is not a lesson (the goals of an assignment were not tried), sends nothing when the lesson has exactly those goals already, and confirms the change by the answer, which must be the lesson with exactly the goals sent; else a `SmartschoolPlannerSaveUnconfirmedError`. Pupils see a lesson's goals. Tried live (2026-11-01) with a goal of a school mini-database on a lesson filled in by hand; saving that lesson as a lesfiche (`saveAsLessonContent`) carried the goal over. The planner's `apply-curriculum-concordance` and `change-minidb-items` are not covered.

**Several hours at once.** `planLessonContentInto` reads every target again and checks it before it sends one request for all of them. The planner answers with a short element per planned target (without its info, goals, attachments or weblinks) and its `exceptions`: an empty list, or an object keyed by `{platformId}_{id}` of the targets it did not plan. The call reads the detail of each new lesson and returns a `PlannerBulkResult`: one `PlannerBulkOutcome` per target, in the order of the targets, with the `target` as read again and the new `lesson`, or the planner's `exception` for a target it did not plan (`failed`, `allPlanned`). A target with an exception is reported, not retried. An answer that does not account for every target (an element that is not a lesson named as the lesfiche in the hour of a target, a key that is no target, a new lesson that cannot be read) throws a `SmartschoolPlannerSaveUnconfirmedError`: read the targets again.

The example shows the hour, asks for confirmation, fills it with a `[dartschool test]` lesson, renames it, clears it (also when the rename failed) and shows the hour again; given a lesfiche (its ID or exact name), it plans that lesfiche into the hour instead, and clears it again without renaming it (a lesfiche that matches none, such as `?`, lists the lesson lesfiches and changes nothing):

```bash
dart run example/planner_lesson_example.dart 2026-11-20 11:10
dart run example/planner_lesson_example.dart 2026-11-20 11:10 '?'
dart run example/planner_lesson_example.dart 2026-11-20 11:10 b0000000-0000-4000-8000-000000000001
```

### Assignments in the own planner

> **Warning:** these calls change the live planner. **Pupils of the classes see a new assignment at once**: the planner makes it visible from the moment it is created (`visibleFrom`), with its name and public info, until it is in the trash.

An assignment ("opdracht": a test, a task, something to bring along) is not tied to a lesson hour: it is a deadline, for one or more classes. In a class calendar it shows next to the timetable slot of that hour, which stays as it is. With *Assignment types and workload* above, a caller can pick a moment and then plan the test:

```dart
final ko = (await planner.getAssignmentTypes())
    .firstWhere((type) => type.abbreviation == 'KO');

final test = await planner.planAssignment(
  groupIds: [for (final group in slot.participantGroups) group.id], // '4069_2001', ...
  course: slot.courses.first,                      // a PlannerCourse, e.g. of a timetable slot
  type: ko,                                        // one of getAssignmentTypes()
  name: 'Test: hoofdstuk 3',
  due: slot.period.from,                           // the deadline, usually the start of a lesson hour
  until: slot.period.to,                           // the end of that hour
  publicInfo: '<p>Leerstof: hoofdstuk 3.</p>',     // HTML, what pupils see
  locations: slot.locations,                       // optional
);                                                 // PlannedElementDetail, organised by you

await planner.renameElement(test, 'Test: hoofdstuk 3 en 4');
await planner.changePublicInfo(test, '<p>Leerstof: hoofdstuk 3 en 4.</p>');
await planner.trashAssignment(test);               // to the planner's trash (30 days)
```

| Method | Request (to `/planner/api/v1/`) | Sent |
|---|---|---|
| `planAssignment({groupIds, course, type, name, due, until, publicInfo, privateInfo, icon, locations})` | `POST planned-assignments/blanco?waitForRefresh=true` with the authenticated user as the only organiser, the classes as participants, the course, the period (`dateTimeFrom` = `due`, `dateTimeTo` = `until`, `wholeDay` `false`, `deadline` `true`, `dateTime` = `due`), the `name` (sent trimmed), an empty `info`, `publicInfo` and `privateInfo` (HTML as given, empty by default), the type's ID as `assignmentType`, the `icon` (required by the planner; default `PlannerService.defaultAssignmentIcon`, `flags_red_yellow`) and the `locations`; answered with `201` and the assignment | once |
| `renameElement`, `changePublicInfo`, `changePrivateInfo` | as for a lesson, at `planned-assignments/{platformId}/{id}/...` | retried once after logging in again |
| `trashAssignment(assignment)` | `POST planned-assignments/{platformId}/{id}/trash` without a body, answered with `200` and `[]`; then the assignment's detail is read again and must be `404` | once |

Before anything is sent:

- `planAssignment` reads the school's assignment types again (`getAssignmentTypes`) and refuses a `type` whose ID is not among them with a `SmartschoolPlannerWriteRefusedError`, which carries the types it read as `assignmentTypes` (#119); types that cannot be read throw the `SmartschoolPlannerError` of `getAssignmentTypes`. No class, an ID that is not a class ID, an empty name, icon, course ID or type ID, or `until` before `due` throws an `ArgumentError` before any request. `due` and `until` go out as `PlannerService.formatDateTime` writes them.
- The edits and `trashAssignment` read the assignment again and refuse, as for a lesson, one that is **not organised by the authenticated user** (a class calendar also shows colleagues' tests, which the service never changes, even when the planner would let the user) or whose capabilities do not allow the change (`canUserTrash` to trash, as the web client's delete requires). `trashAssignment` also refuses an assignment with a linked Skore evaluation (`hasLinkedEvaluation`): the trash of one was not tried. An assignment that is gone (also one that is in the trash already) throws a `SmartschoolPlannedElementNotFoundError`; an element that is not an assignment throws an `ArgumentError` before any request.

The create and the trash are sent **once**, never again after logging in again. When the planner's answer does not confirm the create (an assignment of the authenticated user with the name and type asked for, due at `due`; `201` or `200`), or no usable answer comes in, `planAssignment` throws a `SmartschoolPlannerSaveUnconfirmedError`: the assignment may or may not have been made. **Calling `planAssignment` again adds another assignment** when the first one was made: look for it in the calendar of one of its classes first (`getPlannedElements(PlannerCalendar.group(id), ..., types: {PlannedElementType.assignment})`, or `getAssignmentsOfGroups`). `trashAssignment` throws it when the trash is not answered with a list, or when the assignment is still there (or cannot be read) afterwards; calling it again is safe, since it reads the assignment first.

The planner keeps what is in its trash for 30 days, and its web client can restore it from there; the service does not read, restore or empty the trash (the restore was not tried). Not covered either: rescheduling an assignment, changing its type, classes or visibility, pinning or resolving it, announcing it (`announce`; whether it notifies pupils or parents is not known), hand-in folders, linking a Skore evaluation, attachments, weblinks, goals, reminders, recurrence, and planning an assignment lesfiche of the Lesfiches library.

The example shows a lesson hour of the own planner and the assignment type, asks for confirmation, adds a `[dartschool test]` assignment for the hour's classes, due at its start, reads it back and looks for it in the class calendar, renames it, and moves it to the trash (also when the read or the rename failed; after a create that was not confirmed it looks for it in the class calendar and trashes what it finds); a type that matches none (such as `?`) lists the school's types and changes nothing:

```bash
dart run example/planner_assignment_example.dart 2026-11-20 11:10
dart run example/planner_assignment_example.dart 2026-11-20 11:10 GO
```

### Lesson clusters for a class

> **Warning:** these calls change the live planner. **Pupils of the classes see the moments** of a planned lesson cluster while it is planned.

A lesson cluster of a teaching assignment (the year plans of the Lesfiches module, `TeachingAssignmentService`, see [`doc/lesson-content.md`](lesson-content.md#teachingassignmentservice)) is planned for classes over a period, as the planner's "plan lesson cluster" does (#230). Unlike a lesson planned from a lesfiche (a copy), **a planned cluster keeps its link**: `PlannedLessonCluster.lessonCluster` names the cluster, and the cluster lists where it was planned. In the period, the planner turns the lesson hours of those classes and courses in the own planner into `PlannedElementType.lessonClusterMoment` elements, which `getPlannedElements` lists instead of the timetable slots, each naming the clusters planned in it (`plannedLessonClusters`).

```dart
final plans = TeachingAssignmentService(client);
final unit = (await plans.getClusters(plan)).first;  // a LessonCluster

final planned = await planner.planLessonCluster(
  cluster: unit,                                   // or a LessonClusterRef kept by its IDs
  from: DateTime(2027, 1, 11),                     // days: only the date counts
  to: DateTime(2027, 1, 22),
  groupIds: [for (final group in slot.participantGroups) group.id],
  courses: slot.courses,                           // e.g. of a timetable slot of those classes
);                                                 // PlannedLessonCluster, linked to unit

final mine = await planner.getPlannedLessonClusters(
  from: DateTime(2027, 1, 11),
  to: DateTime(2027, 1, 22),
);                                                 // the short form, without the link
final where = await planner.getPlannedLessonClustersOf(unit);
await planner.trashPlannedLessonCluster(planned);  // to the planner's trash (30 days)
```

| Method | Request | Sent |
|---|---|---|
| `planLessonCluster({cluster, from, to, groupIds, courses})` | `POST /planner/api/v1/planned-lesson-clusters/` with `{"lessonClusterId", "lessonClusterPlatformId", "period": {"dateTimeFrom", "dateTimeTo", "wholeDay": true}, "participants": {"users": [], "groups", "groupFilters": {"additionalUsers": [], "filters": []}, "excludedUsers": []}, "courses": [{"id", "platformId"}], "isCrossCurricular": false}`: the days as `yyyy-MM-dd`, a course's `platformId` as a **string**, as the planner's web client builds it; answered with `201` and the planned cluster in full | once |
| `getPlannedLessonClusters({from, to})` | `POST /planner/api/v1/planned-lesson-clusters/list` with `{"id": <own user ID>, "type": "user", "period": {...}}`, which only reads | retried once after logging in again |
| `getPlannedLessonClustersOf(cluster)` | `GET /lesson-content/api/v1/teaching-assignments/{taPlatformId}/{taId}/lesson-clusters/{platformId}/{id}/planned-lesson-clusters` | a read |
| `trashPlannedLessonCluster(planned)` | `POST /planner/api/v1/planned-lesson-clusters/{platformId}/{id}/trash` without a body, answered with `200` and `[]`; then the detail is read again and must be `404` | once |

Before anything is sent, `planLessonCluster` reads the cluster (`TeachingAssignmentService.getCluster`): one the module answers with `404` is refused (`PlannerWriteRefusalReason.unknownLessonCluster`), another failure of that read is its `SmartschoolLessonContentError`. No class, an ID that is not a class ID, no course, a course with an empty ID, `to` a day before `from`, or `from` and `to` in different school years (1 September to 31 August) throw an `ArgumentError`. The answer must be a planned cluster of that cluster over those days, organised by the authenticated user; else a `SmartschoolPlannerSaveUnconfirmedError`: look for it with `getPlannedLessonClusters` or `getPlannedLessonClustersOf` before trying again, since **a second plan plans the cluster twice**. `trashPlannedLessonCluster` reads the planned cluster again and refuses one that is not organised by the authenticated user or that the planner does not let the user trash (`canUserTrash`); a moment (`lessonClusterMoment`) or any other element is an `ArgumentError`.

The plan's answer and the detail (`getDetail` of a planned cluster returns a `PlannedLessonCluster`) are the full form, with the link, `isCrossCurricular` and `plannedContent` (the planner's `plannedLessonClusterContent`: an object per lesfiche of the cluster, `planned-lesson-cluster-lessons`, as it gives it). The list, the cluster's instances and a moment's `plannedLessonClusters` are a **short form**, without info, content or link (`lessonCluster` is `null`; `getPlannedLessonClustersOf` sets it to the cluster asked for). Its period is whole days, from `00:00:00` of the first to `23:59:59` of the last.

Tried live (2026-11-01, the developer's own planner, one week far ahead, trashed again; `test/live/planner_lesson_cluster_live_test.dart`): the planner turned two hours of the class and course of the week into moments; after the trash the list was empty, the cluster listed no instance, and the week had its timetable slots again. The planner's `DELETE` of a planned cluster answered `404`; the service never sends it. The trash worked after the teaching assignment had been deleted. Not covered: how the cluster's lesfiches are spread over the moments, whether later changes to the cluster reach the planned one, clearing or rescheduling a moment, the cluster's assignments (`schedule`, `announce`, `cancel`), and clusters planned across courses (`isCrossCurricular`, with users).

### Appointments in the own planner

> **Warning:** these calls change the live planner. Colleagues who may see the user's calendar see a `standard` appointment (its name and info); a private one they do not see.

An appointment ("Afspraak" in the planner's `+` menu, `PlannedElementType.meeting`, the planner's `planned-meetings`, #266) is anything in the own calendar that is not a lesson and has no lesson hour: an exam supervision, a waiting hour in the study room, a staff meeting. The service adds one to the user's own calendar only, without anyone else in it, and changes and trashes only such an appointment of the user.

```dart
final supervision = await planner.planMeeting(
  name: 'Toezicht examens',
  from: DateTime(2027, 1, 18, 13, 40),
  to: DateTime(2027, 1, 18, 15, 20),             // or wholeDay: true (only the dates count)
  publicInfo: '<p>Lokaal 101</p>',               // HTML; optional
  private: true,                                 // "Privé"; default false (standard)
  locations: slot.locations,                     // rooms of a timetable slot; optional (#268)
);                                               // PlannedElementDetail, organised by you

await planner.renameElement(supervision, 'Toezicht examens (6de jaar)');
await planner.changePublicInfo(supervision, '<p>Lokaal 102</p>');
final moved = await planner.rescheduleMeeting(
  supervision,
  from: DateTime(2027, 1, 19),
  to: DateTime(2027, 1, 19),
  wholeDay: true,
);
final elsewhere = await planner.changeMeetingLocations(moved, [
  const PlannerLocation.text('Sporthal'),        // a text location; [] for none
]);
await planner.trashMeeting(elsewhere);           // to the planner's trash (30 days)
```

| Method | Request (to `/planner/api/v1/`) | Sent |
|---|---|---|
| `planMeeting({name, from, to, wholeDay, publicInfo, private, icon, locations})` | `POST planned-meetings/` with the body the planner's web client builds: `{"organisers": {}, "participants": {"groups": [], "users": [], "userRoles": []}, "courses": [], "period": {"dateTimeFrom", "dateTimeTo", "wholeDay"}, "repeatOptions": {}, "name", "publicInfo", "icon", "weblinks": [], "locations": [...], "reservations": [], "calendars": [{"type": "user", "userId": <own user ID>}], "extraParticipants": {"users": []}, "privacy": "standard" or "private"}`: the `name` sent trimmed, the period as `PlannerService.formatDateTime` writes it (whole days from `00:00:00` of the first to `23:59:59` of the last), the `icon` default `PlannerService.defaultMeetingIcon` (`businesspeople2`, the web client's), each location once (see *Rooms* below); answered with `201` and the appointment | once |
| `renameElement`, `changePublicInfo` | as for a lesson, at `planned-meetings/{platformId}/{id}/...`; `info` follows the public info | retried once after logging in again |
| `rescheduleMeeting(meeting, {from, to, wholeDay})` | `POST planned-meetings/{platformId}/{id}/reschedule` with `{"period": {"dateTimeFrom", "dateTimeTo", "wholeDay"}}`, answered with `200` and the appointment | retried once after logging in again |
| `changeMeetingLocations(meeting, locations)` | `POST planned-meetings/{platformId}/{id}/change-locations` with `{"locations": [...]}`, each location as in the create (`[]` for none), answered with `200` and the appointment (#268) | retried once after logging in again |
| `trashMeeting(meeting)` | `POST planned-meetings/{platformId}/{id}/trash` without a body, answered with `200` and `[]`; then the appointment's detail is read again and must be `404` | once |

The web client reads `planned-meetings/{userId}/create-participants-for-user` before a create, to fill in the form's extra participants (`{"extraParticipants": {"users": []}}` for the own calendar); the create does not need it, and the service does not send it. It never sends the appointment's `change-privacy`, `change-extra-participants` (which invites), `change-calendars` or `reservations` either, nor the `change-locations` of another element.

Before anything is sent:

- `planMeeting` refuses an empty name or icon, `to` not after `from`, or, with `wholeDay`, the day of `to` before that of `from`, with an `ArgumentError` before any request; so does `rescheduleMeeting` for such a period. `planMeeting` and `changeMeetingLocations` refuse a room without an ID, and a text location whose text is empty or longer than 255 characters (the web client's limit). The calls that take an appointment throw an `ArgumentError` for another kind of element.
- The edits, `rescheduleMeeting`, `changeMeetingLocations` and `trashMeeting` read the appointment again and refuse, as for a lesson, one that is **not organised by the authenticated user** (`notOwn`) or whose capabilities do not allow the change (`notAllowed`: `canUserEdit` with `canUserRename` or `canUserChangePublicInfo`; `canUserEdit` with `canUserReschedule` to reschedule; `canUserEdit` with `canUserChangeLocations` to change the locations; `canUserTrash` to trash). An appointment has no private info: `changePrivateInfo` is refused (`notAllowed`, no `canUserChangePrivateInfo`).
- They also refuse an appointment that **reaches others than the user** (`sharedMeeting`): extra participants (users or groups) or invite statuses, extra organisers besides the user, or another calendar than the user's own; and one that **repeats** (`recurring`: repeat options or an occurrence of a series). A change of either may reach others (an invite, a notice) or ask which occurrences it is for, and was not tried.
- An appointment that is gone (also one in the trash already) throws a `SmartschoolPlannedElementNotFoundError`. A reschedule to the period the appointment has sends nothing; so does an edit to the value it has, and a change to the locations it has (in any order).

The create and the trash are sent **once**, never again after logging in again. When the planner's answer does not confirm the create (an appointment organised by the authenticated user with the name asked for, in the period asked for, of that privacy, with the locations asked for in any order; `201` or `200`), or no usable answer comes in, `planMeeting` throws a `SmartschoolPlannerSaveUnconfirmedError`: the appointment may or may not have been made. **Calling `planMeeting` again adds another appointment** when the first one was made: look for it in the own calendar first (`getPlannedElements(await planner.ownCalendar(), ..., types: {PlannedElementType.meeting})`). A reschedule whose answer is not the appointment in the new period, a change of the locations whose answer does not have them, and a trash after which the appointment is still there, throw it too: read the appointment again (`getDetail`) before trying again.

**Whole days.** The planner keeps a whole-day appointment at its own hours: the answer and the list give `08:00` of the first day to `08:30` of the last, with `wholeDay` set. The calls compare whole days by the planner's dates, so such an answer confirms a whole day; read whole days from `period.wholeDay` and the dates of `period.from` and `period.to`, not from their hours.

**Privacy.** `PlannedElement.isPrivate` reads an element's `privacy`: `true` for `private`, `false` for another value (`standard`), `null` for an element without one (a lesson, an assignment). Changing it afterwards (`change-privacy`) is not covered.

**Rooms** (#268). An appointment's `locations` are rooms of the school (`PlannerLocation`s of type `mini-db-item`, such as the `locations` of a timetable slot, or one made by hand for a room that `searchCalendars` found, whose calendar ID is `{platformId}_{id}`) and text locations (`PlannerLocation.text('Sporthal')`, a free text; `isText`, with the text as its `title` and no ID or calendar). A write sends a room as `{"id", "platformId", "platformlName", "type": "mini-db-item"}` (a room without a type as `mini-db-item`) and a text location as `{"text", "type": "text"}`, each once, as the planner's web client does; the planner answers a room in full and a text location as `{"type": "text", "text", "platformId", "platformName"}`, text locations first. A room puts the appointment in the room's calendar: `getPlannedElements(room.calendar, ...)` lists it while it has the room, and no longer once the room is taken away or the appointment is in the trash. Those who look at the room's planner see it there; the appointment gets no other calendar, no participant and no reservation for it (its `reservations`, the bookings of the school's reservation module, stay empty), so a room does not make it `sharedMeeting`. Whether the planner refuses a room that is in use was not tried: its web client warns about one and lets it be; check the room's calendar first when that matters.

Tried live (2026-12-08, the developer's own planner, two test appointments far ahead, both trashed again: their details answered `404` and the week listed nothing afterwards, as before): a create of a timed `standard` one and of a private whole-day one, a rename, a change of the public info, reschedules to other hours, to a whole day and to two whole days, and the trash. The own calendar listed the appointment at once, with its `privacy`. The opt-in live test (`DARTSCHOOL_LIVE_PLAN_MEETING=1 dart test -P live test/live/planner_meeting_live_test.dart`) does the same with a private appointment on a Saturday five weeks ahead, named after the run. Rooms were tried live on 2026-12-10 (#268, one private test appointment on a Saturday far ahead, in a room of the own timetable whose calendar listed nothing that weekend): a create with the room, which the room's calendar listed, changes of its locations to none (the room's calendar listed nothing), to a text location and to the room and a text location, and the trash, after which the room's calendar and the own weekend were as before; the planner made no reservation. The opt-in live test gives its appointment a text location named after the run, and a room of the own planner of the coming two weeks that is free that weekend, if there is one. Not covered: extra participants (they get an invite), extra organisers, other calendars, reservations, a room that is in use, repeating, privacy changes, online sessions, reminders, attachments and weblinks; own to-do's (`planned-to-dos`) are below (#267).

### To-do's in the own planner

> **Warning:** these calls change the live planner.

A to-do ("Eigen to-do" in the planner's `+` menu, `PlannedElementType.toDo`, the planner's `planned-to-dos`, #267) is a task for the user, such as handing in grades, shown in the planner's to-do column on its date. The service lists the own to-do's, adds one, marks it as done and not done again, and moves it to the trash; it changes and trashes only a to-do of the user.

```dart
final toDo = await planner.addToDo(
  name: 'Rapportcommentaren nalezen',
  from: DateTime(2027, 1, 20, 10),               // ends 30 minutes later unless `to` is given
  publicInfo: '<p>Klas 5A</p>',                  // HTML; optional
);                                               // PlannedElementDetail, organised by you, not done

final week = await planner.getToDos(
  from: DateTime(2027, 1, 18),
  to: DateTime(2027, 1, 24, 23, 59, 59),
);                                               // done ones too: isResolved
final done = await planner.resolveToDo(toDo);    // isResolved == true
await planner.unresolveToDo(done);               // not done again
await planner.renameElement(toDo, 'Rapportcommentaren 5A nalezen');
await planner.trashToDo(toDo);                   // to the planner's trash (30 days)
```

| Method | Request (to `/planner/api/v1/`) | Sent |
|---|---|---|
| `getToDos({from, to})` | `GET planned-elements/user/{own user ID}?from=&to=&types=planned-to-dos`, as `getPlannedElements` of `ownCalendar()` with `{PlannedElementType.toDo}`: the request with which the web client fills its to-do column (it asks for the user's assignments in the same request, which this leaves out) | a read |
| `addToDo({name, from, to, wholeDay, publicInfo, icon, color})` | `POST planned-to-dos/` with the body the planner's web client builds: `{"organisers": {}, "participants": {"groups": [], "users": [], "userRoles": []}, "courses": [], "period": {"dateTimeFrom", "dateTimeTo", "wholeDay"}, "name", "publicInfo", "icon", "color", "weblinks": [], "reservations": []}`: the `name` sent trimmed, the period as `PlannerService.formatDateTime` writes it (`to` defaults to `from` plus `PlannerService.defaultToDoDuration`, 30 minutes, the web client's default; whole days from `00:00:00` of the first to `23:59:59` of the last), the `icon` default `PlannerService.defaultToDoIcon` (`icon_fill_flag`) and the `color` default `PlannerService.defaultToDoColor` (`tangerine-500`), the web client's; answered with `201` and the to-do | once |
| `resolveToDo(toDo)` / `unresolveToDo(toDo)` | `POST planned-to-dos/{platformId}/{id}/resolve` / `.../unresolve` without a body, answered with `200` and the to-do (`resolvedStatus` `resolved` / `unresolved`) | retried once after logging in again |
| `renameElement`, `changePublicInfo` | as for a lesson, at `planned-to-dos/{platformId}/{id}/...` | retried once after logging in again |
| `trashToDo(toDo)` | `POST planned-to-dos/{platformId}/{id}/trash` without a body, answered with `200` and `[]`; then the to-do's detail is read again and must be `404` | once |

`PlannedElement.isResolved` tells whether a to-do is done (`resolvedStatus` `resolved`; `false` for `unresolved`, `null` for an element without a status), and `PlannedElementCapabilities.canResolve` whether the planner lets the user mark it (`canUserResolve`). The list does not hold a to-do's info: read it with `getDetail`. A to-do pinned to the top of the web client's column (`PlannedElement.pinned`) is only in the list of its own period: the column reads the pinned ones with a request of their own (`planned-elements/pinned`), which the service does not send.

The service never sends a to-do's `pin`, `unpin`, `reschedule` or `change-icon`, nor `planned-to-dos/change-user-color` and `user-settings/save/todo`, which change the user's own settings (the colour of all to-do's, what the column shows).

Before anything is sent:

- `addToDo` refuses an empty name or icon, a `color` that is not a colour and a tint (`tangerine-500`), `to` not after `from`, or, with `wholeDay`, the day of `to` before that of `from`, with an `ArgumentError` before any request; `getToDos` refuses `to` before `from`. The calls that take a to-do throw an `ArgumentError` for another kind of element.
- `resolveToDo`, `unresolveToDo`, `trashToDo` and the edits read the to-do again and refuse, as for a lesson, one that is **not organised by the authenticated user** (`notOwn`) or whose capabilities do not allow the change (`notAllowed`: `canUserResolve` to mark it; `canUserTrash` to trash; `canUserEdit` with `canUserRename` or `canUserChangePublicInfo` for the edits). A to-do has only a public info: `changePrivateInfo` is refused (`notAllowed`, no `canUserChangePrivateInfo`), and its detail has no `info`.
- A to-do that is gone (also one in the trash already) throws a `SmartschoolPlannedElementNotFoundError`. A mark to the state the to-do is in sends nothing; so does an edit to the value it has.

The create and the trash are sent **once**, never again after logging in again. When the planner's answer does not confirm the create (a to-do organised by the authenticated user with the name asked for, in the period asked for; `201` or `200`), or no usable answer comes in, `addToDo` throws a `SmartschoolPlannerSaveUnconfirmedError`: the to-do may or may not have been made. **Calling `addToDo` again adds another to-do** when the first one was made: look for it with `getToDos` first. The marks set a state (the planner answered a second `unresolve` with `200` too), so they are retried once after logging in again; one whose answer is not the to-do in the state asked for, and a trash after which the to-do is still there, throw a `SmartschoolPlannerSaveUnconfirmedError` too: read the to-do again (`getDetail`) before trying again.

**Whole days.** The planner keeps a whole-day to-do at `00:00:00` of the first day to `23:59:59` of the last, as sent (not at its own hours, as an appointment).

**No one else is in a to-do.** The create names no organisers, participants, courses or calendars; the planner makes the authenticated user its only organiser, and its answer has no participants, calendars, extra participants or privacy (seen live). Whether another account can see the to-do in the user's planner was not tried.

Tried live (2026-12-08, the developer's own planner, two test to-do's far ahead, both trashed again: their details answered `404`, and the school year's to-do's, the pinned ones and the weekend listed nothing afterwards, as before): a create of a timed one and of a whole-day one with an info, a mark as done and as not done (twice: the second `unresolve` was answered `200` as well), a rename, a change of the public info, and the trash, also of a done to-do. The own planner listed the to-do at once, and a done one stayed listed. The opt-in live test (`DARTSCHOOL_LIVE_PLAN_TODO=1 dart test -P live test/live/planner_todo_live_test.dart`) does the same with a to-do on a Saturday five weeks ahead, named after the run. Not covered: rescheduling a to-do, its icon and colour once made, pinning, reminders, attachments, weblinks and reservations, a to-do linked to a lesson or assignment (the web client's to-do of an element), and the user's to-do settings.

### Methods

| Method | Returns | Description |
|---|---|---|
| `ownCalendar()` | `Future<PlannerCalendar>` | The planner of the authenticated user. |
| `searchCalendars(text)` | `Future<List<PlannerSearchResult>>` | The users, classes and locations whose name holds `text`, in the planner's order, each with its calendar (see *Finding a calendar by name*). An empty text throws an `ArgumentError` before anything is sent. |
| `getCalendar(calendar)` | `Future<PlannerSearchResult?>` | The calendar named by its ID, as the planner's search names it (a deleted user too, with `isDeleted`; the own calendar after the authenticated user); `null` when the planner does not know the ID (see *Naming a calendar by its ID*). |
| `getPlannedElements(calendar, {from, to, types})` | `Future<List<PlannedElement>>` | The elements of the calendar in the period, in the planner's order. `types` keeps only those types (`null`: every type). A whole school year in one request works. The planner does not check the calendar ID: a room it does not have is an empty list, a user or class it does not have a `SmartschoolPlannerError` with `statusCode` `500`; `getCalendar` tells them apart. |
| `getPlannedElement({type, typeName, platformId, id})` | `Future<PlannedElementDetail>` | The full detail of one element, by its `type` or by its `typeName`, the planner's name of the type (`planned-lessons`, as `PlannedElement.typeName` keeps it; also for a type the library does not know): pass one of the two. Neither or both, `PlannedElementType.other`, a `typeName` not of the planner's form (`planned-` and words of lowercase letters and digits joined by hyphens) or an empty `id` throw an `ArgumentError` before anything is sent. |
| `getDetail(element)` | `Future<PlannedElementDetail>` | The same, for a listed element (also one of a type the library does not know). |
| `getAssignmentTypes()` | `Future<List<PlannerAssignmentType>>` | The school's assignment types (such as `Kleine Overhoring`, `KO`), in the planner's order. |
| `getAssignmentsOfGroups({groupIds, from, to})` | `Future<List<PlannedElement>>` | The assignments of the classes in the period, of every teacher, in the planner's order (see *Assignment types and workload*). |
| `getWorkloadSchedule({groupIds, from, to})` | `Future<Map<DateTime, List<PlannerGroupWorkload>>>` | The planner's workload figures of the classes per day of the period. |
| `calculateWorkload({groupIds, from, to, wholeDay, deadline})` | `Future<List<PlannerGroupWorkload>>` | The planner's workload figures of the classes for an assignment in that period (`deadline` defaults to `true`, `wholeDay` to `false`), as the planner computes them before it saves an assignment. Saves nothing. |
| `planLesson({placeholder, name, publicInfo, privateInfo, icon})` | `Future<PlannedElementDetail>` | Fills an empty lesson hour of the own planner with a new lesson; returns it (see *Lessons in the own planner*). |
| `planLessonContent({placeholder, lessonContentId})` | `Future<PlannedElementDetail>` | Plans a lesson lesfiche of the Lesfiches library (an ID from `LessonContentService.getItems`) into an empty lesson hour of the own planner; returns the lesson, named after the lesfiche. |
| `replaceWithLessonContent({lesson, lessonContentId})` | `Future<PlannedElementDetail>` | Replaces an own lesson (one typed in by hand, say) by a lesson lesfiche; returns the new lesson, with a new ID, named after the lesfiche. |
| `planLessonContentInto({lessonContentId, targets})` | `Future<PlannerBulkResult>` | Plans a lesson lesfiche into several own hours at once, empty or filled; returns the new lesson or the planner's exception per target. |
| `saveAsLessonContent(lesson, {name})` | `Future<LessonContentDetail>` | Saves an own lesson as a new lesson lesfiche in the Lesfiches library ("Opslaan in Lesfiches"); returns the lesfiche. The lesson stays as it is. |
| `clearLesson(lesson)` | `Future<PlannedElementDetail>` | Clears an own lesson in a lesson hour; returns the empty slot, with a new ID. |
| `planAssignment({groupIds, course, type, name, due, until, publicInfo, privateInfo, icon, locations})` | `Future<PlannedElementDetail>` | Adds an assignment of one of the school's types for the classes to the own planner, due at `due`; returns it. Pupils see it at once (see *Assignments in the own planner*). |
| `trashAssignment(assignment)` | `Future<void>` | Moves an own assignment to the planner's trash, and checks that it is gone. |
| `renameElement(element, newName)` | `Future<PlannedElementDetail>` | Renames an own lesson, assignment, appointment or to-do (or another own element the planner lets the user rename); returns it. |
| `changePublicInfo(element, newInfo)` / `changePrivateInfo(element, newInfo)` | `Future<PlannedElementDetail>` | Sets the info that pupils see / do not see of an own lesson or assignment (HTML); returns it. An appointment and a to-do have only the public info. |
| `changeGoals(lesson, goals)` | `Future<PlannedElementDetail>` | Sets the learning goals of an own lesson (`LearningGoalRef`s; empty clears them); returns it (#226). |
| `planLessonCluster({cluster, from, to, groupIds, courses})` | `Future<PlannedLessonCluster>` | Plans a lesson cluster of a teaching assignment for classes and courses over whole days; returns the planned cluster, linked to the cluster. Pupils see its moments (see *Lesson clusters for a class*, #230). |
| `getPlannedLessonClusters({from, to})` | `Future<List<PlannedLessonCluster>>` | The lesson clusters planned in the own planner in those days, in the short form. |
| `getPlannedLessonClustersOf(cluster)` | `Future<List<PlannedLessonCluster>>` | Where a lesson cluster was planned, in the short form, linked to it. |
| `trashPlannedLessonCluster(planned)` | `Future<void>` | Moves an own planned lesson cluster to the planner's trash, and checks that it is gone. |
| `planMeeting({name, from, to, wholeDay, publicInfo, private, icon, locations})` | `Future<PlannedElementDetail>` | Adds an appointment to the own calendar only, without anyone else in it, in the rooms or text locations given (#268); returns it (see *Appointments in the own planner*, #266). |
| `rescheduleMeeting(meeting, {from, to, wholeDay})` | `Future<PlannedElementDetail>` | Moves an own appointment to other hours or whole days; returns it. |
| `changeMeetingLocations(meeting, locations)` | `Future<PlannedElementDetail>` | Gives an own appointment other rooms or text locations, or none (#268); returns it. Sends nothing when it has those already. |
| `trashMeeting(meeting)` | `Future<void>` | Moves an own appointment to the planner's trash, and checks that it is gone. |
| `getToDos({from, to})` | `Future<List<PlannedElement>>` | The own to-do's in the period, done ones too (see *To-do's in the own planner*, #267). |
| `addToDo({name, from, to, wholeDay, publicInfo, icon, color})` | `Future<PlannedElementDetail>` | Adds a to-do to the own planner, without anyone else in it; returns it, not done. |
| `resolveToDo(toDo)` / `unresolveToDo(toDo)` | `Future<PlannedElementDetail>` | Marks an own to-do as done / not done; returns it. Sends nothing when it is in that state already. |
| `trashToDo(toDo)` | `Future<void>` | Moves an own to-do to the planner's trash, and checks that it is gone. |
| `formatDateTime(time, {timeZoneOffset})` (static) | `String` | A date as the planner's API takes it: ISO 8601 to the second with the offset from UTC (`2026-11-20T11:10:00+01:00`); in the given offset when `timeZoneOffset` is set. |
| `formatDate(day)` (static) | `String` | A day as the planner takes a whole-day period: `yyyy-MM-dd` (#230). |
| `sameInfo(a, b)` (static) | `bool` | Whether two infos of an element are the same, as `changePublicInfo` and `changePrivateInfo` compare them before they send and in the answer: the same text, or the same HTML once parsed and written out again (`&quot;` and `"`, `<br>` and `<br />`) (#250). |

`from` and `to` go out as ISO 8601 with their offset (URL-encoded, `+` as `%2B`): a local `DateTime` in the local time of the machine, with its offset at that moment (in Belgium `+02:00` in summer, `+01:00` in winter), a UTC one in UTC. The planner's own dates are read into local `DateTime`s. Use `23:59:59` rather than midnight to include the last day. `to` before `from`, an empty `types` and `PlannedElementType.other` in `types` throw an `ArgumentError` before anything is sent.

### What the planner shows

- **A class calendar holds the elements of all teachers of the class**, and a colleague's lessons and assignments can be read in full. `privateInfo` is the info that pupils do not see, **not** info that only its teacher sees: other teachers who can read the element see it too. `publicInfo` is what pupils see. Both are HTML (`""` when empty); `info` held the same text as `privateInfo` in every answer seen.
- **Timetable slots** are `PlannedElementType.placeholder` elements: one per teacher per lesson hour, with the classes, the course and the room, but no `name`. `capabilities.canReplace` tells whether a slot can be filled. Do not keep their IDs: a slot that was filled and cleared again comes back with a new ID. Find a slot again by its period, course and groups.
- **The list lags behind**: after a change in the planner, `getPlannedElements` may show the old state for a few seconds, while `getPlannedElement` / `getDetail` show the new one at once. Read the detail to check a change.
- **A planned lesson cluster** (#230) shows in the week as `PlannedElementType.lessonClusterMoment` elements in the hours of its classes and courses, instead of their timetable slots; each moment names its planned clusters (`plannedLessonClusters`). The planned cluster itself (`lessonCluster`) is read with `getPlannedLessonClusters` and `getDetail`.
- **An appointment** (#266) is in the own calendar (`calendars`), with its `privacy` (`PlannedElement.isPrivate`); its `info` follows its `publicInfo`, and it has no private info. A whole-day one is at `08:00` to `08:30` (see *Appointments in the own planner*). A room it has lists it in the room's calendar (#268).
- **Locations** are rooms of the school (`mini-db-item`, each with a calendar of its own, `PlannerLocation.calendar`) or text locations (`PlannerLocation.isText`, #268): a free text the planner's location picker takes instead of a room, given without an ID (`{"type": "text", "text", "platformId", "platformName"}`), read with its text as its `title`. Until #268, an element with a text location could not be read.
- **A to-do** (#267) has a `resolvedStatus` (`PlannedElement.isResolved`), its user as its only organiser, and no participants, calendars, privacy or private info. A whole-day one is at `00:00:00` to `23:59:59` (see *To-do's in the own planner*).
- Only lessons, assignments, placeholders, planned lesson clusters and their moments, appointments and to-do's were seen live; the other `PlannedElementType`s are the web client's constants. An element of a type the library does not know is kept as `PlannedElementType.other`, with the planner's name in `typeName`.

### Errors

- `SmartschoolPlannerError` — the planner answered with something the service cannot use: another status than `200` (in `statusCode`, such as `400` for a calendar it refuses, or `500` for the elements of a user or class it does not have), an HTML page, invalid JSON, or data in an unknown shape (also a search hit of a user, class or location whose ID is not a calendar ID, and a lookup of `getCalendar` that names another calendar than the one asked for). The session was accepted: signing in again does not help.
- `SmartschoolPlannedElementNotFoundError` (a `SmartschoolPlannerError`) — `getPlannedElement` / `getDetail`: the planner has no element of that type with that ID (`404`): unknown, removed, or in the trash, or a `typeName` the planner does not have (carries `elementType`, `platformId`, `elementId`). Also from a write, for the element it reads again first (such as a slot that was filled since it was read): nothing was sent.
- `SmartschoolPlannerWriteRefusedError` (a `SmartschoolPlannerError`) — a check before a write refused it (not organised by the authenticated user, a capability not set, a slot in another period, an assignment type the school does not have, ...). Nothing was sent. Carries the check as `reason` (a `PlannerWriteRefusalReason`), the `element` as read again, the `capabilityFlags`, for a lesfiche that is not a lesson one the `lessonContent`, and for an assignment type the school does not have the school's `assignmentTypes` as the check read them (see *Why a write was refused*). From the writes, every `SmartschoolPlannerError` means nothing was sent.
- `SmartschoolLessonContentError` — `planLessonContent`, `replaceWithLessonContent` or `planLessonContentInto` could not read the lesfiches before planning one (see `LessonContentService`), or `planLessonCluster` could not read the lesson cluster (other than a `404`, which is a `SmartschoolPlannerWriteRefusedError`). Nothing was sent.
- `SmartschoolPlannerSaveUnconfirmedError` — a write went out, but the planner's answer does not confirm it, or no answer came in (carries the `statusCode` or the `cause`). It may or may not have been made: read the element again before trying again; for `planAssignment`, look for the assignment in the calendar of one of its classes, for `planMeeting`, for the appointment in the own calendar, and for `addToDo`, for the to-do with `getToDos`, since calling it again adds another one. Not a `SmartschoolPlannerError`.
- `SmartschoolSessionExpiredError` — Smartschool did not accept the session, also after the client logged in again and retried once; for `planLesson`, `planLessonContent`, `replaceWithLessonContent`, `planLessonContentInto`, `clearLesson`, `planAssignment`, `trashAssignment`, `planLessonCluster`, `trashPlannedLessonCluster`, `planMeeting`, `trashMeeting`, `addToDo` and `trashToDo`, which are not retried, at once. Nothing was changed: call the method again; the client logs in before its next request (#134).
- `SmartschoolParsingError` — `ownCalendar()`: the session's user ID is not in the form `{platformId}_{userId}_{coaccount}`.
