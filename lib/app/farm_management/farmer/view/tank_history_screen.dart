import 'package:flutter/material.dart';
import 'package:seedsuser/app/common/custom_appbar.dart';
import 'package:get/get.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:seedsuser/app/common/app_color.dart';
import 'package:seedsuser/app/common/refresh_button.dart';
import 'package:seedsuser/app/common/custom_toast.dart';
import 'package:seedsuser/app/farm_management/farmer/widget/blank_meals_dialog.dart';
import 'package:seedsuser/app/farm_management/farmer/util/date_format.dart';
import 'package:seedsuser/app/farm_management/farmer/util/feed_report.dart';
import 'package:seedsuser/app/farm_management/farmer/controller/farm_controller.dart';
import 'package:seedsuser/app/farm_management/farmer/controller/tank_controller.dart';
import 'package:seedsuser/app/farm_management/farmer/widget/start_batch_sheet.dart';
import 'package:seedsuser/app/farm_management/farmer/model/farm_access_model.dart';
import 'package:seedsuser/app/farm_management/farmer/model/meal_row_state.dart';
import 'package:seedsuser/app/farm_management/farmer/model/tank_feed_history_response.dart';
import 'package:seedsuser/app/farm_management/farmer/widget/farm_save_button.dart';
import 'package:seedsuser/app/farm_management/farmer/widget/farm_note_field.dart';
import 'package:seedsuser/app/farm_management/farmer/widget/farm_shimmer.dart';

// Data model for a single meal entry
class MealEntry {
  final String meal;
  final String quantity;

  /// Row id in tank_feed_histories — what the edit endpoint updates.
  final int? historyId;

  MealEntry(this.meal, this.quantity, {this.historyId});
}

// Data model for a daily feed record
class DailyFeedRecord {
  final String date;
  final bool isExpandable;
  bool isExpanded;
  final List<MealEntry> entries;
  final bool hasLink;

  /// What someone wrote about this day, if anything.
  final String? note;

  DailyFeedRecord({
    required this.date,
    this.isExpandable = true,
    this.isExpanded = true,
    required this.entries,
    this.hasLink = false,
    this.note,
  });

  /// Whether the collapsed card should carry the note marker.
  bool get hasNote => (note ?? '').trim().isNotEmpty;
}

class TankFeedScreen extends StatefulWidget {
  const TankFeedScreen({
    super.key,
    required this.tankId,
    required this.tankName,
    required this.farmName,
    this.access = const FarmAccess.ownerFallback(),
  });
  final String tankId;
  final String tankName;
  final String farmName;

  /// Recording feed or correcting one needs create OR edit, and
  /// removing one needs delete — the three endpoints behind this screen are
  /// gated on exactly those. Offering all three to everyone turned a partner's
  /// missing permission into "Failed to save tank".
  final FarmAccess access;
  @override
  State<TankFeedScreen> createState() => _TankFeedScreenState();
}

class _TankFeedScreenState extends State<TankFeedScreen> {
  // Registered here when it is not already, rather than find()-ing blind:
  // find() throws when nothing put() the controller first, which killed this
  // screen on construction rather than showing anything.
  final TankController _tankController = Get.isRegistered<TankController>()
      ? Get.find<TankController>()
      : Get.put(TankController());
  // Mock data

  /// The meal lines on each day's card, keyed by date.
  ///
  /// A day opens with one line — meal 1 — or with a line per meal already
  /// recorded, and the farmer adds more as needed. Nothing is assumed about how
  /// many: the 2/3/4 schedule generates a plausible past history for a tank
  /// stocked before the farm was registered, it does not cap what happened.
  ///
  /// Keyed by DATE rather than card position: the list is rebuilt whenever the
  /// history reloads, and an index key handed a day the text typed into a
  /// different one as soon as the range shifted at midnight.
  final Map<String, List<MealRowState>> _rows = {};

  /// Dates the user has collapsed. Absent means expanded.
  final Map<String, bool> _collapsed = {};

  /// One note field per day, keyed by date — the same shape as [_collapsed] and
  /// [_rows], and for the same reason: the card is a StatelessWidget rebuilt on
  /// every setState, so a controller created there would lose what was typed.
  final Map<String, TextEditingController> _noteControllers = {};

  /// What the server last said each day's note was, so a field can be told
  /// apart from an unsaved edit and the Save offered only when it matters.
  final Map<String, String> _savedNotes = {};

  /// Generate the report, then either save it or hand it to the share sheet.
  ///
  /// The link is asked for at the moment of tapping rather than held from
  /// earlier: the report is built server-side from whatever has been recorded,
  /// so a stale link would hand over a stale document.
  Future<void> _handleReport(_ReportAction action) async {
    if (_reportAction != null) return;

    setState(() => _reportAction = action);

    try {
      final link = await _tankController.getReport(tankId: widget.tankId);

      if (!mounted || link == null || link.isEmpty) return;

      switch (action) {
        case _ReportAction.open:
          await openReport(
            link,
            tankName: widget.tankName,
            farmName: widget.farmName,
          );
        case _ReportAction.download:
          await downloadReport(
            link,
            tankName: widget.tankName,
            farmName: widget.farmName,
          );
        case _ReportAction.share:
          await shareReport(
            link,
            tankName: widget.tankName,
            farmName: widget.farmName,
          );
      }
    } finally {
      if (mounted) setState(() => _reportAction = null);
    }
  }

  Widget _reportButton({
    required IconData icon,
    required String label,
    required bool busy,
    required VoidCallback onTap,
  }) {
    return OutlinedButton.icon(
      onPressed: _reportAction != null ? null : onTap,
      icon: busy
          ? SizedBox(
              height: 15,
              width: 15,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: Colors.orange.shade800,
              ),
            )
          : Icon(icon, size: 17),
      label: Text(
        label,
        style: GoogleFonts.roboto(fontSize: 13, fontWeight: FontWeight.w600),
      ),
      style: OutlinedButton.styleFrom(
        foregroundColor: Colors.orange.shade900,
        backgroundColor: Colors.white,
        side: BorderSide(color: Colors.orange.shade300),
        padding: const EdgeInsets.symmetric(vertical: 10),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
    );
  }

  /// True for the card the farmer is most likely here to fill in.
  bool _isToday(String date) {
    final parsed = DateTime.tryParse(date);
    if (parsed == null) return false;

    final now = DateTime.now();
    return parsed.year == now.year &&
        parsed.month == now.month &&
        parsed.day == now.day;
  }

  /// Which report action is running, so its button can show a spinner and
  /// neither can be fired twice while the file is being fetched.
  _ReportAction? _reportAction;

  /// Shared by the scroll view and its Scrollbar, so the thumb tracks the list.
  final ScrollController _scrollController = ScrollController();

  /// What the server last said about a day's meals, so a change can be seen.
  final Map<String, String> _seededFrom = {};

  /// A fingerprint of a day's recorded meals — ids, numbers and quantities.
  String _signature(List<MealEntry> entries) {
    final parts = [
      for (final e in entries) '${e.historyId}:${e.meal}:${e.quantity}',
    ]..sort();
    return parts.join('|');
  }

  /// The lines for one day, seeded from what is already recorded on it.
  ///
  /// Re-seeded whenever the SERVER data changes, not on a manual invalidation.
  ///
  /// Clearing the cache and then awaiting the refresh looked equivalent but was
  /// not: the controller drops its busy flag in a `finally`, which rebuilds
  /// this screen while the history still holds the OLD entries. The cache was
  /// refilled from those, and the newer response then found a populated cache
  /// and left it alone — so a meal saved fine and the card kept showing the
  /// previous set until the screen was reopened. Comparing a fingerprint cannot
  /// be raced: whichever build sees the new data re-seeds from it.
  List<MealRowState> _rowsFor(String date, List<MealEntry> entries) {
    final signature = _signature(entries);

    if (_seededFrom[date] != signature || _rows[date] == null) {
      for (final r in _rows[date] ?? const <MealRowState>[]) {
        r.dispose();
      }

      final sorted = [...entries]
        ..sort(
          (a, b) =>
              (int.tryParse(a.meal) ?? 0).compareTo(int.tryParse(b.meal) ?? 0),
        );

      _rows[date] = sorted.isEmpty
          // Nothing recorded on this day yet: one line, numbered 1.
          ? [MealRowState(number: '1')]
          : [
              for (final e in sorted)
                MealRowState(
                  historyId: e.historyId,
                  number: e.meal,
                  quantity: e.quantity,
                ),
            ];

      _seededFrom[date] = signature;
    }

    return _rows[date]!;
  }

  /// Add a blank line, numbered on from the highest already on the card.
  void _addRow(String date, List<MealEntry> entries) {
    final rows = _rowsFor(date, entries);

    var highest = 0;
    for (final r in rows) {
      final n = int.tryParse(r.number.text.trim()) ?? 0;
      if (n > highest) highest = n;
    }

    setState(() => rows.add(MealRowState(number: '${highest + 1}')));
  }

  /// Take an unsaved line off a card. The first line always stays.
  void _removeRow(String date, List<MealEntry> entries, int index) {
    final rows = _rowsFor(date, entries);
    if (index <= 0 || index >= rows.length || rows[index].isSaved) return;

    setState(() => rows.removeAt(index).dispose());
  }

  /// True while the app bar's refresh is in flight, so the button can show it.
  bool _refreshing = false;

  /// Re-read the tank's history from the server.
  ///
  /// Silent on purpose. The loading flag swaps the whole body for a shimmer,
  /// which throws away the scroll position — and this list runs one card per
  /// day since stocking, so a farmer refreshing near the bottom would be
  /// bounced back to the top. The spinner in the button is the feedback.
  Future<void> _refresh() async {
    if (_refreshing) return;

    setState(() => _refreshing = true);

    // Raise the shimmer here and keep the fetch `silent`, matching the farm
    // screen. A silent refresh on its own changed the numbers with no visible
    // sign anything had happened; a non-silent one would raise the shimmer but
    // also fire the controller's own toast.
    _tankController.isTankHistoryLoading.value = true;
    final startedAt = DateTime.now();

    try {
      await _tankController.getTankHistory(widget.tankId, silent: true);
    } finally {
      // Against a local server this returns in single-digit milliseconds, so
      // the shimmer would never get a frame to render. Hold the remainder.
      const minimumShimmer = Duration(milliseconds: 700);
      final elapsed = DateTime.now().difference(startedAt);
      if (elapsed < minimumShimmer) {
        await Future.delayed(minimumShimmer - elapsed);
      }

      // finally, so a failed request cannot strand the screen in shimmer.
      _tankController.isTankHistoryLoading.value = false;
      if (mounted) setState(() => _refreshing = false);
    }
  }

  @override
  void dispose() {
    _scrollController.dispose();
    for (final rows in _rows.values) {
      for (final r in rows) {
        r.dispose();
      }
    }
    for (final c in _noteControllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  void initState() {
    // The controller is shared and outlives this screen, so a spinner left up
    // by earlier work would dim a screen that has only just opened.
    _tankController.isAddingTodayTankQuntity(false);

    _tankController.getTankHistory(widget.tankId).then((_) => _askForStockingDateIfMissing());
    super.initState();
  }

  /// Asked once, the moment an unstocked tank is opened.
  ///
  /// A tank with no stocking date shows an empty screen — no days, no age, no
  /// meal boxes — and nothing on it explains why or what to do. Rather than
  /// leave the farmer looking at a blank card, the question is put to them
  /// here: when did you stock this pond?
  ///
  /// Only ever asked when the date is genuinely missing, so a normal tank
  /// opens straight onto its history as before. Dismissing it is allowed —
  /// a farmer may simply be looking — and the same question comes back when
  /// they try to record a meal, which is the point it cannot be skipped.
  bool _askedForDate = false;

  Future<void> _askForStockingDateIfMissing() async {
    if (!mounted || _askedForDate) return;

    final history = _tankController.tankHistoryData.value;

    // Still loading, or the request failed — say nothing rather than
    // prompting on a screen whose state we do not know.
    if (history == null) return;
    if ((history.stockingDate ?? '').trim().isNotEmpty) return;

    // Recording feed is what the date unlocks, so somebody who cannot record
    // feed is not the person to ask.
    if (!widget.access.canCreate && !widget.access.canEdit) return;

    _askedForDate = true;

    // The farm this tank belongs to — needed to save, and not passed to this
    // screen. Read from the tank list the previous screen already loaded.
    final farmId = _tankController.farmList.value?.data
        ?.where((t) => t.id.toString() == widget.tankId)
        .map((t) => t.farmId?.toString())
        .firstOrNull;

    if (farmId == null || !mounted) return;

    final farms = farmListController.farmList.value?.data ?? const [];
    final licence = farms
        .where((f) => f.id.toString() == farmId)
        .map((f) => f.licence)
        .firstOrNull;

    final batch = await showStartBatchSheet(
      context,
      tankName: widget.tankName,
      earliestStockingDate: licence?.earliestStockingDate,
    );

    if (batch == null || !mounted) return;

    final ok = await _tankController.updateTankStatus(
      status: 1,
      tankId: widget.tankId,
      farmId: farmId,
      stockingDate: batch.stockingDate,
      feedUsedBefore: batch.feedUsedBefore,
    );

    if (!mounted) return;

    if (!ok) {
      CustomToast.error('Could not save the stocking date. Please try again.');
      return;
    }

    // Re-read, so the day cards and the age appear without a manual refresh.
    await _tankController.getTankHistory(widget.tankId, silent: true);
  }

  /// Save every filled line on one day's card.
  ///
  /// A line with no record behind it is added; one whose number or quantity has
  /// changed is updated; an untouched line is skipped. Clearing a line does NOT
  /// delete the meal — that is the bin, so a stray backspace cannot erase a
  /// record.
  /// The note field for one day, seeded from the server on first use.
  ///
  /// [saved] is what the server holds. It is recorded separately so a later
  /// fetch can refresh a field the farmer is NOT editing, without overwriting
  /// one they are.
  TextEditingController _noteFor(String date, String? saved) {
    final text = (saved ?? '').trim();
    final controller = _noteControllers.putIfAbsent(
      date,
      () => TextEditingController(text: text),
    );

    // The server's copy changed and the field still shows the old server copy
    // — adopt it. A field the farmer has edited is left alone.
    final previous = _savedNotes[date] ?? '';
    if (previous != text && controller.text == previous) {
      controller.text = text;
    }
    _savedNotes[date] = text;

    return controller;
  }

  /// Write this day's note, if it differs from what the server holds.
  ///
  /// Returns true when something was actually written, so [_saveDay] can tell a
  /// save that did nothing from one that saved only a note.
  Future<bool> _saveNoteIfChanged(String date, {bool silent = false}) async {
    final controller = _noteControllers[date];
    if (controller == null) return false;

    final text = controller.text.trim();
    if (text == (_savedNotes[date] ?? '')) return false;

    final ok = await _tankController.saveDayNote(
      tankId: widget.tankId,
      date: date,
      note: text,
      silent: silent,
    );

    if (!mounted) return ok;

    if (ok) {
      // Only on success — recording it regardless would make a failed write
      // look saved, and the text would vanish on the next fetch.
      setState(() => _savedNotes[date] = text);
    }

    return ok;
  }

  Future<void> _saveDay(String date, List<MealEntry> entries) async {
    if (_tankController.isAddingTodayTankQuntity.value) return;

    // The note goes first, and on its own terms.
    //
    // It has to be saved BEFORE the meal validation below, which returns early
    // on a day with nothing fed — and a day with no feed is exactly the day a
    // note explains. Silent, because this method reports the outcome once at
    // the end rather than stacking a second toast.
    final noteSaved = await _saveNoteIfChanged(date, silent: true);
    if (!mounted) return;

    final rows = _rowsFor(date, entries);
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
      // Nothing fed. That is a complete, valid save when the note was the
      // point of it — only an empty note AND no meals is nothing to do.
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
      final ok = await _tankController.updateFeedEntry(
        historyId: e.key,
        tankId: widget.tankId,
        meals: e.value.key,
        feedQuantity: e.value.value,
      );
      if (ok) saved++;
    }

    for (final e in toAdd) {
      final ok = await _tankController.addTodayTankQuntity(
        feedQty: e.value,
        mealQty: e.key,
        tankId: widget.tankId,
        date: date,
      );
      if (ok) saved++;
    }

    if (!mounted || saved == 0) return;

    // No manual invalidation: _rowsFor re-seeds itself as soon as the
    // response changes this day's meals.
    //
    // Silent: keep the farmer where they were, so the next day's card is
    // still under their thumb instead of 20 cards up.
    await _tankController.getTankHistory(widget.tankId, silent: true);
  }

  /// Remove one recorded meal, after confirming.
  Future<void> _deleteRow(String date, MealRowState row) async {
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
          '${row.quantity.text.trim()} kg will be removed from this day and '
          'from the tank total.',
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

    final ok = await _tankController.deleteFeedEntry(
      historyId: historyId,
      tankId: widget.tankId,
    );

    if (!ok || !mounted) return;

    await _tankController.getTankHistory(widget.tankId, silent: true);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(60.0),
        child: CustomAppBar(
          leading: IconButton(
            icon: const Icon(Icons.arrow_back, color: Colors.black),
            onPressed: () => Navigator.of(context).pop(),
          ),
          backgroundColor: AppColors.primary,
          foregroundColor: Colors.white,
          elevation: 0,
          title: Text(
            widget.farmName,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.roboto(color: Colors.white, fontSize: 18),
          ),
          actions: [
            // The same shared button the farm screen uses, so refresh looks
            // and behaves identically on both.
            RefreshButton(onTap: _refresh),
            const SizedBox(width: 16),
          ],
        ),
      ),
      body: Obx(() {
        final tankHistory = _tankController.tankHistoryData.value;
        if (_tankController.isTankHistoryLoading.value) {
          return const TankHistoryShimmer();
        }

        // Whether this tank's crop is still running. A harvested batch is
        // shown but not editable — see the banner and `canRecord` below.
        final batchActive = tankHistory?.batchActive ?? true;

        // Every day from stocking to today gets a card, newest first —
        // including days with nothing recorded.
        //
        // Only dates that HAVE rows come back from the API, so a day the
        // farmer missed would simply vanish from the list and there would be
        // no way to enter it later. Building the range instead means yesterday
        // is still there to fill in tomorrow, or next week.
        final history = tankHistory?.dates ?? <TankDate>[];
        final byDate = {for (final d in history) d.date: d};

        String key(DateTime d) =>
            "${d.year.toString().padLeft(4, '0')}-"
            "${d.month.toString().padLeft(2, '0')}-"
            "${d.day.toString().padLeft(2, '0')}";

        final now = DateTime.now();
        final today = DateTime(now.year, now.month, now.day);

        final stocked = DateTime.tryParse(tankHistory?.stockingDate ?? '');

        var cursor = stocked == null
            ? today
            : DateTime(stocked.year, stocked.month, stocked.day);

        // Guard against a bad or far-past stocking date producing thousands of
        // cards; a year of history is already more than anyone scrolls.
        if (today.difference(cursor).inDays > 400) {
          cursor = today.subtract(const Duration(days: 400));
        }

        final notesByDate = tankHistory?.notes ?? const <String, String>{};
        final dates = <TankDate>[];
        for (
          var d = today;
          !d.isBefore(cursor);
          d = d.subtract(const Duration(days: 1))
        ) {
          // A day with no feed rows can still carry a note, so the synthesised
          // card reads it from the response's map — `dates` only ever holds
          // days that HAVE feed.
          dates.add(
            byDate[key(d)] ??
                TankDate(
                  date: key(d),
                  tankDateHistory: const [],
                  note: notesByDate[key(d)],
                ),
          );
        }

        // Any recorded date outside that window (e.g. entered before the
        // stocking date was corrected) still deserves to be shown.
        for (final d in history) {
          if (!dates.any((x) => x.date == d.date)) dates.add(d);
        }

        // How long this crop has been going, counting the stocking day as
        // day 1. A running crop counts to today; a harvested one stops at the
        // last day feed was recorded, since it is no longer ageing.
        int? daysDone;

        if (stocked != null) {
          final start = DateTime(stocked.year, stocked.month, stocked.day);

          var end = today;

          if (!batchActive) {
            final fed = history
                .map((d) => DateTime.tryParse(d.date))
                .whereType<DateTime>()
                .toList();

            if (fed.isNotEmpty) {
              fed.sort();
              end = fed.last;
            }
          }

          // A crop stocked in the future has not started: 0 days done.
          daysDone = end.isBefore(start) ? 0 : end.difference(start).inDays + 1;
        }

        // "Total feed Used" in the design — summed from the rows already
        // loaded, so it needs no extra request.
        final totalFeedUsed = history.fold<double>(
          0,
          (sum, d) =>
              sum +
              d.tankDateHistory.fold<double>(
                0,
                (s2, item) =>
                    s2 + (double.tryParse(item.feedQuantity.toString()) ?? 0),
              ),
        );

        return Stack(
          children: [
            // A visible thumb down the right edge: this list runs one card per
            // day since stocking, so there is otherwise no sense of its length.
            Scrollbar(
              controller: _scrollController,
              thumbVisibility: true,
              radius: const Radius.circular(8),
              thickness: 4,
              child: SingleChildScrollView(
                controller: _scrollController,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: Column(
                        children: [
                          Text(
                            widget.tankName,
                            style: GoogleFonts.roboto(
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              color: Colors.black87,
                            ),
                          ),
                          // How long the crop has been running, not which
                          // numbered batch it is. Stocking and harvesting a
                          // tank is just how a farm works; the farmer counts
                          // days, not cycles.
                          if (daysDone != null) ...[
                            const SizedBox(height: 4),
                            Text(
                              daysDone == 0
                                  ? 'Not stocked yet'
                                  : '$daysDone ${daysDone == 1 ? 'day' : 'days'} done',
                              style: GoogleFonts.roboto(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: batchActive
                                    ? AppColors.primary
                                    : Colors.grey.shade600,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),

                    // An inactive tank cannot be added to. Said once, at the
                    // top, rather than leaving the farmer to work out why every
                    // card below has no fields in it — and with the report to
                    // hand, since that is the only thing left to do here.
                    if (!batchActive)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.orange.shade50,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.orange.shade200),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.info_outline,
                                    size: 18,
                                    color: Colors.orange.shade800,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'This tank is inactive. The records below '
                                      'are read-only — you can download or share '
                                      'the report.',
                                      style: GoogleFonts.roboto(
                                        fontSize: 12,
                                        color: Colors.orange.shade900,
                                      ),
                                    ),
                                  ),
                                ],
                              ),

                              // The crop's result, once it has been weighed.
                              // Only shown when the server could state a ratio
                              // — an unweighed harvest has none, and printing
                              // "0.00" would read as an excellent result.
                              if (tankHistory?.fcr != null) ...[
                                const SizedBox(height: 10),
                                Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(
                                      color: Colors.orange.shade200,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.calculate_outlined,
                                        size: 16,
                                        color: Color(0xFF137333),
                                      ),
                                      const SizedBox(width: 6),
                                      Text(
                                        'FCR '
                                        '${tankHistory!.fcr!.toStringAsFixed(2)}',
                                        style: GoogleFonts.roboto(
                                          fontSize: 14,
                                          fontWeight: FontWeight.bold,
                                          color: const Color(0xFF137333),
                                        ),
                                      ),
                                      if (tankHistory.harvestQuantity !=
                                          null) ...[
                                        const SizedBox(width: 8),
                                        Expanded(
                                          child: Text(
                                            'Harvest '
                                            '${tankHistory.harvestQuantity!.toStringAsFixed(0)} kg',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: GoogleFonts.roboto(
                                              fontSize: 12,
                                              color: Colors.grey.shade700,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],

                              const SizedBox(height: 10),
                              // Open, above the other two and full width —
                              // the same arrangement as the popup shown right
                              // after harvesting, so the two places a farmer
                              // meets these buttons look alike.
                              SizedBox(
                                width: double.infinity,
                                child: _reportButton(
                                  icon: Icons.visibility_rounded,
                                  label: 'Open',
                                  busy: _reportAction == _ReportAction.open,
                                  onTap: () =>
                                      _handleReport(_ReportAction.open),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: _reportButton(
                                      icon: Icons.download_rounded,
                                      label: 'Download',
                                      busy:
                                          _reportAction ==
                                          _ReportAction.download,
                                      onTap: () =>
                                          _handleReport(_ReportAction.download),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: _reportButton(
                                      icon: Icons.share_rounded,
                                      label: 'Share',
                                      busy:
                                          _reportAction == _ReportAction.share,
                                      onTap: () =>
                                          _handleReport(_ReportAction.share),
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.grey.shade300),
                        ),
                        child: Column(
                          children: [
                            Text(
                              "${totalFeedUsed.toStringAsFixed(totalFeedUsed % 1 == 0 ? 0 : 2)} kgs",
                              style: GoogleFonts.roboto(
                                fontSize: 20,
                                fontWeight: FontWeight.bold,
                                color: Colors.black87,
                              ),
                            ),
                            const SizedBox(height: 4),
                            Text(
                              "Total feed Used",
                              style: GoogleFonts.roboto(
                                fontSize: 14,
                                color: Colors.black54,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Column(
                      children: List.generate(dates.length, (index) {
                        final tankDate = dates[index];
                        final date = tankDate.date;

                        final entries = tankDate.tankDateHistory
                            .map(
                              (item) => MealEntry(
                                item.meals.toString(),
                                item.feedQuantity.toString(),
                                historyId: item.id,
                              ),
                            )
                            .toList();

                        return Padding(
                          padding: const EdgeInsets.only(bottom: 16.0),
                          child: DailyFeedCard(
                            isLoading:
                                _tankController.isAddingTodayTankQuntity.value,
                            record: DailyFeedRecord(
                              date: date,
                              isExpanded:
                                  !(_collapsed[date] ?? !_isToday(date)),
                              entries: entries,
                              note: tankDate.note,
                            ),
                            rows: _rowsFor(date, entries),
                            // _noteFor FIRST: it refreshes _savedNotes[date]
                            // from the server's copy, and reading the baseline
                            // before that would hand the card the previous
                            // fetch's note and light Save on a day nobody had
                            // touched.
                            noteController: _noteFor(date, tankDate.note),
                            savedNote: _savedNotes[date] ?? '',
                            // Writing a note goes with recording feed:
                            // create OR edit. A finished crop takes no new
                            // notes — the note stays readable either way.
                            // The day's own Save writes it.
                            canEditNote:
                                batchActive &&
                                (widget.access.canCreate ||
                                    widget.access.canEdit),
                            onTapHeader: () => setState(() {
                              _collapsed[date] =
                                  !(_collapsed[date] ?? !_isToday(date));
                            }),
                            onSave: () => _saveDay(date, entries),
                            // Null hides the control entirely — the card falls
                            // back to a read-only record of the day, which is
                            // exactly what view-only access means.
                            //
                            // Correcting a meal is the same box as recording
                            // one, so the boxes need create OR edit.
                            //
                            // A FINISHED batch is read-only whatever the
                            // viewer holds: the crop has been harvested, so
                            // there is nothing left to record against it. The
                            // records stay visible and the report stays
                            // downloadable.
                            // The boxes are SHOWN to anyone who can write on
                            // this farm at all — a manager or partner sees the
                            // same card the owner does, and what they may
                            // actually save is settled on Save.
                            //
                            // They were briefly hidden on a day with nothing
                            // recorded unless the viewer held create, which
                            // left an edit-only manager staring at "Nothing
                            // recorded on this day." with no way to see what
                            // the day even offers. Hiding the fields answered
                            // the wrong question: the fields are the record,
                            // and access governs the write, not the view.
                            canRecord:
                                batchActive &&
                                (widget.access.canCreate ||
                                    widget.access.canEdit),
                            // Same rule as saving one: create OR edit.
                            // Left on create alone, an edit-only manager could
                            // change meal 1 but never add meal 2.
                            onAddRow:
                                batchActive &&
                                    (widget.access.canCreate ||
                                        widget.access.canEdit)
                                ? () => _addRow(date, entries)
                                : null,
                            onRemoveRow: (i) => _removeRow(date, entries, i),
                            // delete OR edit, matching the endpoint.
                            // Removing a meal is part of correcting a day: a
                            // figure typed against the wrong tank can only be
                            // undone by taking the row away, so someone trusted
                            // to fix the record needs it.
                            onDeleteRow:
                                widget.access.canDelete || widget.access.canEdit
                                ? (row) => _deleteRow(date, row)
                                : null,
                          ),
                        );
                      }),
                    ),
                  ],
                ),
              ),
            ),
            if (_tankController.isAddingTodayTankQuntity.value)
              Positioned(
                child: Container(
                  decoration: BoxDecoration(color: Colors.grey.withOpacity(.3)),
                  height: MediaQuery.of(context).size.height,
                  width: MediaQuery.of(context).size.width,
                  child: Center(child: CircularProgressIndicator()),
                ),
              ),
          ],
        );
      }),
    );
  }
}

/// One day of a tank's feed: a header that stays visible when collapsed, and —
/// when open — a line per meal, each with its number and its quantity.
///
/// A day opens with one line and the farmer adds another for each further meal
/// they gave. Both halves of a line are typed, the meal NUMBER included, so a
/// meal recorded out of order can still be called what it was.
class DailyFeedCard extends StatelessWidget {
  final DailyFeedRecord record;

  /// The meal lines, in the order they are shown.
  final List<MealRowState> rows;

  final VoidCallback onTapHeader;
  final VoidCallback onSave;

  /// False for view-only access: the card becomes a read-only record of the
  /// day, with no fields and no Save.
  final bool canRecord;

  /// Adds a blank line. Null when the viewer may not record feed.
  final VoidCallback? onAddRow;

  /// Takes an unsaved line off the card.
  final void Function(int index) onRemoveRow;

  /// Deletes a saved meal. Null when the viewer may not remove one.
  final void Function(MealRowState row)? onDeleteRow;

  final bool isLoading;

  /// This day's note field. Owned by the screen's State, because this card is
  /// rebuilt on every setState and a controller made here would lose the text.
  final TextEditingController? noteController;

  /// What the server holds for this day's note.
  ///
  /// Passed in rather than read back off the controller, because the card has
  /// to tell a note the farmer has just typed from one that arrived with the
  /// day — that difference is the whole of whether Save has anything to do.
  final String savedNote;

  /// Whether the note may be typed into. False leaves it visible but
  /// read-only — a view-only member, or a crop that has been harvested.
  ///
  /// There is no separate save for it: the day's own Save writes the note
  /// along with the meals.
  final bool canEditNote;

  const DailyFeedCard({
    super.key,
    required this.record,
    required this.rows,
    required this.onTapHeader,
    required this.onSave,
    required this.onRemoveRow,
    required this.isLoading,
    this.noteController,
    this.savedNote = '',
    this.canEditNote = false,
    this.canRecord = true,
    this.onAddRow,
    this.onDeleteRow,
  });

  /// Feed recorded on this day, summed across its meals.
  String _totalQuantity(List<MealEntry> entries) {
    final total = entries.fold<double>(
      0,
      (sum, e) => sum + (double.tryParse(e.quantity) ?? 0),
    );

    // Whole numbers read better without a trailing .00.
    return total % 1 == 0 ? total.toStringAsFixed(0) : total.toStringAsFixed(2);
  }

  @override
  Widget build(BuildContext context) {
    final recorded = record.entries.length;

    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16.0),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: .1),
            spreadRadius: 0,
            blurRadius: 22,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Column(
        children: [
          // Header
          InkWell(
            onTap: record.isExpandable ? onTapHeader : null,
            child: Padding(
              // A closed card is only this header, so it carries its own
              // bottom padding; an open one leaves it to the fields below.
              padding: EdgeInsets.fromLTRB(
                16,
                record.isExpanded ? 16 : 20,
                16,
                record.isExpanded ? 0 : 20,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  // Flexible: the date, the day's total and the chevron
                  // together are wider than the card at a larger system font
                  // size, and the header overflowed rather than trimming.
                  Flexible(
                    child: Text(
                      formatDate(record.date),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.roboto(
                        fontSize: 20,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),

                  // Centred in the gap between the date and the chevron, so a
                  // collapsed card still says what happened that day.
                  Expanded(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            "${_totalQuantity(record.entries)} kg",
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.roboto(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: AppColors.primary,
                            ),
                          ),
                          Text(
                            recorded == 1 ? "1 meal" : "$recorded meals",
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.roboto(
                              fontSize: 11,
                              color: Colors.grey.shade600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  // The note marker.
                  //
                  // Sits beside the day's totals so a COLLAPSED card still says
                  // a note is there — without it the only way to find out was to
                  // open every day in turn.
                  if (record.hasNote) ...[
                    const SizedBox(width: 6),
                    Tooltip(
                      message: record.note!.trim(),
                      child: Container(
                        width: 22,
                        height: 22,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: Colors.amber.shade100,
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.amber.shade600),
                        ),
                        child: Text(
                          'N',
                          style: GoogleFonts.roboto(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: Colors.amber.shade900,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                  ],

                  if (record.isExpandable)
                    Icon(
                      record.isExpanded
                          ? Icons.keyboard_arrow_up
                          : Icons.keyboard_arrow_down,
                      color: Colors.black,
                    ),
                ],
              ),
            ),
          ),

          if (record.isExpanded)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: canRecord ? _editable() : _readOnly(),
            ),
        ],
      ),
    );
  }

  /// Whether this day has anything worth writing.
  ///
  /// Either a meal line that has been typed into or changed, or a note that
  /// differs from the server's. Deliberately the same test [_saveDay] applies
  /// on the other side, so the button being lit and the save doing something
  /// cannot disagree.
  bool get _hasUnsavedChanges {
    if (rows.any((row) => row.isDirty)) return true;

    final note = noteController?.text.trim();

    return note != null && note != savedNote.trim();
  }

  Widget _editable() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Column headings, once — the lines below are two bare fields.
        Row(
          children: [
            SizedBox(width: 78, child: _heading('Meal no.')),
            const SizedBox(width: 8),
            Expanded(child: _heading('Quantity')),
            const SizedBox(width: 34),
          ],
        ),
        const SizedBox(height: 6),

        for (int i = 0; i < rows.length; i++) ...[
          _mealRow(i),
          if (i < rows.length - 1) const SizedBox(height: 10),
        ],

        const SizedBox(height: 14),
        _noteRow(),
        const SizedBox(height: 10),

        // One row: Add meal on the left, Save on the right. Stacked, they cost
        // a whole line of height per card on a screen that is already a long
        // list of cards.
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // Holds the left edge when there is no Add meal, so Save stays
            // right rather than sliding over to fill the row.
            if (onAddRow == null)
              const SizedBox.shrink()
            else
              TextButton.icon(
                onPressed: isLoading ? null : onAddRow,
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
            // Pale and inert until this day has something worth writing, so a
            // card showing feed already recorded does not sit there inviting
            // the farmer to re-save what is already saved.
            SaveStateBuilder(
              inputs: [
                for (final row in rows) ...row.listenables,
                if (noteController != null) noteController!,
              ],
              builder: (_) => FarmSaveButton(
                onPressed: onSave,
                enabled: _hasUnsavedChanges,
                isLoading: isLoading,
                borderRadius: 30,
                padding: const EdgeInsets.symmetric(
                  horizontal: 24,
                  vertical: 0,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// View-only: what was fed, with nothing to type into.
  Widget _readOnly() {
    // A day with no feed can still carry a note — on a finished crop that is
    // often the only thing on it — so the note is shown before this returns.
    if (record.entries.isEmpty) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Nothing recorded on this day.',
            style: GoogleFonts.roboto(fontSize: 13, color: Colors.black45),
          ),
          if (record.hasNote) ...[const SizedBox(height: 12), _noteRow()],
        ],
      );
    }

    final sorted = [...record.entries]
      ..sort(
        (a, b) =>
            (int.tryParse(a.meal) ?? 0).compareTo(int.tryParse(b.meal) ?? 0),
      );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final e in sorted)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Row(
              children: [
                SizedBox(
                  width: 78,
                  child: Text(
                    'Meal ${e.meal}',
                    style: GoogleFonts.roboto(
                      fontSize: 14,
                      color: Colors.black54,
                    ),
                  ),
                ),
                Expanded(
                  child: Text(
                    '${e.quantity} kg',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.roboto(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: Colors.black87,
                    ),
                  ),
                ),
              ],
            ),
          ),

        if (record.hasNote) ...[const SizedBox(height: 12), _noteRow()],
      ],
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

  /// One free-text note for the day, under the meals.
  ///
  /// Written by the day's own Save, NOT a button of its own. It had a separate
  /// "Save note" at first, shown only while the text differed from the stored
  /// note — but nothing rebuilt this card as the farmer typed, so the button
  /// never appeared. The blue Save beside it wrote only the meals, and because
  /// the field keeps what was typed, the note looked saved right up until the
  /// app was restarted and it was gone.
  Widget _noteRow() {
    if (noteController == null) return const SizedBox.shrink();

    final readOnly = !canEditNote;

    return FarmNoteField(
      controller: noteController!,
      readOnly: readOnly,
      hintText: readOnly
          ? 'No notes for this day'
          : 'Water change, aerator down, medicine given…',
    );
  }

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
              child: Icon(Icons.delete_outline, size: 22, color: Colors.red),
            ),
          ),
        ]
        // A line added here gets a ✕, which only takes the line away —
        // nothing is being deleted, because nothing has been saved. The first
        // line stays: a card with no lines has nothing to record into.
        else if (!row.isSaved && index > 0) ...[
          const SizedBox(width: 4),
          InkWell(
            onTap: () => onRemoveRow(index),
            customBorder: const CircleBorder(),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Icon(Icons.close, size: 22, color: Colors.grey.shade600),
            ),
          ),
        ] else
          const SizedBox(width: 34),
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
      hintStyle: GoogleFonts.roboto(
        color: const Color(0xff908A8A),
        fontSize: 13,
      ),
      suffixText: suffix,
      suffixStyle: GoogleFonts.roboto(fontSize: 13, color: Colors.black54),
      filled: true,
      // A saved line reads as settled; a new one as still to do.
      fillColor: recorded
          ? AppColors.primary.withValues(alpha: 0.05)
          : Colors.grey.shade200,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      border: OutlineInputBorder(
        borderSide: BorderSide.none,
        borderRadius: BorderRadius.circular(8),
      ),
      enabledBorder: OutlineInputBorder(
        borderSide: BorderSide(
          color: recorded
              ? AppColors.primary.withValues(alpha: 0.4)
              : Colors.transparent,
        ),
        borderRadius: BorderRadius.circular(8),
      ),
      focusedBorder: OutlineInputBorder(
        borderSide: const BorderSide(color: AppColors.primary),
        borderRadius: BorderRadius.circular(8),
      ),
    );
  }
}

/// The day on a card header, as the farmer reads dates everywhere else.
///
/// Delegates rather than formatting its own: this used to produce dd/MM/yyyy
/// with slashes while every other screen used dashes.
String formatDate(String? date) => displayDateFrom(date);

/// The two things left to do with a finished tank.
/// What the farmer asked for: read it now, file it, or send it on.
enum _ReportAction { open, download, share }
