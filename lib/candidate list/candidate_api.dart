// lib/candidates/candidate_api.dart
import 'dart:async';
import 'package:dio/dio.dart';

const String kCandBaseUrl = 'https://dev.api.change-networks.com/api/v1';

class CandidateRow {
  final String id;
  final String name;
  final List<String> position;
  final String jobTitle;
  final String relevantExperience;
  final String totalExperience;
  final String currentCTC;
  final String minExpectedCTC;
  final String email;
  final String mobile;
  final String whatsapp;
  final String location;
  final String status;
  final DateTime? date;
  final String remark;
  final String resumeUrl;

  CandidateRow({
    required this.id,
    required this.name,
    required this.position,
    required this.jobTitle,
    required this.relevantExperience,
    required this.totalExperience,
    required this.currentCTC,
    required this.minExpectedCTC,
    required this.email,
    required this.mobile,
    required this.whatsapp,
    required this.location,
    required this.status,
    required this.date,
    required this.remark,
    required this.resumeUrl,
  });

  factory CandidateRow.fromJson(Map<String, dynamic> m) {
    return CandidateRow(
      id: (m['_id'] ?? '').toString(),
      name: (m['name'] ?? '').toString(),
      position: ((m['position'] as List?) ?? const []).map((e) => e.toString()).toList(),
      jobTitle: (m['jobTitle'] ?? '').toString(),
      relevantExperience: (m['relevantExperience'] ?? '').toString(),
      totalExperience: (m['totalExperience'] ?? '').toString(),
      currentCTC: (m['currentCTC'] ?? '').toString(),
      minExpectedCTC: (m['minExpectedCTC'] ?? '').toString(),
      email: (m['email'] ?? '').toString(),
      mobile: (m['mobile'] ?? '').toString(),
      whatsapp: (m['whatsApp'] ?? '').toString(),
      location: (m['location'] ?? '').toString(),
      status: (m['status'] ?? '').toString(),
      date: m['date'] != null ? DateTime.tryParse(m['date'].toString()) : null,
      remark: (m['remark'] ?? '').toString(),
      resumeUrl: (m['resumeUrl'] ?? '').toString(),
    );
  }

  Map<String, dynamic> get raw => {
    '_id': id,
    'name': name,
    'position': position,
    'jobTitle': jobTitle,
    'relevantExperience': relevantExperience,
    'totalExperience': totalExperience,
    'currentCTC': currentCTC,
    'minExpectedCTC': minExpectedCTC,
    'email': email,
    'mobile': mobile,
    'whatsApp': whatsapp,
    'location': location,
    'status': status,
    'date': date?.toIso8601String(),
    'remark': remark,
    'resumeUrl': resumeUrl,
  };
}

class CandidateDetailsBundle {
  final Map<String, dynamic> candidateInfo;
  final Map<String, dynamic> candidateDetails;
  final Map<String, dynamic> candidate;

  CandidateDetailsBundle({
    required this.candidateInfo,
    required this.candidateDetails,
    required this.candidate,
  });

  factory CandidateDetailsBundle.fromJson(Map<String, dynamic> m) {
    return CandidateDetailsBundle(
      candidateInfo: (m['candidateInfo'] as Map?)?.cast<String, dynamic>() ?? const {},
      candidateDetails: (m['candidateDetails'] as Map?)?.cast<String, dynamic>() ?? const {},
      candidate: (m['candidate'] as Map?)?.cast<String, dynamic>() ?? const {},
    );
  }
}

class CandidatesApiService {
  final Dio _dio;

  CandidatesApiService({required String cookie})
      : _dio = Dio(
    BaseOptions(
      baseUrl: kCandBaseUrl,
      headers: {
        'Cookie': cookie,
        'Content-Type': 'application/json',
      },
      validateStatus: (s) => s != null && s >= 200 && s < 500,
    ),
  );

  bool _ok(Response res) =>
      (res.statusCode ?? 0) >= 200 &&
          (res.statusCode ?? 0) < 300 &&
          (res.data is Map) &&
          ((res.data['success'] == true) || (res.data['success'] == 'success'));

  /// GET /candidate/get-candidate-list?page=1&search=&sortBy=&sortorder=-1
  Future<List<CandidateRow>> list({int page = 1, String search = ''}) async {
    final res = await _dio.get(
      '/candidate/get-candidate-list',
      queryParameters: {
        'page': page,
        'search': search,
        'sortBy': '',
        'sortorder': -1,
      },
    );
    if (!_ok(res)) {
      final msg = (res.data is Map ? res.data['message'] : 'Failed to load candidates')?.toString() ?? 'Failed to load candidates';
      throw Exception(msg);
    }
    final List data = (res.data['data'] as List?) ?? const [];
    return data.map((e) => CandidateRow.fromJson(Map<String, dynamic>.from(e))).toList();
  }

  /// POST /candidate/preview-candidate-details { "Id": "<id>" }
  Future<CandidateDetailsBundle> preview(String id) async {
    final res = await _dio.post('/candidate/preview-candidate-details', data: {'Id': id});
    if (!_ok(res)) {
      final msg = (res.data is Map ? res.data['message'] : 'Failed to load details')?.toString() ?? 'Failed to load details';
      throw Exception(msg);
    }
    return CandidateDetailsBundle.fromJson(Map<String, dynamic>.from(res.data['data'] as Map));
  }

  /// POST /candidate/update-candidate-status
  /// { "candidateId": "<id>", "status": "applied|selected|on hold|rejected" }
  Future<void> updateStatus({required String candidateId, required String status}) async {
    final res = await _dio.post('/candidate/update-candidate-status', data: {
      'candidateId': candidateId,
      'status': status,
    });
    if (!_ok(res)) {
      final msg = (res.data is Map ? res.data['message'] : 'Status update failed')?.toString() ?? 'Status update failed';
      throw Exception(msg);
    }
  }

  /// GET /candidate/generate-pdf?candidateId=<id>
  /// Returns a file; we just return the full url so UI can open it.
  String pdfUrl(String candidateInfoId) =>
      '$kCandBaseUrl/candidate/generate-pdf?candidateId=$candidateInfoId';
}
