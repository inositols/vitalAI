import 'package:flutter/material.dart';
import 'genui_parser.dart';
import 'builders/genui_widget_builder.dart';
import 'widgets/genui_formatted_text.dart';
import '../clinical/models/clinical_response_block.dart';
import '../clinical/widgets/clinical_block_renderer.dart';
import '../theme/design_tokens.dart';

/// Dynamic Generative UI Renderer widget that parses AI structured responses and composes pre-built Flutter widgets
/// with support for inline follow-up questions, clinical warnings, and citations.
class GenUiRenderer extends StatelessWidget {
  final String content;
  final TextStyle? textStyle;
  final Function(String questionId, dynamic answer)? onFollowUpAnswered;
  final Function(String cardId, Map<String, dynamic> fields)? onClinicalCardConfirmed;
  final Function(String cardId, Map<String, dynamic> fields)? onClinicalCardEditSaved;
  final Function(String cardId)? onClinicalCardCancelled;
  final Function(String action, Map<String, dynamic>? parameters)? onActionTriggered;

  const GenUiRenderer({
    super.key,
    required this.content,
    this.textStyle,
    this.onFollowUpAnswered,
    this.onClinicalCardConfirmed,
    this.onClinicalCardEditSaved,
    this.onClinicalCardCancelled,
    this.onActionTriggered,
  });

  @override
  Widget build(BuildContext context) {
    final structured = GenUiParser.parseClinicalBlocks(content);
    final hasInlineBlocks = structured.blocks.length > 1 ||
        structured.blocks.any((b) => b.type != ClinicalBlockType.text);

    final components = GenUiParser.parseComponents(content);
    final cleanText = GenUiParser.cleanText(content);

    final disableAnimations = MediaQuery.maybeOf(context)?.disableAnimations ?? false;

    return Semantics(
      container: true,
      label: 'AI clinical response with interactive content',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // If response has structured inline clinical blocks (e.g. inline follow-ups, citations, warnings)
          if (hasInlineBlocks)
            ClinicalBlockRenderer(
              blocks: structured.blocks,
              citations: structured.citations,
              baseTextStyle: textStyle,
              onFollowUpAnswered: onFollowUpAnswered,
              onClinicalCardConfirmed: onClinicalCardConfirmed,
              onClinicalCardEditSaved: onClinicalCardEditSaved,
              onClinicalCardCancelled: onClinicalCardCancelled,
              onActionTriggered: onActionTriggered,
            )
          else if (cleanText.isNotEmpty)
            SizedBox(
              width: double.infinity,
              child: GenUiFormattedText(
                text: cleanText,
                baseStyle: textStyle,
              ),
            ),

          // Render legacy GenUI component cards if present and not already part of clinical blocks
          if (components.isNotEmpty) ...[
            const SizedBox(height: 10),
            ...List.generate(components.length, (index) {
              final model = components[index];
              return SizedBox(
                width: double.infinity,
                child: TweenAnimationBuilder<double>(
                  key: ValueKey('${model.type}_$index'),
                  tween: Tween<double>(begin: disableAnimations ? 1.0 : 0.0, end: 1.0),
                  duration: disableAnimations
                      ? Duration.zero
                      : Duration(milliseconds: 320 + (index * 100)),
                  curve: AppMotion.easeOutCubic,
                  builder: (ctx, opacity, child) {
                    if (disableAnimations) return child!;
                    return Opacity(
                      opacity: opacity,
                      child: Transform.translate(
                        offset: Offset(0, (1 - opacity) * 12),
                        child: child,
                      ),
                    );
                  },
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 8.0),
                    child: GenUiWidgetBuilder.build(
                      context,
                      model,
                      onActionTriggered: onActionTriggered,
                    ),
                  ),
                ),
              );
            }),
          ],
        ],
      ),
    );
  }
}


