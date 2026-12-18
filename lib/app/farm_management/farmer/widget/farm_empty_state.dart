import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:seedsuser/app/common/app_color.dart';

/// Empty state for the Farm Management lists.
///
/// Follows the look used by the other empty-state screens —
/// a large tinted icon over a grey line of text — and adds an optional action
/// so a screen with nothing on it still offers the obvious next step.
class FarmEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;

  /// An illustration to show INSTEAD of [icon].
  ///
  /// Material has no glyph for a farmer, and the nearest one —
  /// `Icons.agriculture` — is a tractor, which says arable farming to a
  /// screen about shrimp ponds. A drawn farmer reads as the right trade at a
  /// glance and matches the artwork used in the announcements.
  ///
  /// [icon] stays required so the other empty states, whose glyphs are not
  /// about farming at all, carry on unchanged.
  final String? imageAsset;

  /// Optional call to action. Both must be supplied for the button to show.
  final String? actionLabel;
  final VoidCallback? onAction;

  const FarmEmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.imageAsset,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    final showAction = actionLabel != null && onAction != null;

    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: imageAsset == null
                  ? Icon(icon, size: 56, color: AppColors.primary)
                  : Image.asset(
                      imageAsset!,
                      width: 56,
                      height: 56,
                      fit: BoxFit.contain,
                      // Not tinted: the drawing is already coloured, and
                      // forcing it to one colour would flatten it into a
                      // silhouette.
                      // A missing asset must not leave a blank circle — the
                      // glyph is still a sensible thing to show.
                      errorBuilder: (_, _, _) =>
                          Icon(icon, size: 56, color: AppColors.primary),
                    ),
            ),
            const SizedBox(height: 20),
            Text(
              title,
              textAlign: TextAlign.center,
              style: GoogleFonts.roboto(
                fontSize: 18,
                fontWeight: FontWeight.bold,
                color: Colors.black87,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: GoogleFonts.roboto(
                fontSize: 14,
                height: 1.4,
                color: Colors.grey.shade600,
              ),
            ),
            if (showAction) ...[
              const SizedBox(height: 24),
              ElevatedButton.icon(
                onPressed: onAction,
                icon: const Icon(Icons.add, color: Colors.white, size: 20),
                label: Text(
                  actionLabel!,
                  style: GoogleFonts.roboto(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: AppColors.primary,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 24,
                    vertical: 12,
                  ),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(30),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
