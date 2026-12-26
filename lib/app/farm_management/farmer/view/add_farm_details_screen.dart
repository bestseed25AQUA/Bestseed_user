import 'dart:io';
import 'package:carousel_slider/carousel_slider.dart';
import 'package:flutter/material.dart';
import 'package:seedsuser/app/common/custom_appbar.dart';
import 'package:get/get.dart';
import 'package:seedsuser/app/common/safe_back.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:image_picker/image_picker.dart';
import 'package:seedsuser/app/common/app_color.dart';
import 'package:seedsuser/app/common/custom_button.dart';
import 'package:seedsuser/app/common/custom_network_image.dart';
import 'package:seedsuser/app/common/custom_toast.dart';
import 'package:seedsuser/app/farm_management/farmer/controller/farm_controller.dart';
import 'package:seedsuser/app/farm_management/farmer/controller/tank_controller.dart';
import 'package:seedsuser/app/farm_management/farmer/widget/delete_tank_dialog.dart';
import 'package:seedsuser/app/farm_management/farmer/model/farm_list_model.dart';
import 'package:seedsuser/app/farm_management/farmer/model/tank_list_model.dart';
import 'package:seedsuser/app/farm_management/farmer/view/farm_management_screen.dart';
import 'package:seedsuser/app/farm_management/farmer/widget/request_sent_dialog.dart';
import 'package:seedsuser/app/farm_management/farmer/util/date_format.dart';
import 'package:seedsuser/app/subscription/controller/subscription_controller.dart';
import 'package:seedsuser/app/subscription/view/subscription_plans_sheet.dart';
import 'package:seedsuser/app/utils/network_utils.dart';

class AddFarmerDetailsFormScreen extends StatefulWidget {
  const AddFarmerDetailsFormScreen({super.key, this.farmData});
  final FarmData? farmData;

  @override
  State<AddFarmerDetailsFormScreen> createState() =>
      _AddFarmerDetailsFormScreenState();
}

class _AddFarmerDetailsFormScreenState
    extends State<AddFarmerDetailsFormScreen> {
  final FarmListController controller = farmListController;

  final TextEditingController farmName = TextEditingController();
  final TextEditingController stockingDate = TextEditingController();
  final TextEditingController store = TextEditingController();
  final TextEditingController lowFeedLimit = TextEditingController();

  /// Farm-level prior feed. Edit only — create asks per tank instead.
  final TextEditingController feedUsedBefore = TextEditingController();

  final _formKey = GlobalKey<FormState>();

  final ImagePicker _picker = ImagePicker();

  List<Map<String, String>> images = [];
  int? selectedTanks;

  final List<int> tankOptions = List.generate(50, (i) => i + 1);

  // ── Sections ───────────────────────────────────────────────────────────
  //
  // A small farm is one flat list of ponds. A bigger one is laid out in
  // blocks, and the farmer says "Section B, tank 3" — not "tank 11". When
  // [_sectionsCount] is null this screen behaves exactly as it always has;
  // nothing below runs.
  //
  // The tank controllers stay ONE flat list either way. Every per-tank
  // helper on this screen — the date, the day count, the prior-feed box —
  // is written against a flat index, and splitting the lists per section
  // would mean rewriting all of them for a change that is only about how
  // the rows are grouped on screen.

  /// null = single section (the default). 2, 3 or 4 when split.
  int? _sectionsCount;

  /// How many tanks each section holds, in order: `[5, 3]` is A=5, B=3.
  /// Null entries are sections the farmer has not filled in yet.
  final List<int?> _sectionTankCounts = [];

  /// Section letters this farm uses — `['A','B']` for two.
  List<String> get _sectionLetters => _sectionsCount == null
      ? const []
      : List.generate(_sectionsCount!, (i) => String.fromCharCode(65 + i));

  /// Tanks across every section, which is what the farm's own count is.
  int get _sectionedTankTotal =>
      _sectionTankCounts.fold(0, (sum, n) => sum + (n ?? 0));

  /// Flat index of the FIRST tank of section [sectionIndex].
  ///
  /// The controllers are one list, so section B's first tank is not index 0
  /// but index "everything in A". This is the only place that arithmetic
  /// lives.
  int _sectionOffset(int sectionIndex) {
    var offset = 0;
    for (var i = 0; i < sectionIndex && i < _sectionTankCounts.length; i++) {
      offset += _sectionTankCounts[i] ?? 0;
    }
    return offset;
  }

  /// Which section letter flat tank [index] belongs to, or null when the
  /// farm has no sections. Used when building the payload.
  String? _sectionForFlatIndex(int index) {
    if (_sectionsCount == null) return null;

    var start = 0;
    for (var i = 0; i < _sectionTankCounts.length; i++) {
      final end = start + (_sectionTankCounts[i] ?? 0);
      if (index >= start && index < end) return _sectionLetters[i];
      start = end;
    }
    return null;
  }

  // ── Per-tank stocking dates and prior feed ─────────────────────────────
  //
  // Tanks are stocked as ponds are prepared, not all on one day, so each
  // carries its own date. A tank stocked in the PAST also has feed history the
  // app knows nothing about, so that tank — and only that tank — asks for the
  // total already used.
  //
  // Two parallel lists rather than a list of objects: the text controllers
  // have to outlive rebuilds, and resizing them together is the whole job.

  /// Which section each ADDED row belongs to, parallel to [_tankDates].
  ///
  /// Only used when editing a sectioned farm — on create the section comes
  /// from where the row sits in the flat list, via [_sectionForFlatIndex],
  /// because the per-section counts decide that outright. Here the farmer
  /// taps + on one card at a time, so each row has to remember its own.
  /// Null throughout on an ordinary farm.
  final List<String?> _newTankSections = [];

  /// `yyyy-MM-dd` per tank. Empty until the farmer picks one.
  ///
  /// On CREATE these are the farm's tanks. On EDIT they are only the tanks
  /// being ADDED — the ones already on the farm are listed above, read-only.
  final List<TextEditingController> _tankDates = [];

  /// Feed already used, per tank. Only read when that tank's date is past.
  final List<TextEditingController> _tankFeedUsed = [];

  /// Tanks the farm already has, loaded when editing.
  ///
  /// Editable, both the date and the prior-feed figure. Changing either makes
  /// the server rewrite that tank's GENERATED history from the new values;
  /// feed the farmer recorded by hand is untouched, because only generated
  /// rows carry the backfill mark.
  List<TankModel> _existingTanks = [];
  bool _loadingTanks = false;

  /// Editable date and prior-feed per EXISTING tank, keyed by tank id.
  ///
  /// Keyed by id rather than position so a reload cannot shuffle one tank's
  /// typed figure onto another.
  final Map<int, TextEditingController> _existingDates = {};

  /// Shared, not a fresh instance: the farm screen behind this one reads the
  /// same tank list, and a second controller would leave it stale after a
  /// delete.
  final TankController _tankController = Get.isRegistered<TankController>()
      ? Get.find<TankController>()
      : Get.put(TankController());
  final Map<int, TextEditingController> _existingFeedUsed = {};

  TextEditingController _existingDateController(TankModel tank) =>
      _existingDates.putIfAbsent(tank.id ?? 0, () {
        final existing = parseDisplayDate(tank.effectiveStockingDate);
        return TextEditingController(
          text: existing == null ? '' : displayDate(existing),
        );
      });

  TextEditingController _existingFeedController(TankModel tank) =>
      _existingFeedUsed.putIfAbsent(tank.id ?? 0, () {
        final used = tank.feedUsedBefore;
        return TextEditingController(
          text: used > 0
              ? (used % 1 == 0
                    ? used.toStringAsFixed(0)
                    : used.toStringAsFixed(2))
              : '',
        );
      });

  /// True when this existing tank's date is in the past — the only case where
  /// a prior-feed figure means anything.
  bool _existingIsPast(TankModel tank) {
    final picked = parseDisplayDate(_existingDateController(tank).text);
    if (picked == null) return false;

    final now = DateTime.now();
    return DateTime(
      picked.year,
      picked.month,
      picked.day,
    ).isBefore(DateTime(now.year, now.month, now.day));
  }

  /// Pick a new stocking date for a tank the farm already has.
  /// Same field, same rule as [_pickTankDate] — today is the latest allowed.
  Future<void> _pickExistingDate(TankModel tank) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final current = parseDisplayDate(_existingDateController(tank).text);

    // A tank stocked before this rule existed may still hold a future date.
    // showDatePicker asserts when initialDate falls outside the range, so open
    // on today rather than crashing on that older row.
    final initial = (current == null || current.isAfter(today))
        ? today
        : current;

    final firstDate = _earliestStockingDate(today);

    final picked = await showDatePicker(
      context: context,
      firstDate: firstDate,
      lastDate: today,
      initialDate: initial.isBefore(firstDate) ? firstDate : initial,
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.light(
            primary: AppColors.primary,
            onPrimary: Colors.white,
            surface: Colors.white,
            onSurface: Colors.black,
          ),
        ),
        child: child!,
      ),
    );

    if (picked == null) return;

    _existingDateController(tank).text = displayDate(picked);

    // Moved to today or later: there is no past left to account for, so the
    // figure goes with it rather than being sent for a date it cannot apply to.
    if (!_existingIsPast(tank)) _existingFeedController(tank).clear();

    setState(() {});
  }

  /// Where the numbering for a newly added tank starts.
  int get _existingTankCount => _existingTanks.length;

  // ── Sections while editing ─────────────────────────────────────────────
  //
  // The farm is already split; the form's job is to show each section with
  // the tanks it holds and let the farmer add to one of them. The layout
  // itself is not changed here — splitting an existing farm is an admin job,
  // and the count can only ever go up.

  /// The letters this farm uses, taking the farm's own count and whatever the
  /// tanks actually carry, whichever reaches further.
  ///
  /// Both, rather than the count alone: a farm whose count says 2 but whose
  /// tanks sit in A, B and C would otherwise hide every tank in C.
  List<String> get _editSectionLetters {
    final letters = <String>{..._sectionLetters};

    for (final tank in _existingTanks) {
      final section = (tank.section ?? '').trim();
      if (section.isNotEmpty) letters.add(section.toUpperCase());
    }

    final sorted = letters.toList()..sort();
    return sorted;
  }

  /// The farm's current tanks in section [letter], in the order the API sent
  /// them — which is already section, then id.
  List<TankModel> _existingTanksIn(String letter) => _existingTanks
      .where((t) => (t.section ?? '').trim().toUpperCase() == letter)
      .toList();

  /// Tanks the farm already has that belong to no section at all.
  ///
  /// Should be empty on a sectioned farm — converting one moves every tank
  /// into Section A — but they are shown rather than dropped, because a tank
  /// the form hides is a tank the farmer cannot correct.
  List<TankModel> get _existingTanksWithoutSection =>
      _existingTanks.where((t) => (t.section ?? '').trim().isEmpty).toList();

  /// How many rows are being added to section [letter].
  int _newRowCountIn(String letter) =>
      _newTankSections.where((s) => s == letter).length;

  /// Flat index where section [letter]'s added rows begin.
  ///
  /// Added rows are kept grouped in section order, so each card still renders
  /// a contiguous window into the one flat list of controllers.
  int _newRowOffsetIn(String letter) {
    var offset = 0;
    for (final other in _editSectionLetters) {
      if (other == letter) break;
      offset += _newRowCountIn(other);
    }
    return offset;
  }

  /// The section an added row belongs to, or null on an ordinary farm.
  String? _sectionOfNewRow(int i) =>
      i < _newTankSections.length ? _newTankSections[i] : null;

  /// What to call row [i] in a message to the farmer.
  ///
  /// 'Section B Tank 2' rather than 'Tank 12' on a sectioned farm — the
  /// number a flat count gives is one the farmer will never see on screen.
  String _addedTankLabel(int i) {
    final isEdit = widget.farmData != null;

    if (_sectionsCount == null) {
      final startNumber = isEdit ? _existingTankCount : 0;
      return 'Tank ${startNumber + i + 1}';
    }

    if (isEdit) {
      final letter = _sectionOfNewRow(i);
      if (letter == null) return 'Tank ${_existingTankCount + i + 1}';

      final within =
          i - _newRowOffsetIn(letter) + _existingTanksIn(letter).length + 1;
      return 'Tank-$letter$within';
    }

    final letter = _sectionForFlatIndex(i);
    if (letter == null) return 'Tank ${i + 1}';

    final within = i - _sectionOffset(_sectionLetters.indexOf(letter)) + 1;
    return 'Tank-$letter$within';
  }

  /// Load the farm's current tanks so the edit form can show them and number
  /// anything new from the end.
  /// [silent] keeps the cards on screen while the list is refetched.
  ///
  /// The spinner replaces every section card, so the page collapses to one
  /// line and the scroll position is clamped to the top — adding a section
  /// threw the farmer back to "Upload Farm Images" every time. Nothing is
  /// being waited for here: the farm already has the new section.
  Future<void> _loadExistingTanks(int farmId, {bool silent = false}) async {
    if (!silent) setState(() => _loadingTanks = true);

    await controller.fetchFarmTanks(farmId);

    if (!mounted) return;
    setState(() {
      _existingTanks = controller.farmTanks;
      _loadingTanks = false;

      // The server's own figure, fetched with the tanks a moment ago, beats
      // the FarmData this screen was handed — that one is a copy of the farm
      // list as it stood when the list was last fetched, and adding a section
      // leaves it behind.
      final fromServer = controller.farmSectionsCount ?? 0;
      if (fromServer >= 2) {
        _sectionsCount = fromServer;
      } else if (fromServer == 1 || fromServer == 0) {
        // Belt and braces: a tank carrying a section is proof the farm has
        // them, whatever the farm row says.
        final highest = _existingTanks
            .map((t) => (t.section ?? '').trim().toUpperCase())
            .where((v) => v.length == 1)
            .map((v) => v.codeUnitAt(0) - 64)
            .fold<int>(0, (a, b) => b > a ? b : a);

        _sectionsCount = highest >= 1 ? highest : null;
      }
    });
  }

  /// Append one blank tank row, to [section] when the farm has them.
  ///
  /// Inserted at the end of that section's own run rather than at the end of
  /// the list, so the rows stay grouped by section and each card can keep
  /// rendering one contiguous window.
  void _addTankRow({String? section}) {
    setState(() {
      if (section == null) {
        _tankDates.add(TextEditingController());
        _tankFeedUsed.add(TextEditingController());
        _newTankSections.add(null);
        return;
      }

      final at = _newRowOffsetIn(section) + _newRowCountIn(section);
      _tankDates.insert(at, TextEditingController());
      _tankFeedUsed.insert(at, TextEditingController());
      _newTankSections.insert(at, section);
    });
  }

  /// Drop one added row — only ever a row added in this session, never a
  /// tank the farm already has.
  void _removeTankRow(int i) {
    setState(() {
      _tankDates.removeAt(i).dispose();
      _tankFeedUsed.removeAt(i).dispose();
      if (i < _newTankSections.length) _newTankSections.removeAt(i);
    });
  }

  /// Grow or shrink the per-tank rows to match the chosen tank count.
  ///
  /// Existing rows keep what has been typed into them, so changing 2 tanks to
  /// 3 does not clear the two dates already chosen.
  void _syncTankRows(int count) {
    while (_tankDates.length < count) {
      _tankDates.add(TextEditingController());
      _tankFeedUsed.add(TextEditingController());
    }

    while (_tankDates.length > count) {
      _tankDates.removeLast().dispose();
      _tankFeedUsed.removeLast().dispose();
    }
  }

  /// The date chosen for tank [i], or null when it has not been set.
  DateTime? _tankDate(int i) {
    if (i >= _tankDates.length) return null;
    return parseDisplayDate(_tankDates[i].text);
  }

  /// True when tank [i] was stocked before today, which is what makes its
  /// "already used" figure meaningful. A tank stocked today or later has no
  /// past to account for.
  bool _tankIsPast(int i) {
    final picked = _tankDate(i);
    if (picked == null) return false;

    final now = DateTime.now();
    return DateTime(
      picked.year,
      picked.month,
      picked.day,
    ).isBefore(DateTime(now.year, now.month, now.day));
  }

  /// A tank's prior-feed figure for the API, or '0' when left blank.
  ///
  /// Blank means "nothing logged yet", which the server treats the same as
  /// zero: it writes no backfill history, leaving the farmer free to record
  /// feed per day on the tank screen afterwards.
  String _feedOrZero(TextEditingController c) {
    final text = c.text.trim();
    return text.isEmpty ? '0' : text;
  }

  /// Label for the "already used" box, naming the span it will be spread over.
  ///
  /// "Feed used" alone left the farmer guessing whether the figure meant one
  /// day, this week, or the whole crop. It is divided across every day from
  /// stocking to today, so the label says exactly that.
  String _feedUsedLabel(int days) =>
      days > 0 ? 'Feed used past $days days' : 'Feed used';

  /// Days from tank [i]'s stocking date to today, inclusive. 0 when not past.
  int _tankDays(int i) {
    final picked = _tankDate(i);
    if (picked == null || !_tankIsPast(i)) return 0;

    final now = DateTime.now();
    // Up to YESTERDAY, not including today: this figure is feed the farmer has
    // already used, and today's meals have not happened yet. Matches the span
    // the server spreads it over — see FeedBackfillService::applyForTank.
    return DateTime(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime(picked.year, picked.month, picked.day)).inDays;
  }

  /// Pick a stocking date for tank [i].
  ///
  /// Today is the latest selectable date — anything later is greyed out.
  /// A stocking date is a record of when the tank WAS stocked, so a date that
  /// has not arrived cannot be one, and it left the tank on Day 0 with no
  /// history until it came round.
  /// The earliest day a tank here may be recorded as stocked.
  ///
  /// From the subscription status the screen already loads. Null — meaning no
  /// limit — when a free slot is next in line, because a farmer entering their
  /// first farms is usually catching the app up on ponds stocked weeks ago.
  /// On a paid slot it is the day that package starts, so the picker cannot
  /// offer a date the server will then refuse.
  DateTime _earliestStockingDate(DateTime today) {
    final raw = subscriptionController.status.value.earliestStockingDate;

    if (raw == null) return DateTime(2000);

    final floor = DateTime.tryParse(raw);

    if (floor == null) return DateTime(2000);

    // A floor later than today would leave the picker with no selectable day
    // at all and throw. Cover starting in the future is the only way that
    // happens, and today is the only sensible answer.
    return floor.isAfter(today) ? today : floor;
  }

  Future<void> _pickTankDate(int i) async {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final firstDate = _earliestStockingDate(today);

    final existing = _tankDate(i);

    final picked = await showDatePicker(
      context: context,
      firstDate: firstDate,
      lastDate: today,
      initialDate:
          (existing == null ||
              existing.isAfter(today) ||
              existing.isBefore(firstDate))
          ? today
          : existing,
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.light(
            primary: AppColors.primary,
            onPrimary: Colors.white,
            surface: Colors.white,
            onSurface: Colors.black,
          ),
        ),
        child: child!,
      ),
    );

    if (picked == null) return;

    _tankDates[i].text = displayDate(picked);

    // A past date reveals that tank's "already used" box; today's hides it,
    // and anything typed into it is dropped so a stale figure cannot be sent.
    if (!_tankIsPast(i)) _tankFeedUsed[i].clear();

    setState(() {});
  }

  Future<void> pickImages() async {
    // Downscale and re-encode at pick time. A straight camera-roll photo is
    // ~4 MB, which silently exceeded the server's upload_max_filesize: PHP
    // discarded the file, hasFile() came back false, and the farm was created
    // with NO image while the API still reported success. These limits keep a
    // photo well under any sane server cap and cut upload time on mobile data.
    final List<XFile>? files = await _picker.pickMultiImage(
      maxWidth: 1920,
      maxHeight: 1920,
      imageQuality: 80,
    );
    if (files != null && files.isNotEmpty) {
      // Capped to match the server's `farm_image|max:20`. Without this the
      // picker let a farmer select thirty photos, upload them all, and get back
      // a bare validation error after the wait.
      const maxImages = 20;
      final room = maxImages - images.length;

      if (room <= 0) {
        CustomToast.show(message: 'You can add up to $maxImages photos');
        return;
      }

      if (files.length > room) {
        CustomToast.show(message: 'Only the first $room photos were added');
      }

      setState(() {
        for (var value in files.take(room)) {
          images.add({'local': value.path});
        }
      });
    }
  }

  Future<void> pickDate() async {
    DateTime? pick = await showDatePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(2050),
      initialDate: DateTime.now(),
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: ColorScheme.light(
              primary: AppColors.primary,
              onPrimary: Colors.white,
              surface: Colors.white,
              onSurface: Colors.black,
            ),
          ),
          child: child!,
        );
      },
    );
    if (pick != null) {
      stockingDate.text = displayDate(pick);
      // Refresh: a past date reveals the "feed already used" field below Store.
      setState(() {});
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.farmData != null) {
      farmName.text = widget.farmData!.farmName ?? "";
      final farmDate = parseDisplayDate(widget.farmData!.stockingDate);
      stockingDate.text = farmDate == null ? "" : displayDate(farmDate);
      // Stock in the shed NOW, not the figure typed when the farm was set up.
      // `store` itself is the total ever put in, so it stays at 10,000 while
      // the farm is down to 9,900 — see the same prefill on the feed sheet.
      store.text =
          widget.farmData!.remainingStore?.toString() ??
          widget.farmData!.store ??
          "";
      lowFeedLimit.text = widget.farmData!.lowFeedLimit ?? "";
      selectedTanks = widget.farmData!.noOfTanks;

      // A farm already split into sections is edited section by section.
      // 1 means a single block, which is the ordinary form.
      final sections = widget.farmData!.sectionsCount ?? 0;
      if (sections >= 2) _sectionsCount = sections;

      final entered =
          widget.farmData!.feedUsedBefore ??
          widget.farmData!.totalFeedUsed ??
          0;
      if (entered > 0) {
        feedUsedBefore.text = entered.toString();
      }
      if (widget.farmData!.images?.imagesList != null) {
        for (var value in widget.farmData!.images!.imagesList!) {
          images.add({'network': value});
        }
      }

      // The farm's current tanks, so the form can list them and number
      // anything added from the end. FarmData carries only a count.
      final farmId = widget.farmData!.id;
      if (farmId != null) _loadExistingTanks(farmId);
    }
  }

  @override
  void dispose() {
    // The form's controllers were never disposed. Harmless while there were
    // five of them; a farm with twenty tanks now creates forty more.
    farmName.dispose();
    stockingDate.dispose();
    store.dispose();
    lowFeedLimit.dispose();
    feedUsedBefore.dispose();

    for (final c in _tankDates) {
      c.dispose();
    }
    for (final c in _tankFeedUsed) {
      c.dispose();
    }
    for (final c in _existingDates.values) {
      c.dispose();
    }
    for (final c in _existingFeedUsed.values) {
      c.dispose();
    }

    super.dispose();
  }

  int currentIndex = 0;

  @override
  Widget build(BuildContext context) {
    bool isEdit = widget.farmData != null;
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: CustomAppBar(
        leading: IconButton(
          icon: const Icon(Icons.arrow_back, color: Colors.black),
          onPressed: () => safeBack(),
        ),
        title: Text(
          "Fill form",
          style: GoogleFonts.roboto(
            color: Colors.white,
            fontWeight: FontWeight.w600,
            fontSize: 18,
          ),
        ),
        backgroundColor: AppColors.primary,
        elevation: 0,
      ),
      body: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: SingleChildScrollView(
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Upload Farm Images
                Text(
                  "Upload Farm Images",
                  style: GoogleFonts.roboto(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: Colors.black87,
                  ),
                ),
                const SizedBox(height: 10),
                _buildImageUploadArea(),
                const SizedBox(height: 24),

                // Farm Name
                _buildLabel("Farm Name"),
                const SizedBox(height: 8),
                _buildTextField(controller: farmName, hint: "Enter Farm Name"),
                const SizedBox(height: 20),

                // Layout: one list of tanks, or blocks of them.
                //
                // Offered on create only. Splitting a farm that already has
                // tanks is allowed too, but it belongs on the edit form next
                // to the tanks it moves, not here above the farm name.
                if (!isEdit) ...[
                  _buildLabel("Farm Layout"),
                  const SizedBox(height: 8),
                  _buildSectionModeDropdown(),
                  const SizedBox(height: 20),
                ],

                // Sectioned: each section gets its own card, with its own
                // tank count and its own tanks inside it. On create the count
                // is a dropdown that builds the tanks; on edit it is what the
                // section holds now, with a + to add to that section alone.
                if (_sectionsCount != null) ...[
                  if (isEdit)
                    ..._buildEditSectionCards()
                  else
                    ..._buildSectionCards(),
                ] else ...[
                  _buildLabel("No. of Tanks"),
                  const SizedBox(height: 8),

                  if (isEdit)
                    _buildTankCountWithAdd()
                  else
                    _buildTanksDropdown(),
                  const SizedBox(height: 16),

                  if (isEdit) ..._buildExistingTanks(),
                  ..._buildTankRows(
                    startNumber: isEdit ? _existingTankCount : 0,
                  ),
                ],

                if (isEdit) const SizedBox(height: 4),

                // Wrap, not Row: the hint either sits beside the label or
                // moves WHOLE to the next line, starting at the left margin.
                // An Expanded Text would instead break the sentence in two,
                // leaving "to get an" beside the label and "alert" below it,
                // indented to the middle of the screen.
                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 2,
                  children: [
                    _buildLabel("Store"),
                    _buildHelperText(
                      "Enter feed in your store (e.g., 3,000 kg)",
                    ),
                  ],
                ),
                const SizedBox(height: 8),

                _buildTextField(
                  controller: store,
                  hint: "e.g., 3,000 kg",
                  keyboardType: TextInputType.number,
                  isRequired: false,
                ),
                const SizedBox(height: 20),

                Wrap(
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 6,
                  runSpacing: 2,
                  children: [
                    // Label and its info icon travel together — the icon
                    // explains the label, so it never ends up on the line
                    // below on its own.
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildLabel("Low feed Limit"),
                        const SizedBox(width: 6),
                        Tooltip(
                          message:
                              "Once the feed limit is reached, all farm\npartners and managers will get a notification",
                          triggerMode: TooltipTriggerMode.tap,
                          preferBelow: false,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black87,
                            borderRadius: BorderRadius.circular(8),
                          ),
                          textStyle: GoogleFonts.roboto(
                            color: Colors.white,
                            fontSize: 12,
                          ),
                          child: Icon(
                            Icons.info_outline,
                            size: 18,
                            color: Colors.grey.shade500,
                          ),
                        ),
                      ],
                    ),
                    _buildHelperText(
                      "Set a low stock limit (e.g., 500) to get an alert.",
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                _buildTextField(
                  controller: lowFeedLimit,
                  hint: "e.g., 500 kg",
                  keyboardType: TextInputType.number,
                  isRequired: false,
                ),
                const SizedBox(height: 36),

                Obx(() {
                  return CustomButton(
                    text: isEdit ? "Update" : "Save",
                    isLoading: controller.isOverlay.value,
                    borderRadius: 12,
                    onPressed: () async {
                      FocusScope.of(context).unfocus();

                      if (!_formKey.currentState!.validate()) return;

                      if (!isEdit && _sectionsCount != null) {
                        // Every section needs a count before the farm can be
                        // saved — a section with none would be created empty
                        // and the farmer would have to come back and edit the
                        // farm to put tanks in it.
                        final missing = _sectionTankCounts.indexWhere(
                          (n) => n == null || n <= 0,
                        );

                        if (missing != -1) {
                          CustomToast.show(
                            message:
                                "Please select number of tanks for "
                                "Section ${_sectionLetters[missing]}",
                          );
                          return;
                        }
                      } else if (!isEdit && selectedTanks == null) {
                        CustomToast.show(
                          message: "Please select number of tanks",
                        );
                        return;
                      }

                      final rowCount = isEdit
                          ? _tankDates.length
                          : (selectedTanks ?? 0);

                      for (int i = 0; i < rowCount; i++) {
                        final label = _addedTankLabel(i);

                        // A tank with no stocking date is allowed through.
                        // The date is asked for when the tank is opened or
                        // fed, which is the first moment it means anything.
                        //
                        // Nothing below applies to such a tank either: with
                        // no date there is no "past" to account for and so no
                        // prior-feed figure to check.
                        if (_tankDate(i) == null) continue;

                        if (!_tankIsPast(i)) continue;

                        final used = _tankFeedUsed[i].text.trim();
                        if (used.isEmpty) continue;

                        final parsed = double.tryParse(used);
                        if (parsed == null || parsed < 0) {
                          CustomToast.show(
                            message: "Feed used for $label must be a number",
                          );
                          return;
                        }
                      }

                      bool success = false;

                      if (isEdit) {
                        // `id!` threw here for a farm the API returned without
                        // one, losing everything the form had been filled with.
                        final farmId = widget.farmData?.id;
                        if (farmId == null) {
                          CustomToast.error('This farm is missing its id');
                          return;
                        }

                        // Tanks being ADDED. The server appends them after the
                        // existing ones.
                        final newTanksMeta = [
                          for (int i = 0; i < _tankDates.length; i++)
                            {
                              'stocking_date': isoDate(_tankDates[i].text),
                              'feed_used_before': _tankIsPast(i)
                                  ? _feedOrZero(_tankFeedUsed[i])
                                  : '0',
                              // Which section the farmer tapped + on. Absent
                              // on an ordinary farm, and the server treats a
                              // missing one as no section — so an unsectioned
                              // farm posts exactly what it always did, and a
                              // sectioned one has its new tank numbered
                              // inside its own section rather than after the
                              // farm's last tank.
                              if (_sectionOfNewRow(i) != null)
                                'section': _sectionOfNewRow(i)!,
                            },
                        ];

                        // Corrections to the tanks the farm already has. Sent
                        // for all of them; the server compares against what it
                        // holds and only rewrites the ones that changed.
                        final existingTanksMeta = [
                          for (final tank in _existingTanks)
                            if (tank.id != null)
                              {
                                'id': tank.id.toString(),
                                'stocking_date': isoDate(
                                  _existingDateController(tank).text,
                                ),
                                'feed_used_before': _existingIsPast(tank)
                                    ? _feedOrZero(_existingFeedController(tank))
                                    : '0',
                              },
                        ];

                        success = await controller.updateFarmData(
                          farmId: farmId,
                          farmName: farmName.text,
                          // ISO, not what the field holds: it shows
                          // dd-MM-yyyy, so posting it raw would hand the API
                          // "02-09-2026" for a column that reads yyyy-MM-dd.
                          stockingDate: isoDate(stockingDate.text),
                          store: store.text,
                          lowFeedLimit: lowFeedLimit.text,
                          // What the farm will have once the additions land.
                          tanks: (_existingTankCount + _tankDates.length)
                              .toString(),
                          newTanksMeta: newTanksMeta,
                          existingTanksMeta: existingTanksMeta,
                          imagePaths: images
                              .where((item) => item.containsKey('local'))
                              .map((item) => item['local'].toString())
                              .toList(),
                          // The stored photos that survived this edit. Anything
                          // the farmer deleted is simply absent, and the server
                          // keeps only what is listed here.
                          keptImages: images
                              .where((item) => item.containsKey('network'))
                              .map((item) => item['network'].toString())
                              .toList(),
                        );
                      } else {
                        // Per-tank dates and prior feed, as JSON. A multipart
                        // form cannot carry nested arrays cleanly, so the
                        // server decodes this one field — see tanksMetaFrom().
                        final tanksMeta = [
                          for (int i = 0; i < (selectedTanks ?? 0); i++)
                            {
                              'stocking_date': isoDate(_tankDates[i].text),
                              // Only for a tank stocked in the past; a tank
                              // stocked today has nothing to account for.
                              'feed_used_before': _tankIsPast(i)
                                  ? _feedOrZero(_tankFeedUsed[i])
                                  : '0',
                              // Null on an ordinary farm, and the server
                              // treats a missing one the same way — so an
                              // unsectioned farm posts exactly what it
                              // always did.
                              if (_sectionForFlatIndex(i) != null)
                                'section': _sectionForFlatIndex(i)!,
                            },
                        ];

                        success = await controller.uploadFarmData(
                          farmName: farmName.text,
                          // The earliest tank date, so the farm's own date
                          // stays meaningful for older screens. The server
                          // derives the same thing; this is belt and braces.
                          stockingDate: _earliestTankDate(),
                          store: store.text,
                          lowFeedLimit: lowFeedLimit.text,
                          tanks: selectedTanks.toString(),
                          tanksMeta: tanksMeta,
                          sectionsCount: _sectionsCount,
                          imagePaths: images
                              .where((item) => item.containsKey('local'))
                              .map((item) => item['local'].toString())
                              .toList(),
                        );
                      }
                      // Refused for want of a subscription, not a validation
                      // error. Offer the packages from THIS screen's context
                      // and leave the form as it is, so nothing typed is lost
                      // if they subscribe and come straight back.
                      if (!success &&
                          controller.takeSubscriptionRefusal() &&
                          context.mounted) {
                        await showSubscriptionPlansSheet(
                          context,
                          subscriptionController.status.value,
                        );
                        return;
                      }

                      if (success) {
                        // Only a newly submitted farm is a "request"; an edit
                        // just saves, so it skips the confirmation popup.
                        if (!isEdit && context.mounted) {
                          await showRequestSentDialog(context);
                        }

                        // Refresh BEFORE popping. Popping first left the
                        // previous screen rebuilding against a stale, empty
                        // list, so a farm that had just been created still
                        // showed the "no farms yet" screen.
                        await farmListController.fetchFarmList();
                        safeBack();
                      }
                    },
                  );
                }),
                const SizedBox(height: 20),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ─── Image Upload Area ───
  Widget _buildImageUploadArea() {
    if (images.isEmpty) {
      return GestureDetector(
        onTap: pickImages,
        child: Container(
          height: 160,
          width: double.infinity,
          decoration: BoxDecoration(
            color: Colors.grey.shade50,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.grey.shade300, width: 1.5),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.1),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.cloud_upload_outlined,
                  size: 32,
                  color: AppColors.primary,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                "Upload Images",
                style: GoogleFonts.roboto(
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  color: Colors.black87,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                "PNG, JPEG · Optional",
                style: GoogleFonts.roboto(
                  fontSize: 12,
                  color: Colors.grey.shade500,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Column(
      children: [
        Container(
          height: 180,
          width: double.infinity,
          decoration: BoxDecoration(
            color: Colors.grey.shade100,
            borderRadius: BorderRadius.circular(12),
          ),
          child: CarouselSlider.builder(
            itemCount: images.length + 1,
            options: CarouselOptions(
              height: 180,
              enlargeCenterPage: true,
              viewportFraction: 1,
              enableInfiniteScroll: false,
              onPageChanged: (index, reason) {
                setState(() {
                  currentIndex = index;
                });
              },
            ),
            itemBuilder: (context, index, realIndex) {
              if (index == images.length) {
                return GestureDetector(
                  onTap: pickImages,
                  child: Container(
                    width: double.infinity,
                    margin: const EdgeInsets.symmetric(horizontal: 4),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      color: Colors.grey.shade50,
                      border: Border.all(
                        color: Colors.grey.shade300,
                        width: 1.5,
                      ),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          Icons.add_photo_alternate_outlined,
                          size: 36,
                          color: AppColors.primary,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          "Add More",
                          style: GoogleFonts.roboto(
                            fontSize: 13,
                            color: AppColors.primary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }

              var map = images[index];
              bool isLocal = map.containsKey('local');
              bool isNetwork = map.containsKey('network');

              return Stack(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: isLocal
                        ? Image.file(
                            File(map['local'].toString()),
                            width: double.infinity,
                            height: 180,
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stackTrace) {
                              return const SizedBox(height: 180);
                            },
                          )
                        : isNetwork
                        ? CustomNetworkImage(
                            // Stored urls may still name an old deployment host.
                            imageUrl: resolveMediaUrl(map['network']),
                            width: double.infinity,
                            height: 180,
                            // Without a fit the image drew at its natural size
                            // and sat letterboxed inside the grey box, unlike
                            // the locally picked images beside it.
                            fit: BoxFit.cover,
                          )
                        : const SizedBox(),
                  ),
                  // Delete Button — on saved photos as well as newly picked
                  // ones. It used to be `if (isLocal)`, so once a farm was
                  // created its images could never be removed.
                  Positioned(
                    top: 8,
                    right: 8,
                    child: GestureDetector(
                      onTap: () {
                        setState(() {
                          images.removeAt(index);
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.all(4),
                        decoration: BoxDecoration(
                          color: Colors.red.shade400,
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.close,
                          size: 16,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                  // Image Counter
                  if (images.isNotEmpty)
                    Positioned(
                      bottom: 8,
                      right: 8,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: Colors.black54,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: Text(
                          "${currentIndex + 1}/${images.length}",
                          style: GoogleFonts.roboto(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    );
  }

  // ─── Label Widget ───
  /// The earliest date across the tanks — the day the farm started operating.
  ///
  /// Sent as the farm's own `stocking_date` so reports and the admin panel,
  /// which still read one date per farm, keep working.
  String _earliestTankDate() {
    // Converted to ISO before sorting, twice over: the field holds dd-MM-yyyy,
    // which sorts by DAY — "02-09-2026" would come out ahead of "16-08-2026" —
    // and the farm's date has to leave here in the form the server reads.
    final dates = [
      for (int i = 0; i < (selectedTanks ?? 0); i++)
        if (isoDate(_tankDates[i].text).isNotEmpty) isoDate(_tankDates[i].text),
    ]..sort();

    return dates.isEmpty ? '' : dates.first;
  }

  /// Remove an inactive tank, after asking.
  ///
  /// The delete is SOFT on the server — the rows stay and support can restore
  /// the tank — which is why the dialog says so. A farmer who thinks delete
  /// is final keeps tanks they do not want.
  Future<void> _deleteExistingTank(TankModel tank) async {
    final name = (tank.tankName ?? '').trim().isEmpty
        ? 'this tank'
        : tank.label;

    if (!await confirmDeleteTank(context, name)) return;
    if (!mounted) return;

    final ok = await _tankController.deleteTank(
      tankId: tank.id.toString(),
      farmId: widget.farmData!.id.toString(),
    );

    if (!ok || !mounted) return;

    // Drop it from the form's own copy, or the row stays on screen until the
    // screen is reopened — and its date controller would still be submitted
    // with the next save.
    setState(() {
      _existingTanks.removeWhere((t) => t.id == tank.id);
      _existingDates.remove(tank.id);
    });
  }

  /// The tanks the farm already has, read-only.
  ///
  /// Listed so the farmer can see what is there before adding to it, and so
  /// the numbering of anything new is obvious. Not editable: a tank's stocking
  /// date is what its generated history was built from, and removing a tank
  /// would take every feed row recorded against it.
  /// [only] renders just those tanks — one section's worth — and leaves the
  /// loading and empty states to the caller, which is the section card.
  List<Widget> _buildExistingTanks({List<TankModel>? only}) {
    if (only == null && _loadingTanks) {
      return [
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 16),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }

    final tanks = only ?? _existingTanks;

    if (tanks.isEmpty) return const [];

    // The same editable block a tank being added gets, so the whole list reads
    // as one set of tanks. Changing a date or a figure here makes the server
    // rewrite that tank's generated history from the new values.
    return [
      for (final tank in tanks)
        Builder(
          builder: (context) {
            final isPast = _existingIsPast(tank);
            final days = _existingDays(tank);

            return Container(
              width: double.infinity,
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
              decoration: BoxDecoration(
                color: Colors.grey.shade50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.grey.shade300),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        // 'Tank-A1' on a sectioned farm, plain 'Tank1' on one
                        // without — the same name the tank's card shows.
                        tank.label,
                        style: GoogleFonts.roboto(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: AppColors.primary,
                        ),
                      ),
                      if (isPast) ...[
                        const SizedBox(width: 8),
                        Text(
                          '$days days',
                          style: GoogleFonts.roboto(
                            fontSize: 11,
                            color: Colors.grey.shade600,
                          ),
                        ),
                      ],

                      const Spacer(),

                      // INACTIVE tanks only.
                      //
                      // A running crop is somebody's current work: removing
                      // it would take its feed out of the farm's totals
                      // mid-season and leave the store reading wrong. The
                      // server refuses it too, so a stale screen cannot do it
                      // either — this just keeps the offer honest.
                      //
                      // A pond with no stocking date has no crop to take, so
                      // it can go whatever its status says. See
                      // TankModel.isRemovable.
                      if (tank.isRemovable)
                        InkWell(
                          onTap: () => _deleteExistingTank(tank),
                          borderRadius: BorderRadius.circular(6),
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Icon(
                              Icons.delete_outline_rounded,
                              size: 20,
                              color: Colors.red.shade400,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),

                  // Same fixed split as an added tank, so the date field does
                  // not change width as the feed box comes and goes.
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 5,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildFieldLabel("Stocking date"),
                            const SizedBox(height: 4),
                            _buildTextField(
                              controller: _existingDateController(tank),
                              hint: "Select date",
                              // Optional — see the new-tank field below for
                              // why. The column is nullable and the API
                              // validates it as `nullable|date`.
                              isRequired: false,
                              readOnly: true,
                              dense: true,
                              onTap: () => _pickExistingDate(tank),
                              suffixIcon: Icon(
                                Icons.calendar_today_outlined,
                                color: Colors.grey.shade500,
                                size: 18,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (isPast)
                        Expanded(
                          flex: 4,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildFieldLabel(
                                _feedUsedLabel(_existingDays(tank)),
                              ),
                              const SizedBox(height: 4),
                              _buildTextField(
                                controller: _existingFeedController(tank),
                                hint: "Optional",
                                keyboardType: TextInputType.number,
                                dense: true,
                                isRequired: false,
                                onChanged: (_) => setState(() {}),
                              ),
                            ],
                          ),
                        )
                      else
                        const Spacer(flex: 4),
                    ],
                  ),

                  if (isPast)
                    Builder(
                      builder: (context) {
                        final total =
                            double.tryParse(
                              _existingFeedController(tank).text.trim(),
                            ) ??
                            0;

                        if (total <= 0 || days <= 0) {
                          return const SizedBox.shrink();
                        }

                        return Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Text(
                            "${(total / days).toStringAsFixed(2)} kg/day "
                            "across $days days",
                            style: GoogleFonts.roboto(
                              fontSize: 11,
                              color: Colors.grey.shade600,
                            ),
                          ),
                        );
                      },
                    ),
                ],
              ),
            );
          },
        ),
    ];
  }

  /// Days from an existing tank's chosen date to today, inclusive.
  int _existingDays(TankModel tank) {
    final picked = parseDisplayDate(_existingDateController(tank).text);
    if (picked == null || !_existingIsPast(tank)) return 0;

    final now = DateTime.now();
    // Up to YESTERDAY, not including today: this figure is feed the farmer has
    // already used, and today's meals have not happened yet. Matches the span
    // the server spreads it over — see FeedBackfillService::applyForTank.
    return DateTime(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime(picked.year, picked.month, picked.day)).inDays;
  }

  /// The tank count on EDIT: what the farm has, with a + to add one.
  ///
  /// Deliberately not a dropdown. The count is not something a farmer picks
  /// when editing — it is the number of tanks that exist, and it changes by
  /// adding one, which is what the + does. A dropdown here also implied the
  /// count could be lowered, which would mean deleting a tank and every feed
  /// row recorded against it.
  Widget _buildTankCountWithAdd() {
    final total = _existingTankCount + _tankDates.length;

    return Row(
      children: [
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: Colors.grey.shade100,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.grey.shade300),
            ),
            child: Text(
              _loadingTanks ? 'Loading…' : '$total',
              style: GoogleFonts.roboto(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Colors.black87,
              ),
            ),
          ),
        ),
        const SizedBox(width: 10),
        // Square, matching the field's height, so the row reads as one control.
        InkWell(
          onTap: _addTankRow,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            width: 50,
            height: 50,
            decoration: BoxDecoration(
              color: AppColors.primary,
              borderRadius: BorderRadius.circular(12),
            ),
            child: const Icon(Icons.add, color: Colors.white, size: 24),
          ),
        ),
      ],
    );
  }

  /// A block per tank being added: stocking date, then the prior-feed box when
  /// that date is in the past.
  ///
  /// [startNumber] is how many tanks the farm already has, so an added tank is
  /// labelled Tank 6 on a farm with five rather than Tank 1.
  ///
  /// On create, returns nothing until a tank count is chosen — there is
  /// nothing to ask about yet, and an empty framed section reads as a fault.
  /// [from] / [take] render a WINDOW into the flat tank list — one
  /// section's worth — leaving every per-tank helper indexing the same flat
  /// list it always did. Omitted, they render all of it, exactly as before.
  /// [sectionLetter] names the rows the way every other screen does —
  /// 'Tank-A5' on a farm with sections, plain 'Tank 5' on one without — so a
  /// row being filled in matches the card it is about to become.
  List<Widget> _buildTankRows({
    int startNumber = 0,
    int from = 0,
    int? take,
    String? sectionLetter,
  }) {
    final isEdit = widget.farmData != null;

    // Which mode we are in is decided by `farmData`, NOT by whether the
    // existing tanks have arrived.
    //
    // This used to fall back to the create branch whenever `_existingTanks`
    // was empty — which it is for the first moment of every edit, while the
    // tanks are still loading. `selectedTanks` was already prefilled with the
    // farm's count, so _syncTankRows() built that many blank rows, and once
    // the real tanks landed they were relabelled Tank 4, Tank 5, Tank 6 and
    // sat there empty. Editing adds nothing until the farmer taps +.
    final count = isEdit ? _tankDates.length : (selectedTanks ?? 0);

    if (count <= 0) return const [];

    // Sizing is the caller's job when a window is asked for: the section
    // cards size the list once for the whole farm, and re-syncing to one
    // section's count here would throw the other sections away.
    if (!isEdit && take == null) _syncTankRows(count);

    final end = take == null
        ? count
        : (from + take > _tankDates.length ? _tankDates.length : from + take);

    return [
      for (int i = from; i < end; i++) ...[
        // Compact on purpose. Each tank was a padded card with its own
        // headings and a paragraph of explanation under the feed box; five
        // tanks ran to several screens of mostly whitespace. The tank number
        // sits on the same line as the date, and the day count is a chip
        // beside it rather than a sentence below.
        Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
          decoration: BoxDecoration(
            color: Colors.grey.shade50,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.grey.shade300),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    // Numbered on from the tanks the farm already has, so a
                    // farm with five gains "Tank 6" — the same name the
                    // server gives it.
                    // Numbered within its window, so each section's tanks
                    // read 1, 2, 3 rather than carrying on from the one
                    // before it. Unsectioned, `from` is 0 and this is the
                    // original expression.
                    sectionLetter == null
                        ? 'Tank ${startNumber + (i - from) + 1}'
                        : 'Tank-$sectionLetter${startNumber + (i - from) + 1}',
                    style: GoogleFonts.roboto(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary,
                    ),
                  ),

                  if (_tankIsPast(i)) ...[
                    const SizedBox(width: 8),
                    Text(
                      '${_tankDays(i)} days',
                      style: GoogleFonts.roboto(
                        fontSize: 11,
                        color: Colors.grey.shade600,
                      ),
                    ),
                  ],

                  const Spacer(),

                  // Only a row added in this session can be taken back off —
                  // never a tank the farm already has.
                  if (isEdit)
                    InkWell(
                      onTap: () => _removeTankRow(i),
                      customBorder: const CircleBorder(),
                      child: const Padding(
                        padding: EdgeInsets.all(2),
                        child: Icon(Icons.close, size: 16, color: Colors.red),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 8),

              // Side by side rather than one full-width field above another:
              // a date and a quantity are both short values, and stacking them
              // made each stretch the whole card for no reason.
              //
              // The date keeps the SAME width either way — the space the feed
              // box will occupy is held empty until a past date is picked, so
              // the field does not stretch across the card and then snap back
              // to half of it the moment a date is chosen.
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    // The date needs the greater share — it carries a calendar
                    // icon as well as the value.
                    flex: 5,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildFieldLabel("Stocking date"),
                        const SizedBox(height: 4),
                        _buildTextField(
                          controller: _tankDates[i],
                          hint: "Select date",
                          // Optional. A farmer often sets the farm up before
                          // the ponds are stocked — the date is simply not
                          // known yet, and demanding one here produced either
                          // a blocked form or an invented date that then had
                          // to be corrected.
                          //
                          // Asked for later instead, at the moment it starts
                          // to matter: opening the tank or recording a meal.
                          // Until then the tank sits there with no crop.
                          isRequired: false,
                          readOnly: true,
                          dense: true,
                          onTap: () => _pickTankDate(i),
                          suffixIcon: Icon(
                            Icons.calendar_today_outlined,
                            color: Colors.grey.shade500,
                            size: 18,
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),

                  // Only for a tank stocked in the PAST. A tank stocked today
                  // has no history to account for, so asking would invite a
                  // figure that means nothing.
                  if (_tankIsPast(i))
                    Expanded(
                      flex: 4,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _buildFieldLabel(_feedUsedLabel(_tankDays(i))),
                          const SizedBox(height: 4),
                          _buildTextField(
                            controller: _tankFeedUsed[i],
                            hint: "Optional",
                            // Prior feed is not mandatory — see the save
                            // handler. Without this the shared field builder
                            // renders "<hint> is required" on an empty box.
                            isRequired: false,
                            keyboardType: TextInputType.number,
                            dense: true,
                            onChanged: (_) => setState(() {}),
                          ),
                        ],
                      ),
                    )
                  else
                    const Spacer(flex: 4),
                ],
              ),

              // What the figure works out to once it is spread across the
              // days and meals since stocking — the farmer's check that they
              // have typed a sensible number.
              if (_tankIsPast(i))
                Builder(
                  builder: (context) {
                    final days = _tankDays(i);
                    final total =
                        double.tryParse(_tankFeedUsed[i].text.trim()) ?? 0;

                    if (total <= 0 || days <= 0) return const SizedBox.shrink();

                    return Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        "${(total / days).toStringAsFixed(2)} kg/day "
                        "across $days days",
                        style: GoogleFonts.roboto(
                          fontSize: 11,
                          color: Colors.grey.shade600,
                        ),
                      ),
                    );
                  },
                ),
            ],
          ),
        ),
      ],
    ];
  }

  /// Small label above a field inside a tank block.
  ///
  /// Lighter than [_buildLabel]: these sit two to a row inside an already
  /// framed block, so the form's usual heading weight would compete with the
  /// tank name above them.
  Widget _buildFieldLabel(String label) {
    return Text(
      label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: GoogleFonts.roboto(
        fontSize: 11,
        fontWeight: FontWeight.w500,
        color: Colors.grey.shade700,
      ),
    );
  }

  Widget _buildLabel(String label) {
    return Text(
      label,
      style: GoogleFonts.roboto(
        fontSize: 14,
        fontWeight: FontWeight.w600,
        color: Colors.black87,
      ),
    );
  }

  /// Small grey guidance under a field label.
  ///
  /// Wraps rather than being squeezed into the field's hint, which is one line
  /// and would clip a sentence this long on a narrow phone.
  Widget _buildHelperText(String text) {
    return Text(
      // Wraps rather than truncating. On a narrow phone the low-feed line
      // ran out of room and ended "...to get an ..." — a hint cut off
      // mid-sentence explains nothing, and a second line costs 17 pixels.
      text,
      style: GoogleFonts.roboto(
        fontSize: 12,
        fontWeight: FontWeight.w400,
        color: Colors.grey.shade600,
      ),
    );
  }

  // ─── Text Field Widget ───
  Widget _buildTextField({
    required TextEditingController controller,
    required String hint,
    bool readOnly = false,
    VoidCallback? onTap,
    TextInputType? keyboardType,
    Widget? suffixIcon,
    ValueChanged<String>? onChanged,
    bool isRequired = true,

    /// Tighter padding, for the per-tank rows where several fields stack up
    /// and the form's usual roominess turns into a lot of scrolling.
    bool dense = false,
  }) {
    return TextFormField(
      controller: controller,
      onChanged: onChanged,
      readOnly: readOnly,
      keyboardType: keyboardType,
      onTap: onTap,
      style: GoogleFonts.roboto(fontSize: 14, color: Colors.black87),
      validator: (value) {
        // Every field here is mandatory except where a screen says otherwise.
        if (!isRequired) return null;

        if (value == null || value.trim().isEmpty) {
          return "$hint is required";
        }
        return null;
      },
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: GoogleFonts.roboto(
          fontSize: dense ? 13 : 14,
          color: Colors.grey.shade400,
        ),
        suffixIcon: suffixIcon,
        suffixIconConstraints: dense
            ? const BoxConstraints(minWidth: 38, minHeight: 32)
            : null,
        isDense: dense,
        filled: true,
        fillColor: dense ? Colors.white : Colors.grey.shade50,
        contentPadding: dense
            ? const EdgeInsets.symmetric(horizontal: 12, vertical: 10)
            : const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.grey.shade300),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.grey.shade300),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: AppColors.primary, width: 1.5),
        ),
        errorBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Colors.red),
        ),
      ),
    );
  }

  // ─── Sections ───

  /// The inset every open menu's rows share, so no label starts hard against
  /// the rounded edge of the card it sits in.
  Widget _menuRow(Widget child) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
    child: child,
  );

  /// Anchors the Farm Layout menu under the field it belongs to.
  final GlobalKey _layoutFieldKey = GlobalKey();

  /// One row of the Farm Layout menu: the label, and a tick when it is the
  /// one in force.
  PopupMenuItem<bool> _layoutOption({
    required String label,
    required bool value,
    required bool chosen,
  }) {
    return PopupMenuItem<bool>(
      value: value,
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: GoogleFonts.roboto(
                fontSize: 14,
                fontWeight: chosen ? FontWeight.w600 : FontWeight.w400,
                color: chosen ? AppColors.primary : Colors.black87,
              ),
            ),
          ),
          if (chosen)
            const Icon(Icons.check_rounded, size: 18, color: AppColors.primary),
        ],
      ),
    );
  }

  /// Single vs multiple sections. Single is the default and changes nothing.
  ///
  /// The field is drawn here rather than by a DropdownButtonFormField, and the
  /// list is opened with showMenu. A DropdownButton's menu is pinned to the
  /// width of its field and has no margin of its own — it painted a card that
  /// ran edge to edge across the screen, and no property on the widget can
  /// inset it. showMenu takes the position and the width outright, so the card
  /// drops under the field the same way with room on every side.
  Widget _buildSectionModeDropdown() {
    final multiple = _sectionsCount != null;

    return InkWell(
      key: _layoutFieldKey,
      onTap: _openSectionModeMenu,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        decoration: BoxDecoration(
          color: Colors.grey.shade50,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: Colors.grey.shade300),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(
                multiple ? "Multiple Sections" : "Single Section",
                style: GoogleFonts.roboto(fontSize: 14, color: Colors.black87),
              ),
            ),
            Icon(
              Icons.keyboard_arrow_down_rounded,
              color: Colors.grey.shade500,
            ),
          ],
        ),
      ),
    );
  }

  /// Drop the two choices under the field, as a card that stands clear of it.
  Future<void> _openSectionModeMenu() async {
    FocusScope.of(context).unfocus();

    final field = _layoutFieldKey.currentContext?.findRenderObject();
    final overlay = Overlay.of(context).context.findRenderObject();

    if (field is! RenderBox || overlay is! RenderBox) return;

    final topLeft = field.localToGlobal(Offset.zero, ancestor: overlay);

    // Exactly the field's width, and opening AT its top rather than under
    // it — the same way a dropdown behaves, the card laid over the field
    // instead of pushed below it.
    final width = field.size.width;

    final chosen = await showMenu<bool>(
      context: context,
      color: Colors.white,
      surfaceTintColor: Colors.white,
      elevation: 3,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      constraints: BoxConstraints(minWidth: width, maxWidth: width),
      position: RelativeRect.fromLTRB(
        topLeft.dx,
        topLeft.dy,
        overlay.size.width - (topLeft.dx + width),
        0,
      ),
      items: [
        _layoutOption(
          label: "Single Section",
          value: false,
          chosen: _sectionsCount == null,
        ),
        _layoutOption(
          label: "Multiple Sections",
          value: true,
          chosen: _sectionsCount != null,
        ),
      ],
    );

    if (chosen == null || !mounted) return;

    await _applySectionMode(chosen);
  }

  /// Switch the form between one flat list of tanks and blocks of them.
  Future<void> _applySectionMode(bool multiple) async {
    if (!multiple) {
      // Back to one flat list. The tank controllers are kept — the dates
      // already typed are still the farmer's work, and the flat list is the
      // same list.
      setState(() {
        _sectionsCount = null;
        _sectionTankCounts.clear();
        selectedTanks = null;
        _syncTankRows(0);
      });
      return;
    }

    // Ask straight away, as the farmer expects — choosing "Multiple" and then
    // hunting for where to say how many is a dead end.
    final count = await _askSectionCount();

    if (!mounted) return;

    if (count == null) {
      // Dismissed without choosing: stay on Single rather than leave the form
      // in a half-made state.
      setState(() {
        _sectionsCount = null;
        _sectionTankCounts.clear();
      });
      return;
    }

    setState(() {
      _sectionsCount = count;
      _sectionTankCounts
        ..clear()
        ..addAll(List<int?>.filled(count, null));
      selectedTanks = null;
      _syncTankRows(0);
    });
  }

  /// "How many sections?" — 2, 3 or 4.
  Future<int?> _askSectionCount() async {
    var choice = 2;

    return showDialog<int>(
      context: context,
      // Must choose or cancel: dismissing by tapping outside leaves the
      // dropdown saying "Multiple Sections" with no sections behind it.
      barrierDismissible: false,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            return AlertDialog(
              // White, like every other dialog in the app. Left to Material 3
              // this one came out lavender: an untinted AlertDialog takes
              // surfaceContainerHigh, which is the seed colour mixed into the
              // surface, and the purple default button came with it.
              backgroundColor: Colors.white,
              surfaceTintColor: Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              title: Text(
                "How many sections?",
                style: GoogleFonts.roboto(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "Your farm will be divided into sections. "
                    "You can set the number of tanks for each one.",
                    style: GoogleFonts.roboto(
                      fontSize: 13,
                      color: Colors.grey.shade700,
                    ),
                  ),
                  const SizedBox(height: 16),
                  // Built like the form's own dropdowns rather than left to
                  // its defaults: same grey field, same chevron, same white
                  // menu. The bare one came out as a floating white pill with
                  // a black triangle, which is why it read as another app's.
                  DropdownButtonFormField<int>(
                    value: choice,
                    isExpanded: true,
                    style: GoogleFonts.roboto(
                      fontSize: 14,
                      color: Colors.black87,
                    ),
                    icon: Icon(
                      Icons.keyboard_arrow_down_rounded,
                      color: Colors.grey.shade500,
                    ),
                    dropdownColor: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    focusColor: Colors.transparent,
                    elevation: 2,
                    decoration: _dropdownDecoration(),
                    items: [
                      for (final n in const [2, 3, 4])
                        DropdownMenuItem(
                          value: n,
                          child: _menuRow(Text("$n Sections")),
                        ),
                    ],
                    onChanged: (v) {
                      if (v != null) setDialogState(() => choice = v);
                    },
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(),
                  child: Text(
                    "Cancel",
                    style: GoogleFonts.roboto(color: Colors.grey.shade700),
                  ),
                ),
                ElevatedButton(
                  onPressed: () => Navigator.of(dialogContext).pop(choice),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppColors.primary,
                  ),
                  child: Text(
                    "Continue",
                    style: GoogleFonts.roboto(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// One card per section: its name, its tank count, and its tanks.
  List<Widget> _buildSectionCards() {
    // Sized once for the whole farm, not per card. The controllers are one
    // flat list and each card renders a window into it, so syncing inside
    // the loop would truncate the sections after it on every build.
    _syncTankRows(_sectionedTankTotal);

    final letters = _sectionLetters;

    return [
      for (
        int sectionIndex = 0;
        sectionIndex < letters.length;
        sectionIndex++
      ) ...[
        Container(
          width: double.infinity,
          margin: const EdgeInsets.only(bottom: 16),
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.primary.withValues(alpha: 0.3)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      "Section ${letters[sectionIndex]}",
                      style: GoogleFonts.roboto(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: AppColors.primary,
                      ),
                    ),
                  ),
                  const Spacer(),
                  if ((_sectionTankCounts[sectionIndex] ?? 0) > 0)
                    Text(
                      "${_sectionTankCounts[sectionIndex]} "
                      "${_sectionTankCounts[sectionIndex] == 1 ? 'tank' : 'tanks'}",
                      style: GoogleFonts.roboto(
                        fontSize: 12,
                        color: Colors.grey.shade600,
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              _buildLabel("No. of Tanks"),
              const SizedBox(height: 8),
              _buildSectionTankCountDropdown(sectionIndex),
              const SizedBox(height: 12),

              // This section's tanks, numbered from 1 inside it.
              ..._buildTankRows(
                from: _sectionOffset(sectionIndex),
                take: _sectionTankCounts[sectionIndex] ?? 0,
                sectionLetter: letters[sectionIndex],
              ),
            ],
          ),
        ),
      ],
    ];
  }

  /// Owner of this farm, as the server reported it on the farm list.
  ///
  /// Adding and removing sections is the shape of the farm, not a day's work
  /// on it: a partner records feed, the owner decides how the ponds are laid
  /// out. The server enforces the same rule — this only keeps a control off
  /// the screen that would come back 403.
  bool get _isOwner => widget.farmData?.access.isOwner ?? false;

  /// "+ Add Section" under the last card.
  Widget _addSectionButton() {
    // The farm's own count, not the cards drawn from it — they can disagree
    // for a moment, and the label has to name the letter the SERVER will add.
    // 'A' is 65, so a farm with two sections is offered 'C'.
    final next = _sectionsCount ?? _editSectionLetters.length;
    final letter = next < 4 ? String.fromCharCode(65 + next) : '';

    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: SizedBox(
        width: double.infinity,
        child: OutlinedButton.icon(
          onPressed: _addSection,
          icon: const Icon(Icons.add, size: 18, color: AppColors.primary),
          label: Text(
            letter.isEmpty ? "Add Section" : "Add Section $letter",
            style: GoogleFonts.roboto(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: AppColors.primary,
            ),
          ),
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 14),
            side: BorderSide(color: AppColors.primary.withValues(alpha: 0.5)),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _addSection() async {
    final farmId = widget.farmData?.id;
    if (farmId == null) return;

    final count = await controller.addSection(farmId);
    if (count == null || !mounted) return;

    setState(() => _sectionsCount = count);
    await _loadExistingTanks(farmId, silent: true);
  }

  /// Asks before a section goes, and says what it takes with it.
  Future<void> _confirmRemoveSection(String letter) async {
    final farmId = widget.farmData?.id;
    if (farmId == null) return;

    final tanks = _existingTanksIn(letter);
    final blocked = tanks.where((t) => !t.isRemovable).toList();

    // Said here rather than offering a confirmation that the server will
    // refuse. The farmer can act on this one: harvest those tanks first.
    if (blocked.isNotEmpty) {
      final names = blocked.take(3).map((t) => t.label).join(', ');
      final more = blocked.length - (blocked.length > 3 ? 3 : blocked.length);

      CustomToast.error(
        "Section $letter still has a crop running in $names"
        "${more > 0 ? ' and $more more' : ''}. "
        "Harvest ${blocked.length == 1 ? 'it' : 'them'} first.",
      );
      return;
    }

    final lastPair = _editSectionLetters.length == 2;
    final count = tanks.length;

    final ok = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: Colors.white,
        surfaceTintColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          "Remove Section $letter?",
          style: GoogleFonts.roboto(fontSize: 16, fontWeight: FontWeight.w700),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (count > 0)
              Text(
                "Its $count tank${count == 1 ? '' : 's'} "
                "${count == 1 ? 'is' : 'are'} deleted with it. Nothing is "
                "lost permanently — the records are kept and support can "
                "restore them.",
                style: GoogleFonts.roboto(fontSize: 13.5, height: 1.5),
              )
            else
              Text(
                "This section is empty, so nothing else goes with it.",
                style: GoogleFonts.roboto(fontSize: 13.5, height: 1.5),
              ),
            const SizedBox(height: 10),
            Text(
              lastPair
                  ? "The farm goes back to one list of tanks, and the "
                        "remaining tanks lose the section letter from their "
                        "names."
                  : "The sections after it move up: the one after "
                        "Section $letter becomes Section $letter.",
              style: GoogleFonts.roboto(
                fontSize: 12.5,
                height: 1.4,
                color: Colors.grey.shade700,
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(
              "Cancel",
              style: GoogleFonts.roboto(color: Colors.grey.shade700),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFE53935),
            ),
            child: Text(
              "Remove",
              style: GoogleFonts.roboto(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );

    if (ok != true || !mounted) return;

    final done = await controller.removeSection(farmId, section: letter);
    if (!done || !mounted) return;

    // Rows typed into a section that has just gone would be posted against a
    // letter the farm no longer has, so they go with it. The letters after it
    // have shifted, so anything typed into those is dropped too rather than
    // landing in the wrong section.
    _dropNewRowsFrom(letter);

    _syncSectionsFromFarmList();
    await _loadExistingTanks(farmId, silent: true);
  }

  /// Throw away unsaved rows in [letter] and in every section after it.
  ///
  /// Removing a section shifts the letters after it down, so a row typed into
  /// Section D would be saved into what is now Section C. Dropping them is the
  /// honest answer: they were never saved, and guessing where they belong now
  /// would put ponds in the wrong block.
  void _dropNewRowsFrom(String letter) {
    setState(() {
      for (var i = _newTankSections.length - 1; i >= 0; i--) {
        final section = _newTankSections[i];
        if (section == null || section.compareTo(letter) < 0) continue;
        _tankDates.removeAt(i).dispose();
        _tankFeedUsed.removeAt(i).dispose();
        _newTankSections.removeAt(i);
      }
    });
  }

  /// Take the farm's section count from the list that was just refreshed.
  void _syncSectionsFromFarmList() {
    final id = widget.farmData?.id;
    if (id == null) return;

    final farms = controller.farmList.value?.data ?? const [];
    FarmData? fresh;
    for (final farm in farms) {
      if (farm.id == id) {
        fresh = farm;
        break;
      }
    }

    if (fresh == null) return;

    final count = fresh.sectionsCount ?? 0;
    setState(() => _sectionsCount = count >= 2 ? count : null);
  }

  /// One card per section while EDITING: what that section holds now, and a
  /// + that adds a tank to that section alone.
  ///
  /// The create form asks how many tanks each section should have, because
  /// nothing exists yet. Here the sections are already full of tanks with
  /// feed recorded against them, so the count is shown rather than chosen —
  /// the same reason the unsectioned edit form shows a figure and a + instead
  /// of a dropdown. Lowering it would mean deleting a tank, which is its own
  /// action on each tank's row.
  List<Widget> _buildEditSectionCards() {
    if (_loadingTanks) {
      return [
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 16),
          child: Center(child: CircularProgressIndicator()),
        ),
      ];
    }

    final loose = _existingTanksWithoutSection;
    final letters = _editSectionLetters;

    return [
      for (final letter in letters)
        _editSectionCard(
          title: "Section $letter",
          sectionLetter: letter,
          tanks: _existingTanksIn(letter),
          newFrom: _newRowOffsetIn(letter),
          newCount: _newRowCountIn(letter),
          onAdd: () => _addTankRow(section: letter),
          // Any section, not only the last: the letters after it shift down
          // to close the gap. Owner only — this is the shape of the farm.
          onRemove: _isOwner ? () => _confirmRemoveSection(letter) : null,
        ),

      // One more block of ponds. Capped at D by the server, so the button
      // goes once the farm has four.
      if (_isOwner && (_sectionsCount ?? letters.length) < 4)
        _addSectionButton(),

      // Tanks carrying no section on a farm that has them. Not expected, but
      // shown rather than hidden: the farmer can still correct their dates.
      if (loose.isNotEmpty)
        _editSectionCard(
          title: "No section",
          sectionLetter: null,
          tanks: loose,
          newFrom: 0,
          newCount: 0,
          onAdd: null,
        ),
    ];
  }

  /// The frame shared by every section card on the edit form.
  Widget _editSectionCard({
    required String title,
    required String? sectionLetter,
    required List<TankModel> tanks,
    required int newFrom,
    required int newCount,
    required VoidCallback? onAdd,
    VoidCallback? onRemove,
  }) {
    final total = tanks.length + newCount;

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.primary.withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  title,
                  style: GoogleFonts.roboto(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
                  ),
                ),
              ),
              const Spacer(),
              if (total > 0)
                Text(
                  "$total ${total == 1 ? 'tank' : 'tanks'}",
                  style: GoogleFonts.roboto(
                    fontSize: 12,
                    color: Colors.grey.shade600,
                  ),
                ),
              if (onRemove != null) ...[
                const SizedBox(width: 4),
                InkWell(
                  onTap: onRemove,
                  customBorder: const CircleBorder(),
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(
                      Icons.delete_outline_rounded,
                      size: 18,
                      color: Color(0xFFE53935),
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          _buildLabel("No. of Tanks"),
          const SizedBox(height: 8),

          // A section with nothing in it yet is filled the way the create
          // form fills one — pick a number and get that many rows. A section
          // that already holds ponds keeps the +, because the figure there is
          // what the farm has, not something to choose.
          if (tanks.isEmpty && sectionLetter != null && onAdd != null)
            _buildNewSectionTankCountDropdown(sectionLetter)
          else
            _sectionTankCountWithAdd(total: total, onAdd: onAdd),
          const SizedBox(height: 12),

          // What the section holds, then anything being added to it. Added
          // rows are numbered on from the last tank already in THIS section,
          // which is how the server names them too.
          ..._buildExistingTanks(only: tanks),
          ..._buildTankRows(
            startNumber: tanks.length,
            from: newFrom,
            take: newCount,
            sectionLetter: sectionLetter,
          ),
        ],
      ),
    );
  }

  /// "No. of Tanks" for a section that is still empty.
  ///
  /// A new section often gets ten or fifteen ponds at once, and tapping + that
  /// many times is not a way to fill one in.
  Widget _buildNewSectionTankCountDropdown(String letter) {
    final chosen = _newRowCountIn(letter);

    return DropdownButtonFormField<int>(
      value: chosen == 0 ? null : chosen,
      hint: Text(
        "Select No. of Tanks",
        style: GoogleFonts.roboto(fontSize: 14, color: Colors.grey.shade400),
      ),
      style: GoogleFonts.roboto(fontSize: 14, color: Colors.black87),
      icon: Icon(
        Icons.keyboard_arrow_down_rounded,
        color: Colors.grey.shade500,
      ),
      dropdownColor: Colors.white,
      borderRadius: BorderRadius.circular(12),
      focusColor: Colors.transparent,
      elevation: 2,
      isExpanded: true,
      decoration: _dropdownDecoration(),
      items: tankOptions
          .map(
            (v) => DropdownMenuItem<int>(value: v, child: _menuRow(Text("$v"))),
          )
          .toList(),
      onChanged: (value) {
        if (value == null) return;
        _setNewRowCountIn(letter, value);
      },
    );
  }

  /// Grow or shrink the rows being added to section [letter] to [count].
  ///
  /// Rows are inserted at that section's own place in the flat list, so the
  /// sections after it keep the dates already typed into them.
  void _setNewRowCountIn(String letter, int count) {
    setState(() {
      final offset = _newRowOffsetIn(letter);
      var current = _newRowCountIn(letter);

      while (current < count) {
        _tankDates.insert(offset + current, TextEditingController());
        _tankFeedUsed.insert(offset + current, TextEditingController());
        _newTankSections.insert(offset + current, letter);
        current++;
      }

      while (current > count) {
        current--;
        _tankDates.removeAt(offset + current).dispose();
        _tankFeedUsed.removeAt(offset + current).dispose();
        _newTankSections.removeAt(offset + current);
      }
    });
  }

  /// A section's tank count, read-only, with the + that adds one to it.
  Widget _sectionTankCountWithAdd({
    required int total,
    required VoidCallback? onAdd,
  }) {
    return Row(
      children: [
        Expanded(
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(
              color: Colors.grey.shade100,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.grey.shade300),
            ),
            child: Text(
              "$total",
              style: GoogleFonts.roboto(
                fontSize: 14,
                fontWeight: FontWeight.w600,
                color: Colors.black87,
              ),
            ),
          ),
        ),
        if (onAdd != null) ...[
          const SizedBox(width: 10),
          InkWell(
            onTap: onAdd,
            borderRadius: BorderRadius.circular(12),
            child: Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                color: AppColors.primary,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(Icons.add, color: Colors.white, size: 24),
            ),
          ),
        ],
      ],
    );
  }

  /// "No. of Tanks" for one section.
  Widget _buildSectionTankCountDropdown(int sectionIndex) {
    return DropdownButtonFormField<int>(
      value: _sectionTankCounts[sectionIndex],
      hint: Text(
        "Select No. of Tanks",
        style: GoogleFonts.roboto(fontSize: 14, color: Colors.grey.shade400),
      ),
      style: GoogleFonts.roboto(fontSize: 14, color: Colors.black87),
      icon: Icon(
        Icons.keyboard_arrow_down_rounded,
        color: Colors.grey.shade500,
      ),
      // White menu with rounded corners. Left alone, Material 3 paints the
      // open list in surfaceContainer — a pink wash across the full width of
      // the screen, which is nothing like the rest of this form.
      dropdownColor: Colors.white,
      borderRadius: BorderRadius.circular(12),
      // Kills the grey band Material paints behind the item already chosen.
      // A tick marks it instead, which is what the rest of the app does.
      focusColor: Colors.transparent,
      elevation: 2,
      isExpanded: true,
      decoration: _dropdownDecoration(),
      items: tankOptions
          .map(
            (v) => DropdownMenuItem<int>(value: v, child: _menuRow(Text("$v"))),
          )
          .toList(),
      onChanged: (value) {
        if (value == null) return;
        setState(() {
          // Growing a section shifts every LATER section's tanks along the
          // flat list. Inserting the new slots at the right place keeps each
          // section's dates with that section instead of sliding them into
          // the next one.
          final offset = _sectionOffset(sectionIndex);
          final old = _sectionTankCounts[sectionIndex] ?? 0;

          if (value > old) {
            for (var i = 0; i < value - old; i++) {
              _tankDates.insert(offset + old, TextEditingController());
              _tankFeedUsed.insert(offset + old, TextEditingController());
            }
          } else if (value < old) {
            for (var i = 0; i < old - value; i++) {
              _tankDates.removeAt(offset + value).dispose();
              _tankFeedUsed.removeAt(offset + value).dispose();
            }
          }

          _sectionTankCounts[sectionIndex] = value;
          selectedTanks = _sectionedTankTotal;
        });
      },
      validator: (value) =>
          value == null ? "Select tanks for this section" : null,
    );
  }

  /// The one dropdown style this screen uses, so every one of them matches.
  InputDecoration _dropdownDecoration() {
    return InputDecoration(
      filled: true,
      fillColor: Colors.grey.shade50,
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: Colors.grey.shade300),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: Colors.grey.shade300),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: AppColors.primary, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Colors.red),
      ),
    );
  }

  // ─── Tanks Dropdown Widget ───
  Widget _buildTanksDropdown() {
    return DropdownButtonFormField<int>(
      value: selectedTanks,
      hint: Text(
        "Select No. of Tanks",
        style: GoogleFonts.roboto(fontSize: 14, color: Colors.grey.shade400),
      ),
      style: GoogleFonts.roboto(fontSize: 14, color: Colors.black87),
      icon: Icon(
        Icons.keyboard_arrow_down_rounded,
        color: Colors.grey.shade500,
      ),
      dropdownColor: Colors.white,
      borderRadius: BorderRadius.circular(12),
      // Kills the grey band Material paints behind the item already chosen.
      // A tick marks it instead, which is what the rest of the app does.
      focusColor: Colors.transparent,
      elevation: 2,
      isExpanded: true,
      // The shared one, rather than its own copy of the same twenty lines —
      // they had already drifted apart on the open menu's colour.
      decoration: _dropdownDecoration(),
      items: tankOptions.map((int value) {
        return DropdownMenuItem<int>(
          value: value,
          child: _menuRow(Text("$value")),
        );
      }).toList(),
      onChanged: (value) {
        setState(() {
          selectedTanks = value;
        });
      },
      validator: (value) {
        if (value == null) {
          return "Please select number of tanks";
        }
        return null;
      },
    );
  }
}
