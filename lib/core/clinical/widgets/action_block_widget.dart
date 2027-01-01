import 'package:flutter/material.dart';
import '../models/clinical_response_block.dart';
import '../../theme/design_tokens.dart';

/// Interactive button/trigger component for `ActionBlock` in clinical responses.
class ActionBlockWidget extends StatelessWidget {
  final ActionBlock block;
  final ValueChanged<String>? onActionTriggered;

  const ActionBlockWidget({
    super.key,
    required this.block,
    this.onActionTriggered,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: OutlinedButton.icon(
        onPressed: () {
          if (onActionTriggered != null) {
            onActionTriggered!(block.action);
          }
        },
        icon: Icon(_getActionIcon(block.action), size: 16),
        label: Text(block.label),
        style: OutlinedButton.styleFrom(
          foregroundColor: AppColors.primary,
          side: BorderSide(
            color: isDark ? AppColors.primary.withValues(alpha: 0.5) : AppColors.primary,
          ),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
    );
  }

  IconData _getActionIcon(String action) {
    switch (action.toLowerCase()) {
      case 'confirm':
        return Icons.check_circle_outline_rounded;
      case 'edit':
        return Icons.edit_outlined;
      case 'cancel':
        return Icons.close_rounded;
      case 'navigate':
      case 'charts':
        return Icons.show_chart_rounded;
      case 'export_pdf':
        return Icons.picture_as_pdf_outlined;
      case 'log_vital':
        return Icons.add_circle_outline_rounded;
      case 'reminders':
        return Icons.alarm_rounded;
      default:
        return Icons.arrow_forward_rounded;
    }
  }
}

