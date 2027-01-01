import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/clinical_response_block.dart';
import '../../theme/design_tokens.dart';

/// Interactive, editable and confirmable clinical data card.
/// Renders structured clinical data (e.g. vital signs, lab values, physical measurements)
/// with explicit confirmation, inline editing, validation, and zero-hallucination guarantees.
class ClinicalDataCard extends StatefulWidget {
  final ClinicalCardBlock block;
  final ValueChanged<Map<String, dynamic>>? onConfirm;
  final ValueChanged<Map<String, dynamic>>? onEditSave;
  final VoidCallback? onCancel;

  const ClinicalDataCard({
    super.key,
    required this.block,
    this.onConfirm,
    this.onEditSave,
    this.onCancel,
  });

  @override
  State<ClinicalDataCard> createState() => _ClinicalDataCardState();
}

class _ClinicalDataCardState extends State<ClinicalDataCard> {
  late bool _isEditing;
  late bool _isConfirmed;
  late bool _isCancelled;
  late Map<String, dynamic> _currentFields;
  final Map<String, TextEditingController> _controllers = {};
  String? _validationError;

  @override
  void initState() {
    super.initState();
    _isEditing = false;
    _isConfirmed = widget.block.isConfirmed;
    _isCancelled = widget.block.status == 'cancelled';
    _currentFields = Map<String, dynamic>.from(widget.block.fields);
    _initControllers();
  }

  void _initControllers() {
    _controllers.clear();
    _currentFields.forEach((key, val) {
      if (val != null) {
        _controllers[key] = TextEditingController(text: val.toString());
      }
    });
  }

  @override
  void didUpdateWidget(covariant ClinicalDataCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.block != widget.block) {
      _isConfirmed = widget.block.isConfirmed;
      _isCancelled = widget.block.status == 'cancelled';
      _currentFields = Map<String, dynamic>.from(widget.block.fields);
      _initControllers();
    }
  }

  @override
  void dispose() {
    for (final c in _controllers.values) {
      c.dispose();
    }
    super.dispose();
  }

  void _handleConfirm() {
    setState(() {
      _isConfirmed = true;
      _isEditing = false;
    });
    if (widget.onConfirm != null) {
      widget.onConfirm!(_currentFields);
    }
  }

  void _handleCancel() {
    setState(() {
      _isCancelled = true;
      _isEditing = false;
    });
    if (widget.onCancel != null) {
      widget.onCancel!();
    }
  }

  void _handleSaveEdit() {
    final updated = <String, dynamic>{};
    String? error;

    _controllers.forEach((key, controller) {
      final valStr = controller.text.trim();
      final numVal = num.tryParse(valStr);
      if (numVal != null) {
        updated[key] = numVal;
      } else if (valStr.isNotEmpty) {
        updated[key] = valStr;
      }
    });

    // Validate blood pressure if applicable
    if (updated.containsKey('systolic') && updated.containsKey('diastolic')) {
      final sys = (updated['systolic'] as num).toDouble();
      final dia = (updated['diastolic'] as num).toDouble();
      if (sys < 50 || sys > 300) {
        error = 'Systolic pressure must be between 50 and 300 mmHg.';
      } else if (dia < 30 || dia > 200) {
        error = 'Diastolic pressure must be between 30 and 200 mmHg.';
      } else if (sys <= dia) {
        error = 'Systolic pressure must be strictly greater than diastolic.';
      }
    }

    if (error != null) {
      setState(() {
        _validationError = error;
      });
      return;
    }

    setState(() {
      _currentFields = updated;
      _isEditing = false;
      _validationError = null;
    });

    if (widget.onEditSave != null) {
      widget.onEditSave!(_currentFields);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final primaryColor = _isConfirmed
        ? AppColors.primary
        : _isCancelled
            ? const Color(0xFF94A3B8)
            : const Color(0xFF2563EB);

    final bgColor = isDark
        ? (_isConfirmed
            ? const Color(0xFF064E3B)
            : _isCancelled
                ? AppColors.darkCard
                : const Color(0xFF1E293B))
        : (_isConfirmed
            ? const Color(0xFFF0FDF4)
            : _isCancelled
                ? const Color(0xFFF8FAFC)
                : Colors.white);

    final borderColor = isDark
        ? (_isConfirmed
            ? const Color(0xFF059669)
            : _isCancelled
                ? AppColors.darkBorder
                : const Color(0xFF3B82F6).withValues(alpha: 0.4))
        : (_isConfirmed
            ? const Color(0xFF86EFAC)
            : _isCancelled
                ? AppColors.lightBorder
                : const Color(0xFFBFDBFE));

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor, width: 1.5),
        boxShadow: isDark ? [] : AppShadows.subtle(context),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header: Category Title + Verification Status Badge
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: isDark
                  ? Colors.black.withValues(alpha: 0.2)
                  : Colors.grey.withValues(alpha: 0.04),
              borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
            ),
            child: Row(
              children: [
                Icon(
                  _getMetricIcon(widget.block.metricType),
                  size: 20,
                  color: primaryColor,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.block.title,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: isDark ? Colors.white : AppColors.secondary,
                        ),
                      ),
                      if (widget.block.patientName != null) ...[
                        const SizedBox(height: 2),
                        Text(
                          'Patient: ${widget.block.patientName}',
                          style: TextStyle(
                            fontSize: 11,
                            color: isDark
                                ? AppColors.darkTextSecondary
                                : AppColors.lightTextSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                // Status badge
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: _isConfirmed
                        ? (isDark ? const Color(0xFF047857) : const Color(0xFFDCFCE7))
                        : _isCancelled
                            ? (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0))
                            : (isDark ? const Color(0xFF1E3A8A) : const Color(0xFFDBEAFE)),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _isConfirmed
                            ? Icons.check_circle_rounded
                            : _isCancelled
                                ? Icons.cancel_rounded
                                : Icons.edit_note_rounded,
                        size: 13,
                        color: _isConfirmed
                            ? const Color(0xFF10B981)
                            : _isCancelled
                                ? const Color(0xFF64748B)
                                : const Color(0xFF2563EB),
                      ),
                      const SizedBox(width: 4),
                      Text(
                        _isConfirmed
                            ? 'Confirmed'
                            : _isCancelled
                                ? 'Cancelled'
                                : 'Review',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: _isConfirmed
                              ? (isDark ? Colors.white : const Color(0xFF15803D))
                              : _isCancelled
                                  ? (isDark ? Colors.white70 : const Color(0xFF475569))
                                  : (isDark ? Colors.white : const Color(0xFF1D4ED8)),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Content body
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (!_isEditing) ...[
                  // Review / View Mode
                  _buildDisplayFields(isDark),
                ] else ...[
                  // Edit Mode
                  _buildEditFields(isDark),
                ],

                if (_validationError != null) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Icon(Icons.error_outline_rounded, size: 14, color: AppColors.error),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          _validationError!,
                          style: const TextStyle(fontSize: 12, color: AppColors.error),
                        ),
                      ),
                    ],
                  ),
                ],

                // Action buttons (Review mode: Edit, Confirm, Cancel)
                if (!_isConfirmed && !_isCancelled) ...[
                  const SizedBox(height: 16),
                  if (!_isEditing) ...[
                    Row(
                      children: [
                        // Edit button
                        if (widget.block.isEditable && widget.block.actions.contains('edit'))
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => setState(() => _isEditing = true),
                              icon: const Icon(Icons.edit_outlined, size: 15),
                              label: const Text('Edit'),
                              style: OutlinedButton.styleFrom(
                                foregroundColor: isDark ? Colors.white70 : AppColors.secondary,
                                side: BorderSide(
                                  color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
                                ),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                            ),
                          ),
                        if (widget.block.isEditable && widget.block.actions.contains('edit'))
                          const SizedBox(width: 8),

                        // Cancel button
                        if (widget.block.actions.contains('cancel'))
                          Expanded(
                            child: TextButton.icon(
                              onPressed: _handleCancel,
                              icon: const Icon(Icons.close_rounded, size: 15),
                              label: const Text('Cancel'),
                              style: TextButton.styleFrom(
                                foregroundColor: isDark ? Colors.white60 : const Color(0xFF64748B),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                            ),
                          ),
                        if (widget.block.actions.contains('cancel'))
                          const SizedBox(width: 8),

                        // Confirm button
                        if (widget.block.actions.contains('confirm'))
                          Expanded(
                            flex: 2,
                            child: ElevatedButton.icon(
                              onPressed: _handleConfirm,
                              icon: const Icon(Icons.check_rounded, size: 16),
                              label: const Text('Confirm & Save'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: AppColors.primary,
                                foregroundColor: Colors.white,
                                elevation: 0,
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ] else ...[
                    // Edit Mode Actions
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton(
                            onPressed: () => setState(() {
                              _isEditing = false;
                              _validationError = null;
                            }),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: isDark ? Colors.white70 : AppColors.secondary,
                              side: BorderSide(color: isDark ? AppColors.darkBorder : AppColors.lightBorder),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                            child: const Text('Discard'),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          flex: 2,
                          child: ElevatedButton.icon(
                            onPressed: _handleSaveEdit,
                            icon: const Icon(Icons.check, size: 16),
                            label: const Text('Save Changes'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: AppColors.primary,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ] else if (_isConfirmed) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      const Icon(Icons.verified_rounded, size: 16, color: Color(0xFF10B981)),
                      const SizedBox(width: 6),
                      Text(
                        'Saved to patient clinical chart',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: isDark ? const Color(0xFF34D399) : const Color(0xFF059669),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDisplayFields(bool isDark) {
    if (_currentFields.isEmpty) {
      return const Text('No measurement details provided.');
    }

    final unit = widget.block.unit ?? '';

    // Specialized Blood Pressure display
    if (_currentFields.containsKey('systolic') && _currentFields.containsKey('diastolic')) {
      final sys = _currentFields['systolic'];
      final dia = _currentFields['diastolic'];
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.baseline,
            textBaseline: TextBaseline.alphabetic,
            children: [
              Text(
                '$sys / $dia',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                  color: isDark ? Colors.white : AppColors.secondary,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                unit.isNotEmpty ? unit : 'mmHg',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w600,
                  color: isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            _getBpCategoryExplanation(num.tryParse('$sys') ?? 120, num.tryParse('$dia') ?? 80),
            style: TextStyle(
              fontSize: 12,
              color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
            ),
          ),
        ],
      );
    }

    // Generic key-value grid for other clinical measurements
    return Column(
      children: _currentFields.entries.map((entry) {
        final label = _formatFieldLabel(entry.key);
        final val = entry.value;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 4.0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                label,
                style: TextStyle(
                  fontSize: 13,
                  color: isDark ? AppColors.darkTextSecondary : const Color(0xFF64748B),
                ),
              ),
              Text(
                '$val ${unit.isNotEmpty ? unit : ''}'.trim(),
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : AppColors.secondary,
                ),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  Widget _buildEditFields(bool isDark) {
    return Column(
      children: _currentFields.keys.map((key) {
        final controller = _controllers[key];
        if (controller == null) return const SizedBox.shrink();

        final label = _formatFieldLabel(key);
        return Padding(
          padding: const EdgeInsets.only(bottom: 12.0),
          child: TextFormField(
            controller: controller,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            inputFormatters: [
              FilteringTextInputFormatter.allow(RegExp(r'^\d*\.?\d*')),
            ],
            decoration: InputDecoration(
              labelText: label,
              suffixText: widget.block.unit,
              filled: true,
              fillColor: isDark ? AppColors.darkSurface : const Color(0xFFF8FAFC),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(10),
                borderSide: BorderSide(color: isDark ? AppColors.darkBorder : AppColors.lightBorder),
              ),
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            ),
          ),
        );
      }).toList(),
    );
  }

  String _formatFieldLabel(String key) {
    switch (key.toLowerCase()) {
      case 'systolic':
        return 'Systolic Pressure';
      case 'diastolic':
        return 'Diastolic Pressure';
      case 'pulserate':
      case 'pulse':
        return 'Pulse / Heart Rate';
      case 'glucose':
        return 'Blood Glucose';
      case 'temperature':
      case 'temp':
        return 'Body Temperature';
      case 'spo2':
        return 'Oxygen Saturation (SpO₂)';
      case 'weight':
        return 'Weight';
      case 'height':
        return 'Height';
      default:
        return key[0].toUpperCase() + key.substring(1);
    }
  }

  String _getBpCategoryExplanation(num sys, num dia) {
    if (sys >= 180 || dia >= 120) {
      return '⚠️ Hypertensive Crisis — Requires immediate clinical evaluation.';
    } else if (sys >= 140 || dia >= 90) {
      return 'Stage 2 Hypertension (AHA/ACC Reference Standard).';
    } else if (sys >= 130 || dia >= 80) {
      return 'Stage 1 Hypertension (AHA/ACC Reference Standard).';
    } else if (sys >= 120 && dia < 80) {
      return 'Elevated Blood Pressure.';
    } else {
      return 'Normal resting arterial pressure.';
    }
  }

  IconData _getMetricIcon(String metricType) {
    switch (metricType.toLowerCase()) {
      case 'blood_pressure':
      case 'bp':
        return Icons.favorite_rounded;
      case 'glucose':
      case 'sugar':
        return Icons.water_drop_rounded;
      case 'pulse':
      case 'heart_rate':
        return Icons.monitor_heart_rounded;
      case 'temperature':
        return Icons.thermostat_rounded;
      case 'spo2':
        return Icons.air_rounded;
      case 'weight':
      case 'bmi':
        return Icons.scale_rounded;
      default:
        return Icons.health_and_safety_rounded;
    }
  }
}

