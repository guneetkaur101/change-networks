// lib/jobs/jobs_api.dart
import 'dart:io';
import 'package:dio/dio.dart';

const String kJobBaseUrl = 'https://dev.api.change-networks.com/api/v1';

// Endpoints
const String kJobListPath    = '/job/get-job-list';  // GET  ?sortorder=-1&sortcolumn=
const String kJobGetByIdPath = '/job/get-job-id';    // PUT  {id}
const String kJobAddPath     = '/job/add-job';       // POST (top-level fields)
const String kJobUpdatePath  = '/job/update-job';    // POST {id, formData:{...}}
const String kJobDeletePath  = '/job/remove-job';    // POST {id}

class JobListRow {
  final String id;
  final String title;          // jobType/title in list response
  final String country;
  final String experience;     // experience
  final String publishStatus;  // publish/publishStatus
  final Map<String, dynamic> raw;

  JobListRow({
    required this.id,
    required this.title,
    required this.country,
    required this.experience,
    required this.publishStatus,
    required this.raw,
  });

  factory JobListRow.fromJson(Map<String, dynamic> m) => JobListRow(
    id: (m['_id'] ?? m['id'] ?? '').toString(),
    title: (m['jobType'] ?? m['title'] ?? '').toString(),
    country: (m['country'] ?? '').toString(),
    experience: (m['experience'] ?? m['expInYears'] ?? '').toString(),
    publishStatus: (m['publish'] ?? m['publishStatus'] ?? m['status'] ?? '').toString(),
    raw: m,
  );
}

class JobDetail {
  final String id;
  final String title;
  final String category;
  final String time;
  final String country;
  final String location;
  final String slug;
  final String expInYears;
  final String description;
  final String requirements;
  final List<String> primarySkills;
  final List<String> secondarySkills;
  final List<String> position;
  final String publishStatus;
  final int? vacancies;
  final String salary;
  final String schedule;
  final String type;
  final String industry;
  final List<String> tags;
  final String note;
  final List<String> customQuestions;

  JobDetail({
    required this.id,
    required this.title,
    required this.category,
    required this.time,
    required this.country,
    required this.location,
    required this.slug,
    required this.expInYears,
    required this.description,
    required this.requirements,
    required this.primarySkills,
    required this.secondarySkills,
    required this.position,
    required this.publishStatus,
    required this.vacancies,
    required this.salary,
    required this.schedule,
    required this.type,
    required this.industry,
    required this.tags,
    required this.note,
    required this.customQuestions,
  });

  factory JobDetail.fromJson(Map<String, dynamic> m) => JobDetail(
    id: (m['_id'] ?? '').toString(),
    title: (m['title'] ?? '').toString(),
    category: (m['category'] ?? '').toString(),
    time: (m['time'] ?? '').toString(),
    country: (m['country'] ?? '').toString(),
    location: (m['location'] ?? '').toString(),
    slug: (m['slug'] ?? '').toString(),
    expInYears: (m['expInYears'] ?? '').toString(),
    description: (m['description'] ?? '').toString(),
    requirements: (m['requirements'] ?? '').toString(),
    primarySkills: (m['primarySkills'] as List? ?? const []).map((e) => e.toString()).toList(),
    secondarySkills: (m['secondarySkills'] as List? ?? const []).map((e) => e.toString()).toList(),
    position: (m['position'] as List? ?? const []).map((e) => e.toString()).toList(),
    publishStatus: (m['publishStatus'] ?? '').toString(),
    vacancies: (m['vacancies'] is num) ? (m['vacancies'] as num).toInt() : int.tryParse('${m['vacancies'] ?? ''}'),
    salary: (m['salary'] ?? '').toString(),
    schedule: (m['schedule'] ?? '').toString(),
    type: (m['type'] ?? '').toString(),
    industry: (m['industry'] ?? '').toString(),
    tags: (m['tags'] as List? ?? const []).map((e) => e.toString()).toList(),
    note: (m['note'] ?? '').toString(),
    customQuestions: (m['customQuestions'] as List? ?? const []).map((e) => e.toString()).toList(),
  );
}

class JobsApiService {
  final Dio _dio;
  JobsApiService({required String cookie})
      : _dio = Dio(BaseOptions(
    baseUrl: kJobBaseUrl,
    headers: {
      HttpHeaders.contentTypeHeader: 'application/json',
      'Cookie': cookie,
    },
    validateStatus: (s) => s != null && s >= 200 && s < 500,
  ));

  bool _ok(Response r) => (r.statusCode ?? 0) >= 200 && (r.statusCode ?? 0) < 300;

  // LIST
  Future<List<JobListRow>> listJobs({String sortOrder = '-1', String sortColumn = ''}) async {
    final res = await _dio.get(kJobListPath, queryParameters: {
      'sortorder': sortOrder,
      'sortcolumn': sortColumn,
    });
    if (!_ok(res)) {
      throw Exception(res.data is Map ? (res.data['message'] ?? 'Failed to load jobs') : 'Failed to load jobs');
    }
    final list = (res.data is Map && res.data['data'] is List) ? (res.data['data'] as List) : const [];
    return list
        .whereType<Map>()
        .map<Map<String, dynamic>>((m) => m.cast<String, dynamic>())
        .map<JobListRow>(JobListRow.fromJson)
        .toList();
  }

  // DETAIL
  Future<JobDetail> getJobById(String id) async {
    final res = await _dio.put(kJobGetByIdPath, data: {'id': id});
    if (!_ok(res)) {
      throw Exception(res.data is Map ? (res.data['message'] ?? 'Failed to fetch job') : 'Failed to fetch job');
    }
    final map = (res.data is Map && res.data['data'] is Map)
        ? (res.data['data'] as Map).cast<String, dynamic>()
        : <String, dynamic>{};
    return JobDetail.fromJson(map);
  }

  // CREATE — exact contract (top-level fields). Returns the new _id.
  Future<String?> addJob(Map<String, dynamic> body) async {
    final res = await _dio.post(kJobAddPath, data: body);
    if (!_ok(res)) {
      throw Exception(res.data is Map ? (res.data['message'] ?? 'Create failed') : 'Create failed');
    }
    // success can be true OR string "success"
    final success = (res.data is Map)
        ? (res.data['success'] == true || '${res.data['success']}'.toLowerCase() == 'success')
        : false;
    if (!success) {
      throw Exception(res.data is Map ? (res.data['message'] ?? 'Create failed') : 'Create failed');
    }
    final id = (res.data is Map && res.data['data'] is Map) ? (res.data['data']['_id']?.toString()) : null;
    return id;
  }

  // UPDATE — server expects { id, formData: {...} }
  Future<void> updateJob(String id, Map<String, dynamic> formData) async {
    final res = await _dio.post(kJobUpdatePath, data: {'id': id, 'formData': formData});
    if (!_ok(res) || (res.data is Map && (res.data['success'] == false))) {
      throw Exception(res.data is Map ? (res.data['message'] ?? 'Update failed') : 'Update failed');
    }
  }

  // DELETE — exact contract: POST /job/remove-job with {"id": "<jobId>"}
  Future<void> deleteJob(String id) async {
    final res = await _dio.delete(kJobDeletePath, data: {'id': id});
    final okStatus = (res.statusCode ?? 0) >= 200 && (res.statusCode ?? 0) < 300;
    // success can be true or the string "success"
    final successFlag = (res.data is Map)
        ? (res.data['success'] == true || '${res.data['success']}'.toLowerCase() == 'success')
        : false;
    if (okStatus && successFlag) return;

    final msg = (res.data is Map ? (res.data['message'] ?? 'Delete failed') : 'Delete failed');
    throw Exception(msg);
  }
}
