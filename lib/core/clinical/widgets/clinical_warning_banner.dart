import 'package:flutter/material.dart';
import '../models/clinical_response_block.dart';

/// Clinical Safety Escalation & Warning Banner.
class ClinicalWarningBanner extends StatelessWidget {
  final WarningBlock block;

  const ClinicalWarningBanner({
    super.key,
    required this.block,
  });

  @override
  Widget build(BuildContext context) {
    final isEmergency = block.isEmergency;
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final bgColor = isEmergency
        ? (isDark ? const Color(0xFF450A0A) : const Color(0xFFFEF2F2))
        : (isDark ? const Color(0xFF451A03) : const Color(0xFFFFFBEB));

    final borderColor = isEmergency
        ? const Color(0xFFEF4444)
        : const Color(0xFFF59E0B);

    final textColor = isEmergency
        ? (isDark ? const Color(0xFFFCA5A5) : const Color(0xFF991B1B))
        : (isDark ? const Color(0xFFFDE68A) : const Color(0xFF92400E));

    final iconColor = isEmergency
        ? const Color(0xFFDC2626)
        : const Color(0xFFD97706);

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor, width: 1.5),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(
            isEmergency ? Icons.emergency_rounded : Icons.warning_amber_rounded,
            color: iconColor,
            size: 24,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  block.title.toUpperCase(),
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.5,
                    color: textColor,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  block.message,
                  style: TextStyle(
                    fontSize: 13,
                    color: isDark ? Colors.white : const Color(0xFF1E293B),
                    height: 1.35,
                  ),
                ),
                if (block.actionRequired != null && block.actionRequired!.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: isEmergency ? const Color(0xFFDC2626) : const Color(0xFFD97706),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      block.actionRequired!,
                      style: const TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ],
                if (block.actionSteps.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  ...block.actionSteps.map((step) => Padding(
                    padding: const EdgeInsets.only(bottom: 3.0),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('• ', style: TextStyle(color: textColor, fontWeight: FontWeight.bold)),
                        Expanded(
                          child: Text(
                            step,
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark ? Colors.white70 : const Color(0xFF334155),
                            ),
                          ),
                        ),
                      ],
                    ),
                  )),
                ],
                if (isEmergency) ...[
                  const SizedBox(height: 10),
                  ElevatedButton.icon(
                    onPressed: () {},
                    icon: const Icon(Icons.phone_in_talk_rounded, size: 14, color: Colors.white),
                    label: const Text('Call 911 Now', style: TextStyle(color: Colors.white, fontSize: 12, fontWeight: FontWeight.bold)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFDC2626),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      minimumSize: Size.zero,
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}
