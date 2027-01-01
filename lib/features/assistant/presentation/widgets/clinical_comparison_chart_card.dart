import 'dart:math' as math;

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import '../../../../core/theme/design_tokens.dart';

/// Clinical Blood Pressure Comparison Chart Card backed strictly by real patient measurements.
/// Displays double-trendline (Recent window vs Prior window) or an insufficient-data state when fewer than 2 readings exist.
class ClinicalComparisonChartCard extends StatelessWidget {
  final String patientName;
  final String latestReading;
  final String latestTimestamp;
  final List<double> currentWeekSystolic;
  final List<double> previousWeekSystolic;
  final List<String> dayLabels;
  final String? clinicalStatusLabel;
  final double? systolicDelta;
  final bool hasEnoughData;

  const ClinicalComparisonChartCard({
    super.key,
    required this.patientName,
    required this.latestReading,
    required this.latestTimestamp,
    this.currentWeekSystolic = const [],
    this.previousWeekSystolic = const [],
    this.dayLabels = const [],
    this.clinicalStatusLabel,
    this.systolicDelta,
    this.hasEnoughData = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final allPoints = [...currentWeekSystolic, ...previousWeekSystolic];

    final double minY = allPoints.isNotEmpty
        ? (allPoints.reduce(math.min) - 15).clamp(40.0, 120.0)
        : 60.0;
    final double maxY = allPoints.isNotEmpty
        ? (allPoints.reduce(math.max) + 15).clamp(140.0, 260.0)
        : 180.0;

    final maxLen = math.max(currentWeekSystolic.length, previousWeekSystolic.length);

    return Container(
      margin: const EdgeInsets.symmetric(vertical: 8),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? AppColors.darkSurface : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? AppColors.darkBorder : AppColors.lightBorder,
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.03),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Row
          Row(
            children: [
              const Icon(Icons.show_chart_rounded, color: AppColors.primary, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Blood Pressure Trend — $patientName',
                  overflow: TextOverflow.ellipsis,
                  style: AppTypography.titleMedium(
                    color: isDark ? Colors.white : AppColors.secondary,
                  ),
                ),
              ),
              if (clinicalStatusLabel != null && clinicalStatusLabel!.isNotEmpty)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    clinicalStatusLabel!,
                    style: const TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: AppColors.primary,
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 12),

          if (!hasEnoughData || currentWeekSystolic.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: isDark ? AppColors.darkContainer : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: isDark ? AppColors.darkBorder : const Color(0xFFE2E8F0),
                ),
              ),
              child: Text(
                'At least 2 recorded blood pressure measurements are required to compare trend periods for $patientName without synthetic interpolation.',
                style: AppTypography.bodySmall(
                  color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
                ),
              ),
            )
          else ...[
            // Legend Row
            Row(
              children: [
                _buildLegendItem(
                  color: AppColors.primary,
                  label: 'Recent Period',
                  isDark: isDark,
                ),
                if (previousWeekSystolic.isNotEmpty) ...[
                  const SizedBox(width: 16),
                  _buildLegendItem(
                    color: const Color(0xFF94A3B8),
                    label: 'Prior Baseline',
                    isDark: isDark,
                  ),
                ],
                if (systolicDelta != null) ...[
                  const Spacer(),
                  Text(
                    '${systolicDelta! >= 0 ? '+' : ''}${systolicDelta!.toStringAsFixed(0)} mmHg',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: systolicDelta! > 5
                          ? AppColors.error
                          : (systolicDelta! < -3 ? AppColors.success : AppColors.primary),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 16),

            // FlChart Line Chart
            SizedBox(
              height: 180,
              child: LineChart(
                LineChartData(
                  gridData: FlGridData(
                    show: true,
                    drawVerticalLine: false,
                    horizontalInterval: 30,
                    getDrawingHorizontalLine: (val) => FlLine(
                      color: isDark ? Colors.white10 : const Color(0xFFF1F5F9),
                      strokeWidth: 1,
                    ),
                  ),
                  titlesData: FlTitlesData(
                    rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        interval: 30,
                        reservedSize: 32,
                        getTitlesWidget: (val, meta) => Text(
                          val.toInt().toString(),
                          style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10),
                        ),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        interval: 1,
                        getTitlesWidget: (val, meta) {
                          final idx = val.toInt();
                          if (idx >= 0 && idx < dayLabels.length) {
                            return Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                dayLabels[idx],
                                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10),
                              ),
                            );
                          }
                          if (idx >= 0 && idx < maxLen) {
                            return Padding(
                              padding: const EdgeInsets.only(top: 6),
                              child: Text(
                                '#${idx + 1}',
                                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 10),
                              ),
                            );
                          }
                          return const SizedBox();
                        },
                      ),
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  minY: minY,
                  maxY: maxY,
                  lineBarsData: [
                    LineChartBarData(
                      spots: [
                        for (int i = 0; i < currentWeekSystolic.length; i++)
                          FlSpot(i.toDouble(), currentWeekSystolic[i]),
                      ],
                      isCurved: currentWeekSystolic.length > 2,
                      color: AppColors.primary,
                      barWidth: 2.5,
                      isStrokeCapRound: true,
                      dotData: FlDotData(
                        show: true,
                        getDotPainter: (spot, percent, barData, index) {
                          return FlDotCirclePainter(
                            radius: 3,
                            color: Colors.white,
                            strokeWidth: 2,
                            strokeColor: AppColors.primary,
                          );
                        },
                      ),
                    ),
                    if (previousWeekSystolic.isNotEmpty)
                      LineChartBarData(
                        spots: [
                          for (int i = 0; i < previousWeekSystolic.length; i++)
                            FlSpot(i.toDouble(), previousWeekSystolic[i]),
                        ],
                        isCurved: previousWeekSystolic.length > 2,
                        color: const Color(0xFF94A3B8),
                        barWidth: 2,
                        isStrokeCapRound: true,
                        dotData: FlDotData(
                          show: true,
                          getDotPainter: (spot, percent, barData, index) {
                            return FlDotCirclePainter(
                              radius: 2.5,
                              color: Colors.white,
                              strokeWidth: 1.5,
                              strokeColor: const Color(0xFF94A3B8),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 14),

          // Latest Reading Bottom Strip
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isDark ? AppColors.darkContainer : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Latest Reading',
                      style: AppTypography.labelSmall(
                        color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      latestReading,
                      style: AppTypography.titleMedium(
                        color: isDark ? Colors.white : AppColors.secondary,
                      ),
                    ),
                  ],
                ),
                Text(
                  latestTimestamp,
                  style: AppTypography.bodySmall(
                    color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLegendItem({
    required Color color,
    required String label,
    required bool isDark,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 6),
        Text(
          label,
          style: AppTypography.bodySmall(
            color: isDark ? AppColors.darkTextSecondary : AppColors.lightTextSecondary,
          ),
        ),
      ],
    );
  }
}
