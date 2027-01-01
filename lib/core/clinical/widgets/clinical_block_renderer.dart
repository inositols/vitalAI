import 'package:flutter/material.dart';
import '../models/clinical_response_block.dart';
import 'inline_follow_up_card.dart';
import 'clinical_citation_chip.dart';
import 'clinical_warning_banner.dart';
import 'clinical_data_card.dart';
import 'action_block_widget.dart';
import '../../genui/widgets/genui_formatted_text.dart';
import '../../theme/design_tokens.dart';

/// Dynamic clinical block renderer that renders ordered response blocks
/// with inline follow-up questions, warnings, citations, editable clinical cards, and summaries.
class ClinicalBlockRenderer extends StatelessWidget {
  final List<ClinicalResponseBlock> blocks;
  final List<CitationBlock> citations;
  final TextStyle? baseTextStyle;
  final Function(String questionId, dynamic answer)? onFollowUpAnswered;
  final Function(String cardId, Map<String, dynamic> fields)? onClinicalCardConfirmed;
  final Function(String cardId, Map<String, dynamic> fields)? onClinicalCardEditSaved;
  final Function(String cardId)? onClinicalCardCancelled;
  final Function(String action, Map<String, dynamic>? parameters)? onActionTriggered;

  const ClinicalBlockRenderer({
    super.key,
    required this.blocks,
    this.citations = const [],
    this.baseTextStyle,
    this.onFollowUpAnswered,
    this.onClinicalCardConfirmed,
    this.onClinicalCardEditSaved,
    this.onClinicalCardCancelled,
    this.onActionTriggered,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // 1. Render all structured blocks in their exact chronological order
        ...blocks.map((block) {
          switch (block.type) {
            case ClinicalBlockType.text:
              final textBlock = block as TextBlock;
              if (textBlock.content.trim().isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(bottom: 6.0),
                child: GenUiFormattedText(
                  text: textBlock.content,
                  baseStyle: baseTextStyle ??
                      TextStyle(
                        fontSize: 14.5,
                        color: isDark ? Colors.white : AppColors.secondary,
                        height: 1.5,
                      ),
                ),
              );

            case ClinicalBlockType.followUp:
              final followUp = block as FollowUpBlock;
              return InlineFollowUpCard(
                block: followUp,
                onAnswerSubmitted: (val) {
                  if (onFollowUpAnswered != null) {
                    onFollowUpAnswered!(followUp.id, val);
                  }
                },
              );

            case ClinicalBlockType.clinicalCard:
              final card = block as ClinicalCardBlock;
              return ClinicalDataCard(
                block: card,
                onConfirm: (fields) {
                  if (onClinicalCardConfirmed != null) {
                    onClinicalCardConfirmed!(card.cardId, fields);
                  }
                },
                onEditSave: (fields) {
                  if (onClinicalCardEditSaved != null) {
                    onClinicalCardEditSaved!(card.cardId, fields);
                  }
                },
                onCancel: () {
                  if (onClinicalCardCancelled != null) {
                    onClinicalCardCancelled!(card.cardId);
                  }
                },
              );

            case ClinicalBlockType.action:
              final actionBlock = block as ActionBlock;
              return ActionBlockWidget(
                block: actionBlock,
                onActionTriggered: (action) {
                  if (onActionTriggered != null) {
                    onActionTriggered!(action, actionBlock.parameters);
                  }
                },
              );

            case ClinicalBlockType.citation:
              final citation = block as CitationBlock;
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 4.0),
                child: ClinicalCitationChip(citation: citation),
              );

            case ClinicalBlockType.warning:
              final warning = block as WarningBlock;
              return ClinicalWarningBanner(block: warning);

            case ClinicalBlockType.evidenceSummary:
              final evidence = block as EvidenceSummaryBlock;
              return _buildEvidenceSummaryCard(evidence, isDark);

            case ClinicalBlockType.clinicalSummary:
              final summary = block as ClinicalSummaryBlock;
              return _buildClinicalSummaryCard(summary, isDark);
          }
        }),

        // 2. Trailing verified citations row if response has citations not embedded as blocks
        if (citations.isNotEmpty && !blocks.any((b) => b is CitationBlock)) ...[
          const SizedBox(height: 10),
          const Divider(height: 1),
          const SizedBox(height: 8),
          Row(
            children: [
              const Icon(Icons.verified_user_outlined, size: 13, color: AppColors.primary),
              const SizedBox(width: 5),
              Text(
                'Clinical Guidelines & Sources:',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: citations.map((c) => ClinicalCitationChip(citation: c)).toList(),
          ),
        ],
      ],
    );
  }

  Widget _buildEvidenceSummaryCard(EvidenceSummaryBlock block, bool isDark) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : const Color(0xFFF1F5F9),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.menu_book_rounded, size: 16, color: AppColors.primary),
              const SizedBox(width: 8),
              Text(
                block.title,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : AppColors.secondary,
                ),
              ),
              const Spacer(),
              if (block.freshnessStatus != null)
                Text(
                  block.freshnessStatus!,
                  style: const TextStyle(fontSize: 11, color: Color(0xFF16A34A), fontWeight: FontWeight.w600),
                ),
            ],
          ),
          if (block.sources.isNotEmpty) ...[
            const SizedBox(height: 6),
            ...block.sources.map((s) => Padding(
                  padding: const EdgeInsets.only(bottom: 2.0),
                  child: Row(
                    children: [
                      const Icon(Icons.check, size: 12, color: AppColors.primary),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          s,
                          style: TextStyle(
                            fontSize: 12,
                            color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155),
                          ),
                        ),
                      ),
                    ],
                  ),
                )),
          ],
          if (block.discrepancyNote != null) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF3B240B) : const Color(0xFFFEF3C7),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.info_outline_rounded, size: 14, color: Color(0xFFB45309)),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      block.discrepancyNote!,
                      style: TextStyle(
                        fontSize: 11.5,
                        color: isDark ? const Color(0xFFFDE68A) : const Color(0xFF92400E),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildClinicalSummaryCard(ClinicalSummaryBlock block, bool isDark) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCard : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : AppColors.subtleTealBorder,
          width: 1.2,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.assignment_outlined, size: 18, color: AppColors.primary),
              const SizedBox(width: 8),
              Text(
                block.patientName != null
                    ? 'Clinical Assessment: ${block.patientName}'
                    : 'Clinical Assessment',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: isDark ? Colors.white : AppColors.secondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            block.assessment,
            style: TextStyle(
              fontSize: 13,
              color: isDark ? Colors.white70 : const Color(0xFF334155),
              height: 1.35,
            ),
          ),
          if (block.considerations.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Text(
              'Clinical Considerations:',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 4),
            ...block.considerations.map((c) => Padding(
                  padding: const EdgeInsets.only(bottom: 2.0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('• ', style: TextStyle(fontWeight: FontWeight.bold)),
                      Expanded(child: Text(c, style: const TextStyle(fontSize: 12))),
                    ],
                  ),
                )),
          ],
          if (block.nextSteps.isNotEmpty) ...[
            const SizedBox(height: 10),
            const Text(
              'Recommended Next Steps:',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: AppColors.primary),
            ),
            const SizedBox(height: 4),
            ...block.nextSteps.map((s) => Padding(
                  padding: const EdgeInsets.only(bottom: 2.0),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.arrow_right_rounded, size: 16, color: AppColors.primary),
                      Expanded(child: Text(s, style: const TextStyle(fontSize: 12))),
                    ],
                  ),
                )),
          ],
        ],
      ),
    );
  }
}

