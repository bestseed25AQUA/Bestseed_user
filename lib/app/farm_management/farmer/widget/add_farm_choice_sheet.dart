import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:seedsuser/app/common/app_color.dart';

/// What the farmer picked when they tapped Add Farm.
enum AddFarmChoice { createFarm, watchVideo }

/// Offered when a farmer who ALREADY has farms taps the add button.
///
/// The "how this works" video sits above the list only while the farmer has
/// no farms — once they have one, the card goes, and with it the only way
/// back to the video. But the moment someone is most likely to want it again
/// is precisely when they are adding their second farm.
///
/// So the button asks. Creating a farm stays the obvious first option and
/// behaves exactly as it did; the video is simply reachable again.
///
/// Not shown at all when there is no video to offer — see the caller — so a
/// farmer never taps through a question with one answer.
///
/// Returns null if dismissed, which means "neither": do nothing.
Future<AddFarmChoice?> showAddFarmChoiceSheet(BuildContext context) {
  return showModalBottomSheet<AddFarmChoice>(
    context: context,
    backgroundColor: Colors.white,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (sheetContext) {
      return SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // The grab handle, so it reads as a sheet that can be dismissed
              // rather than a dialog demanding an answer.
              Center(
                child: Container(
                  width: 40,
                  height: 4,
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: Colors.grey.shade300,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),

              Text(
                'What would you like to do?',
                style: GoogleFonts.poppins(
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                  color: Colors.black87,
                ),
              ),
              const SizedBox(height: 14),

              _option(
                context: sheetContext,
                icon: Icons.add_business_rounded,
                title: 'Create a new farm',
                subtitle: 'Add another farm to your account',
                // Filled, because this is what the button is FOR: a farmer who
                // meant to add a farm should not have to read to find it.
                primary: true,
                choice: AddFarmChoice.createFarm,
              ),
              const SizedBox(height: 10),
              _option(
                context: sheetContext,
                icon: Icons.play_circle_fill_rounded,
                title: 'Watch the video',
                subtitle: 'See how Farm Management works',
                primary: false,
                choice: AddFarmChoice.watchVideo,
              ),
            ],
          ),
        ),
      );
    },
  );
}

Widget _option({
  required BuildContext context,
  required IconData icon,
  required String title,
  required String subtitle,
  required bool primary,
  required AddFarmChoice choice,
}) {
  final accent = primary ? AppColors.primary : Colors.grey.shade700;

  return InkWell(
    onTap: () => Navigator.of(context).pop(choice),
    borderRadius: BorderRadius.circular(12),
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      decoration: BoxDecoration(
        color: primary
            ? AppColors.primary.withValues(alpha: 0.08)
            : Colors.grey.shade100,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: primary
              ? AppColors.primary.withValues(alpha: 0.35)
              : Colors.grey.shade300,
        ),
      ),
      child: Row(
        children: [
          Icon(icon, color: accent, size: 26),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: GoogleFonts.poppins(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w600,
                    color: Colors.black87,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  style: GoogleFonts.roboto(
                    fontSize: 12,
                    color: Colors.grey.shade700,
                  ),
                ),
              ],
            ),
          ),
          Icon(Icons.chevron_right_rounded, color: Colors.grey.shade500),
        ],
      ),
    ),
  );
}
