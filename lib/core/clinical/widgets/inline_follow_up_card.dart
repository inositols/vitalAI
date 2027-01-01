import 'package:flutter/material.dart';
import '../models/clinical_response_block.dart';
import '../../theme/design_tokens.dart';

/// Interactive inline follow-up question card that renders naturally within the AI response flow.
class InlineFollowUpCard extends StatefulWidget {
  final FollowUpBlock block;
  final ValueChanged<dynamic> onAnswerSubmitted;

  const InlineFollowUpCard({
    super.key,
    required this.block,
    required this.onAnswerSubmitted,
  });

  @override
  State<InlineFollowUpCard> createState() => _InlineFollowUpCardState();
}

class _InlineFollowUpCardState extends State<InlineFollowUpCard> {
  dynamic _selectedOption;
  final Set<String> _multiSelections = {};
  final TextEditingController _textController = TextEditingController();
  bool _isEditing = false;

  @override
  void initState() {
    super.initState();
    if (widget.block.isAnswered && widget.block.answeredValue != null) {
      _selectedOption = widget.block.answeredValue;
      if (widget.block.answeredValue is List) {
        _multiSelections.addAll(
          (widget.block.answeredValue as List).map((e) => e.toString()),
        );
      } else {
        _textController.text = widget.block.answeredValue.toString();
      }
    }
  }

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  void _submitAnswer(dynamic value) {
    setState(() {
      _isEditing = false;
      _selectedOption = value;
    });
    widget.onAnswerSubmitted(value);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isAnswered = (_selectedOption != null || widget.block.isAnswered) && !_isEditing;

    if (isAnswered) {
      return _buildAnsweredState(isDark);
    }

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkCard : const Color(0xFFF0FDF4),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? AppColors.primary.withValues(alpha: 0.4) : const Color(0xFF86EFAC),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: AppColors.primary.withValues(alpha: 0.05),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Header: Badge + Question
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: AppColors.primary,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.help_outline_rounded, size: 12, color: Colors.white),
                    SizedBox(width: 4),
                    Text(
                      'CLINICAL FOLLOW-UP',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              if (!widget.block.required)
                Text(
                  'Optional',
                  style: TextStyle(
                    fontSize: 11,
                    color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
                  ),
                ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            widget.block.question,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: isDark ? Colors.white : const Color(0xFF0F172A),
              height: 1.35,
            ),
          ),
          if (widget.block.description != null && widget.block.description!.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              widget.block.description!,
              style: TextStyle(
                fontSize: 12,
                color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
                height: 1.3,
              ),
            ),
          ],
          const SizedBox(height: 12),
          // Interactive Input Content
          _buildInputControl(isDark),
        ],
      ),
    );
  }

  Widget _buildAnsweredState(bool isDark) {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF132A24) : const Color(0xFFF0FDF4),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: const Color(0xFF22C55E).withValues(alpha: 0.6),
          width: 1.0,
        ),
      ),
      child: Row(
        children: [
          const Icon(Icons.check_circle_rounded, color: Color(0xFF16A34A), size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  widget.block.question,
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  'Answered: ${_formatAnswerValue(_selectedOption)}',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white : const Color(0xFF14532D),
                  ),
                ),
              ],
            ),
          ),
          TextButton(
            onPressed: () => setState(() => _isEditing = true),
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('Edit', style: TextStyle(fontSize: 12, color: AppColors.primary)),
          ),
        ],
      ),
    );
  }

  String _formatAnswerValue(dynamic val) {
    if (val == null) return 'None';
    if (val is List) return val.join(', ');
    return val.toString();
  }

  Widget _buildInputControl(bool isDark) {
    switch (widget.block.inputType.toLowerCase()) {
      case 'multi_choice':
      case 'multiselect':
        return _buildMultiChoiceChips(isDark);

      case 'numeric':
      case 'number':
        return _buildNumericInput(isDark);

      case 'free_text':
      case 'text':
        return _buildFreeTextInput(isDark);

      case 'single_choice':
      default:
        return _buildSingleChoiceChips(isDark);
    }
  }

  Widget _buildSingleChoiceChips(bool isDark) {
    final opts = widget.block.options.isNotEmpty
        ? widget.block.options
        : ['Less than 24 hours', 'Several days', 'Several weeks', 'Not sure'];

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: opts.map((opt) {
        final isSelected = _selectedOption == opt;
        return InkWell(
          onTap: () => _submitAnswer(opt),
          borderRadius: BorderRadius.circular(20),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: isSelected
                  ? AppColors.primary
                  : (isDark ? AppColors.darkSurface : Colors.white),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                color: isSelected
                    ? AppColors.primary
                    : (isDark ? AppColors.darkBorder : AppColors.subtleTealBorder),
              ),
            ),
            child: Text(
              opt,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: isSelected ? FontWeight.w600 : FontWeight.normal,
                color: isSelected
                    ? Colors.white
                    : (isDark ? Colors.white : AppColors.secondary),
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  Widget _buildMultiChoiceChips(bool isDark) {
    final opts = widget.block.options.isNotEmpty
        ? widget.block.options
        : ['Option 1', 'Option 2', 'Option 3'];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: opts.map((opt) {
            final isSelected = _multiSelections.contains(opt);
            return FilterChip(
              label: Text(opt),
              selected: isSelected,
              onSelected: (selected) {
                setState(() {
                  if (selected) {
                    _multiSelections.add(opt);
                  } else {
                    _multiSelections.remove(opt);
                  }
                });
              },
              selectedColor: AppColors.primary.withValues(alpha: 0.2),
              checkmarkColor: AppColors.primary,
              backgroundColor: isDark ? AppColors.darkSurface : Colors.white,
            );
          }).toList(),
        ),
        const SizedBox(height: 10),
        ElevatedButton(
          onPressed: _multiSelections.isNotEmpty
              ? () => _submitAnswer(_multiSelections.toList())
              : null,
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          child: const Text('Confirm Selection', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
        ),
      ],
    );
  }

  Widget _buildNumericInput(bool isDark) {
    return Row(
      children: [
        Expanded(
          child: Container(
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkSurface : Colors.white,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
              ),
            ),
            child: TextField(
              controller: _textController,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                hintText: 'Enter numeric value...',
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.symmetric(vertical: 10),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),
        ElevatedButton(
          onPressed: () {
            final val = double.tryParse(_textController.text.trim()) ??
                int.tryParse(_textController.text.trim());
            if (val != null) _submitAnswer(val);
          },
          style: ElevatedButton.styleFrom(
            backgroundColor: AppColors.primary,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
          child: const Text('Submit', style: TextStyle(fontSize: 12)),
        ),
      ],
    );
  }

  Widget _buildFreeTextInput(bool isDark) {
    return Row(
      children: [
        Expanded(
          child: Container(
            height: 42,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkSurface : Colors.white,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
              ),
            ),
            child: TextField(
              controller: _textController,
              decoration: const InputDecoration(
                hintText: 'Type your answer...',
                border: InputBorder.none,
                isDense: true,
                contentPadding: EdgeInsets.symmetric(vertical: 10),
              ),
              onSubmitted: (val) {
                if (val.trim().isNotEmpty) _submitAnswer(val.trim());
              },
            ),
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          icon: const Icon(Icons.send_rounded, color: AppColors.primary, size: 20),
          onPressed: () {
            final val = _textController.text.trim();
            if (val.isNotEmpty) _submitAnswer(val);
          },
        ),
      ],
    );
  }
}

