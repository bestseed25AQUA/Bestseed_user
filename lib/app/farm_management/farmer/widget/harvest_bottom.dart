import 'package:flutter/material.dart';
import 'package:seedsuser/app/common/custom_appbar.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:seedsuser/app/farm_management/farmer/model/tank_list_model.dart';

// --- Harvest Bottom Sheet Widget ---
class HarvestBottomSheet extends StatefulWidget {
  final TankModel tank;
  final int statusToUpdate;

  /// Called with what the crop weighed and how it graded, each null when
  /// the farmer left that box blank.
  ///
  /// Null and 0 are different: null is "not recorded", 0 would claim the crop
  /// yielded nothing. The server only writes a figure it was actually given,
  /// so a blank box never wipes something entered earlier.
  final Future<void> Function(double? harvestQuantity, int? harvestCount)
  onSubmit;

  const HarvestBottomSheet({
    super.key,
    required this.tank,
    required this.statusToUpdate,
    required this.onSubmit,
  });

  @override
  State<HarvestBottomSheet> createState() => _HarvestBottomSheetState();
}

class _HarvestBottomSheetState extends State<HarvestBottomSheet> {
  final TextEditingController _harvest = TextEditingController();

  /// Pieces per kilogram at harvest — the trade measure the crop is priced
  /// on. Separate from the weight because the two are known at different
  /// times: the count usually comes back from the buyer.
  final TextEditingController _count = TextEditingController();

  @override
  void initState() {
    super.initState();
    // Recompute the ratio as the figure is typed.
    _harvest.addListener(_onHarvestChanged);
  }

  void _onHarvestChanged() => setState(() {});

  @override
  void dispose() {
    _harvest.removeListener(_onHarvestChanged);
    _harvest.dispose();
    _count.dispose();
    super.dispose();
  }

  /// Digits only — the hint reads "2,500 kg", so a farmer typing it back with
  /// the comma and unit must not be read as nothing.
  double? get _harvestValue {
    final cleaned = _harvest.text.replaceAll(RegExp(r'[^0-9.]'), '');
    if (cleaned.isEmpty) return null;
    return double.tryParse(cleaned);
  }

  /// Digits only, for the same reason as the weight above.
  ///
  /// Null when blank: an unrecorded count is not a count of zero, and the
  /// server leaves the field alone rather than overwriting it.
  int? get _countValue {
    final cleaned = _count.text.replaceAll(RegExp(r'[^0-9]'), '');
    if (cleaned.isEmpty) return null;

    final value = int.tryParse(cleaned);

    // Matches the server's rule, so a figure that would be rejected is never
    // sent in the first place.
    return (value != null && value >= 1 && value <= 10000) ? value : null;
  }

  /// Kilos of feed per kilo harvested.
  ///
  /// Mirrors TankBatch::fcr() on the server, which is what every other screen
  /// reads — so the number shown here is the number that gets stored. Null
  /// rather than 0 when it cannot be stated: dividing by a zero harvest is
  /// undefined, and an unweighed crop has no ratio.
  double? get _fcr {
    final harvest = _harvestValue;
    final feed = double.tryParse('${widget.tank.totalFeedUsed ?? 0}') ?? 0;

    if (harvest == null || harvest <= 0 || feed <= 0) return null;

    return feed / harvest;
  }

  /// Ask before closing the crop.
  ///
  /// Deactivating is not a toggle that can simply be flicked back: it ends the
  /// crop cycle, freezes the tank's history and takes its feed out of the
  /// farm's running total. Reactivating starts a NEW crop rather than
  /// reopening this one, so a mis-tap cannot be undone — it can only be
  /// followed by a second mistake.
  ///
  /// The blank figures are named in the question rather than refused. The
  /// weight and count often come back from the buyer a day later, so going
  /// ahead without them is perfectly normal; being told they are empty is
  /// what stops someone closing a crop they meant to weigh first.
  Future<bool> _confirmInactive() async {
    final missing = <String>[
      if (_harvestValue == null) 'harvest quantity',
      if (_countValue == null) 'count',
    ];

    // Empty check stays on the raw name — label falls back to 'Tank', which
    // would make the nameless branch below unreachable.
    final name = (widget.tank.tankName ?? '').trim().isEmpty
        ? ''
        : widget.tank.label;

    final result = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(
              Icons.warning_amber_rounded,
              color: Color(0xFFE53935),
              size: 24,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                'Make this tank inactive?',
                style: GoogleFonts.poppins(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              name.isEmpty
                  ? 'This ends the current crop. The tank becomes read-only '
                        'and its feed is removed from the farm total.'
                  : 'This ends the current crop in $name. The tank becomes '
                        'read-only and its feed is removed from the farm total.',
              style: GoogleFonts.roboto(fontSize: 13.5, height: 1.5),
            ),
            const SizedBox(height: 10),
            Text(
              'Making it active again starts a new crop — it does not reopen '
              'this one.',
              style: GoogleFonts.roboto(
                fontSize: 13,
                height: 1.5,
                color: Colors.grey.shade700,
              ),
            ),
            if (missing.isNotEmpty) ...[
              const SizedBox(height: 12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: Colors.orange.shade50,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.orange.shade200),
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      size: 18,
                      color: Colors.orange.shade800,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        missing.length == 1
                            ? 'You have not entered the ${missing.first}.'
                            : 'You have not entered the '
                                  '${missing.first} or ${missing.last}.',
                        style: GoogleFonts.roboto(
                          fontSize: 12.5,
                          height: 1.4,
                          color: Colors.orange.shade900,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(
              'Cancel',
              style: GoogleFonts.roboto(color: Colors.grey.shade700),
            ),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFE53935),
            ),
            child: Text(
              'Yes, make inactive',
              style: GoogleFonts.roboto(
                color: Colors.white,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );

    // Tapping outside counts as "no". Closing a crop is not something to do
    // on an ambiguous gesture.
    return result ?? false;
  }

  @override
  Widget build(BuildContext context) {
    // We wrap the content in a Padding and a Container to control the height
    // and shape of the bottom sheet.
    return SafeArea(
      child: Padding(
        // This is crucial for handling the keyboard pushing the content up
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(context).viewInsets.bottom,
        ),
        child: Container(
          // Set the height to be dynamic, based on content
          constraints: BoxConstraints(
            maxHeight:
                MediaQuery.of(context).size.height *
                0.9, // Max 90% of screen height
          ),
          decoration: const BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.only(
              topLeft: Radius.circular(25.0),
              topRight: Radius.circular(25.0),
            ),
          ),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24.0),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                // Header with Close Button
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.close, color: Colors.black54),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
                const SizedBox(height: 8),

                // Total Fields Label
                Text(
                  'Total Fields',
                  style: GoogleFonts.roboto(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: Colors.black,
                  ),
                ),
                const SizedBox(height: 8),
                // Total Fields Display (Read-only/Fixed Value)
                ReadOnlyInput(text: '${widget.tank.totalFeedUsed ?? "0"} kgs'),
                const SizedBox(height: 24),

                // Days Label
                Text(
                  'Days',
                  style: GoogleFonts.roboto(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: Colors.black,
                  ),
                ),
                const SizedBox(height: 8),
                // Days Display (Read-only/Fixed Value)
                ReadOnlyInput(text: '${widget.tank.day ?? "0"} Days'),

                const SizedBox(height: 24),

                // Count — pieces per kilogram.
                //
                // The measure the crop is actually priced on: count 30 shrimp
                // are large and valuable, count 80 are small and fetch much
                // less, so a harvest stated as a weight alone is only half the
                // result. Optional, because the count normally comes back from
                // the buyer and may not be known the day the tank is emptied.
                const OptionalInputLabel(text: 'Count'),
                const SizedBox(height: 8),
                EditableInput(
                  controller: _count,
                  hint: 'e.g., 50 pieces per kg',
                  keyboardType: TextInputType.number,
                ),
                const SizedBox(height: 24),

                // Total harvest — optional, and the other half of FCR.
                //
                // Feed is already known for this crop; with the weight that
                // came out, FCR is simply one divided by the other. Optional
                // because a farmer may harvest without weighing, and a guess
                // would be worse than no figure at all.
                const OptionalInputLabel(text: 'Total harvest for FCR'),
                const SizedBox(height: 8),
                EditableInput(
                  controller: _harvest,
                  hint: 'e.g., 2,500 kg',
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                ),

                // The ratio, as it is typed. Shown only once it can actually be
                // stated — an empty or zero harvest has no FCR, and printing
                // "0.00" would look like a real, very good result.
                if (_fcr != null) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Icon(
                        Icons.calculate_outlined,
                        size: 16,
                        color: Color(0xFF137333),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'FCR ${_fcr!.toStringAsFixed(2)}',
                        style: GoogleFonts.roboto(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: const Color(0xFF137333),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          '${widget.tank.totalFeedUsed ?? 0} kg feed '
                          '\u00F7 ${_harvestValue!.toStringAsFixed(0)} kg harvest',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.roboto(
                            fontSize: 12,
                            color: Colors.grey.shade600,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
                const SizedBox(height: 32),

                // Inactive/Action Button
                SizedBox(
                  width: double.infinity,
                  height: 55,
                  child: ElevatedButton(
                    onPressed: () async {
                      // Read BEFORE awaiting: the dialog can be dismissed and
                      // this State disposed, and reading the controllers
                      // afterwards would throw on a disposed object.
                      final harvest = _harvestValue;
                      final count = _countValue;

                      if (!await _confirmInactive()) return;

                      await widget.onSubmit(harvest, count);
                    },

                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFE53935), // Bright Red
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(30),
                      ),
                    ),
                    child: Text(
                      'Inactive',
                      style: GoogleFonts.roboto(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 10), // Padding below the button
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// --- Reusable Widget for Read-Only Inputs (Total Fields, Days) ---
class ReadOnlyInput extends StatelessWidget {
  final String text;
  const ReadOnlyInput({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      decoration: BoxDecoration(
        color: Colors.grey.shade100, // Light grey background
        borderRadius: BorderRadius.circular(8),
        // Add a subtle border to match the input look
        border: Border.all(color: Colors.grey.shade300),
      ),
      child: Text(
        text,
        style: GoogleFonts.roboto(
          fontSize: 16,
          fontWeight: FontWeight.w500,
          color: Colors.black87,
        ),
      ),
    );
  }
}

// --- Reusable Widget for Editable Inputs (Count, Harvest Quantity) ---
class EditableInput extends StatelessWidget {
  final String hint;

  /// Optional, so the existing call sites that only wanted the look are
  /// unchanged; a caller that needs the value passes one in.
  final TextEditingController? controller;
  final TextInputType? keyboardType;

  const EditableInput({
    super.key,
    required this.hint,
    this.controller,
    this.keyboardType,
  });

  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      decoration: InputDecoration(
        hintText: hint,
        hintStyle: GoogleFonts.roboto(color: Colors.grey.shade500),

        filled: true,
        fillColor: Colors.grey.shade200, // light grey fill
        contentPadding: const EdgeInsets.symmetric(
          horizontal: 12,
          vertical: 14,
        ),
        border: OutlineInputBorder(
          borderSide: BorderSide.none, // remove border
          borderRadius: BorderRadius.circular(8),
        ),
      ),
    );
  }
}

// --- Reusable Widget for Optional Labels ---
class OptionalInputLabel extends StatelessWidget {
  final String text;
  const OptionalInputLabel({super.key, required this.text});

  @override
  Widget build(BuildContext context) {
    return RichText(
      text: TextSpan(
        style: GoogleFonts.roboto(
          fontSize: 16,
          fontWeight: FontWeight.bold,
          color: Colors.black,
        ),
        children: [
          TextSpan(text: text),
          TextSpan(
            text: ' *optional',
            style: GoogleFonts.roboto(
              fontWeight: FontWeight.normal,
              fontSize: 14,
              color: Colors.blue.shade700,
            ),
          ),
        ],
      ),
    );
  }
}
