import 'package:flutter/material.dart';
import 'package:seedsuser/app/common/custom_appbar.dart';
import 'package:get/get.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:seedsuser/app/common/app_color.dart';
import 'package:seedsuser/app/common/custom_toast.dart';
import 'package:seedsuser/app/farm_management/farmer/widget/blank_meals_dialog.dart';
import 'package:seedsuser/app/farm_management/farmer/controller/farm_controller.dart';
import 'package:seedsuser/app/farm_management/farmer/controller/tank_controller.dart';
import 'package:seedsuser/app/farm_management/farmer/widget/start_batch_sheet.dart';
import 'package:seedsuser/app/farm_management/farmer/model/farm_access_model.dart';
import 'package:seedsuser/app/farm_management/farmer/model/meal_row_state.dart';
import 'package:seedsuser/app/farm_management/farmer/util/date_format.dart';
import 'package:seedsuser/app/farm_management/farmer/model/tank_list_model.dart';
import 'package:seedsuser/app/farm_management/farmer/widget/farm_save_button.dart';
import 'package:seedsuser/app/farm_management/farmer/widget/farm_note_field.dart';
import 'package:seedsuser/app/farm_management/farmer/widget/farm_shimmer.dart';

/// Record today's feed, tank by tank, one line per meal.
///
/// A card opens with a single line — meal 1 — and the farmer adds another for
/// each further meal they gave. Nothing is assumed about how many that will be:
/// the 2/3/4 schedule exists to generate a plausible past history for a tank
/// stocked before the farm was registered, not to decide what happened today.
///
/// Both halves of a line are typed: the meal NUMBER as well as the quantity, so
/// a meal recorded out of order can still be called what it was.
///
/// This screen used to show a single "Meals" count and one "Feed Quantity",
/// prefilled from `tank.feed` — the tank's most recent entry of ANY date —
/// beside a button that read "Edit" whenever the tank had ever been fed. So a
/// farmer recording a second meal overwrote the first, and a tank last fed a
/// week ago showed that week-old figure as if it were today's.
class FeedUpdateScreen extends StatefulWidget {
  const FeedUpdateScreen({
    super.key,
    required this.farmId,
    this.access = const FarmAccess.ownerFallback(),
  });

  final String farmId;

  /// Recording a meal or correcting one needs create OR edit, and
  /// removing one needs delete — the endpoints behind this screen are gated on
  /// exactly those, so the controls follow.
  final FarmAccess access;

  @override
  State<FeedUpdateScreen> createState() => _FeedUpdateScreenState();
}

class _FeedUpdateScreenState extends State<FeedUpdateScreen> {
  // find() throws if nothing registered the controller first. That holds today
  // only because the farm list screen happens to put() it; reached any other
  // way this screen died on construction.
  final TankController tankController = Get.isRegistered<TankController>()
      ? Get.find<TankController>()
      : Get.put(TankController());

  /// The meal lines on each tank's card, keyed by tank id.
  ///
  /// Keyed by id rather than list position: keying by index handed a tank the
  /// text its neighbour was typing whenever the order changed.
  final Map<int, List<MealRowState>> _rows = {};

  /// The day being recorded. Today unless the farmer picks an earlier one.
  ///
  /// A missed day can be filled in from here rather than hunting for the tank
  /// in the history screen. Never the future: a day that has not happened
  /// cannot have been fed, and the server clamps it anyway.
  DateTime _selectedDate = DateTime.now();

  /// [_selectedDate] as the API wants it.
  String get _dateParam => DateTime(
    _selectedDate.year,
    _selectedDate.month,
    _selectedDate.day,
  ).toIso8601String().split('T').first;

  bool get _isToday {
    final now = DateTime.now();
    return _selectedDate.year == now.year &&
        _selectedDate.month == now.month &&
        _selectedDate.day == now.day;
  }

  /// How old the crop was on [_selectedDate], not how old it is now.
  ///
  /// `tank.day` is the server's count as of TODAY, so showing it while filling
  /// in an earlier day labelled that day with the wrong age — a tank stocked on
  /// the 6th read "Day 13" on the 18th even while the 10th was being recorded,
  /// when the 10th was Day 5.
  ///
  /// Same rule the server uses for `day`, so the two never disagree: the
  /// stocking day is Day 1, and a date before stocking is Day 0 rather than a
  /// negative count. Dates are compared in UTC so a DST shift cannot knock the
  /// difference off by one.
  int _dayFor(TankModel tank) {
    final raw = tank.effectiveStockingDate?.isNotEmpty == true
        ? tank.effectiveStockingDate
        : tank.stockingDate;

    final start = (raw == null || raw.isEmpty) ? null : DateTime.tryParse(raw);

    // No usable stocking date: fall back to what the server sent rather than
    // inventing a number.
    if (start == null) return tank.day ?? 0;

    final from = DateTime.utc(start.year, start.month, start.day);
    final to = DateTime.utc(
      _selectedDate.year,
      _selectedDate.month,
      _selectedDate.day,
    );

    if (to.isBefore(from)) return 0;

    return to.difference(from).inDays + 1;
  }

  /// Feed already saved for [_selectedDate], summed across the tanks shown.
  double _recordedTotal(List<TankModel> tanks) {
    var total = 0.0;
    for (final tank in tanks) {
      for (final entry in tank.todaysFeed) {
        total += double.tryParse(entry.feedQuantity) ?? 0;
      }
    }
    return total;
  }

  String _formatKg(double value) {
    var text = value.toStringAsFixed(2);
    if (text.endsWith('0')) text = text.substring(0, text.length - 1);
    if (text.endsWith('0')) text = text.substring(0, text.length - 1);
    if (text.endsWith('.')) text = text.substring(0, text.length - 1);
    return text;
  }

  /// One note field per tank, for the SELECTED day. Keyed by tank id and owned
  /// here, not by the card: the card is a StatelessWidget rebuilt on every
  /// setState, so a controller made there would lose what was typed.
  final Map<int, TextEditingController> _noteControllers = {};

  /// What the server last said each tank's note was, so an unsaved edit can be
  /// told from a field that simply matches the stored note.
  final Map<int, String> _savedNotes = {};

  @override
  void initState() {
    super.initState();
    tankController.isAddingTodayTankQuntity(false);
    tankController.getTankList(widget.farmId, date: _dateParam);
  }

  @override
  void dispose() {
    for (final c in _noteControllers.values) {
      c.dispose();
    }
    for (final rows in _rows.values) {
      for (final r in rows) {
        r.dispose();
      }
    }
    super.dispose();
  }

  /// When the earliest crop on this farm went in.
  ///
  /// The lower bound for the picker: nothing can have been fed before the tank
  /// holding it was stocked. Taken across the tanks ON SCREEN and using the
  /// earliest, so a farm whose tanks were stocked on different days is bounded
  /// by the first of them rather than by whichever tank happens to be first in
  /// the list.
  DateTime? _earliestStocking(List<TankModel> tanks) {
    DateTime? earliest;

    for (final tank in tanks) {
      final raw = tank.effectiveStockingDate;
      if (raw == null || raw.isEmpty) continue;

      final parsed = DateTime.tryParse(raw);
      if (parsed == null) continue;

      final day = DateTime(parsed.year, parsed.month, parsed.day);
      if (earliest == null || day.isBefore(earliest)) earliest = day;
    }

    return earliest;
  }

  /// Pick the day to record against.
  ///
  /// Bounded at BOTH ends. Not before the farm was stocked — there was no crop
  /// to feed — and not after today, because a day that has not happened cannot
  /// have been fed and a record dated ahead of the crop would age every figure
  /// built from it.
  Future<void> _pickDate(List<TankModel> tanks) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);

    // Falls back to a year only when no tank carries a date — without a floor
    // the picker would offer every day back to 1970.
    var first =
        _earliestStocking(tanks) ?? today.subtract(const Duration(days: 400));

    // A stocking date in the future would leave first > last and the picker
    // asserts on that rather than simply showing nothing.
    if (first.isAfter(today)) first = today;

    var initial = _selectedDate;
    if (initial.isAfter(today)) initial = today;
    if (initial.isBefore(first)) initial = first;

    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: today,
      helpText: 'Record feed for',
    );

    if (picked == null || !mounted) return;
    if (picked.year == _selectedDate.year &&
        picked.month == _selectedDate.month &&
        picked.day == _selectedDate.day) {
      return;
    }

    setState(() {
      _selectedDate = picked;

      // Everything cached here describes the OLD day, so it all goes.
      //
      // The meal rows re-seed themselves from a fingerprint of the server's
      // rows, but two days that are both empty fingerprint the same — without
      // this, text typed against yesterday would still be sitting in the boxes
      // under today's date, ready to be saved to the wrong day.
      for (final rows in _rows.values) {
        for (final r in rows) {
          r.dispose();
        }
      }
      _rows.clear();
      _seededFrom.clear();

      for (final c in _noteControllers.values) {
        c.dispose();
      }
      _noteControllers.clear();
      _savedNotes.clear();
    });

    await tankController.getTankList(
      widget.farmId,
      silent: true,
      date: _dateParam,
    );
  }

  /// What the server last said about a tank's meals, so a change can be seen.
  final Map<int, String> _seededFrom = {};

  /// A fingerprint of the recorded meals — ids, numbers and quantities.
  String _signature(List<TodayFeedEntry> entries) {
    final parts = [
      for (final e in entries) '${e.id}:${e.meals}:${e.feedQuantity}',
    ]..sort();
    return parts.join('|');
  }

  /// The lines for one tank, seeded from what is already recorded today.
  ///
  /// Re-seeded whenever the SERVER data changes, not on a manual invalidation.
  ///
  /// Clearing the cache and then awaiting the refresh looked equivalent but was
  /// not: the controller drops its busy flag in a `finally`, which rebuilds
  /// this screen while `farmList` still holds the OLD tanks. The cache was
  /// refilled from those, and the newer response then found a populated cache
  /// and left it alone — so a fifth meal saved fine and the card kept showing
  /// four until the screen was reopened. Comparing a fingerprint cannot be
  /// raced: whichever build sees the new data re-seeds from it.
  List<MealRowState> _rowsFor(TankModel tank) {
    final tankId = tank.id ?? 0;
    final signature = _signature(tank.todaysFeed);

    if (_seededFrom[tankId] != signature || _rows[tankId] == null) {
      for (final r in _rows[tankId] ?? const <MealRowState>[]) {
        r.dispose();
      }

      final entries = [...tank.todaysFeed]
        ..sort(
          (a, b) => (int.tryParse(a.meals) ?? 0).compareTo(
            int.tryParse(b.meals) ?? 0,
          ),
        );

      _rows[tankId] = entries.isEmpty
          // Nothing recorded yet: one line, numbered 1. Not the schedule's 2,
          // 3 or 4 — those are expectations, and an empty box for a meal that
          // has not happened is just something to scroll past.
          ? [MealRowState(number: '1')]
          : [
              for (final e in entries)
                MealRowState(
                  historyId: e.id,
                  number: e.meals,
                  quantity: e.feedQuantity,
                ),
            ];

      _seededFrom[tankId] = signature;
    }

    return _rows[tankId]!;
  }

  /// Add a blank line, numbered on from the highest already on the card.
  ///
  /// Pre-filled rather than left empty: the next meal is almost always the next
  /// number, and the field stays editable for the times it is not.
  void _addRow(TankModel tank) {
    final rows = _rowsFor(tank);

    var highest = 0;
    for (final r in rows) {
      final n = int.tryParse(r.number.text.trim()) ?? 0;
      if (n > highest) highest = n;
    }

    setState(() => rows.add(MealRowState(number: '${highest + 1}')));
  }

  /// Take a line off the card.
  ///
  /// Only a line that has not been saved — one that has is removed with the
  /// bin, which deletes the record. The first line always stays: a card with no
  /// lines has nothing to record into.
  void _removeRow(TankModel tank, int index) {
    final rows = _rowsFor(tank);
    if (index <= 0 || index >= rows.length || rows[index].isSaved) return;

    setState(() => rows.removeAt(index).dispose());
  }

  /// Save every filled line on one card.
  ///
  /// A line with no record behind it is added; one whose number or quantity has
  /// changed is updated; an untouched line is skipped. Clearing a line does NOT
  /// delete the meal — that is the bin, so a stray backspace cannot erase a
  /// record.
  /// Today's note field for one tank, seeded from the server on first use.
  ///
  /// A field the farmer has edited is left alone when a fetch brings a
  /// different value; one still showing the old server copy adopts the new one.
  TextEditingController _noteFor(TankModel tank) {
    final tankId = tank.id ?? 0;
    final text = (tank.todayNote ?? '').trim();

    final controller = _noteControllers.putIfAbsent(
      tankId,
      () => TextEditingController(text: text),
    );

    final previous = _savedNotes[tankId] ?? '';
    if (previous != text && controller.text == previous) {
      controller.text = text;
    }
    _savedNotes[tankId] = text;

    return controller;
  }

  /// Write today's note for this tank, if it changed. Clearing it removes it.
  ///
  /// Returns true when something was actually written, so [_save] can tell a
  /// save that did nothing from one that saved only a note.
  Future<bool> _saveNoteIfChanged(TankModel tank, {bool silent = false}) async {
    final tankId = tank.id ?? 0;
    final controller = _noteControllers[tankId];
    if (controller == null) return false;

    final text = controller.text.trim();
    if (text == (_savedNotes[tankId] ?? '')) return false;

    final ok = await tankController.saveDayNote(
      tankId: '$tankId',
      date: _dateParam,
      note: text,
      silent: silent,
    );

    if (!mounted) return ok;

    // Only on success — recording it regardless would make a failed write look
    // saved, and the text would vanish on the next fetch.
    if (ok) setState(() => _savedNotes[tankId] = text);

    return ok;
  }

  /// Make sure [tank] has a stocking date, asking for one if it has none.
  ///
  /// Returns true when the tank has a date and the caller may carry on, false
  /// when the farmer backed out — in which case nothing has been written.
  ///
  /// Reuses the same sheet that starting a crop uses, so the question is
  /// asked in one voice wherever it comes up, and the same licence floor
  /// applies: a farm cannot be recorded as stocked before its cover began.
  Future<bool> _ensureStockingDate(TankModel tank) async {
    final existing = (tank.stockingDate ?? '').trim();
    if (existing.isNotEmpty) return true;

    // The earliest date this farm's cover allows, so the picker cannot offer
    // a day the server would refuse. Null on a free farm, which leaves the
    // picker unbounded — the server checks regardless.
    final farms = farmListController.farmList.value?.data ?? const [];
    final licence = farms
        .where((f) => f.id.toString() == widget.farmId)
        .map((f) => f.licence)
        .firstOrNull;

    final batch = await showStartBatchSheet(
      context,
      tankName: (tank.tankName ?? '').trim().isEmpty ? 'This tank' : tank.label,
      earliestStockingDate: licence?.earliestStockingDate,
    );

    // Backed out. Nothing saved, and the meal is not recorded either.
    if (batch == null || !mounted) return false;

    final ok = await tankController.updateTankStatus(
      status: 1,
      tankId: tank.id.toString(),
      farmId: widget.farmId,
      stockingDate: batch.stockingDate,
      feedUsedBefore: batch.feedUsedBefore,
    );

    if (!ok) {
      CustomToast.error('Could not save the stocking date. Please try again.');
      return false;
    }

    // Re-read, or the row on screen still has no date and the day number
    // beside the meal would be wrong for the rest of this visit.
    if (mounted) {
      await tankController.getTankList(widget.farmId, silent: true);
    }

    return mounted;
  }

  Future<void> _save(TankModel tank) async {
    final tankId = tank.id;
    if (tankId == null) return;
    if (tankController.isAddingTodayTankQuntity.value) return;

    // A tank with no stocking date has no crop to record feed against, so the
    // date is asked for HERE — the first moment it actually means something.
    //
    // It is optional when the farm is created, because a farmer often sets
    // the ponds up before stocking them and inventing a date there only
    // produced a figure that had to be corrected later. Feeding is different:
    // the day number, the FCR and the whole report are counted from this
    // date, so a meal recorded without one would be attached to nothing.
    if (!await _ensureStockingDate(tank)) return;

    // The note first, and on its own terms: the meal validation below returns
    // early when nothing was fed, and a day with no feed is exactly the day a
    // note explains. Silent, so this method reports the outcome once.
    final noteSaved = await _saveNoteIfChanged(tank, silent: true);
    if (!mounted) return;

    final rows = _rowsFor(tank);
    final toAdd = <MapEntry<String, String>>[];
    final toUpdate = <MapEntry<int, MapEntry<String, String>>>[];
    final seen = <int>{};

    // Meals the farmer left empty, named so the confirmation can list them.
    final blankMeals = <String>[];

    for (final row in rows) {
      final number = row.number.text.trim();
      final quantity = row.quantity.text.trim();

      // A line the farmer left alone entirely.
      if (number.isEmpty && quantity.isEmpty) continue;

      final parsedNumber = int.tryParse(number);
      if (parsedNumber == null || parsedNumber < 1) {
        CustomToast.show(message: 'Enter a meal number, like 1 or 2');
        return;
      }

      // A blank quantity is not an error.
      //
      // It means the tank was not fed at that sitting, which is ordinary —
      // and refusing the whole save over it threw away the figures the farmer
      // HAD typed into the other rows. Collected here and confirmed once
      // below, then saved as 0.
      //
      // A quantity that is present but unreadable is still an error: that is
      // a typo, not a skipped meal.
      if (quantity.isEmpty) {
        blankMeals.add(number);
      } else if (double.tryParse(quantity) == null) {
        CustomToast.show(message: 'Enter a quantity for meal $number');
        return;
      }

      // Two lines claiming the same meal would race each other on the server
      // and leave whichever landed last.
      if (!seen.add(parsedNumber)) {
        CustomToast.show(message: 'Meal $number is listed twice');
        return;
      }

      // Blank becomes an explicit zero, so the day records that this meal
      // happened and nothing was given — different from no row at all.
      final value = quantity.isEmpty ? '0' : quantity;

      if (row.historyId == null) {
        toAdd.add(MapEntry(number, value));
      } else {
        toUpdate.add(MapEntry(row.historyId!, MapEntry(number, value)));
      }
    }

    // Asked once, after the rows are known, so the farmer is not interrupted
    // per row. Nothing is asked when every meal has a figure.
    if (blankMeals.isNotEmpty) {
      final goAhead = await confirmBlankMeals(context, blankMeals);

      if (!goAhead || !mounted) return;
    }

    if (toAdd.isEmpty && toUpdate.isEmpty) {
      // Nothing fed is a complete, valid save when the note was the point of
      // it — only an empty note AND no meals is nothing to do.
      CustomToast.show(
        message: noteSaved
            ? 'Note saved'
            : 'Enter a quantity for at least one meal',
      );
      return;
    }

    var saved = 0;

    // Sequential, not concurrent: each write recomputes the tank's running
    // total server-side, and firing them together made the last response win
    // with a total that had not seen the others.
    for (final e in toUpdate) {
      final ok = await tankController.updateFeedEntry(
        historyId: e.key,
        tankId: tankId.toString(),
        meals: e.value.key,
        feedQuantity: e.value.value,
      );
      if (ok) saved++;
    }

    for (final e in toAdd) {
      // farmId deliberately omitted: passing it makes the controller fire its
      // own un-awaited refresh, which would race the awaited one below.
      final ok = await tankController.addTodayTankQuntity(
        feedQty: e.value,
        mealQty: e.key,
        tankId: tankId.toString(),
        // The SELECTED day, not today. Without it the server dates the row
        // now, so filling in a missed day silently wrote it to today instead —
        // and the day the farmer was looking at stayed empty.
        date: _dateParam,
      );
      if (ok) saved++;
    }

    if (!mounted || saved == 0) return;

    // No manual invalidation: _rowsFor re-seeds itself as soon as the
    // response changes the tank's meals.
    await tankController.getTankList(
      widget.farmId,
      silent: true,
      date: _dateParam,
    );
  }

  /// Remove one recorded meal, after confirming.
  Future<void> _deleteRow(int tankId, MealRowState row) async {
    final historyId = row.historyId;
    if (historyId == null) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Delete meal ${row.number.text.trim()}?',
          style: GoogleFonts.roboto(fontWeight: FontWeight.bold),
        ),
        content: Text(
          '${row.quantity.text.trim()} kg will be removed from today and from '
          'the tank total.',
          style: GoogleFonts.roboto(fontSize: 14),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    final ok = await tankController.deleteFeedEntry(
      historyId: historyId,
      tankId: tankId.toString(),
    );

    if (!ok || !mounted) return;

    // No manual invalidation: _rowsFor re-seeds itself as soon as the
    // response changes the tank's meals.
    await tankController.getTankList(
      widget.farmId,
      silent: true,
      date: _dateParam,
    );
  }

  /// 'Section A' rule, centred, matching the tank grid on the farm screen.
  ///
  /// Only drawn above the first tank of each section — an ordinary farm has no
  /// section on any tank, so its list is left exactly as it was.
  Widget _sectionHeader(String section) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10, top: 2),
      child: Row(
        children: [
          Expanded(child: Divider(color: Colors.grey.shade300, height: 1)),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              'Section $section',
              textAlign: TextAlign.center,
              style: GoogleFonts.roboto(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: AppColors.primary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(child: Divider(color: Colors.grey.shade300, height: 1)),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: CustomAppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.black),
          onPressed: () => Navigator.of(context).pop(),
        ),
        backgroundColor: AppColors.primary,
        foregroundColor: Colors.white,
        elevation: 0,
        title: const Text('Adding feed'),
      ),
      body: Obx(() {
        if (tankController.isLoading.value) {
          return const TankGridShimmer();
        }

        final allTanks = tankController.farmList.value?.data ?? [];

        // ACTIVE tanks only.
        //
        // An inactive tank has been harvested: its crop is closed and there is
        // nothing in it to feed. Listing it here offered a Save that would have
        // attached today's meal to a FINISHED batch — inflating that crop's
        // feed total and silently rewriting the FCR on a report the farmer had
        // already downloaded.
        //
        // Both conditions, not just `status`: the two can drift apart, and a
        // tank flagged active with no open batch has no batch to record
        // against either. batchActive defaults to true, so a payload from an
        // older server still behaves as before.
        final tanks = allTanks
            .where((t) => t.status == 1 && t.batchActive)
            .toList();

        // Of those, the ones that existed on the day being recorded.
        //
        // A tank cannot be fed before its crop went in. Tanks on one farm are
        // stocked on different days, so a date early enough for the first of
        // them is too early for the rest: with tank 2 stocked on the 6th and
        // tank 4 on the 9th, the 6th offered a card for tank 4 as well, and
        // feed saved through it landed in tank 4's history dated three days
        // before that crop existed.
        //
        // `_dayFor` is Day 0 for exactly that case, which is the test.
        // [_pickDate] still floors at the EARLIEST stocking across all tanks,
        // so the picker keeps offering the 6th — it is a real day for tank 2.
        final visibleTanks = tanks.where((t) => _dayFor(t) > 0).toList();

        // Hidden by the date rather than missing, so the count is worth
        // naming: a farmer who sees four tanks on one day and two on another
        // reads it as the app losing them.
        final hiddenByDate = tanks.length - visibleTanks.length;

        final recordedTotal = _recordedTotal(visibleTanks);
        final fedTanks = visibleTanks
            .where((t) => t.todaysFeed.isNotEmpty)
            .length;

        if (allTanks.isEmpty) {
          return const Center(child: Text("No Tank Found"));
        }

        // Every tank on the farm is harvested. Said plainly, because an empty
        // screen here reads as a loading failure.
        if (tanks.isEmpty) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 32),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.layers_clear_outlined,
                    size: 56,
                    color: Colors.grey.shade300,
                  ),
                  const SizedBox(height: 12),
                  Text(
                    'No active tanks',
                    style: GoogleFonts.roboto(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: Colors.grey.shade700,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Every tank on this farm is inactive, so there is nothing '
                    'to feed. Activate a tank to start a new crop.',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.roboto(
                      fontSize: 13,
                      color: Colors.grey.shade600,
                    ),
                  ),
                ],
              ),
            ),
          );
        }

        return Stack(
          children: [
            SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const SizedBox(height: 20),
                  Center(
                    child: Text(
                      "Today's feed Update",
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  const SizedBox(height: 4.0),
                  Center(
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          displayDate(_selectedDate),
                          style: GoogleFonts.roboto(
                            fontSize: 16,
                            fontWeight: FontWeight.w600,
                            color: _isToday
                                ? Colors.grey.shade800
                                : Colors.orange.shade900,
                          ),
                        ),
                        const SizedBox(width: 10),
                        InkWell(
                          onTap: () => _pickDate(tanks),
                          borderRadius: BorderRadius.circular(20),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.primary.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: AppColors.primary.withValues(alpha: 0.4),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.edit,
                                  size: 14,
                                  color: AppColors.primary,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'Edit',
                                  style: GoogleFonts.roboto(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                    color: AppColors.primary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  if (!_isToday) ...[
                    const SizedBox(height: 6),
                    Center(
                      child: Text(
                        'Filling in a past day',
                        style: GoogleFonts.roboto(
                          fontSize: 12,
                          color: Colors.orange.shade900,
                        ),
                      ),
                    ),
                  ],

                  if (hiddenByDate > 0) ...[
                    const SizedBox(height: 4),
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 32),
                        child: Text(
                          hiddenByDate == 1
                              ? '1 tank is hidden — it was stocked after this '
                                    'day'
                              : '$hiddenByDate tanks are hidden — they were '
                                    'stocked after this day',
                          textAlign: TextAlign.center,
                          style: GoogleFonts.roboto(
                            fontSize: 12,
                            color: Colors.grey.shade600,
                          ),
                        ),
                      ),
                    ),
                  ],

                  const SizedBox(height: 14),
                  Center(
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        decoration: BoxDecoration(
                          color: recordedTotal > 0
                              ? AppColors.primary.withValues(alpha: 0.07)
                              : Colors.grey.shade100,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: recordedTotal > 0
                                ? AppColors.primary.withValues(alpha: 0.25)
                                : Colors.grey.shade300,
                          ),
                        ),
                        // Wrap, not Row: the two halves sit side by side when
                        // they fit and the tank count drops to a second line
                        // when they don't. As a Row the total was ellipsised
                        // — "Feed added: 32…" — which hides the one number
                        // this pill exists to show. A figure the farmer has
                        // to open another screen to read is worse than a
                        // taller pill.
                        child: Wrap(
                          alignment: WrapAlignment.center,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          spacing: 8,
                          runSpacing: 4,
                          children: [
                            // Icon and total stay together on one run — the
                            // scale icon belongs to the weight, not to the
                            // pill as as whole.
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.scale_outlined,
                                  size: 16,
                                  color: recordedTotal > 0
                                      ? AppColors.primary
                                      : Colors.grey.shade600,
                                ),
                                const SizedBox(width: 8),
                                // Flexible so a very large total (or a big
                                // system font) wraps inside the pill rather
                                // than overflowing it.
                                Flexible(
                                  child: Text(
                                    recordedTotal > 0
                                        ? 'Feed added: ${_formatKg(recordedTotal)} kg'
                                        : 'No feed added yet',
                                    style: GoogleFonts.roboto(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: recordedTotal > 0
                                          ? AppColors.primary
                                          : Colors.grey.shade700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            if (fedTanks > 0)
                              Text(
                                '$fedTanks of ${visibleTanks.length} tanks',
                                style: GoogleFonts.roboto(
                                  fontSize: 12,
                                  color: Colors.grey.shade600,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 24.0),

                  ListView.builder(
                    itemCount: visibleTanks.length,
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    physics: const NeverScrollableScrollPhysics(),
                    itemBuilder: (context, index) {
                      final tank = visibleTanks[index];
                      final tankId = tank.id ?? 0;
                      final section = (tank.section ?? '').trim();
                      // The API hands the tanks back ordered by section, so a
                      // change from the tank before is the start of a new one.
                      final showHeader =
                          section.isNotEmpty &&
                          (index == 0 ||
                              (visibleTanks[index - 1].section ?? '').trim() !=
                                  section);

                      return Padding(
                        padding: const EdgeInsets.only(bottom: 16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (showHeader) _sectionHeader(section),
                            FeedUpdateCard(
                              tankName: tank.label,
                              dayInfo: "${_dayFor(tank)} Day",
                              rows: _rowsFor(tank),
                              // _noteFor FIRST: it refreshes _savedNotes from the
                              // server copy, and reading the baseline before that
                              // would hand the card the previous fetch's note.
                              noteController: _noteFor(tank),
                              savedNote: _savedNotes[tank.id ?? 0] ?? '',
                              // Writing a note goes with recording feed: create
                              // OR edit. This screen only ever lists ACTIVE tanks,
                              // so there is no finished-crop case here.
                              canEditNote:
                                  widget.access.canCreate ||
                                  widget.access.canEdit,
                              totalQuantity: tank.todaysQuantity,
                              isSaving:
                                  tankController.isAddingTodayTankQuntity.value,
                              onSave: () => _save(tank),
                              // Null hides the control: the endpoints behind them
                              // require create and delete access respectively, and
                              // a button that can only come back 403 is worse than
                              // no button.
                              // Same rule as saving one: create OR edit.
                              onAddRow:
                                  widget.access.canCreate ||
                                      widget.access.canEdit
                                  ? () => _addRow(tank)
                                  : null,
                              onRemoveRow: (i) => _removeRow(tank, i),
                              // delete OR edit, matching the endpoint — see the
                              // tank history screen for why.
                              onDeleteRow:
                                  widget.access.canDelete ||
                                      widget.access.canEdit
                                  ? (row) => _deleteRow(tankId, row)
                                  : null,
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                  const SizedBox(height: 24),
                ],
              ),
            ),
            if (tankController.isAddingTodayTankQuntity.value)
              Positioned.fill(
                child: Container(
                  color: Colors.grey.withValues(alpha: .3),
                  child: const Center(child: CircularProgressIndicator()),
                ),
              ),
          ],
        );
      }),
    );
  }
}

class FeedUpdateCard extends StatelessWidget {
  final String tankName;
  final String dayInfo;

  /// The meal lines, in the order they are shown.
  final List<MealRowState> rows;

  /// Today's total across every meal, summed server-side.
  final num totalQuantity;

  final bool isSaving;
  final VoidCallback onSave;

  /// Adds a blank line. Null when the viewer may not record feed.
  final VoidCallback? onAddRow;

  /// Takes an unsaved line off the card.
  final void Function(int index) onRemoveRow;

  /// Deletes a saved meal. Null when the viewer may not remove one.
  final void Function(MealRowState row)? onDeleteRow;

  /// Today's note for this tank. Owned by the screen's State — see [_noteFor].
  final TextEditingController? noteController;

  /// What the server holds for this tank's note today. The card needs the
  /// baseline to tell a typed note from one that arrived with the tank —
  /// that difference is half of whether Save has anything to do.
  final String savedNote;

  /// Whether the note may be typed into. False leaves it visible but
  /// read-only. There is no separate save: this card's Save writes the note
  /// along with the meals.
  final bool canEditNote;

  const FeedUpdateCard({
    super.key,
    required this.tankName,
    required this.dayInfo,
    required this.rows,
    required this.totalQuantity,
    required this.isSaving,
    required this.onSave,
    required this.onRemoveRow,
    this.onAddRow,
    this.onDeleteRow,
    this.noteController,
    this.savedNote = '',
    this.canEditNote = false,
  });

  /// Whole numbers read better without a trailing ".00".
  static String _fmt(num value) =>
      value % 1 == 0 ? value.toStringAsFixed(0) : value.toStringAsFixed(2);

  /// Whether this tank has anything worth writing for the selected day.
  ///
  /// Either a meal line that has been typed into or changed, or a note that
  /// differs from the server's. Same rule as the tank history card, so the two
  /// screens agree about when Save is worth offering.
  bool get _hasUnsavedChanges {
    if (rows.any((row) => row.isDirty)) return true;

    final note = noteController?.text.trim();

    return note != null && note != savedNote.trim();
  }

  @override
  Widget build(BuildContext context) {
    return Card(
      color: Colors.white,
      child: Padding(
        padding: const EdgeInsets.all(12.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: <Widget>[
            // Tank Name and Day Info
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: <Widget>[
                // Expanded: a long tank name and the day count together were
                // wider than the card and the row overflowed.
                Expanded(
                  child: Text(
                    tankName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.roboto(
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  dayInfo,
                  style: GoogleFonts.roboto(color: Colors.grey, fontSize: 14),
                ),
              ],
            ),

            const SizedBox(height: 14),

            // Column headings, once — the lines below are two bare fields.
            Row(
              children: [
                SizedBox(width: 78, child: _heading('Meal no.')),
                const SizedBox(width: 8),
                Expanded(child: _heading('Quantity')),
                const SizedBox(width: 32),
              ],
            ),
            const SizedBox(height: 6),

            for (int i = 0; i < rows.length; i++) ...[
              _mealRow(i),
              if (i < rows.length - 1) const SizedBox(height: 10),
            ],

            if (onAddRow != null) ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: isSaving ? null : onAddRow,
                  icon: const Icon(Icons.add, size: 16),
                  label: const Text('Add meal'),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.primary,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    textStyle: GoogleFonts.roboto(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ],

            const SizedBox(height: 14),
            _noteRow(),

            const Divider(height: 24),

            Row(
              children: [
                Expanded(
                  child: Text(
                    "Today's total",
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.roboto(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: Colors.black87,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${_fmt(totalQuantity)} kg',
                  style: GoogleFonts.roboto(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primary,
                  ),
                ),
              ],
            ),

            const SizedBox(height: 12),

            // One Save for the whole card — the farmer fills the meals they
            // have given and saves once, rather than once per meal.
            // Pale and inert until this tank has something worth writing.
            // Same button and the same rule as the tank history card, so the
            // two screens a farmer moves between behave alike.
            Align(
              alignment: Alignment.centerRight,
              child: SaveStateBuilder(
                inputs: [
                  for (final row in rows) ...row.listenables,
                  if (noteController != null) noteController!,
                ],
                builder: (_) => FarmSaveButton(
                  onPressed: onSave,
                  enabled: _hasUnsavedChanges,
                  isLoading: isSaving,
                  borderRadius: 18,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Today's free-text note for this tank.
  ///
  /// Written by this card's own Save, not a button of its own — the same shape
  /// as the tank history screen, so a note is recorded the same way wherever
  /// the farmer happens to be.
  Widget _noteRow() {
    if (noteController == null) return const SizedBox.shrink();

    final readOnly = !canEditNote;

    return FarmNoteField(
      controller: noteController!,
      readOnly: readOnly,
      hintText: readOnly
          ? 'No notes for today'
          : 'Water change, aerator down, medicine given…',
    );
  }

  Widget _heading(String text) => Text(
    text,
    style: GoogleFonts.roboto(
      fontSize: 11,
      fontWeight: FontWeight.w500,
      color: Colors.grey.shade700,
    ),
  );

  Widget _mealRow(int index) {
    final row = rows[index];

    return Row(
      children: [
        SizedBox(
          width: 78,
          child: TextField(
            controller: row.number,
            keyboardType: TextInputType.number,
            textAlign: TextAlign.center,
            decoration: _fieldDecoration(hint: '1', recorded: row.isSaved),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: TextField(
            controller: row.quantity,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: _fieldDecoration(
              hint: '0.00',
              suffix: 'kg',
              recorded: row.isSaved,
            ),
          ),
        ),

        // A saved meal gets the bin, which deletes the record.
        if (row.isSaved && onDeleteRow != null) ...[
          const SizedBox(width: 4),
          InkWell(
            onTap: () => onDeleteRow!(row),
            customBorder: const CircleBorder(),
            child: const Padding(
              padding: EdgeInsets.all(4),
              child: Icon(Icons.delete_outline, size: 20, color: Colors.red),
            ),
          ),
        ] else if (!row.isSaved && index > 0) ...[
          const SizedBox(width: 4),
          InkWell(
            onTap: () => onRemoveRow(index),
            customBorder: const CircleBorder(),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(Icons.close, size: 20, color: Colors.grey.shade600),
            ),
          ),
        ] else
          const SizedBox(width: 32),
      ],
    );
  }

  InputDecoration _fieldDecoration({
    required String hint,
    required bool recorded,
    String? suffix,
  }) {
    return InputDecoration(
      hintText: hint,
      hintStyle: GoogleFonts.roboto(color: Colors.grey.shade500, fontSize: 13),
      suffixText: suffix,
      suffixStyle: GoogleFonts.roboto(fontSize: 13, color: Colors.black54),
      contentPadding: const EdgeInsets.symmetric(
        vertical: 10.0,
        horizontal: 10.0,
      ),
      isDense: true,
      // A saved line reads as settled; a new one as still to do.
      filled: recorded,
      fillColor: AppColors.primary.withValues(alpha: 0.04),
      enabledBorder: OutlineInputBorder(
        borderSide: BorderSide(
          color: recorded
              ? AppColors.primary.withValues(alpha: 0.4)
              : Colors.grey.shade300,
        ),
        borderRadius: BorderRadius.circular(4.0),
      ),
      focusedBorder: const OutlineInputBorder(
        borderSide: BorderSide(color: AppColors.primary),
        borderRadius: BorderRadius.all(Radius.circular(4.0)),
      ),
    );
  }
}
