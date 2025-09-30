// =============================================================
// FILE: lib/models/job_details.dart
// =============================================================

class JobDetails {
  final String id;
  final String title;
  final String category;
  final String time;          // e.g. "Full-time" or post time string
  final String country;
  final String location;
  final String expInYears;    // e.g. "2-4 years"
  final String publishStatus; // "open" / "close"
  final int vacancies;
  final String salary;        // keep as string to accept "₹10–15 LPA" etc.
  final String type;          // e.g. "Onsite/Remote/Hybrid"
  final String industry;
  final String updatedAt;
  final String createdAt;

  const JobDetails({
    required this.id,
    required this.title,
    required this.category,
    required this.time,
    required this.country,
    required this.location,
    required this.expInYears,
    required this.publishStatus,
    required this.vacancies,
    required this.salary,
    required this.type,
    required this.industry,
    required this.updatedAt,
    required this.createdAt,
  });

  // safe parsers
  static String _s(dynamic v) => v?.toString() ?? '';
  static int _i(dynamic v) {
    if (v == null) return 0;
    if (v is int) return v;
    if (v is double) return v.round();
    return int.tryParse(v.toString()) ?? 0;
  }

  factory JobDetails.fromJson(Map<String, dynamic> json) {
    // Some APIs return "_id", some "id"; also field names may vary slightly.
    return JobDetails(
      id: _s(json['_id'] ?? json['id']),
      title: _s(json['title']),
      category: _s(json['category']),
      time: _s(json['time']),
      country: _s(json['country']),
      location: _s(json['location']),
      expInYears: _s(json['expInYears'] ?? json['experience']),
      publishStatus: _s(json['publishStatus'] ?? json['publish']),
      vacancies: _i(json['vacancies']),
      salary: _s(json['salary']),
      type: _s(json['type']),
      industry: _s(json['industry']),
      updatedAt: _s(json['updatedAt']),
      createdAt: _s(json['createdAt']),
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'category': category,
    'time': time,
    'country': country,
    'location': location,
    'expInYears': expInYears,
    'publishStatus': publishStatus,
    'vacancies': vacancies,
    'salary': salary,
    'type': type,
    'industry': industry,
    'updatedAt': updatedAt,
    'createdAt': createdAt,
  };
}
