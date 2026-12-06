import 'package:flutter/material.dart';

/// Starter questions under the centered box on the empty home screen (owner's Pangasinan,
/// 2026-11-23). A tap sends the question as if the user had typed it.
const List<(IconData, String)> kStarterQuestions = [
  (Icons.card_giftcard_outlined, "Anto ray sikat a pasalubong ed Pangasinan?"),
  (Icons.church_outlined, "Anto so istorya na Manaoag Church?"),
  (Icons.beach_access_outlined, "Anto ray nayarin gawaen ed Lingayen?"),
];

class StarterQuestions extends StatelessWidget {
  final bool isDark;
  final ValueChanged<String> onPick;

  const StarterQuestions({super.key, required this.isDark, required this.onPick});

  @override
  Widget build(BuildContext context) {
    final textColor = isDark ? const Color(0xFFF3F4FA) : const Color(0xFF14142B);
    final iconColor = isDark ? const Color(0xFFA9AEC8) : const Color(0xFF545A70);
    return Center(
      child: ConstrainedBox(
        // Same width as the centered box above; the icons line up with the box's text.
        constraints: const BoxConstraints(maxWidth: 760),
        child: SizedBox(
          width: double.infinity,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (int i = 0; i < kStarterQuestions.length; i++)
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      key: ValueKey("starter-$i"),
                      borderRadius: BorderRadius.circular(12),
                      onTap: () => onPick(kStarterQuestions[i].$2),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(kStarterQuestions[i].$1, size: 18, color: iconColor),
                            const SizedBox(width: 12),
                            Flexible(
                              child: Text(
                                kStarterQuestions[i].$2,
                                style: TextStyle(
                                  color: textColor,
                                  fontSize: 14.5,
                                  fontFamily: 'Poppins',
                                  height: 1.35,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
