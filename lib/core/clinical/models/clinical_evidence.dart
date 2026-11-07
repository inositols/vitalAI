import 'package:equatable/equatable.dart';

/// Represents a verifiable, authoritative clinical evidence source
/// retrieved from organizations such as WHO, NICE, CDC, NIH, AHA, ADA, etc.
class ClinicalEvidence extends Equatable {
  final String id;
  final String title;
  final String organization;
  final DateTime publicationDate;
  final DateTime? lastUpdatedDate;
  final String version;
  final String url;
  final String extractedPassage;
  final List<String> topicKeywords;
  final bool isOutdated;
  final String? conflictingGuidelineNote;
  final double relevanceScore;

  const ClinicalEvidence({
    required this.id,
    required this.title,
    required this.organization,
    required this.publicationDate,
    this.lastUpdatedDate,
    required this.version,
    required this.url,
    required this.extractedPassage,
    this.topicKeywords = const [],
    this.isOutdated = false,
    this.conflictingGuidelineNote,
    this.relevanceScore = 1.0,
  });

  /// Year of the most recent clinical update or publication.
  int get effectiveYear => (lastUpdatedDate ?? publicationDate).year;

  /// Convenience aliases for tests and external API consumers.
  int get year => effectiveYear;
  String get recommendationPassage => extractedPassage;
  String? get conflictExplanation => conflictingGuidelineNote;
  String get guidelineId => id;

  /// Returns true if this guidance is older than 5 years without a recent update.
  bool get isPotentiallyOutdated {
    if (isOutdated) return true;
    final effective = lastUpdatedDate ?? publicationDate;
    final ageInDays = DateTime.now().difference(effective).inDays;
    return ageInDays > 365 * 5;
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'title': title,
      'organization': organization,
      'publicationDate': publicationDate.toIso8601String(),
      'lastUpdatedDate': lastUpdatedDate?.toIso8601String(),
      'version': version,
      'url': url,
      'extractedPassage': extractedPassage,
      'topicKeywords': topicKeywords,
      'isOutdated': isOutdated,
      'conflictingGuidelineNote': conflictingGuidelineNote,
      'relevanceScore': relevanceScore,
    };
  }

  factory ClinicalEvidence.fromJson(Map<String, dynamic> json) {
    return ClinicalEvidence(
      id: json['id'] as String,
      title: json['title'] as String,
      organization: json['organization'] as String,
      publicationDate: DateTime.parse(json['publicationDate'] as String),
      lastUpdatedDate: json['lastUpdatedDate'] != null
          ? DateTime.parse(json['lastUpdatedDate'] as String)
          : null,
      version: (json['version'] as String?) ?? '1.0',
      url: json['url'] as String,
      extractedPassage: json['extractedPassage'] as String,
      topicKeywords: (json['topicKeywords'] as List<dynamic>?)
              ?.map((e) => e.toString())
              .toList() ??
          const [],
      isOutdated: (json['isOutdated'] as bool?) ?? false,
      conflictingGuidelineNote: json['conflictingGuidelineNote'] as String?,
      relevanceScore: (json['relevanceScore'] as num?)?.toDouble() ?? 1.0,
    );
  }

  ClinicalEvidence copyWith({
    String? id,
    String? title,
    String? organization,
    DateTime? publicationDate,
    DateTime? lastUpdatedDate,
    String? version,
    String? url,
    String? extractedPassage,
    List<String>? topicKeywords,
    bool? isOutdated,
    String? conflictingGuidelineNote,
    double? relevanceScore,
  }) {
    return ClinicalEvidence(
      id: id ?? this.id,
      title: title ?? this.title,
      organization: organization ?? this.organization,
      publicationDate: publicationDate ?? this.publicationDate,
      lastUpdatedDate: lastUpdatedDate ?? this.lastUpdatedDate,
      version: version ?? this.version,
      url: url ?? this.url,
      extractedPassage: extractedPassage ?? this.extractedPassage,
      topicKeywords: topicKeywords ?? this.topicKeywords,
      isOutdated: isOutdated ?? this.isOutdated,
      conflictingGuidelineNote:
          conflictingGuidelineNote ?? this.conflictingGuidelineNote,
      relevanceScore: relevanceScore ?? this.relevanceScore,
    );
  }

  @override
  List<Object?> get props => [
        id,
        title,
        organization,
        publicationDate,
        lastUpdatedDate,
        version,
        url,
        extractedPassage,
        topicKeywords,
        isOutdated,
        conflictingGuidelineNote,
        relevanceScore,
      ];
}
