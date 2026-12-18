import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';

/// Asks before a tank is removed, and says plainly what goes with it.
///
/// A tank is not one row. Its feed entries, its day notes, its crop history
/// and its reports all hang off it, and all of them disappear from the app
/// together. Naming them is the difference between a farmer deciding to
/// delete a tank and a farmer discovering what deleting one meant.
///
/// The second half matters just as much: nothing is destroyed. The server
/// does a SOFT delete, so support can put the tank back with its records
/// intact. Said out loud, because "delete" otherwise reads as final and
/// makes people keep tanks they do not want.
///
/// Returns true to go ahead.
Future<bool> confirmDeleteTank(BuildContext context, String tankName) async {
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
              'Delete $tankName?',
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
            'This removes the tank and everything recorded for it:',
            style: GoogleFonts.roboto(fontSize: 13.5, height: 1.5),
          ),
          const SizedBox(height: 10),
          ...[
            'All feed entries and meal records',
            'Day notes written against it',
            'Its crop history and harvest figures',
            'Its feed reports',
          ].map(
            (line) => Padding(
              padding: const EdgeInsets.only(bottom: 5),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(top: 6, right: 8),
                    child: Container(
                      width: 4,
                      height: 4,
                      decoration: BoxDecoration(
                        color: Colors.grey.shade600,
                        shape: BoxShape.circle,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      line,
                      style: GoogleFonts.roboto(fontSize: 13, height: 1.4),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.blue.shade50,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: Colors.blue.shade100),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 18,
                  color: Colors.blue.shade700,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Nothing is lost permanently. Contact support and they '
                    'can restore this tank with all its records.',
                    style: GoogleFonts.roboto(
                      fontSize: 12.5,
                      height: 1.4,
                      color: Colors.blue.shade900,
                    ),
                  ),
                ),
              ],
            ),
          ),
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
            'Delete tank',
            style: GoogleFonts.roboto(
              color: Colors.white,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ],
    ),
  );

  // Dismissed by tapping outside counts as "no".
  return result ?? false;
}
